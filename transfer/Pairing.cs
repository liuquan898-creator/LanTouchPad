using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace LanTouchPad.Transfer;

// Each Windows account has its own certificate. No entry in the system trust store.
internal sealed class Pairing : IDisposable
{
    private readonly string tokenFile;
    private readonly object gate = new();
    private string? code;
    private long expires;
    private int remaining;
    public X509Certificate2 Certificate { get; }
    public string Id => Certificate.GetCertHashString(HashAlgorithmName.SHA256)[..12];
    public bool Paired => File.Exists(tokenFile);
    public event Action? Changed;

    public Pairing(string folder)
    {
        Directory.CreateDirectory(folder);
        tokenFile = Path.Combine(folder, "phone.sha256");
        var file = Path.Combine(folder, "identity.bin");
        if (!File.Exists(file))
        {
            using var key = RSA.Create(2048);
            var request = new CertificateRequest("CN=LanTouchPad Transfer", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
            using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(10));
            var data = ProtectedData.Protect(certificate.Export(X509ContentType.Pfx), null, DataProtectionScope.CurrentUser);
            File.WriteAllBytes(file + ".tmp", data);
            File.Move(file + ".tmp", file);
        }
        Certificate = new X509Certificate2(ProtectedData.Unprotect(File.ReadAllBytes(file), null, DataProtectionScope.CurrentUser),
            (string?)null, X509KeyStorageFlags.UserKeySet);
    }

    public string NewCode()
    {
        lock (gate)
        {
            expires = Environment.TickCount64 + 120_000;
            remaining = 5;
            return code = RandomNumberGenerator.GetInt32(1_000_000).ToString("D6");
        }
    }

    public void CancelCode() { lock (gate) code = null; }

    public string? Pair(string pin)
    {
        lock (gate)
        {
            if (code == null || expires <= Environment.TickCount64 || remaining-- <= 0 ||
                !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(pin), Encoding.UTF8.GetBytes(code))) return null;
            code = null;
            var secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
            File.WriteAllBytes(tokenFile + ".tmp", SHA256.HashData(Encoding.ASCII.GetBytes(secret)));
            File.Move(tokenFile + ".tmp", tokenFile, true);
            Changed?.Invoke();
            return secret;
        }
    }

    public bool Valid(string token)
    {
        lock (gate)
            return token.Length == 64 && Paired && CryptographicOperations.FixedTimeEquals(
                File.ReadAllBytes(tokenFile), SHA256.HashData(Encoding.UTF8.GetBytes(token)));
    }

    public void Revoke()
    {
        lock (gate) { code = null; File.Delete(tokenFile); Changed?.Invoke(); }
    }

    public void Dispose() => Certificate.Dispose();
}
