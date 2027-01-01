extends MeshInstance3D
var window_follow: RefCounted

func _enter_tree() -> void:
	preload("res://scripts/view_follow.gd").attach(self)

func window_follow_allowed() -> bool:
	return cinema.is_empty()

func window_follow_applied() -> void:
	pass

## One decoder, one desktop. Switch producer targets only after depth has an input Surface.
const Video := preload("res://scripts/mpv_video_display.gd")
const Page := preload("res://scripts/web_browser_page.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const DepthFullSize := preload("res://scripts/depth_full_size.gd")
const MATTE_LIMIT := 1536
const HOLE := preload("res://shaders/web_browser_hole.gdshader")
const Focus := preload("res://scripts/web_browser_focus.gd")
const WebWindow := preload("res://scripts/web_browser_window.gd")
const Bend := preload("res://scripts/web_browser_bend.gd")
const Style := preload("res://scripts/screen_style.gd")
const Edge := preload("res://scripts/screen_edge_mask.gd")
const WIDTH_LIMITS := Vector2(.45,6.0)
const DISTANCE_LIMITS := preload("res://scripts/interface_move.gd").DEPTH_LIMITS
const FULL := Rect2(0, 0, 1, 1)
# Keep the stream and its local tools below the standard menu hole (9)
# and the eye-buffer fallback backdrop (10), including on cinema screens.
const VIDEO_PRIORITY := 1
const RESOLUTIONS := [Vector2i(1920,1080), Vector2i(1280,720), Vector2i(2560,1440), Vector2i(3840,2160), Vector2i(3840,1080),
	Vector2i(960,540), Vector2i(640,360)] # the last two only from a PS5
enum SBS { OFF, FULL, HALF }
var sbs := SBS.OFF
var swap_eyes := false
var desktop: RefCounted
var _direct: Layer
var _fallback: Page
var _hole: ShaderMaterial
var _direct_failed := false
# Slot 8 stays available for a return to the unprocessed stream. Slot 9 is
# either the desktop picture pass or the depth/matte producer, never both.
var picture_values := PackedFloat32Array()
var picture_level := 0
var picture_changed_target := false
var _picture_bridge: JavaClass
var _enhanced: RefCounted
var _enhanced_attached := false
## False from the start of a stream until its first frame. A PS5 takes about 7 s to send that one.
var frames_arrived := true
const PICTURE_WAIT_MS := 6000
var _enhanced_shown := false
var _enhanced_pair := false
var _enhanced_sent := PackedFloat32Array()
var _enhanced_poll := 0
var _enhanced_deadline := 0
var _enhanced_ready := false
var depth: RefCounted
var full_size := false
var _effect_limit := 0
var _requested_pair := Vector2i.ZERO
var api: JavaClass
var crop := FULL
var pixels := Vector2i.ZERO
var size := Vector2.ZERO
var width := 2.2
var layout := 0
var preferences := preload("res://scripts/web_browser_depth.gd").new()
var matte := false
var matte_range := Vector2(0,1)
var curve := 0.0
var window_curve := 0.0
var shape := {}
var _style_allowed := false
var _edge := Vector2.ZERO
var _feather := 1.0
var _style_cache := []
var switched := false
var preparing_until := 0
var _picture_layers := 1
var ready_for_input := false
var cinema := {}
var dot: MeshInstance3D
var outline: Node3D
var shade: MeshInstance3D
var _bands: Array[MeshInstance3D] = []
var _edges: Array[MeshInstance3D] = []
var _corners: Array[MeshInstance3D] = []
var help: Label3D
var stats_label: Label3D
var _legend_back: MeshInstance3D
var menu_shortcut := MenuShortcut.new()

# Like the disc menu bar, this is an independent ray target below the image.
# It follows the screen without becoming the active panel or taking a PC click.
class MenuShortcut extends "res://scripts/ray_menu.gd":
	const KEEP_MS := 600
	const MENU := 1
	const KEYBOARD := 2
	const KEYBOARD_X := .085
	## Keys of the PS5's controller that the VR controllers lack, around the panel's Menu key: the D-pad
	## to its left, the other four to its right. Target, icon, place in the row, name. The touchpad takes two places.
	const CONSOLE := [[7,"ps_left",-4,""],[8,"ps_up",-3,""],[9,"ps_down",-2,""],[10,"ps_right",-1,""],
		[3,"ps_create",1,"Create"],[4,"ps_touchpad",2.5,""],[5,"ps_logo",4,""],[6,"ps_options",5,"Options"]]
	## A gamepad on the headset has every other key itself.
	const PAD_CONSOLE := [[5,"ps_logo",-1,""],[4,"ps_touchpad",1.5,""]]
	## The same row while the VR controllers are a computer's Xbox gamepad. The keyboard key ends it.
	const COMPUTER := [[7,"ps_left",-4,""],[8,"ps_up",-3,""],[9,"ps_down",-2,""],[10,"ps_right",-1,""],
		[3,"pad_back",1,"Back"],[5,"pad_xbox",2,""],[6,"ps_options",3,"Start"]]
	const CONSOLE_PITCH := .078
	const PAD_FACE := Vector2(.144,.06)
	const PAD_TIP := "Press its left or right side · Drag to swipe"
	const CREATE := 3
	const TOUCHPAD := 4
	const PS := 5
	const OPTIONS := 6
	const LEFT := 7
	const UP := 8
	const DOWN := 9
	const RIGHT := 10
	## The gamepad's keys in the row, none while a computer has the mouse.
	var console := []
	var _until := 0
	var _keyboard_enabled := true
	var _keyboard_open := false
	var _pressed := 0
	var _size_scale := 1.0
	var _finger: MeshInstance3D

	func composition_root() -> Node3D: return self

	func _ready() -> void:
		super()
		ray_max_distance = 100.0
		set_meta("menu_capture_tight",true)
		set_scene_overlay(true)

	func _draw() -> void:
		_clear_layout()
		_backdrop.hide()
		_backdrop.mesh.size = Vector2(.8 if console.size() > 2 else .55,.11)
		for target in [MENU,KEYBOARD]:
			if target == KEYBOARD and not _keyboard_enabled: continue
			var centre := Vector2.ZERO if target == MENU else Vector2(4*CONSOLE_PITCH if console else KEYBOARD_X,0)
			_round(target,"",centre,.036,true,target == KEYBOARD and _keyboard_open)
			var button: Dictionary = _buttons.back()
			_icon("menu" if target == MENU else "keyboard",Vector3(0,0,.004),.032,button.foreground,button.node)
			button.rect = Rect2(centre-Vector2(.04,.04),Vector2(.08,.08))
		if console:
			var reach := Vector2(CONSOLE_PITCH,.08)
			for button in _buttons: button.rect = Rect2(button.rect.get_center()-reach*.5,reach)
			for key in console:
				var centre := Vector2(key[2]*CONSOLE_PITCH,0)
				if key[0] == TOUCHPAD:
					_touchpad(key[1],centre)
					continue
				_round(key[0],"",centre,.036,true)
				var button: Dictionary = _buttons.back()
				_icon(key[1],Vector3(0,0,.004),.028 if key[3] or key[2] < 0 else .032,button.foreground,button.node)
				button.rect = Rect2(centre-reach*.5,reach)
				if key[3]:
					var name := _label(key[3],Vector3(centre.x,-.0285,.006),9)
					name.outline_size = 12
					name.outline_modulate = Color(0,0,0,.75)
					name.modulate = Color.WHITE
		apply_scene_overlay()

	## As wide as it is on a gamepad, with a mark for the thumb on each side.
	func _touchpad(icon: String, centre: Vector2) -> void:
		_button(TOUCHPAD,"",centre,PAD_FACE)
		var button: Dictionary = _buttons.back()
		_style_face(button.node,Finish.FLOATING)
		button.node.material_override.set_shader_parameter("corner_radius",.016)
		_icon(icon,Vector3(0,0,.004),.032,button.foreground,button.node)
		for side in [-1,1]:
			var mark := _quad(Vector2.ONE*.009,Vector3(side*PAD_FACE.x*.3,0,.004),Color(button.foreground,.55),12)
			mark.material_override.set_shader_parameter("corner_radius",.0045)
			button.node.add_child(mark)
		_finger = _quad(Vector2.ONE*.016,Vector3.ZERO,button.foreground,13)
		_finger.material_override.set_shader_parameter("corner_radius",.008)
		_finger.hide()
		button.node.add_child(_finger)
		button.rect = Rect2(centre-Vector2(CONSOLE_PITCH,.04),Vector2(2*CONSOLE_PITCH,.08))
		_tips[TOUCHPAD] = I18n.t(PAD_TIP)

	func show_finger(at: Vector2) -> void:
		if not is_instance_valid(_finger) or (not at.is_finite() and not _finger.visible): return
		_finger.visible = at.is_finite()
		if at.is_finite(): _finger.position = Vector3((at.x-.5)*PAD_FACE.x,(.5-at.y)*PAD_FACE.y,.006)
		composition_changed.emit()

	## A key that is held keeps the row where it is, wherever the ray goes meanwhile.
	func keep(now: int) -> void:
		if visible: _until = now + KEEP_MS

	## The key under this hand's ray, 0 for none.
	func pointed(hand: String) -> int:
		return maxi(0,int(_hover.get(hand,0))) if visible else 0 # NONE is -1

	func _activate(target: int) -> void:
		_pressed = target

	func press_shortcut(hand: String, ray: Array) -> int:
		_pressed = 0
		press_pointer(hand,ray[0],ray[1],true)
		return _pressed

	func sync(y: float, distance: float, right: Variant, left: Variant, now: int, keyboard_enabled: bool, keyboard_open: bool, console_keys := []) -> void:
		if right != null or left != null: _until = now + KEEP_MS
		elif not visible: return
		elif now >= _until:
			dismiss()
			return
		# Keep both icons on the same capture plane even across a large cinema. Avoid
		# repainting the layers for every tiny tracked movement of the head.
		if not visible or absf(distance - _size_scale) > .05 * _size_scale:
			_size_scale = distance
			scale = Vector3(distance,distance,minf(1.0,distance))
			composition_layout_changed.emit()
		position = Vector3(0,y,.0025 * distance)
		if _buttons.is_empty() or _keyboard_enabled != keyboard_enabled or _keyboard_open != keyboard_open or console != console_keys:
			console = console_keys
			_keyboard_enabled = keyboard_enabled
			_keyboard_open = keyboard_open
			refresh()
		show()
		for hand in ["right_hand","left_hand"]:
			var ray: Variant = right if hand == "right_hand" else left
			if ray == null: update_pointer(hand,Vector3.ZERO,Vector3.ZERO,false)
			else:
				miss_points[hand] = ray[0] + ray[1].normalized() * ray[0].distance_to(global_position)
				update_pointer(hand,ray[0],ray[1],true)

func _ready() -> void:
	add_child(menu_shortcut)
	mesh = QuadMesh.new()
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shade = _surface(self, Color(0, .015, .045, .46), 2)
	shade.hide()
	outline = Node3D.new()
	add_child(outline)
	for i in 4:
		_bands.append(_surface(outline, Color(.006,.019,.06,.62), 3))
		_edges.append(_surface(outline, Color(.03,.93,1), 4))
		_corners.append(_surface(outline, Color.WHITE, 5))
	dot = _surface(self, Color.WHITE, 6)
	dot.mesh.size = Vector2(.028,.028)
	var marker := Image.new()
	marker.load_svg_from_string("""<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96">
		<circle cx="48" cy="48" r="34" fill="none" stroke="#041629" stroke-width="19"/>
		<circle cx="48" cy="48" r="34" fill="none" stroke="#75faff" stroke-width="9"/>
		<circle cx="48" cy="48" r="9" fill="white" stroke="#041629" stroke-width="4"/></svg>""")
	marker.generate_mipmaps()
	dot.material_override.albedo_texture = ImageTexture.create_from_image(marker)
	_legend_back = _surface(self, Color(.012,.022,.049,.86), 6)
	_legend_back.hide()
	help = Label3D.new()
	help.render_priority = 7
	help.no_depth_test = true
	help.font_size = 32
	help.outline_size = 2
	help.pixel_size = 0.001
	add_child(help)
	stats_label = Label3D.new()
	stats_label.render_priority = 7
	stats_label.no_depth_test = true
	stats_label.font_size = 32
	stats_label.outline_size = 4
	stats_label.outline_modulate = Color(0,0,0,.82)
	stats_label.modulate = Color(.68,1,.88)
	stats_label.pixel_size = .001
	stats_label.hide()
	add_child(stats_label)
	outline.hide()
	dot.hide()
	hide()

func _surface(parent: Node, color: Color, priority: int) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = QuadMesh.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.render_priority = priority
	node.material_override = mat
	parent.add_child(node)
	return node

func open(profile: int, head: Variant) -> bool:
	if not OS.has_feature("android"): return false
	api = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.PcSurface")
	if JavaClassWrapper.get_exception() or not api: return false
	pixels = RESOLUTIONS[profile]
	_direct_failed = Page.needed(8)
	if not _desktop_output(not _direct_failed) and not _desktop_output(false):
		close()
		return false
	reset_pose(head)
	set_mode(0)
	return true

func reset_pose(head: Variant) -> void:
	cinema.clear()
	width = 2.2
	global_transform = (head if head is Transform3D else Transform3D.IDENTITY) * Transform3D(Basis.IDENTITY, Vector3(0, 0, -1.85))
	resize()

func window_distance(head: Variant) -> float:
	return global_position.distance_to(head.origin) if head is Transform3D else 1.85

func set_distance(value: float, head: Variant) -> void:
	if not cinema.is_empty() or not head is Transform3D or not is_finite(value): return
	var direction := global_position - Vector3(head.origin)
	if direction.is_zero_approx(): direction = -head.basis.z
	global_position = head.origin + direction.normalized()*clampf(value,DISTANCE_LIMITS.x,DISTANCE_LIMITS.y)

func restore_window(saved: Dictionary, head: Variant) -> void:
	window_curve = Bend.normalize_degrees(saved.get("curve",0.0))
	reset_pose(head)
	set_width(float(saved.get("width",2.2)))
	set_distance(float(saved.get("distance",1.85)),head)

func project(panel: Dictionary, saved: Dictionary) -> void:
	cinema = panel.duplicate()
	cinema.scale = clampf(float(saved.get("scale",1.0)),.1,1.0)
	cinema.distance = clampf(float(saved.get("distance",cinema.reach)),.3,cinema.reach)
	cinema.degrees = clampf(float(saved.get("degrees",cinema.arc)),0,cinema.limit)
	resize()

func projection_limit() -> float:
	if cinema.free or cinema.beach: return cinema.limit
	return minf(cinema.limit,rad_to_deg(size.x/preload("res://scripts/environments/cinema_picture_resize.gd").MIN_RADIUS))

func resize() -> void:
	var ratio := float(pixels.x) / pixels.y * crop.size.x / crop.size.y
	if sbs == SBS.FULL: ratio *= .5
	size = Vector2(width, width / ratio)
	if crop != FULL and cinema.is_empty():
		size *= minf(1.0, width * .72 / size.y)
	if not cinema.is_empty():
		size *= minf(float(cinema.width) / size.x, float(cinema.height) / size.y)*float(cinema.scale)
		var pose: Transform3D = cinema.anchor
		pose.origin = Vector3(cinema.viewer).lerp(pose.origin,cinema.distance/cinema.reach)
		global_transform = pose
		curve = minf(cinema.degrees,projection_limit())
	shape = {}
	if curve > 0.0:
		shape = {"radius":Bend.radius(size,curve,"horizontal"),"mode":"horizontal"}
		mesh = Bend.mesh(size,shape.radius,shape.mode)
	else:
		if not mesh is QuadMesh: mesh = QuadMesh.new()
		mesh.size = size
	shade.mesh = mesh
	var factor := size.x / 2.2
	help.position.y = -size.y * .5 - .073 * factor
	help.pixel_size = .001 * factor
	_legend_back.position.y = help.position.y
	_legend_back.mesh.size = Vector2(size.x,.128 * factor)
	var scale_factor := minf(factor, size.y/1.24)
	var at := Vector2(-size.x*.5+.394*scale_factor,size.y*.5-.072*scale_factor)
	var frame := Transform3D(Basis.IDENTITY,Vector3(at.x,at.y,0)) if shape.is_empty() else Bend.frame(at,shape.radius,shape.mode)
	stats_label.transform = frame * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*scale_factor),Vector3(0,0,.004))

