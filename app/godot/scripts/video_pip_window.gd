extends "res://scripts/floating_window.gd"
## A world-fixed crop of the current video. Controls use the same ray UI as playback.
signal requested(slot: int, operation: String, value: float)
const ZOOMS := [1.0, 1.5, 2.0, 3.0, 4.0, 6.0, 8.0]
const MAX_SIZE := 2.4
const ASPECTS := [0.0, 16.0 / 9.0, 4.0 / 3.0, 1.0, 9.0 / 16.0]
const ASPECT_LABELS := ["Source aspect", "16:9", "4:3", "1:1", "9:16"]
const SOFT_EDGE_METRES := 0.012
const Handles := preload("res://scripts/picture_handles.gd")
const RESIZE_CORNER := Handles.CORNER # Bottom right; the opposite corner remains anchored.
const RESIZE_EDGES := [3, 1] # Right and bottom, respectively.
const IMAGE_EDGES := Handles.EDGES
const FULL_IMAGE := Handles.FULL
const MIN_IMAGE_SPAN := Handles.MIN_SPAN
const RESTORE_IMAGE := 30
const STEREO_IMAGE := 31
const HANDLE_HIT_RADIUS := Handles.HIT_RADIUS
const Edges := preload("res://scripts/video_pip_edges.gd")
var slot := 1
var zoom := 1.0
var size := Vector2(0.48, 0.27)
var crop_center := Vector2(0.5, 0.5)
var crop_basis := Basis.IDENTITY
var source_panel: Node3D
var panorama := false
var controls := false
var zoom_open := false
var shape_open := false
var custom_shape := false
var source_aspect := 16.0 / 9.0
var selecting := false
var _held_buttons := {}
var identified := false
var draw_order := 0
var hover_since := -1
var last_hover := -1
var frame: MeshInstance3D
var soft_rim: MeshInstance3D
var _rim_key := []
var _compositor_cut := Rect2(Vector2.ZERO, Vector2.ONE)
var picture := ShaderMaterial.new()
var hole := ShaderMaterial.new()
var on_compositor := false
var image_mode := false
var live_source := false
var source_muted := true
var image_loading := false
var image_error := false
var image_material := ShaderMaterial.new()
var image_rect := FULL_IMAGE # Normalized in the oriented image, independent of the video crop.
## The picture holds both eyes: 0 no, 1 side by side, 2 top and bottom. Each eye then sees its own
## half, and `image_rect` is a part of that half.
var image_stereo := 0
var image_packing := 1 # What the 3D button turns on: how this picture is packed.
var image_half := false # Halves squeezed to the size of one picture, as its name says.
var capture_image: Dictionary = {} # Private preview lease, never a source URI or GPU readback.
var pdf_document := {} # Runtime document lease and page index; never persisted.
var _video_size := Vector2.ZERO
var _resize_handles := {}
var _resize_hover := {}
var _resize_active := -1
var _resize_available := true
const REFUSE_SECONDS := 0.9
const REFUSE_REASON_SECONDS := 4.0
var refused_target := -1
## A toolbar button whose action is waiting for its moment; stays lit until this is -1 again.
var armed_target := -1

func show_image(texture: Texture2D, mode: Dictionary = {}) -> void:
	if not image_mode: _video_size = size
	image_rect = FULL_IMAGE
	image_mode = true; image_loading = false; image_error = false
	zoom_open = false; shape_open = false; selecting = false
	image_material.shader = preload("res://shaders/pip_image.gdshader")
	image_material.set_shader_parameter("image_texture", texture)
	image_packing = 2 if mode.get("top_bottom", false) else 1
	image_stereo = image_packing if mode.get("stereo", false) else 0
	image_half = mode.get("stereo_half", false)
	image_material.set_shader_parameter("swap_eyes", bool(mode.get("swap", false)))
	var ratio := _image_ratio()
	# Start inside a comfortable envelope; corner dragging scales the complete image.
	var width := minf(0.48, 0.48 * ratio)
	size = Vector2(width, width / ratio)
	set_compositor(false); frame.visible = true; refresh()

