"""Wrap the shared XR layer GLSL kernels for PC Godot canvas passes."""
import json
from isolation import ROOT, git, safe

HEADER = "native/xr-layer/picture_glsl.h"


def kernel(source, name):
    marker = "#define " + name + "_GLSL \\"
    if source.count(marker) != 1:
        raise ValueError("Review " + name + " kernel")
    lines = source.split(marker, 1)[1].strip().splitlines()
    chunks = []
    for line in lines:
        chunks.append(json.loads(line.rstrip("\\ ").strip()))
        if not line.endswith("\\"):
            break
    return "".join(chunks)


def shaders(revision=None):
    raw = git("show", revision + ":" + HEADER) if revision else safe(ROOT / HEADER).read_bytes()
    source = raw.decode("utf8").replace("\r", "")
    denoise = kernel(source, "DENOISE").replace("near(", "neighbour(")
    easu = kernel(source, "EASU")
    # Full image with per-eye clamping, so there is no gaze window.
    guard = "  if (window_weight(uv, 1.05) <= 0.0) { result = vec4(0.0); return; }"
    if guard not in easu or easu.count("result =") != 2 or easu.count("void main()") != 1:
        raise ValueError("Review EASU entry")
    easu = easu.replace(guard, "").replace("void main()", "vec4 easu(vec2 uv)").replace("result =", "return")
    rcas = kernel(source, "RCAS")
    preamble = """shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D pc_frame : filter_linear,repeat_disable;
uniform vec2 source;
uniform vec2 eyes;
uniform vec2 setting;
varying vec2 point;
void vertex() { point = UV; }
vec3 sample_at(vec2 pixel) {
    vec2 span = source / eyes;
    vec2 origin = floor(point * eyes) * span;
    vec2 p = clamp(pixel, origin + vec2(0.5), origin + span - vec2(0.5));
    return textureLod(pc_frame, p / source, 0.0).rgb;
}
"""
    passes = {
        "DENOISE": """vec3 neighbour(vec2 d) {return sample_at(point * source + setting.x * d);}
""" + denoise + "void fragment(){COLOR=vec4(denoised(setting.y),1.0);}",
        "EASU": """vec3 tap(vec2 cell,vec2 d) {return sample_at(cell + d + vec2(0.5));}
""" + easu + "void fragment(){COLOR=easu(UV);}",
        "RCAS": rcas + """
void fragment() {
    vec2 p = UV * source;
    vec2 x = vec2(1.0,0.0);
    vec2 y = vec2(0.0,1.0);
    COLOR = vec4(rcas(sample_at(p), sample_at(p-y), sample_at(p-x), sample_at(p+x), sample_at(p+y), setting.x, setting.y),1.0);
}""",
    }
    return "extends RefCounted\n" + "".join('const '+k+' := """'+preamble+v+'"""\n' for k,v in passes.items())
