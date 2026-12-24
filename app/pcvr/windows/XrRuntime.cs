using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;

// Windows names one OpenXR runtime for every program. A headset that reaches this PC through SteamVR
// is unknown to the others, so when that one fails and SteamVR is open, the player is started again
// with SteamVR's. Only the player's own environment changes, never the system's choice.
internal static class XrRuntime {
    // Exit codes of start.gd.
    public const int TrySteam = 20, Retry = 21;
    // Present while the player shows why it could not start. Taking it away asks for another try.
    public const string Waiting = "pcvr-waiting";
    const string Chosen = "XR_RUNTIME_JSON", Used = "THRU3D_PCVR_RUNTIME", Steam = "THRU3D_PCVR_STEAMVR";

    [DllImport("kernel32.dll", SetLastError=true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder path, ref int size);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    // The OpenXR loader ignores the environment of a program with administrator rights.
    static bool Elevated() {
        using (var identity = WindowsIdentity.GetCurrent())
            return new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
    }

    static string Standard(string chosen, bool elevated) {
        if (!elevated && !String.IsNullOrEmpty(chosen)) return chosen;
        try {
            using (var root = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64))
            using (var key = root.OpenSubKey(@"SOFTWARE\Khronos\OpenXR\1"))
                return key == null ? "" : key.GetValue("ActiveRuntime") as string ?? "";
        } catch (Exception error) {
            if (error is IOException || error is UnauthorizedAccessException || error is System.Security.SecurityException) return "";
            throw;
        }
    }

    // Asked of the running server: Steam can be installed anywhere, and more than once.
    static string OpenSteam() {
        foreach (var server in Process.GetProcessesByName("vrserver")) using (server) {
            IntPtr handle = OpenProcess(0x1000, false, server.Id); // limited information, also of an elevated one
            if (handle == IntPtr.Zero) continue;
            try {
                int size = 32768;
                var path = new StringBuilder(size);
                if (!QueryFullProcessImageNameW(handle, 0, path, ref size)) continue;
                // SteamVR\bin\win64\vrserver.exe
                string manifest = Path.GetFullPath(Path.Combine(Path.GetDirectoryName(path.ToString()), @"..\..\steamxr_win64.json"));
                if (File.Exists(manifest)) return manifest;
            } finally { CloseHandle(handle); }
        }
        return "";
    }

    static bool Same(string left, string right) {
        try { return String.Equals(Path.GetFullPath(left), Path.GetFullPath(right), StringComparison.OrdinalIgnoreCase); }
        catch (Exception error) {
            if (error is ArgumentException || error is NotSupportedException || error is PathTooLongException) return false;
            throw;
        }
    }

    // Runs the player until it is closed for good. SteamVR is looked up anew each time: it may be opened in between.
    public static int Run(string data, Func<int> player) {
        string chosen = Environment.GetEnvironmentVariable(Chosen);
        bool elevated = Elevated(), steam = false;
        while (true) {
            string standard = Standard(chosen, elevated), open = OpenSteam();
            bool other = open.Length != 0 && !Same(open, standard);
            steam &= other && !elevated;
            Environment.SetEnvironmentVariable(Chosen, steam ? open : chosen);
            Environment.SetEnvironmentVariable(Used, steam ? open : standard);
            Environment.SetEnvironmentVariable(Steam, steam ? "used" : !other ? null : elevated ? "blocked" : "switch");
            Release(data);
            int code = player();
            if (code == TrySteam && !steam) steam = true;
            else if (code == Retry) steam = false;
            else return code;
        }
    }

    // True when a player was waiting with its message.
    public static bool Release(string data) {
        string path = Path.Combine(data, Waiting);
        try {
            if (!File.Exists(path)) return false;
            File.Delete(path);
            return true;
        } catch (IOException) { return false; }
        catch (UnauthorizedAccessException) { return false; }
    }
}
