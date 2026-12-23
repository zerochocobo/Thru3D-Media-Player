"""Build Thru3D-Stereo.dll: MVC, MV-HEVC and frame-sequential pairing for Windows.

A private, static LGPL FFmpeg made from the headset's pinned revision and its MVC
adapters. The player's own FFmpeg 6.1 stays as it is; this library is loaded only
for a file with two coded views. edge264-mvc is GNU C, so the whole library uses
the MinGW-w64 GCC of the Perl bundle the OpenSSL build already pins.
"""
import hashlib
import importlib.util
import inspect
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import types
import uuid
import zipfile

import bluray
from isolation import ROOT, safe
from windows_ssl import PERL, PIN as PERL_PIN, URL as PERL_URL

DLL = "Thru3D-Stereo.dll"
NOTICE = "Thru3D-Stereo-Notices.zip"
FFMPEG = "ffmpeg-094a2f8a.tar.gz"
CORE = "app/pcvr/native/stereo_core.c"
API = "app/pcvr/native/stereo_api.h"
MVC = "native/mpv/mvc"
PATCH = "tools/environment/mpv-linux/mvc_patch.py"
PREPARE = "tools/environment/Prepare-MvcDecoder.py"
CLPI = MVC + "/bluray_clpi_reader.c"
SPATIAL = "native/mpv/spatial/quest_spatial_video.h"
SCAN = "native/mpv/fs3d_scan.h"
EDGE = "third_party/edge264-mvc/manifest.json"
LOCK = "third_party/mpv/source-lock.json"
INPUTS = (MVC, "native/mpv/spatial", SCAN, "native/mpv/fs3d_probe.h", "third_party/edge264-mvc", "third_party/bluray", LOCK)
# Every GNU file that ends up inside the library: libgcc and winpthreads.
PARTS = ("c/bin/", "c/lib/", "c/libexec/", "c/include/", "c/x86_64-w64-mingw32/", "licenses/")
SKIP = ("c/lib/python", "c/lib/libpython", "c/bin/doxygen", "c/bin/ctest", "c/bin/cpack", "c/bin/cmake",
        "c/bin/gdb", "c/bin/cppcheck", "c/libexec/gcc/x86_64-w64-mingw32/13.2.0/cc1plus", "c/bin/lto-dump")
CONFIGURE = """--target-os=mingw32 --arch=x86_64 --cc=gcc --enable-static --disable-shared --disable-everything
 --disable-autodetect --disable-network --disable-programs --disable-doc --disable-debug --disable-avdevice
 --disable-swresample --disable-swscale --enable-w32threads --enable-runtime-cpudetect
 --enable-decoder=h264_mvc,h264,hevc,aac,ac3,eac3,dca,mlp,truehd,mp1,mp2,mp3,flac,vorbis,opus,pcm_bluray,pcm_dvd,pcm_s16le,pcm_s24le,pgssub
 --enable-demuxer=bd_mvc,ts_mvc,mpegts,matroska,mov
 --enable-parser=h264,hevc,aac,aac_latm,ac3,dca,mlp,mpegaudio,mpegvideo,vc1,flac,vorbis,opus
 --enable-filter=buffer,buffersink,thru3d_fs3d""".split()
DISC_STUB = """/* Title playback of DVDs belongs to Thru3D-DVD.exe: libdvdnav is not in this library. */
#include "dvd_nav.h"
int thru_dvd_open(ThruDvd **d, AVFormatContext *o, void *s, int (*b)(void *, void *, int, int), int t, int m, int h) { return 0; }
void thru_dvd_close(ThruDvd **d) {}
int thru_dvd_packet(ThruDvd *d, AVPacket *p) { return AVERROR_EOF; }
int thru_dvd_seek(ThruDvd *d, int s, int64_t t, int f) { return AVERROR(ENOSYS); }
int thru_dvd_info(ThruDvd *d, int *w, int *h, int *s, char *j, int c) { return AVERROR(ENOSYS); }
int thru_dvd_menu_state(char *j, int c) { return 0; }
int thru_dvd_menu_overlay(uint64_t v, uint8_t *p, int c, int *r) { return 0; }
int thru_dvd_menu_input(int k, int x, int y) { return 0; }
"""


