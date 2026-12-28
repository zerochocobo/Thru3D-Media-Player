"""The headset's frame interpolation and Anime4K, from the shared sources, on the PC's own GL context."""
from pathlib import Path
import re
import shutil

FILES = ("frame_interp.cpp", "draw_strips.h", "interp_glsl.h", "layer_copy.h", "anime4k.cpp", "anime4k.h", "anime4k_glsl.h")

# frame_interp.cpp draws into the compositor's image in linear light. Godot's texture keeps the frame's own values.
DRAW = """
float frame_interp::pair_draw(GLuint image, jlong before_id, jlong after_id, float phase) {
    Engine& e = pair_engine;
    const Kept* first = kept_of(e, before_id);
    const Kept* second = kept_of(e, after_id);
    if (!image || (!first && !second)) return -1.0f;
    Saved saved;
    const Pair* pair = first && second ? pair_of(e, before_id, after_id) : nullptr;
    int only = 0;
    if (!second || (first && phase <= 0.0f)) only = 1;
    else if (!first || phase >= 1.0f) only = 2;
    else if (!pair) only = phase < 0.5f ? 1 : 2;
    const GLuint a = first ? first->texture : second->texture, b = second ? second->texture : first->texture;
    if (!between(e, a, b, pair, phase, e.width, e.height, image, false, only)) return -1.0f;
    return only == 1 ? 0.0f : only == 2 ? 1.0f : phase;
}
"""


def apply(src, patch):
    here = Path(__file__).parent
    for name in ("pcvr_gles.h", "pcvr_picture.h", "pcvr_picture.cpp", "pcvr_key.inc"):
        shutil.copyfile(here / name, src / name)

    def shared(name):
        text = (here / name).read_text(encoding="utf8")
        # pcvr_gles.h stands in for the Android and GLES headers; the rest of the includes are its own.
        return re.sub(r'^#(?:include <(?:jni|android|EGL|GLES).*|define EGL_EGLEXT_PROTOTYPES|pragma once|include "(?:draw_strips|interp_glsl|layer_copy|anime4k)\.h")\n',
                      "", text, flags=re.M)

    def once(text, old, new):
        if text.count(old) != 1:
            raise ValueError("Review shared picture code: " + old)
        return text.replace(old, new)

    header = shared("layer_copy.h")
    header = header[header.index("namespace frame_interp {"):]
    header = once(header, "/** Frees the copies and everything made for them. */",
                  "float pair_draw(GLuint image, jlong before_id, jlong after_id, float phase);\n/** Frees the copies and everything made for them. */")
    interp = shared("frame_interp.cpp")
    end = "/** Estimates the motion between two decoder frames (copy thread)"
    if interp.count(end) != 1:
        raise ValueError("Review shared interpolation entry points")
    # From there on: the decoder's buffers, over JNI.
    interp = interp[:interp.index(end)] + DRAW
    interp = once(interp, "eglGetProcAddress(\"glGetQueryObjectui64vEXT\")", "wglGetProcAddress(\"glGetQueryObjectui64v\")")
    (src / "pcvr_interp.inc").write_text(header + shared("draw_strips.h") + shared("interp_glsl.h") + interp, encoding="utf8")
    networks = shared("anime4k.cpp")
    networks = once(networks, '#include "anime4k_glsl.h"\n', shared("anime4k_glsl.h"))
    (src / "pcvr_anime4k.inc").write_text(shared("anime4k.h") + networks, encoding="utf8")
    patch(src, "register_types.cpp", [
        ('#include "pcvr_io.h"', '#include "pcvr_io.h"\n#include "pcvr_picture.h"'),
        ("GDREGISTER_CLASS(PcvrStorage);", "GDREGISTER_CLASS(PcvrStorage);\n    GDREGISTER_CLASS(PcvrPicture);\n    GDREGISTER_CLASS(PcvrKey);"),
        # The hook on the eye buffers has to be there before the engine starts OpenXR.
        ("    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {\n        return;\n    }\n    // print_codecs();",
         "    if (p_level == MODULE_INITIALIZATION_LEVEL_CORE) {\n        GDREGISTER_CLASS(PcvrEyes);\n        PcvrEyes::start();\n    }\n"
         "    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {\n        return;\n    }\n    // print_codecs();"),
        ("    pcvr_close_all();\n", "    pcvr_close_all();\n    PcvrEyes::finish();\n"),
        ("set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SERVERS)",
         "set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_CORE)"),
    ])
