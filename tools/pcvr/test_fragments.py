"""WindowsFragments against ffmpeg: a finished fragmented playlist served as one seekable MP4.

test_fragments.py CLASSPATH_FILE (the one "services.py TARGET --compile" writes). Runs on the JVM,
so it is a check for changes to that file and not part of the packaged suite.
"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import vault

HOST = r'''
import org.vrpassthroughplayer.plugin.*;
import java.nio.file.*; import java.util.*;
public class Joined {
  static class F implements StreamSource {
    byte[] d; F(Path p) throws Exception { d = Files.readAllBytes(p); }
    public long getSize() { return d.length; } public void close() {}
    public Reader open() { return new Reader() {
      public int read(long o, byte[] b, int n) { if (o >= d.length) return -1; int c = (int)Math.min(n, d.length - o); System.arraycopy(d, (int)o, b, 0, c); return c; }
      public void close() {} }; }
  }
  public static void main(String[] a) throws Exception {
    var server = new LocalStreamServer(); var seen = new HashMap<String,String>(); Path dir = Path.of(a[0]).getParent();
    java.util.function.Function<String,String> put = n -> seen.computeIfAbsent(n, k -> { try { return server.publish(new F(dir.resolve(k)), k); } catch (Exception e) { throw new RuntimeException(e); } });
    var in = new Scanner(System.in);
    for (String name : a) {
      var out = new ArrayList<String>();
      for (String l : Files.readAllLines(Path.of(name))) {
        if (l.contains("URI=\"")) { int i = l.indexOf("URI=\"") + 5, j = l.indexOf('"', i); l = l.substring(0, i) + put.apply(l.substring(i, j)) + l.substring(j); }
        else if (!l.isEmpty() && !l.startsWith("#")) l = put.apply(l);
        out.add(l);
      }
      var j = WindowsFragments.INSTANCE.join(server, String.join("\n", out));
      System.out.println(j == null ? "null" : server.publish(j, "video.mp4")); System.out.flush(); in.nextLine();
    }
    server.close(); System.exit(0);
  }
}
'''
FF = ["ffmpeg", "-nostdin", "-v", "error"]


def frames(source, at=None):
    """Picture hashes of the whole film, or the first ones after a jump."""
    jump = [] if at is None else ["-ss", str(at)]
    more = [] if at is None else ["-frames:v", "3"]
    out = subprocess.run([*FF, "-copyts", *jump, "-i", source, "-map", "0:v", *more, "-f", "framemd5", "-"],
                         capture_output=True, text=True, timeout=110).stdout
    return [line.rsplit(",", 1)[1].strip() for line in out.splitlines() if not line.startswith("#")]


def main(class_path):
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work:
        work = Path(work)
        clip = ["-f", "lavfi", "-i", "testsrc2=size=320x180:rate=30:duration=40", "-f", "lavfi", "-i", "sine=duration=40",
                "-c:v", "libx264", "-preset", "ultrafast", "-g", "60", "-c:a", "aac"]
        hls = ["-f", "hls", "-hls_time", "4", "-hls_playlist_type", "vod", "-hls_segment_type", "fmp4"]
        for name, extra in (("files", ["-hls_fmp4_init_filename", "files.mp4", "-hls_segment_filename", "files%d.m4s"]),
                            ("ranges", ["-an", "-hls_flags", "single_file"]), ("ts", ["-hls_segment_type", "mpegts"])):
            subprocess.run([*FF, *clip, *hls, *extra, name + ".m3u8"], cwd=work, check=True, timeout=110)
        text = (work / "files.m3u8").read_text()
        (work / "live.m3u8").write_text(text.replace("#EXT-X-ENDLIST", ""))
        (work / "locked.m3u8").write_text(text.replace("#EXT-X-MAP", '#EXT-X-KEY:METHOD=AES-128,URI="files.mp4"\n#EXT-X-MAP', 1))
        (work / "Joined.java").write_text(HOST)
        java = ROOT / "tmp/pcvr-toolchains" / vault.SDK / "bin/java.exe"
        names = ["files", "ranges", "ts", "live", "locked"]
        child = subprocess.Popen([os.environ.get("PCVR_JAVA", str(java)), "-cp", Path(class_path).read_text("utf8").strip(),
                                  "Joined.java", *(str(work / (n + ".m3u8")) for n in names)], cwd=work,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        try:
            for name in names:
                joined = child.stdout.readline().strip()
                if name in ("ts", "live", "locked"):
                    assert joined == "null", name + " must keep the playlist"
                else:
                    assert joined.startswith("http://127.0.0.1:"), joined
                    original = str(work / (name + ".m3u8"))
                    whole = frames(original)
                    assert len(whole) == 1200 and frames(joined) == whole, name + " picture"
                    for at in (3.9, 17.3, 33):
                        landed = frames(joined, at)[0]
                        assert 0 <= int(at * 30) + 1 - whole.index(landed) <= 1, "%s jump to %s" % (name, at)
                child.stdin.write("\n")
                child.stdin.flush()
            child.wait(10)
        finally:
            child.kill()
            child.wait()
    print("PCVR_FRAGMENTS_OK")


if __name__ == "__main__":
    main(sys.argv[1])
