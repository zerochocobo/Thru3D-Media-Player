extends "res://scripts/passthrough_window.gd"
## The eyedropper of ChromaKey: point at the film's backdrop, hold the trigger to try the colour there,
## release to take it. Aiming, the ray's line and the sphere are window passthrough's.
##
## The colour is read by drawing the film's own surface once more into a picture of a few pixels, seen
## from the viewer's eye towards the cursor, with the film's own shader (KEY_PICK in
## video_chroma.gdshaderinc). Whatever shape, layout, lens, turn or mirroring the film has, it is the
## colour the viewer sees behind the cursor, before keying and picture settings.

const Key := preload("res://scripts/file_chroma_key_memory.gd")
const I18n := preload("res://scripts/i18n.gd")
## The picture read: this many pixels a side, over this angle (about the ring's inside).
const PATCH := 9
const PATCH_ANGLE := 1.0 # the narrowest the engine allows
const GAP_MS := 120
## A tap shorter than one reading still waits for it, this long.
const WAIT_MS := 1500
const RING := 0.026 # radius, as an angle from the eye (1.5 degrees)
const RING_STEPS := 28
const DISC := 0.026
const CAPTION := 0.025 # letter height, as an angle
const CAPTION_LETTERS := 17 # a line of it: about 24 degrees
const DISC_SHADER := "shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled;
uniform vec3 color = vec3(0.0);
void fragment() {
	float r = length(UV - vec2(0.5)) * 2.0;
	float soft = max(fwidth(r), 0.001);
	ALBEDO = mix(color, vec3(1.0), smoothstep(0.80 - soft, 0.80, r));
	ALPHA = 1.0 - smoothstep(1.0 - soft, 1.0, r);
}
"

var color := Color.BLACK
## A colour was read since the trigger went down.
var found := false
var _aim: Variant = null # the cursor of the hand that holds, in world space
var _released_ms := -1
var _reading := false
var _read_ms := 0
var _turn := 0 # readings begun before the latest press or opening are dropped
var _viewport: SubViewport
var _camera: Camera3D
var _copy: MeshInstance3D
var _material: ShaderMaterial
var _disc: MeshInstance3D
var _caption: Label3D

func on() -> bool: return false # the room shows through the key, not through a window
func drawing() -> bool: return stage == "picking"

func open(target: Node3D) -> void:
	surface = target; uri = str(target.local_uri); kind = kind_of(target)
	rect = Rect2(); stage = "picking"; draw_hand = ""
	color = Color.BLACK; found = false
	_aim = null; _released_ms = -1; _turn += 1

func close() -> void:
	stage = ""; draw_hand = ""; _turn += 1
	if is_instance_valid(surface) and _material and surface.has_method("release_key_pick"): surface.release_key_pick(_material)
	for node in [_guide, _disc, _caption, _viewport]:
		if is_instance_valid(node): node.queue_free()
	_guide = null; _guide_mesh = null; _disc = null; _caption = null
	_viewport = null; _camera = null; _copy = null; _material = null
	surface = null

func still_for(target: Node3D) -> bool:
	return drawing() and target != null and is_instance_valid(surface) and target == surface and str(target.local_uri) == uri \
		and kind_of(target) == kind and target.has_active_presentation() and target.chroma.picking()

## Where a ray meets the film, in world space; null when it misses a flat screen.
func cursor(origin: Vector3, direction: Vector3) -> Variant:
	if not is_instance_valid(surface) or surface.panel == null: return null
	if kind == "plane": return surface.screen_hit(origin, direction)
	var point: Variant = hit(origin, direction)
	return world_point(point) if point != null else null

func press(hand: String, origin: Vector3, direction: Vector3) -> bool:
	if not drawing() or not draw_hand.is_empty() or _released_ms >= 0: return false
	draw_hand = hand; found = false; _turn += 1; _read_ms = 0
	_aim = cursor(origin, direction)
	return true

func drag(origin: Vector3, direction: Vector3) -> void:
	if drawing() and not draw_hand.is_empty(): _aim = cursor(origin, direction)

