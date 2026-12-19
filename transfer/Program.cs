using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;

namespace LanTouchPad.Transfer;

internal static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        bool background = args.Contains("--background");
        using var mutex = new Mutex(true, @"Local\LanTouchPad.Transfer", out var first);
        using var signal = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\LanTouchPad.Transfer.Show");
        if (!first) { if (!background) signal.Set(); return; }
        ApplicationConfiguration.Initialize();
        if (new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator))
        {
            if (!background) MessageBox.Show("请用普通用户权限打开文件传输。", "LanTouchPad");
            return;
        }
        try
        {
            using var pairing = new Pairing(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "LanTouchPad", "Transfer"));
            using var form = new TransferForm(pairing, background);
            var registration = ThreadPool.RegisterWaitForSingleObject(signal, (_, _) => form.ShowFromSignal(), null, Timeout.Infinite, false);
            try { Application.Run(form); } finally { registration.Unregister(null); }
        }
        catch (Exception)
        {
            if (!background) MessageBox.Show("文件传输启动失败，请检查当前用户的本地应用数据目录。", "LanTouchPad");
        }
    }
}

internal sealed class TransferForm : Form
{
    [DllImport("user32.dll")] private static extern uint GetClipboardSequenceNumber();
    private readonly NotifyIcon tray;
    private readonly Label state = new() { AutoSize = true };
    private readonly Label pin = new() { AutoSize = true, Font = new Font("Consolas", 21, FontStyle.Bold), ForeColor = Color.Teal };
    private readonly Button forget = new() { Text = "取消手机授权", AutoSize = true };
    private readonly Pairing pairing;
    private readonly System.Windows.Forms.Timer expiry = new() { Interval = 120000 };
    private CancellationTokenSource stop = new();
    private bool exiting;

    public TransferForm(Pairing pairing, bool background)
    {
        this.pairing = pairing;
        Text = "LanTouchPad 文件传输";
        ClientSize = new Size(530, 390);
        MinimumSize = new Size(480, 400);
        Font = new Font("Microsoft YaHei UI", 10);
        BackColor = Color.FromArgb(245, 248, 248);
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? SystemIcons.Application;
        var layout = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown,
            Padding = new Padding(24), WrapContents = false, AutoScroll = true };
        var title = new Label { Text = "手机与电脑互传", AutoSize = true, Font = new Font(Font.FontFamily, 18, FontStyle.Bold) };
        var explanation = new Label { AutoSize = true, MaximumSize = new Size(450, 0),
            Text = "手机连接此电脑后，点右上角的文件夹图标。\n配对后，手机可下载当前用户可读的本地文件、读取剪贴板文字，并上传到「下载\\LanTouchPad」。请只授权自己的手机。" };
        var id = new Label { AutoSize = true, Text = $"电脑标识   {pairing.Id}     请与手机核对后再输入配对码" };
        var buttons = new FlowLayoutPanel { AutoSize = true, WrapContents = true, MaximumSize = new Size(460, 0) };
        var generate = new Button { Text = "生成配对码", AutoSize = true };
        var open = new Button { Text = "打开收件夹", AutoSize = true };
        generate.Click += (_, _) =>
        {
            expiry.Stop();
            pin.Text = pairing.NewCode();
            expiry.Start();
        };
        expiry.Tick += (_, _) => ClearCode();
        forget.Click += (_, _) =>
        {
            pairing.Revoke();
            stop.Cancel();
            stop = new CancellationTokenSource();
            StartLink();
        };
        open.Click += (_, _) => OpenInbox();
        buttons.Controls.AddRange([generate, open, forget]);
        foreach (var control in new Control[] { title, explanation, id, pin, state, buttons })
        {
            control.Margin = new Padding(0, 0, 0, 12);
            layout.Controls.Add(control);
        }
        Controls.Add(layout);
        var menu = new ContextMenuStrip();
        menu.Items.Add("配对与文件传输", null, (_, _) => Reveal());
        menu.Items.Add("打开收件夹", null, (_, _) => OpenInbox());
        menu.Items.Add("退出文件传输", null, (_, _) => { exiting = true; Close(); });
        tray = new NotifyIcon { Text = Text, Icon = Icon, ContextMenuStrip = menu, Visible = true };
        tray.DoubleClick += (_, _) => Reveal();
        pairing.Changed += () => { if (IsHandleCreated && !IsDisposed) BeginInvoke(UpdatePairing); };
        UpdatePairing();
        Shown += (_, _) => { if (background) Hide(); StartLink(); };
        FormClosing += (_, e) =>
        {
            if (!exiting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; ClearCode(); Hide(); }
        };
        FormClosed += (_, _) => { stop.Cancel(); expiry.Dispose(); tray.Dispose(); };
    }

    private void OpenInbox()
    {
        try
        {
            var storage = Shares.Local();
            storage.EnsureInbox();
            Process.Start(new ProcessStartInfo(storage.Inbox) { UseShellExecute = true });
        }
        catch (Exception) { MessageBox.Show("无法打开下载文件夹。", Text); }
    }

    private void ClearCode() { expiry.Stop(); pairing.CancelCode(); pin.Text = "------"; }
    private void UpdatePairing()
    {
        ClearCode();
        forget.Enabled = pairing.Paired;
        state.Text = pairing.Paired ? "已配对 · 配对新手机将取代旧手机" : "尚未配对 · 配对码 2 分钟有效，关闭窗口即失效";
    }

    private string ReadClipboard()
    {
        return (string)Invoke(new Func<string>(() =>
        {
            try { return Clipboard.ContainsText() ? Clipboard.GetText() : ""; }
            catch (ExternalException) { return ""; }
        }));
    }

    private void StartLink()
    {
        var token = stop.Token;
        var wire = new Wire(pairing, Shares.Local, ReadClipboard, GetClipboardSequenceNumber);
        _ = Task.Run(() => new ReceiverLink(pairing, wire).Run(token));
    }

    private void Reveal() { Show(); WindowState = FormWindowState.Normal; Activate(); }
    public void ShowFromSignal() { if (IsHandleCreated && !IsDisposed) BeginInvoke(Reveal); }
}
