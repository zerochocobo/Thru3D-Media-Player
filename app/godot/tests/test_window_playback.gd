extends SceneTree

const Player := preload("res://scripts/modern_ui/player.gd")
const WindowMenu := preload("res://scripts/window_playback_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const WINDOW := Player.PipControls.WINDOW

class Host extends "res://scripts/main.gd":
	func _ready() -> void: pass
	func _input_focused() -> bool: return true

class Clip extends Node3D:
	var cast_token := 0
	var media := preload("res://scripts/media_state.gd").new()
	var captures := {"recording": {}}
	var requested_play := true
	var display_name := "Test"
	var audio_muted := false
	var playback_speed := 1.0
	var at_ms := 2000
	var control: Object: get = self_ref
	var system_volume: Object: get = self_ref
	func self_ref() -> Object: return self
	func supported() -> bool: return false
	func display_position_ms() -> int: return at_ms
	func seek_absolute(ms: int) -> void: at_ms = ms
	func toggle_mute() -> void: audio_muted = not audio_muted
	func pip_available() -> bool: return true
	func pause_playback() -> void: requested_play = false
	func toggle_play() -> void: requested_play = not requested_play

class Platform extends RefCounted:
	var response := ""
	var available := true
	var launch := true
	func window_playback_available(_id: int) -> bool: return available
	func window_playback_open(_id: int, _title: String, _position: int, _playing: bool,
			_muted: bool, _speed: float, _language: String) -> bool: return launch
	func window_playback_poll() -> String: return response

var failures := 0
var checks := 0
var actions: Array[String] = []
var state := {"has_video": true, "title": "Test loop", "playing": true, "position_ms": 2500,
	"duration_ms": 6000, "audio_available": true, "volume": 80, "source_uri": "file:///test.mp4",
	"capture": {"available": true, "ready": true}, "picture_quality": true,
	"hand_lock_available": true, "watch_available": true, "file_volume_step": 50,
	"has_previous_video": true, "has_next_video": true, "audio_play_during_video": true}

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func other_buttons(menu: Node3D) -> Array:
	var result := []
	for item in menu._buttons:
		if item.target != WINDOW:
			result.append([item.target, item.rect, item.enabled, item.node.visible])
	return result

func handoff() -> void:
	var host := Host.new()
	var clip := Clip.new()
	var platform := Platform.new()
	host.video = clip
	host.player_menu = Node3D.new()
	host.player_menu.visible = false
	host.platform_plugin = platform
	clip.media.begin(1)
	host._pico_build = false
	check(not host._window_playback_available(), "No window on other platforms")
	host._pico_build = true
	clip.captures.recording = {"active": true}
	check(not host._window_playback_available(), "No window while recording")
	clip.captures.recording.clear()
	platform.launch = false
	host._open_window_playback()
	check(clip.requested_play and host._window_playback_available(), "Rejected launch restores playback")
	platform.launch = true
	host._open_window_playback()
	check(not clip.requested_play and not host._window_playback_available(), "Only one window")
	platform.response = JSON.stringify({"position": 4200, "playing": false, "muted": true})
	host._poll_window_playback()
	check(not clip.requested_play and clip.audio_muted and clip.at_ms == 4200, "Return state")
	host._open_window_playback()
	clip.media.begin(2)
	platform.response = JSON.stringify({"position": 300, "playing": true, "muted": false})
	host._poll_window_playback()
	check(not clip.requested_play and clip.audio_muted and clip.at_ms == 4200, "Ignore stale return")
	host.player_menu.free()
	clip.free()
	host.free()

func run() -> void:
	handoff()
	var menu := Player.new()
	root.add_child(menu)
	menu.state_provider = func(): return state.duplicate()
	menu.favorite_provider = func(): return {"enabled":true}
	menu.set_process(false)
	menu.toggle()
	menu.action_requested.connect(func(op): actions.append(op))
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		for language in ["zh", "zh_Hant", "ja", "en"]:
			I18n.use(language)
			for count in 4:
				state.pip_count = count
				state.erase("window_playback_available")
				menu._reset_navigation()
				menu.refresh()
				menu._activate(menu.PIP)
				var label := "%s-%s-%s" % [layout, language, count]
				var before := other_buttons(menu)
				actions.clear()
				menu._activate(WINDOW)
				check(actions.is_empty() and before.size() == menu._buttons.size(), label + " unavailable")
				state.window_playback_available = true
				menu.refresh()
				var buttons := menu._buttons.filter(func(b): return b.target == WINDOW)
				check(buttons.size() == 1, label + " window button count")
				if buttons.size() != 1: continue
				var button: Dictionary = buttons[0]
				check(other_buttons(menu) == before, label + " existing actions")
				for other in menu._buttons:
					if other.node.visible and other.target != WINDOW:
						check(not other.rect.intersects(button.rect), label + " hit overlap")
				var hit := menu.ray_hit(Vector3.ZERO, button.node.global_position.normalized())
				check(hit.get("target", -1) == WINDOW, label + " ray")
				menu._activate(WINDOW)
				menu._activate(WINDOW)
				check(actions == ["window_playback"], label + " single dispatch")
	menu.free()
	var bar := WindowMenu.new()
	root.add_child(bar)
	bar.visible = true
	actions.clear()
	bar.command.connect(func(key, value): actions.append("%s:%d" % [key, value]))
	for failed in [false, true]:
		bar.sync({"title":"Test", "playing":false, "muted":true, "failed":failed,
			"position_ms":0, "duration_ms":6000})
		var back: Dictionary = bar._buttons.filter(func(b): return b.target == bar.RETURN)[0]
		var hit := bar.ray_hit(Vector3.ZERO, back.node.global_position.normalized())
		check(hit.get("target", -1) == bar.RETURN, "Return available even on playback failure")
		bar.select_control(bar.RETURN, 0)
	check(actions == ["return:0", "return:0"], "Return action")
	bar.free()
	print("Window playback checks=%d failures=%d" % [checks, failures])
	quit(int(failures > 0))