func statistics(on: bool, text: String, font: Font) -> void:
	stats_label.visible = on
	if not on: return
	stats_label.font = font
	stats_label.text = text
	stats_label.pixel_size = minf(.001,.686 / maxf(1.0,font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,32).x))

func allows_style() -> bool:
	return _style_allowed and visible and cinema.is_empty() and not matte

func apply_style(profile: Dictionary, enabled: bool) -> void:
	_style_allowed = enabled
	var style := profile if allows_style() else {}
	var degrees := window_curve if cinema.is_empty() else minf(cinema.degrees,projection_limit())
	if not enabled: degrees = 0.0
	if curve != degrees:
		curve = degrees
		resize()
	var key := [size,curve,style,material_override]
	if key == _style_cache: return
	_style_cache = [size,curve,style.duplicate(),material_override]
	_edge = Style.edge(style) if not style.is_empty() else Vector2.ZERO
	_feather = float(style.get("feather_strength",100)) * .01
	if material_override is ShaderMaterial:
		material_override.set_shader_parameter("screen_edge",Edge.parameters(size.aspect(),_edge))
		material_override.set_shader_parameter("screen_feather_strength",_feather)
	Style._surround(self,style,size,shape)

func screen_feather_active() -> bool: return _edge.y > 0.0

func screen_halo(peak: float) -> Dictionary:
	if peak <= 0.0 or not screen_feather_active(): return {}
	return {"edge":_edge,"strength":_feather,"overlay":false}

