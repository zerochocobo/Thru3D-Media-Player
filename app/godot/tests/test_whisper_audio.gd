extends SceneTree

const Video := preload("res://scripts/mpv_video_display.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Memory := preload("res://scripts/file_whisper_memory.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var calls: Array = []
	var serial := 0
	var session := 0
	var accepted := true
	var usb_id := ""
	func mpv_file_audio_identity(_id: int) -> String: return usb_id
	var percent := 40.0
	var volume_serial := 0
	var applied_serial := 0
	var requested := 40.0
	var writable := true
	var available := true
	var write_ok := true
	var writes: Array = []
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth: bool = false, _tb: bool = false, _exact: bool = false) -> int:
		session += 1; return session
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(id: int, play: bool) -> void: calls.append(["play", id, play])
	func set_mpv_audio(id: int, track: int, volume: float, muted: bool) -> bool:
		calls.append(["audio", id, track, volume, muted]); return true
	func set_mpv_file_audio(id: int, step: int, enhanced: bool) -> int:
		calls.append(["file", id, step, enhanced]); serial += 1; return serial if accepted else 0
	func system_media_volume() -> String:
		return JSON.stringify({"available":available, "writable":writable, "percent":percent, "muted":percent == 0, "write_serial":applied_serial, "write_ok":write_ok})
	func set_system_media_volume(value: float, show_ui: bool) -> int:
		volume_serial += 1; requested = value; writes.append([value, show_ui]); return volume_serial
	func restore_legacy_media_volume(value: float) -> int: return set_system_media_volume(value, false)
	func finish_write() -> void:
		applied_serial = volume_serial
		if write_ok and writable: percent = snappedf(requested, 5.0)

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func ack(video: Node, host: RefCounted, level: int, error: String = "") -> void:
	video._confirm_audio_whisper({"whisper_serial": host.serial, "whisper_level": level, "file_volume_step": video.file_volume_step, "whisper_error": error})

