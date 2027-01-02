extends Node
## Frosted glass for the menus: one small picture of the scene behind the open menu, blurred once, which every
## surface of the theme then mixes into its colour (shaders/menu_glass.gdshaderinc). It is taken when a menu opens
## or comes to rest somewhere else, never per frame, and the surfaces stay solid for the compositor.
## Nobody may take a picture of the real room: in passthrough a sheet lets a little of it through instead.
const UiTheme := preload("res://scripts/ui_theme.gd")
const BLUR := preload("res://shaders/menu_glass_blur.gdshader")
const SIZE := Vector2i(192, 120)
const STRIDE := 0.011 # of the picture's width, per blur sample
const AROUND := 0.45 # metres past the panel, for what stands beside it
const BEHIND := 0.06 # metres; nearer than that is the menu itself, a hand or a ray
## Another picture when the menu or the head has come to rest this far from where the last was taken.
const MOVED := 0.05
const TURNED := 0.9986 # cos 3 degrees
const LEANED := 0.4
const REST_MS := 180
## The lights of a hall come up, and a scene gets ready, after the menu is there.
const AGAIN_MS := 1500

var composition: Node
var eye: Camera3D
var display: RefCounted
var taken := 0 # pictures so far
var _sharp: SubViewport
var _across: SubViewport
var _room: SubViewport
var _camera: Camera3D
var _view := Projection.IDENTITY
var _wait := 0 # frames until the picture is drawn
var _ready_room := false
var _menu: Node3D
var _pose := Transform3D.IDENTITY
var _eye := Vector3.ZERO
var _last := Transform3D.IDENTITY
var _rest_from := 0
var _again := 0
var _scene := ""
var _state := Vector4.ZERO

func setup(from: Node, camera: Camera3D, shown: RefCounted) -> void:
	composition = from; eye = camera; display = shown
	process_priority = 90 # before the menus are captured
	UiTheme.events.changed.connect(_recolor)
	_recolor()

func _exit_tree() -> void: _publish(Vector4.ZERO)

func _recolor() -> void:
	if not UiTheme.glass:
		_menu = null; _ready_room = false; _wait = 0
		_publish(Vector4.ZERO)
		return
	var panel: Color = UiTheme.color("panel")
	RenderingServer.global_shader_parameter_set("menu_glass_panel", Vector4(panel.r, panel.g, panel.b, 1.0))
	_ready_room = false # Its tones were drawn together for another colour.
	_menu = null

func _publish(state: Vector4) -> void:
	if state == _state: return
	_state = state
	RenderingServer.global_shader_parameter_set("menu_glass", state)
	if is_instance_valid(composition): composition.repaint()

func _process(_delta: float) -> void:
	if UiTheme.glass and is_instance_valid(eye): step()

## Over the real room, with no scene drawn in it.
func _through() -> bool:
	return display != null and display.get("applied_passthrough") == true and not display.get("keep_scenery") == true

func step() -> void:
	var now := Time.get_ticks_msec()
	if _wait > 0:
		_wait -= 1
		if _wait == 0: _finish()
	var menu := _open()
	if menu == null:
		_menu = null
		return
	if _through():
		_menu = null
		_publish(Vector4(0.0, 1.0 - UiTheme.GLASS_COVER, UiTheme.glass_reach(), 0.0))
		return
	_publish(Vector4(UiTheme.GLASS_SHARE if _ready_room else 0.0, 0.0, UiTheme.glass_reach(), 0.0))
	var pose: Transform3D = menu._backdrop.global_transform
	if not pose.is_equal_approx(_last): _last = pose; _rest_from = now
	if _wait > 0: return
	var scene := _scenery()
	if menu != _menu or scene != _scene: _again = now + AGAIN_MS
	elif _again > 0 and now >= _again: _again = 0
	elif now - _rest_from < REST_MS or not _moved(pose): return
	_menu = menu; _scene = scene
	_take(menu, pose)

