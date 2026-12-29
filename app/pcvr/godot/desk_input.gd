extends Node
## The PC's own mouse and keyboard, while the player's window is in front on the desktop. mouse_pointer.gd
## and external_input.gd already know an external mouse and keyboard; this brings them what Windows delivers.
## A click on the window takes the mouse, and leaving the window (Alt+Tab) gives it back: taking it
## unasked would leave everyone else without a pointer on their desktop.
const Keys := preload("res://pcvr/desk_keys.gd")
const Text := preload("res://scripts/i18n.gd")
const SECTION := "pcvr"
const SPEED := "mouse_speed"
const AT_START := "mouse_at_start"
## Percent of what the headset's mouse does for one count. A mouse here reports its raw counts, and one
## of 3200 DPI sends four times as many as one of 800.
const SPEEDS := Vector3(10, 300, 5)
const USUAL := 100.0
## Coming back to the window with the button still down may be a press on its frame.
const SETTLE_MS := 300
const BITS := {MOUSE_BUTTON_LEFT: 1, MOUSE_BUTTON_RIGHT: 2, MOUSE_BUTTON_MIDDLE: 4, MOUSE_BUTTON_XBUTTON1: 8, MOUSE_BUTTON_XBUTTON2: 16}
const WHEELS := {MOUSE_BUTTON_WHEEL_UP: Vector2(0, 1), MOUSE_BUTTON_WHEEL_DOWN: Vector2(0, -1),
	MOUSE_BUTTON_WHEEL_LEFT: Vector2(-1, 0), MOUSE_BUTTON_WHEEL_RIGHT: Vector2(1, 0)}

var app: Node3D
var speed := USUAL
var at_start := false
## The viewer wants the mouse here. It is [held] while the headset is in use as well.
var wanted := false
var held := false
var _mask := 0
var _live := false
var _front := false
var _front_since := 0
var _asked_front := false
var _sign: SubViewport
var _signed := ""
var _sign_frames := 0

func _init(player: Node3D) -> void:
	app = player
	name = "DeskInput"
	speed = clean(app.settings.get_value(SECTION, SPEED, USUAL))
	at_start = app.settings.get_value(SECTION, AT_START, false) == true

static func clean(value: Variant) -> float:
	return clampf(snappedf(float(value), SPEEDS.z), SPEEDS.x, SPEEDS.y) if (value is float or value is int) and is_finite(value) else USUAL

func change(key: String, value: Variant) -> bool:
	if key == SPEED: speed = clean(value)
	elif key == AT_START: at_start = value == true
	else: return false
	app.settings.set_value(SECTION, key, speed if key == SPEED else at_start)
	app.settings.save(app.settings_path)
	return true

## Tests say so themselves: their window is never in front.
func in_front() -> bool: return get_window().has_focus()
func capture(on: bool) -> void: Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if on else Input.MOUSE_MODE_VISIBLE
func pressing() -> bool: return DisplayServer.mouse_get_button_state() != 0
func _in_use() -> bool: return app._input_focused() and app._pc_present()

## Whether this key press may act as a controller. A release always may, for the press it belongs to.
func takes(event: InputEventKey) -> bool:
	if not event.pressed: return true
	# Windows and other programs own these.
	if event.alt_pressed or event.meta_pressed or (event.ctrl_pressed and event.keycode != KEY_CTRL): return false
	return _in_use() and (event.keycode == KEY_ESCAPE or not _typing())

## A text box of a web page has the keyboard (platform_services.gd).
func _typing() -> bool:
	var files: Variant = app.video.sources if app.video else null
	if not is_instance_valid(files) or not "pc_windows" in files: return false
	var web: RefCounted = files.pc_windows.current()
	return web.accepts_input() and web.state.get("keyboard_visible", false)

