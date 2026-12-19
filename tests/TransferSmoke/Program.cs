using LanTouchPad.Transfer;
using System.Buffers.Binary;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Text.Json;

static void Check(bool ok, string name)
{
    if (!ok) throw new Exception("Failed: " + name);
    Console.WriteLine("PASS " + name);
}

static async Task<JsonElement> Read(Stream s)
{
    int count = await Wire.Length(s, default);
    var bytes = new byte[count];
    await s.ReadExactlyAsync(bytes);
    return JsonSerializer.Deserialize<JsonElement>(bytes);
}

var folder = Directory.CreateTempSubdirectory("ltp-test-");
try
{
    using var pairing = new Pairing(Path.Combine(folder.FullName, "identity"));
    int reads = 0;
    var storage = new Shares(Path.Combine(folder.FullName, "inbox"), []);
    var wire = new Wire(pairing, () => storage, () => { reads++; return "测试\n📱"; }, () => 42);
    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(25));
    var stop = timeout.Token;

    async Task<JsonElement> Exchange(object request, Func<SslStream, JsonElement, Task<JsonElement>>? body = null)
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        using var pc = new TcpClient();
        await pc.ConnectAsync((IPEndPoint)listener.LocalEndpoint, stop);
        using var phone = await listener.AcceptTcpClientAsync(stop);
        using var server = new SslStream(pc.GetStream());
        using var client = new SslStream(phone.GetStream(), false, (_, cert, _, _) =>
            cert?.GetRawCertData().SequenceEqual(pairing.Certificate.RawData) == true);
        await Task.WhenAll(server.AuthenticateAsServerAsync(pairing.Certificate), client.AuthenticateAsClientAsync("localhost")).WaitAsync(stop);
        var handling = wire.Handle(server, stop);
        await Wire.Send(client, request, stop);
        var result = await Read(client).WaitAsync(stop);
        if (body != null) result = await body(client, result).WaitAsync(stop);
        await handling.WaitAsync(stop);
        return result;
    }

    var noAuth = await Exchange(new { action = "clipboard", token = "bad" });
    Check(!noAuth.GetProperty("paired").GetBoolean() && reads == 0, "unauthorized clipboard blocked");
    var code = pairing.NewCode();
    for (int i = 0; i < 5; i++) pairing.Pair("invalid");
    Check(pairing.Pair(code) == null, "PIN attempt limit");
    code = pairing.NewCode();
    var token = (await Exchange(new { action = "pair", code })).GetProperty("token").GetString()!;
    Check(pairing.Valid(token) && pairing.Pair(code) == null, "one-time code over reverse TLS");
    using (var again = new Pairing(Path.Combine(folder.FullName, "identity")))
        Check(again.Valid(token) && again.Id == pairing.Id, "reconnect after restart");
    var first = await Exchange(new { action = "watch", token });
    Check(first.GetProperty("sequence").GetInt32() == 42 && reads == 0, "foreground sync skips existing text");
    var sync = await Exchange(new { action = "watch", previous = 41, token });
    Check(sync.GetProperty("text").GetString() == "测试\n📱" && reads == 1, "only new clipboard text");
    var manual = await Exchange(new { action = "clipboard", token });
    Check(manual.GetProperty("text").GetString() == "测试\n📱", "manual Unicode clipboard");
    var file = new byte[155779];
    Random.Shared.NextBytes(file);
    async Task<JsonElement> Upload(string name, int size) =>
        await Exchange(new { action = "put", name, size, token }, async (stream, response) =>
        {
            if (!response.TryGetProperty("ready", out _)) return response;
            var length = new byte[4];
            foreach (var block in file.Chunk(65536))
            {
                BinaryPrimitives.WriteInt32BigEndian(length, block.Length);
                await stream.WriteAsync(length, stop);
                await stream.WriteAsync(block, stop);
            }
            await stream.WriteAsync(new byte[4], stop);
            return await Read(stream);
        });
    foreach (var name in new[] { "../escape", "NUL.jpg", @"D:\x", @"foo\bar", "x:ads", "x.", ".part" })
        Check((await Upload(name, 1)).TryGetProperty("error", out _), "reject " + name);
    Check((await Upload("big", 210_000_000)).TryGetProperty("error", out _), "size limit");
    Check((await Upload("short", file.Length + 1)).TryGetProperty("error", out _) &&
        !Directory.EnumerateFileSystemEntries(storage.Inbox).Any(), "incomplete transfer removed");
    Check((await Upload("测试.png", file.Length)).GetProperty("name").GetString() == "测试.png", "binary upload");
    Check((await Upload("测试.png", -1)).GetProperty("name").GetString() == "测试 (1).png", "unknown size and duplicate");
    var list = await Exchange(new { action = "list", path = "手机传入", offset = 0, token });
    Check(list.GetProperty("items").GetArrayLength() == 2, "browse uploaded files");
    foreach (var path in new[] { "手机传入/../identity/phone.sha256", "手机传入/C:/other", "手机传入//测试.png", "//host/share" })
        Check((await Exchange(new { action = "get", path, token })).TryGetProperty("error", out _), "reject traversal");
    await Exchange(new { action = "get", path = "手机传入/测试.png", token }, async (stream, response) =>
    {
        var copy = new byte[response.GetProperty("size").GetInt32()];
        await stream.ReadExactlyAsync(copy, stop);
        Check(file.SequenceEqual(copy), "download matches source byte for byte");
        return response;
    });
    pairing.Revoke();
    Check(!(await Exchange(new { action = "list", path = "", offset = 0, token })).GetProperty("paired").GetBoolean(), "revocation");
}
finally { folder.Delete(true); }
