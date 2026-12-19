using System.Net;
using System.Net.Http.Json;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace LanTouchPad.Transfer;

// The receiver only supplies the active peer IP. File access remains in the
// signed-in user's process. Connecting out needs no new Windows firewall rule.
internal sealed class ReceiverLink(Pairing pairing, Wire wire)
{
    private static readonly HttpClient Control = new(new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false })
    { Timeout = TimeSpan.FromSeconds(2) };

    [DllImport("user32.dll")] private static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] private static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("kernel32.dll")] private static extern uint WTSGetActiveConsoleSessionId();
    private static readonly int Session = System.Diagnostics.Process.GetCurrentProcess().SessionId;

    private static bool Unlocked()
    {
        if (WTSGetActiveConsoleSessionId() != Session) return false;
        var desktop = OpenInputDesktop(0, false, 1);
        if (desktop == IntPtr.Zero) return false;
        CloseDesktop(desktop);
        return true;
    }

    private static async Task<(IPAddress? peer, bool legacy)> Peer(CancellationToken stop)
    {
        if (!Unlocked()) return default;
        var state = await Control.GetFromJsonAsync<JsonElement>("http://127.0.0.1:45832/receiver/state", stop);
        var modern = state.TryGetProperty("transfer", out var active);
        if (!state.GetProperty("running").GetBoolean() || (modern && !active.GetBoolean()) ||
            !IPAddress.TryParse(state.GetProperty("peer").GetString(), out var ip)) return default;
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        var b = ip.GetAddressBytes();
        if (b.Length != 4 || !(b[0] == 10 || (b[0] == 172 && b[1] is >= 16 and <= 31) ||
            (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254))) return default;
        return (ip, !modern);
    }

    public async Task Run(CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            var delay = 800;
            try
            {
                var (peer, legacy) = await Peer(stop);
                if (peer != null)
                {
                    delay = legacy ? 1300 : 400;
                    using var client = new TcpClient { NoDelay = true };
                    using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stop);
                    timeout.CancelAfter(TimeSpan.FromSeconds(2));
                    await client.ConnectAsync(peer, 45833, timeout.Token);
                    using var tls = new SslStream(client.GetStream(), false);
                    timeout.CancelAfter(TimeSpan.FromSeconds(10));
                    await tls.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
                    {
                        ServerCertificate = pairing.Certificate,
                        EnabledSslProtocols = System.Security.Authentication.SslProtocols.Tls12 | System.Security.Authentication.SslProtocols.Tls13
                    }, timeout.Token);
                    if ((await Peer(stop)).peer?.Equals(peer) != true) continue;
                    timeout.CancelAfter(TimeSpan.FromMinutes(10));
                    var request = wire.Handle(tls, timeout.Token);
                    try
                    {
                        while (await Task.WhenAny(request, Task.Delay(700, timeout.Token)) != request)
                        {
                            if (timeout.IsCancellationRequested || (await Peer(stop)).peer?.Equals(peer) != true) break;
                        }
                    }
                    finally
                    {
                        if (!request.IsCompleted) timeout.Cancel();
                        await request;
                    }
                    delay = 80;
                }
            }
            catch (Exception) when (!stop.IsCancellationRequested)
            {
                // No active transfer page, disconnected Wi-Fi or cancelled action.
                // Never log request contents or clipboard data.
            }
            catch (Exception) when (stop.IsCancellationRequested) { return; }
            try { await Task.Delay(delay, stop); } catch (OperationCanceledException) { return; }
        }
    }
}