## True when the trigger that held has let go. settled() tells when its colour is in.
func release(hand: String, _head: Variant) -> bool:
	if not drawing() or hand != draw_hand: return false
	draw_hand = ""; _released_ms = Time.get_ticks_msec()
	return true

## After the release: "taken", "nothing" (no film where it pointed) or "" while still waiting.
func settled() -> String:
	if _released_ms < 0: return ""
	if not found and (_reading or _aim != null) and Time.get_ticks_msec() - _released_ms < WAIT_MS: return ""
	_released_ms = -1
	_aim = null
	return "taken" if found else "nothing"

## Reads the colour behind the cursor when one is due. [parent]: a world node the small viewport hangs from.
func read_due(parent: Node3D, eye: Vector3) -> void:
	if _aim == null or _reading or (found and draw_hand.is_empty()): return
	var now := Time.get_ticks_msec()
	if now - _read_ms < GAP_MS: return
	_read_ms = now
	_read(parent, eye if eye.is_finite() else _aim + surface.panel.global_basis.z.normalized(), _aim)

func _read(parent: Node3D, eye: Vector3, point: Vector3) -> void:
	if eye.distance_squared_to(point) < 0.0001: return
	_prepare(parent)
	if not surface.share_key_pick(_material): return
	_reading = true
	var turn := _turn
	var along := (point - eye).normalized()
	_camera.look_at_from_position(eye, point, Vector3.UP if absf(along.y) < 0.99 else Vector3.BACK)
	_copy.mesh = surface.panel.mesh
	_copy.global_transform = surface.panel.global_transform
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	_reading = false
	if turn != _turn or not is_instance_valid(_viewport): return
	var seen := read(_viewport.get_texture().get_image())
	if seen.is_empty():
		# Released off the film's edge after a colour was found: that one stands.
		if not draw_hand.is_empty():
			found = false
			surface.show_whole_key_pick()
		elif not found: _aim = null
		return
	if found and absf(seen.color.r - color.r) + absf(seen.color.g - color.g) + absf(seen.color.b - color.b) < 0.008: return
	color = seen.color; found = true
	surface.try_key_pick(color, seen.spread)

func _prepare(parent: Node3D) -> void:
	if is_instance_valid(_viewport): return
	_material = ShaderMaterial.new()
	_viewport = SubViewport.new()
	_viewport.name = "KeyColorReading"
	_viewport.size = Vector2i(PATCH, PATCH)
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.use_xr = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_camera = Camera3D.new()
	_camera.fov = PATCH_ANGLE
	_camera.near = 0.02
	_camera.far = 4000.0
	_viewport.add_child(_camera)
	_copy = MeshInstance3D.new()
	_copy.material_override = _material
	_copy.custom_aabb = AABB(Vector3.ONE * -4000.0, Vector3.ONE * 8000.0)
	_viewport.add_child(_copy)
	parent.add_child(_viewport)

## The colour most of the patch shares with the middle, averaged, and how far those pixels stray from it: on
## the person's edge that is the backdrop or the person, never a mixture. Empty where the film has no picture.
static func read(image: Image) -> Dictionary:
	if image == null or image.is_empty(): return {}
	var size := image.get_size()
	var seen: Array[Vector3] = []
	var middle: Array[Vector3] = []
	for y in size.y:
		for x in size.x:
			var c := image.get_pixel(x, y)
			if c.a < 0.5: continue
			seen.append(Vector3(c.r, c.g, c.b))
			if absi(x - size.x / 2) <= 1 and absi(y - size.y / 2) <= 1: middle.append(seen.back())
	if middle.size() < 5: return {}
	var like: Array[Vector3] = []
	for v in middle:
		var alike := seen.filter(func(other): return v.distance_to(other) < 0.1)
		if alike.size() > like.size(): like.assign(alike)
	var mean := Vector3.ZERO
	for v in like: mean += v
	mean /= like.size()
	var result := Color(mean.x, mean.y, mean.z)
	var strays := PackedFloat32Array()
	for v in like: strays.append(distance(Color(v.x, v.y, v.z), result))
	strays.sort()
	return {"color": result, "spread": strays[int(strays.size() * 0.9)]}

