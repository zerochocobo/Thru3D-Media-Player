extends RefCounted
## A film or photo on a flat screen hides what stands behind it, also what a room blends in: glass, leaves, lamps.
## Those are sorted by their middles, so a large window behind the screen may come after it and land on the picture.
## The headset's hole for its video layer goes first and writes depth. Here the picture goes first, and a second pass
## over the same surface writes the depth.
const SurfaceFacing := preload("res://scripts/surface_facing.gd")
const FIRST := -124 # after the glow around the screen, before everything a room blends in
const MOVES := ["focus_scale","focus_offset","focus_centre"]
static var _shader: Shader
var _surface: ShaderMaterial

func sync(material: ShaderMaterial, solid: bool, edge := Vector4.ZERO, front_only := false) -> void:
	if not material: return
	if not solid:
		if _surface and material.next_pass==_surface:
			material.next_pass = null
			material.render_priority = 0
		return
	if not _surface:
		if not _shader:
			_shader = Shader.new()
			_shader.code = """shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_always, shadows_disabled, fog_disabled;
#include "res://shaders/screen_edge.gdshaderinc"
uniform float focus_scale = 1.0;
uniform vec3 focus_offset = vec3(0.0);
uniform vec3 focus_centre = vec3(0.0);
void vertex() { VERTEX = VERTEX * focus_scale + focus_centre + (int(VIEW_INDEX) == 0 ? -focus_offset : focus_offset); }
void fragment() {
	if (screen_coverage(UV) <= 0.0) { discard; }
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
"""
		_surface = ShaderMaterial.new()
		_surface.shader = _shader
		_surface.render_priority = FIRST+1
	SurfaceFacing.apply(_surface,front_only)
	_surface.set_shader_parameter("screen_edge",edge)
	for name in MOVES: _surface.set_shader_parameter(name,material.get_shader_parameter(name))
	if material.next_pass==_surface and material.render_priority==FIRST: return
	material.next_pass = _surface
	material.render_priority = FIRST
