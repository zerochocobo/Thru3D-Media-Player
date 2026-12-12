"""Stage the pinned YVR loader as a private asset for the shared OpenXR export."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path
import re
from tempfile import NamedTemporaryFile
from urllib.request import urlopen
from zipfile import ZIP_DEFLATED, ZipFile

ROOT = Path(__file__).resolve().parents[2]
SDK_NAME = "yvr_openxr_mobile_sdk_2.0.0"
SDK_URL = f"https://developer.yvrdream.com/yvrdoc/sdk/openxr/{SDK_NAME}.zip"
SDK_HASH = "d80780c8e77753e333b91a745f317345bc85fcca82087b38f9cde871d050660f"
LOADER_HASH = "9c9b0279aaddc370d799fa064a09ee056866760b52531bb7630226efae476c36"
LIB = "assets/yvr-sdk/openxr-loader.bin"
NOTICE = "assets/yvr-sdk-notice.txt"
MANIFEST = """<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="org.vrpassthroughplayer.yvropenxr">
    <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="36"/>
    <queries><package android:name="com.yvr.systemcore"/></queries>
    <application><meta-data android:name="com.yvr.application.mode" android:value="vr_only"/></application>
</manifest>"""


def prepare_map(output: Path) -> None:
    base = (ROOT / "app/godot/openxr_action_map.tres").read_text(encoding="utf-8")
    bindings = (ROOT / "tools/environment/godot/yvr_bindings.tres.inc").read_text(encoding="utf-8")
    available = set(re.findall(r'^\[sub_resource .* id="([^"]+)"\]', base + bindings, re.M))
    if set(re.findall(r'SubResource\("([^"]+)"\)', bindings)) - available:
        raise ValueError("YVR input bindings reference missing player actions")
    if base.count("[resource]") != 1 or base.count("interaction_profiles = [") != 1:
        raise ValueError("Unexpected OpenXR action map format")
    result = base.replace("[resource]", bindings + "[resource]")
    result = re.sub(r'^(interaction_profiles = \[.*)\]$', r'\1, SubResource("YVR_legacy"), SubResource("YVR_touch")]', result, flags=re.M)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(result, encoding="utf-8")


def prepare(output: Path) -> None:
    archive = ROOT / "tmp/yvr-openxr-sdk" / (SDK_NAME + ".zip")
    if not archive.is_file():
        archive.parent.mkdir(parents=True, exist_ok=True)
        with urlopen(SDK_URL, timeout=60) as response:
            payload = response.read()
        if sha256(payload).hexdigest() != SDK_HASH:
            raise ValueError("Unexpected YVR SDK download")
        with NamedTemporaryFile(dir=archive.parent, delete=False) as download:
            download.write(payload)
        Path(download.name).replace(archive)
    if sha256(archive.read_bytes()).hexdigest() != SDK_HASH:
        raise ValueError(f"Unexpected SDK at {archive}")
    with ZipFile(archive) as sdk:
        loader = sdk.read(SDK_NAME + "/OpenXR/Libs/Android/arm64-v8a/libopenxr_loader.so")
        notice = sdk.read(SDK_NAME + "/LICENSE.txt") + (
            "\nCopyright © YVR HK Ltd. and its affiliates. All rights reserved.\n"
            "YVR SDK License Agreement: https://developer.yvrdream.com/#/license\n"
            "On YVR devices, third parties, including YVR and its affiliates, may collect or receive information from the application.\n"
        ).encode("utf-8")
    output.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=output.parent, delete=False) as temp:
        with ZipFile(temp, "w", ZIP_DEFLATED) as aar:
            aar.writestr("AndroidManifest.xml", MANIFEST)
            aar.writestr(LIB, loader)
            aar.writestr(NOTICE, notice)
    Path(temp.name).replace(output)


def verify(apk_path: Path, yvr: bool) -> None:
    with ZipFile(apk_path) as apk:
        names = apk.namelist()
        settings = apk.read("assets/project.binary")
        wrapper = apk.read("lib/arm64-v8a/libquest_video_layer.so")
        host = any(b"Lcom/godot/game/YvrOpenXR;" in apk.read(n) for n in names if re.fullmatch(r"classes\d*\.dex", n))
        markers = (LIB in names, NOTICE in names, host,
                   any("yvr_input" in n for n in names))
        if b"yvr_input" in settings or (yvr and b"XR_YVR_controller_interaction" not in wrapper):
            raise ValueError("Generic startup must use its original settings and contain the gated YVR extension")
        if any(marker != yvr for marker in markers):
            raise ValueError(f"Unexpected YVR SDK, notice, host, native input, map or project settings: {markers}")
        if any(n.startswith("lib/") and "yvr" in n.lower() for n in names):
            raise ValueError("The legacy 4 KiB YVR library must not enter the public native library directory")
        if sha256(apk.read("lib/arm64-v8a/libopenxr_loader.so")).hexdigest() == LOADER_HASH:
            raise ValueError("Standard OpenXR loader was replaced")
        if yvr and (sha256(apk.read(LIB)).hexdigest() != LOADER_HASH or b"YVR HK Ltd." not in apk.read(NOTICE)):
            raise ValueError("Incorrect YVR SDK or missing notice")


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--aar", type=Path)
    group.add_argument("--map", type=Path)
    group.add_argument("--verify-apk", type=Path)
    group.add_argument("--verify-other-apk", type=Path)
    args = parser.parse_args()
    if args.map:
        prepare_map(args.map)
    elif args.aar:
        prepare(args.aar)
    else:
        verify(args.verify_apk or args.verify_other_apk, args.verify_apk is not None)