## Width over height of what one eye sees.
func _image_ratio() -> float:
	var texture: Texture2D = image_material.get_shader_parameter("image_texture")
	var ratio := texture.get_width() / float(texture.get_height())
	if image_stereo == 0 or image_half: return ratio
	return ratio * (0.5 if image_stereo == 1 else 2.0)

func toggle_image_stereo() -> void:
	if not image_mode or live_source or image_loading: return
	image_stereo = 0 if image_stereo > 0 else image_packing
	image_rect = FULL_IMAGE # A cut was made on the other picture.
	var extent := maxf(size.x, size.y); var ratio := _image_ratio()
	size = Vector2(extent, extent / ratio) if ratio >= 1.0 else Vector2(extent * ratio, extent)
	refresh()

## The part of the whole picture a screenshot takes: it is flat, and shows the left eye's half.
func capture_rect() -> Rect2:
	if image_stereo == 0: return image_rect
	var share := Vector2(0.5, 1.0) if image_stereo == 1 else Vector2(1.0, 0.5)
	var start := Vector2.ONE - share if image_material.get_shader_parameter("swap_eyes") else Vector2.ZERO
	return Rect2(start + image_rect.position * share, image_rect.size * share)

func restore_video() -> void:
	image_loading = false; image_error = false
	if image_mode: size = _video_size
	image_rect = FULL_IMAGE
	image_mode = false
	image_material.set_shader_parameter("image_texture", null)
	set_compositor(false); refresh()

func restore_image() -> void:
	if not image_mode or live_source or image_loading or image_rect == FULL_IMAGE: return
	var whole := size / image_rect.size
	var extent := maxf(whole.x, whole.y)
	if extent <= MAX_SIZE:
		# Undo the shift of the centre caused by cutting away unequal margins.
		global_transform = Edges.cropped_pose(global_transform, -whole, image_rect)
	else:
		# The user enlarged the crop. Keep the restored image in reach.
		whole *= MAX_SIZE / extent
	image_rect = FULL_IMAGE
	size = whole
	refresh()

var controls_root: Node3D

func _ready() -> void:
	_connect_theme()
	# It can be pushed farther than a menu's ray reaches, and must still be pointed at there.
	ray_max_distance = 100.0
	# Deliberately do not create ray_menu's full-size library backdrop.
	top_level = true
	frame = MeshInstance3D.new()
	frame.mesh = QuadMesh.new()
	picture.shader = preload("res://shaders/video_rvm_pair.gdshader")
	hole.shader = preload("res://shaders/video_layer_hole.gdshader")
	picture.render_priority = 2
	frame.material_override = picture
	frame.visible = false
	frame.set_meta("menu_eye_buffer", true)
	add_child(frame)
	soft_rim = MeshInstance3D.new(); soft_rim.mesh = ImmediateMesh.new()
	# Same material and display lease as fallback video; only rasterize the ring.
	soft_rim.material_override = picture
	soft_rim.visible = false; add_child(soft_rim)
	controls_root = Node3D.new(); add_child(controls_root)
	refresh()

func composition_root() -> Node3D:
	return controls_root

func composition_visible() -> bool:
	return visible and is_instance_valid(controls_root) and controls_root.visible

func crop_span() -> Vector2:
	var span := Vector2(1.0, source_aspect * size.y / size.x) / (3.0 * zoom)
	return span / maxf(1.0, maxf(span.x, span.y))

func tangent() -> Vector2:
	return Vector2(1.0, size.y / size.x) * tan(deg_to_rad(30.0)) / zoom

func set_identified(value: bool) -> void:
	if identified != value: identified = value; refresh()

func aspect_index() -> int:
	var ratio := size.x / size.y
	if not custom_shape and absf(ratio / source_aspect - 1) < 0.005: return 0
	for i in range(1, ASPECTS.size()):
		if absf(ratio / ASPECTS[i] - 1) < 0.005: return i
	return -1