func legend(text: String, font: Font) -> void:
	help.font = font
	help.text = text
	_legend_back.visible = not text.is_empty()

## The middle of the lower edge stays on the window plane even when bent.
func lower_edge() -> float:
	if _legend_back.visible: return _legend_back.position.y - _legend_back.mesh.size.y * .5
	return -size.y * .5

func move_dot_point() -> Variant:
	if not is_visible_in_tree() or not cinema.is_empty() or size.y <= 0: return null
	return Vector3(0, lower_edge() - WebWindow.MOVE_DOT_GAP, 0)

func set_width(value: float) -> void:
	if not cinema.is_empty() or not is_finite(value): return
	width = clampf(value, WIDTH_LIMITS.x, WIDTH_LIMITS.y)
	resize()

func grip_zoom(stick_x: float, delta: float) -> void:
	# Same logarithmic response as the browser, keeping the source pixels intact.
	var amount := signf(stick_x) * (absf(stick_x)-.2)/.8 * WebWindow.GRIP_ZOOM_RATE * minf(delta,.1)
	if cinema.is_empty():
		set_width(width * exp(amount))
	else:
		var fraction := clampf(cinema.scale * exp(amount),.1,1.0)
		if fraction == cinema.scale: return
		cinema.scale = fraction
		resize()

