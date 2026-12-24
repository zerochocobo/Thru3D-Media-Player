using System;
using System.IO;
using System.ComponentModel;
using System.Windows.Forms;
using System.Text;

// The launcher sets the portable root for this process tree only.
static class Launcher {
    static string Local(string en, string zh, string traditional, string ja) {
        var culture = System.Globalization.CultureInfo.CurrentUICulture;
        if (culture.TwoLetterISOLanguageName == "ja") return ja;
        if (culture.TwoLetterISOLanguageName != "zh") return en;
        for (; culture.Name.Length != 0; culture = culture.Parent) {
            switch (culture.Name) {
                case "zh-Hant": case "zh-CHT": case "zh-TW": case "zh-HK": case "zh-MO": return traditional;
                case "zh-Hans": return zh;
            }
        }
        return zh;
    }
    static string Quote(string arg) {
        StringBuilder result = new StringBuilder("\"");
        int slashes = 0;
        foreach (char c in arg) {
            if (c == '\\') { ++slashes; continue; }
            result.Append('\\', c == '"' ? 2 * slashes + 1 : slashes);
            slashes = 0;
            result.Append(c);
        }
        return result.Append('\\', 2 * slashes).Append('"').ToString();
    }
    [STAThread] static int Main(string[] args) {
        string home = AppDomain.CurrentDomain.BaseDirectory;
        string token;
        using (var hash = System.Security.Cryptography.SHA256.Create()) {
            token = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(
                Path.GetFullPath(home).TrimEnd('\\', '/').ToUpperInvariant())));
        }
        bool created;
        using (var instance = new System.Threading.Mutex(false, @"Local\Thru3D-PCVR-" + token, out created)) {
            if (!created) {
                // Starting it again while it says that no headset answered means: try again.
                if (args.Length == 0 && XrRuntime.Release(Path.Combine(home, "user_data"))) return 0;
                MessageBox.Show(Local("Thru3D is already running in this folder.", "此目录的播放器已启动。",
                "此資料夾的播放器已啟動。", "このフォルダーのプレーヤーは既に起動しています。"), "Thru3D");
                return 4;
            }
            return Run(home, args);
        }
    }
    static bool LegacyFile(string file) {
        string name = file.ToLowerInvariant();
        switch (name) {
            case "player_settings.cfg": case "directory_browse.cfg": case "cloud_directory_modes.cfg":
            case "browser_depth.cfg": case "browser_picture.cfg": case "browser_windows.cfg":
            case "web_bookmarks.cfg": case "pc_depth.cfg": case "translation_stats.json":
                return true;
        }
        if (name.StartsWith("pcvr-", StringComparison.Ordinal) ||
            name.StartsWith("moon-", StringComparison.Ordinal) ||
            name.StartsWith("sensevoice-", StringComparison.Ordinal)) return true;
        // file_mode_memory's split banks prepend a hex page key to the normal filename.
        return System.Text.RegularExpressions.Regex.IsMatch(name,
            @"\A[0-9a-f]{1,64}-pcvr-(settings|photo_settings|atmosphere)-[a-z0-9_]+_[01]\.json\z");
    }

    // On a flat-install upgrade, publish a complete copy in one rename.
    // Never merge profiles on subsequent launches or remove the originals.
    static string DataFolder(string home) {
        var data = Path.Combine(home, "user_data");
        if (!Directory.Exists(data)) {
            var staging = Path.Combine(home, ".data-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging);
            foreach (var path in Directory.EnumerateFiles(home)) {
                var name = Path.GetFileName(path);
                if (!LegacyFile(name)) continue;
                if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException();
                File.Copy(path, Path.Combine(staging, name), false);
            }
            Directory.Move(staging, data);
        }
        if ((File.GetAttributes(data) & FileAttributes.ReparsePoint) != 0) throw new IOException();
        return data;
    }

    static int Run(string home, string[] args) {
        // A dropped media file is a player argument. Never let it configure Godot.
        if (args.Length == 1 && !args[0].StartsWith("-")) {
            string path;
            try { path = Path.GetFullPath(args[0]); } catch { return 5; }
            if (path.StartsWith(@"\\") || !File.Exists(path)) return 5;
            args = new string[] { "--", "--open-local", path };
        }
        string data;
        try {
            data = DataFolder(home);
            string probe = Path.Combine(data, "pcvr-" + Guid.NewGuid().ToString("N") + ".tmp");
            using (new FileStream(probe, FileMode.CreateNew, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose)) {}
        } catch {
            MessageBox.Show(Local("Extract Thru3D to a writable folder.", "请将播放器解压到可写目录。",
                "請將播放器解壓縮到可寫入的資料夾。", "書き込み可能なフォルダーに展開してください。"), "Thru3D");
            return 3;
        }
        string runtime = Path.Combine(home, "runtime");
        string exe = Path.Combine(runtime, "Thru3D-Engine.exe");
        string pack = Path.Combine(runtime, "Thru3D-Engine.pck");
        if (!File.Exists(exe) || !File.Exists(pack) ||
                ((File.GetAttributes(runtime) | File.GetAttributes(exe) | File.GetAttributes(pack))
                    & FileAttributes.ReparsePoint) != 0) {
            MessageBox.Show(Local("Extract the entire archive, including runtime.", "请完整解压播放器，保留 runtime 文件夹。",
                "請完整解壓縮播放器，保留 runtime 資料夾。", "runtime フォルダーを含めてすべて展開してください。"), "Thru3D");
            return 6;
        }
        // Godot appends "user_data". Keep every existing profile at its original path.
        Environment.SetEnvironmentVariable("APPDATA", home);
        Environment.SetEnvironmentVariable("LOCALAPPDATA", data);
        try {
            return XrRuntime.Run(data, () => {
                // Windows may write into the command line, so each start gets its own.
                var command = new StringBuilder(Quote(exe));
                foreach (string arg in args) command.Append(' ').Append(Quote(arg));
                return PlayerJob.Run(exe, command, runtime);
            });
        } catch (Win32Exception error) {
            MessageBox.Show(Local("Could not start the managed player.", "无法启动播放器进程组。",
                "無法啟動播放器處理程序群組。", "プレーヤーを起動できませんでした。") + "\nWindows " + error.NativeErrorCode, "Thru3D");
            return 7;
        }
    }
}