func tap(menu: Node3D, target: int) -> bool:
	for button in menu._buttons:
		if button.target != target: continue
		var point: Vector3 = button.node.global_position + menu.global_basis.z * 0.3
		var result: bool = menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
		menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
		return result
	return false

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/system-volume-boost/godot-%d" % Time.get_ticks_usec())
	var video := Video.new()
	video.whisper_memory = Memory.new(directory)
	video.mode_memory.directory = directory.path_join("modes")
	video.track_memory.directory = directory.path_join("tracks")
	video.recent_files.directory = directory.path_join("recent")
	video.subtitle_timing.directory = directory.path_join("subtitles")
	video.audio_timing.directory = directory.path_join("audio")
	video.bookmark_store = preload("res://scripts/bookmark_store.gd").new(directory.path_join("bookmarks"))
	root.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host
	video.system_volume.restore_path = directory.path_join("volume_before_boost.json")
	var main := Main.new(); main.video = video
	main.settings.set_value("audio", "volume", 13.0); main.settings.set_value("audio", "muted", true)
	var global_before := main.settings.encode_to_text()
	main._restore_audio_preferences()
	check(video.audio_volume == 40 and not video.audio_muted and host.writes.is_empty(), "Startup reads real system volume instead of old application preferences")
	check(video.open_local("smb://server/Movies/quiet.mp4", "quiet.mp4"), "Open production video controller")
	check(video.set_audio_options(-1, 40, false) and host.calls.back() == ["audio", video.media.session_id, -1, 100.0, false], "MPV always uses unity gain; track setup cannot set system volume")
	check(host.writes.is_empty() and video.audio_whisper == 0, "Opening a video neither writes system volume nor enables boost")
	check(video.set_volume_level(37), "Slider queues system volume change")
	check(video.audio_volume == 40 and host.writes.back() == [37.0,true], "Request uses system overlay and waits for actual quantized observation")
	host.finish_write(); video.system_volume.poll(true)
	check(video.audio_volume == 35, "Slider reads actual supported system steps")
	var writes := host.writes.size(); host.percent = 70; video.system_volume.poll(true)
	check(video.audio_volume == 70 and host.writes.size() == writes, "Headset buttons/system panel update slider without feedback writes")
	var menu := Menu.new()
	menu.state_provider = func(): return {"has_video":true, "source_uri":video.local_uri, "audio_session":video.media.session_id, "audio_available":true, "whisper_available":true, "audio_whisper":video.audio_whisper, "volume":video.system_volume.level(), "file_volume_step":video.file_volume_step, "muted":video.audio_muted, "playing":false}
	menu.file_audio_requested.connect(main._on_file_audio); menu.volume_requested.connect(main._on_menu_volume)
	video.changed.connect(menu.refresh_values)
	root.add_child(menu); menu.toggle(); menu._volume_open = true; menu.refresh()
	check(not menu._buttons.any(func(b): return b.target in [100,107,108,menu.PIP,menu.BookmarkMenu.LIST]), "No hidden controls behind volume")
	check(menu._volume_fill.position.y > menu._backdrop.position.y + menu._backdrop.mesh.size.y / 2, "Volume clears the transport")
	check(tap(menu, menu.VOLUME_CLOSE) and not menu._volume_open and menu._buttons.any(func(b): return b.target == 100), "Close restores upper actions")
	menu._activate(109)
	var toggle: int = menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].get("key") == "quiet_boost")[0]
	var spot: Vector3 = menu._buttons.filter(func(b): return b.target == toggle)[0].node.global_position
	var old := video.local_uri
	for expected in [1, 0, 1]:
		check(tap(menu, toggle) and video.audio_whisper == expected, "Switch toggles at fixed point")
		check(spot.is_equal_approx(menu._buttons.filter(func(b): return b.target == toggle)[0].node.global_position) and host.writes.size() == writes, "No second-press volume trap")
	check(video.whisper_memory.lookup(old).is_empty(), "Wait for confirmation")
	video._on_state(video.media.session_id + 1, JSON.stringify({"state":"playing","details":{"whisper_serial":host.serial,"whisper_level":1}}))
	check(video.whisper_memory.lookup(old).is_empty(), "Reject old session")
	ack(video, host, 1)
	check(video.whisper_memory.lookup(old) == {"enabled":true,"step":0}, "Store effect independently")
	var slider: Dictionary = menu.choices.sliders[menu._file_audio_target]
	var point: Vector3 = slider.node.to_global(Vector3(slider.left + slider.width, 0, 0.3))
	check(menu.press_pointer("left_hand", point, -menu.global_basis.z, true), "Real file slider press")
	check(video.file_volume_step == 100 and host.writes.size() == writes, "5x preview does not write system")
	ack(video, host, 1)
	check(video.whisper_memory.lookup(old).step == 0, "Confirmed preview does not save")
	var preview := host.serial
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
	check(host.serial == preview and video.whisper_memory.lookup(old).step == 100, "Owner release reuses a confirmed preview")
	video.set_file_audio(50, true, false)
	preview = host.serial
	video.set_file_audio(50, true)
	check(host.serial == preview and video.whisper_memory.lookup(old).step == 100, "Release can mark an outstanding preview for persistence")
	ack(video, host, 1)
	check(video.whisper_memory.lookup(old).step == 50, "Late preview confirmation saves only after release")
	var reset: int = menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].kind == "reset")[0]
	check(tap(menu, reset) and video.file_volume_step == 0, "Reset to unity")
	ack(video, host, 1)
	check(tap(menu, toggle), "Disable effect")
	ack(video, host, 0)
	check(video.whisper_memory.lookup(old).is_empty(), "Neutral settings remove the record")
	video.set_file_audio(-100, true); ack(video, host, 1)
	check(video.change_volume(90) and host.requested == 100, "Enhanced shortcut stops at system max")
	host.finish_write(); video.system_volume.poll(true)
	check(not video.set_volume_level(101) and not video.set_volume_level(NAN), "No yellow range")
	host.percent = 55; video.system_volume.poll(true)
	check(video.file_volume_step == -100 and video.audio_whisper == 1, "Physical decrease keeps file controls")
	check(video.toggle_mute(), "System mute")
	host.finish_write(); video.system_volume.poll(true)
	writes = host.writes.size()
	video.set_file_audio(100, false)
	video._confirm_audio_whisper({"whisper_serial":host.serial-1, "whisper_level":1,"file_volume_step":-100})
	check(video.file_volume_step == 100 and video._whisper_command > 0, "Stale native acknowledgement ignored")
	var session := video.media.session_id
	video.open_local("file:///other.mp4", "other.mp4")
	main._on_file_audio(100, true, old, session, true)
	check(video.file_volume_step == 0 and video.audio_whisper == 0 and video.audio_muted, "New source starts neutral and stays muted")
	video.open_local(old, "quiet.mp4")
	main._on_file_audio(100, true, old, session, true)
	check(video.file_volume_step == -100 and video.audio_whisper == 1, "Restored only confirmed choices, not old session")
	video._set_backend_playing(video.media.session_id, true)
	check(host.calls[-2] == ["file",video.media.session_id,-100,true] and host.calls.back() == ["play",video.media.session_id,true], "Attenuation submitted before unpause")
	ack(video,host,1)
	video._reopen_at(0, false)
	check(video.file_volume_step == -100 and video._whisper_restore_pending and video.audio_muted, "Reopen retains live attenuation and mute")
	check(host.writes.size() == writes, "No system write on any close or reopen")
	video.set_file_audio(5, true)
	ack(video,host,0,"whisper_filter_unavailable")
	check(video.whisper_memory.lookup(old).step == -100, "Failure leaves disk intact")
	host.accepted = false
	check(not video.set_file_audio(10,true), "Immediate rejection")
	host.accepted = true
	check(not video.set_file_audio(101,false) and not video.set_file_audio(-101,false), "Reject invalid gains")
	host.usb_id = "usb://stable/" + "a".repeat(64) + "/Movies/quiet.mp4"
	check(video.whisper_memory.store_mix(host.usb_id, false, -100), "Save attenuation from another USB session")
	video.open_local("usb://other-session/lun/Movies/quiet.mp4", "quiet.mp4")
	host.accepted = false
	video._set_backend_playing(video.media.session_id, true)
	check(host.calls.back() == ["file", video.media.session_id, -100, false] and video._file_audio_resume, "USB stable identity resolves before unpause and waits for host")
	host.accepted = true
	video._set_backend_playing(video.media.session_id, true)
	check(host.calls[-2] == ["file", video.media.session_id, -100, false] and host.calls.back() == ["play",video.media.session_id,true], "USB sends cut before first buffer")
	ack(video, host, 0)
	var bindings := preload("res://scripts/controller_bindings.gd").new()
	check(bindings.bindings("file_volume_up").is_empty() and bindings.bindings("file_volume_down").is_empty(), "File keys opt in")
	main._execute_shortcut("file_volume_up")
	check(video.file_volume_step == -95 and video.audio_muted and host.writes.size() == writes, "File shortcut leaves system mute intact")
	main._execute_shortcut("file_volume_down")
	check(video.file_volume_step == -100 and host.writes.size() == writes, "Lower file shortcut never writes to system")
	var restore_path: String = video.system_volume.restore_path
	for case in [[100.0, true, "A start still at the boosted maximum puts back the level left on disk"],
			[0.0, false, "A muted headset stays silent"], [70.0, false, "A start at another level keeps it: the user chose it since"]]:
		var file := FileAccess.open(restore_path, FileAccess.WRITE); file.store_string(JSON.stringify({"percent": 30})); file.close()
		host.percent = case[0]; writes = host.writes.size()
		var restarted := preload("res://scripts/system_video_volume.gd").new(video)
		restarted.restore_path = restore_path
		restarted.poll(true)
		check((host.writes.size() == writes + 1 and host.writes.back() == [30.0, false]) == case[1] and (host.writes.size() == writes) != case[1] and not FileAccess.file_exists(restore_path), case[2])
	host.percent = 55; video.system_volume.poll(true)
	writes = host.writes.size(); host.writable = false; video.system_volume.poll(true)
	check(not video.set_volume_level(30) and host.writes.size() == writes, "Read-only/fixed system volume cannot pretend to change")
	host.writable = true; host.available = false; video.system_volume.poll(true)
	check(not video.set_volume_level(30), "Unavailable system backend disables volume writes")
	host.available = true; video.system_volume.poll(true)
	check(main.settings.encode_to_text() == global_before and main._audio_save_after == 0, "System volume and per-video boost never overwrite legacy default configuration")
	var store := Memory.new(directory); store.load_saved()
	check(store.lookup(old) == {"enabled":true,"step":-100}, "Survives restart")
	check(store.remember("file:///legacy.mp4", {"level":2}) and store.lookup("file:///legacy.mp4") == {"enabled":true,"step":-100}, "Legacy strong preset migrates conservatively")
	check(store.remember("file:///old.mp4", {"enabled":false,"boost":50}) and store.lookup("file:///old.mp4").step == 0, "Inactive bookmark never restores gain")
	check(not store.remember("file:///bad.mp4", {"enabled":true,"step":NAN}) and not store.remember("file:///bad.mp4", {"enabled":true,"step":101}), "Reject malformed gain")
	for i in 1001: store.remember("file:///large%d.mp4" % i, {"enabled":false,"step":i % 100 + 1})
	check(store.entries.size() == 1000 and store.save(), "Full original audio bank spills into pages")
	store = Memory.new(directory); store.load_saved()
	check(store.lookup("file:///large0.mp4").get("step") == 1 and store.lookup("file:///large1000.mp4").get("step") == 1, "Audio preferences beyond 1000 survive restart without eviction")
	check(store.store_mix("file:///large1000.mp4", false, 0), "Reset a paged audio preference")
	store.load_saved()
	check(store.lookup("file:///large1000.mp4").is_empty(), "Paged audio reset survives restart")
	Privacy.configure(Privacy.NONE)
	check(store.remember("file:///private.mp4", {"enabled":true,"step":12}), "Disabling history leaves enhancement memory independent")
	Privacy.configure_file_settings(Privacy.NONE)
	check(not store.remember("file:///private.mp4", {"enabled":true,"step":13}), "Enhancement persistence honors the per-file settings policy")
	Privacy.configure_file_settings(Privacy.ALL)
	Privacy.configure(Privacy.ALL)
	menu.free(); video.free(); main.free()
	print("Whisper audio: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
