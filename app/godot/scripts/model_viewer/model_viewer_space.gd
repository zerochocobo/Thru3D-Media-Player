extends Node3D
## What the model viewer draws round a model (docs/design/MODEL_VIEWER_PLAN_20261204_CN.md):
## the line-drawn floor of the built-in "Wireframe space" scene, and two measuring tools that stay
## in any scene — a box round the model with its width, depth and height written on three edges,
## and a 1.70 m person outline standing beside it at the model's own scale.
## Everything is unshaded lines and a few labels: next to nothing for the GPU.
const GRID_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled;
uniform vec3 line_color : source_color = vec3(0.45, 0.74, 1.0);
uniform vec3 centre = vec3(0.0);
// Where the lines cross and which way they run: square to the way the model was set down facing,
// so they run straight ahead of the viewer, and fixed on the floor, so a model moved slides over them.
uniform vec3 anchor = vec3(0.0);
uniform vec3 across = vec3(1.0, 0.0, 0.0);
uniform vec3 ahead = vec3(0.0, 0.0, -1.0);
uniform float major_step = 1.0;
uniform float minor_step = 0.1;
uniform float major_alpha = 0.5;
uniform float minor_alpha = 0.2;
uniform float fine_radius = 2.5;
uniform float fade_radius = 14.0;
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float lines(vec2 p, float step) {
	vec2 q = p / step;
	vec2 g = abs(fract(q - 0.5) - 0.5) / max(fwidth(q), vec2(0.0001));
	return 1.0 - min(min(g.x, g.y), 1.0);
}

