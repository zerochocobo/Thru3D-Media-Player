extends "res://scripts/ray_menu.gd"
## LibraryMenu owns connection setup. Only a running desktop takes over VR input.
const Setup := preload("res://scripts/toolbox/pc_setup.gd")
const Screen := preload("res://scripts/toolbox/pc_screen.gd")
const Info := preload("res://scripts/toolbox/pc_stream_info.gd")
signal passthrough_changed
signal gamepad_claimed
const TABS := ["General","2D to 3D","AI passthrough","Info","Window"]
static var SELECTED: Color:
	get: return UiTheme.color("selected")
var _scene_key := ""
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const MatteBackend := preload("res://scripts/matte_backend.gd")
const MatteModel := preload("res://scripts/matte_model.gd")
const STATS_TITLE := "Show live stream info on screen"
const RATES := [15,8,30,50]
const MATTE_HINT := "Turn off AI passthrough to control the PC"
const TextEntry := preload("res://scripts/system_text_input.gd")
const Layout := preload("res://scripts/ray_keyboard_layout.gd")
const KEYS := preload("res://scripts/library_menu.gd").KEYS
const SYMBOLS := preload("res://scripts/library_menu.gd").SYMBOLS
const DRAG_HOLD_MS := 160
const DRAG_CONFIRM_MS := 40
const CLICK_SETTLE_MS := 100
const RIGHT_HOLD_MS := 550
const EYE_HINT := "Look at the target · Pinch for left button · Hold for right button"
const HAND_HINT := "Point at the target · Pinch for left button · Hold for right button"
const PINCH_HINT := "Move: Drag white dot    Menu: Pinch outside"
const PROFILES := ["1080p", "720p", "1440p", "4K"]
const Browser := preload("res://scripts/web_browser_panel.gd")
const MOUSE_HINT := "Left button: Trigger     Right button: A/X     Wheel: Stick up/down"
const WINDOW_HINT := "Move: Grip    Distance: Grip + stick ↑↓    Size: Grip + stick ←→    Menu: B/Y"
const CINEMA_HINT := "Menu: B/Y"
const SITES := [
	["Original Moonlight", "https://moonlight-stream.org/"],
	["Sunshine", "https://sunshine.lizardbyte.dev/"],
	["Nightfall Meteor", "https://nightfallvr.com/"],
	["Apollo", "https://github.com/ClassicOldSong/Apollo"],
	["Vibepollo", "https://nonary.github.io/Vibepollo/"],
]
const ERRORS := {
	"address":"Enter a private IPv4 address and port",
	"identity":"PC identity changed. Check the PC before pairing again.",
	"network":"PC unreachable. Check the address, network and firewall.",
	"protocol":"No compatible streaming service at this address",
	"pin_error":"Incorrect PIN. Try pairing again.",
	"busy":"Another session is active on the PC",
	"pair":"Pairing failed or expired",
	"launch":"Cannot start streaming. Check the PC display and encoder.",
	"storage":"Could not save pairing",
	"unavailable":"PC streaming is unavailable on this device",
	"display":"No picture. Retry at 720p.",
	"depth":"Effect unavailable. Returned to 2D.",
	"ended":"The session ended on the PC",
	"stream":"Stream interrupted. Check the PC and network."
}
var active := false
var _library: Node
var platform: Object
var screen: MeshInstance3D
var entry := TextEntry.new(self)
var state := ""
var data := {}
var endpoint := {}
var epoch := -1
var profile := 0
var playing_profile := 0
var tab := 0
var fields := preload("res://scripts/choice_fields.gd").new(self)
var info := Info.new()
var show_stats := false
var _readouts := {}
var _room := false
var offset := 0
var ip := ""
var port := ""
var editing_port := false
var shift := false
var symbols := false
var _poll_due := 0
var _signature := ""
var _closing := ""
var _buttons_down := {}
var _pointer_hand := "right_hand"
var _pinch := ""
var _pinch_clicked := false
var _input_mode := "controller"
# Matches PcGamepad.poll(). The PC owns the controller only after its arrival packet is queued.
enum Pad { ABSENT, LOCAL, REMOTE, WAITING, FAILED }
const PAD_RETURN := "Hold L3 + R3 for 1 s to return to the headset"
const PAD_WAIT := "Release all buttons and center both sticks"
const PAD_ERROR := "Could not forward gamepad input"
var _pad := Pad.ABSENT
var move_handle: Node3D
var _grip := preload("res://scripts/interface_move.gd").new()
var _before_pick := {}
var _draft := Rect2()
var _too_small := false
var _first := Vector2.INF
var _last := Vector2.INF
var _tap := Vector2.INF
var _pressed_ms := 0
var _outside_ms := -1
var _settle_until := 0
var _settled := Vector2.INF
var _hover_ms := 0
var _scrolled := 0.0
var _wheel_blocked := {}
var _played_at := 0
const LEGEND_MS := 10000
var _legend_until := 0
var _last_frame := 0
var _output_frames := 0
var _warn := ""
var _copied := -1

# Like the other standalone tools, keep the library's footer off these popups.
func _place_device_status(_centre: Vector2) -> void: pass

func _ready() -> void:
	super._ready()
	set_scene_overlay(true)
	set_meta("menu_capture_tight", true)
	screen = Screen.new()
	screen.preferences.config_path = "user://pc_depth.cfg"
	fields.changed.connect(_setting)
	fields.previewed.connect(_setting.bind(false))
	get_parent().add_child.call_deferred(screen)

func begin(plugin: Object, recording: bool, library: Node = null) -> void:
	_library = library
	platform = plugin
	screen.preferences.load_preferences()
	var config: ConfigFile = get_parent().settings
	profile = clampi(int(config.get_value("pc","profile",0)),0,3)
	show_stats = bool(config.get_value("pc","show_stats",false))
	screen.matte_range = Vector2(clampf(float(config.get_value("pc","background",0)),0,45)*.01,
		1.0-clampf(float(config.get_value("pc","opacity",0)),0,45)*.01)
	active = not _library
	endpoint = {}
	data = {}
	if _closing == "discard":
		_closing = "recording" if recording else "scan"
		_panel("checking")
		return
	epoch = -1
	_warn = ""
	_closing = ""
	if active: _place()
	if recording: _error("recording")
	elif not preload("res://scripts/platform_methods.gd").supports(platform,"pc_command"): _error("unavailable")
	else: _command("scan")

func leave_setup() -> void:
	_library.pc_setup = null
	_library = null
	state = ""
	data = {}
	# A cancelled launch can still own the decoder surface. Wait for Android's
	# idle acknowledgement without capturing input or reopening the library.
	if epoch >= 0 and _closing.is_empty(): epoch = platform.pc_command("stop", "{}")
	if screen.desktop and epoch >= 0:
		_closing = "discard"
	else:
		if screen.desktop: screen.close()
		_closing = ""
		epoch = -1