func _option(target: int, text: String, centre: Vector2, button_size: Vector2, selected: bool) -> void:
	_button(target, text, centre, button_size)
	var button: Dictionary = _buttons.back()
	button["selected"] = selected
	if not selected: return
	button.base_color = UiTheme.color("pip_selected")
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	for edge in [Vector4(0, button_size.y / 2, button_size.x, 0.003), Vector4(0, -button_size.y / 2, button_size.x, 0.003),
		Vector4(-button_size.x / 2, 0, 0.003, button_size.y), Vector4(button_size.x / 2, 0, 0.003, button_size.y)]:
		button.node.add_child(_quad(Vector2(edge.z, edge.w), Vector3(edge.x, edge.y, 0.002), ACCENT, 12))
	_icon("check", Vector3(button_size.x / 2 - 0.008, button_size.y / 2 - 0.008, 0.005), 0.015, UiTheme.color("label"), button.node)

func set_aspect(index: int) -> void:
	if image_mode or index < 0 or index >= ASPECTS.size(): return
	custom_shape = index != 0
	var ratio: float = ASPECTS[index] if custom_shape else source_aspect
	var width := minf(size.x, MAX_SIZE * ratio)
	set_size(Vector2(width, width / ratio)); crop_parameters()

func _draw() -> void:
	_clear_layout()
	_resize_handles.clear()
	if not frame: return
	controls_root.visible = controls or selecting or zoom_open or shape_open
	frame.mesh.size = size
	picture.set_shader_parameter("pip_edge_feather", edge_feather())
	image_material.set_shader_parameter("edge_feather", edge_feather())
	if image_mode and not live_source:
		image_material.set_shader_parameter("image_rect", Edges.vector(image_rect))
		image_material.set_shader_parameter("stereo_layout", image_stereo)
	_update_rim_mesh(_compositor_cut)
	# Keep the resting picture borderless. Hidden handles can reveal themselves
	# immediately on a ray hit, without rebuilding the toolbar on every hover.
	_add_resize_handle(RESIZE_CORNER, corner_point(RESIZE_CORNER), Vector2.ONE * 0.018)
	for edge in resize_edges():
		_add_resize_handle(4 + edge, edge_point(edge), Vector2(minf(0.028, size.x * 0.42), 0.008) if edge < 2 else Vector2(0.008, minf(0.028, size.y * 0.42)))
	_update_resize_highlights()
	if not controls_root.visible:
		set_draw_order(draw_order); return
	var ui_start := _decorations.size()
	# Leave space below the bottom handle's forgiving hit area and highlight.
	var y := -size.y / 2 - 0.078
	var cropped := image_mode and not live_source and image_rect != FULL_IMAGE
	# A document page is never a stereo pair.
	var pairable := image_mode and not live_source and pdf_document.is_empty()
	var extra := int(cropped) + int(pairable)
	var bar_width := 0.32 if live_source else 0.28 + extra * 0.09 if image_mode else 0.48
	var bar_x := extra * 0.045
	var bar := _quad(Vector2(bar_width, 0.084), Vector3(bar_x, y, 0.001), PANEL, 10)
	add_child(bar); _decorations.append(bar); _block_rays(bar, bar.mesh.size)
	var bar_left := bar_x - bar_width / 2
	controls_root.set_meta("menu_surface_bounds", Rect2(Vector2(bar_left, y - 0.045), Vector2(bar_width, 0.09)))
	var badge := _label("AirPlay" if live_source else str(slot), Vector3(bar_left - (0.065 if live_source else 0.025), y, 0.004), 16 if live_source else 20)
	# Glyph meshes can arrive after the initial capture bounds are measured.
	badge.set_meta("menu_capture_bounds", AABB(Vector3(-0.02,-0.02,0),Vector3(0.04,0.04,0.001)))
	_glyph(1, "close", Vector2(-0.10 if live_source else -0.09 if image_mode else -0.195, y), 0.064, true, I18n.t("Close window") if live_source else I18n.t("Close window %d") % slot)
	if live_source:
		_glyph(9, "mute" if source_muted else "volume_low", Vector2(0, y), 0.064, true, I18n.t("Unmute" if source_muted else "Mute"))
		_glyph(10, "expand", Vector2(0.10, y), 0.064, true, I18n.t("Open AirPlay player"))
	# The mode switch stays at the same point when the toolbar changes mode.
	if not live_source:
		_glyph(6 if image_mode else 5, "video" if image_mode else "image", Vector2(0, y), 0.064,
			image_mode or not image_loading, I18n.t("Switch to video mode" if image_mode else "Switch to image mode"))
	if live_source: pass
	elif image_mode:
		_glyph(5, "image", Vector2(0.09, y), 0.064, not image_loading, I18n.t("Replace image"))
		if pairable:
			_glyph(STEREO_IMAGE, "stereo", Vector2(0.18, y), 0.064, not image_loading, I18n.t("Side by side 3D" if image_packing == 1 else "Top and bottom 3D"))
		if cropped:
			_glyph(RESTORE_IMAGE, "undo", Vector2(0.09 + extra * 0.09, y), 0.064, not image_loading, I18n.t("Restore full image"))
		if not pdf_document.is_empty():
			var page_y := y - 0.085
			var page_bar := _quad(Vector2(0.28, 0.075), Vector3(0, page_y, 0.001), PANEL, 10)
			add_child(page_bar); _decorations.append(page_bar); _block_rays(page_bar, page_bar.mesh.size)
			_glyph(7, "previous", Vector2(-0.095, page_y), 0.055, not image_loading and int(pdf_document.page) > 0, I18n.t("Previous page"))
			_label("%d / %d" % [int(pdf_document.page) + 1, int(pdf_document.pages)], Vector3(0, page_y, 0.004), 16)
			_glyph(8, "next", Vector2(0.095, page_y), 0.055, not image_loading and int(pdf_document.page) + 1 < int(pdf_document.pages), I18n.t("Next page"))
			controls_root.set_meta("menu_surface_bounds", Rect2(Vector2(bar_left, page_y - 0.04), Vector2(bar_width, 0.17)))
	elif image_loading:
		_glyph(6, "video", Vector2(0.10, y), 0.064, true, I18n.t("Switch to video mode"))
	else:
		_glyph(2, "pick_region", Vector2(-0.10, y), 0.064, true, I18n.t("Select region"))
		_glyph(4, "aspect", Vector2(0.10, y), 0.064, true, I18n.t("Aspect ratio"))
		_button(3, "%.1f×" % zoom, Vector2(0.19, y), Vector2(0.09, 0.055))
	for button in _buttons:
		var selected: bool = (button.target == 2 and selecting) or (button.target == 3 and zoom_open) or (button.target == 4 and shape_open) or (button.target == STEREO_IMAGE and image_stereo > 0)
		if selected:
			button.base_color = UiTheme.color("pip_selected")
			_icon("check", Vector3(0.022, 0.022, 0.007), 0.018, ACCENT, button.node)
	if image_loading or image_error:
		_label(I18n.t("Loading…" if image_loading else "Image unavailable"), Vector3(0, y - (0.16 if not pdf_document.is_empty() else 0.07), 0.004), 18)
	if zoom_open:
		var panel := _quad(Vector2(0.43, 0.072), Vector3(0, y - 0.082, 0.001), PANEL, 10)
		add_child(panel); _decorations.append(panel); _block_rays(panel, panel.mesh.size)
		for i in ZOOMS.size():
			_option(10 + i, str(ZOOMS[i]), Vector2((i - 3) * 0.06, y - 0.082), Vector2(0.055, 0.054), is_equal_approx(zoom, ZOOMS[i]))
	if shape_open:
		var panel := _quad(Vector2(0.52, 0.072), Vector3(0, y - 0.082, 0.001), PANEL, 10)
		add_child(panel); _decorations.append(panel); _block_rays(panel, panel.mesh.size)
		for i in ASPECTS.size():
			var caption := I18n.t(ASPECT_LABELS[i])
			if caption == "Source aspect": caption = "Source"
			_option(20 + i, caption, Vector2((i - 2) * 0.102, y - 0.082), Vector2(0.096, 0.054), aspect_index() == i)
	# Only controls enter the existing HD menu captures; video, frame and handles stay out.
	for node in _decorations.slice(ui_start) + _labels:
		node.reparent(controls_root, false)
	for button in _buttons: button.node.reparent(controls_root, false)
	_update_highlights()
	set_draw_order(draw_order)

