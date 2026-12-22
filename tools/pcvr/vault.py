"""Compile the unmodified player-plugin Kotlin classes for Windows. Never build an APK."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import uuid
import zipfile

from isolation import ROOT, safe

PLUGIN = "android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/"
SHARED = [PLUGIN + name + ".kt" for name in ("FavoritesVault", "FavoritesVaultTasks")]
DESKTOP = ROOT / "app/pcvr/vault"
SDK = "graalvm-community-25.6.5.1+2.1"
BUNDLE = "graalvm-community-jdk-25i6-25.0.5.1_windows-x64_bin.zip"
URL = "https://github.com/graalvm/graalvm-ce-builds/releases/download/graal-25.6.5.1/" + BUNDLE
PIN = "1f534c46337f838880553c47f973a3d769b4058036288afcec930e2abddf06a1"
PROGRAM = "Thru3D-Favorites.exe"
NOTICE = "Thru3D-Kotlin-Notices.zip"
APACHE = "models/licenses/DepthAnythingV2_Apache-2.0.txt"


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def inputs():
    home = Path(os.environ.get("GRADLE_USER_HOME", Path.home()/".gradle"))/"caches/modules-2/files-2.1"
    jars = []
    for entry in json.loads((DESKTOP/"toolchain.json").read_text()):
        path = home/entry["path"]
        if not path.is_file() or sha(path) != entry["sha256"]:
            raise ValueError("Missing or changed Kotlin build input " + str(path))
        jars.append(path)
    return jars


def build_env(sdk, work):
    compiler = Path(shutil.which("cl.exe"))
    vs = compiler.parents[4]
    vc = max((p for p in vs.iterdir() if (p/"bin/HostX64/x64/cl.exe").is_file()),
             key=lambda p: tuple(map(int, p.name.split("."))))
    kits = Path(os.environ["ProgramFiles(x86)"])/"Windows Kits/10"
    ver = max((p.name for p in (kits/"Include").glob("10.*")), key=lambda v:tuple(map(int,v.split("."))))
    return dict(os.environ, JAVA_HOME=str(sdk), GRAALVM_HOME=str(sdk),
                TMP=str(work), TEMP=str(work), JAVA_TOOL_OPTIONS="", JDK_JAVA_OPTIONS="", _JAVA_OPTIONS="",
                PATH=os.pathsep.join([str(vc/"bin/HostX64/x64"), str(kits/"bin"/ver/"x64"), os.environ["PATH"]]),
                INCLUDE=os.pathsep.join([str(vc/"include")] + [str(kits/"Include"/ver/n) for n in ("ucrt","shared","um","winrt")]),
                LIB=os.pathsep.join([str(vc/"lib/x64")] + [str(kits/"Lib"/ver/n/"x64") for n in ("um","ucrt")]))


def compile_once(cache, bundle, jars):
    work = safe(cache / ("compile-" + uuid.uuid4().hex[:10]))
    work.mkdir(parents=True)
    # Only execute tools extracted here from the checked upstream ZIP.
    with zipfile.ZipFile(bundle) as z:
        z.extractall(work)
    sdk = work / SDK
    env = build_env(sdk, work)
    runtime = os.pathsep.join([str(jars[1]), str(jars[-1])])
    jar = work/"player-vault.jar"
    sources = [str(safe(ROOT/n)) for n in SHARED] + [str(DESKTOP/"WindowsVault.kt")]
    subprocess.run([str(sdk/"bin/java.exe"),"-Djava.io.tmpdir="+str(work),"-cp",
                    os.pathsep.join(map(str,jars[:-1])),"org.jetbrains.kotlin.cli.jvm.K2JVMCompiler",
                    "-no-stdlib","-no-reflect","-jvm-target","17","-classpath",runtime,
                    "-d",str(jar),*sources], env=env,cwd=work,check=True)
    subprocess.run([str(sdk/"bin/native-image.cmd"),"-J-Xmx4g","--parallelism=4","-Ob",
                    "-march=compatibility","-cp",runtime+os.pathsep+str(jar),
                    "org.vrpassthroughplayer.plugin.WindowsVaultKt",Path(PROGRAM).stem],
                   env=env,cwd=work,check=True)
    (work/"ready.sha256").write_text(sha(work/PROGRAM),encoding="ascii")
    return work/PROGRAM


def build(dest):
    if any(safe(dest/name).exists() for name in (PROGRAM,NOTICE)):
        raise ValueError("New destination required for Kotlin helper")
    bundle = safe(ROOT/"tmp/pcvr-toolchains"/BUNDLE)
    if not bundle.is_file() or sha(bundle)!=PIN:
        raise ValueError(f"Place the official {URL} at {bundle} and verify SHA-256 {PIN}")
    jars = inputs()
    digest = hashlib.sha256()
    for path in [Path(__file__),DESKTOP/"toolchain.json",DESKTOP/"WindowsVault.kt",*(ROOT/n for n in SHARED)]:
        digest.update(bytes.fromhex(sha(path)))
    cache = safe(ROOT/"build/pcvr/kotlin"/digest.hexdigest()[:20])
    exe = None
    for work in sorted(cache.glob("compile-*")):
        marker = safe(work/"ready.sha256")
        if marker.is_file() and safe(work/PROGRAM).is_file() and marker.read_text()==sha(work/PROGRAM):
            exe = work/PROGRAM
            break
    if exe is None:
        exe = compile_once(cache,bundle,jars)
    shutil.copyfile(exe, safe(dest/PROGRAM))
    with zipfile.ZipFile(bundle) as jdk, zipfile.ZipFile(safe(dest/NOTICE),"x",zipfile.ZIP_DEFLATED) as z:
        for name in jdk.namelist():
            if name.startswith(SDK+"/legal/") and not name.endswith("/") or name in (
                    SDK+"/LICENSE.txt", SDK+"/THIRD_PARTY_LICENSE.txt",SDK+"/LICENSE_NATIVEIMAGE.txt"):
                z.writestr(name,jdk.read(name))
        z.write(ROOT/APACHE,"Kotlin-stdlib-Apache-2.0.txt")
        z.writestr("components.txt","Kotlin stdlib 2.4.21 - JetBrains - Apache-2.0\n"
                   "JSON-java 20250517 - Public Domain - https://github.com/stleary/JSON-java/tree/20250517\n"
                   "GraalVM Community - "+URL+"\n")
    print("PCVR Kotlin", [Path(p).name for p in SHARED], sha(exe), flush=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]).resolve(strict=True))