func _plane_point(ray: Variant, pose: Transform3D) -> Vector2:
	if ray == null or not visible or not ray[0].is_finite() or not ray[1].is_finite(): return Vector2.INF
	var inv := pose.affine_inverse()
	var point: Variant = Plane(Vector3.BACK,0).intersects_ray(inv*ray[0],inv.basis*ray[1])
	return Vector2(point.x,-point.y) if point != null else Vector2.INF

## As for AirPlay, the decoder writes directly to the OpenXR Android surface.
## Keep an eye-buffer producer only if the runtime or the current style needs it.
func _desktop_output(direct: bool) -> bool:
	if direct and not _direct:
		_direct = Layer.new()
		if not _direct.create(8,pixels):
			_direct = null
			_direct_failed = true
			return false
		_hole = ShaderMaterial.new()
		_hole.shader = HOLE
		_hole.render_priority = VIDEO_PRIORITY
	if not direct and not _fallback:
		_fallback = Page.new()
		if not _fallback.create(8,pixels):
			_fallback.destroy()
			_fallback = null
			return false
		_fallback.material.render_priority = VIDEO_PRIORITY
	var old := desktop
	desktop = _direct if direct else _fallback
	if not _target(false):
		desktop = old
		if direct: _direct_failed = true
		return false
	if not direct and _direct: _direct.hide()
	_apply_sbs()
	_sync_picture()
	DiagnosticLog.record("pc_display",{"layer":direct,"width":pixels.x,"height":pixels.y})
	return true