func _surface_color(button: Dictionary, color: Color) -> Color:
	if button.target == refused_target: return UiTheme.color("danger")
	if _held_buttons.values().has(button.target) or button.target == armed_target: return UiTheme.color("pip_held")
	return color

## Briefly tint a toolbar button when its action could not run right now. A reason replaces
## that button's tooltip for a few seconds; the pointer is still on the button just pressed.
func refuse(target: int, reason: String = "") -> void:
	refused_target = target
	var original: Variant = _tips.get(target)
	if not reason.is_empty(): _tips[target] = reason
	_update_highlights()
	if not is_inside_tree(): return
	get_tree().create_timer(REFUSE_SECONDS).timeout.connect(func():
		if is_instance_valid(self) and refused_target == target: refused_target = -1; _update_highlights())
	if reason.is_empty(): return
	get_tree().create_timer(REFUSE_REASON_SECONDS).timeout.connect(func():
		if is_instance_valid(self) and _tips.get(target) == reason:
			_tips[target] = original; _update_highlights())

func _update_highlights() -> void:
	super._update_highlights()
	var changed := false
	for button in _buttons:
		var hovered: bool = button.enabled and highlighted_targets().has(button.target)
		var material: ShaderMaterial = button.node.material_override
		if material.get_shader_parameter("hovered") != hovered:
			material.set_shader_parameter("hovered", hovered)
			material.set_shader_parameter("hover_strength", UiTheme.EYE_FRAME if hovered and _eyes_only(button.target) else 1.0)
			material.set_shader_parameter("hover_border", Vector3(ACCENT.r, ACCENT.g, ACCENT.b))
			changed = true
	if changed: composition_changed.emit()

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	var hit := ray_hit(origin, direction) if tracked else {}
	if hit.is_empty() or not hit.get("enabled", true): return false
	_held_buttons[hand] = int(hit.target)
	var result := super.press_pointer(hand, origin, direction, tracked)
	# Entering selection clears other captures; retain this physical trigger's feedback.
	if result: _held_buttons[hand] = int(hit.target)
	_update_highlights()
	return result