func _process(_delta: float) -> void:
	if active or (not _library and _closing != "discard"): return
	var now := Time.get_ticks_msec()
	if now < _poll_due: return
	_poll_due = now + 180
	if state == "apps" and get_parent().has_method("pc_input_mode"): _input_help(get_parent().pc_input_mode())
	_poll(now)

func refresh() -> void:
	if _library and _library.pc_setup == self: _library.refresh()
	else: super.refresh()

func _place() -> void:
	if get_parent().has_method("_place_menu"):
		get_parent()._place_menu(self, true)
	else:
		var head: Variant = get_parent()._head_pose()
		if head != null: global_transform = head * Transform3D(Basis.IDENTITY, Vector3(0, -.05, -1.4))
	global_basis = global_basis.orthonormalized().scaled(Vector3.ONE * .84)

func _panel(next: String) -> void:
	if next != state: _hide_move_handle()
	screen.stats_label.hide()
	if _library and next in ["list","scanning","checking","error","manual","guide","forget","confirm","pin","apps"]:
		if active:
			dismiss()
			_clear_layout()
			active = false
			get_parent()._clear_vr_passthrough_input()
		state = next
		offset = 0
		_library.pc_setup = self
		_library.visible = true
		_library.refresh()
		return
	if not visible or state == "select": _place()
	state = next
	offset = 0
	screen.shade.visible = next in ["controls","keyboard"] and not screen.matte
	visible = true
	refresh()

func _command(op: String, args := {}) -> void:
	_pad = Pad.ABSENT
	_signature = ""
	_poll_due = 0
	epoch = platform.pc_command(op, JSON.stringify(args))
	if epoch < 0:
		if screen.desktop: screen.close()
		_closing = ""
		_error("unavailable")
	else: _panel("checking")

func _error(code: String) -> void:
	_warn = "Stop recording before using tools" if code == "recording" else str(ERRORS.get(code, ERRORS.stream))
	_panel("error")

func _release_all() -> void:
	_hide_move_handle()
	fields.reset()
	_pinch = ""
	_pinch_clicked = false
	if epoch >= 0 and platform: platform.pc_input(epoch,7,0,0,"")
	_buttons_down.clear()
	_last = Vector2.INF
	_tap = Vector2.INF
	_outside_ms = -1
	_settle_until = 0
	_hover_ms = 0
	_grip.cancel()
	if _first.is_finite(): screen.preview(_draft)
	_first = Vector2.INF
	_scrolled = 0
	screen.pointer(Vector2.INF)

func _stop(next: String) -> void:
	_release_all()
	if state == "style": get_parent().scenery_menu.dismiss()
	entry.cancel()
	_before_pick.clear()
	screen.hide()
	if screen.desktop is Screen.Layer: screen.desktop.hide()
	_sync_room()
	if epoch < 0:
		_finish()
		return
	_closing = next
	_command("stop")

func _finish() -> void:
	_hide_move_handle()
	_readouts.clear()
	dismiss()
	_clear_layout()
	active = false
	data = {}
	state = ""
	epoch = -1
	if _library:
		_library.pc_setup = null
		_library.refresh()
		_library = null
	get_parent()._clear_vr_passthrough_input()
	get_parent()._show_full_library()

func _probe(item: Dictionary) -> void:
	endpoint = {"ip":item.ip, "port":int(item.port)}
	_command("probe", endpoint)

func _launch(item: Dictionary) -> void:
	if get_parent()._has_open_media(): get_parent()._close_current_media(false)
	if get_parent().book and get_parent().book.active: get_parent()._close_book_quietly()
	if not screen.open(profile, get_parent()._head_pose()): _error("display"); return
	_scene_key = "window_" + str(get_parent().pc_window_scene()).sha256_text()
	_restore_window()
	playing_profile = profile
	info = Info.new()
	var args := endpoint.duplicate()
	args.merge({"app":int(item.id), "profile":profile, "resume":int(data.running) == int(item.id)})
	_command("start", args)

func _poll(now: int) -> void:
	if epoch < 0: return
	var result: Variant = JSON.parse_string(platform.pc_status())
	if not result is Dictionary: return
	var phase := str(result.get("state",""))
	if _closing == "discard":
		if phase in ["idle","error"]:
			screen.close()
			_closing = ""
			epoch = -1
		return
	if int(result.get("epoch",-1)) != epoch:
		if phase == "idle" and screen.desktop: _stop("stream")
		return
	if phase == "idle":
		screen.close()
		_sync_room()
		var next := _closing
		_closing = ""
		if next == "exit": _finish()
		elif next == "scan": _command("scan")
		else: _error(next)
		return
	if phase == "playing":
		if state == "checking":
			data = result
			_played_at = now
			_last_frame = now
			_output_frames = 0
			_live(true)
		_pad_status(int(result.get("gamepad",Pad.ABSENT)),now)
		var stats: Array = result.get("stats", [])
		if stats.size() < 5: return
		if int(stats[3]) != 0: _stop("stream"); return
		if info.sample(now,stats,platform): _refresh_info()
		if int(stats[1]) != _output_frames:
			_output_frames = int(stats[1])
			_last_frame = now
		if not screen.ready_for_input and now - _played_at > 8000: _stop("display"); return
		if int(stats[0]) > _output_frames + 5 and now - _last_frame > 2500:
			_release_all()
			_send(5)
			if now - _last_frame > 6000: _stop("display")
		return
	if phase in ["checking","stopping"] or state in ["manual","guide","forget"]: return
	var key := JSON.stringify(result)
	if key == _signature: return
	_signature = key
	data = result
	if phase == "error":
		_closing = ""
		screen.close()
		_sync_room()
		_error(str(data.error))
	elif phase in ["scanning","list","confirm","pin","apps"]:
		_panel(phase)

func _live(first_frame := false) -> void:
	if _library and _library.pc_setup == self:
		_library.pc_setup = null
		_library.dismiss()
		get_parent()._clear_vr_passthrough_input()
		active = true
	_readouts.clear()
	entry.cancel()
	_release_all()
	state = "live"
	dismiss()
	screen.shade.hide()
	screen.preview(Rect2())
	screen.statistics(show_stats,info.overlay,ui_font())
	_legend_until = -1 if first_frame else 0
	screen.legend(I18n.t("Preparing portrait") if screen.waiting_for_matte() else "",ui_font())

func _tick_legend(now: int) -> void:
	if _legend_until < 0 and screen.ready_for_input:
		_legend_until = 0
		var app := get_parent()
		if app.settings.get_value("pc","controls_seen",false): return
		screen.legend(I18n.t(_mouse_hint()) + "\n" + _window_hint(), ui_font())
		_legend_until = now + LEGEND_MS
		app.settings.set_value("pc","controls_seen",true)
		app.settings.save(app.settings_path)
	if _legend_until > 0 and now >= _legend_until:
		_legend_until = 0
		screen.legend("",ui_font())

func _mouse_hint() -> String:
	if _pad == Pad.REMOTE: return PAD_RETURN
	if _pad == Pad.WAITING: return PAD_WAIT
	return EYE_HINT if _input_mode=="eye" else HAND_HINT if _input_mode=="hand" else MOUSE_HINT

