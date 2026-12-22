// A deliberately uncooperative engine, helper and grandchild. No headset,
// existing player process or real account participates in these tests.
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

static class JobFixture {
    static int Main(string[] args) {
        var current = Process.GetCurrentProcess();
        var exe = current.MainModule.FileName;
        var runtime = Path.GetDirectoryName(exe);
        var root = Path.GetDirectoryName(runtime);
        if (Directory.GetCurrentDirectory() != runtime ||
            Environment.GetEnvironmentVariable("APPDATA").TrimEnd('\\') != root ||
            Environment.GetEnvironmentVariable("LOCALAPPDATA").TrimEnd('\\') != Path.Combine(root, "user_data")) return 9;
        var role = args.Length == 1 ? args[0] : "engine";
        if (role == "engine") {
            if (args.Length != 3 || args[0] != "--" || args[1] != "--open-local" ||
                args[2] != Path.Combine(root, "Test 影片.mp4")) return 10;
        } else if (role != "helper" && role != "grandchild") return 11;
        File.WriteAllText(Path.Combine(root, role + ".pid"), current.Id.ToString());
        if (role != "grandchild") {
            Process.Start(new ProcessStartInfo(exe, role == "engine" ? "helper" : "grandchild") {
                UseShellExecute = false, CreateNoWindow = true
            }).Dispose();
        }
        for (int n = 0; n < 600; n++) {
            if (role == "engine" && File.Exists(Path.Combine(root, "finish"))) return 12;
            Thread.Sleep(50);
        }
        return 13;
    }
}
