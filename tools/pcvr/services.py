"""Build the Windows host from the player's existing Kotlin business classes."""
from pathlib import Path
import hashlib
import os
import shutil
import subprocess
import sys
import uuid
import zipfile

import vault
import library_kotlin
import remote_kotlin
import speech_kotlin
import subtitle_kotlin
import web_kotlin
from isolation import ROOT, safe

JNI = ROOT/"app/pcvr/airplay/jni.json"
DIRECT = """PcTrail AirplayPackets MirrorAudioFormat CastMirrorLease ArchiveUnlocks ListeningPolicy ListeningCueCache ListeningTaskSpec ListeningTaskPolicy
SubtitleEncoding SubtitleConversion MediaServerClient MediaLibraryPresentation MediaServerConnectTrace
RemoteListening MediaServerPlayback PlaybackPrivacy EmbyClient StashClient PlexClient PlexAuth PlexConnectionSelector XbvrClient KomgaClient KomgaStars KomgaProgress KomgaWebPub MediaArtworkFile
RemoteMediaHttp MediaServerDiscovery BilibiliDanmaku PhoneForm SidecarDanmaku DlnaRenderer CastTrail NetworkProxyTestConnection
BookSource BookMarkup BookMobi BookSearch MediaFileMove CaptureFormat ClipExportName CaptureRule
DvdFolderSource BlurayFolderImage BlurayFolderSource IsoMetadataMemory
DiscVolumeCheck DiscNavigationCheck DiscStreamRecovery DiscPreflightRetry Mp4BoxCheck SmbIdentity SmbLanScan SmbLocate""".split()
PARTS = """AirplayNative ArchiveBridge CoWatchVoice NarrationPolicy ListeningModels SidecarAudio CloudSortedPages
SubtitleExport MediaServerPreview MediaKinds DlnaReceiver MediaDeletePolicy SmbNames CaptureName CaptureView""".split()
PARTS.extend(remote_kotlin.NAMES)
PARTS.extend(library_kotlin.NAMES)
DIRECT.extend(subtitle_kotlin.DIRECT + speech_kotlin.DIRECT)
PROXY = vault.PLUGIN.replace("player-plugin", "web-browser")+"ProxyPolicy.kt"
NETWORK = PROXY.replace("ProxyPolicy.kt", "NetworkProxy.kt")
BROWSER = [PROXY.replace("ProxyPolicy.kt", name+".kt") for name in ("WebBrowserLibrary","WebBrowserAddress")]
SHARED = [vault.PLUGIN + n + ".kt" for n in DIRECT + PARTS + ["MediaServerLibrary","KomgaReading"]] + [PROXY, NETWORK] + BROWSER
SHARED += [name for name in web_kotlin.SHARED+subtitle_kotlin.SHARED+speech_kotlin.SHARED if name not in SHARED]
SOURCE = ROOT / "app/pcvr/services"
PROGRAM = "Thru3D-Services.exe"
OUT = ROOT / "build/pcvr/services"
MAIN = "org.vrpassthroughplayer.plugin.WindowsServicesKt"
PREFIX = "package org.vrpassthroughplayer.plugin\n"


def part(name, start, end):
    text = safe(ROOT / vault.PLUGIN / (name + ".kt")).read_text(encoding="utf8")
    if text.count(start) != 1:
        raise ValueError("Review shared Kotlin boundary " + name + " " + start)
    i = text.index(start)
    return text[i:text.index(end, i) if end else None]


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Review shared Kotlin text " + old)
    return text.replace(old, new)


def capture_names():
    """What saved pictures and clips are called, up to where Android's gallery begins."""
    names = part("CaptureName", "/** What a saved screenshot", "    fun taken(resolver")
    kinds = '"screenshot" to "jpg", "recording" to "mkv"'
    if names.count(kinds) != 1:
        raise ValueError("Review the examples of saved names")
    return PREFIX + "import org.json.JSONObject\nimport java.text.SimpleDateFormat\nimport java.util.Date\nimport java.util.Locale\n\n" + \
        names.replace(kinds, '"screenshot" to "png", "recording" to "mp4"') + "}\n"