func _can_use_layer() -> bool:
	if _direct_failed: return false
	if not shape.is_empty() and Layer.shape_kind(shape.mode).is_empty(): return false
	# An opaque decoder surface cannot feather into a transparent camera background.
	if _edge != Vector2.ZERO and get_parent().has_method("pc_window_scene"):
		var app := get_parent()
		if app.temporary_passthrough or app.scenery.choice == "passthrough": return false
	return true

func _target(stereo: bool) -> bool:
	var ok: bool = api.target(9 if stereo else 8, 0 if stereo or desktop is Layer else desktop._token)
	return not JavaClassWrapper.get_exception() and ok

func waiting_for_matte() -> bool:
	return matte and preparing_until > 0

func _output() -> RefCounted:
	if switched: return depth
	return _enhanced if _enhanced_shown else desktop

func native_layer_shown() -> bool:
	var output := _output()
	return output is Layer and ready_for_input and is_visible_in_tree() and not waiting_for_matte()

## The PC picture is drawn in the eye buffers, so a lower scene resolution would blur it.
func eye_buffer_shown() -> bool:
	var output := _output()
	return output != null and not output is Layer and ready_for_input and is_visible_in_tree()

func hide_layers() -> void:
	if _enhanced is Layer: _enhanced.hide()
	if _direct: _direct.hide()
	if depth is Layer: depth.hide()

## Keep controls and their hit plane alive, but never draw the unmasked desktop
## while the matte producer is starting. A fully transparent mask is a valid frame.
func _sync_picture() -> void:
	if layers != 0: _picture_layers = layers
	if waiting_for_matte() and _direct: _direct.hide()
	layers = 0 if waiting_for_matte() else _picture_layers
	var output := _output()
	material_override = _hole if output is Layer else output.material

func _trace_effect(stage: String) -> void:
	var info: Dictionary = depth.effect_info if depth else {}
	var pair: Vector2i = depth.pixels if depth is Layer or depth is Page else Vector2i.ZERO
	DiagnosticLog.record("pc_effect", {"stage":stage,"matte":matte,"depth":layout==1,
		"eye_width":pair.x / 2,"eye_height":pair.y,"layer":depth is Layer,"full_size":full_size,
		"state":depth.effect_state if depth else "", "frames":info.get("frames",0),
		"masks":info.get("matte_frames",0),"maps":info.get("maps",0),"backend":info.get("matte_backend","")})