void fragment() {
	vec3 w = world - anchor;
	vec2 p = vec2(dot(w, across), dot(w, ahead));
	float d = length(world.xz - centre.xz);
	float major = lines(p, major_step) * major_alpha;
	float minor = lines(p, minor_step) * minor_alpha * (1.0 - smoothstep(fine_radius * 0.55, fine_radius, d));
	ALBEDO = line_color;
	ALPHA = max(major, minor) * (1.0 - smoothstep(fade_radius * 0.35, fade_radius, d));
}
"""
## A 1.70 m person from the front, in outline: 34 units to the metre, the
## view box cut to the figure so the picture is exactly as tall as the person.
const PERSON_SVG := '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0.5 22 56.9"><g fill="none" stroke="white" stroke-width="0.4" stroke-linejoin="round" stroke-linecap="round"><circle cx="11" cy="4" r="3.3"/><path d="M12.1 7.3V8.7L16.4 9.6Q17.9 9.9 18 11.4L18.7 22 19.1 31.5Q19.2 35.6 18.3 35.6Q17.4 35.6 17.2 34L16.9 30.5 16.2 21.5 15.5 14.2 15.2 21Q14.6 24.5 15.5 29.5L15.2 42 14.3 54.2Q15.8 56.2 15.6 57.2H12.4L12 54 11.7 42 11 31.8 10.3 42 10 54 9.6 57.2H6.4Q6.2 56.2 7.7 54.2L6.8 42 6.5 29.5Q7.4 24.5 6.8 21L6.5 14.2 5.8 21.5 5.1 30.5 4.8 34Q4.6 35.6 3.7 35.6Q2.8 35.6 2.9 31.5L3.3 22 4 11.4Q4.1 9.9 5.6 9.6L9.9 8.7V7.3"/></g></svg>'
const PERSON_HEIGHT := 1.70
const PERSON_ASPECT := 22.0 / 56.9
## The person is drawn while it stands between these heights as shown: under a centimetre it is a
## speck, and beside something magnified (a ring shown the size of a melon) it would be a giant.
const PERSON_SHOWN := Vector2(0.01, 2.5)
const EDGE := 0.0035
const ACCENT := Color(0.45, 0.78, 1.0)
var floor_grid := MeshInstance3D.new()
## A small grid under a model held up off the floor (hand size), so its base still reads.
var plate := MeshInstance3D.new()
var box := Node3D.new()
var person := MeshInstance3D.new()
var labels: Array[Label3D] = []
var person_label := Label3D.new()
var _edges: Array[MeshInstance3D] = []
var _edge_material := StandardMaterial3D.new()
## What it measures: the model's box in its own unscaled space and how it stands, the scale shown, the eye.
var _measured := {}

func _ready() -> void:
	var shader := Shader.new()
	shader.code = GRID_SHADER
	for grid in [floor_grid, plate]:
		var plane := PlaneMesh.new()
		plane.size = Vector2.ONE
		var material := ShaderMaterial.new()
		material.shader = shader
		material.render_priority = -2
		plane.material = material
		grid.mesh = plane
		grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(grid)
	floor_grid.scale = Vector3(32, 1, 32)
	plate.visible = false
	(plate.mesh.material as ShaderMaterial).set_shader_parameter("major_step", 0.1)
	(plate.mesh.material as ShaderMaterial).set_shader_parameter("minor_step", 0.01)
	_edge_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_edge_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_edge_material.albedo_color = Color(ACCENT, 0.75)
	_edge_material.render_priority = 4
	var bar := BoxMesh.new()
	bar.size = Vector3.ONE
	bar.material = _edge_material
	for index in 12:
		var edge := MeshInstance3D.new()
		edge.mesh = bar
		edge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		box.add_child(edge)
		_edges.append(edge)
	add_child(box)
	for index in 3:
		var label := _make_label(32)
		box.add_child(label)
		labels.append(label)
	var quad := QuadMesh.new()
	quad.size = Vector2(PERSON_HEIGHT * PERSON_ASPECT, PERSON_HEIGHT)
	quad.center_offset = Vector3(0, PERSON_HEIGHT * 0.5, 0)
	var face := StandardMaterial3D.new()
	face.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	face.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	face.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	face.albedo_color = Color(1, 1, 1, 0.55)
	face.render_priority = 4
	var image := Image.new()
	image.load_svg_from_string(PERSON_SVG % [352, 910])
	image.fix_alpha_edges()
	image.generate_mipmaps()
	face.albedo_texture = ImageTexture.create_from_image(image)
	quad.material = face
	person.mesh = quad
	person.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(person)
	person_label = _make_label(26)
	person_label.modulate = Color(1, 1, 1, 0.7)
	person.add_child(person_label)

func _make_label(size: int) -> Label3D:
	var label := Label3D.new()
	label.font_size = size * 2
	label.pixel_size = 0.0006
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = ACCENT.lightened(0.35)
	label.outline_size = 10
	label.outline_modulate = Color(0.02, 0.03, 0.05, 0.85)
	label.render_priority = 6
	label.outline_render_priority = 5
	label.no_depth_test = true
	label.font = preload("res://scripts/ray_menu.gd").ui_font()
	return label

## Which way the floor's lines run (level, `facing` straight ahead) and a point they cross at: set
## where a model is set down facing the viewer, so the lines run along their view and the model's
## sides, not across them at whatever angle the play area's axes happen to lie.
var facing := Vector3.FORWARD
var anchor := Vector3.ZERO

func set_frame(ahead: Vector3, at: Vector3) -> void:
	ahead.y = 0.0
	facing = ahead.normalized() if ahead.length() > 0.01 else Vector3.FORWARD
	anchor = at
	var turn := Basis.looking_at(facing, Vector3.UP)
	floor_grid.global_transform = Transform3D(turn.scaled(Vector3(32, 1, 32)), Vector3(at.x, floor_grid.global_position.y, at.z))
	for grid in [floor_grid, plate]: _aim(grid, turn)
	(floor_grid.mesh.material as ShaderMaterial).set_shader_parameter("anchor", at)

func _aim(grid: MeshInstance3D, turn: Basis) -> void:
	var material := grid.mesh.material as ShaderMaterial
	material.set_shader_parameter("across", turn.x)
	material.set_shader_parameter("ahead", -turn.z)

## The line-drawn floor (the scene) on or off; `floor_y` is where the play area's floor is.
func show_floor(on: bool, floor_y: float = 0.0) -> void:
	floor_grid.visible = on
	floor_grid.global_position = Vector3(floor_grid.global_position.x, floor_y, floor_grid.global_position.z)

## Draws round `model`: `extent` its box (centre, size) in its own space at scale 1, `eye` where
## the viewer looks from, `tools` {box, person, floor: the line-drawn floor is showing}.
## The box is the model's own and turns with it, so its three lengths never change while the model
## is turned in the hand; they are the model's real lengths at whatever size it is shown. The
## person beside it is scaled with it, so the two always compare true.
func measure(model: Node3D, centre: Vector3, extent: Vector3, eye: Vector3, tools: Dictionary, floor_y: float) -> void:
	var scale_now := model.global_basis.get_scale().x
	var turn := model.global_basis.orthonormalized()
	var middle := model.global_transform * centre
	var size := extent * scale_now
	var half := size * 0.5
	box.visible = tools.get("box", true)
	box.global_transform = Transform3D(turn, middle)
	var index := 0
	for axis in 3:
		for a in [-1.0, 1.0]:
			for b in [-1.0, 1.0]:
				var at := Vector3.ZERO
				var other := [(axis + 1) % 3, (axis + 2) % 3]
				at[other[0]] = a * half[other[0]]
				at[other[1]] = b * half[other[1]]
				var length := Vector3.ONE * EDGE
				length[axis] = size[axis] + EDGE
				_edges[index].transform = Transform3D(Basis.from_scale(length), at)
				index += 1
	# One label per length, on the three edges that meet at the corner that reads best from here
	# (near and low), so no two labels land on each other. Each sits just outside its edge, away
	# from the middle, so it never lies across the model.
	var corner := Vector3.ONE
	var corner_score := INF
	for index_corner in 8:
		var signs := Vector3(1 if index_corner & 1 else -1, 1 if index_corner & 2 else -1, 1 if index_corner & 4 else -1)
		var placed := box.global_transform * (signs * half)
		var score := placed.distance_to(eye) + (placed.y - middle.y) * 2.0
		if score < corner_score:
			corner_score = score
			corner = signs
	var lift := maxf(0.02, size.length() * 0.03)
	for axis in 3:
		var at := corner * half
		at[axis] = 0.0
		labels[axis].text = length_text(extent[axis])
		labels[axis].position = at + (at.normalized() * lift * 2.0 if at.length() > 0.0001 else Vector3.ZERO)
	# Labels read the same size at any distance up to a point, so a huge model's are not specks.
	for label in labels: label.pixel_size = clampf((label.global_position - eye).length() * 0.0005, 0.0003, 0.004)
	# An edge that points at the eye is seen end on, and its label lands on its neighbour's:
	# the later one steps up clear of the earlier, as the eye sees them.
	for later in range(1, 3):
		for earlier in later:
			var line := labels[later].global_position - eye
			var right := line.cross(Vector3.UP)
			if right.length() < 0.0001: continue
			right = right.normalized()
			var up := right.cross(line).normalized()
			var apart := (labels[later].global_position - labels[earlier].global_position) * (line.length() / maxf(0.001, (labels[earlier].global_position - eye).length()))
			var tall := labels[later].font_size * labels[later].pixel_size * 1.3
			var wide := tall * 0.5 * maxi(labels[later].text.length(), labels[earlier].text.length())
			if absf(apart.dot(right)) < wide and absf(apart.dot(up)) < tall:
				labels[later].global_position += up * (tall - apart.dot(up))
	# How far the turned box reaches down, and sideways as seen from the eye.
	var toward := eye - middle
	toward.y = 0.0
	var across := toward.normalized().cross(Vector3.UP) if toward.length() > 0.01 else Vector3.LEFT
	var down := 0.0
	var aside := 0.0
	var wide := Vector2.ZERO
	for axis in 3:
		down += absf(turn[axis].y) * half[axis]
		aside += absf(turn[axis].dot(across)) * half[axis]
		wide += Vector2(absf(turn[axis].x), absf(turn[axis].z)) * half[axis]
	var base_y := middle.y - down
	# The person stands at the model's scale on the model's base, to the viewer's left, facing the viewer.
	var shown := PERSON_HEIGHT * scale_now
	person.visible = tools.get("person", true) and shown >= PERSON_SHOWN.x and shown <= PERSON_SHOWN.y
	var standing := middle + across * (aside + (0.25 + PERSON_HEIGHT * PERSON_ASPECT * 0.5) * scale_now)
	standing.y = base_y
	var facing := eye - standing
	facing.y = 0.0
	var turned := Basis.looking_at(-facing.normalized(), Vector3.UP) if facing.length() > 0.01 else Basis.IDENTITY
	person.global_transform = Transform3D(turned.scaled(Vector3.ONE * scale_now), standing)
	person_label.text = length_text(PERSON_HEIGHT)
	person_label.position = Vector3(0, PERSON_HEIGHT + 0.09, 0)
	# The label hangs off the scaled outline; undo the scale so it reads the same at any size.
	person_label.pixel_size = clampf((person_label.global_position - eye).length() * 0.00045, 0.0003, 0.004) / maxf(scale_now, 0.000001)
	# A patch of grid under the model wherever the line-drawn floor is not under it: held up off
	# the floor, or in a scene that has no such floor (a panorama, black, the room in passthrough).
	var raised := base_y > floor_y + 0.05
	var floored: bool = tools.get("floor", true)
	plate.visible = raised or not floored
	if plate.visible:
		var reach := maxf(wide.x, wide.y) * 3.2 + 0.1
		if not raised: reach = maxf(reach, 2.4)
		plate.global_transform = Transform3D(Basis.looking_at(facing, Vector3.UP).scaled(Vector3(reach, 1, reach)), Vector3(middle.x, base_y - 0.002, middle.z))
		var material := plate.mesh.material as ShaderMaterial
		# Metre and 10 cm lines on a patch of floor, 10 cm and 1 cm lines on a small plate.
		var floor_patch := reach > 1.5
		material.set_shader_parameter("major_step", 1.0 if floor_patch else 0.1)
		material.set_shader_parameter("minor_step", 0.1 if floor_patch else 0.01)
		material.set_shader_parameter("centre", middle)
		material.set_shader_parameter("anchor", middle)
		material.set_shader_parameter("fine_radius", reach * 0.5)
		material.set_shader_parameter("fade_radius", reach * 0.5)
	(floor_grid.mesh.material as ShaderMaterial).set_shader_parameter("centre", Vector3(middle.x, floor_y, middle.z))
	_measured = {"size": size, "base": base_y}

## Lengths the way a ruler says them: millimetres, centimetres, metres.
static func length_text(metres: float) -> String:
	if metres < 0.1: return "%d mm" % roundi(metres * 1000.0)
	if metres < 1.0: return "%.1f cm" % (metres * 100.0) if metres < 0.3 else "%d cm" % roundi(metres * 100.0)
	if metres < 100.0: return "%.2f m" % metres
	return "%d m" % roundi(metres)

func measured() -> Dictionary:
	return _measured
