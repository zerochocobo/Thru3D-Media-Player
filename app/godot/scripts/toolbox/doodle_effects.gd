extends RefCounted
## Drawings carry ordinary PBR materials and static geometry. A second
## texture coordinate can describe the moving part in model space. Reapply
## only to a private drawing instance, never to a shared imported mesh.
## TubeBrush's extra radius coordinate in Open Brush inspired the packing.
const BASE := """shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled, %s;
uniform vec4 ink : source_color;
uniform float level = 1.0;
uniform float sample_time = -1.0;
uniform float style = 0.0;
varying vec3 effect;
void vertex() {
	float t = sample_time < 0.0 ? TIME : sample_time;
	%s
}
void fragment() {
	float t = sample_time < 0.0 ? TIME : sample_time;
	%s
	ALBEDO = paint * level;
}
"""

const SOLID_VERTEX := """
	effect = vec3(0.5 + 0.5*dot(NORMAL, vec3(-0.40,0.55,0.73)), UV.x, 0.0);
"""
const SOLID_FRAGMENT := """
	float shade = clamp(effect.x,0.0,1.0);
	vec3 paint = ink.rgb * (0.42 + 0.54*shade);
	paint += 0.13*pow(shade,16.0);
"""
const RIBBON_FRAGMENT := """
	float glint = smoothstep(0.88,1.0,cos(effect.y*19.0-t*2.7+style*0.34));
	vec3 paint = mix(ink.rgb * (0.65 + 0.35*effect.x),vec3(1.0),glint*0.38);
"""

## Local radius and accumulated distance, not world axes. A loop can turn
## back and still carry its pool of light from the start towards the tip.
const TUBE_VERTEX := """
	effect = vec3(UV.x,UV.y,0.0);
"""
const ARC_MOTION := """
	float kink = 0.46*sin(t*10.0 + UV.x*124.0) + 0.31*sin(t*14.0 - UV.x*201.0);
	VERTEX += vec3(0.30*kink,kink,0.53*kink)*UV.y;
"""
const TUBE_FRAGMENT := """
	float facing = clamp(dot(normalize(NORMAL),normalize(VIEW)),0.0,1.0);
	float sweep = cos(effect.x*34.0-t*4.7);
	float spark = smoothstep(0.70,1.0,sweep);
	float core = smoothstep(0.65-spark*0.35,0.995,facing);
	vec3 paint = mix(ink.rgb*(0.70+0.30*sweep),vec3(1.0),0.87*core+0.11*spark);
"""
const BOLT_FRAGMENT := """
	float facing = clamp(dot(normalize(NORMAL),normalize(VIEW)),0.0,1.0);
	float charge = smoothstep(-0.50,0.96,sin(effect.x*42.0-t*8.2+0.75*sin(t*3.0)));
	vec3 paint = mix(ink.rgb,vec3(1.0),0.08+0.86*facing*(0.4+0.6*charge));
"""
const HALO_VERTEX := """
	float pulse = 0.5+0.5*cos(UV.x*34.0-t*4.7);
	// Clamp near the eyes to bound transparent overdraw at large scales.
	float extent = min(max(UV.y,0.0)*2.7, 0.035);
	VERTEX += NORMAL*extent*(0.83+0.17*pulse);
	effect = vec3(UV.x,pulse,0.0);
"""
const HALO_FRAGMENT := """
	float cos_a = clamp(dot(normalize(NORMAL),normalize(VIEW)),0.0,1.0);
	float field = cos_a*cos_a;
	field *= field*field;
	vec3 paint = ink.rgb;
	ALPHA = field*(0.36+0.42*effect.y) * level;
"""

## UV/UV2 carry each corner's displacement from its star and the star
## radius. The whole faceted star breathes and drifts as one object.
const STAR_VERTEX := """
	vec3 d = vec3(UV,UV2.x);
	vec3 center = VERTEX-d;
	float r = clamp(UV2.y,0.0001,0.25);
	float phase = dot(center,vec3(75.7,109.5,133.6));
	float life = sin(phase + t*2.6+0.65*sin(phase+t*0.6));
	float w = t*1.55+phase;
	float turn = 0.45*sin(w);
	d.xy = mat2(vec2(cos(turn),sin(turn)),vec2(-sin(turn),cos(turn)))*d.xy;
	vec3 drift = vec3(0.43*sin(w),0.80*cos(1.21*w),0.31*sin(0.85*w))*r;
	float fraction = length(d)/r;
	effect = vec3(0.5+0.5*life, fraction, 1.0-step(0.275,fraction));
	VERTEX = center + drift + d*(0.90+0.43*life)*%s;
"""
const STAR_FRAGMENT := """
	float flash = smoothstep(0.65,1.0,effect.x);
	float heart = 1.0-smoothstep(0.2,0.85,effect.y);
	vec3 paint = mix(vec3(1.0,0.40,0.055),vec3(1.0,0.91,0.43),effect.x);
	paint = mix(paint,vec3(1.0,1.0,0.94),clamp(heart+0.8*flash,0.0,1.0));
"""
const STAR_HALO_FRAGMENT := """
	vec3 paint = vec3(1.0,0.65,0.09);
	ALPHA = smoothstep(0.0,0.91,effect.z)*(0.39+0.61*effect.x) * level;
"""

