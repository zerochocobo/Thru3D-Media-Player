"""Assemble only the 2D texture variant of the production ES bridge into the PC decoder."""
from pathlib import Path
import re
import shutil


def apply(src):
    here = Path(__file__).parent
    for name in ("pcvr_fill.h", "pcvr_page.h", "pcvr_share.h", "pcvr_focus.h", "photo_depth.h", "photo_rotation.h", "near_foreground.h", "near_edge_fade.h"):
        shutil.copyfile(here / name, src / name)
    bridge = (here / "render_bridge.cpp").read_text(encoding="utf8")

    def section(start, end):
        assert bridge.count(start) == 1, start
        pos = bridge.index(start)
        return bridge[pos:bridge.index(end, pos + len(start))]

    glsl = (here / "ease_fill_shaders.h").read_text(encoding="utf8")
    # Reuse both final passes, including the two samples on either side of a
    # disocclusion. Earlier passes still own all four of their map channels.
    def once(text, old, new):
        if text.count(old) != 1:
            raise ValueError("Review layered stereo adapter: " + old)
        return text.replace(old, new)

    glsl = once(glsl, "vec3 colour(float x) {", """uniform sampler2D pc_matte;
uniform bool pc_has_matte;
vec4 colour(float x) {""")
    glsl = once(glsl, "return texture(source, clamp(unturn(vec2(x, line)), trim.xy + edge, vec2(1.0) - trim.zw - edge) * uv_scale).rgb;",
                """vec2 p = clamp(unturn(vec2(x, line)), trim.xy + edge, vec2(1.0) - trim.zw - edge);
    vec3 rgb = texture(source, p * uv_scale).rgb;
    if (!pc_has_matte) return vec4(rgb, 1.0);
    // Mono inference packs the mask twice. Clamp at the first eye's centres.
    vec2 inset = vec2(0.5) / vec2(textureSize(pc_matte, 0)) * vec2(2.0, 1.0);
    vec2 q = clamp(p, inset, vec2(1.0)-inset) * vec2(0.5, 1.0);
    return vec4(rgb, textureLod(pc_matte, q, 0.0).r);""")
    glsl = once(glsl, "vec3 rgb = mix(colour(x), colour(other), share);", "vec4 rgba = mix(colour(x), colour(other), share);")
    glsl = once(glsl, "vec3 rgb = colour(x);", "vec4 rgba = colour(x);")
    glsl = once(glsl, "result = vec4(rgb, 1.0);", "result = rgba;")
    glsl += section("constexpr const char* vertex =", "constexpr const char* copy_fragment")
    glsl += section("constexpr const char* warp_frame_2d =", "constexpr const char* warp_frame_oes")
    glsl = re.sub(r"precision highp (float|int);", "", glsl.replace("#version 300 es", "#version 330 core"))
    glsl = re.sub(r"\b(highp|lowp|mediump)\s+", "", glsl)
    (src / "pcvr_glsl.inc").write_text(glsl, encoding="utf8")

    common = section("    GLuint ease_window_2d =", "    GpuTimer map_timer")
    # CPU gradient limiting must also work under Vulkan and without WGL.
    index = common.index("    float near_limit_shift =")
    (src / "pcvr_limit.inc").write_text(common[index:], encoding="utf8")
    common = common[:index] + section("    void target(GLuint texture,", "    bool poll(Slot&")
    draw = section("    GLuint ease_pair(Slot&", "    GLuint warp(jlong")
    # Godot owns the input, target and command stream. GLES external images,
    # cross-context sync and Android timers are not part of this path.
    draw = draw[:draw.index("        if (slot.alpha_fence)")] + "        ++ease_frames; return slot.warp;\n    }\n"
    draw = draw[:draw.index("        if (!slot.warp)")] + draw[draw.index("        const auto bind ="):]
    draw = draw[:draw.index("            if (slot.decoder_texture)")] + draw[draw.index("            } else {") + len("            } else "):]
    draw = draw.replace("if (!ease_frame_oes)", "if (!ease_edges_2d)")
    draw = re.sub(r"^.*(?:program\(\(std::string\(warp_frame_oes|glInvalidateFramebuffer|(?:map|frame)_timer\.).*\n", "", draw, flags=re.M)
    draw = re.sub(r"slot.decoder_texture \? ease_\w+_oes : ", "", draw)
    draw = once(draw, "curved_near(slot.near)", "curved_already ? slot.near : curved_near(slot.near)")
    draw = draw.replace("warp_maps++;", "").replace("const auto bind = []", "const auto bind = [this]")
    draw = once(draw, 'glUniform1i(glGetUniformLocation(prog, "window"), 4);',
                """glUniform1i(glGetUniformLocation(prog, "window"), 4);
            bind(5, slot.matte);
            glUniform1i(glGetUniformLocation(prog, "pc_matte"), 5);
            glUniform1i(glGetUniformLocation(prog, "pc_has_matte"), slot.matte != 0);""")
    assert not any(word in draw for word in ("oes", "slot.decoder", "_timer.", "glInvalidate"))
    assert draw.count("glDrawArrays(") == 6 and "pass < 2" in draw and "#define PRECISE" in draw
    (src / "pcvr_pair.inc").write_text(common + draw, encoding="utf8")
