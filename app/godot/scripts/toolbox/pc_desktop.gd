extends "res://scripts/ray_menu.gd"
## LibraryMenu owns connection setup. Only a running desktop takes over VR input.
const Setup := preload("res://scripts/toolbox/pc_setup.gd")
const Screen := preload("res://scripts/toolbox/pc_screen.gd")
const Info := preload("res://scripts/toolbox/pc_stream_info.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
signal passthrough_changed
signal gamepad_claimed
const TABS := ["General","2D to 3D","AI passthrough","Info","Window"]
const MENU_PAGES := ["controls","settings"]
const HAND_LOCK := 79
const HandLockIndicator := preload("res://scripts/hand_lock_indicator.gd")
const PcKeyboard := preload("res://scripts/toolbox/pc_keyboard.gd")
const StickControls := preload("res://scripts/player_stick_controls.gd")
const KEY_DELAY_MS := 450
const KEY_REPEAT_MS := 160
static var SELECTED: Color:
	get: return UiTheme.color("selected")
var _scene_key := ""
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthFullSize := preload("res://scripts/depth_full_size.gd")
const DepthModel := preload("res://scripts/depth_model.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const MatteBackend := preload("res://scripts/matte_backend.gd")
const MatteModel := preload("res://scripts/matte_model.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const DEPTH_ROW := .074 # from one row of the 3D page to the next
const STATS_TITLE := "Show live stream info on screen"
# Moonlight defaults at 60 fps in profile ID order. DFHD is 10% of the way
# from 1440p to 4K by pixel count, giving 40 + (80 - 40) * 0.1 = 44 Mbps.
const RATES := [20,10,40,80,44]
const MATTE_HINT := "Turn off AI passthrough to control the PC"
const TextEntry := preload("res://scripts/system_text_input.gd")
const ChineseInput := preload("res://scripts/chinese_input.gd")
const DRAG_HOLD_MS := 160
const DRAG_CONFIRM_MS := 40
const CLICK_SETTLE_MS := 100
const DOUBLE_CLICK_MS := 467
const DOUBLE_CLICK_RADIUS_PX := 16.0
const RIGHT_HOLD_MS := 550
const EYE_HINT := "Look at the target · Pinch for left button · Hold for right button"
const HAND_HINT := "Point at the target · Pinch for left button · Hold for right button"
const PINCH_HINT := "Move: Drag white dot    Menu: Pinch outside"
const PROFILES := ["1080p", "720p", "2K", "4K", "DFHD", "540p", "360p"] # as Screen.RESOLUTIONS
const PROFILE_ORDER := [1,0,2,3,4]
const PS_PROFILES := {0:15, 1:10, 5:6, 6:2} # a PS5's, with the Mbps each starts from
const PS_RATES := [2,3,4,5,6,8,10,15,20,25,30,35,40,45,50]
const PS_QUALITY := [410,411,446,447] # the buttons of PS_PROFILES
const PS_FRAMES := {492:60, 493:30}
const Address := preload("res://scripts/toolbox/ps5_address.gd")
const PS_TYPING := 490 # 490 the digits of an IPv4 address, 491 all it takes for the others
const PS_LETTERS := "1234567890qwertyuiopasdfghjkl:zxcvbnm.-⌫"
const PS_KNOWN := 446 # 446..448 in the address form: the console at that address is one of these
const PS_OTHER := 449
const PICTURE_TAB := 6
const PICTURE_BUTTON := 73
const SBS_TAB := 5
const KEYS_TAB := 7
const KeyMap := preload("res://scripts/toolbox/ps5_key_map.gd")
const KEYS_BUTTON := 441
const SBS_BUTTON := 72
const PS_BUTTON := 430 # two keys of the PS5's controller, on the stream's menu
const TOUCHPAD_BUTTON := 431
var _before_sbs := {}
const Browser := preload("res://scripts/web_browser_panel.gd")
const MOUSE_HINT := "Left: Trigger    Right: A/X    ↑↓ Wheel    ←→ Arrow keys    Stick click: Space"
const AX_MOUSE_HINT := "Left: A/X    Right: Trigger    ↑↓ Wheel    ←→ Arrow keys    Stick click: Space"
const ARROWS_HINT := "Left: Trigger    Right: A/X    Stick: Arrow keys    Stick click: Space"
const AX_ARROWS_HINT := "Left: A/X    Right: Trigger    Stick: Arrow keys    Stick click: Space"
const WINDOW_HINT := "Move: Grip    Distance: Grip + stick ↑↓    Size: Grip + stick ←→"
const MENU_HINT := "Menu: B/Y or point below screen"
const SITES := [
	["Sunshine", "https://sunshine.lizardbyte.dev/"],
	["Nightfall Meteor", "https://nightfallvr.com/"],
	["Apollo", "https://github.com/ClassicOldSong/Apollo"],
	["Vibepollo", "https://nonary.github.io/Vibepollo/"],
]
const ERRORS := {
	"address":"Enter a private IPv4 address and port",
	"identity":"PC identity changed. Check the PC before pairing again.",
	"unpaired":"This PC has not authorized Thru3D.",
	"tls":"Secure connection failed. Please retry.",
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
	"asleep":"The PS5 is not responding",
	"quit":"Could not confirm the stream ended. Check the PC.",
	"stream":"Stream interrupted. Check the PC and network."
}
var active := false
var _library: Node
var platform: Object
var screen: MeshInstance3D
var entry := TextEntry.new(self)
var _ime_resume_delay := 0.0
var state := ""
var _scene_return := "controls"
var data := {}
var endpoint := {}
var epoch := -1
var profile := 0
var playing_profile := 0
var _playing_app := ""
var tab := 0
var fields := preload("res://scripts/choice_fields.gd").new(self)
var info := Info.new()
var show_stats := false
var picture := {"picture_quality":false, "picture_sharpness":0.5, "picture_denoise":0, "picture_upscale":0}
var _readouts := {}
var _room := false
var offset := 0
var ip := ""
var port := ""
var editing_port := false
var _poll_due := 0
var _signature := ""
var _closing := ""
var _buttons_down := {}
var _mouse_paused := false
var _mouse_left := "trigger_click"
var _stick_y := "wheel"
var _repeat_until := 0
var _devices_remote := false
var _mouse_owner := -1
var _physical_buttons := 0
var _motion_remainder := Vector2.ZERO
var _wheel_remainder := Vector2.ZERO
var _pointer_hand := "right_hand"
var _menu_hand := "right_hand" # the one that pressed something on a panel last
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
var hand_lock: RefCounted
var _hand_lock_ring: MeshInstance3D
var passthrough_window: RefCounted
var _grip := preload("res://scripts/interface_move.gd").new()
const Corners := preload("res://scripts/projection_corners.gd")
var _corners := Corners.new()
var _corner_drag := {}
## Per hand for the scene around the picture: whether it aims at the stream, and for how long its ray has said otherwise.
var _aiming := {}
const AIM_SETTLE := .3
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
var _stick_hand := ""
var _stick_key := 0
var _next_stick_ms := 0
var _played_at := 0
const LEGEND_MS := 10000
var _legend_until := 0
var _last_frame := 0
var _ps_refresh_at := 0
var _ps_stats_at := 0
var _output_frames := 0
var _warn := ""
var _copied := -1

# The crop strip belongs to the picture. Keep its drag area clear of menu controls.
func _place_device_status(centre: Vector2) -> void:
	if state in MENU_PAGES:
		super(centre)
	elif device_status:
		device_status.free()
		device_status = null

func _ready() -> void:
	super._ready()
	set_scene_overlay(true)
	set_meta("menu_capture_tight", true)
	screen = Screen.new()
	screen.preferences.config_path = "user://pc_depth.cfg"
	fields.changed.connect(_setting)
	fields.previewed.connect(_setting.bind(false))
	# Built after the start (main.gd _late) the desktop may be opened in this very frame.
	if get_parent().is_node_ready(): get_parent().add_child(screen)
	else: get_parent().add_child.call_deferred(screen)

var ps5 := false:
	set(value):
		ps5 = value
		ps_triggers.pc = not value
var row_keys := preload("res://scripts/toolbox/pc_row_keys.gd").new(_send)
var ps_fields := ["","",""]
# The last one is in no account ID, but in many PSN names: who types one has to be able to, and is told then.
const PS_KEYS := "1234567890qwertyuiopasdfghjkl+zxcvbnm/=-"
const PS_WRONG_ID := "That is not an account ID. Your online ID (PSN name) cannot be used here: sign in to PSN instead"
var ps_note := "" # what the pairing page has to say about the last press
var ps_upper := false
var ps_manual_id := false
var ps_letters := false # the address is typed with letters
var ps_focus := 0 # 0 address, 1 account, 2 link code, 3 which console is at the address
var ps_paired := [] # the paired consoles to choose from there, one address each
var _ps_linked := "" # open this address once its pairing is saved
var ps_login := ""
var _ps_login_used := false
var waking := false # the PS5 was in rest mode and has been asked to turn on
var failure := "" # why the error page is up
var ps_rate := 15
var ps_fps := 60
var ps_hevc := false
var ps_triggers := preload("res://scripts/toolbox/ps5_triggers.gd").new()
var ps_feedback := true
var ps_motion := preload("res://scripts/toolbox/ps5_motion.gd").new()
## The sensors inside the gamepad connected to the headset play instead of the right hand.
var ps_pad_motion := false
## Who plays. A PS5 ends the stream when a controller paired with it signs in, so the choice there is
## between watching, the VR controllers, and a gamepad connected to the headset. A computer has the
## mouse in place of the first, and sees either of the others as an Xbox gamepad.
enum Player { NONE, VR, PAD }
const PLAYERS := ["No controller","VR controllers","External gamepad"]
const PC_PLAYERS := ["Mouse","VR controllers","External gamepad"]
const VR_KEYS := "A ×   B ○   X □   Y △   ·   Grip L1/R1   ·   Trigger L2/R2   ·   Menu"
const PLAYER_BUTTON := 438 # 438..440
const LAYOUT_BUTTON := 442 # 442..444
const REST_BUTTON := 445
const PS_OWN_PAD := "Turning on a controller paired with the PS5 ends the stream"
# Watching, with the VR controllers moving the window, remains the default on every entry. So does the
# mouse on a computer.
var ps_player := Player.NONE
var ps_vr_remote: bool:
	get: return ps_player == Player.VR
## The three choices are there: always on a PS5, on a computer when the plugin takes VR controllers.
var players_offered: bool:
	get: return ps5 or _takes_vr
var _takes_vr := false
var _shakes := 0

## Where the choices about keys and vibration are kept: they differ between a PS5 and a computer.
func _play_section() -> String: return "ps5" if ps5 else "pc"

func begin(plugin: Object, recording: bool, library: Node = null, console := false) -> void:
	ps5 = console
	ps_player = Player.NONE
	ps_triggers.changes = 0
	ps_motion.centred = 0
	ps_manual_id = false
	ps_upper = false
	ps_login = ""
	ps_fields = ["","",""]
	ps_focus = 0
	_library = library
	# Share the editor watched by PICO's system-keyboard dismissal handler.
	if library: entry = library.system_text_input
	platform = plugin
	screen.preferences.load_preferences()
	var config: ConfigFile = get_parent().settings
	_mouse_left = "ax_button" if str(config.get_value("pc","mouse_left","trigger_click")) == "ax_button" else "trigger_click"
	_stick_y = "arrows" if str(config.get_value("pc","stick_y","wheel")) == "arrows" else "wheel"
	profile = int(config.get_value("pc","profile",0))
	if profile not in PROFILE_ORDER: profile = 0
	if ps5:
		_ps_linked = ""
		_ps_load_quality("")
		ps_hevc = bool(config.get_value("ps5","hevc",false))
	_takes_vr = PlatformMethods.supports(platform,"ps5_xr")
	_shakes = 0
	ps_feedback = bool(config.get_value(_play_section(),"trigger_feedback",true))
	# Off for everyone who has not asked for it: a game that aims by motion follows every move of the hand.
	var tilted := str(config.get_value("ps5","motion","off"))
	ps_motion.enabled = ps5 and tilted == "right"
	ps_pad_motion = ps5 and tilted == "pad"
	ps_triggers.layout = clampi(int(config.get_value(_play_section(),"face_layout",0)),0,ps_triggers.LAYOUTS.size()-1)
	ps_triggers.run = str(config.get_value(_play_section(),"run_key","off"))
	if ps_triggers.run not in ps_triggers.RUN_KEYS: ps_triggers.run = "off"
	show_stats = bool(config.get_value("pc","show_stats",false))
	picture.picture_quality = bool(config.get_value("pc","picture_quality",false))
	picture.picture_sharpness = clampf(float(config.get_value("pc","picture_sharpness",0.5)),0.0,2.0)
	picture.picture_denoise = clampi(int(config.get_value("pc","picture_denoise",0)),0,3)
	picture.picture_upscale = clampi(int(config.get_value("pc","picture_upscale",0)),0,2)
	_apply_picture()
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
	ps_login = ""
	ps_fields = ["","",""]
	DiagnosticLog.record("pc_ui", {"epoch":epoch,"action":"leave","page":state})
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
	placement_changed.emit()

# Scene, screen style, hall selection and scene settings all open the same menu.
# Yield the pointer and keep presenting frames until that menu (or its picker) closes.
func suspend_for_scene() -> void:
	if not active or not visible or state not in MENU_PAGES: return
	_scene_return = state
	_release_all()
	dismiss()
	screen.shade.hide()
	state = "scene"

func _close_scene() -> void:
	if state != "scene": return
	if _library and _library.visible: _library.dismiss()
	get_parent().scenery_menu.dismiss()

func sync_scene() -> void:
	if not active or not screen.visible or _scene_key.is_empty() or state == "select": return
	var key := "window_" + str(get_parent().pc_window_scene()).sha256_text()
	if key == _scene_key: return
	_scene_key = key
	_restore_window()
	if visible:
		_place()
		refresh()

func _panel(next: String) -> void:
	if ps5 and next in ["list","scanning"]:
		ps_fields = ["","",""]
	_route_devices(false)
	if state == "keyboard": _close_keyboard()
	if next != state: _hide_move_handle()
	screen.stats_label.hide()
	if _library and next in ["list","scanning","checking","error","manual","guide","forget","confirm","pin","apps"]:
		if active:
			_close_scene()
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
	screen.shade.visible = next in ["controls","quit_stream"] and not screen.matte
	visible = true
	refresh()

func _command(op: String, args := {}) -> void:
	_pad = Pad.ABSENT
	_signature = ""
	_poll_due = 0
	waking = false
	if ps5 and op != "stop": op = "ps5_" + op
	epoch = platform.pc_command(op, JSON.stringify(args))
	DiagnosticLog.record("pc_ui", {"epoch":epoch,"action":op,"from":state})
	if epoch < 0:
		if screen.desktop: screen.close()
		_closing = ""
		_error("unavailable")
	else: _panel("checking")

func _can_pair_again() -> bool:
	return state == "error" and not endpoint.is_empty() and data.get("error","") in ["identity","unpaired"]

func _error(code: String) -> void:
	DiagnosticLog.record("pc_ui", {"epoch":epoch,"action":"error","code":code if ERRORS.has(code) else "other"})
	_warn = "Stop recording before using tools" if code == "recording" else str(ERRORS.get(code, ERRORS.stream))
	failure = code
	waking = false
	_panel("error")

func _release_all() -> void:
	row_keys.clear()
	if players_offered: _release_controllers()
	screen.menu_shortcut.dismiss()
	_end_corner()
	_hide_move_handle()
	fields.reset()
	_pinch = ""
	_pinch_clicked = false
	if epoch >= 0 and platform: platform.pc_input(epoch,7,0,0,"")
	_buttons_down.clear()
	_physical_buttons = 0
	_motion_remainder = Vector2.ZERO
	_wheel_remainder = Vector2.ZERO
	_last = Vector2.INF
	_tap = Vector2.INF
	_outside_ms = -1
	_settle_until = 0
	_repeat_until = 0
	_hover_ms = 0
	_grip.cancel()
	if _first.is_finite(): screen.preview(_draft)
	_first = Vector2.INF
	_reset_stick()
	screen.pointer(Vector2.INF)

func _stop(next: String) -> void:
	_route_devices(false)
	_release_all()
	_close_scene()
	_close_keyboard()
	_before_pick.clear()
	_before_sbs.clear()
	screen.hide()
	screen.hide_layers()
	_sync_room()
	if epoch < 0:
		_finish()
		return
	_closing = next
	if next == "quit": _command("quit", {"epoch":epoch})
	elif next == "rest": _command("stop", {"rest":true})
	else: _command("stop")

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
	if ps5:
		ps_login = ""
		_ps_open_form(item.ip)
		_panel("confirm" if item.paired else "manual")
		return
	_command("probe", endpoint)

func bitrate(index: int) -> int:
	var rate: Variant = get_parent().settings.get_value("pc","bitrate_mbps_%d" % index,0)
	return rate if rate is int and rate >= Setup.RATE_SPAN.x and rate <= Setup.RATE_SPAN.y else RATES[index]

func _launch(item: Dictionary) -> void:
	_before_sbs.clear()
	_mouse_paused = false
	_mouse_owner = -1
	if not ps5: ps_player = Player.NONE
	if get_parent()._has_open_media(): get_parent()._close_current_media(false)
	if get_parent().book and get_parent().book.active: get_parent()._close_book_quietly()
	if not screen.open(profile, get_parent()._head_pose()): _error("display"); return
	_scene_key = "window_" + str(get_parent().pc_window_scene()).sha256_text()
	_restore_window()
	playing_profile = profile
	_playing_app = str(item.name)
	info = Info.new()
	var args := endpoint.duplicate()
	args.merge({"app":int(item.id), "profile":profile, "bitrate_mbps":ps_rate if ps5 else bitrate(profile),
		"resume":int(data.get("running",0)) == int(item.id)})
	if ps5:
		args.fps = ps_fps
		args.hevc = ps_hevc
		args.login = ps_login
		_ps_login_used = not ps_login.is_empty()
		ps_login = ""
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
		# Android keeps answering idle after the stream has ended. Its page is already up: drawing it
		# again on every poll closed the exit popup under the pointer and lost the reason shown.
		if state == "error": return
		screen.close()
		_sync_room()
		var next := _closing
		_closing = ""
		if next == "exit": _finish()
		elif next in ["scan","quit","rest"]: _command("scan")
		else: _error(next)
		return
	if phase == "playing":
		if state == "checking":
			data = result
			_played_at = now
			_last_frame = now
			_output_frames = 0
			_ps_refresh_at = now + 2500
			_ps_stats_at = now
			_live(true)
		_pad_status(int(result.get("gamepad",Pad.ABSENT)),now)
		_note_motors(int(result.get("gamepad_motors",-1)),int(result.get("gamepad_parts",-1)),int(result.get("console_vibration",1)))
		_pad_strengths = result.get("gamepad_strengths",[])
		# The chosen gamepad was switched on, or the headset menu was closed again.
		if players_offered and ps_player == Player.PAD and _pad == Pad.LOCAL and state in ["controls","live"] and get_parent()._input_focused():
			_claim_pad()
		if screen.layout == 1 and screen.full_size != _full_size() and _closing.is_empty():
			_mode(1,screen.matte,true)
		var stats: Array = result.get("stats", [])
		if stats.size() < 5: return
		if stats.size() > 21: _shakes = int(stats[21])
		if int(stats[3]) != 0 or (ps5 and _output_frames == 0 and now - _played_at > 16000):
			# Moonlight's own reason: -1 is an orderly end by the PC, anything else a fault.
			DiagnosticLog.record("pc_ui", {"epoch":epoch,"action":"stream_ended","code":int(stats[3])})
			_stop("asleep" if ps5 and _output_frames == 0 and data.get("silent",false) else "stream")
			return
		if info.sample(now,stats,platform):
			if ps5 and int(stats[5]) > 0 and int(stats[6]) > 0:
				info.overlay = "%d × %d    " % [stats[5],stats[6]] + info.overlay
			_refresh_info()
		if int(stats[1]) != _output_frames:
			_output_frames = int(stats[1])
			_last_frame = now
		if not screen.ready_for_input and now - _played_at > 8000: _stop("display"); return
		if ps5:
			_ps_watch_video(stats,now)
			return
		if int(stats[0]) > _output_frames + 5 and now - _last_frame > 2500:
			_release_all()
			_send(5)
			if now - _last_frame > 6000: _stop("display")
		return
	if phase == "waking":
		if state == "checking" and not waking and _closing.is_empty():
			waking = true
			DiagnosticLog.record("pc_ui", {"epoch":epoch,"action":"ps5_waking"})
			_panel("checking")
		return
	if phase in ["checking","stopping"] or state in ["manual","guide","forget","quit_apps"]: return
	var key := JSON.stringify(result)
	if key == _signature: return
	_signature = key
	data = result
	if phase == "error":
		var code := str(data.error)
		if _closing == "quit" and code not in ["identity","unpaired","busy"]: code = "quit"
		_closing = ""
		_ps_linked = ""
		screen.close()
		_sync_room()
		_error(code)
	elif ps5 and phase == "list" and _ps_linked:
		endpoint = {"ip":_ps_linked,"port":9302}
		_ps_open_form(_ps_linked)
		_ps_linked = ""
		_panel("confirm")
	elif ps5 and phase == "list" and state in ["confirm","pin"]:
		# Whether the console is on keeps coming in while one is chosen.
		if state == "confirm": refresh()
	elif phase in ["scanning","list","confirm","pin","apps"]:
		if phase != state and phase in ["confirm","pin","apps"]:
			DiagnosticLog.record("pc_ui", {"epoch":epoch,"action":"show","page":phase})
		_panel(phase)

func _ps_watch_video(stats: Array, now: int) -> void:
	var stalled := _output_frames > 0 and now - _last_frame >= 2500
	var refresh := stalled and now >= _ps_refresh_at
	if refresh:
		_ps_refresh_at = now + 2500
		_send(5)
	if refresh or now >= _ps_stats_at:
		_ps_stats_at = now + 5000
		DiagnosticLog.record("pc_ui",{"action":"ps5_video_recovery" if refresh else "ps5_video",
			"received":int(stats[0]),"output":_output_frames,"audio":int(stats[2]),"gap_ms":now-_last_frame,
			"player":ps_player,"vr_changes":ps_triggers.changes,"centred":ps_motion.centred if ps_motion.enabled else -1,
			# What the gamepad has (sensors 1, touchpad 2, light 4), whether its sensors play, the console's
			# vibration strength (1 strong, 2 medium, 3 weak, 0 off), and how often it was told to shake how
			# strongly: still, up to a quarter, a half, three quarters, below full, full.
			"gamepad":[_pad_parts,int(ps_pad_motion),_console_vibration]+_pad_strengths,
			# Sound frames restored from copies, lost, times the queue ran dry, dropped to catch up;
			# vibration messages, vibration packets.
			"sound":stats.slice(17,23).map(func(v): return int(v)),
			"packets":stats.slice(23,25).map(func(v): return int(v)), # of the picture, and those lost
			"codec":int(stats[8]) if stats.size()>8 else 0,"fps":int(stats[7]) if stats.size()>7 else 0,
			"width":int(stats[5]) if stats.size()>6 else 0,"height":int(stats[6]) if stats.size()>6 else 0})
	if stalled and now - _last_frame >= 9000:
		_stop("display")

func _live(first_frame := false) -> void:
	if _library and _library.pc_setup == self:
		_library.pc_setup = null
		_library.dismiss()
		get_parent()._clear_vr_passthrough_input()
		active = true
	_readouts.clear()
	_close_keyboard()
	_release_all()
	_aiming.clear()
	state = "live"
	_route_devices(get_parent()._input_focused())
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
		var source := "ps5" if ps5 else "pc"
		if app.settings.get_value(source,"controls_seen",false): return
		screen.legend(_stream_hint(),ui_font())
		_legend_until = now + LEGEND_MS
		app.settings.set_value(source,"controls_seen",true)
		app.settings.save(app.settings_path)
	if _legend_until > 0 and now >= _legend_until:
		_legend_until = 0
		screen.legend("",ui_font())

func _stream_hint() -> String:
	if ps5:
		var lines := [_window_hint()]
		if ps_vr_remote and _input_mode == "controller": lines = [_vr_keys()]
		if _pad == Pad.REMOTE: lines.append(I18n.t(PAD_RETURN))
		return "\n".join(lines)
	if ps_vr_remote: return _vr_keys()
	return I18n.t(_mouse_hint()) + "\n" + _window_hint()

## The VR controllers' keys in one line. An Xbox gamepad has the letters of the VR keys themselves, so
## only another layout needs them spelled out.
func _vr_keys() -> String:
	var line := I18n.t(VR_KEYS)
	var symbols := KeyMap.symbols_text(0)
	if ps5: return line.replace(symbols,KeyMap.symbols_text(ps_triggers.layout))
	var letters := KeyMap.symbols_text(ps_triggers.layout,true)+"   ·   " if ps_triggers.layout else ""
	return line.replace(symbols+"   ·   ",letters).replace("L1/R1","LB/RB").replace("L2/R2","LT/RT")

func _mouse_hint() -> String:
	if _pad == Pad.REMOTE: return PAD_RETURN
	if _pad == Pad.WAITING: return PAD_WAIT
	if _mouse_paused: return "Mouse input paused"
	# The mouse toggle still applies to relative external mice. XR rays have no unique desktop X.
	if screen.sbs: return "Full SBS" if screen.sbs == Screen.SBS.FULL else "Half-width SBS"
	if _input_mode == "eye": return EYE_HINT
	if _input_mode == "hand": return HAND_HINT
	if _stick_y == "arrows": return AX_ARROWS_HINT if _mouse_left == "ax_button" else ARROWS_HINT
	return AX_MOUSE_HINT if _mouse_left == "ax_button" else MOUSE_HINT

func _window_hint() -> String:
	if _input_mode != "controller": return I18n.t(PINCH_HINT if screen.cinema.is_empty() else "Pinch outside for menu")
	if screen.cinema.is_empty(): return I18n.t(WINDOW_HINT) + "    " + I18n.t(MENU_HINT)
	return "    ".join([I18n.t("Screen distance")+"  "+I18n.t("Grip + stick ↑ / ↓"),
		I18n.t("Screen size")+"  "+I18n.t("Grip + stick ← / →"),I18n.t(MENU_HINT)])

func _input_help(mode: String) -> void:
	if _input_mode == mode: return
	_input_mode = mode
	if _legend_until > 0 and _pad != Pad.REMOTE: screen.legend(_stream_hint(),ui_font())
	if state in ["apps","controls","select"] or (state=="settings" and tab==0): refresh()

func _controls(reason := "return", source := "") -> void:
	if state == "live":
		DiagnosticLog.record("pc_ui",{"epoch":epoch,"action":"controls","reason":reason,
			"input":source if source else _input_mode,"projected":not screen.cinema.is_empty(),"matte":screen.matte,
			"player":ps_player,"vr_changes":ps_triggers.changes,"shakes":_shakes})
	_release_all()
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

func _full_size() -> bool:
	var app := get_parent()
	if not app.get("settings"): return DepthFullSize.DEFAULT
	return DepthFullSize.load_enabled(app.settings,app.get("modern_gpu") == true)

func _mode(mode: int, matte := false, stay := false) -> void:
	if screen.sbs: return
	var full := _full_size()
	var change_size: bool = mode == 1 and screen.full_size != full
	screen.full_size = full
	if mode == 1 and screen.preferences.strength <= 0.0:
		screen.preferences.strength = screen.preferences.Strength.VIDEO_DEFAULT
	if (change_size or screen.layout != mode or screen.matte != matte) and not screen.set_mode(mode,matte):
		if not screen.set_mode(0): _stop("display"); return
		_sync_room()
		_warn = ERRORS.depth
		_controls("effect_start_failed")
		return
	_warn = ""
	_sync_room()
	# Ask for a fresh frame only once the decoder actually points at the new Surface.
	if not screen.depth or screen.switched: _send(5)
	if stay:
		if visible: refresh()
	else: _live()

func _set_sbs(format: int) -> void:
	if format == screen.sbs or format not in [Screen.SBS.OFF,Screen.SBS.FULL,Screen.SBS.HALF]: return
	_release_all()
	if format == Screen.SBS.OFF:
		var previous := _before_sbs
		_before_sbs = {}
		screen.crop = previous.get("crop",Screen.FULL)
		screen.set_sbs(format,false)
		_mode(previous.get("layout",0),previous.get("matte",false),true)
		return
	if not screen.sbs:
		_before_sbs = {"crop":screen.crop,"layout":screen.layout,"matte":screen.matte}
		# Release the AI producer before changing its baked-in source crop.
		if (screen.layout or screen.matte) and not screen.set_mode(0):
			_stop("display")
			return
		screen.crop = Screen.FULL
		_sync_room()
		if _before_sbs.layout or _before_sbs.matte: _send(5)
	screen.set_sbs(format,screen.swap_eyes)
	refresh()

func _pick() -> void:
	if screen.sbs: return
	_release_all()
	_before_pick = {"layout":screen.layout, "matte":screen.matte, "cinema":screen.cinema.duplicate(),
		"pose":screen.global_transform, "width":screen.width}
	if (screen.layout != 0 or screen.matte) and not screen.set_mode(0): _stop("display"); return
	screen.cinema.clear()
	screen.apply_style({},false)
	_sync_room()
	screen.reset_pose(get_parent()._head_pose())
	# Keep the previous desktop relative to the temporary picking screen. If the
	# viewer turns, both applying and cancelling should restore it in front of them.
	_before_pick.picker = screen.global_transform
	_draft = Rect2()
	_too_small = false
	screen.preview(_draft)
	_panel("select")
	align_selection_bar()

func align_selection_bar() -> void:
	global_transform = screen.global_transform * Transform3D(Basis.IDENTITY, Vector3(0,-screen.size.y*.5-.13,.025))

func _finish_pick(apply: bool) -> void:
	if _before_pick.is_empty() or (apply and not Screen.Focus.valid(_draft)): return
	_release_all()
	screen.preview(Rect2())
	screen.crop = _draft if apply else Screen.FULL
	screen.cinema = _before_pick.cinema
	if not screen.global_transform.is_equal_approx(_before_pick.picker):
		screen.global_transform = screen.global_transform * _before_pick.picker.affine_inverse() * _before_pick.pose
	else:
		screen.global_transform = _before_pick.pose
	screen.width = _before_pick.width
	var previous: int = _before_pick.layout
	var matte: bool = _before_pick.matte
	_before_pick.clear()
	screen.resize()
	_mode(previous,matte)
	# A pending scene load may have completed while the crop strip owned the picture.
	if _library and state == "live": sync_scene()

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
	_route_devices(state == "live" and get_parent()._input_focused())
	_follow_keys(now)
	if ps_vr_remote and _devices_remote:
		for i in 2:
			var hand: String = ["left_hand","right_hand"][i]
			ps_triggers.pointing[i] = screen.menu_shortcut.pointed(hand) != 0 or row_keys.holds(hand)
		ps_triggers.update(get_parent(),platform,epoch,now,1.0 if ps_feedback else 0.0)
		if ps5: ps_motion.update(platform,epoch,get_parent().right_controller.get_pose() if ps_triggers.playing[1] else null,
			ps_triggers.pointing[1],delta)
	elif _pad == Pad.REMOTE and ps_feedback and players_offered: ps_triggers.shake_gamepad(platform,epoch,now)
	if get_parent().has_method("pc_input_mode"): _input_help(get_parent().pc_input_mode())
	if state in ["live","controls","quit_stream","keyboard","settings","scene","select"]:
		var was_switched: bool = screen.switched
		var waiting: bool = screen.waiting_for_matte()
		screen.frames_arrived = _output_frames > 0
		var issue: String = screen.present()
		if screen.picture_changed_target or (not was_switched and screen.switched):
			screen.picture_changed_target = false
			_send(5)
		if waiting and not screen.waiting_for_matte():
			if state == "live": screen.legend("",ui_font())
			elif state in ["settings","controls"]: refresh()
		_sync_room()
		if state == "live": _tick_legend(now)
		if issue == "picture":
			picture.picture_quality = false
			_apply_picture()
			_warn = I18n.t("Picture quality mode") + " · " + I18n.t("Unavailable")
			_controls("picture_failed")
		elif issue == "depth":
			_close_scene()
			_mode(0)
			if state == "live":
				_warn = ERRORS.depth
				_controls("effect_failed")
		elif not issue.is_empty(): _stop(issue)
	if not get_parent()._input_focused():
		# Some system keyboards return XR focus without submitting or sending Back.
		# Allow queued text events to arrive before discarding an unconfirmed draft.
		if state == "keyboard" and entry.active("pc") and not entry.custom: _ime_resume_delay = .25
		if state == "keyboard" and ChineseInput.active():
			for hand in ["left_hand","right_hand"]: ChineseInput.popup.cancel_pointer(hand)
			if ChineseInput.popup.key_layout: ChineseInput.popup.key_layout.clear_modifiers(ChineseInput.popup)
		_release_all()
		clear_pointer_visuals()
		return
	if state == "keyboard":
		if ChineseInput.active():
			get_parent()._update_eye_move_handle()
			if ChineseInput.popup.key_layout: _point(delta,now)
		elif not entry.active("pc"): _live()
		elif _ime_resume_delay > 0:
			_ime_resume_delay -= delta
			if _ime_resume_delay <= 0: _live()
		return
	if passthrough_window and passthrough_window.drawing():
		_hide_move_handle()
		screen.menu_shortcut.dismiss()
		return
	if _update_move_handle(): return
	if state == "scene":
		var app := get_parent()
		if app._active_menu():
			for hand in ["left_hand","right_hand"]: app._update_menu_pointer(hand)
		elif app._cinema_interaction_owns():
			app._process_cinema_move_stick(app._stick(app.left_controller),app._stick(app.right_controller),delta)
		else: _panel(_scene_return)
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
	var panel: Node3D = root._active_menu() if state == "scene" else self
	return panel if panel and panel.is_visible_in_tree() and not panel.space_locked() else null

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
	if _pinch != "" or not _buttons_down.is_empty() or _first.is_finite() or not fields.capture.is_empty() or footer_captured(): return false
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
	if _grip.begin(hand,"trigger_click",_grip.ray_pose(ray[0],ray[1]),[item],anchor,head,root.view_follow.enabled):
		_reset_stick()
		screen.menu_shortcut.dismiss()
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

func _release_controllers() -> void:
	ps_triggers.reset(platform,epoch)
	ps_motion.reset(platform,epoch)

func _route_devices(remote: bool) -> void:
	if players_offered and not remote and _devices_remote: _release_controllers()
	if _devices_remote == remote: return
	_devices_remote = remote
	var app := get_parent()
	if remote and app.has_method("_release_external"):
		# A local binding held while entering the stream won't see its usual release.
		app._release_external()
		app.mouse_pointer.reset()
		app.xr_mouse.reset()
	if platform and epoch >= 0: platform.pc_input(epoch,9,int(remote),0,"")

func mouse_disconnected(device: int) -> void:
	if device != _mouse_owner: return
	if _physical_buttons: _release_all()
	_mouse_owner = -1

func external_mouse(data: Dictionary) -> void:
	# Both Android and PICO's OpenXR mouse use main's existing per-channel de-duplication.
	# The owner keeps an idle hand/head ray from pulling the PC cursor back on the next frame.
	if not _devices_remote or _mouse_paused or not _grip.capture.is_empty() or not _corner_drag.is_empty(): return
	if not _buttons_down.is_empty() or _pinch != "": return
	var device := int(data.get("device",-1))
	var kind := str(data.get("kind",""))
	# On PICO a drag can combine OpenXR buttons with Android motion (or vice versa).
	# Keep button ownership while allowing the other channel to supply its movement.
	if device != _mouse_owner and _physical_buttons and kind == "mouse": return
	var mask := int(data.get("buttons",0)) & 31
	if kind == "mouse" and data.get("action","") == "move": return
	if kind == "mouse" and mask == _physical_buttons: return
	if device != _mouse_owner and not _physical_buttons:
		_motion_remainder = Vector2.ZERO
		_wheel_remainder = Vector2.ZERO
		_mouse_owner = device
	_last = Vector2.INF
	_repeat_until = 0
	if kind == "mouse":
		# Android primary, secondary, middle, back, forward -> Moonlight button numbers.
		var buttons := [1,3,2,4,5]
		for i in buttons.size():
			if (_physical_buttons ^ mask) & (1 << i): _send(11,buttons[i],(mask >> i) & 1)
		_physical_buttons = mask
	elif kind == "mouse_motion":
		var motion := Vector2(float(data.get("dx",0)),float(data.get("dy",0)))
		if not motion.is_finite(): return
		_motion_remainder += motion.clampf(-32767,32767)
		var delta := Vector2i(_motion_remainder)
		_motion_remainder -= Vector2(delta)
		if delta != Vector2i.ZERO: _send(10,delta.x,delta.y)
	elif kind == "mouse_scroll":
		# Moonlight high-resolution scrolling uses 120 units per notch.
		var wheel := Vector2(float(data.get("vertical",0)),float(data.get("horizontal",0)))
		if not wheel.is_finite(): return
		_wheel_remainder += wheel.clampf(-10,10)*120
		var ticks := Vector2i(_wheel_remainder)
		_wheel_remainder -= Vector2(ticks)
		if ticks != Vector2i.ZERO: _send(12,ticks.x,ticks.y)

func _controller_blocked() -> bool:
	return _mouse_paused or ps_vr_remote or gamepad_forwarding()

func _mouse_blocked() -> bool:
	return ps5 or _controller_blocked() or screen.sbs != Screen.SBS.OFF

func _send(kind: int, x := 0, y := 0, text := "") -> void:
	# A game may change input scheme on even one absolute mouse sample.
	# Keep explicit keyboard input, decoder recovery and controller handoff available.
	if kind in [0,1,2,6] and _mouse_blocked(): return
	platform.pc_input(epoch, kind, x, y, text)

func _move(uv: Vector2) -> void:
	if not uv.is_finite() or state == "select" or _last == uv: return
	_repeat_until = 0
	_last = uv
	var pos := Screen.Focus.map_point(uv, screen.crop)
	_send(0, roundi(pos.x*30000), roundi(pos.y*30000))

func _uv(hand: String) -> Vector2:
	if not get_parent()._input_focused(): return Vector2.INF
	return screen.hit(get_parent()._ray(hand), (_first.is_finite() or not _buttons_down.is_empty() or _pinch!="") and hand == _pointer_hand)

# A small tremor stays at the exact first click coordinates. Limit the radius
# on both the visible crop and the PC. The host receives real down/up pairs.
func _near_click(uv: Vector2, now: int) -> bool:
	if _repeat_until == 0 or now > _repeat_until: return false
	var pixels: Vector2 = screen.crop.size * Vector2(screen.pixels)
	return ((uv - _last) * pixels).length() <= minf(DOUBLE_CLICK_RADIUS_PX, pixels.x * .008)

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
		_repeat_until = 0
	elif _buttons_down.is_empty():
		if now < _settle_until or _near_click(uv,now): return _last
		var motion: Vector2 = (uv-_last)*screen.crop.size*Vector2(screen.pixels)
		if motion.length() < Browser.HOVER_DEADZONE_CSS: return _last
	return uv

func _pinch_button(button: int) -> void:
	_send(1,button,1)
	_send(1,button,0)
	_pinch_clicked = true

func _end_corner() -> void:
	_corners.hide()
	if _corner_drag.is_empty(): return
	if not screen.cinema.is_empty() and _corner_drag.size != screen.cinema.scale: _save_projection()
	_corner_drag.clear()

func _corner_hit(ray: Array) -> Dictionary:
	if screen.cinema.is_empty() or screen.matte or not _buttons_down.is_empty() or _physical_buttons or _pinch != "": return {}
	return Corners.pick(screen.global_transform,screen.size,screen.shape,ray[0],ray[1])

## Whether the scene around the picture has the hands too: not under a page, nor while they play the game.
func leaves_scene() -> bool:
	return state == "live" and not visible and not ps_vr_remote

func _busy(hand: String) -> bool:
	return hand == _pointer_hand and (_pinch != "" or not _buttons_down.is_empty() or not _grip.capture.is_empty() or not _corner_drag.is_empty())

func _on_controls(hand: String, ray: Array) -> bool:
	return screen.menu_shortcut.pointed(hand) != 0 or not _corner_hit(ray).is_empty()

## Whether a press along this ray is the stream's, not that of a thing in the scene this far away.
func takes_ray(hand: String, ray: Array, distance: float) -> bool:
	if _busy(hand) or _on_controls(hand,ray): return true
	var uv: Vector2 = screen.hit(ray)
	return uv.is_finite() and ray[0].distance_to(screen.to_global(screen.position_at(uv))) < distance

## Whether this hand works the stream, so that it holds nothing of the scene's. A stick waved across
## the picture only passes over it: the ray has to stay on it, or off it, for a moment to change that.
## Eyes and head aim without the hand.
func aims(hand: String, delta: float) -> bool:
	var entry: Array = _aiming.get_or_add(hand,[true,0.0])
	if _busy(hand):
		entry[0] = true
		entry[1] = 0.0
		return true
	var root := get_parent()
	var ray: Variant = root._ray(hand)
	var on := false
	if ray != null and not root._head_rays.get(hand,false):
		on = _on_controls(hand,ray) or (not ps5 and not _controller_blocked() and screen.hit(ray).is_finite())
	entry[1] = 0.0 if on == entry[0] else entry[1] + delta
	if entry[1] >= AIM_SETTLE:
		entry[0] = on
		entry[1] = 0.0
	return entry[0]

func _show_corner(corner: int, ray: Array) -> void:
	var head: Variant = get_parent()._head_pose()
	_corners.show_corner(screen,screen.global_transform,screen.size,screen.shape,corner,
		head.origin if head is Transform3D else ray[0],ray)

func _point_corner() -> bool:
	var root := get_parent()
	if not _corner_drag.is_empty():
		var ray: Variant = root._ray(_pointer_hand)
		if ray == null or not screen.visible or screen.cinema.is_empty() or not ray[0].is_finite() or not ray[1].is_finite() or ray[1].length_squared() < .000001:
			_end_corner()
			return true
		var factor := Corners.scale_at(_corner_drag,ray)
		if not is_equal_approx(screen.cinema.scale,factor):
			screen.cinema.scale = factor
			screen.resize()
		_show_corner(_corner_drag.corner,ray)
		return true
	return false

# Only the PC key layout shares the desktop with controllers. The entire
# keyboard panel (including gaps) and its active drag take priority.
func _ray_past_keyboard(hand: String) -> Variant:
	var app := get_parent()
	if _input_mode != "controller" or app._gripless(hand) or (hand_lock and hand_lock.blocked(hand)): return null
	var popup := ChineseInput.popup
	if not popup.key_layout or popup.has_pointer_capture(): return null
	var ray: Variant = app._ray(hand)
	if ray == null or not popup.grab_hit(ray[0],ray[1]).is_empty(): return null
	return ray

func _press_shortcut(hand: String, ray: Variant) -> bool:
	if ray == null or not screen.menu_shortcut.visible: return false
	match screen.menu_shortcut.press_shortcut(hand,ray):
		Screen.MenuShortcut.MENU: _controls("screen_menu")
		Screen.MenuShortcut.KEYBOARD:
			if state == "keyboard": _live()
			else: _open_keyboard()
		var key:
			var keys := ROW_KEYS if ps5 else PC_ROW_KEYS
			if not keys.has(key): return false
			_hold_key(hand,keys[key],screen.menu_shortcut,key,ray)
	return true

## The bit of each key of the row, in the console's controller state and in the flags of Limelight.h.
const Row := Screen.MenuShortcut
const ROW_KEYS := {Row.LEFT:4,Row.RIGHT:5,Row.UP:6,Row.DOWN:7,Row.OPTIONS:12,Row.CREATE:13,Row.TOUCHPAD:14,Row.PS:15}
const PC_ROW_KEYS := {Row.UP:0,Row.DOWN:1,Row.LEFT:2,Row.RIGHT:3,Row.OPTIONS:4,Row.CREATE:5,Row.PS:10}
## The key a button stands for goes down, until this hand lets go of it.
func _hold_key(hand: String, key: int, menu: Node3D, target: int, ray: Variant) -> void:
	var place := _key_aim(menu,target,ray)
	row_keys.press(hand,key,menu,target,place[0] if place else Vector2(.5,.5))

## Where a ray meets a button's plane, 0..1 from its upper left corner and beyond that outside, and its size.
func _key_aim(menu: Node3D, target: int, ray: Variant) -> Array:
	if ray == null or not is_instance_valid(menu) or not menu.is_visible_in_tree(): return []
	for button in menu._buttons:
		if button.target != target: continue
		var point: Variant = menu.project_pointer(ray[0],ray[1],menu.control_plane(target))
		var face: Vector2 = button.node.mesh.size
		var at := Vector2(.5+point.x/face.x,.5-point.y/face.y) if point is Vector3 else Vector2.INF
		if menu == self:
			# The row under the picture grows with its distance, this panel does not. A hand shakes by the same
			# angle on both, so the size says how wide the button looks: what is a swipe does not depend on it.
			var head: Variant = get_parent()._head_pose()
			if head is Transform3D: face *= global_basis.get_scale().x/maxf(.2,button.node.global_position.distance_to(head.origin))
		return [at,face]
	return []

func _follow_keys(now: int) -> void:
	_show_console_keys()
	if row_keys.held.is_empty(): return
	row_keys.follow(func(hand, key): return _key_aim(key.menu,key.target,get_parent()._ray(hand)),now)
	if row_keys.held.values().any(func(key): return key.menu == screen.menu_shortcut): screen.menu_shortcut.keep(now)
	screen.menu_shortcut.show_finger(row_keys.finger)

## The keys around the Menu key under the picture.
func _key_row() -> Array:
	if ps5: return Row.PAD_CONSOLE if ps_player == Player.PAD else Row.CONSOLE
	return Row.COMPUTER if ps_vr_remote else []

func _point_menu(now: int, right: Variant, left: Variant) -> void:
	var button: Node3D = screen.menu_shortcut
	if right == null and left == null and not button.visible: return
	var head: Variant = get_parent()._head_pose()
	var edge: float = screen.lower_edge()
	var distance := screen.to_global(Vector3(0,edge,0)).distance_to(head.origin if head is Transform3D else Vector3.ZERO)
	distance = maxf(.2,distance)
	# At minimum cinema scale the two resize corners can reach past the centre.
	var small: bool = not screen.cinema.is_empty() and screen.size.x < .38 * distance
	var y := edge - (.11 if small else .055) * distance
	var bottom := -y + .055 * distance
	# On tiny screens the keyboard icon can extend past the right edge.
	if right != null and not screen.below_picture(right,bottom) and (not button.visible or button.ray_hit(right[0],right[1]).is_empty()): right = null
	if left != null and not screen.below_picture(left,bottom) and (not button.visible or button.ray_hit(left[0],left[1]).is_empty()): left = null
	button.sync(y,distance,right,left,now,not ps5 and not screen.matte,state=="keyboard",_key_row())

# Sample each hand once for the desktop, the cinema corners and the shortcut.
# A held click stays with its owner, even beyond the edge of the image.
func _screen_hover(now: int, pointing: bool) -> Vector2:
	var root := get_parent()
	var held := not _buttons_down.is_empty() or _first.is_finite() or _pinch != ""
	var outside: bool = state in ["live","keyboard"] and screen.visible and not held and not _physical_buttons
	var shortcut := outside and _input_mode == "controller"
	var corner := false
	var right: Variant
	var left: Variant
	var uv := Vector2.INF
	for hand in [_pointer_hand,"left_hand" if _pointer_hand=="right_hand" else "right_hand"]:
		if held and hand != _pointer_hand: break
		var ray: Variant = _ray_past_keyboard(hand) if state == "keyboard" and not held else root._ray(hand)
		if ray == null: continue
		var hit: Vector2 = screen.hit(ray,held)
		if hit.is_finite():
			if not pointing or uv.is_finite(): continue
			uv = hit
			if hand != _pointer_hand:
				_pointer_hand = hand
				_last = Vector2.INF
			continue
		if not outside: continue
		var resize := _corner_hit(ray) if state == "live" else {}
		if not resize.is_empty():
			if not corner: _show_corner(resize.corner,ray)
			corner = true
		elif shortcut and not root._gripless(hand) and not (hand_lock and hand_lock.blocked(hand)):
			if hand == "right_hand": right = ray
			else: left = ray
	if not corner: _corners.hide()
	if shortcut: _point_menu(now,right,left)
	elif screen.menu_shortcut.visible: screen.menu_shortcut.dismiss()
	return uv

func _point(delta: float, now := Time.get_ticks_msec()) -> void:
	var root := get_parent()
	if not _grip.capture.is_empty():
		var pose: Variant = root._move_pose(_pointer_hand)
		if pose == null: _release_all(); return
		var stick: Vector2 = root._stick(root.right_controller if _pointer_hand == "right_hand" else root.left_controller)
		var moved := _grip.adjust_distance(stick,delta)
		if _grip.capture.depth_ready and stick.is_finite() and absf(stick.x) > maxf(.2,absf(stick.y)):
			screen.grip_zoom(stick.x,delta)
		if _grip.capture.has("projection_distance"):
			# Projected screens retain the scene's anchor and orientation, even as
			# the gripping hand turns or the ray crosses the new picture edge.
			if moved:
				screen.cinema.distance = clampf(_grip.capture.projection_distance + _grip.capture.depth,.3,screen.cinema.reach)
				screen.resize()
			return
		_grip.update(pose,root._head_pose(),null)
		screen.set_distance(screen.window_distance(root._head_pose()),root._head_pose())
		return
	if _point_corner():
		_reset_stick()
		return
	# SBS still has a screen to aim at for keys, but no unique desktop mouse position.
	# Keep the same window, corners and bottom menu when the controller
	# belongs to the console. A PS5 has no desktop mouse to aim at.
	var pointing := state == "select" or (not ps5 and not _controller_blocked() and _mouse_owner == -1)
	var uv := _screen_hover(now,pointing)
	if not pointing:
		_reset_stick()
		return
	if not uv.is_finite():
		_reset_stick()
		if not _buttons_down.is_empty() or _first.is_finite() or _pinch!="": _release_all()
		screen.pointer(Vector2.INF)
		_last = Vector2.INF
		return
	if state == "select":
		screen.pointer(uv)
		if _first.is_finite(): screen.preview(Screen.Focus.selection(_first,uv,screen.size))
		return
	if screen.matte:
		_reset_stick()
		return
	if screen.sbs:
		_desktop_stick(delta,now)
		return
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
	_desktop_stick(delta,now)

func _reset_stick() -> void:
	_stick_hand = ""
	_stick_key = 0
	_scrolled = 0

# Send complete taps like the on-screen keyboard. Focus loss or a lost ray cannot leave a key down.
func _tap_key(vk: int) -> void:
	_repeat_until = 0
	_send(3,vk,1)
	_send(3,vk,0)

func _desktop_stick(delta: float, now: int) -> void:
	if ps5: return
	var app := get_parent()
	var axis: Vector2 = app._stick(app.right_controller if _pointer_hand == "right_hand" else app.left_controller)
	if not axis.is_finite() or (hand_lock and hand_lock.blocked(_pointer_hand)):
		_reset_stick()
		return
	# Arm only while pointing at the desktop with a centred stick. Grip, menus and drags disarm it.
	if axis.length() < .3:
		_reset_stick()
		_stick_hand = _pointer_hand
		return
	if _stick_hand != _pointer_hand:
		_reset_stick()
		return
	var vk := 0
	if StickControls.cardinal(axis.x,axis.y): vk = 0x25 if axis.x < 0 else 0x27
	elif _stick_y == "arrows" and StickControls.cardinal(axis.y,axis.x): vk = 0x26 if axis.y > 0 else 0x28
	if _stick_key and vk != _stick_key:
		_reset_stick()
		return
	if vk:
		if not _stick_key or now >= _next_stick_ms:
			_tap_key(vk)
			_next_stick_ms = now + (KEY_REPEAT_MS if _stick_key else KEY_DELAY_MS)
			_stick_key = vk
		return
	if _stick_y != "wheel" or screen.sbs or absf(axis.y) < .35 or absf(axis.x) >= absf(axis.y):
		_scrolled = 0
		return
	_scrolled += axis.y * delta * 12
	if absf(_scrolled) >= 1:
		_repeat_until = 0
		_send(2, clampi(int(_scrolled),-5,5))
		_scrolled -= int(_scrolled)

func _begin_grip(hand: String, uv: Vector2) -> void:
	var app := get_parent()
	var pose: Variant = app._move_pose(hand)
	var head: Variant = app._head_pose()
	if pose == null or head == null: return
	_release_all()
	_pointer_hand = hand
	var projected: bool = not screen.cinema.is_empty()
	var anchor: Vector3 = screen.global_position if projected else screen.to_global(screen.position_at(uv))
	var following: bool = screen.window_follow and screen.window_follow.enabled and not projected
	if not _grip.begin(hand,"grip_click",pose,[_window_target()],anchor,head,following): return
	if projected:
		var panel: Dictionary = screen.cinema
		_grip.capture.projection_distance = panel.distance
		_grip.capture.projection_scale = panel.scale
		_grip.capture.depth_limits = Vector2(.3,panel.reach) - Vector2.ONE * panel.distance

func press_action(hand: String, action: String) -> void:
	if not get_parent()._input_focused(): return
	if hand_lock and hand_lock.blocked(hand): return
	if action not in ["trigger_click","grip_click","ax_button","by_button","menu_button","primary_click"]: return
	if action == "primary_click" and state not in ["live","keyboard"]: return
	if passthrough_window and passthrough_window.drawing():
		get_parent()._pointer_window_draw("menu_button" if action == "by_button" else action,hand)
		return
	if _grip.capture.get("dot",false): return
	if ps_vr_remote and state == "live" and not get_parent()._gripless(hand):
		# While playing, both hands belong to the game. The left Menu and
		# the button under the picture remain available to open local controls.
		if action == "menu_button": _controls(action)
		# A shot that sweeps across the keys stays a shot.
		elif action == "trigger_click" and ps_triggers.last[int(hand == "right_hand")] == 0:
			_press_shortcut(hand,get_parent()._ray(hand))
		return
	if action in ["by_button","menu_button"]: _back(action); return
	if state == "keyboard":
		if not ChineseInput.active() or not _buttons_down.is_empty() or not _grip.capture.is_empty(): return
		var ray: Variant = _ray_past_keyboard(hand)
		if ray == null:
			get_parent()._press_keyboard(hand,action)
			return
		var hit: Vector2 = screen.hit(ray)
		if hit.is_finite(): _press_screen(hand,action,hit)
		elif action == "trigger_click": _press_shortcut(hand,ray)
		return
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
	if visible or state == "scene":
		if action == "trigger_click":
			if state == "scene" and not get_parent()._active_menu(): _panel(_scene_return)
			else: get_parent()._update_menu_pointer(hand, true)
		return
	if state != "live" or not _grip.capture.is_empty() or not _corner_drag.is_empty(): return
	if _pinch != "": return
	if (not _buttons_down.is_empty() or _first.is_finite()) and hand != _pointer_hand: return
	if action == "grip_click" and not screen.cinema.is_empty():
		_begin_grip(hand,Vector2(.5,.5))
		return
	var app := get_parent()
	var ray: Variant = app._ray(hand)
	if ray == null or not screen.visible: return
	var uv: Vector2 = screen.hit(ray)
	if not uv.is_finite():
		if action == "trigger_click":
			var hit := _corner_hit(ray)
			if not hit.is_empty():
				screen.menu_shortcut.dismiss()
				_corner_drag = Corners.begin(screen.global_transform,screen.size,hit.corner,ray,screen.cinema.scale,screen.shape,screen.cinema)
				if not _corner_drag.is_empty():
					_reset_stick()
					_pointer_hand = hand
					_last = Vector2.INF
					screen.pointer(Vector2.INF)
					_show_corner(hit.corner,ray)
				return
			if not app._gripless(hand) and _buttons_down.is_empty() and not _physical_buttons and _press_shortcut(hand,ray):
				return
		# Gripless pointers still open the menu anywhere outside.
		if action == "trigger_click" and app._gripless(hand):
			var source: String = app.pc_input_mode(hand)
			_controls("outside","head" if source == "controller" else source)
		return
	_press_screen(hand,action,uv)

func _press_screen(hand: String, action: String, uv: Vector2) -> void:
	var app := get_parent()
	if action == "grip_click":
		_begin_grip(hand,uv)
	elif action == "primary_click":
		if _controller_blocked() or screen.matte or not _buttons_down.is_empty() or _physical_buttons: return
		_reset_stick()
		_tap_key(0x20)
	elif action in ["trigger_click","ax_button"]:
		if _mouse_blocked() or screen.matte or not _buttons_down.is_empty() or _physical_buttons: return
		if screen.menu_shortcut.visible: screen.menu_shortcut.dismiss()
		var controller: bool = not app._gripless(hand)
		var left := action == (_mouse_left if controller else "trigger_click")
		_pressed_ms = Time.get_ticks_msec()
		if hand == _pointer_hand and _last.is_finite():
			# Use the displayed point before squeezing. On a repeat press,
			# let a deliberate move to another target win, even during settling.
			if _repeat_until != 0 and _pressed_ms <= _repeat_until:
				if controller and left and _near_click(uv,_pressed_ms): uv = _last
			elif _pressed_ms - _hover_ms <= 80 and ((uv-_last)*screen.size).length() < .06:
				uv = _last
		_pointer_hand = hand
		_mouse_owner = -1
		_tap = uv
		_settled = uv
		_outside_ms = -1
		_settle_until = 0
		_reset_stick()
		_move(uv)
		_repeat_until = _pressed_ms + DOUBLE_CLICK_MS if controller and left else 0
		if action == "trigger_click" and get_parent().has_method("pc_input_mode") and get_parent().pc_input_mode(hand) != "controller":
			_pinch = hand
			_pinch_clicked = false
			return
		var button := 1 if left else 3
		_buttons_down[action] = button
		_send(1, button, 1)

func release_action(hand: String, action: String) -> void:
	if action == "trigger_click" and row_keys.holds(hand):
		row_keys.release(hand)
		screen.menu_shortcut.show_finger(Vector2.INF)
	if hand_lock and (hand_lock.blocked(hand) or (action == "trigger_click" and hand_lock.release(hand))): return
	if state == "keyboard" and _buttons_down.is_empty() and _grip.capture.is_empty():
		if ChineseInput.active(): ChineseInput.popup.release_action(hand,action)
		return
	if passthrough_window and passthrough_window.drawing():
		if action == "trigger_click" and passthrough_window.draw_hand == hand: get_parent()._finish_window_draw(hand)
		return
	if not _corner_drag.is_empty():
		if hand == _pointer_hand and action == "trigger_click": _end_corner()
		return
	if _grip.capture.get("dot",false):
		if hand == _pointer_hand and action == "trigger_click":
			if move_handle.menu == screen and _grip.capture.moved: _save_window()
			_grip.cancel()
		return
	if action == "trigger_click" and (state in ["scene","apps"] or state in MENU_PAGES):
		var ray: Variant = get_parent()._ray(hand)
		var start: Vector3 = ray[0] if ray != null else Vector3.ZERO
		var direction: Vector3 = ray[1] if ray != null else Vector3.ZERO
		if state == "scene":
			var panel: Node = get_parent()._active_menu()
			if panel: panel.release_pointer(hand,start,direction,ray != null)
		else:
			_release_footer(hand,start,direction,ray != null)
			if state in ["settings","apps"]: fields.release(hand,start,direction,ray != null)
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
		if _grip.capture.has("projection_distance"):
			if _grip.capture.projection_distance != screen.cinema.distance or _grip.capture.projection_scale != screen.cinema.scale:
				_save_projection()
		else: _save_window()
		_grip.cancel()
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

func _back(reason := "back") -> void:
	if ps5 and state == "manual":
		ps_note = ""
		if ps_focus == 3:
			ps_focus = 0
			refresh()
			return
		if ps_focus == 2 or ps_manual_id:
			ps_manual_id = false
			ps_focus = 1
			refresh()
			return
		if ps_focus == 1 and not endpoint.has("ip"):
			ps_focus = 0
			refresh()
			return
	if ps5 and state == "pin":
		ps_login = ""
		_panel("confirm")
		return
	if ps5 and state == "forget":
		_panel("confirm")
		return
	if ps5 and epoch >= 0 and state in ["manual","confirm","error"]:
		ps_fields = ["","",""]
		_command("scan")
		return
	if state == "quit_apps":
		state = "apps"
		refresh()
		return
	if _library and _library.pc_setup == self and state not in ["manual","guide","forget","confirm","pin","apps"]:
		var menu := _library
		leave_setup()
		menu.refresh()
		return
	match state:
		"select": _finish_pick(false)
		"scene":
			var panel: Node = get_parent()._active_menu()
			if panel:
				if not panel.navigate_back(): panel.dismiss()
			elif get_parent()._cinema_interaction_owns(): get_parent()._cinema_request_interaction("watch")
		"keyboard":
			if ChineseInput.active(): ChineseInput.popup.navigate_back()
			else: _live()
		"live","settings","quit_stream": _controls(reason)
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

func _tile(id: int, title: String, graphic: String, xy: Vector2, chosen := false, enabled := true, width := .347) -> void:
	_button(id, I18n.t(title),xy,Vector2(width,.156),enabled,graphic,chosen)
	var button: Dictionary = _buttons.back()
	button.caption_grown = true
	var caption: Label3D = button.node.get_child(0)
	if caption.get_aabb().size.x > width - .015: set_label_size(caption,17)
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
	DiagnosticLog.record("pc_ui",{"action":"%s_pad" % _play_section(),"pad":_pad,"player":ps_player})
	if gamepad_forwarding() and previous not in [Pad.WAITING,Pad.REMOTE]:
		gamepad_claimed.emit()
	if _pad == Pad.REMOTE and state in ["controls","live"]:
		_live()
		screen.legend(I18n.t(PAD_RETURN),ui_font())
		_legend_until = now + 3000
	elif previous == Pad.REMOTE and state == "live":
		# Held L3 + R3 hands the gamepad back. A lost one, or one released for the headset's own
		# menu, stays chosen and takes over again.
		if players_offered and _pad == Pad.LOCAL and get_parent()._input_focused(): ps_player = Player.NONE
		_controls("gamepad_return")
	elif state == "controls": refresh()

## How many motors Android reaches in the gamepad that plays, -1 while none does.
var _pad_motors := -1
## What else it has, as Ps5Pad.kt counts it, and how strong the console wants vibration.
const PAD_SENSORS := 1
var _pad_parts := -1
var _console_vibration := 1
var _pad_strengths := []
func _note_motors(count: int, parts := -1, strength := 1) -> void:
	if count == _pad_motors and parts == _pad_parts and strength == _console_vibration: return
	_pad_motors = count
	_pad_parts = parts
	_console_vibration = strength
	if count >= 0: DiagnosticLog.record("pc_ui",{"action":"%s_pad_motors" % _play_section(),"motors":count,"parts":parts,"strength":strength})
	if state == "settings" and tab == 0: refresh()

func _vibration_note() -> String:
	if ps_player == Player.PAD:
		if _pad_motors == 0: return "This gamepad does not vibrate when connected to this headset."
		if ps5 and _console_vibration == 0: return "Vibration is turned off in the PS5's settings."
		return "The game's vibration is played on the gamepad."
	return "The game's vibration is played on both VR controllers."

func _motion_note() -> String:
	if ps_pad_motion and ps_player == Player.PAD and _pad_parts >= 0 and not _pad_parts & PAD_SENSORS:
		return I18n.t("This headset cannot read the gamepad's motion sensors.")
	return I18n.t("For games you play by tilting or shaking the controller.")+"\n"+I18n.t(
		"Uses the motion sensors in the connected gamepad." if ps_pad_motion else
		"How you hold it when you return to the game counts as level. Open and close the menu to recenter.")

func set_hand_lock_progress(value: float) -> void:
	if not is_instance_valid(_hand_lock_ring): return
	_hand_lock_ring.visible = value > 0
	_hand_lock_ring.material_override.set_shader_parameter("progress", value)

func hand_lock_changed(resume: bool) -> void:
	if state != "controls": return
	if resume: _live()
	else: refresh()

func cancel_pointer(hand: String) -> void:
	super(hand)
	if fields.capture.get("item",{}).get("key") == Setup.BITRATE: fields.cancel(hand)
	# Don't interrupt a physical mouse or the other controller when a hand is blocked.
	if hand == _pointer_hand and (_pinch != "" or not _buttons_down.is_empty() or not _corner_drag.is_empty() \
			or not _grip.capture.is_empty() or _first.is_finite()):
		_release_all()

func _stream_panel() -> void:
	# A computer's page has a line of its own for who plays. On a PS5 it fits beside "Continue".
	var up := .057 if players_offered and not ps5 else 0.0
	_set_backdrop(Vector2(1.22,.748+2*up))
	_icon("desktop",Vector3(-.528,.291+up,.005),.054,ACCENT)
	var title := str(data.get("name","PC")).left(22)
	var pad := _pad != Pad.ABSENT and not players_offered
	var label := _caption(title,Vector2(-.465,.314 if pad else .291+up),22 if pad else 24)
	var limit := .20 if pad else .46
	if label.get_aabb().size.x > limit: set_label_size(label,18)
	while label.text.length() > 4 and label.get_aabb().size.x > limit:
		label.text = label.text.left(label.text.length()-2) + "…"
	_caption(PROFILES[playing_profile],Vector2(-.465,.267) if pad else Vector2(.03,.291+up),17,true)
	if pad:
		var remote := _pad == Pad.REMOTE
		var caption := "Gamepad · PC" if remote else "Gamepad · Headset"
		_button(77,I18n.t(caption),Vector2(-.076,.291),Vector2(.332,.084),true,"",remote)
		var button: Dictionary = _buttons.back()
		button.caption_grown = true
		var text: Label3D = button.node.get_child(0)
		set_label_size(text,18)
		if text.get_aabb().size.x > .235: set_label_size(text,15)
		text.position.x = .03
		_icon("gamepad",Vector3(-.123,0,.005),.053,button.foreground,button.node)
		_tips[77] = I18n.t(PAD_RETURN if remote else "Send gamepad input to PC")
	var locked: bool = hand_lock != null and hand_lock.effective()
	_glyph(HAND_LOCK,"hand_locked" if locked else "hand_unlocked",Vector2(.151,.291+up),.083,true,
		I18n.t("Unlock hand gestures" if locked else "Lock hand gestures"))
	_buttons.back().foreground = UiTheme.color("active_ink") if locked else MUTED
	_hand_lock_ring = HandLockIndicator.make_ring(_buttons.back().node,.09)
	_hand_lock_ring.material_override.render_priority = HandLockIndicator.PRIORITY
	_hand_lock_ring.set_meta("menu_eye_buffer",true)
	_hand_lock_ring.visible = false
	# The desktop preview builds the panel without a decoder. Only Android
	# exposes the picture producer on a live connection.
	if OS.has_feature("android") or not screen.desktop:
		_glyph(PICTURE_BUTTON,"adjust",Vector2(.246,.291+up),.083,true,I18n.t("Picture quality mode"))
		if picture.picture_quality: _buttons.back().foreground = UiTheme.color("active_ink")
	_glyph(76,"ambient_light",Vector2(.341,.291+up),.083,not screen.matte,I18n.t("Screen style"))
	_glyph(75,"settings",Vector2(.436,.291+up),.083,true,I18n.t("Settings"))
	_glyph(CLOSE,"close",Vector2(.531,.291+up),.083,true,I18n.t("Close"))
	var packed: bool = screen.sbs != Screen.SBS.OFF
	var pitch := 1.11 / 4
	_tile(68,"2D to 3D","depth",Vector2(-1.5*pitch,.122+up),screen.layout==1,not packed,pitch-.023)
	_tile(SBS_BUTTON,"SBS 3D","stereo",Vector2(-.5*pitch,.122+up),packed,true,pitch-.023)
	_tile(74,"AI passthrough","alpha",Vector2(.5*pitch,.122+up),screen.matte,not packed,pitch-.023)
	_tile(60,"Select region","pick_region",Vector2(1.5*pitch,.122+up),screen.crop!=Screen.FULL,not packed,pitch-.023)
	var cinema: bool = not get_parent()._cinema_browser_screen().is_empty() or not screen.cinema.is_empty()
	var step := 1.11 / (3 + int(cinema) + int(ps5))
	var x := -.555 + step * .5
	var w := step - .023
	if ps5:
		_console_keys(Vector2(x,-.054),step,w)
	else:
		_tile(78,"Resume mouse" if _mouse_paused else "Pause mouse","mouse",Vector2(x,-.054+up),_mouse_paused,not ps_vr_remote,w)
		_tile(66,"Keyboard","keyboard",Vector2(x+step,-.054+up),false,not screen.matte,w)
	_tile(63,"Recenter","recenter",Vector2(x+2*step,-.054+up),false,true,w)
	if cinema:
		_tile(62,"Cinema screen","cinema_screen",Vector2(x+3*step,-.054+up),not screen.cinema.is_empty(),true,w)
	if ps5: _tile(REST_BUTTON,"Rest mode","night",Vector2(x+(4 if cinema else 3)*step,-.054+up),false,true,w)
	var hint := _warn if _warn else _matte_hint() if screen.matte and not gamepad_forwarding() else _mouse_hint()
	var second := _window_hint()
	if ps5 or ps_player != Player.NONE:
		var state_hint := _player_hint()
		if not _warn: hint = state_hint[0]
		second = I18n.t(state_hint[1]) if state_hint[1] else ""
	if ps_vr_remote and not _warn:
		# The map says more than a line of key names could.
		_row(KEYS_BUTTON,"Controller map",-.39,-.19-up,.33)
		_buttons.back().node.mesh.size.y = .07
		var note := I18n.t(PS_OWN_PAD) if ps5 else _vr_keys()
		var note_size := 17
		while note_size > 12 and text_width(note,note_size) > .77: note_size -= 1
		_caption(note,Vector2(-.205,-.19-up),note_size,true)
		hint = ""
		second = ""
	var tip := _line(I18n.t(hint) if hint else "",-.169-up)
	set_label_size(tip,19)
	if _warn: tip.modulate = ACCENT
	var pad_tip := PAD_ERROR if _pad == Pad.FAILED else ""
	var window_tip := _line(I18n.t(pad_tip) if pad_tip and not players_offered else second,-.216-up)
	set_label_size(window_tip,17)
	window_tip.modulate = MUTED.lerp(window_tip.modulate,.45)
	if ps5:
		_row(67,"Disconnect",-.438,-.302,.234)
		_player_tray(-.302,.203,PLAYERS)
		_row(1,"Continue",.438,-.302,.234,true)
		return
	if players_offered: _player_tray(-.138,.37,PC_PLAYERS,["mouse","vr_controller","gamepad"])
	_row(67,"Disconnect",-.387,-.302-up,.336)
	_tips[67] = I18n.t("Keep the session on the PC to resume later")
	_row(70,"Disconnect & end stream",.025,-.302-up,.442)
	_row(1,"Continue",.412,-.302-up,.286,true)

## The PS key and the touchpad look like the tiles beside them. The touchpad has a mark for each side: the
## one that a pull of the trigger presses is lit. A key that is down looks like a tile that is on.
var _key_tiles := {}
func _console_keys(at: Vector2, step: float, width: float) -> void:
	_key_tiles = {"shown":[]}
	var long := I18n.t("Keep the trigger held for a long press.")
	for key in [[PS_BUTTON,"PS","ps_logo",0.0],[TOUCHPAD_BUTTON,"Touchpad","ps_touchpad",step]]:
		_tile(key[0],key[1],key[2],at+Vector2(key[3],0),false,true,width)
		var button: Dictionary = _buttons.back()
		_key_tiles[key[0]] = {"button":button,"icon":button.node.get_child(1)}
		_tips[key[0]] = long
	var pad: Dictionary = _key_tiles[TOUCHPAD_BUTTON]
	_tips[TOUCHPAD_BUTTON] = I18n.t(Row.PAD_TIP)+"\n"+long
	var face: MeshInstance3D = pad.button.node
	pad.sides = [-1,1].map(func(side): return _icon("ps_left" if side < 0 else "ps_right",
		Vector3(side*width*.34,pad.icon.position.y,.004),.032,pad.button.foreground,face))
	pad.finger = _quad(Vector2.ONE*.016,Vector3.ZERO,ACCENT,13)
	pad.finger.material_override.set_shader_parameter("corner_radius",.008)
	pad.finger.hide()
	face.add_child(pad.finger)
	for mark in pad.sides+[_key_tiles[PS_BUTTON].icon,pad.icon]: mark.set_meta("own_ink",true)
	_show_console_keys()

func _show_console_keys() -> void:
	if state != "controls" or not _key_tiles.has(TOUCHPAD_BUTTON): return
	var pad: Dictionary = _key_tiles[TOUCHPAD_BUTTON]
	if not is_instance_valid(pad.button.node) or not pad.button.node.is_inside_tree(): return
	var down := {}
	var side := -1
	var finger := Vector2.INF
	for hand in ["right_hand","left_hand"]:
		if side < 0 and highlighted_targets().has(TOUCHPAD_BUTTON) and int(_hover.get(hand,NONE)) == TOUCHPAD_BUTTON:
			var place := _key_aim(self,TOUCHPAD_BUTTON,get_parent()._ray(hand))
			if place and place[0].is_finite(): side = int(place[0].x >= .5)
	for key in row_keys.held.values():
		if key.menu != self: continue
		if key.key != row_keys.TOUCHPAD:
			down[key.target] = true
			continue
		# A swipe is on neither side, a press stays on the one it began on.
		if key.down: down[key.target] = true
		side = int(key.side.x >= .5) if key.down or not key.swipe else -1
		finger = row_keys.finger
	var lit: Array = [PS_BUTTON,TOUCHPAD_BUTTON].map(func(key): return highlighted_targets().has(key))
	var shown := [down.keys(),side,finger,lit]
	if shown == _key_tiles.shown: return
	_key_tiles.shown = shown
	var inks := {}
	for key in [PS_BUTTON,TOUCHPAD_BUTTON]:
		_key_tiles[key].button.base_color = ACCENT if down.has(key) else TILE
		inks[key] = UiTheme.color("primary_ink") if down.has(key) else _key_tiles[key].button.foreground
		_key_tiles[key].button.node.get_child(0).modulate = inks[key]
	_update_highlights()
	for key in inks:
		var button: Dictionary = _key_tiles[key].button
		_key_tiles[key].icon.material_override.albedo_color = _ink_over(button,inks[key])
	var mark: Color = inks[TOUCHPAD_BUTTON]
	for i in 2:
		pad.sides[i].material_override.albedo_color = Color(mark,.4) if side != i else _ink_over(pad.button,mark if down.has(TOUCHPAD_BUTTON) else ACCENT)
	pad.finger.material_override.set_shader_parameter("surface_color",mark if down.has(TOUCHPAD_BUTTON) else ACCENT)
	pad.finger.visible = finger.is_finite()
	if finger.is_finite():
		var face: Vector2 = pad.button.node.mesh.size-Vector2.ONE*.016
		pad.finger.position = Vector3((finger.x-.5)*face.x,(.5-finger.y)*face.y,.006)
	composition_changed.emit()

## One control in a tray, so that the choice is not taken for a second "Continue".
func _player_tray(y: float, pitch: float, names: Array, icons := []) -> void:
	_tray(Rect2(-1.5*pitch-.0025,y-.043,3*pitch+.005,.086),10)
	var room := pitch-.023-(.075 if icons else 0.0)
	# One size for all three, the largest at which the longest name fits.
	var size := 20
	while size > 13 and names.any(func(name): return text_width(I18n.t(name),size) > room): size -= 1
	for i in names.size():
		_row(PLAYER_BUTTON+i,names[i],(i-1)*pitch,y,pitch-.003)
		var button: Dictionary = _buttons.back()
		button.caption_grown = true
		button.node.material_override.set_shader_parameter("corner_radius",.037)
		var text: Label3D = button.node.get_child(0)
		set_label_size(text,size)
		_tab_face(ps_player == i)
		if icons:
			text.position.x = .027
			_icon(icons[i],Vector3(-text_width(I18n.t(names[i]),size)*.5-.011,0,.005),.042,button.foreground,button.node)

## Two lines for the chosen player: its keys or what to do next, and what to watch out for.
func _player_hint() -> Array:
	if ps_player == Player.VR:
		return [VR_KEYS,PS_OWN_PAD if ps5 else ""]
	if ps_player == Player.PAD:
		match _pad:
			Pad.REMOTE when not ps5: return [PAD_RETURN,""]
			Pad.REMOTE: return ["A ×   B ○   X □   Y △   ·   Start → Options   ·   Select → Create",PAD_RETURN]
			Pad.FAILED: return [PAD_ERROR,PS_OWN_PAD if ps5 else ""]
			Pad.ABSENT: return ["Connect a gamepad to this headset by Bluetooth or USB","PS5 controller: hold Create + PS until its light flashes"]
		return [PAD_WAIT,PAD_RETURN]
	return ["VR controllers · Screen",PS_OWN_PAD]

func _claim_pad() -> void:
	_release_all()
	_pad_status(Pad.WAITING, Time.get_ticks_msec())
	_send(8,1,int(ps_pad_motion))
	_poll_due = 0

func _choose_player(player: Player) -> void:
	if player == ps_player and _pad != Pad.FAILED: return
	_release_all()
	if (gamepad_forwarding() or _pad == Pad.FAILED) and player != Player.PAD:
		_send(8,0)
		_pad = Pad.LOCAL
	# A computer keeps the VR controllers plugged in as a gamepad until something else is chosen.
	if not ps5 and ps_vr_remote != (player == Player.VR): _send(14,int(player == Player.VR))
	if player == Player.NONE: _mouse_paused = false
	ps_player = player
	DiagnosticLog.record("pc_ui",{"action":"%s_player" % _play_section(),"player":ps_player,"pad":_pad,
		"supported":PlatformMethods.supports(platform,"ps5_xr")})
	if ps_player == Player.PAD and _pad in [Pad.LOCAL,Pad.FAILED]: _claim_pad()
	var app := get_parent()
	if ps_vr_remote and app.get("settings") and not app.settings.get_value(_play_section(),"controller_map_shown",false):
		# Once, without being asked: nobody can guess where the gamepad's other keys went.
		app.settings.set_value(_play_section(),"controller_map_shown",true)
		app.settings.save(app.settings_path)
		tab = KEYS_TAB
		_panel("settings")
		return
	refresh()

func quit_subject() -> String:
	var app := _playing_app
	if state == "quit_apps":
		app = ""
		for item in data.apps:
			if int(item.id) == int(data.running):
				app = str(item.name)
				break
	var host := str(data.get("name","PC"))
	return host + ("  ·  " + app.replace("\n"," ") if app else "")

func has_pointer_capture() -> bool:
	return footer_captured() or not fields.capture.is_empty() or _first.is_finite() or not _grip.capture.is_empty()

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if state in ["settings","apps"] and fields.press(hand,origin,direction,tracked): return true
	_menu_hand = hand
	return super(hand,origin,direction,tracked)

func _activate_hit(hit: Dictionary) -> void:
	# A gaze pinch may have latched an earlier ray. Only the live aim may start a hold,
	# and a missed hold must never fall through to the controller's one-click toggle.
	if hit.target == HAND_LOCK and hand_lock and hand_lock.bare(hit.hand):
		hand_lock.press("trigger_click",hit.hand)
		return
	super(hit)

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	super(hand,origin,direction,tracked)
	if state in ["settings","apps"]: fields.update(hand,origin,direction,tracked)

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

func _save_projection() -> void:
	var panel: Dictionary = screen.cinema
	if panel.is_empty() or not _scene_key: return
	_save(_projection_key(panel),{"scale":panel.scale,"distance":panel.distance,"degrees":panel.degrees})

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
		"ps_trigger_feedback":
			ps_feedback = bool(value)
			if commit:
				var app := get_parent()
				app.settings.set_value(_play_section(),"trigger_feedback",ps_feedback)
				app.settings.save(app.settings_path)
				refresh()
		"run_key":
			if value not in ps_triggers.RUN_KEYS: return
			ps_triggers.run = value
			if commit:
				var app := get_parent()
				app.settings.set_value(_play_section(),"run_key",value)
				app.settings.save(app.settings_path)
				DiagnosticLog.record("pc_ui",{"action":"%s_run_key" % _play_section(),"key":value})
				refresh()
		"ps_motion":
			if value not in ["off","right","pad"]: return
			ps_motion.enabled = value == "right"
			ps_pad_motion = value == "pad"
			if commit:
				_send(16,int(ps_pad_motion))
				var app := get_parent()
				app.settings.set_value("ps5","motion",value)
				app.settings.save(app.settings_path)
				DiagnosticLog.record("pc_ui",{"action":"ps5_motion","by":value})
				refresh()
		"picture_quality","picture_sharpness","picture_denoise","picture_upscale":
			if key == "picture_quality": picture[key] = bool(value)
			elif key == "picture_sharpness": picture[key] = clampf(float(value)*.01,0.0,2.0)
			else: picture[key] = clampi(int(value),0,3 if key == "picture_denoise" else 2)
			if key == "picture_upscale" and picture.picture_upscale > 0 and not picture.picture_quality:
				picture.picture_quality = true
				if commit: _save("picture_quality",true)
			_apply_picture()
			if commit:
				_save(key,picture[key])
				_warn = ""
				refresh()
		Setup.BITRATE:
			if not commit: return
			var rate := roundi(value)
			if rate == bitrate(profile) or rate < Setup.RATE_SPAN.x or rate > Setup.RATE_SPAN.y: return
			_save("bitrate_mbps_%d" % profile,0 if rate == RATES[profile] else rate)
			refresh()
		"sbs":
			if commit: _set_sbs(int(value))
		"swap_eyes":
			if commit and screen.sbs:
				screen.set_sbs(screen.sbs,bool(value))
				refresh()
		"mouse_left":
			if not commit or value not in ["trigger_click","ax_button"] or value == _mouse_left: return
			_mouse_left = value
			_save(key,_mouse_left)
		"stick_y":
			if not commit or value not in ["wheel","arrows"] or value == _stick_y: return
			_stick_y = value
			_reset_stick()
			_save(key,_stick_y)
		"scale","reach","degrees":
			var panel: Dictionary = screen.cinema
			if key=="scale": panel.scale = float(value)*.01
			elif key=="reach": panel.distance = float(value)
			else: panel.degrees = float(value)
			screen.resize()
			if commit:
				_save_projection()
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
		QiyuController.SHADOW_LIFT_KEY:
			if commit: get_parent()._on_setting_changed(key,bool(value))
		"alpha_keep_background",DepthEyes.KEY:
			if commit: get_parent()._on_setting_changed(key,bool(value))
		DepthFullSize.KEY:
			if not commit or _full_size() == bool(value): return
			get_parent()._on_setting_changed(key,bool(value))
			if screen.layout == 1: _mode(1,screen.matte,true)
		DepthModel.KEY,DepthBackend.KEY,DepthMotion.KEY,MatteBackend.KEY,MatteModel.KEY:
			if not commit or _model_setting(key) == value: return
			get_parent()._on_setting_changed(key,value)
			# The native effect snapshots the depth graph and matte runtime on creation.
			# Interpolation is read live. Keep the decoder, crop and stream running.
			if screen.depth and (key in [DepthModel.KEY,DepthBackend.KEY] or (screen.matte and key in [MatteBackend.KEY,MatteModel.KEY])):
				var mode: int = screen.layout
				var matte: bool = screen.matte
				if not screen.set_mode(0): _stop("display"); return
				_mode(mode,matte,true)
		"background","opacity":
			var span: Vector2 = screen.matte_range
			if key == "background": span.x = float(value)*.01
			else: span.y = 1.0-float(value)*.01
			screen.matte_range = span
			if screen.depth is Screen.Page: screen.depth.material.set_shader_parameter("matte_range",span)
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
		DepthModel.KEY: return DepthModel.load_value(app.settings) if app.get("settings") else DepthModel.OWN
		DepthBackend.KEY: return app._depth_backend() if app.has_method("_depth_backend") else DepthBackend.CPU
		MatteBackend.KEY: return app._matte_backend() if app.has_method("_matte_backend") else MatteBackend.GPU
		DepthMotion.KEY: return DepthMotion.load_value(app.settings) if app.get("settings") else DepthMotion.DEFAULT
		MatteModel.KEY: return MatteModel.load_value(app.settings) if app.get("settings") else MatteModel.LITE
	return ""

func _field(label: String, row: Dictionary, y: float) -> void:
	var caption := _caption(I18n.t(label),Vector2(-.552,y),19)
	if caption.get_aabb().size.x > .35: set_label_size(caption,16)
	fields.field(null,row,Vector2(.19,y),.72,.064 if tab == 1 else .069)

func _effect_switch(current: bool) -> void:
	_caption(I18n.t(TABS[tab]),Vector2(-.118,.333),18)
	for i in 2:
		_button(94+i,I18n.t("Off" if i == 0 else "On"),Vector2(.184+.174*i,.333),Vector2(.158,.066),not screen.sbs,"",current == (i == 1))

func _apply_picture() -> void:
	screen.picture_level = int(picture.picture_upscale) if picture.picture_quality else 0
	var values := PackedFloat32Array()
	if picture.picture_quality:
		values = Browser.look_for(picture)
		# The web pass omits an identity look. EASU can still run on its own.
		if values.is_empty() and screen.picture_level > 0: values.resize(15)
		if not values.is_empty(): values.append_array(PackedFloat32Array([0,0,1,1]))
	screen.picture_values = values

func _picture_settings() -> void:
	_set_backdrop(Vector2(1.22,.54))
	_glyph(1,"back",Vector2(-.529,.19),.083,true,I18n.t("Back"))
	_caption(I18n.t("Picture quality mode"),Vector2(-.45,.19),23)
	_glyph(CLOSE,"close",Vector2(.531,.19),.083,true,I18n.t("Close"))
	fields.begin("pc_picture")
	fields.field(null,{"key":"picture_quality","value":picture.picture_quality,"switch":true,"choices":[],
		"hint":"Picture quality mode"},Vector2(.366,.19),.111,.066)
	_field("Sharpness",{"key":"picture_sharpness","value":roundf(picture.picture_sharpness*100),
		"slider":true,"span":Vector3(0,200,5),"unit":"%","decimals":0,"reset_value":50},.074)
	_field("Denoise",{"key":"picture_denoise","value":picture.picture_denoise,
		"slider":true,"span":Vector3(0,3,1),"reset_value":0,"decimals":0,"unit":"",
		"ticks":[1,2],"value_labels":["Off","Low","Medium","High"]},-.038)
	var available: bool = not screen.layout and not screen.matte and screen.picture_size(2) != screen.pixels
	var options := []
	for i in 3:
		var size: Vector2i = screen.picture_size(i)
		var hint := "%d × %d" % [size.x,size.y]
		if screen.layout: hint = "Unavailable while 2D to 3D is on"
		elif screen.matte: hint = "Unavailable while AI portrait passthrough is on"
		var title: String = ["Off","Balanced","Maximum"][i]
		if i == 2 and size == Vector2i(3840,2160) and available: title = "4K"
		options.append({"value":i,"label":title,"hint":hint,"disabled":not available})
	_field("Super resolution",{"key":"picture_upscale","value":picture.picture_upscale if available else 0,
		"compact":true,"choices":options},-.161)

func _sbs_settings() -> void:
	_set_backdrop(Vector2(1.04,.414))
	_glyph(1,"back",Vector2(-.439,.132),.083,true,I18n.t("Back"))
	_caption(I18n.t("SBS 3D"),Vector2(-.356,.132),24)
	_glyph(CLOSE,"close",Vector2(.439,.132),.083,true,I18n.t("Close"))
	fields.begin("pc_sbs")
	fields.field(null,{"key":"sbs","value":screen.sbs,"compact":true,"choices":[
		{"value":Screen.SBS.OFF,"label":"Off"},{"value":Screen.SBS.FULL,"label":"Full SBS"},
		{"value":Screen.SBS.HALF,"label":"Half-width SBS"}]},Vector2.ZERO,.922,.076)
	if screen.sbs:
		_caption(I18n.t("Swap eyes"),Vector2(-.452,-.122),19)
		fields.field(null,{"key":"swap_eyes","value":screen.swap_eyes,"switch":true,"choices":[],"hint":"Swap eyes"},Vector2(.402,-.122),.111,.064)

## Both VR controllers and the gamepad they stand for.
func _keys_page() -> void:
	_set_backdrop(Vector2(1.34,.88))
	_glyph(1,"back",Vector2(-.589,.375),.083,true,I18n.t("Back"))
	_caption(I18n.t("Controller map"),Vector2(-.51,.375),24)
	# Beside the picture it changes: what the right thumb gets, the left hand has the other two.
	var pair := .186
	for i in ps_triggers.LAYOUTS.size():
		_button(LAYOUT_BUTTON+i,"",Vector2(.541-pair*(ps_triggers.LAYOUTS.size()-1-i),.375),Vector2(pair-.012,.075),true,"",ps_triggers.layout==i)
		KeyMap.right_hand(self,_buttons.back(),i,not ps5)
	var side := _caption(I18n.t("Right-hand keys"),Vector2(.066,.375),18,true)
	side.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	KeyMap.draw(self,Vector2(0,.1),ps_triggers.layout,not ps5)
	var row := (Row.CONSOLE if ps5 else Row.COMPUTER).map(func(key): return [key[1],key[3]])
	row.insert(4,["menu",""])
	KeyMap.strip(self,row,Vector2(-.28,-.265))
	var about := [I18n.t("These keys are under the picture. Point at one and pull the trigger."),I18n.t("Keep the trigger held for a long press.")]
	if ps5: about.append(I18n.t("Touchpad")+":  "+I18n.t(Row.PAD_TIP))
	var note := _line("\n".join(about),-.253)
	note.width = .54/note.pixel_size
	note.position.x = .345
	set_label_size(note,17)
	note.width = .54/note.pixel_size
	_button(CLOSE,I18n.t("Continue"),Vector2(0,-.383),Vector2(.4,.08),true,"",true)

## Which key a fully pushed left stick presses. They are named as on the map of the controllers.
func _run_field(y: float) -> void:
	var names := ["LS","B","LB"] if ps_triggers.pc else ["L3","○","L1"]
	var choices := [{"value":"off","label":"Off"}]
	for i in 3: choices.append({"value":ps_triggers.RUN_KEYS[i+1],"label":names[i]})
	_field("Auto run",{"key":"run_key","value":ps_triggers.run,"compact":true,"choices":choices},y)
	set_label_size(_line(I18n.t("Pushing the left stick all the way presses this key. Choose the one your game runs with."),y-.066),17)

func _settings() -> void:
	if tab == PICTURE_TAB:
		_picture_settings()
		return
	if tab == SBS_TAB:
		_sbs_settings()
		return
	if tab == KEYS_TAB:
		_keys_page()
		return
	# The 3D page and the first one of a PS5 have more rows than the others: the panel grows down by them, the title and the tabs stay put.
	var runs := ps5 and ps_player != Player.PAD
	var more := .155 if tab == 0 and runs else 2*DEPTH_ROW if tab == 1 else DEPTH_ROW if tab == 0 and ps5 else 0.0
	_set_backdrop(Vector2(1.22,.81+more),Vector2(0,-more*.5))
	_glyph(1,"back",Vector2(-.529,.333),.083,true,I18n.t("Back"))
	_caption(I18n.t("Settings"),Vector2(-.45,.333),24)
	_glyph(CLOSE,"close",Vector2(.531,.333),.083,true,I18n.t("Close"))
	var x_tab := -.563
	for i in [0,4,1,2,3]:
		var width := .263 if i in [1,2] else .18
		_button(98 if i==4 else 90+i,I18n.t(TABS[i]),Vector2(x_tab+width*.5,.213),Vector2(width,.082),true,"",tab==i)
		x_tab += width+.015
	fields.begin("pc_quality_%d" % profile if tab == 0 else "pc_%d" % tab)
	match tab:
		4: _window_fields()
		0:
			_button(76,I18n.t("Screen style"),Vector2(.249,.333),Vector2(.385,.075),not screen.matte,"ambient_light")
			if ps5:
				_field("Controller vibration",{"key":"ps_trigger_feedback","value":ps_feedback,"switch":true,
					"choices":[],"hint":"Controller vibration"},.112)
				_line(I18n.t(_vibration_note()),.05)
				_line(I18n.t("Left trigger → L2    ·    Right trigger → R2"),0)
				_field("Motion controls",{"key":"ps_motion","value":"right" if ps_motion.enabled else "pad" if ps_pad_motion else "off",
					"compact":true,"choices":[{"value":"off","label":"Off"},{"value":"right","label":"Right hand"},
					{"value":"pad","label":"External gamepad"}]},-.09)
				var motion := _line(_motion_note(),-.17)
				set_label_size(motion,17)
				if runs: _run_field(-.266)
				_button(KEYS_BUTTON,I18n.t("Controller map"),Vector2(0,-.413 if runs else -.275),Vector2(.42,.086))
				var moves := _line(_window_hint(),-.505 if runs else -.38)
				set_label_size(moves,17)
				moves.width = 1.1/moves.pixel_size
				return
			if ps_vr_remote:
				_field("VR controller vibration",{"key":"ps_trigger_feedback","value":ps_feedback,"switch":true,
					"choices":[],"hint":"VR controller vibration"},.086)
				_line(I18n.t("The game's vibration is played on both VR controllers."),.02)
				_run_field(-.065)
				_button(KEYS_BUTTON,I18n.t("Controller map"),Vector2(0,-.214),Vector2(.42,.086))
				var moves := _line(_vr_keys(),-.325)
				set_label_size(moves,17)
				moves.width = 1.1/moves.pixel_size
				return
			_caption(I18n.t("Next connection"),Vector2(-.55,.122),18)
			_caption("60 fps",Vector2(.42,.122),17,true)
			var lift: bool = QiyuController.runtime
			Setup.profile_row(self,self,10,Vector2(0,.046),1.11)
			var spacing := .079 if lift else .09
			_field("Target bitrate",Setup.bitrate_row(self),-.038)
			if ps_player == Player.PAD: # the mouse rests meanwhile
				_field("Controller vibration",{"key":"ps_trigger_feedback","value":ps_feedback,"switch":true,
					"choices":[],"hint":"Controller vibration"},-.038-spacing)
			else: _field("Left mouse button",{"key":"mouse_left","value":_mouse_left,"choices":[
				{"value":"trigger_click","label":"Trigger"},{"value":"ax_button","label":"A/X"}]},-.038-spacing)
			_field("Stick up/down",{"key":"stick_y","value":_stick_y,"choices":[
				{"value":"wheel","label":"Mouse wheel"},{"value":"arrows","label":"Up/down keys"}]},-.038-2*spacing)
			# Only the QIYU factory runtime draws the stream through this decode.
			if lift: _field(QiyuController.SHADOW_LIFT_TITLE,QiyuController.shadow_lift_choice(),-.038-3*spacing)
			set_label_size(_line(I18n.t(_matte_hint() if screen.matte else _mouse_hint()),-.337 if lift else -.293),17 if lift else 18)
			var help := _line(_window_hint(),-.376 if lift else -.35)
			set_label_size(help,16)
			help.modulate = MUTED
		1:
			_effect_switch(screen.layout==1)
			var rows: Array = screen.preferences.rows()
			_field(DepthModel.TITLE,DepthModel.choice(_model_setting(DepthModel.KEY)),.104)
			_field(DepthBackend.TITLE,DepthBackend.choice(_model_setting(DepthBackend.KEY)),.104-DEPTH_ROW)
			_field(DepthFullSize.TITLE,DepthFullSize.choice(_full_size()),.104-2*DEPTH_ROW)
			for i in 4: _field(["3D strength","3D convergence","3D foreground scale","3D rendering"][i],rows[i],.104-(3+i)*DEPTH_ROW)
			var motion := DepthMotion.choice(_model_setting(DepthMotion.KEY))
			motion.compact = true
			_field(DepthEyes.TITLE,DepthEyes.choice().merged({"compact":true}),.104-7*DEPTH_ROW)
			_field(DepthMotion.TITLE,motion,.104-8*DEPTH_ROW)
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
				_caption(I18n.t("Network" if col==1 else "PS5 Streaming" if ps5 else "PC stream"),Vector2(x,.113),19).modulate = ACCENT
				var rows := Info.rows(col,ps5)
				for i in rows.size():
					var row: Array = rows[i]
					var y := .044-(.058 if ps5 else .071)*i # a PS5 has a row more
					var title := _caption(I18n.t(row[0]),Vector2(x,y),16,true)
					title.modulate = MUTED.lerp(UiTheme.color("label"),.27)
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
	if state == "quit_stream":
		_set_backdrop(Vector2(1.22,.56))
		Setup.new().draw(self,self)
		return
	if state == "settings": _settings(); return
	_set_backdrop(Vector2(1.52,1.02))
	Setup.new().draw(self,self)

static func use_chinese_keyboard(model: String) -> bool:
	var id := model.to_lower().replace(" ","").replace("-","").replace("_","")
	return ChineseInput.quest and ChineseInput.enabled() and id in ["quest3","oculusquest3","metaquest3"]

func _keyboard_setting() -> String:
	# Use the same host and port as the paired-PC list, without putting addresses in settings.
	var address := "%s:%d" % [endpoint.get("ip",""),int(endpoint.get("port",47989))]
	return "keyboard_" + address.sha256_text()

func _open_keyboard() -> void:
	if state not in ["controls","live"] or screen.matte: return
	_release_all()
	_route_devices(false)
	_legend_until = 0
	screen.legend("",ui_font())
	screen.stats_label.hide()
	dismiss()
	screen.shade.hide()
	state = "keyboard"
	_ime_resume_delay = 0
	var report: Variant = get_parent().get("android_report")
	var model := str(report.get("model","")) if report is Dictionary else ""
	var custom := use_chinese_keyboard(OS.get_model_name() if model.is_empty() else model)
	var mac: bool = get_parent().settings.get_value("pc",_keyboard_setting(),"windows") == "mac"
	ChineseInput.open(self,"pc",_pc_key,_keyboard_active,func(): return I18n.t("Keyboard"),true,
		not ChineseInput.system_ime_hidden(),PcKeyboard.new(_send,custom,mac))

func _keyboard_active() -> bool: return active and state == "keyboard"

func _close_keyboard() -> void:
	ChineseInput.close("pc")
	entry.cancel("pc")

func _pc_key(operation: String, value: String) -> bool:
	if not _keyboard_active(): return false
	match operation:
		"close": _live()
		"layout": _save(_keyboard_setting(),value)
		"system_keyboard","pinyin":
			screen.menu_shortcut.dismiss()
			ChineseInput.close("pc")
			entry.begin("pc","",512,Callable(),_submit_text,Callable(),_keyboard_active,operation == "system_keyboard")
		"text","paste":
			var text := _clipboard_text().left(512) if operation == "paste" else value
			if not text.is_empty(): _send(4,0,0,text)
		_: return false
	return true

func _submit_text(value: String) -> void:
	if not active or state != "keyboard": return
	if not value.is_empty(): _send(4,0,0,value)
	_live()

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

## Away from home the picture is smaller to begin with, and the choices are kept apart.
func _ps_key(name: String, ip: String) -> String: return "away_"+name if Address.place(ip) > 1 else name

func _ps_load_quality(ip: String) -> void:
	var config: ConfigFile = get_parent().settings
	var key := _ps_key("profile",ip)
	profile = int(config.get_value("ps5",key,0 if key == "profile" else 1))
	if not PS_PROFILES.has(profile): profile = 0
	ps_fps = 30 if int(config.get_value("ps5",_ps_key("fps",ip),60)) == 30 else 60
	_ps_load_rate()

func _ps_load_rate() -> void:
	var config: ConfigFile = get_parent().settings
	var rate: int = PS_PROFILES[profile]
	# 1080p and 720p shared one value before.
	if profile == 0 or profile == 1 and int(config.get_value("ps5","profile",0)) == 1: rate = int(config.get_value("ps5","rate",rate))
	if profile: rate = int(config.get_value("ps5","rate_%d" % profile,rate))
	ps_rate = clampi(rate,PS_RATES.front(),PS_RATES.back())

func ps_next_rate(up: bool) -> int:
	var others := PS_RATES.filter(func(rate): return rate > ps_rate if up else rate < ps_rate)
	return ps_rate if others.is_empty() else others.front() if up else others.back()

func ps_name(ip: String) -> String:
	for host in data.get("hosts",[]):
		if host.ip == ip and host.get("name",""): return str(host.name)
	return "PS5"

## Other addresses of the console that is paired at this one.
func ps_other_addresses(ip: String) -> Array:
	var hosts: Array = data.get("hosts",[])
	for host in hosts:
		if host.ip == ip and host.get("paired",false) and host.has("console"):
			return hosts.filter(func(h): return h.ip != ip and h.get("console") == host.console).map(func(h): return h.ip)
	return []

func _ps_find_paired() -> void:
	ps_paired = []
	var seen := []
	for host in data.get("hosts",[]):
		if not host.get("paired",false) or not host.has("console") or host.console in seen: continue
		seen.append(host.console)
		if ps_paired.size() < 3: ps_paired.append({"ip":host.ip,"name":ps_name(host.ip)})

func _ps_open_form(ip: String) -> void:
	_ps_load_quality(ip)
	var saved := ""
	if PlatformMethods.supports(platform,"ps5_saved_account"):
		saved = str(platform.ps5_saved_account())
	ps_fields = [ip,saved,""]
	ps_manual_id = false
	ps_letters = Address.spelled(ip)
	ps_note = ""
	if not ps_account_valid(): ps_fields[1] = ""
	ps_focus = 0 if ip.is_empty() else (1 if ps_fields[1].is_empty() else 2)

func ps_ready() -> bool:
	return Address.place(str(ps_fields[0])) > 0 and ps_account_valid() and _ps_code_valid(str(ps_fields[2]))

## A PSN name or the e-mail address of the account in place of its ID.
func ps_name_typed() -> bool:
	return Array(str(ps_fields[1]).split("")).any(func(ch): return ch in "-_@. ")

## Some tools write the + and / of an account ID as - and _. No PSN name ends in "=".
func _ps_plain_id(id: String) -> String:
	return id.replace("-","+").replace("_","/") if id.length() == 12 and id.ends_with("=") else id

func ps_id_key(index: int) -> String:
	var key := PS_KEYS[index]
	return key if not ps_upper else "_" if key == "-" else key.to_upper()

func _ps_code_valid(code: String) -> bool:
	return code.length() == 8 and code.is_valid_int() and code[0] not in ["+","-"]

func ps_account_valid() -> bool:
	var id := str(ps_fields[1])
	if id.length() == 12 and id.ends_with("="):
		for ch in id.left(11):
			if not PS_KEYS.contains(ch.to_lower()) or ch in "=-": return false
		return Marshalls.base64_to_raw(id).size() == 8
	return id.length() in range(1,21) and id.is_valid_int() and id[0] not in ["+","-"]

func _ps_action(target: int) -> void:
	if state == "manual" and target in range(450,450+PS_KEYS.length()) and ps_focus == 1:
		ps_note = ""
		ps_fields[1] = _ps_plain_id((str(ps_fields[1]) + ps_id_key(target-450)).left(20))
		refresh()
		return
	if state == "manual" and target in range(450,450+PS_LETTERS.length()) and ps_focus == 0:
		_ps_type(PS_LETTERS[target-450])
		refresh()
		return
	if target >= PLAYER_BUTTON and target < PLAYER_BUTTON + PLAYERS.size() and state == "controls":
		_choose_player(target - PLAYER_BUTTON)
		return
	if target >= LAYOUT_BUTTON and target < LAYOUT_BUTTON + ps_triggers.LAYOUTS.size() and state == "settings":
		ps_triggers.layout = target - LAYOUT_BUTTON
		var app := get_parent()
		if app.get("settings"):
			app.settings.set_value(_play_section(),"face_layout",ps_triggers.layout)
			app.settings.save(app.settings_path)
		refresh()
		return
	if target == KEYS_BUTTON and state in ["controls","settings"]:
		tab = KEYS_TAB
		_panel("settings")
		return
	if target == REST_BUTTON and state == "controls":
		_panel("quit_stream")
		return
	if target in [PS_BUTTON,TOUCHPAD_BUTTON] and state == "controls":
		_hold_key(_menu_hand,15 if target == PS_BUTTON else 14,self,target,get_parent()._ray(_menu_hand))
		return
	ps_note = ""
	match target:
		400,401,402:
			if target == 402: return
			ps_focus = target-400
			ps_manual_id = target == 401
			if target == 400: ps_letters = Address.spelled(str(ps_fields[0]))
			if ps_manual_id: ps_upper = false
		437:
			if ps_focus == 0:
				var ip := Address.tidy(str(ps_fields[0]))
				if ip.is_empty(): return
				ps_fields[0] = ip
				for host in data.get("hosts",[]):
					if host.ip == ip and host.get("paired",false):
						endpoint = {"ip":ip,"port":9302}
						_ps_open_form(ip)
						_panel("confirm")
						return
				# The address of a console that is paired already needs no second pairing.
				ps_focus = 3 if ps_paired else 2 if ps_account_valid() else 1
			elif ps_focus == 1 and ps_account_valid():
				ps_manual_id = false
				ps_focus = 2
			elif ps_focus == 1: ps_note = PS_WRONG_ID
		PS_KNOWN,PS_KNOWN+1,PS_KNOWN+2 when state == "manual":
			if ps_focus != 3 or target-PS_KNOWN >= ps_paired.size(): return
			_ps_linked = str(ps_fields[0])
			_command("link",{"ip":_ps_linked,"from":ps_paired[target-PS_KNOWN].ip})
			return
		PS_OTHER:
			if ps_focus == 3: ps_focus = 2 if ps_account_valid() else 1
		403:
			endpoint = {}
			_ps_find_paired()
			_ps_open_form("")
			_panel("manual")
			return
		404: ps_fields[ps_focus] = ""
		405:
			var value := _clipboard_text().strip_edges()
			if ps_focus == 2:
				value = value.replace(" ","").replace("-","")
			if value.is_empty(): ps_note = "Nothing has been copied in this headset yet"
			elif ps_focus == 2 and not _ps_code_valid(value) or value.length() > [Address.MOST,20,8][ps_focus] or ps_focus == 0 and "\n" in value:
				ps_note = ["The copied text is not an address",PS_WRONG_ID,"The copied text is not an 8-digit code"][ps_focus]
			else:
				if ps_focus == 0:
					var tidy := Address.tidy(value)
					if tidy: value = tidy
					ps_letters = Address.spelled(value)
				ps_fields[ps_focus] = _ps_plain_id(value) if ps_focus == 1 else value
		434:
			if _library and _library.account_panel.supported():
				_library.account_panel.sign_in_psn()
			else: _error("unavailable")
			return
		435: ps_upper = not ps_upper
		436: ps_fields[1] = str(ps_fields[1]).left(-1)
		406:
			if not ps_ready(): return
			endpoint = {"ip":ps_fields[0]}
			var request := {"ip":ps_fields[0],"account":ps_fields[1],"pin":ps_fields[2]}
			ps_fields[2] = ""
			_command("pair",request)
			return
		407:
			_launch({"name":"PS5","id":1})
			return
		408:
			if state == "confirm": _panel("forget")
			return
		432:
			if state == "forget": _back()
			return
		409:
			if state == "forget":
				ps_login = ""
				_command("forget",endpoint)
			return
		428:
			ps_login = ""
			_panel("pin")
			return
		429:
			_panel("confirm")
			return
		410,411,446,447:
			get_parent().settings.set_value("ps5","rate_%d" % profile if profile else "rate",ps_rate)
			profile = PS_PROFILES.keys()[PS_QUALITY.find(target)]
			_ps_load_rate()
		492,493: ps_fps = PS_FRAMES[target]
		PS_TYPING,PS_TYPING+1: ps_letters = target != PS_TYPING
		412,433: ps_hevc = target == 412
		413,414: ps_rate = ps_next_rate(target == 414)
		441:
			if state == "checking" and waking: _stop("scan")
			return
		415:
			# A connection that failed is tried again. Only a failed pairing needs a new code.
			if state == "error" and failure in ["stream","display","asleep","name"] and endpoint.has("ip"):
				if _ps_login_used: _panel("confirm")
				else: _launch({"name":"PS5","id":1})
			elif state == "error" and ps_account_valid() and Address.place(str(ps_fields[0])):
				ps_focus = 2
				_panel("manual")
			else: _command("scan")
			return
		_:
			if target not in range(416,428): return
			var key := "123456789.0⌫"[target-416]
			if state == "pin":
				if key == "⌫": ps_login = ps_login.left(maxi(0,ps_login.length()-1))
				elif key != ".": ps_login = (ps_login+key).left(4)
				refresh()
				return
			if ps_focus not in [0,2]: return
			if key != "." or ps_focus == 0: _ps_type(key)
	if target in range(410,415) or target == 433 or PS_FRAMES.has(target) or target in PS_QUALITY and state == "confirm":
		var app := get_parent()
		app.settings.set_value("ps5","rate_%d" % profile if profile else "rate",ps_rate)
		var ip := str(endpoint.get("ip",""))
		app.settings.set_value("ps5",_ps_key("profile",ip),profile)
		app.settings.set_value("ps5",_ps_key("fps",ip),ps_fps)
		app.settings.set_value("ps5","hevc",ps_hevc)
		app.settings.save(app.settings_path)
	refresh()

func _ps_type(key: String) -> void:
	var value := str(ps_fields[ps_focus])
	ps_fields[ps_focus] = value.left(-1) if key == "⌫" else (value+key).left([Address.MOST,20,8][ps_focus])

func _activate(target: int) -> void:
	if ps5 and target in range(400,494) or players_offered and target in range(PLAYER_BUTTON,LAYOUT_BUTTON+ps_triggers.LAYOUTS.size()):
		_ps_action(target)
		return
	if state in ["quit_stream","quit_apps"]:
		if target == 1 or target == CLOSE: _back()
		elif target == 71: _stop("rest" if ps5 else "quit")
		return
	match target:
		HAND_LOCK:
			if hand_lock and active and state == "controls": hand_lock.set_locked(not hand_lock.effective())
		CLOSE:
			if state in MENU_PAGES: _live()
			elif _closing.is_empty(): _stop("exit")
		1: _back()
		2: _command("scan")
		3: editing_port = false; _panel("manual")
		4: _copied = -1; _panel("guide")
		5,6: offset += -4 if target==5 else 4; refresh()
		7:
			if endpoint: _probe(endpoint)
			else: _panel("manual")
		8:
			if _can_pair_again(): _command("repair", endpoint)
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
			if screen.sbs: return
			# Same toggle as WebBrowserWindow.toggle_focus().
			if screen.crop == Screen.FULL: _pick()
			else: _restore_desktop()
		62:
			if screen.cinema.is_empty(): _project()
			else: _restore_window()
			_live()
		63: _restore_window(); _live()
		66: _open_keyboard()
		67:
			if state == "controls": _stop("scan")
		70:
			if ps5: _stop("scan")
			elif state == "controls": _panel("quit_stream")
			elif state == "apps" and int(data.running) > 0:
				# Keep the current app page when cancelling the confirmation.
				state = "quit_apps"
				refresh()
		PICTURE_BUTTON:
			tab = PICTURE_TAB
			_panel("settings")
		SBS_BUTTON:
			tab = SBS_TAB
			_panel("settings")
		68: _mode(1-screen.layout,screen.matte)
		74: _mode(screen.layout,not screen.matte)
		75: tab = 0; _panel("settings")
		78:
			if state != "controls": return
			_release_all()
			_mouse_paused = not _mouse_paused
			refresh()
		77:
			if state != "controls" or _pad == Pad.ABSENT: return
			if gamepad_forwarding():
				_send(8,0)
			else: _claim_pad()
			_poll_due = 0
		76:
			if screen.matte: return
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
		_:
			if target-10 in PROFILE_ORDER: profile = target-10; _save("profile",profile); refresh()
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