func release_toolbar(hand: String) -> bool:
	var held := _held_buttons.has(hand)
	_held_buttons.erase(hand)
	_update_highlights()
	return held

func cancel_pointer(hand: String) -> void:
	release_toolbar(hand)
	super.cancel_pointer(hand)

## Keep each window's picture and controls together, below the main ray menus (10+).
func set_draw_order(order: int) -> void:
	draw_order = clampi(order, 0, 2)
	picture.render_priority = draw_order * 3 + 1
	image_material.render_priority = draw_order * 3
	hole.render_priority = draw_order * 3
	if soft_rim: soft_rim.material_override.render_priority = draw_order * 3 + 1
	for node in _decorations + _labels: _paint_order(node)
	for button in _buttons: _paint_order(button.node)

func set_compositor(value: bool, cut := Rect2(Vector2.ZERO, Vector2.ONE), ring := false) -> void:
	on_compositor = value and (not image_mode or live_source)
	_compositor_cut = cut if on_compositor else Rect2(Vector2.ZERO, Vector2.ONE)
	hole.set_shader_parameter("keep_rect", Edges.vector(_compositor_cut))
	if soft_rim:
		soft_rim.visible = on_compositor and ring and frame.visible
		if soft_rim.visible: _update_rim_mesh(_compositor_cut)
	if frame: frame.material_override = hole if on_compositor else (image_material if image_mode else picture)

