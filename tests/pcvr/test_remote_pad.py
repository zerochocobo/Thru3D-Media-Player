"""The VR controllers as the gamepad of a streamed computer, through the Windows service's own code.

The service is compiled as for a package and asked as the player asks it. In place of the streaming library stands one
that writes down what it is told, so no host, no pairing and no virtual gamepad are needed.
    python -B tests/pcvr/test_remote_pad.py [folder of the GraalVM toolchain]
"""
import os
from pathlib import Path
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/pcvr"))
import remote_kotlin
import services
import vault

NATIVE = r'''
#include <jni.h>
#include <cstdio>
#include <mutex>
#define API(type, name) extern "C" JNIEXPORT type JNICALL Java_org_vrpassthroughplayer_plugin_PcNative_##name
static std::mutex guard;
static int asked = 0;
static void line(const char* form, int a, int b, int c, int d = 0, int e = 0, int f = 0, int g = 0, int h = 0) {
    std::lock_guard<std::mutex> lock(guard);
    std::printf(form, a, b, c, d, e, f, g, h);
    std::fflush(stdout);
}
API(jstring, discovery)(JNIEnv*, jobject, jint) { return nullptr; }
API(jbyteArray, packet)(JNIEnv*, jobject) { return nullptr; }
API(void, presented)(JNIEnv*, jobject) {}
API(void, stop)(JNIEnv*, jobject) {}
API(void, interrupt)(JNIEnv*, jobject) {}
API(jintArray, stats)(JNIEnv* env, jobject) { return env->NewIntArray(13); }
API(void, input)(JNIEnv*, jobject, jint type, jint x, jint y, jbyteArray) { line("input %d %d %d\n", type, x, y); }
API(jint, gamepad)(JNIEnv*, jobject, jint op, jint keys, jint lt, jint rt, jint x, jint y, jint rx, jint ry) {
    line("pad %d %d %d %d %d %d %d %d\n", op, keys, lt, rt, x, y, rx, ry);
    return 0;
}
API(jint, rumble)(JNIEnv*, jobject) { return asked++ ? 0 : 0x8040; }
'''

ASK = r'''
import org.vrpassthroughplayer.plugin.*;
import org.json.*;
import java.lang.reflect.*;
public class Ask {
    static WindowsRemote remote = new WindowsRemote();
    static JSONObject send(String part, boolean focus, String events, String pad) throws Exception {
        System.out.println("# " + part);
        JSONObject q = new JSONObject().put("pairs","{}").put("client",0).put("focus",focus).put("events",new JSONArray(events));
        if (pad != null) q.put("pad",new JSONArray(pad));
        JSONObject r = remote.dispatch(q);
        if (r.has("motors")) System.out.println("motors " + r.getInt("motors"));
        System.out.flush();
        return r;
    }
    public static void main(String[] none) throws Exception {
        Field at = WindowsRemote.class.getDeclaredField("connection");
        at.setAccessible(true);
        Object connection = at.get(remote);
        // As after a finished start.
        Field playing = connection.getClass().getDeclaredField("playing");
        playing.setAccessible(true);
        playing.setBoolean(connection,true);
        for (Method m : connection.getClass().getDeclaredMethods())
            if (m.getName().equals("publish") && m.getParameterCount() == 3) { m.setAccessible(true); m.invoke(connection,0,"playing",new JSONObject()); }
        send("mouse",true,"[[15,4096,1,2,3,4,0,0],[0,5,5,'']]",null);
        send("chosen",true,"[[14,1,0,''],[15,4096,100,-200,300,-400,0,0],[15,4096,100,-200,300,-400,90,255],[0,7,7,''],[1,1,1,'']]",null);
        send("quiet",true,"[]",null);
        send("row",true,"[[13,4,1,''],[13,4,0,''],[13,12,1,''],[13,12,0,'']]",null);
        Thread.sleep(400);
        send("away",false,"[]",null);
        send("back",true,"[[15,0,0,0,0,0,0,0]]",null);
        send("other",true,"[[8,1,0,'']]","[3,0,0,0,0,0,0,0]");
        send("again",true,"[[14,1,0,'']]","[3,0,0,0,0,0,0,0]");
        send("mouse again",true,"[[14,0,0,''],[0,9,9,'']]","[3,0,0,0,0,0,0,0]");
        System.out.println("# end");
        System.out.flush();
        Runtime.getRuntime().halt(0);
    }
}
'''