func _input(event: InputEvent) -> void:
	if not event is InputEventMouse: return
	if not held:
		if not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT or not in_front(): return
		wanted = true
		_sync()
		# The dot in the middle of the view says that the mouse is here.
		if held: app.mouse_pointer.press(app._head_pose())
	elif event is InputEventMouseMotion:
		var step: Vector2 = event.screen_relative * speed / 100.0
		if step != Vector2.ZERO: _send({"kind": "mouse_motion", "dx": step.x, "dy": step.y})
	elif BITS.has(event.button_index):
		var bit: int = BITS[event.button_index]
		var mask := _mask | bit if event.pressed else _mask & ~bit
		# The release of the click that took the mouse.
		if mask == _mask: return
		_mask = mask
		_send({"kind": "mouse", "buttons": mask})
	elif WHEELS.has(event.button_index) and event.pressed:
		var turn: Vector2 = WHEELS[event.button_index] * (event.factor if event.factor > 0.0 else 1.0)
		_send({"kind": "mouse_scroll", "horizontal": turn.x, "vertical": turn.y})
	get_viewport().set_input_as_handled()

func _send(data: Dictionary) -> void:
	app._on_external_mouse(data.merged({"device": Keys.DEVICE}))

func _process(_delta: float) -> void:
	_sync()
	_draw_sign()

func _sync() -> void:
	var front := in_front()
	var live := front and _in_use()
	if front != _front:
		_front = front
		_front_since = Time.get_ticks_msec()
		if not front: wanted = false
	if at_start and not wanted:
		if front:
			if pressing(): _front_since = Time.get_ticks_msec()
			wanted = Time.get_ticks_msec() - _front_since >= SETTLE_MS
		elif _in_use() and not _asked_front:
			# Once, when the picture is up: the VR software often takes the front while it starts.
			_asked_front = true
			get_window().grab_focus()
	if live: _asked_front = true
	var hold := wanted and live
	if hold != held:
		held = hold
		app.Log.record("desk_mouse", {"held": held, "in_front": front, "at_start": at_start})
		capture(held)
		if not held: _let_go()
	# No release reaches a window that has lost the keyboard.
	if _live and not live: _let_go()
	_live = live

func _let_go() -> void:
	_mask = 0
	app._release_external()
	app._external_used_ms = -app.HEAD_POINTER_IDLE_MS
	app.mouse_pointer.reset()
	if app.pc_desktop: app.pc_desktop.mouse_disconnected(Keys.DEVICE)

## The headset's picture is kept off this small window (main.gd), so it says how to use the mouse.
## Only for a few frames after a change: showing something in it all the time would hold up the headset.
func _draw_sign() -> void:
	if not app._pc_mirror_detached:
		if _sign_frames > 0: _end_sign()
		return
	var window := get_window()
	var size := Vector2i(window.size)
	var text := Text.t("Using the mouse\nAlt+Tab to release" if held else "Click here to use\nthe mouse and keyboard")
	var state := "%s %s" % [size, text]
	if state != _signed and size.x > 0 and size.y > 0 and window.mode != Window.MODE_MINIMIZED:
		_signed = state
		_begin_sign(window, size, text)
	elif _sign_frames > 0:
		_sign_frames -= 1
		if _sign_frames == 0: _end_sign()

func _begin_sign(window: Window, size: Vector2i, text: String) -> void:
	if not _sign:
		_sign = SubViewport.new()
		_sign.disable_3d = true
		var back := ColorRect.new()
		back.color = Color("14181f")
		back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_sign.add_child(back)
		var words := Label.new()
		words.name = "Words"
		words.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		words.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_sign.add_child(words)
		add_child(_sign)
	_sign.size = size
	var label: Label = _sign.get_node("Words")
	label.text = text
	label.add_theme_font_size_override("font_size", maxi(12, roundi(minf(size.x / 320.0, size.y / 180.0) * 20.0)))
	_sign.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	RenderingServer.viewport_attach_to_screen(_sign.get_viewport_rid(), Rect2(Vector2.ZERO, size), window.get_window_id())
	# More than the window has buffers.
	_sign_frames = 4

func _end_sign() -> void:
	_sign_frames = 0
	_sign.render_target_update_mode = SubViewport.UPDATE_DISABLED
	RenderingServer.viewport_attach_to_screen(_sign.get_viewport_rid(), Rect2(), DisplayServer.INVALID_WINDOW_ID)

func _exit_tree() -> void:
	if held: capture(false)
	held = false