def capture_view():
    """Which part of a film's picture is kept. Cutting it out of an Android Bitmap is the film program's work here (capture.h)."""
    view = part("CaptureView", "/** What a screenshot or clip keeps", "    /** The saved picture as a new bitmap") + part("CaptureView", "    companion object {", None)
    if "Bitmap" in view or "Matrix" in view:
        raise ValueError("Review the shared choice of what a picture keeps")
    return PREFIX + "import org.json.JSONObject\nimport kotlin.math.PI\nimport kotlin.math.roundToInt\n\n" + view


def destination(path):
    target = safe(path)
    if ROOT / "build/pcvr" not in target.parents or not target.is_dir():
        raise ValueError("Expected an existing PCVR build directory")
    return target


def assemble(work):
    work = destination(work)
    # Only extract pure sections from classes that also own platform I/O.
    # Nothing generated here is ever written into the Android checkout.
    native = part("AirplayNative", PREFIX, None)
    if native.count('System.loadLibrary("quest_airplay")') != 1:
        raise ValueError("Review receiver library")
    parts = {
        "AirplayNative": native.replace('System.loadLibrary("quest_airplay")',
            'System.load(java.io.File(ProcessHandle.current().info().command().orElseThrow()).parentFile.resolve("Thru3D-AirPlay.dll").absolutePath)'),
        "ArchiveBridge": PREFIX + "import org.json.JSONArray\nimport org.json.JSONObject\n" +
            "internal fun archiveBookUpdate(original: JSONArray, unlocks: ArchiveUnlocks, operation: String, value: String): JSONObject {\n" +
            part("ArchiveBridge", "        val values = (0 until original.length())", '        if (operation != "list") storage.save') +
            '        return JSONObject().put("passwords", JSONArray(values))\n}\n',
        "MediaKinds": PREFIX + part("MediaKinds", "internal object MediaKinds", "    val audio") +
            part("MediaKinds", "    fun image(", "    fun pdf(") +
            "    fun renameableFileName(name: String) = WindowsMove.listed(name)\n" +
            '    fun fileNameKind(name: String) = if (image(name)) "image" else "video"\n}\n',
        "MediaDeletePolicy": PREFIX + "internal object MediaDeletePolicy {\n" +
            part("MediaDeletePolicy", "    fun unchanged(", "    fun regular(") + "}\n",
        # Bound to the adapter's own address: on one without IPv6, Windows refuses to name it for a socket on all of them.
        "DlnaReceiver": once(part("DlnaReceiver", PREFIX, None).replace("Android/1.0", "Windows/1.0").replace(
            'runCatching { if (warning) android.util.Log.w("DlnaReceiver", text) else android.util.Log.i("DlnaReceiver", text) }',
            'Unit'), "bind(InetSocketAddress(1900))", "bind(InetSocketAddress(selected, 1900))"),
        "ListeningModels": PREFIX + "import org.json.JSONObject\nimport java.security.MessageDigest\nimport java.io.File\n" +
            part("ListeningModels", "internal object ListeningModels", "    private fun pack(app: Context") + "}\n",
        "SidecarAudio": PREFIX + part("SidecarAudio", "internal object SidecarAudio", "    /** An MPV location") +
            part("SidecarAudio", "    fun select(video:", "    fun forCloud(") + "}\n",
        "CloudSortedPages": PREFIX + "internal object CloudSortedPages {\n" +
            part("CloudSortedPages", "        internal fun natural(", "\n        }") + "\n        }\n}\n",
        "SubtitleExport": "",
        "CaptureName": capture_names(),
        "CaptureView": capture_view(),
        "MediaServerPreview": part("MediaServerPreview", PREFIX, '        @Suppress("DEPRECATION")') +
            """        // Carry the tile coordinates to Godot's JPEG decoder (no Android Bitmap).
        cell = intArrayOf(x, y, width, height)
        return sheet
    }
    var cell: IntArray? = null
}
""",
    }
    policy = part("NarrationPolicy", PREFIX, None)
    for original, windows in [("BuildConfig.NARRATION_ENABLED", "true")]:
        if policy.count(original) != 1:
            raise ValueError("Review PC narration configuration")
        policy = policy.replace(original, windows)
    parts["NarrationPolicy"] = policy
    voice = part("CoWatchVoice", "internal class VoiceChanger {", None)
    source = safe(ROOT / vault.PLUGIN / "CoWatchVoice.kt").read_text(encoding="utf8")
    constants = [line.strip() for line in source.splitlines()
                 if line.strip().startswith(("const val FRAME =", "const val RATE ="))]
    if len(constants) != 2:
        raise ValueError("Review Android microphone format")
    parts["CoWatchVoice"] = PREFIX + "import kotlin.math.*\nprivate object CoWatchVoice {\n" + "\n".join(constants)+"\n}\n"+voice
    # The names' own reading of an address; the rest of that class belongs to the headset's SMB client.
    parts["SmbNames"] = PREFIX + "internal object SmbNames {\n    private const val SMB_PORT = 445\n" + \
        part("SmbNames", "        fun host(server: String): String =", "        fun kind(") + "}\n"
    parts.update(remote_kotlin.assemble(part, PREFIX))
    parts.update(library_kotlin.assemble(part, PREFIX))
    assert parts.keys() == set(PARTS)
    parts.update(web_kotlin.assemble(PREFIX))
    parts.update(subtitle_kotlin.assemble(part, PREFIX))
    parts.update(speech_kotlin.assemble(part, PREFIX))
    net = safe(ROOT/NETWORK).read_text(encoding="utf8")
    if net.count("internal class ProxySettings") != 1 or net.count("/** Activities may be recreated") != 1:
        raise ValueError("Review shared proxy settings")
    parts["ProxySettings"] = PREFIX + "import org.json.JSONObject\n" + net[
        net.index("internal class ProxySettings"):net.index("/** Activities may be recreated")]
    # One source for both the JDK client and the Windows streaming transport.
    # Adapt the device name in the disposable build tree only.
    client = safe(ROOT/vault.PLUGIN/"MediaServerClient.kt").read_text(encoding="utf8")
    block = part("MediaServerClient", '                    "plex" -> {',
                 '                    else -> throw MediaServerFailure("Unsupported server")')
    parts["MediaServerClient"] = client + """
internal fun playbackHeaders(account: MediaServerAccount): String {
    val buffer = StringBuilder()
    val c = object {
        fun setRequestProperty(k: String, v: String) {
            require(v.all { it.code in 32..126 })
            buffer.append(k).append(": ").append(v).append("\\r\\n")
        }
    }
    when (account.provider) {
""" + block + """
        "komga" -> if (account.username.isNotEmpty()) c.setRequestProperty("Authorization", "Basic " +
            java.util.Base64.getEncoder().encodeToString((account.username + ":" + account.key).toByteArray(Charsets.UTF_8)))
        else -> error("No stream transport")
    }
    return buffer.toString()
}
"""
    parts["MediaServerClient"] = parts["MediaServerClient"].replace("VR headset", "Windows PCVR")
    # Share the request dispatch too. A newly added action must still pass the
    # Windows account / permission checks before the Kotlin client receives it.
    actions = part("MediaServerLibrary", '                            "home" -> client.home(req)',
                   '                            "cover", "cover_animation" ->')
    actions = actions.replace("client.preview(req)", """run {
        MediaServerPreview.cell = null
        client.preview(req).also { reply ->
            MediaServerPreview.cell?.let { reply.put("pc_cell", org.json.JSONArray(it.toList())) }
        }
    }""")
    # What of the reading mode's server access is free of Android's context.
    parts["KomgaReading"] = PREFIX + "\nimport org.json.JSONObject\n\ninternal object KomgaReading {\n" + "\n".join(
        part("KomgaReading", start, end) for start, end in (("    fun requireReady(", "\n    /** BookBridge consumes"),
        ("    fun restorePage(", "\n    /** Both viewers"), ("    fun direction(", "\n    fun pages("), ("    fun pageBytes(", "\n}"))) + "\n}\n"
    session = (SOURCE / "MediaSession.kt").read_text(encoding="utf8")
    marker = "// PCVR_SHARED_MEDIA_ACTIONS"
    if session.count(marker)!=1:
        raise ValueError("Missing Windows media dispatcher")
    parts["MediaSession"] = session.replace(marker, actions).replace('val item = q.optString("scene_id")',
        'val req = q; val item = q.optString("scene_id")')
    for name, text in parts.items():
        with safe(work/(name+".kt")).open("x", encoding="utf8") as f:
            f.write(text)
    return [safe(ROOT/vault.PLUGIN/(n+".kt")) for n in DIRECT if n != "MediaServerClient"] + [safe(ROOT/f) for f in [PROXY,*BROWSER,*web_kotlin.FILES]] + \
           sorted(p for p in SOURCE.glob("*.kt") if p.name!="MediaSession.kt") + sorted(work.glob("*.kt"))