func _paint_order(node: Node3D) -> void:
	if node is Label3D: node.render_priority = draw_order * 3 + 2
	elif node is MeshInstance3D and node.material_override:
		node.material_override.render_priority = draw_order * 3 + (2 if node.material_override is StandardMaterial3D else 1)
	for child in node.get_children():
		if child is Node3D: _paint_order(child)

func _activate(target: int) -> void:
	if live_source:
		if target == 9: requested.emit(slot, "mute", 0.0 if source_muted else 1.0)
		if target == 10: requested.emit(slot, "player", 1.0)
		if target != 1: return
	if image_mode and target not in [1, 5, 6, 7, 8, RESTORE_IMAGE, STEREO_IMAGE]: return
	match target:
		RESTORE_IMAGE: restore_image()
		STEREO_IMAGE: toggle_image_stereo()
		7, 8:
			if not pdf_document.is_empty() and not image_loading: requested.emit(slot, "page", -1 if target == 7 else 1)
		5: requested.emit(slot, "image", 0)
		6: requested.emit(slot, "video", 0)
		1: requested.emit(slot, "close", 0)
		2: requested.emit(slot, "select", 0)
		3: zoom_open = not zoom_open; shape_open = false; refresh()
		4: shape_open = not shape_open; zoom_open = false; refresh()
		_:
			if target >= 10 and target < 10 + ZOOMS.size():
				zoom_open = false
				requested.emit(slot, "zoom", ZOOMS[target - 10])
			elif target >= 20 and target < 20 + ASPECTS.size():
				shape_open = false; set_aspect(target - 20); refresh(); requested.emit(slot, "shape", 0)

func corner_point(index: int) -> Vector2:
	return size * Vector2(-0.5 if index % 2 == 0 else 0.5, 0.5 if index < 2 else -0.5)

func edge_point(index: int) -> Vector2:
	return Handles.edge_point(index, size)

func resize_edges() -> Array:
	if live_source or image_loading: return []
	return IMAGE_EDGES if image_mode else RESIZE_EDGES

func resize_handle(hit: Dictionary) -> int:
	if int(hit.get("corner", -1)) == RESIZE_CORNER: return RESIZE_CORNER
	var edge := int(hit.get("edge", -1))
	return 4 + edge if edge in resize_edges() else -1

func _add_resize_handle(index: int, point: Vector2, mark_size: Vector2) -> void:
	_resize_handles[index] = Handles.create(self, point, mark_size)

func _update_resize_highlights() -> void:
	var hovered := _resize_hover.values()
	for index in _resize_handles:
		var handle: Dictionary = _resize_handles[index]
		var held: bool = _resize_active == index
		var over := _resize_available and hovered.has(index)
		var shown := controls_root.visible or identified or over or held
		Handles.highlight(handle, shown, over, held)

func set_resize_feedback(capture: Dictionary, available: bool) -> void:
	_resize_active = resize_handle(capture)
	_resize_available = available
	if not available: _resize_hover.clear()
	if _resize_active >= 0 and not controls:
		controls = true; refresh()
	else: _update_resize_highlights()

## The bar under a small window is a few small buttons beside a moving picture: with the eyes' dot
## switched off for menus it still shows on them and on the resize handles.
func _eye_dot_needed(hand: String) -> bool:
	return int(_hover.get(hand, NONE)) != NONE or int(_resize_hover.get(hand, -1)) >= 0

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if not tracked: _held_buttons.erase(hand)
	super.update_pointer(hand, origin, direction, tracked)
	# Match press_pointer's toolbar priority, including non-clickable panel gaps.
	var hit := window_hit(origin, direction) if tracked and _resize_available and ray_hit(origin, direction).is_empty() else {}
	_resize_hover[hand] = resize_handle(hit)
	_update_resize_highlights()
	if int(_resize_hover[hand]) >= 0:
		_draw_pointer(hand, origin, to_global(hit.point), true, true)
	elif head_pointers.get(hand, false) and ray_hit(origin, direction).is_empty():
		# A ray from the head over the picture itself: the dot would cover what the viewer watches.
		_pointer(hand).dot.visible = false