func _create_effect(with_matte: bool) -> RefCounted:
	# Keep the scene's matte controls in the eye buffer. Opaque stereo can use
	# the same hole and curved OpenXR underlay as the direct 2D desktop.
	if not with_matte and desktop is Layer and _can_use_layer():
		var layer := Layer.new()
		if layer.create(9, pixels, true, crop, _effect_limit): return layer
	return _create_page(with_matte)

func _create_page(with_matte: bool) -> RefCounted:
	var page := Page.new()
	return page if page.create(9, pixels, true, crop, _effect_limit, with_matte) else null

func _start_effect() -> void:
	if not depth is Layer:
		depth.material.render_priority = VIDEO_PRIORITY
		depth.material.set_shader_parameter("matte_range",matte_range)
	preparing_until = Time.get_ticks_msec() + 18000

func _detach_effect() -> bool:
	if switched and not _target(false): return false
	switched = false
	if depth is Layer: depth.hide()
	depth.destroy()
	depth = null
	preparing_until = 0
	return true

func _fallback_effect(reason: String) -> String:
	# A runtime may accept the decoder's 4K Surface but reject a double-wide
	# swapchain. Keep the connection and crop, and bound any allocation retries.
	var limit := _effect_limit
	if not depth is Layer:
		if limit <= MATTE_LIMIT: return "depth"
		limit = DepthFullSize.LIMITED_WIDTH if limit > DepthFullSize.LIMITED_WIDTH else MATTE_LIMIT
		if Layer.pair_pixels(pixels,crop,limit,9) == depth.pixels: return "depth"
	_trace_effect(reason)
	if not _detach_effect(): return "depth"
	_effect_limit = limit
	depth = _create_page(matte)
	if not depth: return "depth"
	_start_effect()
	_sync_picture()
	return ""

func set_sbs(format: int, swap: bool) -> void:
	sbs = format
	swap_eyes = swap and sbs != SBS.OFF
	_apply_sbs()
	resize()

func _apply_sbs() -> void:
	_set_pair(desktop)
	if _enhanced: _set_pair(_enhanced)

func _set_pair(output: RefCounted) -> void:
	if output is Layer:
		output.set_packed_sbs(sbs != SBS.OFF,swap_eyes)
	elif output and output.material is ShaderMaterial:
		output.material.set_shader_parameter("stereo",sbs != SBS.OFF)
		output.material.set_shader_parameter("swap_eyes",swap_eyes)

func set_mode(mode: int, with_matte := false) -> bool:
	var process := mode == 1 or with_matte
	if process and sbs != SBS.OFF: return false
	if process and _enhanced and not _end_picture(): return false
	var limit := DepthFullSize.FULL_WIDTH if full_size else DepthFullSize.LIMITED_WIDTH
	if mode != 1: limit = MATTE_LIMIT
	var pair := Layer.pair_pixels(pixels,crop,limit,9) if process else Vector2i.ZERO
	var replace := not process or with_matte != matte or pair != _requested_pair
	if replace and depth:
		if waiting_for_matte(): _trace_effect("stopped_before_mask")
		if not _detach_effect(): return false
	if process and not depth:
		_effect_limit = limit
		depth = _create_effect(with_matte)
		if not depth:
			DiagnosticLog.record("pc_effect", {"stage":"create_failed","matte":with_matte,"depth":mode==1})
			return false
		_start_effect()
	_requested_pair = pair
	layout = mode
	matte = with_matte
	_sync_picture()
	if process: _trace_effect("requested")
	resize()
	return true

func picture_size(level: int) -> Vector2i:
	# The PC offers standard desktop sizes, up to one 4K display including SBS.
	return Video.upscale_size(pixels, 0, 1, 1, level, 3840)

func _begin_picture(target: Vector2i) -> bool:
	if not _picture_bridge:
		_picture_bridge = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserQualityBridge")
		if JavaClassWrapper.get_exception() or not _picture_bridge: return false
	var output: RefCounted = Layer.new() if desktop is Layer else Page.new()
	if not output.create(9,target): return false
	_enhanced_pair = sbs != SBS.OFF
	var started: bool = _picture_bridge.startPc(output.surface, pixels.x, pixels.y, target.x, target.y, 2 if _enhanced_pair else 1)
	if JavaClassWrapper.get_exception() or not started:
		output.destroy()
		return false
	_enhanced = output
	if output is Page: output.material.render_priority = VIDEO_PRIORITY
	_set_pair(output)
	_enhanced_poll = 0
	_enhanced_ready = false
	_enhanced_deadline = Time.get_ticks_msec() + PICTURE_WAIT_MS
	DiagnosticLog.record("pc_picture", {"width":target.x,"height":target.y,"pair":_enhanced_pair,"layer":output is Layer})
	return true