func _window_hint() -> String:
	if _input_mode != "controller": return I18n.t(PINCH_HINT if screen.cinema.is_empty() else "Pinch outside for menu")
	return I18n.t(WINDOW_HINT if screen.cinema.is_empty() else CINEMA_HINT)

func _input_help(mode: String) -> void:
	if _input_mode == mode: return
	_input_mode = mode
	if _legend_until > 0 and _pad != Pad.REMOTE: screen.legend(I18n.t(_mouse_hint()) + "\n" + _window_hint(),ui_font())
	if state in ["apps","controls","select"] or (state=="settings" and tab==0): refresh()

func _controls() -> void:
	_release_all()
	entry.cancel()
	_legend_until = 0
	screen.legend("", ui_font())
	_panel("controls")

func person_passthrough_active() -> bool:
	# Match the browser: the user's switch owns the room, not the first AI frame.
	return active and screen != null and screen.visible and screen.matte

func _matte_hint() -> String:
	return "Preparing portrait" if screen.waiting_for_matte() else MATTE_HINT

func _sync_room() -> void:
	var enabled := person_passthrough_active()
	if _room != enabled:
		_room = enabled
		passthrough_changed.emit()

func _mode(mode: int, matte := false, stay := false) -> void:
	if mode == 1 and screen.preferences.strength <= 0.0:
		screen.preferences.strength = screen.preferences.Strength.VIDEO_DEFAULT
	if (screen.layout != mode or screen.matte != matte) and not screen.set_mode(mode,matte):
		if not screen.set_mode(0): _stop("display"); return
		_sync_room()
		_warn = ERRORS.depth
		_controls()
		return
	_warn = ""
	_sync_room()
	# Ask for a fresh frame only once the decoder actually points at the new Surface.
	if not screen.depth or screen.switched: _send(5)
	if stay: refresh()
	else: _live()

func _pick() -> void:
	_release_all()
	_before_pick = {"layout":screen.layout, "matte":screen.matte, "cinema":screen.cinema.duplicate(),
		"pose":screen.global_transform, "width":screen.width}
	if (screen.layout != 0 or screen.matte) and not screen.set_mode(0): _stop("display"); return
	screen.cinema.clear()
	screen.apply_style({},false)
	_sync_room()
	screen.reset_pose(get_parent()._head_pose())
	_draft = Rect2()
	_too_small = false
	screen.preview(_draft)
	_panel("select")
	global_transform = screen.global_transform * Transform3D(Basis.IDENTITY, Vector3(0,-screen.size.y*.5-.13,.025))

func _finish_pick(apply: bool) -> void:
	if _before_pick.is_empty() or (apply and not Screen.Focus.valid(_draft)): return
	_release_all()
	screen.preview(Rect2())
	screen.crop = _draft if apply else Screen.FULL
	screen.cinema = _before_pick.cinema
	screen.global_transform = _before_pick.pose
	screen.width = _before_pick.width
	var previous: int = _before_pick.layout
	var matte: bool = _before_pick.matte
	_before_pick.clear()
	screen.resize()
	_mode(previous,matte)

func _restore_desktop() -> void:
	if screen.crop == Screen.FULL: return
	var previous: int = screen.layout
	# The depth surface bakes in its input crop. Recreate it for the full source.
	var matte: bool = screen.matte
	if (previous == 1 or matte) and not screen.set_mode(0): _stop("display"); return
	screen.crop = Screen.FULL
	screen.resize()
	_mode(previous,matte)

func tick(delta: float) -> void:
	var now := Time.get_ticks_msec()
	if now >= _poll_due:
		_poll_due = now + 180
		_poll(now)
	if not active: return
	if get_parent().has_method("pc_input_mode"): _input_help(get_parent().pc_input_mode())
	if state in ["live","controls","keyboard","settings","style","select"]:
		var was_switched: bool = screen.switched
		var waiting: bool = screen.waiting_for_matte()
		var issue: String = screen.present()
		if not was_switched and screen.switched: _send(5)
		if waiting and not screen.waiting_for_matte():
			if state == "live": screen.legend("",ui_font())
			elif state in ["settings","controls"]: refresh()
		_sync_room()
		if state == "live": _tick_legend(now)
		if issue == "depth":
			if state == "style": get_parent().scenery_menu.dismiss()
			_mode(0)
			if state == "live":
				_warn = ERRORS.depth
				_controls()
		elif not issue.is_empty(): _stop(issue)
	if not get_parent()._input_focused():
		_release_all()
		clear_pointer_visuals()
		return
	if _update_move_handle(): return
	if state == "style":
		if not get_parent().scenery_menu.visible: _controls()
		else:
			for hand in ["left_hand","right_hand"]: get_parent()._update_menu_pointer(hand)
		return
	if state == "select":
		_point(delta)
		for hand in ["left_hand","right_hand"]:
			var ray: Variant = get_parent()._ray(hand)
			if not _first.is_finite() and ray != null and not ray_hit(ray[0],ray[1]).is_empty():
				get_parent()._update_menu_pointer(hand)
			else: update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)
	elif visible:
		for hand in ["left_hand","right_hand"]: get_parent()._update_menu_pointer(hand)
	elif state == "live": _point(delta)

func _window_target() -> Dictionary:
	return {"kind":"detail","node":screen,"pose":screen.global_transform,
		"key":"pc","upright_facing":true,"face_center":Vector3.ZERO,"distance_limits":Screen.DISTANCE_LIMITS}

## Use the player's single white move handle. A foreground panel owns it exclusively,
## even if the PC image is physically closer to the viewer than the panel.
func _hide_move_handle() -> void:
	if _grip.capture.get("dot",false): _grip.cancel()
	if move_handle: move_handle.place(null,{},Vector3.ZERO,false)

func _handle_target() -> Node3D:
	var root := get_parent()
	if not root._eye_handle_offered(): return null
	if state == "live": return screen if screen.move_dot_point() != null else null
	var panel: Node3D = root.scenery_menu if state == "style" else self
	return panel if panel.is_visible_in_tree() and not panel.space_locked() else null

func _handle_ray(target: Node3D, hand: String) -> Variant:
	var root := get_parent()
	if not root._gripless(hand) or root.hand_lock.blocked(hand): return null
	var ray: Variant = root._ray(hand)
	if ray == null: return null
	# The generous hover radius must never take a real taskbar click or menu button.
	if target == screen:
		if screen.hit(ray).is_finite(): return null
	elif root._on_menu_button(target,ray): return null
	return ray

