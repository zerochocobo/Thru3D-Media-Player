extends SceneTree
const Player := preload("res://scripts/mpv_video_display.gd")
const Mirror := preload("res://scripts/airplay_window.gd")
const Caps := preload("res://scripts/cast_capabilities.gd")
const Receiver := preload("res://tests/test_cast_receiver.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
var checks := 0
var failures: Array[String] = []

class Bridge extends "res://tests/test_cast_listening.gd".Host:
	var live := false
	var disconnects := 0
	var speech: Array = []
	var live_report := {"state": "ready", "generation": 1, "sequence": 1, "cues": [{"text": "Live speech"}],
		"stats": {"load_ms": 640, "runs": 3, "heard_ms": 1310, "work_ms": 660, "lines": 1, "losses": 1, "lost_ms": 2900, "gaps": "x", "said": "Live speech"}}
	func dlna_receiver_enable(_enabled: bool) -> bool: return true
	func dlna_receiver_detach() -> void: pass
	var poll_extra := {}
	func airplay_receiver_poll() -> String:
		var data := {"active": 7, "player_active": live}
		data.merge(poll_extra)
		return JSON.stringify(data)
	func airplay_receiver_open_player(epoch: int) -> bool: live = epoch == 7; return live
	var suspends := 0
	func airplay_receiver_suspend(_epoch: int) -> bool: live = false; suspends += 1; return true
	func airplay_receiver_disconnect(_epoch: int) -> void: disconnects += 1
	func airplay_receiver_captions(epoch: int, language: String) -> bool: speech.append([epoch, language]); return epoch == 7
	func airplay_receiver_caption_status(_epoch: int) -> String: return JSON.stringify(live_report)

class Owner extends "res://scripts/main.gd":
	func _prepare_cast_switch() -> void: pass
	func _cancel_video_queue_wait() -> void: pass
	func _clear_controls_locks() -> void: pass
	func _show_player_menu() -> void: player_menu.show()
	func _show_full_library() -> void: recent_menu.show()
	func _head_pose() -> Transform3D: return Transform3D.IDENTITY
	func _input_focused() -> bool: return true

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func _initialize() -> void: run.call_deferred()

func run() -> void:
	Log.path = "user://diagnostics/airplay_player_%d.jsonl" % Time.get_ticks_usec(); Log.rotated_path = Log.path + ".1"
	var bridge := Bridge.new()
	var video := Player.new(); root.add_child(video); video.set_process(false); video.platform = bridge
	video.history_enabled = false; video.default_auto_depth = false
	var owner := Owner.new()
	owner.settings_path = "user://test_airplay_player_settings.cfg"
	owner.video = video; owner.photo = Receiver.Photo.new()
	owner.recent_menu = Receiver.StubMenu.new(); owner.video_menu = Receiver.StubMenu.new(); owner.player_menu = owner.video_menu
	owner.cast_session.bind(owner, bridge)
	var mirror := Mirror.new(); root.add_child(mirror); mirror.bind(owner, bridge); owner.airplay_session = mirror
	mirror.epoch = 7; mirror.pip._open(1, Transform3D.IDENTITY)
	var window: Node3D = mirror.pip.windows[1]
	window.live_source = true
	var pose: Transform3D = window.global_transform
	var size: Vector2 = window.size
	video.open_local("http://192.0.2.1/ordinary.mp4", "Ordinary", 0, false)
	video.requested_play = false; video.control.observe(42000, 120000)
	var suspends: int = bridge.suspends
	mirror.status = {"resumable": false}
	mirror._open_player()
	check(not mirror.player_mode and bridge.suspends == suspends and window.visible, "No retained GOP keeps the PiP playing instead of parking it")
	check(window.refused_target == 10, "Refused expansion flashes the expand button")
	check(mirror._player_pending, "The refused press is kept for the next key frame")
	check(window._tips.get(10) == mirror.I18n.t(mirror.WAITING_HINT), "Missing key frame tells the user how to recover")
	await create_timer(window.REFUSE_SECONDS + 0.1).timeout
	check(window.refused_target == -1, "Refusal flash clears by itself")
	await create_timer(window.REFUSE_REASON_SECONDS - window.REFUSE_SECONDS).timeout
	check(window._tips.get(10) != mirror.I18n.t(mirror.WAITING_HINT), "Recovery hint returns to the button's own tooltip")
	mirror._open_player()
	check(not mirror._player_pending and window.refused_target == -1, "A second press while waiting takes the request back")
	mirror._open_player()
	check(mirror._player_pending, "A third press asks again")
	bridge.poll_extra = {"resumable": false, "frames": 1}
	mirror.tick()
	check(not mirror.player_mode and window.armed_target == 10, "The waiting button stays lit while the window keeps playing")
	bridge.poll_extra = {"resumable": true, "frames": 1}
	mirror.tick()
	bridge.poll_extra = {}
	check(mirror.player_mode and bridge.live and not mirror._player_pending, "The kept press opens the player at the next key frame")
	check(mirror._remembered(), "Entering the player is remembered for the next mirror")
	mirror.status = {"resumable": true}
	mirror._open_player()
	check(mirror.player_mode and bridge.live and not window.visible, "PiP transfers its sender to the normal player")
	check(video.local_uri == "airplayvideo://7" and video.cast_token == 7 and owner.player_menu == owner.video_menu, "AirPlay uses the same video display and menu as DLNA")
	check(owner.cast_session.previous.uri.ends_with("ordinary.mp4") and owner.cast_session.previous.position == 42000, "Ordinary film return context survives mirror entry")
	check(not video._remember_file and not video._layer_wanted(), "Live source remains ephemeral and supports frame processing")
	check(not mirror.input_enabled(), "Hidden PiP cannot steal player ray input")
	video.media.state = "playing"; video._waiting_first = false
	video.media.playback = {"details": {"seekable": "no", "audio_tracks": [{"id": 1}]}}
	video.control.observe(5000, 0)
	check(not video.seek_relative(1000) and not video.set_playback_speed(1.5), "Live stream rejects seeking and speed changes at execution")
	var playing: int = bridge.playing.size()
	video.toggle_play()
	check(video.requested_play and bridge.playing.size() == playing, "Pause shortcut cannot pause live mirroring")
	var opens: int = bridge.calls.size()
	check(video.set_depth(true), "3D is available without a seekable timeline")
	check(video.set_depth(false) and video.set_alpha(true), "Normal portrait passthrough is available")
	check(bridge.calls.size() == opens and not bridge.revisions.is_empty(), "Effects revise the existing decoder without reopening the live pipe")
	video.media.playback = {"details": {"seekable": "no", "audio_tracks": [{"id": 1}]}}
	var menu := Menu.new(); root.add_child(menu)
	var state := Caps.apply({"has_video": true, "title": "AirPlay", "playing": true}, Caps.capabilities(video))
	menu.state_provider = func(): return state
	menu.show(); menu.refresh()
	check(not menu._buttons.any(func(b): return b.target in [101, 102, 103]), "Live menu hides previous, pause and next")
	check(not menu._buttons.any(func(b): return b.target == menu.SEEK), "Live menu has no draggable timeline")
	check(menu._buttons.any(func(b): return b.target == 104 and b.enabled) and menu._buttons.any(func(b): return b.target == 112 and b.enabled), "Normal player effect buttons are enabled")
	check(video.listening.available() and video.listening.set_option("listening_enabled", true), "Live PCM captions are available through the normal subtitle controls")
	video.listening.tick()
	check(bridge.speech.back() == [7, "ja"] and bridge.configurations.is_empty(), "Recognition consumes mirror PCM without a second MPV source")
	check(video.listening.text_at(5.0) == "Live speech" and video.listening.text_at(12.0).is_empty(), "Live captions display once and expire on the player's clock")
	var speech_count: int = bridge.speech.size()
	video.listening._poll_at = 0; video.listening.tick()
	check(bridge.speech.size() == speech_count, "Polling does not restart the recognition model")
	# The sentence on screen is translated again; recognition goes on with its loaded model.
	var service := preload("res://tests/test_translation_llm_client.gd").FakeTranslator.new(video, false)
	video.listening.translator.close(); video.listening.translator = service
	for wanted in ["zh-Hans", "en"]:
		check(video.listening.set_option("listening_target", wanted), "The translation language can change while captions run")
		video.listening._poll_at = 0; video.listening.tick()
		service._next_at = 0; video.listening.WorkGate.next_at = 0; service.tick(true)
		check(bridge.speech.size() == speech_count, "A new translation language keeps the recognition model")
		check(video.listening.text_at(5.0) == "Live speech", "The line on screen stays until its translation arrives")
		service._reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify([{"translations": [{"text": "In " + wanted, "to": wanted}]}]).to_utf8_buffer(), service.generation, "edge")
		check(video.listening.text_at(5.0) == "In " + wanted, "The same line arrives in the new language")
	check(service.sent.size() == 2, "Each language asks for the line once")
	check(video.listening.set_option("listening_target", "") and bridge.speech.size() == speech_count, "Turning translation off keeps it as well")
	video.listening._poll_at = 0; video.listening.tick()
	check(bridge.speech.size() == speech_count and not video.listening.translator.enabled, "Captions go on untranslated")
	var measured: Dictionary = video.listening.listening_digest(video.listening.report).live
	check(measured.load_ms == 640 and measured.lost_ms == 2900 and measured.gaps == 0, "The log tells how long loading took and what was lost")
	video._waiting_first = false; video.set_alpha(false)
	video.listening._poll_at = 0; video.listening.tick()
	check(video.listening.active() and bridge.speech.size() == speech_count, "Processing revision retains the active speech model and live source binding")
	var rows: Array = video.listening.rows(video.listening.snapshot())
	check(not rows.any(func(row): return row.get("title", "") == "Audio lookahead"), "Live captions do not offer unavailable lookahead")
	owner._close_current_media()
	var ended := []
	for line in FileAccess.get_file_as_string(Log.path).split("\n", false):
		var entry: Dictionary = JSON.parse_string(line)
		if entry.event == "live_captions": ended.append(entry.details)
	check(ended.size() == 1 and ended[0].live.runs == 3 and ended[0].language == "ja", "One record closes a run, however short")
	check(not JSON.stringify(ended).contains("Live speech"), "No record holds what was said")
	check(not mirror.player_mode and not bridge.live and window.visible and video.cast_token == 0, "Normal player close returns to the same PiP")
	check(mirror.epoch == 7 and bridge.disconnects == 0 and window.global_transform.is_equal_approx(pose) and window.size == size, "Returning retains sender, placement and window size")
	check(bridge.speech.back() == [7, ""], "Closing player releases live recognition")
	check(not mirror._remembered(), "Closing the player by hand starts the next mirror as a window")
	owner.cast_session.restore()
	check(video.local_uri.ends_with("ordinary.mp4") and not video.requested_play and video.cast_token == 0, "Original film can be restored at its paused intent")
	video._waiting_first = false; video.media.state = "paused"; video.control.observe(42000, 120000)
	video.media.playback = {"details": {"seekable": "yes"}}
	video.toggle_play()
	check(video.requested_play and video.seek_relative(1000), "Ordinary playback still pauses, resumes and seeks after mirroring")
	video._pending_revision.clear(); video._waiting_first = false
	owner.cast_session.local_selection(); mirror._open_player()
	check(mirror.player_mode and video.local_uri == "airplayvideo://7", "Same sender can re-enter normal playback")
	video.open_local("http://192.0.2.1/new.mp4", "New", 0, false)
	bridge.live = false
	mirror.tick()
	check(video.local_uri.ends_with("new.mp4") and video.media.accepts(video.media.session_id) and not mirror.player_mode, "Late mirror failure cannot close a newer ordinary video")
	check(mirror._remembered(), "Another source taking over keeps the remembered choice")
	mirror._choice_epoch = 0
	bridge.poll_extra = {"resumable": true, "frames": 1}
	mirror.tick()
	check(not mirror.player_mode and mirror._choice_epoch == 7, "A remembered choice never opens over a video being watched")
	video.close_video()
	mirror.tick()
	check(not mirror.player_mode, "The choice is weighed once per mirror, not when the headset later falls idle")
	mirror._choice_epoch = 0
	mirror.tick()
	check(mirror.player_mode and bridge.live, "A new mirror into an idle headset opens the player by itself")
	bridge.live = false
	mirror.tick()
	check(not mirror.player_mode and mirror._remembered(), "A sender that stops keeps the remembered choice")
	bridge.poll_extra = {}
	DirAccess.remove_absolute(ProjectSettings.globalize_path(owner.settings_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Log.path))
	menu.free(); mirror.close(); mirror.free(); video.free()
	owner.photo.free(); owner.recent_menu.free(); owner.video_menu.free(); owner.airplay_session = null; owner.free()
	await process_frame
	for failure in failures: push_error(failure)
	print("AirPlay normal player: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
