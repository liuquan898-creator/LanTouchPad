using System.Buffers.Binary;
using System.Text.Json;

namespace LanTouchPad.Transfer;

// One action per TLS connection. Network byte order, length-prefixed UTF-8 JSON.
// Binary data never goes through the control WebSocket or the clipboard.
internal sealed class Wire(Pairing pairing, Func<Shares> shares, Func<string> clipboard, Func<uint> sequence)
{
    internal static async Task<int> Length(Stream stream, CancellationToken stop)
    {
        var bytes = new byte[4];
        await stream.ReadExactlyAsync(bytes, stop);
        return BinaryPrimitives.ReadInt32BigEndian(bytes);
    }

    internal static async Task Send(Stream stream, object value, CancellationToken stop)
    {
        var payload = JsonSerializer.SerializeToUtf8Bytes(value);
        var header = new byte[4];
        BinaryPrimitives.WriteInt32BigEndian(header, payload.Length);
        await stream.WriteAsync(header, stop);
        await stream.WriteAsync(payload, stop);
    }

    public async Task Handle(Stream stream, CancellationToken stop)
    {
        int length = await Length(stream, stop);
        if (length is < 2 or > 16384) return;
        var bytes = new byte[length];
        await stream.ReadExactlyAsync(bytes, stop);
        using var request = JsonDocument.Parse(bytes);
        var root = request.RootElement;
        string Field(string key) => root.TryGetProperty(key, out var field) ? field.GetString() ?? "" : "";
        string action = Field("action");
        if (action == "pair")
        {
            var secret = pairing.Pair(Field("code"));
            if (secret != null) await Send(stream, new { token = secret }, stop);
            else await Send(stream, new { error = "配对码错误或已过期，请在电脑端重新生成" }, stop);
            return;
        }
        if (!pairing.Valid(Field("token")))
        {
            await Send(stream, new { paired = false }, stop);
            return;
        }

        bool sendingFile = false;
        try
        {
            var storage = shares();
            switch (action)
            {
                case "status":
                    await Send(stream, new { paired = true }, stop);
                    break;
                case "watch":
                    var current = sequence();
                    if (root.TryGetProperty("previous", out var previous))
                    {
                        // Detect a closed page immediately so a file request can follow.
                        using var watch = CancellationTokenSource.CreateLinkedTokenSource(stop);
                        var closed = stream.ReadAsync(new byte[1].AsMemory(), watch.Token).AsTask();
                        for (var i = 0; i < 60 && current == previous.GetUInt32(); i++)
                        {
                            if (await Task.WhenAny(closed, Task.Delay(250, stop)) == closed) { await closed; return; }
                            stop.ThrowIfCancellationRequested();
                            current = sequence();
                        }
                        watch.Cancel();
                        try { await closed; } catch (OperationCanceledException) when (!stop.IsCancellationRequested) { }
                        if (current != previous.GetUInt32() && pairing.Valid(Field("token")))
                        {
                            var value = clipboard();
                            if (value.Length is > 0 and <= 100000)
                            {
                                await Send(stream, new { sequence = current, text = value }, stop);
                                break;
                            }
                        }
                    }
                    await Send(stream, new { sequence = current }, stop);
                    break;
                case "clipboard":
                    var text = clipboard();
                    if (text.Length == 0) throw new TransferError("电脑剪贴板里没有文字");
                    if (text.Length > 100000) throw new TransferError("剪贴板文字超过 10 万字符");
                    await Send(stream, new { text }, stop);
                    break;
                case "list":
                    await Send(stream, storage.List(Field("path"), root.GetProperty("offset").GetInt32()), stop);
                    break;
                case "get":
                    using (var file = storage.Open(Field("path")))
                    {
                        await Send(stream, new { name = Path.GetFileName(file.Name), size = file.Length }, stop);
                        sendingFile = true;
                        await file.CopyToAsync(stream, 65536, stop);
                    }
                    break;
                case "put":
                    var name = await storage.Receive(Field("name"), root.GetProperty("size").GetInt64(), stream, stop);
                    await Send(stream, new { name }, stop);
                    break;
                default:
                    throw new TransferError("请更新电脑端和手机端");
            }
        }
        catch (Exception e) when (!sendingFile && e is TransferError or IOException or UnauthorizedAccessException)
        {
            await Send(stream, new { error = e is TransferError ? e.Message : "文件不可用，请检查权限、占用情况和磁盘空间" }, stop);
        }
    }
}