## The dot that moves this window (eye_move_handle.gd) is offered: a pointer with no grip is about.
var move_dot := false
const MOVE_DOT_GAP := 0.05
## How far the bar and what hangs under it reach below the picture.
func _controls_drop() -> float:
	var drop := 0.21 if zoom_open or shape_open or not pdf_document.is_empty() else 0.125
	if image_loading or image_error: drop = maxf(drop, 0.26 if not pdf_document.is_empty() else 0.17)
	return drop
## Where that dot rests, in this window's space: under the bar, and only while the bar shows, so a
## resting picture has nothing under it.
func move_dot_point() -> Variant:
	if not move_dot or selecting or not is_visible_in_tree() or not controls_root or not controls_root.visible: return null
	return Vector3(0, -size.y / 2 - _controls_drop() - MOVE_DOT_GAP, 0)

func plane_point(origin: Vector3, direction: Vector3) -> Variant:
	if not origin.is_finite() or not direction.is_finite(): return null
	var inverse := global_transform.affine_inverse()
	var start := inverse * origin
	var ray := inverse.basis * direction
	if ray.z >= -0.00001: return null
	var distance := -start.z / ray.z
	return start + ray * distance if distance > 0 and distance * direction.length() <= ray_max_distance else null

func window_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	if not visible: return {}
	var p: Variant = plane_point(origin, direction)
	if p == null: return {}
	var point := Vector2(p.x, p.y)
	var handle := Handles.hit(point, size, resize_edges(), image_mode)
	var corner := RESIZE_CORNER if handle == RESIZE_CORNER else -1
	var edge := handle - 4 if handle >= 4 else -1
	# Includes the invisible corridor between picture, toolbar and zoom choices.
	var below := 0.21 if zoom_open or shape_open or not pdf_document.is_empty() else 0.125
	# Eyes on the dot under the bar are still on this window: the bar, and the dot with it, stay.
	if move_dot_point() != null: below = _controls_drop() + MOVE_DOT_GAP + 0.06
	var width := maxf(size.x, 0.55)
	if corner < 0 and edge < 0 and not Rect2(Vector2(-width / 2, -size.y / 2 - below), Vector2(width, size.y + below)).has_point(point): return {}
	return {"point": p, "corner": corner, "edge": edge, "body": absf(p.x) <= size.x / 2 and absf(p.y) <= size.y / 2,
		"distance": origin.distance_to(to_global(p))}

func hover(active: bool, now: int) -> void:
	if active:
		last_hover = now
		if hover_since < 0: hover_since = now
	else: hover_since = -1
	var wanted := _resize_active >= 0 or image_loading or image_error or selecting or zoom_open or shape_open or (active and now - hover_since >= 150) or (controls and now - last_hover < 600)
	if wanted != controls:
		controls = wanted; refresh()

func edge_feather() -> Vector2:
	var width := minf(SOFT_EDGE_METRES, minf(size.x, size.y) * 0.08)
	return Vector2.ONE * width / size