## Both wings rotate about the same local axis. Distances to the hinge,
## roll and wingspan survive the GLB and the player's packed-scene cache.
const WING_VERTEX := """
	vec3 z = normalize(NORMAL);
	vec3 ref = abs(z.y) < 0.9 ? vec3(0.0,1.0,0.0) : vec3(1.0,0.0,0.0);
	vec3 axis = normalize(ref-z*dot(z,ref));
	vec3 x = cos(UV2.x)*axis + sin(UV2.x)*cross(z,axis);
	vec3 y = cross(z,x);
	vec3 center = VERTEX-x*UV.x-y*UV.y;
	float r = clamp(UV2.y,0.0001,0.5);
	float phase = dot(center,vec3(8.1,15.0,34.0));
	float flap = 0.45+0.77*sin(t*6.0+phase+1.30*sin(t*0.88+phase));
	vec3 drift = (0.17*x*sin(t+phase)+0.24*y*cos(t*2.1+phase)+0.13*z*sin(t*1.7+phase))*r;
	VERTEX += drift + x*UV.x*(cos(flap)-1.0) + z*abs(UV.x)*sin(flap);
	effect = vec3(abs(UV.x)/r,UV.y/r,sin(flap));
"""
const WING_FRAGMENT := """
	vec3 paint = ink.rgb;
	if (style > 0.0) {
		paint = mix(ink.rgb,vec3(1.0,0.89,0.62),0.50*(1.0-smoothstep(0.0,0.72,effect.x)));
		paint = mix(paint,vec3(0.88,0.98,1.0),0.18*(0.5+0.5*effect.z));
	}
"""

static func _pass(cache: Dictionary, kind: String, vertex: String, fragment: String, tint: Color,
		options: String = "cull_back", style: float = 0.0) -> ShaderMaterial:
	if not cache.has(kind):
		var shader := Shader.new()
		shader.code = BASE % [options, vertex, fragment]
		cache[kind] = shader
	var mat := ShaderMaterial.new()
	mat.shader = cache[kind]
	mat.set_shader_parameter("ink", tint)
	mat.set_shader_parameter("style", style)
	return mat

static func material(label: String, tint: Color, cache: Dictionary, coords: bool = true) -> ShaderMaterial:
	if cache.has(label): return cache[label]
	var mat: ShaderMaterial
	if label.begins_with("Round_"):
		mat = _pass(cache, "round", SOLID_VERTEX, SOLID_FRAGMENT, tint)
	elif label.begins_with("Neon_") or label.begins_with("Bolt_"):
		var bolt := label.begins_with("Bolt_")
		var motion := ARC_MOTION if bolt else ""
		# Old drawing meshes had no distance or particle coordinates.
		# Give them a spatial wave rather than pulsing an entire model.
		var tube := TUBE_VERTEX if coords else "effect = vec3(dot(VERTEX,vec3(0.76,0.61,0.23)),0.0,0.0);"
		mat = _pass(cache, "bolt" if bolt else "neon", motion+tube, BOLT_FRAGMENT if bolt else TUBE_FRAGMENT, tint)
		if coords:
			mat.next_pass = _pass(cache, "bolt_glow" if bolt else "halo", motion+HALO_VERTEX, HALO_FRAGMENT, tint, "blend_add, depth_draw_never")
	elif label == "Gold":
		if coords:
			mat = _pass(cache, "star", STAR_VERTEX % "1.0", STAR_FRAGMENT, tint)
			mat.next_pass = _pass(cache, "glints", STAR_VERTEX % "2.35", STAR_HALO_FRAGMENT, tint, "blend_add, depth_draw_never")
		else:
			mat = _pass(cache,"old_star","effect = vec3(0.5+0.5*sin(t*2.7+dot(VERTEX,vec3(16.0,11.0,5.0))),0.6,0.0);",STAR_FRAGMENT,tint)
	elif label.begins_with("Band") and coords:
		mat = _pass(cache, "ribbon", SOLID_VERTEX, RIBBON_FRAGMENT, tint, "cull_back", float(label.right(1)))
	elif (label.begins_with("Wing_") or label in ["Velvet", "Pearl"]) and coords:
		mat = _pass(cache, "wing", WING_VERTEX, WING_FRAGMENT, tint, "cull_disabled", 1.0 if label.begins_with("Wing_") else 0.0)
	if mat:
		mat.resource_name = label
		cache[label] = mat
	return mat

static func attach(root: Node3D, dim: float = 1.0) -> Array:
	var out := []
	var cache := {}
	var objects := root.find_children("*","MeshInstance3D",true,false)
	if root is MeshInstance3D: objects.append(root)
	for obj: MeshInstance3D in objects:
		if not obj.mesh: continue
		for i in obj.mesh.get_surface_count():
			var source := obj.get_active_material(i) as BaseMaterial3D
			if not source: continue
			var label := source.resource_name
			var format: int = obj.mesh.surface_get_format(i)
			var has_uv := bool(format & Mesh.ARRAY_FORMAT_TEX_UV)
			if label in ["Gold","Velvet","Pearl"] or label.begins_with("Wing_"):
				has_uv = has_uv and bool(format & Mesh.ARRAY_FORMAT_TEX_UV2)
			var tint := source.emission if source.emission_enabled else source.albedo_color
			var mat := material(label, tint, cache, has_uv)
			if not mat: continue
			obj.set_surface_override_material(i, mat)
			obj.extra_cull_margin = maxf(obj.extra_cull_margin, 0.1)
			if mat not in out: out.append(mat)
	set_dim(out, dim)
	return out

static func set_dim(effects: Array, level: float) -> void:
	for mat: ShaderMaterial in effects:
		mat.set_shader_parameter("level", level)
		if mat.next_pass: mat.next_pass.set_shader_parameter("level", level)
