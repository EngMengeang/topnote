// The Windows app: one window, open at once, with the notes inside. The program behind it is the same Python as everywhere.
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

[assembly: System.Reflection.AssemblyTitle("TopNote")]
[assembly: System.Reflection.AssemblyProduct("TopNote")]
[assembly: System.Reflection.AssemblyVersion("2.8.0.0")]

static class Program
{
    public static readonly string Here = AppDomain.CurrentDomain.BaseDirectory;
    public static readonly string Data = Environment.GetEnvironmentVariable("TOPNOTE_DATA")
        ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TopNote", "Data");

    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int process);

    [STAThread]
    static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        if (args.Length == 3 && args[0] == "--pick-folder") return PickFolder(args[1], args[2]);
        if (args.Length == 1 && args[0] == "--prepare")  // the installer does the slow first time, so you don't wait for it
        {
            Application.Run(new Prepare());
            return 0;
        }
        bool first;
        using (var one = new Mutex(true, "TopNote.app.one", out first))
        using (var call = new EventWaitHandle(false, EventResetMode.AutoReset, "TopNote.app.show"))
        using (var here = new EventWaitHandle(false, EventResetMode.AutoReset, "TopNote.app.here"))
        {
            if (!first)  // it is open already: bring that window up
            {
                AllowSetForegroundWindow(-1);
                call.Set();
                if (here.WaitOne(2500)) return 0;
                try { if (!one.WaitOne(30000)) return 1; }  // it is just closing: wait for it, then start
                catch (AbandonedMutexException) { }
                call.Reset();
            }
            Directory.CreateDirectory(Data);
            Application.Run(new Window(call, here));
            one.ReleaseMutex();
        }
        return 0;
    }

    static int PickFolder(string start, string title)
    {
        using (var top = new Form { TopMost = true, ShowInTaskbar = false, Opacity = 0, StartPosition = FormStartPosition.CenterScreen, Size = new Size(1, 1) })
        {
            top.Show();
            top.Activate();
            byte[] said = new UTF8Encoding(false).GetBytes(Folders.Ask(top.Handle, start, title));
            using (var o = Console.OpenStandardOutput()) o.Write(said, 0, said.Length);
        }
        return 0;
    }
}

// Windows' own window for choosing a folder.
static class Folders
{
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] class Dialog { }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDialog
    {
        [PreserveSig] int Show(IntPtr owner);
        void SetFileTypes(uint n, IntPtr types); void SetFileTypeIndex(uint i); void GetFileTypeIndex(out uint i);
        void Advise(IntPtr events, out uint cookie); void Unadvise(uint cookie);
        void SetOptions(uint options); void GetOptions(out uint options);
        void SetDefaultFolder(IItem folder); void SetFolder(IItem folder); void GetFolder(out IItem folder); void GetCurrentSelection(out IItem item);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name); void GetFileName(out IntPtr name);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title); void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string label);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string label); void GetResult(out IItem item);
    }
    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IItem
    {
        void BindToHandler(IntPtr a, ref Guid b, ref Guid c, out IntPtr d); void GetParent(out IItem parent);
        void GetDisplayName(uint kind, [MarshalAs(UnmanagedType.LPWStr)] out string name);
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid id, out IItem item);

    public static string Ask(IntPtr owner, string start, string title)
    {
        var ask = (IDialog)new Dialog();
        uint options;
        ask.GetOptions(out options);
        ask.SetOptions(options | 0x20 | 0x40);  // folders, and only real ones
        ask.SetTitle(title);
        try
        {
            Guid id = typeof(IItem).GUID;
            IItem from;
            SHCreateItemFromParsingName(start, IntPtr.Zero, ref id, out from);
            ask.SetFolder(from);
        }
        catch (Exception) { }
        if (ask.Show(owner) != 0) return "";
        IItem item;
        string path;
        ask.GetResult(out item);
        item.GetDisplayName(0x80058000, out path);
        return path;
    }
}

// Makes everything ready once, without showing anything.
class Prepare : ApplicationContext
{
    public Prepare()
    {
        var wake = new System.Windows.Forms.Timer { Interval = 1, Enabled = true };
        wake.Tick += async (a, b) =>
        {
            wake.Dispose();
            try
            {
                Directory.CreateDirectory(Program.Data);
                var first = Process.Start(new ProcessStartInfo(Path.Combine(Program.Here, "python", "python.exe"), "-c \"import telenote\"") { UseShellExecute = false, CreateNoWindow = true });
                using (var form = new Form { ShowInTaskbar = false })
                {
                    var view = new WebView2 { Dock = DockStyle.Fill };
                    form.Controls.Add(view);
                    IntPtr made = form.Handle;
                    var work = Open(view);
                    await Task.WhenAny(work, Task.Delay(30000));
                }
                first.WaitForExit(10000);
            }
            catch (Exception) { }  // then the first start does it
            ExitThread();
        };
    }