func _take_move_handle(hand: String) -> bool:
	if not move_handle or not move_handle.visible or move_handle.held or not _grip.capture.is_empty(): return false
	if _pinch != "" or not _buttons_down.is_empty() or _first.is_finite() or not fields.capture.is_empty(): return false
	var target: Node3D = move_handle.menu
	if not target or target != _handle_target(): return false
	var ray: Variant = _handle_ray(target,hand)
	var radius: float = move_handle.KEEP_DEGREES if move_handle.hovered(hand) else move_handle.HOVER_DEGREES
	if ray == null or move_handle.degrees_from(ray) > radius: return false
	var root := get_parent()
	var head: Variant = root._head_pose()
	if head == null: return true
	var item := _window_target() if target == screen else {"kind":"menu","node":target,
		"pose":target.global_transform,"key":root._menu_key(target)}
	var anchor := target.to_global(move_handle.local)
	if _grip.begin(hand,"trigger_click",_grip.ray_pose(ray[0],ray[1]),[item],anchor,head,target != screen and root.view_follow.enabled):
		_grip.capture["dot"] = true
		_pointer_hand = hand
		_last = Vector2.INF
		screen.pointer(Vector2.INF)
		if target != screen: target.clear_pointer_visuals()
	return true

func _update_move_handle() -> bool:
	if not move_handle: return false
	var root := get_parent()
	var target := _handle_target()
	var moving: bool = _grip.capture.get("dot",false)
	var head: Variant = root._head_pose()
	if not target or head == null or (not moving and not _grip.capture.is_empty()):
		_hide_move_handle()
		return moving
	var rays := {}
	if moving:
		var pose: Variant = root._ray_move_pose(_pointer_hand)
		if target != move_handle.menu or pose == null or not root._gripless(_pointer_hand) or root.hand_lock.blocked(_pointer_hand):
			_hide_move_handle()
			return true
		if root.pinch_reach.axis(_pointer_hand) == "depth":
			pose = _grip.capture.last_pose
			_grip.push(root.pinch_reach.pushed(_pointer_hand) * root.REACH_PANEL_GAIN)
		_grip.update(pose,head,root.view_follow)
		if target == screen: screen.set_distance(screen.window_distance(head),head)
		if _grip.capture.is_empty():
			_hide_move_handle()
			return true
	else:
		for hand in ["left_hand","right_hand"]: rays[hand] = _handle_ray(target,hand)
	move_handle.place(target,rays,head.origin,moving)
	return moving

func gamepad_forwarding() -> bool:
	return active and _pad in [Pad.WAITING,Pad.REMOTE]

func consumes_gamepad(event: InputEvent) -> bool:
	return gamepad_forwarding() and (event is InputEventJoypadButton or event is InputEventJoypadMotion)

func _send(kind: int, x := 0, y := 0, text := "") -> void:
	# A game may change input scheme on even one absolute mouse sample.
	# Keep explicit keyboard input, decoder recovery and controller handoff available.
	if kind in [0,1,2,6] and gamepad_forwarding(): return
	platform.pc_input(epoch, kind, x, y, text)

func _move(uv: Vector2) -> void:
	if not uv.is_finite() or state == "select" or _last == uv: return
	_last = uv
	var pos := Screen.Focus.map_point(uv, screen.crop)
	_send(0, roundi(pos.x*30000), roundi(pos.y*30000))

func _uv(hand: String) -> Vector2:
	if not get_parent()._input_focused(): return Vector2.INF
	return screen.hit(get_parent()._ray(hand), (_first.is_finite() or not _buttons_down.is_empty() or _pinch!="") and hand == _pointer_hand)

func _stable_point(uv: Vector2, now: int) -> Vector2:
	if not _last.is_finite(): return uv
	if _tap.is_finite():
		var ray: Variant = get_parent()._ray(_pointer_hand)
		var start: Vector3 = screen.global_transform * screen.position_at(_tap)
		var distance := start.distance_to(ray[0]) if ray != null else 1.0
		var slop := Browser.TAP_SLOP_METRES*maxf(1.0,distance)
		# A PC interprets even one MOVE between down and up as a potential drag.
		# Absorb squeeze travel, then require sustained motion away from the press.
		var travel: float = ((uv-_tap)*screen.size).length()
		if now-_pressed_ms < 85 and travel <= 2.5*slop: _settled = uv
		if travel <= slop or ((uv-_settled)*screen.size).length() <= slop:
			_outside_ms = -1
			return _tap
		if _outside_ms < 0: _outside_ms = now
		if now-_pressed_ms < DRAG_HOLD_MS or now-_outside_ms < DRAG_CONFIRM_MS: return _tap
		_tap = Vector2.INF
	elif _buttons_down.is_empty():
		if now < _settle_until: return _last
		var motion: Vector2 = (uv-_last)*screen.crop.size*Vector2(screen.pixels)
		if motion.length() < Browser.HOVER_DEADZONE_CSS: return _last
	return uv

func _pinch_button(button: int) -> void:
	_send(1,button,1)
	_send(1,button,0)
	_pinch_clicked = true

func _point(delta: float, now := Time.get_ticks_msec()) -> void:
	var root := get_parent()
	if not _grip.capture.is_empty():
		var pose: Variant = root._move_pose(_pointer_hand)
		if pose == null: _release_all(); return
		var stick: Vector2 = root._stick(root.right_controller if _pointer_hand == "right_hand" else root.left_controller)
		# Let a displaced stick return to centre before handing it back to the PC.
		if stick.length() >= .3: _wheel_blocked[_pointer_hand] = true
		else: _wheel_blocked.erase(_pointer_hand)
		_grip.adjust_distance(stick,delta)
		if _grip.capture.depth_ready and stick.is_finite() and absf(stick.x) > maxf(.2,absf(stick.y)):
			screen.grip_zoom(stick.x,delta)
		_grip.update(pose,root._head_pose(),null)
		screen.set_distance(screen.window_distance(root._head_pose()),root._head_pose())
		return
	if state == "live" and gamepad_forwarding(): return
	var uv := _uv(_pointer_hand)
	if not uv.is_finite() and _buttons_down.is_empty() and not _first.is_finite() and _pinch=="":
		var alternate := "left_hand" if _pointer_hand == "right_hand" else "right_hand"
		uv = _uv(alternate)
		if uv.is_finite():
			_pointer_hand = alternate
			_last = Vector2.INF
	if not uv.is_finite():
		if not _buttons_down.is_empty() or _first.is_finite() or _pinch!="": _release_all()
		screen.pointer(Vector2.INF)
		_last = Vector2.INF
		return
	if state == "select":
		screen.pointer(uv)
		if _first.is_finite(): screen.preview(Screen.Focus.selection(_first,uv,screen.size))
		return
	if screen.matte: return
	if _pinch_clicked: return
	uv = _stable_point(uv,now)
	if _pinch != "":
		if _tap.is_finite():
			if now-_pressed_ms >= RIGHT_HOLD_MS: _pinch_button(3)
			return
		# Confirm movement before pressing the left button at the original point.
		_pinch = ""
		_buttons_down["trigger_click"] = 1
		_send(1,1,1)
	_hover_ms = now
	_move(uv)
	if not _buttons_down.is_empty(): return
	var axis: Vector2 = root._stick(root.right_controller if _pointer_hand == "right_hand" else root.left_controller)
	if _wheel_blocked.has(_pointer_hand):
		if axis.length() >= .3: return
		_wheel_blocked.erase(_pointer_hand)
	if absf(axis.y) < .35: _scrolled = 0; return
	_scrolled += axis.y * delta * 12
	if absf(_scrolled) >= 1:
		_send(2, clampi(int(_scrolled),-5,5))
		_scrolled -= int(_scrolled)