def sha(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def once(text, old, new):
    if text.count(old) != 1:
        raise ValueError("Review stereo library anchor: " + old[:70])
    return text.replace(old, new)


def pinned():
    entry, = [i for i in json.loads(safe(ROOT/LOCK).read_bytes())["sources"] if i.get("archive") == FFMPEG]
    return entry


def cached(name, digest, url):
    path = safe(ROOT/"tmp/pcvr-toolchains"/name)
    if not path.is_file() or sha(path) != digest:
        raise ValueError(f"Place {url} ({digest}) in {path}")
    return path


def tool_files():
    """Inputs of the FFmpeg stage. Editing only the C boundary relinks in seconds."""
    files = [ROOT/"tools/pcvr/bluray.py", ROOT/PATCH, ROOT/PREPARE, ROOT/EDGE, ROOT/LOCK,
             ROOT/bluray.LOCK, ROOT/bluray.PATCH, *sorted((ROOT/MVC).glob("*.[ch]"))]
    return [safe(f) for f in files]


def digest(files, *steps):
    h = hashlib.sha256(PERL_PIN.encode() + repr((CONFIGURE, DISC_STUB)).encode())
    for step in steps:
        h.update(inspect.getsource(step).encode())
    for f in files:
        h.update(f.name.encode() + b"\0" + hashlib.sha256(f.read_bytes()).digest())
    return h.hexdigest()


def toolchain():
    home = safe(ROOT/"build/pcvr/stereo"/("gcc-" + PERL_PIN[:12]))
    for ready in home.glob("*/ready"):
        return ready.parent
    bundle = cached(PERL, PERL_PIN, PERL_URL)
    work = home/uuid.uuid4().hex[:8]
    work.mkdir(parents=True)
    with zipfile.ZipFile(bundle) as z:
        for info in z.infolist():
            if info.filename.startswith(PARTS) and not info.filename.startswith(SKIP):
                z.extract(info, work)
    (work/"ready").write_text(PERL_PIN)
    return work


def environment(tools, work):
    git = Path(shutil.which("git")).resolve()
    usr = next(p/"usr/bin" for p in git.parents if (p/"usr/bin/bash.exe").is_file())
    temp = work/"temp"
    temp.mkdir(exist_ok=True)
    keep = {k: v for k, v in os.environ.items() if k.upper() in
            ("SYSTEMROOT", "WINDIR", "COMSPEC", "PATHEXT", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE", "SYSTEMDRIVE")}
    ninja = Path(shutil.which("ninja")).parent
    path = os.pathsep.join([str(tools/"c/bin"), str(usr), str(Path(sys.executable).parent), str(ninja),
                            os.path.join(os.environ["SYSTEMROOT"], "System32")])
    return dict(keep, PATH=path, TMP=str(temp), TEMP=str(temp), TMPDIR=temp.as_posix(), HOME=str(work), LC_ALL="C",
                MSYSTEM="MINGW64", CHERE_INVOKING="1"), usr/"bash.exe"


def run(command, log, **kw):
    """Below normal priority: the computer stays usable while this builds."""
    with log.open("ab") as out:
        out.write(("\n$ " + " ".join(map(str, command)) + "\n").encode("utf8"))
        out.flush()
        tool = shutil.which(str(command[0]), path=kw["env"]["PATH"]) or command[0]
        subprocess.run([str(tool), *map(str, command[1:])], stdout=out, stderr=subprocess.STDOUT, check=True,
                       creationflags=getattr(subprocess, "BELOW_NORMAL_PRIORITY_CLASS", 0), **kw)


def sources(work):
    entry = pinned()
    archive = cached(FFMPEG, entry["sha256"], entry["url"])
    with tarfile.open(archive) as t:
        t.extractall(work, filter="data")
    tree = work/("FFmpeg-" + entry["revision"])
    # The headset's patcher, unmodified, on this scratch tree. Its only host
    # assumption is the name of the Python interpreter.
    spec = importlib.util.spec_from_file_location("thru3d_mvc_patch", safe(ROOT/PATCH))
    patcher = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(patcher)
    patcher.subprocess = types.SimpleNamespace(
        run=lambda argv, **kw: subprocess.run([sys.executable, "-B", *argv[1:]], **kw))
    patcher.apply_mvc_patch(tree, archive)
    edge = json.loads(safe(ROOT/EDGE).read_bytes())
    pack = safe(ROOT/"tmp/mvc-research"/("edge264-mvc-" + edge["revision"] + ".tar.gz"))
    if sha(pack) != edge["archive_sha256"]:
        raise ValueError("Expected the pinned MVC decoder archive")
    folder = tree/"libavcodec/edge264mvc"
    with tarfile.open(pack) as t:
        for member in t.getmembers():
            name = member.name.split("/", 1)[-1]
            if member.isfile() and (name in ("edge264mvc.h", "LICENSE_BSD.txt") or
                                    name.startswith("src/") and name.endswith((".c", ".h"))):
                target = folder/("LICENSE.BSD" if name == "LICENSE_BSD.txt" else name)
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(t.extractfile(member).read())
    # libdvdnav is GPL and stays out: DVDs have their own helper.
    (tree/"libavformat/dvd_nav.c").write_text(DISC_STUB, encoding="utf8")
    (tree/"libavformat/thru3d_dvd_title.c").unlink()
    make = tree/"libavformat/Makefile"
    make.write_text(once(make.read_text(encoding="utf8"), "bd_mvc.o dvd_nav.o dvdclut.o", "bd_mvc.o dvd_nav.o"),
                    encoding="utf8", newline="\n")
    disc = tree/"libavformat/bd_mvc.c"
    text = disc.read_text(encoding="utf8")
    text = once(text, "/* Private, versioned native preflight.",
                "/* The caller's reader for the preflight below; this library never opens paths. */\n"
                "__thread AVIOContext *thru3d_title_io;\n/* Private, versioned native preflight.")
    text = once(text, "    context->interrupt_callback = (AVIOInterruptCB){interrupt, opaque};\n    av_dict_set(&options, \"header_only\"",
                "    context->interrupt_callback = (AVIOInterruptCB){interrupt, opaque};\n    context->pb = thru3d_title_io;\n"
                "    av_dict_set(&options, \"header_only\"")
    # A 3D title with one eye, for a computer that cannot decode both in time.
    text = once(text, "    int header_only;\n", "    int header_only, flat;\n")
    text = once(text, "    s->is_mvc = s->ssif != NULL;\n",
                "    if (s->flat && s->ssif) { udfread_file_close(s->ssif); s->ssif = NULL; }\n    s->is_mvc = s->ssif != NULL;\n")
    text = once(text, "static const AVOption bd_options[] = {\n", """static const AVOption bd_options[] = {
    { "flat", "Leave the second eye out", offsetof(BdMvc, flat), AV_OPT_TYPE_BOOL, { .i64 = 0 }, 0, 1, AV_OPT_FLAG_DECODING_PARAM },
""")
    disc.write_text(text, encoding="utf8", newline="\n")
    # Every VR-ready PC has SSE4.1; AVX2 objects are picked at run time by the
    # decoder itself (its Makefile's x86-64-v2 / x86-64-v3 variants).
    make = tree/"libavcodec/Makefile"
    text = once(make.read_text(encoding="utf8"), "h264_mvc.o edge264mvc_all.o\n", "h264_mvc.o edge264mvc_all.o edge264mvc_v3.o\n")
    flags = "-std=gnu11 -D_GNU_SOURCE -O3 -fwrapv -flax-vector-conversions -Wno-override-init"
    text = once(text, "$(SUBDIR)edge264mvc_all.o: CFLAGS += " + flags,
                "$(SUBDIR)edge264mvc_all.o: CFLAGS += " + flags + " -march=x86-64-v2 -mtune=generic -DHAS_X86_64_V3\n"
                "$(SUBDIR)edge264mvc_v3.o: CFLAGS += " + flags + " -march=x86-64-v3 -mtune=generic '-DADD_VARIANT(f)=f\\#\\#_v3'")
    make.write_text(text, encoding="utf8", newline="\n")
    (tree/"libavcodec/edge264mvc_v3.c").write_text('#include "edge264mvc/src/edge264mvc_headers.c"\n', encoding="utf8")
    mvc = tree/"libavcodec/h264_mvc.c"
    text = once(mvc.read_text(encoding="utf8"), "settings.n_threads = 4;", "settings.n_threads = thru3d_mvc_threads;")
    mvc.write_text("int thru3d_mvc_threads = 4;\n" + text, encoding="utf8", newline="\n")
    parallel_views(tree)
    return tree


def parallel_views(tree):
    """Let the next picture start before this picture's first eye is finished.

    FFmpeg announces a frame-thread's setup when it meets the second view, which is after the
    whole first view: two cores at most. The second view's slice header and references only need
    the first view to exist, so its frame can be opened right away. Broken or unusual access
    units (parameter sets in between, failed setup) keep the original order.
    """
    head = tree/"libavcodec/hevc/hevcdec.h"
    head.write_text(once(head.read_text(encoding="utf8"), "    unsigned finish_setup_nal_idx;\n",
                         "    unsigned finish_setup_nal_idx;\n    unsigned ahead_nal_idx;\n    RefPicList ahead_rps[NB_RPS_TYPE];\n"), encoding="utf8", newline="\n")
    body = tree/"libavcodec/hevc/hevcdec.c"
    text = body.read_text(encoding="utf8")
    text = once(text, "static int decode_slice(HEVCContext *s, unsigned nal_idx, GetBitContext *gb)\n{", """
/* Open the second view's frame while the first view has not been decoded yet. */
static int start_second_view(HEVCContext *s, unsigned nal_idx)
{
    const unsigned next = s->finish_setup_nal_idx;
    const H2645NAL *nal = &s->pkt.nals[next];
    SliceHeader sh = s->sh;
    HEVCFrame *frame = s->cur_frame;
    const HEVCPPS *pps;
    RefPicList rps[NB_RPS_TYPE];
    const enum HEVCNALUnitType type = s->nal_unit_type;
    const int layer = s->nuh_layer_id, temporal = s->temporal_id;
    const int poc = s->poc, tid0 = s->poc_tid0, tiles = s->local_ctx[0].end_of_tiles_x;
    GetBitContext gb = nal->gb;
    HEVCLayerContext *l;
    int ret, idx;

    if (next <= nal_idx || !nal->nuh_layer_id || nal->type != type || nal->type > HEVC_NAL_CRA_NUT)
        return 0;
    for (unsigned i = nal_idx + 1; i < next; i++)
        if (s->pkt.nals[i].type >= HEVC_NAL_VPS && s->pkt.nals[i].type <= HEVC_NAL_PPS)
            return 0;
    idx = s->vps->layer_idx[nal->nuh_layer_id];
    if (idx <= 0 || !(s->layers_active_decode & (1 << idx)))
        return 0;
    l = &s->layers[idx];
    if (l->cur_frame)
        return 0;

    pps = av_refstruct_ref_c(s->pps);
    memcpy(rps, s->rps, sizeof(rps));
    s->sh.entry_point_offset = NULL;
    s->sh.offset = s->sh.size = NULL;
    s->nuh_layer_id = nal->nuh_layer_id;
    s->temporal_id  = nal->temporal_id;
    s->cur_layer    = idx; // names the view on the new frame
    ret = hls_slice_header(&s->sh, s, &gb);
    if (ret >= 0 && s->sh.first_slice_in_pic_flag) {
        ret = hevc_frame_start(s, l, next);
        if (ret >= 0) {
            s->ahead_nal_idx = next;
            memcpy(s->ahead_rps, s->rps, sizeof(rps));
        }
    }
    av_freep(&s->sh.entry_point_offset);
    av_freep(&s->sh.offset);
    av_freep(&s->sh.size);

    s->sh = sh;
    memcpy(s->rps, rps, sizeof(rps));
    s->cur_frame = frame;
    s->cur_layer = 0;
    s->nal_unit_type = type;
    s->nuh_layer_id = layer;
    s->temporal_id = temporal;
    s->poc = poc;
    s->poc_tid0 = tid0;
    s->local_ctx[0].end_of_tiles_x = tiles;
    av_refstruct_replace(&s->pps, pps);
    av_refstruct_unref(&pps);
    return ret == AVERROR(ENOMEM) ? ret : 0;
}

/* The second view's turn: put back what its early start had set. */
static void resume_second_view(HEVCContext *s, HEVCLayerContext *l)
{
    const HEVCPPS *pps = l->cur_frame->pps;

    s->ahead_nal_idx = 0;
    memcpy(s->rps, s->ahead_rps, sizeof(s->rps));
    av_refstruct_replace(&s->pps, pps);
    s->cur_frame = l->cur_frame;
    s->slice_idx = 0;
    s->first_nal_type = s->nal_unit_type;
    s->poc = s->sh.poc;
    if (pps->tiles_enabled_flag)
        s->local_ctx[0].end_of_tiles_x = pps->column_width[0] << pps->sps->log2_ctb_size;
}

static int decode_slice(HEVCContext *s, unsigned nal_idx, GetBitContext *gb)
{""")
    text = once(text, """    if (s->sh.first_slice_in_pic_flag) {
        if (l->cur_frame) {
            av_log(s->avctx, AV_LOG_ERROR, "Two slices""", """    if (s->sh.first_slice_in_pic_flag && l->cur_frame && s->ahead_nal_idx == nal_idx && nal_idx) {
        resume_second_view(s, l);
    } else if (s->sh.first_slice_in_pic_flag) {
        if (l->cur_frame) {
            av_log(s->avctx, AV_LOG_ERROR, "Two slices""")
    text = once(text, """        ret = hevc_frame_start(s, l, nal_idx);
        if (ret < 0)
            return ret;
    } else if (!l->cur_frame) {""", """        ret = hevc_frame_start(s, l, nal_idx);
        if (ret < 0)
            return ret;
        if (!layer_idx && s->avctx->active_thread_type == FF_THREAD_FRAME) {
            ret = start_second_view(s, nal_idx);
            if (ret < 0)
                return ret;
        }
    } else if (!l->cur_frame) {""")
    text = once(text, "    s->cur_frame = s->collocated_ref = NULL;\n    s->last_eos = s->eos;\n",
                "    s->cur_frame = s->collocated_ref = NULL;\n    s->ahead_nal_idx = 0;\n    s->last_eos = s->eos;\n")
    body.write_text(text, encoding="utf8", newline="\n")


def discs(work, env, log):
    """Static libbluray/libudfread with the same compiler, plus the headset's CLPI reader."""
    folder = work/"disc"
    folder.mkdir()
    bd, meson, _ = bluray.unpack(folder)
    out = folder/"out"
    local = dict(env, PYTHONPATH=str(folder/"meson"), CC="gcc", CXX="g++", AR="ar")
    run([*meson, "setup", out, bd, "--wrap-mode=nodownload", "--force-fallback-for=libudfread", "--default-library=static",
         "--buildtype=release", "-Dbdj_jar=disabled", "-Denable_tools=false", "-Denable_examples=false",
         "-Dfreetype=disabled", "-Dfontconfig=disabled", "-Dlibxml2=disabled"], log, cwd=folder, env=local)
    run(["ninja", "-C", out, "-j4"], log, cwd=folder, env=local)
    udfread, = out.rglob("libudfread.a")
    udf = bd/"contrib/libudfread/src"
    reader = folder/"clpi.o"
    run(["gcc", "-O2", "-DHAVE_CONFIG_H=1", "-D_FILE_OFFSET_BITS=64", "-I" + str(out), "-I" + str(bd/"src"),
         "-I" + str(bd/"src/libbluray"),
         "-DTHRU3D_BLURAY_CLPI_SOURCE=\"" + (bd/"src/libbluray/bdnav/clpi_parse.c").as_posix() + "\"",
         "-c", safe(ROOT/CLPI), "-o", reader], log, cwd=folder, env=local)
    # The original parser object makes way for the reader that includes it.
    archive = folder/"libthru3dbluray.a"
    objects = [p for p in out.rglob("*") if p.suffix in (".o", ".obj") and "libbluray.a.p" in p.parts]
    kept = [p for p in objects if not p.stem.endswith("clpi_parse.c")]
    if len(kept) != len(objects) - 1:
        raise ValueError("Pinned CLPI object differs")
    listing = folder/"objects.txt"
    listing.write_text("\n".join('"' + p.as_posix() + '"' for p in [*kept, reader]), encoding="utf8")
    run(["ar", "rcs", archive, "@" + str(listing)], log, cwd=folder, env=local)
    includes = [bd/"src", out/"src", folder/"include"]
    (folder/"include").mkdir()
    for name, src in (("libbluray", bd/"src/libbluray"), ("udfread", udf)):
        shutil.copytree(src, folder/"include"/name, ignore=lambda d, n: [i for i in n if not (i.endswith(".h") or (Path(d)/i).is_dir())])
    for name in ("clpi_data.h",):
        found, = bd.rglob(name)
        shutil.copyfile(found, folder/"include/libbluray"/name)
    return includes, [archive, udfread]


def compile_base(work, log):
    tools = toolchain()
    env, bash = environment(tools, work)
    includes, libs = discs(work, env, log)
    tree = sources(work)
    cflags = " ".join("-I" + p.as_posix() for p in reversed(includes))
    print("Configuring the stereo library", flush=True)
    run([bash, "./configure", *CONFIGURE, "--extra-cflags=" + cflags + " -Wno-pointer-sign"], log, cwd=tree, env=env)
    print("Compiling the stereo library", flush=True)
    run(["gmake", "-j4"], log, cwd=tree, env=env)
    config = (tree/"config.h").read_text(encoding="utf8")
    if "#define CONFIG_GPL 0" not in config or "#define CONFIG_NONFREE 0" not in config:
        raise ValueError("The stereo library must stay LGPL")
    (work/"base.json").write_text(json.dumps({"tree": tree.name, "libs": [str(p) for p in libs],
                                              "includes": [str(p) for p in includes], "tools": str(tools)}))
    return work


def base():
    key = digest(tool_files(), environment, sources, parallel_views, discs, compile_base)
    home = safe(ROOT/"build/pcvr/stereo"/("base-" + key[:16]))
    for ready in sorted(home.glob("*/base.json")):
        return ready.parent
    work = home/uuid.uuid4().hex[:6]
    work.mkdir(parents=True)
    log = work/"build.log"
    print("Stereo library log:", log, flush=True)
    return compile_base(work, log)


def notices(folder, info, dest):
    tree = folder/info["tree"]
    tools = Path(info["tools"])
    entry, edge = pinned(), json.loads(safe(ROOT/EDGE).read_bytes())
    readme = "\n".join([
        "Thru3D-Stereo.dll decodes 3D video that carries two coded views.",
        "It is built by tools/pcvr/stereo.py from unmodified upstream archives plus the adapters in",
        "native/mpv/mvc, native/mpv/spatial and app/pcvr/native, all published with the player's source.", "",
        "FFmpeg " + entry["revision"] + " (LGPL-2.1-or-later): " + entry["url"], "  SHA-256 " + entry["sha256"],
        "  configure " + " ".join(CONFIGURE),
        "edge264-mvc " + edge["revision"] + " (BSD-3-Clause): " + edge["archive_url"], "  SHA-256 " + edge["archive_sha256"],
        *["%s %s (%s): %s\n  SHA-256 %s" % (i["name"], i["version"], i["license"], i["url"], i["sha256"])
          for i in json.loads(safe(ROOT/bluray.LOCK).read_bytes())["libraries"]],
        "GCC 13.2.0 libgcc (GPL-3.0 with the GCC Runtime Library Exception) and mingw-w64 winpthreads (MIT):",
        "  " + PERL_URL, "  SHA-256 " + PERL_PIN, ""])
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("README.txt", readme)
        z.write(tree/"COPYING.LGPLv2.1", "FFmpeg/COPYING.LGPLv2.1")
        z.write(tree/"LICENSE.md", "FFmpeg/LICENSE.md")
        z.write(tree/"libavcodec/edge264mvc/LICENSE.BSD", "edge264-mvc/LICENSE.BSD")
        for name in ("LICENSE.libbluray", "LICENSE.libudfread"):
            z.write(safe(ROOT/"third_party/bluray"/name), "disc/" + name)
        for path in sorted((tools/"licenses").rglob("*")):
            part = path.relative_to(tools/"licenses").as_posix().lower()
            if path.is_file() and part.split("/")[0] in ("gcc", "winpthreads", "mingw-w64", "mingw-w64-crt", "mingw-w64-libs"):
                z.write(path, "toolchain/" + path.relative_to(tools/"licenses").as_posix())
    return dest


def build():
    """Returns the folder holding DLL and NOTICE."""
    folder = base()
    info = json.loads((folder/"base.json").read_text())
    own = [safe(ROOT/n) for n in (CORE, API, SPATIAL, SCAN)]
    key = digest(own, build, notices)[:16]
    out = folder/("link-" + key)
    if (out/"ready").is_file() and (out/"ready").read_text() == sha(out/DLL):
        return out
    out.mkdir(exist_ok=True)
    env, _ = environment(Path(info["tools"]), folder)
    tree = folder/info["tree"]
    libs = [tree/("lib" + n)/("lib" + n + ".a") for n in ("avfilter", "avformat", "avcodec", "avutil")]
    for f in own:
        shutil.copyfile(f, out/f.name)
    run(["gcc", "-shared", "-static", "-O2", "-std=gnu11", "-Wall", "-Wno-pointer-sign", "-D__USE_MINGW_ANSI_STDIO=1",
         '-DT3_REVISION="' + key + '"', "-I" + str(out), "-I" + str(tree), out/Path(CORE).name, "-o", out/DLL,
         "-Wl,--start-group", *libs, *info["libs"], "-Wl,--end-group", "-lws2_32", "-lbcrypt", "-lole32", "-luser32",
         "-lpthread", "-s", "-Wl,--exclude-all-symbols", "-Wl,--dynamicbase,--nxcompat,--high-entropy-va"],
        out/"link.log", cwd=out, env=env)
    notices(folder, info, out/NOTICE)
    (out/"ready").write_text(sha(out/DLL))
    return out


def install(dest, name=DLL):
    shutil.copyfile(build()/name, dest/name)
    return sha(dest/name)


if __name__ == "__main__":
    print(build())