    static async Task Open(WebView2 view)
    {
        await view.EnsureCoreWebView2Async(await Window.Browser());
        var done = new TaskCompletionSource<bool>();
        view.CoreWebView2.NavigationCompleted += (a, e) => done.TrySetResult(true);
        view.CoreWebView2.NavigateToString("<title>TopNote</title>");
        await done.Task;
    }
}

class Window : Form
{
    readonly WebView2 view = new WebView2 { Dock = DockStyle.Fill, Visible = false };
    readonly string token = NewToken(), looks = Path.Combine(Program.Data, "window.txt");
    readonly EventWaitHandle here;
    readonly Task<string> ready;
    readonly TaskCompletionSource<bool> saved = new TaskCompletionSource<bool>();
    Process engine;
    bool closing, shown;
    string trouble;
    FormWindowState before, last;
    NotifyIcon tray;
    double zoom = 1;

    // Ctrl+Shift+Space opens TopNote from any program, and hides it again.
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr window, int id, uint with, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr window, int id);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();

    public Window(EventWaitHandle call, EventWaitHandle here)
    {
        ready = Task.Run((Func<string>)Engine);  // the program and the window start side by side
        this.here = here;
        Text = "TopNote";
        Icon = new Icon(typeof(Window).Assembly.GetManifestResourceStream("icon.ico"), SystemInformation.IconSize);
        AutoScaleMode = AutoScaleMode.Dpi;
        BackColor = Color.FromArgb(0xf6, 0xef, 0xdf);
        MinimumSize = new Size(520, 400);
        BackgroundImage = Image.FromStream(typeof(Window).Assembly.GetManifestResourceStream("logo.png"));
        BackgroundImageLayout = ImageLayout.Center;
        Place();
        Controls.Add(view);
        ThreadPool.RegisterWaitForSingleObject(call, (a, b) => { try { BeginInvoke((Action)ComeUp); } catch (InvalidOperationException) { } }, null, -1, false);
        Load += (a, b) => Start();
        Resize += (a, b) => { if (WindowState != FormWindowState.Minimized) last = WindowState; };
        tray = new NotifyIcon { Text = "TopNote (Ctrl+Shift+Space)", Icon = new Icon(Icon, SystemInformation.SmallIconSize), Visible = true, ContextMenuStrip = new ContextMenuStrip() };
        tray.ContextMenuStrip.Items.Add("Open TopNote", null, (a, b) => ComeUp());
        tray.ContextMenuStrip.Items.Add("New note", null, (a, b) => { ComeUp(); if (shown) view.CoreWebView2.ExecuteScriptAsync("S.busy||fresh()"); });
        tray.ContextMenuStrip.Items.Add(new ToolStripSeparator());
        tray.ContextMenuStrip.Items.Add("Quit TopNote", null, (a, b) => Close());
        tray.MouseClick += (a, e) => { if (e.Button == MouseButtons.Left) ComeUp(); };
        tray.BalloonTipClicked += (a, b) => ComeUp();
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        bool got = RegisterHotKey(Handle, 1, 0x4000 | 0x2 | 0x4, 0x20);  // another program may have it: then only the icon opens TopNote
        Step(got ? "hotkey" : "no hotkey");
    }

    protected override void OnHandleDestroyed(EventArgs e)
    {
        UnregisterHotKey(Handle, 1);
        base.OnHandleDestroyed(e);
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x312 && !closing) { if (Visible && GetForegroundWindow() == Handle) PutAway(); else ComeUp(); }
        base.WndProc(ref m);
    }

    async void PutAway()  // hidden, still open: the icon beside the clock brings it back
    {
        if (!shown || closing) return;
        try { await view.CoreWebView2.ExecuteScriptAsync("save(true)"); } catch (Exception) { }
        if (!closing) Hide();
    }

    void Heard(string words)
    {
        if (words == "saved") saved.TrySetResult(true);
        else if (words == "hide") PutAway();
        else if (words == "show") ComeUp();
        else if (words == "top:1" || words == "top:0") TopMost = words == "top:1";
        else if (words.StartsWith("tell:") && words.Length < 90 && (!Visible || GetForegroundWindow() != Handle)) tray.ShowBalloonTip(5000, "TopNote", words.Substring(5), ToolTipIcon.None);
    }

    static void Step(string name)  // how long each part of starting takes, only for the test
    {
        if (Environment.GetEnvironmentVariable("TOPNOTE_TEST") != "1") return;
        lock (typeof(Window)) File.AppendAllText(Path.Combine(Program.Data, "steps.txt"), name + " " + (int)(DateTime.Now - Process.GetCurrentProcess().StartTime).TotalMilliseconds + "; ");
    }

    public static Task<CoreWebView2Environment> Browser()
    {
        var how = new CoreWebView2EnvironmentOptions();
        if (Environment.GetEnvironmentVariable("TOPNOTE_TEST") == "1") how.AdditionalBrowserArguments = "--remote-debugging-port=0";  // tests/app_check.py looks inside
        return CoreWebView2Environment.CreateAsync(null, Path.Combine(Program.Data, "window"), how);
    }

    static string NewToken()
    {
        var bytes = new byte[32];
        using (var r = RandomNumberGenerator.Create()) r.GetBytes(bytes);
        return Convert.ToBase64String(bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=');
    }

    void Place()  // where it was last time, if that is still on a screen
    {
        Rectangle room = Screen.PrimaryScreen.WorkingArea, spot = Rectangle.Empty;
        bool big = false;
        try
        {
            string[] n = File.ReadAllText(looks).Split(' ');
            spot = new Rectangle(int.Parse(n[0]), int.Parse(n[1]), int.Parse(n[2]), int.Parse(n[3]));
            big = n[4] == "1";
            if (n.Length > 5) zoom = Math.Max(0.5, Math.Min(3, int.Parse(n[5]) / 100.0));
        }
        catch (Exception) { }
        StartPosition = FormStartPosition.Manual;
        Rectangle on = Screen.FromRectangle(spot).WorkingArea;
        on.Intersect(spot);
        if (on.Width < 200 || on.Height < 150)
        {
            float scale = DeviceDpi / 96f;
            int w = Math.Min((int)(1120 * scale), room.Width - 40), h = Math.Min((int)(740 * scale), room.Height - 40);
            spot = new Rectangle(room.X + (room.Width - w) / 2, room.Y + (room.Height - h) / 2, w, h);
        }
        Bounds = spot;
        if (big) WindowState = last = FormWindowState.Maximized;
        if (Array.IndexOf(Environment.GetCommandLineArgs(), "--login") > 0) WindowState = FormWindowState.Minimized;  // the computer just started: wait in the taskbar
    }

    void ComeUp()
    {
        if (closing) return;
        here.Set();
        if (!Visible) Show();
        if (WindowState == FormWindowState.Minimized) WindowState = last;  // as big as it was
        Activate();
    }

    async void Start()
    {
        try
        {
            Step("window");
            var env = await Browser();
            Step("environment");
            await view.EnsureCoreWebView2Async(env);
            Step("view");
            var web = view.CoreWebView2;
            web.Settings.IsStatusBarEnabled = false;
            web.Settings.AreDefaultContextMenusEnabled = true;
            web.Settings.IsPasswordAutosaveEnabled = false;
            web.Settings.IsGeneralAutofillEnabled = false;
            web.WebMessageReceived += (a, e) => { if (e.Source.StartsWith("http://127.0.0.1:")) try { Heard(e.TryGetWebMessageAsString()); } catch (ArgumentException) { } };
            view.ZoomFactor = zoom;
            web.ContainsFullScreenElementChanged += (a, e) => FullScreen(web.ContainsFullScreenElement);
            web.ProcessFailed += (a, e) => { if (e.ProcessFailedKind == CoreWebView2ProcessFailedKind.RenderProcessExited) web.Reload(); };
            web.NavigationStarting += (a, e) =>  // this window shows TopNote only
            {
                if (!e.Uri.StartsWith("http://127.0.0.1:") && e.Uri != "about:blank") { e.Cancel = true; }
            };
            string address = await ready;
            if (closing) return;
            if (address == null) { Trouble(trouble ?? "TopNote did not start. Restart the computer, then try again."); return; }
            web.DOMContentLoaded += (a, e) => { if (!shown) { Step("page"); shown = true; view.Visible = true; view.Focus(); BackgroundImage = null; } };
            web.Navigate(address + "#" + token);
        }
        catch (WebView2RuntimeNotFoundException)
        {
            Trouble("TopNote needs Microsoft Edge WebView2. Get it free from Microsoft:\n\nhttps://go.microsoft.com/fwlink/p/?LinkId=2124703\n\nThen open TopNote again.");
        }
        catch (Exception e)
        {
            if (!closing) Trouble("TopNote did not start.\n\n" + e.Message);
        }
    }

    void Trouble(string words)
    {
        closing = true;
        MessageBox.Show(this, words, "TopNote", MessageBoxButtons.OK, MessageBoxIcon.Information);
        Close();
    }

    string Engine()
    {
        var how = new ProcessStartInfo(Path.Combine(Program.Here, "python", "python.exe"), "-u \"" + Path.Combine(Program.Here, "app", "telenote.py") + "\" --engine")
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Program.Data, StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true
        };
        how.EnvironmentVariables["PYTHONUTF8"] = "1";
        how.EnvironmentVariables["TOPNOTE_DATA"] = Program.Data;
        how.EnvironmentVariables["TOPNOTE_APP"] = Application.ExecutablePath;
        how.EnvironmentVariables["TELENOTE_TOKEN"] = token;
        var first = new TaskCompletionSource<string>();
        var p = new Process { StartInfo = how, EnableRaisingEvents = true };
        string log = Path.Combine(Program.Data, "problems.txt");
        try { File.Delete(log); } catch (IOException) { }
        p.OutputDataReceived += (a, e) =>
        {
            if (e.Data == null) { first.TrySetResult(null); return; }
            if (e.Data.StartsWith("ready ")) { Step("engine"); first.TrySetResult(e.Data.Substring(6)); }
            else if (e.Data.StartsWith("problem ")) { trouble = e.Data.Substring(8).Replace("\\n", "\n"); first.TrySetResult(null); }
        };
        p.ErrorDataReceived += (a, e) => { if (e.Data != null) try { File.AppendAllText(log, e.Data + "\r\n"); } catch (IOException) { } };
        p.Start();
        engine = p;
        p.BeginOutputReadLine();
        p.BeginErrorReadLine();
        return first.Task.Wait(60000) ? first.Task.Result : null;
    }

    void FullScreen(bool on)
    {
        if (on)
        {
            before = WindowState;
            WindowState = FormWindowState.Normal;
            FormBorderStyle = FormBorderStyle.None;
            WindowState = FormWindowState.Maximized;
        }
        else
        {
            FormBorderStyle = FormBorderStyle.Sizable;
            WindowState = before;
        }
    }

    protected override async void OnFormClosing(FormClosingEventArgs e)
    {
        base.OnFormClosing(e);
        if (closing || !shown) { closing = true; Finish(); return; }
        const string last = "try{S.pop&&S.pop.close()}catch(e){};save(true).finally(()=>chrome.webview.postMessage('saved'))";  // your last words first
        if (e.CloseReason == CloseReason.WindowsShutDown)  // the computer does not wait for us
        {
            closing = true;
            try { Keep(); } catch (Exception) { }
            var asked = view.CoreWebView2.ExecuteScriptAsync(last);
            for (var time = Stopwatch.StartNew(); !saved.Task.IsCompleted && time.ElapsedMilliseconds < 3000; Thread.Sleep(10)) Application.DoEvents();
            Finish();
            return;
        }
        e.Cancel = true;
        if (!Visible) ComeUp();  // it may have a question for you
        try
        {
            if (await view.CoreWebView2.ExecuteScriptAsync("!!S.busy") == "true" &&
                MessageBox.Show(this, "TopNote is still working on your note. Close it anyway?", "TopNote", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            if (closing) return;
            closing = true;
            Keep();
            await view.CoreWebView2.ExecuteScriptAsync(last);
            await Task.WhenAny(saved.Task, Task.Delay(4000));
        }
        catch (Exception) { closing = true; }
        Close();
    }

    void Keep()  // where the window is, and how big everything in it is
    {
        if (FormBorderStyle != FormBorderStyle.Sizable) return;
        Rectangle spot = WindowState == FormWindowState.Normal ? Bounds : RestoreBounds;
        File.WriteAllText(looks, spot.X + " " + spot.Y + " " + spot.Width + " " + spot.Height + " " + (last == FormWindowState.Maximized ? 1 : 0) + " " + (int)Math.Round(view.ZoomFactor * 100));
    }

    void Finish()
    {
        Hide();
        if (tray != null) { tray.Visible = false; tray.Dispose(); }
        var p = engine;
        if (p == null) return;
        try
        {
            p.StandardInput.Close();  // it finishes saving, closes its browser and stops
            if (!p.WaitForExit(20000)) p.Kill();
        }
        catch (Exception) { }
    }
}