func press_action(hand: String, action: String) -> void:
	if not get_parent()._input_focused(): return
	if action not in ["trigger_click","grip_click","ax_button","by_button","menu_button"]: return
	if _grip.capture.get("dot",false): return
	if action in ["by_button","menu_button"]: _back(); return
	if action == "trigger_click" and _take_move_handle(hand): return
	if state == "select":
		if _first.is_finite() or action != "trigger_click": return
		# The user can now move the selection bar in front of the picture.
		var ray: Variant = get_parent()._ray(hand)
		if ray != null and not ray_hit(ray[0],ray[1]).is_empty():
			get_parent()._update_menu_pointer(hand,true)
			return
		var hit := _uv(hand)
		if hit.is_finite():
			_pointer_hand = hand
			_first = hit
			screen.preview(Rect2())
		else: get_parent()._update_menu_pointer(hand,true)
		return
	if visible or state == "style":
		if action == "trigger_click": get_parent()._update_menu_pointer(hand, true)
		return
	if state != "live" or not _grip.capture.is_empty(): return
	if gamepad_forwarding() and action in ["trigger_click","ax_button"]:
		if action == "trigger_click" and not _uv(hand).is_finite(): _controls()
		return
	if _pinch != "":
		if hand != _pinch and action == "trigger_click": _controls()
		return
	if (not _buttons_down.is_empty() or _first.is_finite()) and hand != _pointer_hand: return
	var uv := _uv(hand)
	# A press uses the point already displayed before squeezing the trigger.
	var mouse_action := action in ["trigger_click","ax_button"]
	if mouse_action and hand == _pointer_hand and _last.is_finite() and Time.get_ticks_msec() - _hover_ms <= 80:
		if uv.is_finite() and ((uv-_last)*screen.size).length() < .06: uv = _last
	if not uv.is_finite():
		if action == "trigger_click": _controls()
		return
	_pointer_hand = hand
	if action == "grip_click" and screen.cinema.is_empty():
		_release_all()
		_wheel_blocked[hand] = true
		var pose: Variant = get_parent()._move_pose(hand)
		var head: Variant = get_parent()._head_pose()
		if pose != null and head != null:
			var anchor: Vector3 = screen.to_global(screen.position_at(uv))
			_grip.begin(hand,action,pose,[_window_target()],anchor,head)
	elif mouse_action:
		if screen.matte: _controls(); return
		if not _buttons_down.is_empty(): return
		_tap = uv
		_settled = uv
		_pressed_ms = Time.get_ticks_msec()
		_outside_ms = -1
		_settle_until = 0
		_scrolled = 0
		_move(uv)
		if action == "trigger_click" and get_parent().has_method("pc_input_mode") and get_parent().pc_input_mode(hand) != "controller":
			_pinch = hand
			_pinch_clicked = false
			return
		var button := 3 if action == "ax_button" else 1
		_buttons_down[action] = button
		_send(1, button, 1)

func release_action(hand: String, action: String) -> void:
	if _grip.capture.get("dot",false):
		if hand == _pointer_hand and action == "trigger_click":
			if move_handle.menu == screen and _grip.capture.moved: _save_window()
			_grip.cancel()
		return
	if action == "trigger_click" and state in ["style","settings"]:
		var ray: Variant = get_parent()._ray(hand)
		var owner: Object = get_parent().scenery_menu if state == "style" else fields
		var start: Vector3 = ray[0] if ray != null else Vector3.ZERO
		var direction: Vector3 = ray[1] if ray != null else Vector3.ZERO
		if state == "style": owner.release_pointer(hand,start,direction,ray != null)
		else: owner.release(hand,start,direction,ray != null)
		return
	if hand != _pointer_hand: return
	if action == "trigger_click" and _pinch == hand:
		if not _pinch_clicked and get_parent()._input_focused():
			_pinch_button(3 if Time.get_ticks_msec()-_pressed_ms >= RIGHT_HOLD_MS else 1)
		_pinch = ""
		_pinch_clicked = false
		_tap = Vector2.INF
		_settle_until = Time.get_ticks_msec()+CLICK_SETTLE_MS
		return
	if action == "grip_click" and not _grip.capture.is_empty():
		_grip.cancel()
		_save_window()
	if _buttons_down.has(action):
		# Never promote a release-frame jump to a drag. Only a confirmed
		# drag can deliver its final remote move before the button goes up.
		if _tap.is_finite(): _settle_until = Time.get_ticks_msec() + CLICK_SETTLE_MS
		else: _move(_uv(hand))
		_send(1, _buttons_down[action], 0)
		_buttons_down.erase(action)
		_tap = Vector2.INF
	if state == "select" and _first.is_finite() and action == "trigger_click":
		var selected := Screen.Focus.selection(_first, _uv(hand),screen.size)
		_first = Vector2.INF
		_too_small = not Screen.Focus.valid(selected) or selected.size.x < .06 or selected.size.y < .08
		if not _too_small: _draft = selected
		screen.preview(_draft)
		refresh()

func _back() -> void:
	if _library and _library.pc_setup == self and state not in ["manual","guide","forget","confirm","pin","apps"]:
		var menu := _library
		leave_setup()
		menu.refresh()
		return
	match state:
		"select": _finish_pick(false)
		"style": get_parent().scenery_menu.navigate_back()
		"live","keyboard","settings": _controls()
		"controls": _warn = ""; _live()
		"manual","guide","forget","confirm","pin","apps": _command("scan")
		_: _stop("exit")

func _row(id: int, title: String, x: float, y: float, w: float, chosen := false, enabled := true) -> void:
	_button(id, I18n.t(title), Vector2(x,y),Vector2(w,.086),enabled,"",chosen)

func _line(text: String, y: float, large := false) -> Label3D:
	var item := _label(text, Vector3(0,y,.005), 28 if large else 20)
	item.width = 1.3 / item.pixel_size
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return item

func _caption(value: String, xy: Vector2, font_size := 20, muted := false, parent: Node = self) -> Label3D:
	var label := _label(value, Vector3(xy.x,xy.y,.006), font_size, parent)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if muted: label.modulate = MUTED
	else: label.font = ui_bold_font()
	return label

func _tile(id: int, title: String, graphic: String, xy: Vector2, chosen := false, enabled := true) -> void:
	_button(id, I18n.t(title),xy,Vector2(.347,.156),enabled,graphic,chosen)
	var button: Dictionary = _buttons.back()
	button.caption_grown = true
	button.node.get_child(1).mesh.size = Vector2(.057,.057)
	button.node.get_child(1).position.y = .028

