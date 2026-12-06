// Copyright (C) 2026 MaxiYuma
// SPDX-License-Identifier: GPL-3.0-only
// User-side convenience entrypoint. Never perform removal or request elevation.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;

internal static class UninstallEntry {
    private const string RegistryPath = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{E6BD3872-2C9A-4A78-BD3F-467D2F129AB5}_is1";
    private static bool Same(string a, string b) { return String.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

    // Accept only the fixed registered frontend of this installation. Never
    // parse or execute an arbitrary registry command or accept caller arguments.
    internal static string ResolveTarget(string pf, string app, string location, string command) {
        if (String.IsNullOrEmpty(pf) || String.IsNullOrEmpty(app) || String.IsNullOrEmpty(location) || String.IsNullOrEmpty(command)) return null;
        if (!Same(location.TrimEnd('\\'), app) || command.Length < 3 || command[0] != '"' || command[command.Length-1] != '"') return null;
        string target = command.Substring(1, command.Length-2);
        string prefix = pf.TrimEnd('\\') + "\\";
        if (!target.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) return null;
        string relative = target.Substring(prefix.Length);
        if (!Regex.IsMatch(relative, @"\AMoonRoad-System\\Uninstall\\[0-9a-f]{32}\\MoonRoad-Uninstall\.exe\z", RegexOptions.CultureInvariant)) return null;
        return target;
    }

    private static void Plain(string path, bool directory) {
        FileAttributes attr = File.GetAttributes(path);
        if ((attr & FileAttributes.ReparsePoint) != 0 || ((attr & FileAttributes.Directory) != 0) != directory)
            throw new InvalidOperationException();
    }
    private static void Protected(string path, bool directory) {
        Plain(path, directory);
        FileSystemSecurity acl = directory ? (FileSystemSecurity)Directory.GetAccessControl(path) : File.GetAccessControl(path);
        string owner = acl.GetOwner(typeof(SecurityIdentifier)).Value;
        if (owner != "S-1-5-32-544" && owner != "S-1-5-18") throw new InvalidOperationException();
        var rules = acl.GetAccessRules(true, true, typeof(SecurityIdentifier));
        if (rules.Count == 0) throw new InvalidOperationException();
        foreach (FileSystemAccessRule rule in rules) {
            string sid = rule.IdentityReference.Value;
            if (rule.AccessControlType != AccessControlType.Allow ||
                (sid != "S-1-5-32-544" && sid != "S-1-5-18" &&
                 (sid != "S-1-5-32-545" || (((int)rule.FileSystemRights & ~0x1200a9) != 0))))
                throw new InvalidOperationException();
        }
    }
    private static void ValidateTarget(string target) {
        string dir = Path.GetDirectoryName(target);
        for (DirectoryInfo parent = new DirectoryInfo(dir); parent != null; parent = parent.Parent)
            Plain(parent.FullName, true);
        Protected(Path.GetDirectoryName(Path.GetDirectoryName(dir)), true);
        Protected(Path.GetDirectoryName(dir), true);
        Protected(dir, true);
        Protected(target, false);
    }
    private static string RegisteredTarget() {
        string app = Path.GetDirectoryName(Path.GetFullPath(Assembly.GetExecutingAssembly().Location));
        string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        using (var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
        using (var key = hklm.OpenSubKey(RegistryPath, false)) {
            if (key == null || !String.Equals(key.GetValue("DisplayName") as string, "MoonRoad", StringComparison.Ordinal) ||
                !String.Equals(key.GetValue("Publisher") as string, "MoonRoad", StringComparison.Ordinal)) throw new InvalidOperationException();
            string target = ResolveTarget(pf, app, key.GetValue("InstallLocation", null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string,
                key.GetValue("UninstallString", null, RegistryValueOptions.DoNotExpandEnvironmentNames) as string);
            if (target == null) throw new InvalidOperationException();
            ValidateTarget(target);
            return target;
        }
    }
    [STAThread]
    private static int Main(string[] args) {
        try {
            if (args.Length != 0 || !Environment.Is64BitProcess || Process.GetCurrentProcess().SessionId == 0) throw new InvalidOperationException();
            using (var identity = WindowsIdentity.GetCurrent()) {
                if (identity.IsSystem || new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator)) throw new InvalidOperationException();
            }
            string target = RegisteredTarget();
            var info = new ProcessStartInfo(target);
            info.WorkingDirectory = Path.GetDirectoryName(target);
            info.UseShellExecute = false;
            // Return immediately so the installer can later remove this file.
            using (var child = Process.Start(info)) { if (child == null) throw new InvalidOperationException(); }
            return 0;
        } catch {
            bool ru = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru";
            MessageBox.Show(ru ? "Не удалось открыть деинсталлятор. Запустите удаление MoonRoad через параметры Windows от обычного пользователя." :
                "Unable to open the uninstaller. Uninstall MoonRoad from Windows Settings as the signed-in user.", "MoonRoad", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
#if MR_ENTRY_TEST
internal static class UninstallEntryTest {
    private static void Check(bool condition) { if (!condition) throw new Exception("Uninstall entry policy test failed."); }
    private static int Main() {
        string pf = @"C:\Program Files", app = @"G:\MoonRoad", id = new string('a', 32);
        string target = pf + @"\MoonRoad-System\Uninstall\" + id + @"\MoonRoad-Uninstall.exe";
        string cmd = "\"" + target + "\"";
        Check(UninstallEntry.ResolveTarget(pf, app, app + "\\", cmd) == target);
        Check(UninstallEntry.ResolveTarget(pf, app, @"g:\moonroad", cmd) == target);
        Check(UninstallEntry.ResolveTarget(pf, @"C:\Program Files\MoonRoad", @"C:\Program Files\MoonRoad\", cmd) == target);
        foreach (string bad in new string[] { null, "", target, cmd + " /SILENT", "\"" + target + " --mr-remove\"", "\"" + target.Replace("Program Files", "Program FilesX") + "\"", "\"" + target.Replace(id, "..") + "\"", "\"" + target.Replace(id, new string('g',32)) + "\"", "\"" + target.Replace("MoonRoad-Uninstall.exe", "unins000.exe") + "\"", "\"" + app + @"\Uninstall.exe" + "\"", "\"" + target.Replace(id, id + @"\..\" + id) + "\"" })
            Check(UninstallEntry.ResolveTarget(pf, app, app, bad) == null);
        Check(UninstallEntry.ResolveTarget(pf, app, @"D:\MoonRoad", cmd) == null);
        Console.WriteLine("PASS: UNINSTALL ENTRY TARGET POLICY (15 cases)");
        return 0;
    }
}
#endif
