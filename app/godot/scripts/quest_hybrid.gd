extends Node
## Isolated Quest Debug APK. The two Godot hosts share user://, never live engine objects.
const I18n := preload("res://scripts/i18n.gd")
const POINTER := "desktop"
var app: Node
var bridge: Object
var panel: bool
var pointer_owner: Node3D
var finger := -1

func _init(player: Node, plugin: Object) -> void:
	app = player
	bridge = plugin
	panel = bridge.is_panel()

func _ready() -> void:
	set_process_input(panel)
	if panel:
		get_viewport().size_changed.connect(_resize)
		_resize()

func _resize() -> void:
	# Keep the whole library and footer accessible when the user narrows the OS window.
	var size := get_viewport().get_visible_rect().size
	if size.x > 0 and size.y > 0:
		app.xr_camera.fov = rad_to_deg(2.0 * atan(maxf(0.60, 0.89 * size.y / size.x)))

func can_switch(menu: Node3D) -> bool:
	return menu.section == menu.Section.RECENT and not menu.archives.browsing and menu._file_browsing_plain() \
		and not menu.compact and not menu.playback_expanded and not app._has_open_media() and bridge.can_switch()

func sync_footer(menu: Node3D) -> void:
	# Anchor to the actual leftmost session button. Eye pointing is optional.
	var show := can_switch(menu)
	var pitch: float = menu.FOOTER_DIAMETER + menu.FOOTER_GAP
	var point := Vector2.ZERO
	var old := -1
	var neighbour: int = menu.EYE_SWITCH if menu._footer_state.get("eye_switch", false) else menu.FOLLOW
	for index in menu._buttons.size():
		var button: Dictionary = menu._buttons[index]
		if button.target == neighbour: point = button.rect.get_center() - Vector2(pitch, 0)
		if button.target == menu.SWITCH_QUEST_MODE: old = index
	if old >= 0:
		var previous: Dictionary = menu._buttons[old]
		if show and previous.rect.get_center().is_equal_approx(point): return
		previous.node.free()
		menu._buttons.remove_at(old)
		menu._tips.erase(menu.SWITCH_QUEST_MODE)
	elif not show: return
	if show:
		menu._footer_button(menu.SWITCH_QUEST_MODE, "expand" if panel else "floating_window", point,
			false, true, I18n.t("Immersive mode" if panel else "Window mode"))
	menu.music_quick.anchor.x = point.x - pitch if show else menu.MUSIC_ENTRY_X
	menu.refresh_music_quick_controls()

func switch_mode(menu: Node3D) -> void:
	if not can_switch(menu): return
	if app.settings.save(app.settings_path) != OK: return
	bridge.switch_mode()
	menu.refresh_session_controls()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if is_instance_valid(pointer_owner): pointer_owner.cancel_pointer(POINTER)
		pointer_owner = null
		finger = -1

func _input(event: InputEvent) -> void:
	# Follow the desktop cinema's projected ray path for Android's panel coordinates.
	# Touch can also generate a synthetic mouse click. Dispatch the original once.
	if event.device == InputEvent.DEVICE_ID_EMULATION: return
	var pressed := false
	var motion := false
	var point: Vector2
	if event is InputEventScreenTouch:
		if event.pressed:
			if finger != -1: return
			finger = event.index
		elif event.index != finger: return
		else: finger = -1
		point = event.position
		pressed = event.pressed
		if event.canceled:
			if is_instance_valid(pointer_owner): pointer_owner.cancel_pointer(POINTER)
			pointer_owner = null
			return
	elif event is InputEventScreenDrag and event.index == finger:
		motion = true
		point = event.position
	elif event is InputEventMouseMotion and finger == -1:
		motion = true
		point = event.position
	elif event is InputEventMouseButton and finger == -1 and event.button_index == MOUSE_BUTTON_LEFT:
		pressed = event.pressed
		point = event.position
	else: return
	get_viewport().set_input_as_handled()
	var menu: Node3D = app._active_menu()
	var origin: Vector3 = app.xr_camera.project_ray_origin(point)
	var direction: Vector3 = app.xr_camera.project_ray_normal(point)
	app._menu_touched_ms = Time.get_ticks_msec()
	if motion:
		if menu: menu.update_pointer(POINTER, origin, direction, true)
	elif not pressed:
		if is_instance_valid(pointer_owner): pointer_owner.release_pointer(POINTER, origin, direction, pointer_owner == menu)
		pointer_owner = null
	elif menu:
		if menu.press_pointer(POINTER, origin, direction, true): pointer_owner = menu
		elif app._has_open_media(): menu.dismiss()
	elif app._has_open_media(): app._show_player_menu()
	else: app._show_recent_menu()