func _selection_bar() -> void:
	_set_backdrop(Vector2(1.64,.18))
	var ready := Screen.Focus.valid(_draft)
	var label := "Too small · drag again" if _too_small else "Drag to redraw · B/Y to cancel" if ready else "Hold the trigger and drag to select"
	if _input_mode != "controller" and not _too_small:
		label = "Drag again to redraw" if ready else "Pinch and drag to select"
	_icon("pick_region",Vector3(-.73,0,.004),.068,ACCENT)
	_caption(I18n.t(label),Vector2(-.659,0),21)
	_row(1,"Cancel",.246,0,.28)
	_row(69,"Apply selection",.594,0,.36,ready,ready)

func _pad_status(value: int, now: int) -> void:
	if value == _pad: return
	var previous := _pad
	_pad = value as Pad
	if gamepad_forwarding() and previous not in [Pad.WAITING,Pad.REMOTE]:
		gamepad_claimed.emit()
	if _pad == Pad.REMOTE and state in ["controls","live"]:
		_live()
		screen.legend(I18n.t(PAD_RETURN),ui_font())
		_legend_until = now + 3000
	elif previous == Pad.REMOTE and state == "live":
		_controls()
	elif state == "controls": refresh()

func _stream_panel() -> void:
	_set_backdrop(Vector2(1.22,.748))
	_icon("desktop",Vector3(-.528,.291,.005),.054,ACCENT)
	var title := str(data.get("name","PC")).left(22)
	var pad := _pad != Pad.ABSENT
	var label := _caption(title,Vector2(-.465,.314 if pad else .291),22 if pad else 24)
	var limit := .34 if pad else .57
	if label.get_aabb().size.x > limit: set_label_size(label,18)
	while label.text.length() > 4 and label.get_aabb().size.x > limit:
		label.text = label.text.left(label.text.length()-2) + "…"
	_caption(PROFILES[playing_profile],Vector2(-.465,.267) if pad else Vector2(.145,.291),17,true)
	if pad:
		var remote := _pad == Pad.REMOTE
		var caption := "Gamepad · PC" if remote else "Gamepad · Headset"
		_button(77,I18n.t(caption),Vector2(.062,.291),Vector2(.332,.084),true,"",remote)
		var button: Dictionary = _buttons.back()
		button.caption_grown = true
		var text: Label3D = button.node.get_child(0)
		set_label_size(text,18)
		if text.get_aabb().size.x > .235: set_label_size(text,15)
		text.position.x = .03
		_icon("gamepad",Vector3(-.123,0,.005),.053,button.foreground,button.node)
		_tips[77] = I18n.t(PAD_RETURN if remote else "Send gamepad input to PC")
	_glyph(76,"ambient_light",Vector2(.301,.291),.083,not screen.matte,I18n.t("Screen style"))
	_glyph(75,"settings",Vector2(.416,.291),.083,true,I18n.t("Settings"))
	_glyph(CLOSE,"close",Vector2(.531,.291),.083,true,I18n.t("Close"))
	_tile(68,"3D","depth",Vector2(-.37,.122),screen.layout==1)
	_tile(74,"AI passthrough","alpha",Vector2(0,.122),screen.matte)
	_tile(60,"Select region","pick_region",Vector2(.37,.122),screen.crop!=Screen.FULL)
	var cinema: bool = not get_parent()._cinema_browser_screen().is_empty()
	var space := .37 if cinema else .185
	_tile(66,"Keyboard","keyboard",Vector2(-space,-.054),false,not screen.matte)
	_tile(63,"Recenter","recenter",Vector2(.37-space,-.054))
	if cinema or not screen.cinema.is_empty():
		_tile(62,"Cinema screen","cinema_screen",Vector2(.37,-.054),not screen.cinema.is_empty())
	var hint := _warn if _warn else _matte_hint() if screen.matte and not gamepad_forwarding() else _mouse_hint()
	var tip := _line(I18n.t(hint),-.169)
	set_label_size(tip,19)
	if _warn: tip.modulate = ACCENT
	var pad_tip := PAD_ERROR if _pad == Pad.FAILED else ""
	var window_tip := _line(I18n.t(pad_tip) if pad_tip else _window_hint(),-.216)
	set_label_size(window_tip,17)
	window_tip.modulate = MUTED.lerp(window_tip.modulate,.45)
	_row(67,"Disconnect",-.297,-.302,.515)
	_row(1,"Continue",.297,-.302,.515,true)

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if state == "settings" and fields.press(hand,origin,direction,tracked): return true
	return super(hand,origin,direction,tracked)

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	super(hand,origin,direction,tracked)
	if state == "settings": fields.update(hand,origin,direction,tracked)

func _save(key: String, value: Variant) -> void:
	var app := get_parent()
	app.settings.set_value("pc",key,value)
	app.settings.save(app.settings_path)

func _restore_window() -> void:
	var app := get_parent()
	var value: Variant = app.settings.get_value("pc",_scene_key,{}) if _scene_key else {}
	screen.restore_window(value if value is Dictionary else {},app._head_pose())

func _save_window() -> void:
	if not _scene_key or not screen.cinema.is_empty(): return
	_save(_scene_key,{"width":screen.width,"distance":screen.window_distance(get_parent()._head_pose()),
		"curve":screen.window_curve})

func _projection_key(panel: Dictionary) -> String:
	return ("free_" if panel.free else "projection_")+_scene_key

func _project() -> void:
	var app := get_parent()
	var panel: Dictionary = app.pc_projection()
	if panel.is_empty(): return
	var saved: Variant = app.settings.get_value("pc",_projection_key(panel),{})
	screen.project(panel,saved if saved is Dictionary else {})

func _projection_fields() -> void:
	var panel: Dictionary = screen.cinema
	_caption(I18n.t("Cinema screen"),Vector2(-.552,.099))
	_button(97,I18n.t("Floating window"),Vector2(.347,.099),Vector2(.398,.07))
	_field("Screen size",{"key":"scale","value":panel.scale*100,"slider":true,"span":Vector3(10,100,1),
		"decimals":0,"unit":"%","reset_value":100},-.008)
	_field("Screen distance",{"key":"reach","value":panel.distance,"slider":true,
		"span":Vector3(.3,panel.reach,.05),"decimals":2,"unit":" m","reset_value":panel.reach},-.117)
	var limit: float = screen.projection_limit()
	if limit > 0.0:
		_field("Screen curve",{"key":"degrees","value":minf(panel.degrees,limit),"slider":true,
			"span":Vector3(0,limit,1),"unit":"°","decimals":0,"reset_value":minf(panel.arc,limit)},-.226)
	_caption(I18n.t("Saved for this scene"),Vector2(-.552,-.327),16,true)