def compile_jar(work, sdk, jars, env):
    if safe(work/"services.jar").exists():
        raise ValueError("Refusing existing services.jar")
    sources = assemble(work)
    runtime = os.pathsep.join(map(str, [jars[1], jars[-1], *speech_kotlin.jars()]))
    jar = work / "services.jar"
    subprocess.run([str(sdk/"bin/java.exe"),"-Djava.io.tmpdir="+str(work),"-XX:ActiveProcessorCount=4",
                    "-Xmx2g","-cp",os.pathsep.join(map(str,jars[:-1])),
                    "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler","-no-stdlib","-no-reflect","-jvm-target","17",
                    "-classpath",runtime,"-d",str(jar),*map(str,sources)],env=env,cwd=work,check=True)
    return runtime+os.pathsep+str(jar)


def build(dest):
    dest = destination(dest)
    jars = vault.inputs()
    bundle = safe(ROOT / "tmp/pcvr-toolchains" / vault.BUNDLE)
    if vault.sha(bundle) != vault.PIN:
        raise ValueError("Wrong Kotlin toolchain")
    key = hashlib.sha256()
    for file in [JNI, Path(remote_kotlin.__file__), Path(library_kotlin.__file__), Path(web_kotlin.__file__), Path(subtitle_kotlin.__file__), Path(speech_kotlin.__file__), Path(__file__), Path(vault.__file__), vault.DESKTOP/"toolchain.json",
                 *sorted(SOURCE.glob("*.kt")), *(ROOT/n for n in SHARED)]:
        key.update(file.name.encode()+bytes.fromhex(vault.sha(safe(file))))
    cache = safe(OUT/key.hexdigest()[:24])
    for work in sorted(cache.glob("build-*")):
        marker = safe(work/"ready.sha256")
        if marker.is_file() and safe(work/PROGRAM).is_file() and marker.read_text()==vault.sha(work/PROGRAM):
            break
    else:
        work = safe(cache/("build-"+uuid.uuid4().hex[:10]))
        work.mkdir(parents=True)
        with zipfile.ZipFile(bundle) as z:
            z.extractall(work)
        sdk = work/vault.SDK
        env = vault.build_env(sdk, work)
        cp = compile_jar(work, sdk, jars, env)
        subprocess.run([str(sdk/"bin/native-image.cmd"),"-J-Xmx5g","--parallelism=4","-Ob","-march=compatibility",
                        "--enable-url-protocols=http,https","--enable-native-access=ALL-UNNAMED",
                        "-H:+UnlockExperimentalVMOptions","-H:JNIConfigurationFiles="+str(JNI),*speech_kotlin.IMAGE,"-H:-UnlockExperimentalVMOptions","-H:+AddAllCharsets","-cp",cp,MAIN,Path(PROGRAM).stem],
                       env=env,cwd=work,check=True)
        (work/"ready.sha256").write_text(vault.sha(work/PROGRAM), encoding="ascii")
    if safe(dest/PROGRAM).exists():
        raise ValueError("Expected a fresh destination")
    shutil.copyfile(work/PROGRAM,dest/PROGRAM)
    print("PCVR services",len(SHARED),"shared inputs",vault.sha(dest/PROGRAM),flush=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["--inputs"]:
        print("\n".join(["tools/pcvr/services.py", "app/pcvr/services", *SHARED]))
        sys.exit()
    target = destination(sys.argv[1])
    if len(sys.argv)>2 and sys.argv[2]=="--compile":
        sdk = ROOT / "tmp/pcvr-toolchains" / vault.SDK
        work = safe(target/("compile-"+uuid.uuid4().hex[:12]))
        work.mkdir()
        cp = compile_jar(work, sdk, vault.inputs(), vault.build_env(sdk, work))
        with safe(target/"class-path.txt").open("x",encoding="utf8") as f:
            f.write(cp)
    else:
        build(target)
