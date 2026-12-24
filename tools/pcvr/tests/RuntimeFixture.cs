// Stands for the engine, and under the name vrserver.exe for an open SteamVR. The engine writes down
// the OpenXR choice it was started with and leaves with the next exit code of plan.txt.
using System;
using System.Diagnostics;
using System.IO;
using System.Threading;

static class RuntimeFixture {
    static int Main(string[] args) {
        var exe = Process.GetCurrentProcess().MainModule.FileName;
        if (Path.GetFileName(exe).Equals("vrserver.exe", StringComparison.OrdinalIgnoreCase)) {
            Thread.Sleep(60000);
            return 0;
        }
        var root = Path.GetDirectoryName(Path.GetDirectoryName(exe));
        var runs = Path.Combine(root, "runs.txt");
        int run = File.Exists(runs) ? File.ReadAllLines(runs).Length : 0;
        File.AppendAllText(runs, String.Join("|", Environment.GetEnvironmentVariable("XR_RUNTIME_JSON"),
            Environment.GetEnvironmentVariable("THRU3D_PCVR_RUNTIME"), Environment.GetEnvironmentVariable("THRU3D_PCVR_STEAMVR"),
            String.Join(" ", args)) + "\n");
        var step = File.ReadAllLines(Path.Combine(root, "plan.txt"))[run];
        if (step == "wait") { // the message, until the launcher is started again
            var mark = Path.Combine(root, "user_data", "pcvr-waiting");
            File.WriteAllText(mark, "");
            for (int n = 0; n < 200 && File.Exists(mark); n++) Thread.Sleep(50);
            return File.Exists(mark) ? 9 : 21;
        }
        return Int32.Parse(step);
    }
}