def main():
    sdk = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "tmp/pcvr-toolchains" / vault.SDK
    work = ROOT / "build/pcvr" / ("remote-pad-" + uuid.uuid4().hex[:8])
    work.mkdir(parents=True)
    env = vault.build_env(sdk, work)
    (work / "stand.cpp").write_text(NATIVE, encoding="utf8")
    subprocess.run(["cl", "/nologo", "/LD", "/EHsc", "/utf-8", "/I" + str(sdk / "include"), "/I" + str(sdk / "include/win32"),
                    "stand.cpp", "/Fe:stand.dll"], cwd=work, env=env, check=True, stdout=subprocess.DEVNULL, shell=True)
    whole = remote_kotlin.assemble

    def assemble(part, prefix):
        parts = whole(part, prefix)
        parts["PcHost"] = remote_kotlin.edit(parts["PcHost"],
            'System.load(java.io.File(ProcessHandle.current().info().command().orElseThrow()).parentFile.resolve("Thru3D-Remote.dll").absolutePath)',
            'System.load(System.getProperty("stand"))')
        return parts
    remote_kotlin.assemble = assemble
    cp = services.compile_jar(work, sdk, vault.inputs(), env)
    (work / "Ask.java").write_text(ASK, encoding="utf8")
    said = subprocess.run([str(sdk / "bin/java.exe"), "-Dstand=" + str(work / "stand.dll"), "-cp", cp, str(work / "Ask.java")],
                          cwd=work, env=env, check=True, capture_output=True, text=True).stdout
    told, name = {}, ""
    for text in said.splitlines():
        if text.startswith("# "):
            name = text[2:]
            told[name] = []
        elif text:
            told[name].append(text)
    held = "100 -200 300 -400"
    want = {
        "mouse": ["input 0 5 5"],  # not chosen: only the mouse
        # Plugged in as one that can vibrate, keys and triggers in order, and the mouse is left alone.
        "chosen": ["pad 1 1 0 0 0 0 0 0", "pad 2 4096 0 0 " + held, "pad 2 4096 0 0 " + held, "pad 2 4096 90 255 " + held, "motors 32832"],
        "quiet": [],
        # Start goes down and up again beside the held key. 12 is the PS5's alone.
        "row": ["pad 2 4112 90 255 " + held, "pad 2 4096 90 255 " + held],
        "away": ["pad 2 0 0 0 0 0 0 0"],  # let go, and still plugged in
        "back": ["pad 2 0 0 0 0 0 0 0"],
        "end": [],
    }
    for part, lines in want.items():
        if told.get(part) != lines: raise SystemExit("%s: %s, not %s" % (part, told.get(part), lines))
    # One gamepad at a time: the other is unplugged first.
    if told["other"][0] != "pad 0 0 0 0 0 0 0 0" or "pad 1 0 0 0 0 0 0 0" not in told["other"]: raise SystemExit("other: %s" % told["other"])
    if told["again"][-2:] != ["pad 0 0 0 0 0 0 0 0", "pad 1 1 0 0 0 0 0 0"]: raise SystemExit("again: %s" % told["again"])
    if told["mouse again"][0] != "pad 0 0 0 0 0 0 0 0" or told["mouse again"][-1] != "input 0 9 9": raise SystemExit("mouse again: %s" % told["mouse again"])
    print("PCVR_REMOTE_PAD_OK", len(told) - 1, "steps")


if __name__ == "__main__":
    main()