func _open() -> Node3D:
	for menu in composition.menus:
		if is_instance_valid(menu) and "_backdrop" in menu and is_instance_valid(menu._backdrop) and menu._backdrop.mesh is QuadMesh and not menu.has_meta("menu_companion") and composition._menu_visible(menu): return menu
	return null

func _moved(pose: Transform3D) -> bool:
	return pose.origin.distance_to(_pose.origin) > MOVED or pose.basis.z.normalized().dot(_pose.basis.z.normalized()) < TURNED \
		or eye.global_position.distance_to(_eye) > LEANED

func _scenery() -> String:
	if display == null: return ""
	var sky: Variant = display.get("scenery"); var drawn: Variant = display.get("_spatial_backdrop")
	return "%d %d %s" % [sky.get_instance_id() if sky is Object and is_instance_valid(sky) else 0, drawn.get_instance_id() if drawn is Object and is_instance_valid(drawn) else 0, display.get("_plain_color")]

func _take(menu: Node3D, pose: Transform3D) -> void:
	var facing := pose.basis.orthonormalized()
	var at := eye.global_position
	var centre: Vector3 = facing.inverse() * (pose.origin - at)
	var distance := -centre.z
	if distance < 0.12: return # Beside or behind the panel: nothing to see through it.
	if _sharp == null: _build()
	var size: Vector2 = menu._backdrop.mesh.size * pose.basis.get_scale().x + Vector2.ONE * AROUND * 2.0
	size.y = maxf(size.y, size.x * SIZE.y / SIZE.x)
	var near := distance + BEHIND
	var scale := near / distance
	_camera.global_transform = Transform3D(facing, at)
	_camera.set_frustum(size.y * scale, Vector2(centre.x, centre.y) * scale, near, maxf(eye.far, near + 1.0))
	# As the eyes get it: with layers beneath them the scenery is a sphere, otherwise the sky of an opaque view.
	_sharp.transparent_bg = eye.get_viewport().transparent_bg
	_camera.cull_mask = eye.cull_mask & ~int(composition.GROUP_MASK)
	_view = _camera.get_camera_projection() * Projection(_camera.global_transform.affine_inverse())
	_room.get_child(1).material.set_shader_parameter("tones", UiTheme.glass_tones())
	_room.get_child(1).material.set_shader_parameter("tint", UiTheme.glass_tint())
	_pose = pose; _eye = at
	for viewport in [_sharp, _across, _room]: viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_wait = 2
	taken += 1

func _finish() -> void:
	RenderingServer.global_shader_parameter_set("menu_glass_view", _view)
	RenderingServer.global_shader_parameter_set("menu_glass_room", _room.get_texture())
	_ready_room = true
	if is_instance_valid(composition): composition.repaint()

## Inner viewports are drawn before the ones around them: all three in one frame.
func _build() -> void:
	_sharp = SubViewport.new(); _sharp.size = SIZE
	_sharp.positional_shadow_atlas_size = 0
	_sharp.world_3d = eye.get_viewport().find_world_3d()
	_sharp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_camera = Camera3D.new(); _sharp.add_child(_camera)
	_across = _pass(_sharp, Vector2(STRIDE, 0.0))
	_room = _pass(_across, Vector2(0.0, STRIDE * SIZE.x / SIZE.y))
	add_child(_room)
	_camera.make_current()

func _pass(inner: SubViewport, stride: Vector2) -> SubViewport:
	var outer := SubViewport.new(); outer.size = SIZE
	outer.transparent_bg = true; outer.disable_3d = true; outer.world_2d = World2D.new()
	outer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	outer.add_child(inner)
	var sheet := ColorRect.new(); sheet.size = Vector2(SIZE)
	var material := ShaderMaterial.new(); material.shader = BLUR
	material.set_shader_parameter("source", inner.get_texture())
	material.set_shader_parameter("stride", stride)
	sheet.material = material; outer.add_child(sheet)
	return outer
