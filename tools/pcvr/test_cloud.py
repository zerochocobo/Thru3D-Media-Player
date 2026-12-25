"""Drive a local WebDAV fixture through the actual cloud bridge and desktop decoder."""
from pathlib import Path
import os
import shutil
import subprocess
import sys

import cloud


def verify(marker, command, **kwargs):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **kwargs)
    output = result.stdout
    if any(value in output for value in (b"fixture-token", b"demo-only")):
        raise RuntimeError("Fixture credential present in output")
    sys.stdout.buffer.write(output)
    if result.returncode or marker not in output or b"ERROR:" in output or b"SCRIPT ERROR" in output:
        raise RuntimeError("PCVR fixture did not complete " + marker.decode())


def run(engine, project, clip):
    tree = cloud.prepare()
    program = cloud.build(tree, fixture=True)
    # The following book tests invoke the real isolated --volume entry point.
    # The Go fixture has a different main function.
    helper = cloud.compile_program(tree)
    dest = cloud.safe(Path(project).resolve().parents[1] / "inference" / helper.name)
    if (cloud.ROOT / "build/pcvr") not in dest.parents:
        raise ValueError("Expected a disposable PCVR Test project")
    with dest.open("xb") as stream:
        stream.write(helper.read_bytes())
    media = program.parent / "media"
    media.mkdir()
    (media / "text.srt").write_text("1\n00:00:01,000 --> 00:00:02,000\nCloud subtitle\n")
    # What the player looks for beside the film. 52 entries in all: a list of 48 and one of 4.
    (media / "片段 + 1.zh.srt").write_text("1\n00:00:00,000 --> 00:00:09,000\nBeside\n", encoding="utf8")
    (media / "片段 + 1.fr.ass").write_text("[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
                                           "Dialogue: 0,0:00:00.00,0:00:09.00,Default,,0,0,0,,Beside\n", encoding="utf8")
    (media / "片段 + 1.danmaku.xml").write_text('<?xml version="1.0"?><i><d p="1.0,1,25,16777215,0,0,0,0">hello</d></i>', encoding="utf8")
    shutil.copyfile(Path(clip).parent / "web-stream/other.m4a", media / "片段 + 1.si.mix.m4a")
    for i in range(46):
        (media / f"{i:03d}.dat").write_text("fixture")
    shutil.copyfile(clip, media / "片段 + 1.mp4")
    settings = program.parent / "test-settings"
    settings.mkdir()
    env = {**os.environ,"APPDATA":str(settings),"PCVR_TEST_ROOT":str(settings)}
    verify(b"PCVR_PORTABLE_OK", [engine,"--path",project,"--xr-mode","off","--headless",
                    "--script","res://pcvr_tests/test_portable.gd"],timeout=45,env=env)
    local = program.parent / "local"
    local.mkdir()
    shutil.copyfile(clip, local / "测试 + clip.mp4")
    (local / "测试 + clip.srt").write_text("fixture text")
    env["PCVR_LOOPBACK_FIXTURE"]="1"
    verify(b"PCVR_CLOUD_OK", [engine,"--path",project,"--xr-mode","off","--audio-driver","Dummy",
                    "--position","-2400,-1200","--max-fps","60","--quit-after","9000",
                    "--script","res://pcvr_tests/test_cloud.gd","--",str(program)],timeout=200,env=env)
    if (media / "new" / "测试 + clip.mp4").read_bytes() != Path(clip).read_bytes():
        raise ValueError("Uploaded bytes differ")


if __name__ == "__main__":
    run(*sys.argv[1:])