func _window_fields() -> void:
	if not screen.cinema.is_empty():
		_projection_fields()
		return
	var distance: float = screen.window_distance(get_parent()._head_pose())
	for i in 2:
		var key := "width" if i==0 else "distance"
		var bounds: Vector2 = Screen.WIDTH_LIMITS if i==0 else Screen.DISTANCE_LIMITS
		_field("Window size" if i==0 else "Screen distance",{"key":key,"value":screen.width if i==0 else distance,
			"slider":true,"span":Vector3(bounds.x,bounds.y,.05),"decimals":2,"unit":" m","nudge_step":.05,
			"nudge_sides":true,"reset_value":2.2 if i==0 else 1.85},.075-i*.129)
	_field("Screen curve",{"key":"curve","value":screen.window_curve,"slider":true,
		"span":Vector3(0,Screen.Bend.MAX_DEGREES,1),"unit":"°","decimals":0,"ticks":Screen.Bend.TICKS,"reset_value":0},-.183)
	_caption(I18n.t("Saved for this scene"),Vector2(-.552,-.327),16,true)
	_button(96,I18n.t("Reset"),Vector2(.425,-.325),Vector2(.254,.068))

func _setting(key: String, value: Variant, commit := true) -> void:
	var p: RefCounted = screen.preferences
	match key:
		"scale","reach","degrees":
			var panel: Dictionary = screen.cinema
			if key=="scale": panel.scale = float(value)*.01
			elif key=="reach": panel.distance = float(value)
			else: panel.degrees = float(value)
			screen.resize()
			if commit:
				_save(_projection_key(panel),{"scale":panel.scale,"distance":panel.distance,"degrees":panel.degrees})
				if key=="scale": refresh()
		"curve":
			screen.window_curve = Screen.Bend.normalize_degrees(value)
			if commit: _save_window()
		"width","distance":
			if key == "width": screen.set_width(float(value))
			else: screen.set_distance(float(value),get_parent()._head_pose())
			if commit: _save_window()
		"show_stats":
			show_stats = bool(value)
			_save("show_stats",show_stats)
		"alpha_keep_background":
			if commit: get_parent()._on_setting_changed(key,bool(value))
		DepthBackend.KEY,DepthMotion.KEY,MatteBackend.KEY,MatteModel.KEY:
			if not commit or _model_setting(key) == value: return
			get_parent()._on_setting_changed(key,value)
			# The native effect snapshots the depth graph and matte runtime on creation.
			# Interpolation is read live. Keep the decoder, crop and stream running.
			if screen.depth and (key == DepthBackend.KEY or (screen.matte and key in [MatteBackend.KEY,MatteModel.KEY])):
				var mode: int = screen.layout
				var matte: bool = screen.matte
				if not screen.set_mode(0): _stop("display"); return
				_mode(mode,matte,true)
		"background","opacity":
			var span: Vector2 = screen.matte_range
			if key == "background": span.x = float(value)*.01
			else: span.y = 1.0-float(value)*.01
			screen.matte_range = span
			if screen.depth: screen.depth.material.set_shader_parameter("matte_range",span)
			if commit: _save(key,value)
		"strength","foreground","position","render_mode":
			if key == "strength": value = float(value)/100
			if commit:
				p.change(key,value)
				if key == "strength" and p.strength <= 0.0 and screen.layout == 1: _mode(0,screen.matte,true)
			else: p.set(key,value)

func _model_setting(key: String) -> String:
	var app := get_parent()
	match key:
		DepthBackend.KEY: return app._depth_backend() if app.has_method("_depth_backend") else DepthBackend.CPU
		MatteBackend.KEY: return app._matte_backend() if app.has_method("_matte_backend") else MatteBackend.GPU
		DepthMotion.KEY: return DepthMotion.load_value(app.settings) if app.get("settings") else DepthMotion.DEFAULT
		MatteModel.KEY: return MatteModel.load_value(app.settings) if app.get("settings") else MatteModel.LITE
	return ""

func _field(label: String, row: Dictionary, y: float) -> void:
	var caption := _caption(I18n.t(label),Vector2(-.552,y),19)
	if caption.get_aabb().size.x > .35: set_label_size(caption,16)
	fields.field(null,row,Vector2(.19,y),.72,.069)

func _effect_switch(current: bool) -> void:
	_caption(I18n.t(TABS[tab]),Vector2(-.118,.333),18)
	for i in 2:
		_button(94+i,I18n.t("Off" if i == 0 else "On"),Vector2(.184+.174*i,.333),Vector2(.158,.066),true,"",current == (i == 1))

func _settings() -> void:
	_set_backdrop(Vector2(1.22,.81))
	_glyph(1,"back",Vector2(-.529,.333),.083,true,I18n.t("Back"))
	_caption(I18n.t("Settings"),Vector2(-.45,.333),24)
	_glyph(CLOSE,"close",Vector2(.531,.333),.083,true,I18n.t("Close"))
	var x_tab := -.563
	for i in [0,4,1,2,3]:
		var width := .263 if i in [1,2] else .18
		_button(98 if i==4 else 90+i,I18n.t(TABS[i]),Vector2(x_tab+width*.5,.213),Vector2(width,.082),true,"",tab==i)
		x_tab += width+.015
	fields.begin("pc_%d" % tab)
	match tab:
		4: _window_fields()
		0:
			_caption(I18n.t("Next connection"),Vector2(-.55,.095))
			_caption("%d Mbps   ·   60 fps" % RATES[profile],Vector2(.185,.095),18,true)
			var order := [1,0,2,3]
			for j in 4:
				var i: int = order[j]
				_row(10+i,PROFILES[i],(j-1.5)*.284,-.007,.264,profile==i)
			_button(76,I18n.t("Screen style"),Vector2(0,-.126),Vector2(1.11,.08),not screen.matte,"ambient_light")
			set_label_size(_line(I18n.t(_matte_hint() if screen.matte else _mouse_hint()),-.252),18)
			var help := _line(_window_hint(),-.312)
			set_label_size(help,16)
			help.modulate = MUTED
		1:
			_effect_switch(screen.layout==1)
			var rows: Array = screen.preferences.rows()
			_field(DepthBackend.TITLE,DepthBackend.choice(_model_setting(DepthBackend.KEY)),.104)
			for i in 4: _field(["3D strength","3D convergence","3D foreground scale","3D rendering"][i],rows[i],.018-i*.086)
			var motion := DepthMotion.choice(_model_setting(DepthMotion.KEY))
			motion.compact = true
			_field(DepthMotion.TITLE,motion,-.326)
		2:
			_effect_switch(screen.matte)
			_field(MatteBackend.TITLE,MatteBackend.choice(_model_setting(MatteBackend.KEY)),.104)
			_field(MatteModel.TITLE,MatteModel.choice(_model_setting(MatteModel.KEY)),.018)
			for i in 2:
				var amount: float = screen.matte_range.x if i == 0 else 1.0-screen.matte_range.y
				_field("Remove background" if i==0 else "Strengthen subject",{"key":"background" if i==0 else "opacity",
					"value":roundf(amount*100),"slider":true,"span":Vector3(0,45,1),"unit":"%","decimals":0,"reset_value":0},-.068-i*.086)
			var app := get_parent()
			var keep: bool = app.has_method("_alpha_keep_background") and app._alpha_keep_background()
			var title := "Keep background during passthrough"
			_caption(I18n.t(title),Vector2(-.552,-.24),19)
			fields.field(null,{"key":"alpha_keep_background","value":keep,"switch":true,"choices":[],"hint":title},Vector2(.495,-.24),.111,.064)
			if screen.matte or not keep:
				_line(I18n.t(_matte_hint() if screen.matte else "Keep people and show your room behind them"),-.329).modulate = MUTED
		3:
			for col in 2:
				var x := -.551+.567*col
				_caption(I18n.t("PC stream" if col==0 else "Network"),Vector2(x,.113),19).modulate = ACCENT
				var rows: Array = Info.COLUMNS[col]
				for i in rows.size():
					var row: Array = rows[i]
					var y := .044-.071*i
					var title := _caption(I18n.t(row[0]),Vector2(x,y),16,true)
					title.modulate = MUTED.lerp(Color.WHITE,.27)
					var label := _caption("—",Vector2(x+.528,y),17)
					label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
					if row[1] == "link":
						label.position = Vector3(x,y-.061,.006)
						label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
					_readouts[row[1]] = label
			var caption := _caption(I18n.t(STATS_TITLE),Vector2(.393,-.335),18)
			caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			fields.field(null,{"key":"show_stats","switch":true,"choices":[],"value":show_stats,"hint":STATS_TITLE},Vector2(.495,-.335),.111,.064)
			_refresh_info()

