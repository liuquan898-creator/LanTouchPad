using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace LanTouchPad.Transfer;

internal sealed class TransferError(string message) : Exception(message);

internal sealed class Shares
{
    public const long Limit = 200L * 1024 * 1024;
    public const int PageSize = 150;
    public string Inbox { get; }
    public IReadOnlyDictionary<string, string> Roots { get; }
    private const FileAttributes Skip = FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint;
    private static readonly Regex Device = new(@"^(?:CON|AUX|PRN|NUL|CONIN\$|CONOUT\$|(?:COM|LPT)[0-9¹²³]) *(\.|$)",
        RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);

    public Shares(string inbox, Dictionary<string, string> roots)
    {
        Inbox = inbox;
        var locations = new Dictionary<string, string> { ["手机传入"] = inbox };
        foreach (var item in roots) locations.TryAdd(item.Key, item.Value);
        Roots = locations;
    }

    public static Shares Local()
    {
        var roots = new Dictionary<string, string>
        {
            ["下载"] = Downloads,
            ["桌面"] = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            ["文档"] = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            ["图片"] = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures)
        };
        foreach (var drive in DriveInfo.GetDrives())
            if (drive.DriveType is DriveType.Fixed or DriveType.Removable && drive.IsReady)
                roots[drive.Name[..2]] = drive.Name;
        return new Shares(Path.Combine(Downloads, "LanTouchPad"), roots);
    }

    public static string Downloads => Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders",
        "{374DE290-123F-4565-9164-39C4925E467B}", null) as string ??
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");

    private static bool GoodName(string name) => name.Length is > 0 and <= 255 && !name.StartsWith('.') &&
        name == name.Trim() && !name.EndsWith('.') && name.IndexOfAny(Path.GetInvalidFileNameChars()) == -1 &&
        !Device.IsMatch(name) && !name.Any(c => c is >= '\u202a' and <= '\u202e' or >= '\u2066' and <= '\u2069');

    private static void CheckLocal(string directory)
    {
        if (!Path.IsPathFullyQualified(directory) || directory.StartsWith('\\') ||
            new DriveInfo(Path.GetPathRoot(directory)!).DriveType is not (DriveType.Fixed or DriveType.Removable))
            throw new TransferError("仅支持本地磁盘");
        for (DirectoryInfo? current = new(directory); current != null; current = current.Parent)
            if (current.Exists && current.Attributes.HasFlag(FileAttributes.ReparsePoint))
                throw new TransferError("不支持链接目录");
    }

    public void EnsureInbox()
    {
        CheckLocal(Inbox);
        Directory.CreateDirectory(Inbox);
        CheckLocal(Inbox);
    }

    private string Resolve(string path, bool folder)
    {
        var parts = path.Split('/');
        if (!Roots.TryGetValue(parts[0], out var current) || parts.Length > 128)
            throw new TransferError("文件夹未共享");
        if (current == Inbox) EnsureInbox();
        else CheckLocal(current);
        for (int i = 1; i < parts.Length; i++)
        {
            if (!GoodName(parts[i])) throw new TransferError("无效的文件名");
            current = Path.Combine(current, parts[i]);
            if ((File.GetAttributes(current) & Skip) != 0) throw new TransferError("不能访问此文件");
        }
        if (folder ? !Directory.Exists(current) : !File.Exists(current))
            throw new TransferError("文件或目录已不存在");
        return current;
    }

    public record Entry(string name, bool folder, long size);
    public object List(string path, int offset)
    {
        if (path == "") return new { items = Roots.Keys.Select(name => new Entry(name, true, 0)), more = false };
        if (offset < 0) throw new TransferError("无效页码");
        var entries = new DirectoryInfo(Resolve(path, true))
            .EnumerateFileSystemInfos("*", new EnumerationOptions { AttributesToSkip = Skip, IgnoreInaccessible = true })
            .Where(item => GoodName(item.Name))
            .OrderBy(item => item is FileInfo).ThenBy(item => item.Name, StringComparer.OrdinalIgnoreCase)
            .Skip(offset).Take(PageSize + 1)
            .Select(item => new Entry(item.Name, item is DirectoryInfo, (item as FileInfo)?.Length ?? 0)).ToArray();
        return new { items = entries.Take(PageSize), more = entries.Length > PageSize };
    }

    public FileStream Open(string path)
    {
        var file = File.OpenRead(Resolve(path, false));
        if (file.Length <= Limit) return file;
        file.Dispose();
        throw new TransferError("单个文件不能超过 200 MB");
    }

    public async Task<string> Receive(string name, long size, Stream input, CancellationToken stop)
    {
        if (!GoodName(name) || name.Length > 220) throw new TransferError("文件名无效或过长，请改名后再试");
        if (size is < -1 or > Limit) throw new TransferError("单个文件不能超过 200 MB");
        EnsureInbox();
        var temp = Path.Combine(Inbox, $".{Guid.NewGuid():N}.part");
        try
        {
            await using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536, true))
            {
                await Wire.Send(input, new { ready = true }, stop);
                byte[] buffer = new byte[65536];
                while (true)
                {
                    int length = await Wire.Length(input, stop);
                    if (length == 0) break;
                    if (length < 0 || length > buffer.Length || file.Position + length > Limit)
                        throw new TransferError("文件过大或内容不完整");
                    await input.ReadExactlyAsync(buffer.AsMemory(0, length), stop);
                    await file.WriteAsync(buffer.AsMemory(0, length), stop);
                }
                if (size >= 0 && size != file.Length) throw new TransferError("文件大小已变化，请重试");
            }
            stop.ThrowIfCancellationRequested();
            // Preserve the extension, never overwrite a previous transfer, even on a race.
            for (var i = 0; i < 10000; i++)
            {
                var candidate = i == 0 ? name : $"{Path.GetFileNameWithoutExtension(name)} ({i}){Path.GetExtension(name)}";
                var destination = Path.Combine(Inbox, candidate);
                try { File.Move(temp, destination); return candidate; }
                catch (IOException) when (Path.Exists(destination)) { }
            }
            throw new TransferError("重名文件过多");
        }
        finally { File.Delete(temp); }
    }
}