## The shader's key_distance.
static func distance(c: Color, key: Color) -> float:
	var grey := Key.greyness(key)
	var across := (Key.hue(c) - Key.hue(key)).length() / lerpf(Key.hue(key).length(), 0.25, grey)
	var light := 2.0 * (0.2126 * (c.r - key.r) + 0.7152 * (c.g - key.g) + 0.0722 * (c.b - key.b))
	return sqrt(across * across + grey * light * light)

# --- What the viewer sees while picking -------------------------------------------------------

## A line from each hand to a ring; the middle stays clear so the colour aimed at can be seen.
func guide_segments(rays: Dictionary, eye: Vector3 = Vector3.INF) -> Array:
	var segments := []
	for hand in rays:
		if rays[hand] == null or (not draw_hand.is_empty() and hand != draw_hand): continue
		var at: Variant = cursor(rays[hand][0], rays[hand][1])
		if at == null: continue
		var from: Vector3 = eye if eye.is_finite() else rays[hand][0]
		var end: Vector3 = at
		for step in 40:
			if (end - from).angle_to(at - from) >= RING: break
			end = rays[hand][0].lerp(at, pow(0.85, step + 1))
		segments.append([rays[hand][0], end])
		var frame := _facing(at, from)
		var radius := from.distance_to(at) * tan(RING)
		for i in RING_STEPS:
			var a := TAU * i / RING_STEPS; var b := TAU * (i + 1) / RING_STEPS
			segments.append([at + (frame.x * cos(a) + frame.y * sin(a)) * radius, at + (frame.x * cos(b) + frame.y * sin(b)) * radius])
	return segments

static func _facing(at: Vector3, eye: Vector3) -> Basis:
	var along := (at - eye).normalized()
	return Basis.looking_at(along, Vector3.UP if absf(along.y) < 0.99 else Vector3.BACK)

## The ring's line, then the colour being tried beside it and the words above.
func draw_guide(parent: Node3D, rays: Dictionary, eye: Vector3 = Vector3.INF) -> void:
	super(parent, rays, eye)
	if not drawing(): return
	var at: Variant = _aim
	if at == null:
		for hand in rays:
			if rays[hand] != null: at = cursor(rays[hand][0], rays[hand][1])
			if at != null: break
	if not is_instance_valid(_disc): _add_marks(parent)
	_disc.visible = at != null and found
	_caption.visible = at != null
	if at == null: return
	var from: Vector3 = eye if eye.is_finite() else at + Vector3.BACK * 2.0
	var far := from.distance_to(at)
	var frame := _facing(at, from)
	_disc.global_transform = Transform3D(frame.scaled_local(Vector3.ONE * far * tan(DISC) * 2.0), at + frame.x * far * tan(RING) * 2.3)
	(_disc.material_override as ShaderMaterial).set_shader_parameter("color", Vector3(color.r, color.g, color.b))
	_caption.global_transform = Transform3D(frame.scaled_local(Vector3.ONE * far * CAPTION), at + frame.y * far * tan(RING) * 1.9) # above: the ray comes from below

func _add_marks(parent: Node3D) -> void:
	_disc = MeshInstance3D.new()
	_disc.name = "KeyColorSwatch"
	_disc.mesh = QuadMesh.new()
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var look := ShaderMaterial.new()
	look.shader = Shader.new()
	look.shader.code = DISC_SHADER
	look.render_priority = 112
	_disc.material_override = look
	parent.add_child(_disc)
	_caption = Label3D.new()
	_caption.name = "KeyColorCaption"
	_caption.font = preload("res://scripts/ray_menu.gd").ui_font()
	_caption.language = I18n.language
	_caption.text = I18n.t("Hold the trigger on the background to try its color, release to keep it") + "\n" + I18n.t("Cancel") + " · B"
	_caption.font_size = 64
	_caption.pixel_size = 1.0 / 64.0
	_caption.outline_size = 20
	_caption.outline_modulate = Color(0, 0, 0, 0.85)
	_caption.no_depth_test = true
	_caption.render_priority = 112
	_caption.outline_render_priority = 111
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.width = 64.0 * CAPTION_LETTERS
	parent.add_child(_caption)