func _end_picture(closing := false) -> bool:
	if not _enhanced: return true
	if _enhanced_attached and not closing:
		if not _target(false): return false
		picture_changed_target = true
	_enhanced_attached = false
	_enhanced_shown = false
	if not closing: _sync_picture()
	if not Layer.AppTeardown.active and not _stop_picture_bridge(): return false
	_enhanced.destroy()
	_enhanced = null
	_enhanced_sent = PackedFloat32Array()
	return true

func _stop_picture_bridge() -> bool:
	var stopped: bool = _picture_bridge.stop(9)
	return not JavaClassWrapper.get_exception() and stopped

func _picture_failed() -> String:
	DiagnosticLog.record("pc_picture_failed", {"attached":_enhanced_attached})
	return "picture" if _end_picture() else "display"

func _present_picture() -> String:
	var target := picture_size(picture_level)
	# A saved enlargement by itself does nothing on an already full-size desktop.
	var wanted := not picture_values.is_empty() and (target != pixels or picture_values[0] > 0 or picture_values[14] > 0)
	if _enhanced and (not wanted or target != _enhanced.pixels or _enhanced_pair != (sbs != SBS.OFF)):
		if not _end_picture(): return "display"
	if not wanted: return ""
	if not _enhanced and not _begin_picture(target): return _picture_failed()
	if _enhanced_sent != picture_values:
		_picture_bridge.configure(9, picture_values)
		if JavaClassWrapper.get_exception(): return _picture_failed()
		_enhanced_sent = picture_values
	var now := Time.get_ticks_msec()
	if now >= _enhanced_poll:
		_enhanced_poll = now + (250 if _enhanced_shown else 40)
		var status: Variant = JSON.parse_string(str(_picture_bridge.status(9)))
		if JavaClassWrapper.get_exception() or not status is Dictionary or status.get("error","") != "" or status.get("quality") == "failed":
			return _picture_failed()
		if not _enhanced_attached and _picture_bridge.surface(9):
			_enhanced_attached = api.targetPicture()
			if JavaClassWrapper.get_exception() or not _enhanced_attached: return _picture_failed()
			picture_changed_target = true
		if _enhanced_attached and status.get("enhanced",0) > 0: _enhanced_ready = true
	# Nothing to enhance yet says nothing about the enhancement.
	if not frames_arrived: _enhanced_deadline = now + PICTURE_WAIT_MS
	# Keep presenting the last desktop until a processed frame has arrived.
	if not _enhanced_ready: return _picture_failed() if now > _enhanced_deadline else ""
	if not _enhanced.present(global_transform,size,crop,shape):
		if now <= _enhanced_deadline and _enhanced is Page and not _enhanced_shown: return ""
		return _picture_failed()
	if not _enhanced_shown:
		_enhanced_shown = true
		if _direct: _direct.hide()
		_sync_picture()
		ready_for_input = true
		show()
	return ""

func present() -> String:
	if not desktop: return "display"
	if depth:
		if depth is Layer or depth is Page:
			depth.configure_picture(picture_values)
			if not picture_values.is_empty() and depth.effect_info.get("quality") == "failed": return "picture"
		if depth is Layer and not _can_use_layer(): return _fallback_effect("layer_style")
		var p := preferences
		var problem: String = depth.configure_effect(p.strength,p.position,"pc",
			p.render_mode == "fill",layout == 1,p.Foreground.scale(p.foreground))
		if not problem.is_empty():
			_trace_effect("failed")
			if depth is Layer or (depth is Page and depth.pixels.x > 4096):
				return _fallback_effect("surface_failed")
			return "depth"
		if not switched and depth.input_surface():
			if not _target(true):
				_trace_effect("attach_failed")
				return "depth"
			switched = true
			if _direct and not depth is Layer: _direct.hide()
			_trace_effect("attached")
		# In 3D the combined status can still be waiting for its first depth map.
		# This producer belongs to one PC crop only, so any mask it delivered is current.
		var can_show: bool = not waiting_for_matte() or depth.effect_state == "ready" or int(depth.effect_info.get("matte_frames",0)) > 0
		var shown := false
		if switched and can_show:
			if depth is Layer:
				# Keep the last 2D frame until the first stereo pair has actually swapped.
				if depth.effect_info.get("presented", false):
					if not depth.present(global_transform,size,FULL,shape): return _fallback_effect("layer_submit")
					if _direct: _direct.hide()
					shown = true
			else: shown = depth.present(global_transform, size, FULL)
		if shown:
			if preparing_until > 0:
				preparing_until = 0
				_sync_picture()
				_trace_effect("shown")
			ready_for_input = true
			show()
			return ""
		if preparing_until > 0 and Time.get_ticks_msec() > preparing_until:
			_trace_effect("timeout")
			return "depth"
		if matte or (switched and desktop is Layer): return ""
	if api and not depth and _enhanced and (_enhanced is Layer) != _can_use_layer():
		if not _end_picture(): return "display"
	if api and not switched:
		var direct := _can_use_layer()
		if direct != (desktop is Layer) and not _desktop_output(direct) and not direct: return "display"
	if api and not depth and (_enhanced or not picture_values.is_empty()):
		var problem := _present_picture()
		if problem != "" or _enhanced_shown: return problem
	if desktop is Layer:
		if desktop.present(global_transform,size,crop,shape):
			ready_for_input = true
			show()
			return ""
		_direct_failed = true
		if _enhanced and not _end_picture(): return "display"
		if not _desktop_output(false): return "display"
	if desktop.present(global_transform, size, crop):
		ready_for_input = true
		show()
	return ""

