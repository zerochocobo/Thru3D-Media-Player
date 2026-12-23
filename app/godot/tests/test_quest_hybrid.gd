extends SceneTree
const Library := preload("res://scripts/modern_ui/library.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const Hybrid := preload("res://scripts/quest_hybrid.gd")
const I18n := preload("res://scripts/i18n.gd")

class Bridge extends RefCounted:
	var available := true
	var calls := 0
	func can_switch() -> bool: return available and calls == 0
	func busy() -> bool: return calls > 0
	var film := ""
	var returned := ""
	func switch_mode(value: String) -> void: calls += 1; film = value
	func take_film() -> String:
		var value := returned
		returned = ""
		return value

class Video extends RefCounted:
	class Media extends RefCounted:
		var session_id := 7
		var frame_counter := 40
		var playback := {"details": {"audio_track_id": "2", "audio_tracks": [{"id": 1.0}, {"id": 2.0, "external": false}]}}
	class Clock extends RefCounted:
		var duration_ms := 90000
		var at := 61250
		func display_position_ms() -> int: return at
	class Off extends RefCounted:
		var on := false
		func active() -> bool: return on
	class Disc extends RefCounted:
		var playing := -1
		var menu_session := false
	class Recent extends RefCounted:
		var saved := []
		func lookup(uri: String) -> Dictionary: return {"uri": uri} if uri.ends_with("known.mp4") else {}
		func save_progress(uri: String, position: int, duration: int, ended: bool, force: bool) -> bool:
			saved = [uri, position, duration, ended, force]
			return true
	signal changed
	var media := Media.new()
	var control := Clock.new()
	var vr_passthrough := Off.new()
	var disc := Disc.new()
	var recent_files := Recent.new()
	var local_uri := "file:///sdcard/Movies/a.mp4"
	var _layout_basename := "a.mp4"
	var cast_token := 0
	var frame_sequential := false
	var layout := 0
	var swap_eyes := false
	var requested_play := true
	var history_enabled := true
	var resume_override := {}
	var _open_start_ms := 0
	var _waiting_first := false
	var log := []
	func stereo_layout() -> int: return layout
	func checkpoint_playback() -> void: log.append("saved")
	func pause_playback() -> void: requested_play = false; log.append("paused")
	var parked := false
	var exact_start := false
	func park() -> void: parked = true; log.append("parked")
	func unpark(position: int, play: bool) -> void: parked = false; requested_play = play; log.append(["unpark", position, play])
	func seek_absolute(position: int, mode: String) -> bool: log.append([position, mode]); return true
	func _set_backend_playing(_id: int, playing: bool) -> void: log.append(playing)

class Host extends Node:
	var settings := ConfigFile.new()
	var settings_path := "user://test-hybrid.cfg"
	var menu: Node3D
	var playing := false
	var photo_active := false
	var video := Video.new()
	var video_menu: Node3D
	var focused := false
	var opened := []
	var exact := false
	func _input_focused() -> bool: return focused
	func _on_library_chosen(uri: String, title: String) -> void: opened = [uri, title, video.resume_override.duplicate()]; exact = video.exact_start; video.requested_play = true
	func _has_open_media() -> bool: return playing

var checks := 0
var failed := false
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL ", label)
		failed = true

func _initialize() -> void:
	run.call_deferred()

func has_switch(menu: Node3D) -> bool:
	return menu._buttons.any(func(b): return b.target == menu.SWITCH_QUEST_MODE)

func check_row(menu: Node3D, eye: bool) -> void:
	var row := [menu.MUSIC_OPEN, menu.SWITCH_QUEST_MODE]
	if eye: row.append(menu.EYE_SWITCH)
	row.append_array([menu.FOLLOW, menu.TEMP_PASSTHROUGH])
	var previous := Rect2()
	for target in row:
		var found: Array = menu._buttons.filter(func(b): return b.target == target)
		check(found.size() == 1, "one footer action %s" % target)
		if found.size() != 1: continue
		var rect: Rect2 = found[0].rect
		if previous.has_area():
			check(previous.end.x < rect.position.x, "no overlap, correct order")
			check(is_equal_approx(previous.get_center().y, rect.get_center().y), "same row")
		previous = rect

func check_player(host: Host, hybrid: Node, bridge: Bridge, session: Dictionary) -> void:
	var video := host.video
	var bar := Player.new()
	host.video_menu = bar
	bar.quest_hybrid = hybrid
	bar.session_controls_provider = func(): return session
	host.add_child(bar)
	bar.visible = true
	bar.position = Vector3(0, -0.05, -1.4)
	host.playing = true
	for layout in ["classic", "modern"]:
		bar.ui_prefs.layout = layout
		bridge.calls = 0
		for locale in ["zh", "zh_Hant", "ja", "en"]:
			I18n.use(locale)
			for eye in [false, true]:
				session.eye_switch = eye
				bar.refresh()
				var row: Array = [bar.SWITCH_QUEST_MODE] + ([bar.EYE_SWITCH] if eye else []) + [bar.FOLLOW, bar.TEMP_PASSTHROUGH]
				var rects := row.map(func(target): return bar._buttons.filter(func(b): return b.target == target)[0].rect if has(bar, target) else Rect2())
				check(rects.all(func(rect): return rect.has_area()), "player row complete")
				for index in range(1, rects.size()): check(rects[index - 1].end.x < rects[index].position.x, "player row in order")
				for button in bar._buttons:
					if button.target != bar.SWITCH_QUEST_MODE and button.node.visible:
						check(not button.rect.intersects(rects[0]), "clear of player button %s" % button.target)
			session.eye_switch = false
			bridge.calls = 0
			bar.refresh()
			video.requested_play = true
			video.log.clear()
			var switch: Dictionary = bar._buttons.filter(func(b): return b.target == bar.SWITCH_QUEST_MODE)[0]
			var toward: Vector3 = switch.node.global_position.normalized()
			bar.press_pointer("right_hand", Vector3.ZERO, toward, true)
			bar.release_pointer("right_hand", Vector3.ZERO, toward, true)
			check(bridge.calls == 1 and video.log == ["saved", "paused", "parked"], "the film stops here once it moves")
			host.focused = true
			hybrid._process(0.1)
			check(video.parked, "stays parked while leaving")
			bridge.calls = 0
			check(not hybrid.can_switch(bar), "no second switch before the film is back")
			host.focused = false; video.parked = false
			var film: Dictionary = JSON.parse_string(bridge.film)
			bridge.calls = 0
			check(film.uri == video.local_uri and film.name == "a.mp4" and int(film.position_ms) == 61250 and film.playing and int(film.audio) == 2, "film carried")
	bridge.calls = 0
	video.requested_play = true
	for item in [[0, 0, false], [1, 1, false], [2, 2, false], [3, 1, true], [4, 2, true]]:
		video.layout = item[0]
		check(hybrid.playing_film().layout == item[1] and hybrid.playing_film().half == item[2], "3D layout %d" % item[0])
	video.swap_eyes = true
	check(hybrid.playing_film().layout == 0, "exchanged eyes start flat")
	video.swap_eyes = false; video.layout = 0
	video.media.frame_counter = 0; video.control.at = 0; video._open_start_ms = 4000
	check(hybrid.playing_film().position_ms == 4000, "still opening: where it opens")
	video.media.frame_counter = 40; video.control.at = 61250
	video.media.playback.details.audio_tracks[1].external = true
	check(not hybrid.playing_film().has("audio"), "added sound stays")
	for change in [["local_uri", "smb://nas/a.mp4"], ["local_uri", "file:///sdcard/a.ISO"], ["cast_token", 3], ["frame_sequential", true]]:
		var before = video.get(change[0])
		video.set(change[0], change[1])
		bar.refresh_session_controls()
		check(not has(bar, bar.SWITCH_QUEST_MODE), "no switch with %s" % [change])
		video.set(change[0], before)
	video.disc.playing = 1
	check(hybrid.playing_film().is_empty(), "disc stays")
	video.disc.playing = -1
	bar.refresh_session_controls()
	check(has(bar, bar.SWITCH_QUEST_MODE), "switch back with an ordinary film")
	bar.quest_hybrid = null

func has(menu: Node3D, target: int) -> bool:
	return menu._buttons.any(func(b): return b.target == target)

func check_return(host: Host, hybrid: Node, bridge: Bridge) -> void:
	var video := host.video
	var film := {"uri": video.local_uri, "name": "a.mp4", "position_ms": 75000, "duration_ms": 90000, "playing": true, "open": true}
	video.log.clear(); video.requested_play = false
	bridge.returned = JSON.stringify(film)
	hybrid.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	hybrid._process(0.1)
	check(video.log.is_empty(), "waits for the headset")
	host.focused = true
	hybrid._process(0.1)
	check(video.log == [[75000, "exact"]] and video.requested_play and host.opened.is_empty(), "same film goes on")
	hybrid._process(0.1)
	check(video.log.size() == 1, "once")
	video.log.clear(); video.requested_play = false
	hybrid.receive(film.merged({"position_ms": 61300}, true))
	check(video.log == [true] and video.requested_play, "same place needs no seek")
	video.log.clear()
	hybrid.receive(film.merged({"position_ms": 90000, "playing": false, "open": false}, true))
	check(video.log == [[88500, "exact"]] and not video.requested_play, "finished film rests before its end")
	# Its decoder went with the switch.
	for left in [[film, [["unpark", 75000, true]]], [film.merged({"playing": false, "open": false}, true), [["unpark", 75000, false]]], [{}, [["unpark", 61250, false]]]]:
		video.log.clear(); video.parked = true; bridge.returned = JSON.stringify(left[0]) if not left[0].is_empty() else ""
		hybrid._process(0.1); hybrid._process(0.1)
		check(video.log == left[1] and not video.parked, "reopened in place %s" % [left[1]])
	video.log.clear(); video.parked = true
	bridge.returned = JSON.stringify(film.merged({"uri": "file:///sdcard/known.mp4", "open": false}, true))
	hybrid._process(0.1)
	check(video.log == [["unpark", 61250, false]] and video.recent_files.saved[0] == "file:///sdcard/known.mp4", "another film closed in the window: this one waits where it went")
	video.recent_files.saved.clear()
	var other := film.merged({"uri": "file:///sdcard/known.mp4", "name": "known.mp4"}, true)
	hybrid.receive(other.merged({"playing": false}, true))
	check(host.opened == ["file:///sdcard/known.mp4", "known.mp4", {"uri": "file:///sdcard/known.mp4", "position_ms": 75000}], "another film opens at its place")
	check(not video.requested_play and video.resume_override.is_empty() and host.exact and not video.exact_start, "paused there, once")
	host.opened.clear()
	hybrid.receive(other.merged({"open": false}, true))
	check(host.opened.is_empty() and video.recent_files.saved == ["file:///sdcard/known.mp4", 75000, 90000, false, true], "closed film keeps its place")
	video.recent_files.saved.clear(); video.history_enabled = false
	hybrid.receive(other.merged({"open": false}, true))
	check(video.recent_files.saved.is_empty(), "history off")

func run() -> void:
	var host := Host.new()
	root.add_child(host)
	var menu := Library.new()
	host.menu = menu
	menu.experience._catalog.clear()
	menu.catalog = Demo.Catalog.new()
	host.add_child(menu)
	menu.visible = true
	menu.position = Vector3(0, -0.05, -1.4)
	menu.set_process(false)
	var session := {"eye_switch": false, "passthrough_visible": true, "attic_settings": true, "seat_posture": "sit"}
	menu.session_controls_provider = func(): return session
	menu.refresh()
	check(not has_switch(menu), "absent without bridge")
	var bridge := Bridge.new()
	var hybrid := Hybrid.new(host, bridge)
	menu.quest_hybrid = hybrid
	host.add_child(hybrid)
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		for locale in ["zh", "zh_Hant", "ja", "en"]:
			I18n.use(locale)
			bridge.calls = 0
			session.eye_switch = false
			menu.refresh()
			check_row(menu, false)
			session.eye_switch = true
			menu.refresh_session_controls()
			check_row(menu, true)
			menu.music_quick.expanded = true
			menu.refresh_music_quick_controls()
			check_row(menu, true)
			menu.music_quick.expanded = false
			menu.refresh_music_quick_controls()
			session.eye_switch = false
			menu.refresh_session_controls()
			var buttons := menu._buttons.filter(func(b): return b.target == menu.SWITCH_QUEST_MODE)
			check(buttons.size() == 1, "one switch")
			if buttons.size() != 1: continue
			var button: Dictionary = buttons[0]
			var label: Label3D = button.node.get_child(0)
			check(label.text.is_empty(), "icon only")
			check(menu._tips[menu.SWITCH_QUEST_MODE] == I18n.t("Window mode"), "destination")
			var center: Vector3 = button.node.global_position
			var hit := menu.ray_hit(Vector3.ZERO, center.normalized())
			check(hit.get("target") == menu.SWITCH_QUEST_MODE, "ray hit")
			menu.press_pointer("right_hand", Vector3.ZERO, center.normalized(), true)
			menu.release_pointer("right_hand", Vector3.ZERO, center.normalized(), true)
			check(bridge.calls == 1, "one switch on input")
			check(not has_switch(menu), "hidden while switching")
			menu._activate_footer(menu.SWITCH_QUEST_MODE)
			check(bridge.calls == 1, "no repeat during switch")
	bridge.calls = 0
	bridge.available = false
	menu.refresh()
	check(not has_switch(menu), "no unsupported switch")
	menu._activate_footer(menu.SWITCH_QUEST_MODE)
	check(bridge.calls == 0, "no unsupported dispatch")
	bridge.available = true
	menu.refresh_session_controls()
	check(has_switch(menu), "available after refresh")
	host.playing = true
	menu.refresh_session_controls()
	check(not has_switch(menu), "hidden during playback")
	check(is_equal_approx(menu.music_quick.anchor.x, menu.MUSIC_ENTRY_X), "restore music")
	menu._activate_footer(menu.SWITCH_QUEST_MODE)
	check(bridge.calls == 0, "stale click ignored during playback")
	host.playing = false
	menu.section = menu.Section.LOCAL
	menu.refresh()
	check(not has_switch(menu), "home only")
	menu.section = menu.Section.RECENT
	check_player(host, hybrid, bridge, session)
	check_return(host, hybrid, bridge)
	menu.quest_hybrid = null
	hybrid.free()
	host.free()
	print("Quest hybrid checks=", checks, " failed=", failed)
	quit(1 if failed else 0)