func _update_rim_mesh(cut: Rect2) -> void:
	if _rim_key == [size, cut]: return
	_rim_key = [size, cut]
	var mesh: ImmediateMesh = soft_rim.mesh
	mesh.clear_surfaces()
	if cut == Rect2(Vector2.ZERO, Vector2.ONE): return
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	# Rasterize only the narrow ring, never a second full picture-sized pass.
	for rect in [Rect2(0,0,1,cut.position.y),Rect2(0,cut.end.y,1,1-cut.end.y),
		Rect2(0,cut.position.y,cut.position.x,cut.size.y),Rect2(cut.end.x,cut.position.y,1-cut.end.x,cut.size.y)]:
		for corner in [Vector2.ZERO,Vector2.RIGHT,Vector2.ONE,Vector2.ZERO,Vector2.ONE,Vector2.DOWN]:
			var uv: Vector2 = rect.position + corner * rect.size
			mesh.surface_set_uv(uv)
			mesh.surface_add_vertex(Vector3((uv.x-0.5)*size.x,(0.5-uv.y)*size.y,0))
	mesh.surface_end()

func set_size(value: Vector2) -> void:
	if size.is_equal_approx(value): return
	size = value; refresh()

func pointer_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var button := ray_hit(origin, direction)
	if not button.is_empty(): return button
	var body := window_hit(origin, direction)
	if not body.is_empty(): body["target"] = NONE
	return body

static func view_basis(direction: Vector3) -> Basis:
	var forward := direction.normalized()
	var up := Vector3.FORWARD if absf(forward.dot(Vector3.UP)) > 0.999 else Vector3.UP
	return Basis.looking_at(forward, up)

static func flat_sampling_basis(panel: Node3D) -> Basis:
	if not is_instance_valid(panel): return Basis.IDENTITY
	var source := panel.global_basis.orthonormalized()
	return source.inverse() * view_basis(-source.z)

func sampling_basis(candidate: Dictionary = {}) -> Basis:
	if not panorama: return flat_sampling_basis(source_panel)
	var selected: Basis = candidate.get("basis", crop_basis)
	if not is_instance_valid(source_panel): return selected
	# Keep the selected source point, but aim an upright world-space camera at its
	# current direction. Freezing all three source-local axes cancels movie rotation.
	var source := source_panel.global_basis.orthonormalized()
	return source.inverse() * view_basis(source * -selected.z)

func flat_crop(candidate: Dictionary = {}) -> Dictionary:
	var span := crop_span()
	var center: Vector2 = candidate.get("center", crop_center)
	var basis := flat_sampling_basis(source_panel)
	var aspect := maxf(0.05, source_aspect)
	# Rotate in physical per-eye screen units, then convert back to UV. Rotating
	# raw UV would stretch non-square sources. Keep the centre independent of roll;
	# newly exposed corners outside the source are clipped by the video shader.
	return {"center": center.clamp(span / 2, Vector2.ONE - span / 2), "span": span,
		"right": Vector2(basis.x.x, -basis.x.y * aspect),
		"down": Vector2(-basis.y.x / aspect, basis.y.y)}

func crop_parameters(candidate: Dictionary = {}) -> void:
	var center: Vector2 = candidate.get("center", crop_center)
	var basis := sampling_basis(candidate) if panorama else Basis.IDENTITY
	var span := crop_span()
	center = center.clamp(span / 2, Vector2.ONE - span / 2)
	if not panorama:
		var crop := flat_crop(candidate)
		center = crop.center; span = crop.span
		basis = Basis(Vector3(crop.right.x, crop.right.y, 0), Vector3(crop.down.x, crop.down.y, 0), Vector3.BACK)
	picture.set_shader_parameter("pip_enabled", true)
	picture.set_shader_parameter("pip_edge_feather", edge_feather())
	picture.set_shader_parameter("pip_center", center)
	picture.set_shader_parameter("pip_span", span)
	picture.set_shader_parameter("pip_forward", -basis.z)
	picture.set_shader_parameter("pip_right", basis.x)
	picture.set_shader_parameter("pip_up", basis.y)
	picture.set_shader_parameter("pip_tangent", tangent())
	var eye: Variant = picture.get_shader_parameter("viewing_eye")
	picture.set_shader_parameter("pip_viewing_eye", maxi(1, int(eye) if eye != null else 0))
	picture.set_shader_parameter("separate_subtitles", true)
