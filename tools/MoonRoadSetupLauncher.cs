using System;
using System.Collections.Generic;
using System.Diagnostics;
#if MR_UNINSTALL
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;
using System.Security.Cryptography;
using System.Web.Script.Serialization;
using System.Text.RegularExpressions;
#endif
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Windows.Forms;

#if MR_UNINSTALL
[assembly: AssemblyTitle("MoonRoad Uninstall")]
[assembly: AssemblyDescription("MoonRoad uninstaller")]
#else
[assembly: AssemblyTitle("MoonRoad Setup")]
[assembly: AssemblyDescription("MoonRoad installer")]
#endif
[assembly: AssemblyProduct("MoonRoad")]
[assembly: AssemblyVersion("1.0.1.0")]
[assembly: AssemblyFileVersion("1.0.1.0")]
[assembly: AssemblyInformationalVersion("1.0.1")]

internal static class MoonRoadSetupLauncher
{
    private const string ResourceName = "MoonRoad.Setup.Bundle.zip";
    private const string Frontend = "moonroad_setup.exe";
#if !MR_UNINSTALL
    private const string Engine = "MoonRoad-Setup.exe";
    // Limited update handoff only. The existing installer engine still performs
    // all privileged validation and requires the ordinary user confirmation/UAC.
    private static string WaitForUpdateParent(string[] args)
    {
        if (args.Length != 4 || args[0] != "--mr-update" || (args[1] != "ru" && args[1] != "en") ||
            !System.Text.RegularExpressions.Regex.IsMatch(args[2], @"\A[1-9][0-9]{0,9}\z") ||
            !System.Text.RegularExpressions.Regex.IsMatch(args[3], @"\A[0-9a-f]{32}\z"))
            throw new InvalidOperationException("Invalid update handoff.");
        int pid;
        if (!Int32.TryParse(args[2], out pid) || pid == Process.GetCurrentProcess().Id)
            throw new InvalidOperationException("Invalid update parent.");
        string self = Path.GetFullPath(Assembly.GetExecutingAssembly().Location);
        string marker = self + ".ready";
        string eventName = @"Local\MoonRoad.Update." + args[3];
        using (var failed = System.Threading.EventWaitHandle.OpenExisting(eventName + ".Failed")) {
            try {
                using (var ready = System.Threading.EventWaitHandle.OpenExisting(eventName))
                using (var parent = Process.GetProcessById(pid))
                using (var current = Process.GetCurrentProcess()) {
                    CheckAncestors(Path.GetDirectoryName(self));
                    if (IsLink(self) || parent.Handle == IntPtr.Zero || parent.HasExited ||
                        parent.SessionId != current.SessionId ||
                        !String.Equals(Path.GetFileName(parent.MainModule.FileName), "MoonRoad.exe", StringComparison.OrdinalIgnoreCase) ||
                        File.Exists(marker) || Directory.Exists(marker) || ready.WaitOne(0) || failed.WaitOne(0))
                        throw new InvalidOperationException("Update parent or handoff differs.");
                    if (!ready.Set() || !parent.WaitForExit(60000) || parent.ExitCode != 0)
                        throw new InvalidOperationException("MoonRoad did not exit normally.");
                    if (!File.Exists(marker) || IsLink(marker) || new FileInfo(marker).Length != 32 ||
                        !String.Equals(File.ReadAllText(marker), args[3], StringComparison.Ordinal))
                        throw new InvalidOperationException("Update handoff was not committed.");
                    File.Delete(marker);
                    return args[1];
                }
            } catch { failed.Set(); throw; }
        }
    }
#endif
    private static readonly List<string> Files = new List<string>();
    private static readonly List<string> Dirs = new List<string>();
    private static bool IsLink(string path) { return (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0; }
    private static void CheckAncestors(string path)
    {
        for (DirectoryInfo d = new DirectoryInfo(path); d != null; d = d.Parent)
            if (!d.Exists || IsLink(d.FullName)) throw new IOException("Unsafe temporary directory.");
    }
    private static void EnsureDirectory(string root, string path)
    {
        if (String.Equals(root, path, StringComparison.OrdinalIgnoreCase)) return;
        EnsureDirectory(root, Path.GetDirectoryName(path));
        if (Directory.Exists(path)) {
            if (IsLink(path)) throw new IOException("Unsafe extracted directory.");
        } else {
            Directory.CreateDirectory(path);
            Dirs.Add(path);
        }
    }
    private static void Extract(string root)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(ResourceName)) {
            if (stream == null) throw new IOException("Installer bundle is missing.");
            using (var zip = new ZipArchive(stream, ZipArchiveMode.Read, false)) {
                foreach (ZipArchiveEntry entry in zip.Entries) {
                    string name = entry.FullName.Replace('\\', '/');
                    string[] parts = name.Split('/');
                    foreach (string part in parts) {
                        if (part.Length == 0 || part == "." || part == ".." || part.EndsWith(".") || part.EndsWith(" ") || part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                            throw new IOException("Invalid installer archive entry.");
                    }
                    string destination = Path.GetFullPath(Path.Combine(root, String.Join(Path.DirectorySeparatorChar.ToString(), parts)));
                    if (!destination.StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) || !seen.Add(destination))
                        throw new IOException("Duplicate or unsafe installer archive entry.");
                    EnsureDirectory(root, Path.GetDirectoryName(destination));
                    using (var file = new FileStream(destination, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                        Files.Add(destination);
                        using (Stream source = entry.Open()) source.CopyTo(file);
                        if (file.Length != entry.Length) throw new IOException("Incomplete installer extraction.");
                    }
                }
            }
        }
#if MR_UNINSTALL
        foreach (string file in new [] {Frontend, "flutter_windows.dll", @"data\icudtl.dat"}) {
#else
        foreach (string file in new [] {Frontend, Engine, "flutter_windows.dll", @"data\icudtl.dat"}) {
#endif
            if (!File.Exists(Path.Combine(root, file))) throw new IOException("Installer bundle is incomplete.");
        }
    }
    // Only delete the files and directories that this unelevated launcher created.
    // Leave evidence rather than traversing unexpected directories or links.
    private static void Cleanup(string root)
    {
        try {
            CheckAncestors(root);
            foreach (string file in Files) {
                CheckAncestors(Path.GetDirectoryName(file));
                if (File.Exists(file) && !IsLink(file)) File.Delete(file);
            }
            for (int i = Dirs.Count - 1; i >= 0; --i) {
                CheckAncestors(Dirs[i]);
                Directory.Delete(Dirs[i], false);
            }
            Directory.Delete(root, false);
        } catch { /* Do not replace the install result with a cleanup error. */ }
    }
#if MR_UNINSTALL
    // Flutter stays limited. Already elevated registered launches use only
    // the fixed-function native confirmation form and protected worker.
    private const uint ProcessQueryLimitedInformation = 0x1000;
    private const uint TokenQuery = 0x0008;
    private const uint TokenDuplicate = 0x0002;
    private const int TokenElevation = 20;
    private const string RegisteredName = "MoonRoad-Uninstall.exe";
    private const string WorkerName = "MoonRoadRemovalWorker.ps1";
    private const string RegistryPath = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1";
    [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
    [DllImport("user32.dll", SetLastError = true)] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool ProcessIdToSessionId(uint pid, out uint session);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", SetLastError = true)] private static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] private static extern bool GetTokenInformation(IntPtr token, int informationClass, out int value, uint size, out uint returned);
    private static void Need(bool condition, string message) {
        if (!condition) throw new InvalidOperationException(message);
    }
    private static string RegisteredSelf() {
        string self = Path.GetFullPath(Assembly.GetExecutingAssembly().Location);
        string dir = Path.GetDirectoryName(self);
        string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        Need(String.Equals(Path.GetDirectoryName(dir), Path.Combine(pf, @"MoonRoad-System\Uninstall"), StringComparison.OrdinalIgnoreCase) &&
             Regex.IsMatch(Path.GetFileName(dir), @"^[0-9a-f]{32}$") &&
             String.Equals(Path.GetFileName(self), RegisteredName, StringComparison.Ordinal), "Unexpected uninstaller location.");
        CheckAncestors(dir);
        AssertProtected(Path.Combine(pf, "MoonRoad-System"), true, true);
        AssertProtected(Path.Combine(pf, @"MoonRoad-System\Uninstall"), true, true);
        AssertProtected(dir, true, true); AssertProtected(self, false, true);
        using (var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
        using (var key = hklm.OpenSubKey(RegistryPath)) {
            Need(key != null && String.Equals(key.GetValue("DisplayName") as string, "MoonRoad", StringComparison.Ordinal) &&
                 String.Equals(key.GetValue("DisplayVersion") as string, "1.0.1", StringComparison.Ordinal) &&
                 String.Equals(key.GetValue("UninstallString") as string, "\"" + self + "\"", StringComparison.OrdinalIgnoreCase), "Uninstaller registration differs.");
        }
        return self;
    }
    private static void AssertProtected(string path, bool directory, bool allowUsers) {
        FileAttributes attr = File.GetAttributes(path);
        Need((attr & FileAttributes.ReparsePoint) == 0 && ((attr & FileAttributes.Directory) != 0) == directory, "Unsafe removal object: " + path);
        FileSystemSecurity acl = directory ? (FileSystemSecurity)Directory.GetAccessControl(path) : File.GetAccessControl(path);
        string owner = acl.GetOwner(typeof(SecurityIdentifier)).Value;
        Need(owner == "S-1-5-32-544" || owner == "S-1-5-18", "Unsafe removal owner.");
        var rules = acl.GetAccessRules(true, true, typeof(SecurityIdentifier));
        Need(rules.Count > 0, "Missing removal ACL.");
        foreach (FileSystemAccessRule rule in rules) {
            string sid = rule.IdentityReference.Value;
            Need(rule.AccessControlType == AccessControlType.Allow && (sid == "S-1-5-32-544" || sid == "S-1-5-18" || (allowUsers && sid == "S-1-5-32-545" && (((int)rule.FileSystemRights & ~0x1200a9) == 0))), "Untrusted removal write access.");
        }
    }
    private static string InteractiveSid(WindowsIdentity current, out uint session) {
        uint pid, shellSession;
        IntPtr shell = GetShellWindow();
        if (shell == IntPtr.Zero || GetWindowThreadProcessId(shell, out pid) == 0 || pid == 0)
            throw new InvalidOperationException("Interactive Windows shell is unavailable.");
        using (var process = Process.GetCurrentProcess()) {
            if (!ProcessIdToSessionId((uint)process.Id, out session) || !ProcessIdToSessionId(pid, out shellSession) || shellSession == 0 || shellSession != session)
                throw new InvalidOperationException("Interactive Windows session differs.");
        }
        using (var process = Process.GetProcessById((int)pid)) {
            Need(String.Equals(process.MainModule.FileName, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), StringComparison.OrdinalIgnoreCase), "Unexpected interactive shell.");
        }
        IntPtr hp = OpenProcess(ProcessQueryLimitedInformation, false, pid), token = IntPtr.Zero;
        try {
            if (hp == IntPtr.Zero || !OpenProcessToken(hp, TokenQuery | TokenDuplicate, out token)) throw new Win32Exception(Marshal.GetLastWin32Error());
            int elevated; uint returned;
            if (!GetTokenInformation(token, TokenElevation, out elevated, 4, out returned)) throw new Win32Exception(Marshal.GetLastWin32Error());
            using (var desktop = new WindowsIdentity(token)) {
                Need(current.User != null && desktop.User != null && current.User.Equals(desktop.User) && elevated == 0 && !new WindowsPrincipal(desktop).IsInRole(WindowsBuiltInRole.Administrator), "The desktop user is different or elevated. Open the uninstaller as the signed-in user.");
                return desktop.User.Value;
            }
        } finally { if (token != IntPtr.Zero) CloseHandle(token); if (hp != IntPtr.Zero) CloseHandle(hp); }
    }
    // Elevated entry is only used when Windows has already requested consent.
    // Never extract or execute the Flutter bundle with an elevated token.
    private static int ConfirmElevatedRemoval(WindowsIdentity current, string[] args) {
        Need(args.Length == 0, "Unexpected elevated uninstall arguments.");
        RegisteredSelf(); uint session; InteractiveSid(current, out session);
        Environment.CurrentDirectory = Environment.SystemDirectory;
        bool english = !System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName.Equals("ru", StringComparison.OrdinalIgnoreCase);
        int result = 0; bool busy = false; bool attempted = false;
        ProcessStartInfo cleanup = null;
        using (var form = new Form())
        using (var worker = new BackgroundWorker()) {
            var title = new Label(); var description = new Label(); var purge = new CheckBox();
            var remove = new Button(); var cancel = new Button(); var language = new Button();
            var progress = new ProgressBar();
            form.Text = "MoonRoad"; form.StartPosition = FormStartPosition.CenterScreen;
            form.FormBorderStyle = FormBorderStyle.FixedDialog; form.MaximizeBox = false; form.MinimizeBox = false;
            form.AutoScaleMode = AutoScaleMode.Dpi; form.ClientSize = new System.Drawing.Size(526, 320);
            form.BackColor = System.Drawing.Color.FromArgb(12, 16, 27); form.ForeColor = System.Drawing.Color.FromArgb(232, 237, 255);
            form.Font = new System.Drawing.Font("Segoe UI", 10F);
            title.Font = new System.Drawing.Font(form.Font.FontFamily, 17F, System.Drawing.FontStyle.Bold);
            title.SetBounds(24, 22, 400, 40); description.SetBounds(24, 82, 478, 83);
            purge.SetBounds(24, 174, 478, 44); progress.SetBounds(24, 229, 478, 12);
            language.SetBounds(450, 25, 52, 30); remove.SetBounds(24, 258, 228, 40); cancel.SetBounds(264, 258, 238, 40);
            foreach (Button button in new [] {remove, cancel, language}) {
                button.FlatStyle = FlatStyle.Flat; button.BackColor = System.Drawing.Color.FromArgb(35, 44, 71); button.ForeColor = form.ForeColor;
            }
            progress.Style = ProgressBarStyle.Marquee; progress.MarqueeAnimationSpeed = 30; progress.Visible = false;
            form.Controls.AddRange(new Control[] {title, description, purge, progress, remove, cancel, language});
            // Cancel is the default; deletion requires an explicit button click.
            form.CancelButton = cancel;
            Action refresh = delegate {
                title.Text = english ? "Uninstall MoonRoad" : "Удаление MoonRoad";
                language.Text = english ? "EN" : "RU";
                description.Text = english ? "Exit MoonRoad from the tray first. The application and its service will be removed. Settings are kept unless selected below." : "Сначала закройте MoonRoad через трей. Приложение и служба будут удалены. Настройки сохранятся, если не отметить пункт ниже.";
                purge.Text = english ? "Remove settings, profiles and subscriptions" : "Удалить настройки, профили и подписки";
                remove.Text = english ? "Uninstall" : "Удалить"; cancel.Text = english ? "Cancel" : "Отмена";
            };
            refresh(); purge.Checked = false;
            language.Click += delegate { if (!busy && !attempted) { english = !english; refresh(); } };
            cancel.Click += delegate { if (!busy) form.Close(); };
            form.FormClosing += delegate(object sender, FormClosingEventArgs e) { if (busy) e.Cancel = true; };
            worker.DoWork += delegate(object sender, DoWorkEventArgs e) {
                // Acquire a thread-local WindowsIdentity; no GUI input supplies paths or code.
                using (var identity = WindowsIdentity.GetCurrent()) e.Result = RunRemovalCore(identity, (string[])e.Argument, out cleanup);
            };
            worker.RunWorkerCompleted += delegate(object sender, RunWorkerCompletedEventArgs e) {
                busy = false; progress.Visible = false; cancel.Enabled = true;
                cancel.Text = english ? "Close" : "Закрыть";
                result = e.Error == null ? (int)e.Result : 1;
                title.Text = result == 0 ? (english ? "MoonRoad removed" : "MoonRoad удалён") : (english ? "Removal incomplete" : "Удаление не завершено");
                description.Text = result == 0 ? (english ? "Close this window to finish cleanup of the protected uninstaller." : "Закройте окно, чтобы завершить очистку защищённого деинсталлятора.") : (english ? "Review the protected removal log before retrying. Exit code: " : "Проверьте журнал удаления перед повторной попыткой. Код: ") + result;
                if (e.Error != null) MessageBox.Show(form, e.Error.Message, "MoonRoad Uninstall", MessageBoxButtons.OK, MessageBoxIcon.Error);
            };
            remove.Click += delegate {
                if (busy || attempted) return;
                attempted = true; busy = true; remove.Enabled = false; cancel.Enabled = false; purge.Enabled = false; language.Enabled = false;
                progress.Visible = true;
                description.Text = english ? "Removing MoonRoad. Keep this window open." : "Выполняется удаление MoonRoad. Не закрывайте окно.";
                worker.RunWorkerAsync(new string[] {"--mr-remove", purge.Checked ? "yes" : "no", english ? "english" : "russian"});
            };
            form.Shown += delegate { cancel.Focus(); };
            form.ShowDialog();
        }
        if (result == 0 && cleanup != null) StartRemovalCleanup(cleanup);
        return result;
    }
    private static void ScheduleTemporaryHostCleanup() {
        // The copied host cannot delete its own mapped executable. A fixed,
        // unelevated system PowerShell process removes just that file and empty root.
        try {
            using (var identity = WindowsIdentity.GetCurrent())
                if (new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator)) return;
            string self = Path.GetFullPath(Assembly.GetExecutingAssembly().Location);
            string dir = Path.GetDirectoryName(self), temp = Path.GetFullPath(Path.GetTempPath()).TrimEnd('\\');
            if (!String.Equals(Path.GetDirectoryName(dir), temp, StringComparison.OrdinalIgnoreCase) ||
                !Regex.IsMatch(Path.GetFileName(dir), @"^MoonRoad-Setup-[0-9a-f]{32}$") ||
                !String.Equals(Path.GetFileName(self), "UninstallHost.exe", StringComparison.Ordinal)) return;
            CheckAncestors(dir); if (IsLink(self)) return;
            string encodedPath = Convert.ToBase64String(Encoding.Unicode.GetBytes(self));
            string digest = Digest(self);
            int pid; long ticks;
            using (var me = Process.GetCurrentProcess()) { pid = me.Id; ticks = me.StartTime.ToUniversalTime().Ticks; }
            // All inserted values are base64, hex, or invariant decimal, never shell syntax.
            string script = "$ErrorActionPreference='Stop';" +
                "$p=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String('" + encodedPath + "'));" +
                "$idToWait=" + pid.ToString(System.Globalization.CultureInfo.InvariantCulture) + ";" +
                "$ticks=" + ticks.ToString(System.Globalization.CultureInfo.InvariantCulture) + "L;" +
                "$expected='" + digest + "';" +
                "$proc=Get-Process -Id $idToWait -ErrorAction SilentlyContinue;" +
                "if($null -ne $proc -and $proc.StartTime.ToUniversalTime().Ticks -eq $ticks){if($proc.Path -ine $p -or !$proc.WaitForExit(30000)){exit 1}};" +
                "$d=[IO.Path]::GetDirectoryName($p);$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\\');" +
                "if([IO.Path]::GetDirectoryName($d) -ine $temp -or [IO.Path]::GetFileName($d) -cnotmatch '^MoonRoad-Setup-[0-9a-f]{32}$' -or [IO.Path]::GetFileName($p) -cne 'UninstallHost.exe'){exit 1};" +
                "for($a=[IO.DirectoryInfo]::new($d);$null -ne $a;$a=$a.Parent){if(!$a.Exists -or ($a.Attributes -band [IO.FileAttributes]::ReparsePoint)){exit 1}};" +
                "$f=Get-Item -LiteralPath $p -Force;if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or @(Get-ChildItem -LiteralPath $d -Force).Count -ne 1 -or (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ine $expected){exit 1};" +
                "[IO.File]::Delete($p);[IO.Directory]::Delete($d,$false)";
            string ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var info = new ProcessStartInfo(ps, "-NoLogo -NoProfile -NonInteractive -EncodedCommand " + Convert.ToBase64String(Encoding.Unicode.GetBytes(script)));
            info.WorkingDirectory = Environment.SystemDirectory; info.UseShellExecute = false; info.CreateNoWindow = true;
            info.EnvironmentVariables["PSModulePath"] = Path.Combine(Path.GetDirectoryName(ps), "Modules");
            using (var child = Process.Start(info)) { if (child == null) return; }
        } catch { /* Leave unexpected or locked user artifacts alone. */ }
    }
    private static string Digest(string path) {
        using (var sha = SHA256.Create()) using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
    }
    private static string StringValue(Dictionary<string, object> data, string key) {
        object value;
        if (!data.TryGetValue(key, out value) || !(value is string)) throw new InvalidOperationException("Missing receipt field: " + key);
        return (string)value;
    }
    private static string HashValue(Dictionary<string, object> data, string key) {
        string value = StringValue(data, key); Need(Regex.IsMatch(value, "^[0-9a-f]{64}$"), "Invalid digest: " + key); return value;
    }
    private static Dictionary<string, object> FindRecord(Dictionary<string, object> receipt, string key, string relative) {
        Dictionary<string, object> found = null;
        foreach (object value in (object[])receipt[key]) {
            var record = (Dictionary<string, object>)value;
            if (StringValue(record, "relative") == relative) { Need(found == null, "Duplicate removal record."); found = record; }
        }
        Need(found != null, "Missing removal record: " + relative); return found;
    }
    private static string QuotePath(string path) {
        Need(!String.IsNullOrEmpty(path) && path.IndexOfAny(new char[] {'"', '\r', '\n', '\0'}) < 0 && !path.EndsWith("\\"), "Unsafe removal argument.");
        return "\"" + path + "\"";
    }
    private static ProcessStartInfo WorkerInfo(string worker, string app, string native, string serviceHash, string appHash, string mode) {
        string ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var info = new ProcessStartInfo(ps, "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File " + QuotePath(worker) + " -AppDir " + QuotePath(app) + " -Uninstaller " + QuotePath(native) + " -ServiceHash " + serviceHash + " -AppHash " + appHash + " -Purge " + mode);
        info.UseShellExecute = false; info.CreateNoWindow = true; info.WorkingDirectory = Environment.SystemDirectory; return info;
    }
    private static int RunRemovalCore(WindowsIdentity current, string[] args, out ProcessStartInfo cleanup) {
        cleanup = null;
        Need(args.Length == 3 && args[0] == "--mr-remove" && (args[1] == "yes" || args[1] == "no") && (args[2] == "russian" || args[2] == "english"), "Invalid removal arguments.");
        string self = RegisteredSelf(); uint session; string sid = InteractiveSid(current, out session);
        string dir = Path.GetDirectoryName(self), id = Path.GetFileName(dir);
        string coordinator = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"MoonRoad-System\Installer");
        AssertProtected(coordinator, true, false);
        string receiptFile = Path.Combine(coordinator, "app-committed-" + id + ".json");
        AssertProtected(receiptFile, false, false); Need(new FileInfo(receiptFile).Length <= 1048576, "Removal receipt is too large.");
        var receipt = (Dictionary<string, object>)new JavaScriptSerializer().DeserializeObject(File.ReadAllText(receiptFile, Encoding.UTF8));
        Need(StringValue(receipt, "id") == id && StringValue(receipt, "sid") == sid && String.Equals(StringValue(receipt, "frontendPath"), self, StringComparison.OrdinalIgnoreCase), "Removal receipt identity differs.");
        string native = StringValue(receipt, "path"), app = StringValue(receipt, "root");
        Need(String.Equals(Path.GetDirectoryName(native), dir, StringComparison.OrdinalIgnoreCase) && Regex.IsMatch(Path.GetFileName(native), @"^unins[0-9]{3}\.exe$") && String.Equals(Path.GetFullPath(app), app, StringComparison.OrdinalIgnoreCase), "Invalid removal receipt paths.");
        using (var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
        using (var key = hklm.OpenSubKey(RegistryPath)) {
            Need(key != null && String.Equals((key.GetValue("InstallLocation") as string ?? "").TrimEnd('\\'), app, StringComparison.OrdinalIgnoreCase) && String.Equals(key.GetValue("MoonRoadNativeUninstaller") as string, native, StringComparison.OrdinalIgnoreCase) && String.Equals(key.GetValue("MoonRoadNativeUninstallerSha256") as string, HashValue(receipt,"sha256"), StringComparison.Ordinal), "Removal registration changed.");
        }
        string worker = Path.Combine(dir, WorkerName); AssertProtected(worker, false, true);
        Need(Digest(self) == HashValue(receipt, "frontendHash") && Digest(worker) == HashValue(FindRecord(receipt, "uninstallTree", WorkerName), "sha256"), "Removal executable or worker digest differs.");
        string serviceHash = HashValue(receipt, "serviceHash"), appHash = HashValue(FindRecord(receipt, "tree", "MoonRoad.exe"), "sha256");
        string logPath = Path.Combine(coordinator, "removal-" + id + "-" + Guid.NewGuid().ToString("N") + ".log");
        var info = WorkerInfo(worker, app, native, serviceHash, appHash, args[1]);
        info.RedirectStandardOutput = true; info.RedirectStandardError = true;
        info.StandardOutputEncoding = new UTF8Encoding(false); info.StandardErrorEncoding = new UTF8Encoding(false);
        int result;
        using (var log = new StreamWriter(new FileStream(logPath, FileMode.CreateNew, FileAccess.Write, FileShare.Read), new UTF8Encoding(false)))
        using (var child = Process.Start(info)) {
            Need(child != null, "Unable to start the protected removal worker.");
            var output = child.StandardOutput.ReadToEndAsync(); var error = child.StandardError.ReadToEndAsync();
            child.WaitForExit(); log.WriteLine(output.GetAwaiter().GetResult()); log.WriteLine(error.GetAwaiter().GetResult());
            result = child.ExitCode; log.WriteLine("Exit code: " + result);
        }
        if (result != 0) return result;
        // A separate verified worker waits for this executable to exit before
        // deleting the protected removal artifacts. No user-writable code is run.
        cleanup = WorkerInfo(worker, app, native, serviceHash, appHash, "cleanup");
        using (var me = Process.GetCurrentProcess()) cleanup.Arguments += " -BrokerPid " + me.Id + " -BrokerStart " + me.StartTime.ToUniversalTime().Ticks;
        return 0;
    }
    private static void StartRemovalCleanup(ProcessStartInfo cleanup) {
        Need(cleanup != null, "Missing removal cleanup request.");
        using (var child = Process.Start(cleanup)) Need(child != null, "Unable to start removal cleanup.");
    }
    private static int RunRemoval(WindowsIdentity current, string[] args) {
        ProcessStartInfo cleanup;
        int result = RunRemovalCore(current, args, out cleanup);
        if (result == 0) StartRemovalCleanup(cleanup);
        return result;
    }
#endif
    [STAThread]
    private static int Main(string[] args)
    {
        string root = null;
#if !MR_UNINSTALL
        string updateLanguage = null;
#endif
        bool started = false, normalExit = false;
        try {
            using (var id = WindowsIdentity.GetCurrent()) {
                if (new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator)) {
#if MR_UNINSTALL
                    if (args.Length != 0 && args[0] == "--mr-remove") return RunRemoval(id, args);
                    return ConfirmElevatedRemoval(id, args);
#else
                    throw new InvalidOperationException("Run MoonRoad Setup normally, not as administrator. The installer will request elevation when needed.");
#endif
                }
#if MR_UNINSTALL
                if (args.Length != 0 && !(args.Length == 1 && args[0] == "--mr-host")) throw new InvalidOperationException("Unexpected uninstall arguments.");
#else
                if (args.Length != 0) updateLanguage = WaitForUpdateParent(args);
#endif
                string temp = Path.GetFullPath(Path.GetTempPath());
                CheckAncestors(temp);
                string candidate = Path.Combine(temp, "MoonRoad-Setup-" + Guid.NewGuid().ToString("N"));
                if (Directory.Exists(candidate) || File.Exists(candidate)) throw new IOException("Temporary directory already exists.");
                var acl = new DirectorySecurity();
                acl.SetAccessRuleProtection(true, false);
                foreach (SecurityIdentifier sid in new [] {id.User, new SecurityIdentifier(WellKnownSidType.LocalSystemSid, null), new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null)}) {
                    acl.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
                }
                Directory.CreateDirectory(candidate, acl);
                root = candidate;
            }
            CheckAncestors(root);
#if MR_UNINSTALL
            if (args.Length != 1 || args[0] != "--mr-host") {
                string host = Path.Combine(root, "UninstallHost.exe");
                File.Copy(Assembly.GetExecutingAssembly().Location, host, false);
                Files.Add(host);
                var hostInfo = new ProcessStartInfo(host, "--mr-host");
                hostInfo.WorkingDirectory = root;
                hostInfo.UseShellExecute = false;
                using (var child = Process.Start(hostInfo)) {
                    if (child == null) throw new IOException("Unable to open MoonRoad Uninstall.");
                    started = true;
                    // The installed wrapper must exit before the protected removal can delete it.
                    // Temporary host stays in the user temp directory, not Program Files.
                    return 0;
                }
            }
#endif
            Extract(root);
            var info = new ProcessStartInfo(Path.Combine(root, Frontend));
            info.WorkingDirectory = root;
            info.UseShellExecute = false;
#if !MR_UNINSTALL
            if (updateLanguage != null) info.EnvironmentVariables["MOONROAD_SETUP_LANGUAGE"] = updateLanguage;
#endif
            using (var process = Process.Start(info)) {
                if (process == null) throw new IOException("Unable to open MoonRoad Setup.");
                started = true;
                process.WaitForExit();
                normalExit = process.ExitCode == 0;
                return process.ExitCode;
            }
        } catch (Exception ex) {
#if MR_UNINSTALL
            MessageBox.Show(ex.Message, "MoonRoad Uninstall", MessageBoxButtons.OK, MessageBoxIcon.Error);
#else
            MessageBox.Show(ex.Message, "MoonRoad Setup", MessageBoxButtons.OK, MessageBoxIcon.Error);
#endif
            return 1;
        } finally {
            if (root != null && (!started || normalExit)) Cleanup(root);
#if MR_UNINSTALL
            if (args.Length == 1 && args[0] == "--mr-host" && (!started || normalExit)) ScheduleTemporaryHostCleanup();
#endif
        }
    }
}