func _picture_point(ray: Variant) -> Vector2:
	if not shape.is_empty() and ray != null and visible:
		var inv := global_transform.affine_inverse()
		var at: Variant = Bend.hit(inv*ray[0],inv.basis*ray[1],shape.radius,shape.mode)
		if at == null: return Vector2.INF
		return Vector2(at.x,-at.y)
	return _plane_point(ray,global_transform)

func below_picture(ray: Variant, bottom: float) -> bool:
	if ray == null or global_basis.z.dot(ray[1]) >= 0.0: return false
	var point := _picture_point(ray)
	return absf(point.x) <= size.x * .5 and point.y > size.y * .5 and point.y <= bottom

func hit(ray: Variant, limit := false) -> Vector2:
	var point := _picture_point(ray)
	if not point.is_finite(): return Vector2.INF
	var uv := point / size + Vector2(.5,.5)
	var bounded := uv.clamp(Vector2.ZERO,Vector2.ONE)
	return bounded if limit or uv == bounded else Vector2.INF

func position_at(uv: Vector2) -> Vector3:
	var point := Vector2(uv.x-.5,.5-uv.y)*size
	if not shape.is_empty(): return Bend.bend(point,shape.radius,shape.mode)
	return Vector3(point.x,point.y,.005)

func pointer(uv: Vector2) -> void:
	dot.visible = uv.is_finite()
	if dot.visible:
		dot.position = position_at(uv)
		dot.scale = Vector3.ONE * size.x / 2.2

func preview(area: Rect2) -> void:
	outline.visible = area.has_area()
	if not outline.visible: return
	var a := area.position
	var b := area.end
	var corners := [a, Vector2(b.x,a.y), b, Vector2(a.x,b.y)]
	var bands := [Rect2(0,0,1,a.y), Rect2(b.x,a.y,1-b.x,b.y-a.y),
		Rect2(0,b.y,1,1-b.y), Rect2(0,a.y,a.x,b.y-a.y)]
	for i in 4:
		var band: Rect2 = bands[i]
		_bands[i].visible = band.has_area()
		if band.has_area():
			_bands[i].position = position_at(band.get_center())
			_bands[i].mesh.size = band.size * size
		var corner: Vector2 = corners[i]
		var next: Vector2 = corners[(i+1)%4]
		_edges[i].position = position_at((corner+next)*.5)
		_edges[i].mesh.size = (next-corner).abs()*size + Vector2.ONE*.008
		_corners[i].position = position_at(corner)
		_corners[i].mesh.size = Vector2.ONE*.023

func close() -> void:
	menu_shortcut.dismiss()
	hide()
	stats_label.hide()
	help.text = ""
	_legend_back.hide()
	dot.hide()
	outline.hide()
	shade.hide()
	material_override = null
	_style_cache.clear()
	Style._surround(self,{},size,{})
	shape = {}
	curve = 0
	matte = false
	preparing_until = 0
	layers = _picture_layers
	_end_picture(true)
	picture_changed_target = false
	if depth: depth.destroy()
	if _direct: _direct.destroy()
	if _fallback: _fallback.destroy()
	if desktop and desktop != _direct and desktop != _fallback: desktop.destroy()
	_direct = null
	_fallback = null
	_hole = null
	_direct_failed = false
	desktop = null
	depth = null
	_requested_pair = Vector2i.ZERO
	_effect_limit = 0
	switched = false
	ready_for_input = false
	layout = 0
	sbs = SBS.OFF
	swap_eyes = false
	crop = FULL
	cinema = {}