func _refresh_info() -> void:
	if state == "live" and show_stats: screen.statistics(true,info.overlay,ui_font())
	for key in _readouts:
		var label: Label3D = _readouts[key]
		var value: String = info.values.get(key,"")
		label.text = value if value else "—"
		set_label_size(label,17)
		if label.get_aabb().size.x > (.52 if key=="link" else .335): set_label_size(label,14)

func _draw() -> void:
	if not active or not visible: return
	_readouts.clear()
	_clear_layout()
	if state == "select": _selection_bar(); return
	if state == "controls": _stream_panel(); return
	if state == "settings": _settings(); return
	_set_backdrop(Vector2(1.52,1.02))
	if state != "keyboard":
		Setup.new().draw(self,self)
		return
	_glyph(1,"back",Vector2(-.655,.414),.084,true,I18n.t("Back"))
	_caption(I18n.t("Keyboard"),Vector2(-.568,.414),28)
	_glyph(CLOSE,"close",Vector2(.655,.414),.084,true,I18n.t("Close"))
	for i in 4: _row(70+i,["Esc","Tab","Enter","System keyboard"][i],[-.48,-.24,0,.4][i],.235,[.21,.21,.21,.51][i])
	Layout.draw(self,500,540,true,shift,symbols,Vector2(-.16,.152))

func _key(code: int) -> void:
	_send(3,code,1)
	_send(3,code,0)

func _type(value: String) -> void:
	if state == "keyboard": _send(4,0,0,value.left(512))

func _clipboard_text() -> String:
	return DisplayServer.clipboard_get()

func _copy_site(url: String) -> void:
	DisplayServer.clipboard_set(url)

func _manual(key: String) -> void:
	var part := port if editing_port else ip
	if key == "⌫": part = part.left(maxi(0,part.length()-1))
	elif key == "": part = ""
	elif not (key == "." and editing_port): part += key
	if editing_port: port = part.left(5)
	else: ip = part.left(15)
	refresh()

func _activate(target: int) -> void:
	match target:
		CLOSE:
			if state in ["controls","keyboard","settings"]: _live()
			elif _closing.is_empty(): _stop("exit")
		1: _back()
		2: _command("scan")
		3: editing_port = false; _panel("manual")
		4: _copied = -1; _panel("guide")
		5,6: offset += -4 if target==5 else 4; refresh()
		7:
			if endpoint: _probe(endpoint)
			else: _panel("manual")
		20,21: editing_port = target==21; refresh()
		22:
			var parts := TextEntry.half_width(_clipboard_text()).strip_edges().split(":")
			if editing_port and parts.size()==1: port = parts[0].left(5)
			else:
				ip = parts[0].left(15)
				port = parts[1].left(5) if parts.size()==2 else ""
			refresh()
		23: _manual("")
		24:
			_probe({"ip":ip, "port":47989 if port.is_empty() else int(port) if port.is_valid_int() else 0})
		25: _command("forget" if state=="forget" else "pair", endpoint)
		60:
			# Same toggle as WebBrowserWindow.toggle_focus().
			if screen.crop == Screen.FULL: _pick()
			else: _restore_desktop()
		62:
			if screen.cinema.is_empty(): _project()
			else: _restore_window()
			_live()
		63: _restore_window(); _live()
		66:
			if not screen.matte: _panel("keyboard")
		67: _stop("scan")
		68: _mode(1-screen.layout,screen.matte)
		74: _mode(screen.layout,not screen.matte)
		75: tab = 0; _panel("settings")
		77:
			if state != "controls" or _pad == Pad.ABSENT: return
			if gamepad_forwarding():
				_send(8,0)
			else:
				_release_all()
				_pad_status(Pad.WAITING, Time.get_ticks_msec())
				_send(8,1)
			_poll_due = 0
		76:
			if screen.matte: return
			_release_all()
			dismiss()
			screen.shade.hide()
			state = "style"
			var app := get_parent()
			app.scenery.open()
			if app.scenery_menu.visible: app.scenery_menu.styles.enter(app.scenery_menu)
		90,91,92,93,98:
			fields.reset()
			tab = 4 if target==98 else target-90
			refresh()
		96: screen.restore_window({},get_parent()._head_pose()); _save_window(); refresh()
		97: _restore_window(); refresh()
		94,95:
			if tab == 1: _mode(target-94,screen.matte,true)
			elif tab == 2: _mode(screen.layout,target==95,true)
		69: _finish_pick(true)
		70,71,72: _key([27,9,13][target-70])
		73: entry.begin("pc","",512,Callable(),_type,Callable(),Callable(),true)
		501: shift = not shift; refresh()
		502: symbols = not symbols; refresh()
		503: _type(" ")
		504: _key(8)
		505: _type(_clipboard_text())
		_:
			if target in range(10,14): profile = target-10; _save("profile",profile); refresh()
			elif target in range(80,80+SITES.size()):
				_copied = target-80
				_copy_site(SITES[_copied][1])
				refresh()
			elif target in range(30,42): _manual("123456789.0⌫"[target-30])
			elif target in range(100,228):
				if state=="apps": _launch(data.apps[target-100])
				else: _probe(data.hosts[target-100])
			elif target in range(300,364):
				var item: Dictionary = data.hosts[target-300]
				endpoint = {"ip":item.ip,"port":int(item.port)}
				data = item
				_panel("forget")
			elif target in range(540,580):
				var index := target-540
				var value: String = (SYMBOLS if symbols else KEYS)[index/10][index%10]
				_type(value.to_upper() if shift else value)
