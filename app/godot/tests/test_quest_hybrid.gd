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
	var head_led := false # PICO OS 6
	func follows_head() -> bool: return head_led
	var film := ""
	var returned := ""
	func switch_mode(value: String) -> void: calls += 1; film = value
	var questions := 0
	var silent := false # the window has not answered yet
	func ask_window() -> void: questions += 1
	func asking() -> bool: return silent
	func take_film() -> String:
		var value := returned
		returned = ""
		return value

class Video extends RefCounted:
	class Media extends RefCounted:
		var session_id := 7
		var frame_counter := 40
		var format := {}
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
		var all := {}
		func save_progress(uri: String, position: int, duration: int, ended: bool, force: bool) -> bool:
			saved = [uri, position, duration, ended, force]
			all[uri] = [position, ended]
			return true
	class Subtitles extends RefCounted:
		var requested_track := 0
		var requested_delay := 0.0
	signal changed
	var geometry := 0
	var global_position := Vector3(0, 0, -3)
	class Sound extends RefCounted:
		var preference := "surround"
		var choice := "surround"
	var film_sound := Sound.new()
	var subtitles := Subtitles.new()
	var subtitle_auto_load := true
	var track_preferences := {"subtitle_language": "ja", "subtitle_language_second": "zh"}
	var _subtitle_auto_pending := true
	var _track_restore := {}
	var _subtitle_load_request := 0
	var refuse_subtitle := false
	func set_subtitle_track(id: int) -> bool:
		if refuse_subtitle: return false
		log.append(["subtitle", id]); return true
	func select_subtitle_file(name: String) -> bool: log.append(["file", name]); return true
	func select_subtitle_uri(uri: String) -> bool: log.append(["address", uri]); return true
	var media := Media.new()
	var control := Clock.new()
	var vr_passthrough := Off.new()
	var disc := Disc.new()
	var recent_files := Recent.new()
	var local_uri := "file:///sdcard/Movies/a.mp4"
	var _layout_basename := "a.mp4"
	var cast_token := 0
	var _web_handoff := false
	const DepthStrength := preload("res://scripts/depth_strength.gd")
	const DepthEyes := preload("res://scripts/depth_eyes.gd")
	var mirrored := Vector2i.ZERO
	func active_mirror() -> Vector2i: return mirrored
	var preferred_depth_strength := 0.5
	func set_depth_strength(value: float) -> bool: depth_strength = value; log.append(["strength", value]); return true
	func _remember_mode() -> void: log.append("remembered")
	var frame_sequential := false
	var insta360 := false
	func insta360_recording() -> bool: return insta360
	var spatial := false
	func is_spatial_video() -> bool: return spatial
	var _multiview_uri := ""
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
	var depth_requested := false
	var depth_strength := 0.5
	var depth_position := 10.0
	var depth_foreground := 0.0
	func set_depth(on: bool) -> bool: depth_requested = on; log.append(["depth", on]); return true
	var parked := false
	var exact_start := false
	func park() -> void: parked = true; log.append("parked")
	func unpark(position: int, play: bool, depth: Variant = null) -> void:
		if depth != null: depth_requested = depth
		parked = false; requested_play = play; log.append(["unpark", position, play])
	func seek_absolute(position: int, mode: String) -> bool: log.append([position, mode]); return true
	func _set_backend_playing(_id: int, playing: bool) -> void: log.append(playing)

class Shelf extends Node3D:
	var active := true
	var uri := "file:///sdcard/a.epub"
	var carries := true
	var font := 3
	var platform: Object
	var log := []
	class Voice extends RefCounted:
		var log: Array
		func stop() -> void: log.append("quiet")
	var narration := Voice.new()
	class Ring extends Node3D:
		var section := -1
		var refreshed := 0
		var touched := 0
		func refresh() -> void: refreshed += 1
		func touch() -> void: touched += 1
		func dismiss() -> void: visible = false
	var bar := Ring.new()
	func _init() -> void: narration.log = log; bar.visible = false; add_child(bar)
	func desk(_plugin: Object) -> Dictionary: return {"size": font, "history": "all"}
	func places(_limit: int) -> Dictionary: return {"file:///sdcard/a.epub": "1/2/3", "usb://1/b.epub": "2/0/0", "smb://n/c.epub": "3/0/0"}
	func can_carry() -> bool: return active and carries
	func carried() -> Dictionary: return {"uri": uri, "name": "a.epub", "at": "1/2/3", "reading": true}
	func comic_reader_release() -> void: log.append("released")
	func adopt(back: Dictionary) -> void: font = int(back.get("size", font)); log.append("adopted")
	func resume(back: Dictionary, laid: int) -> void: log.append([back.at, back.get("reading", false), laid, font])
	func keep_place(path: String, at: String, named: String = "") -> void: log.append([path, at] if named in ["", "a.epub"] else [path, at, named])

class Host extends Node:
	class Late extends RefCounted:
		var needed := []
		func need(part: String) -> void: needed.append(part)
	class Sticks extends RefCounted:
		func suspend() -> void: pass
	var _late := Late.new()
	var stick_controls := Sticks.new()
	var book: Node3D
	var platform_plugin: Object
	var read := []
	var recent_menu: Node3D
	func _open_book(uri: String, title: String, from: Dictionary) -> void: read = [uri, title, from.at]
	var settings := ConfigFile.new()
	var settings_path := "user://test-hybrid.cfg"
	var menu: Node3D
	var playing := false
	var photo_active := false
	var video := Video.new()
	class Ears extends RefCounted:
		var ears := "standard"
	var sound_ears := Ears.new()
	var video_menu: Node3D
	var focused := false
	var opened := []
	var xr_camera := XRCamera3D.new()
	var layers := [OpenXRCompositionLayerQuad.new(), OpenXRCompositionLayerQuad.new()]
	func _init() -> void:
		xr_camera.cull_mask = 5
		for node in [xr_camera] + layers: add_child(node)
	func _depth_render_mode() -> String: return "stretch"
	func _depth_backend() -> String: return "cpu"
	var exact := false
	class Pages extends RefCounted:
		var context := {}
	var playback_mode := "sequence"
	var video_queue: Array[Dictionary] = []
	var video_queue_pages := Pages.new()
	var listed: Array[Dictionary] = [] # what the library shows when a film opens
	func _input_focused() -> bool: return focused
	func _on_library_chosen(uri: String, title: String) -> void: opened = [uri, title, video.resume_override.duplicate()]; exact = video.exact_start; video.requested_play = true; video_queue.assign(listed)
	func _has_open_media() -> bool: return playing
	var eyes := ""
	func _set_depth_eyes(value: Variant) -> void: eyes = value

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

## the tilt slider's reset button had the window switch's number, was removed in its
## place, and the next press on the slider crashed a release build.
func check_tilt(menu: Node3D, session: Dictionary, press: bool = true) -> void:
	var numbers := {menu.VIEW_TILT + 1: "VIEW_TILT + 1"}
	var constants: Dictionary = load("res://scripts/ray_menu.gd").get_script_constant_map()
	for name in constants:
		if not constants[name] is int or constants[name] > -1001 or constants[name] < -1999: continue
		check(not numbers.has(constants[name]), "%s has a number of its own, not that of %s" % [name, numbers.get(constants[name], "")])
		numbers[constants[name]] = name
	var before := session.duplicate()
	session.merge({"cinema_visible": true, "seat_posture": "sit", "cinema_tilt": 0}, true)
	menu.refresh()
	menu._activate_footer(menu.SEAT_POSTURE)
	menu.refresh_session_controls()
	check(has_switch(menu), "window switch beside the open tilt slider")
	var fields: RefCounted = menu._tilt_fields
	check(fields.sliders.has(menu.VIEW_TILT) and fields.targets.size() == 2, "tilt slider and its reset button")
	var used := {}
	for button in menu._buttons:
		check(not used.has(button.target), "one button for %s" % button.target)
		used[button.target] = true
	if fields.sliders.has(menu.VIEW_TILT):
		var slider: Dictionary = fields.sliders[menu.VIEW_TILT]
		check(is_instance_valid(slider.reset.node) and not slider.reset.node.is_queued_for_deletion(), "reset button still there")
		if press and is_instance_valid(slider.reset.node):
			var toward: Vector3 = slider.node.global_position.normalized()
			menu.press_pointer("right_hand", Vector3.ZERO, toward, true)
			check(fields.capture.get("target") == menu.VIEW_TILT and slider.label.text != "0°", "the slider moves: %s" % slider.label.text)
			menu.release_pointer("right_hand", Vector3.ZERO, toward, true)
	menu._activate_footer(menu.SEAT_POSTURE)
	session.clear()
	session.merge(before)
	menu.refresh()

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
		for locale in I18n.ids():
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
			if locale == "en": check_tilt(bar, session)
			video.requested_play = true
			video.log.clear()
			var switch: Dictionary = bar._buttons.filter(func(b): return b.target == bar.SWITCH_QUEST_MODE)[0]
			var toward: Vector3 = switch.node.global_position.normalized()
			bar.press_pointer("right_hand", Vector3.ZERO, toward, true)
			bar.release_pointer("right_hand", Vector3.ZERO, toward, true)
			leave_dark(host, hybrid, bridge)
			check(bridge.calls == 1 and video.log == ["saved", "paused", "parked"], "the film stops here once it moves")
			host.focused = true
			hybrid._process(0.1)
			check(video.parked, "stays parked while leaving")
			bridge.calls = 0
			check(not hybrid.can_switch(bar), "no second switch before the film is back")
			check(bridge.questions == 0, "the window is left alone while it opens")
			host.focused = false; video.parked = false
			var film: Dictionary = JSON.parse_string(bridge.film)
			bridge.calls = 0
			check(film.uri == video.local_uri and film.name == "a.mp4" and int(film.position_ms) == 61250 and film.playing and int(film.audio) == 2, "film carried")
			check(film.depth == false and is_equal_approx(film.depth_view.strength, 0.5) and is_equal_approx(film.depth_view.convergence, 0.32)
				and film.depth_view.stretch and film.depth_view.steady and film.depth_view.fade and int(film.depth_view.motion) == 3 and film.depth_view.cpu and film.depth_view.own and int(film.depth_view.eyes) == 0, "2D to 3D settings carried")
			video.DepthEyes.current = "left"
			check(int(hybrid._depth_view().eyes) == 1, "the eye that moves is carried")
			video.mirrored = Vector2i(1, 0)
			check(int(hybrid._depth_view().eyes) == 1, "the window shows a flipped film as it is, so the viewer's eye stays the same")
			video.mirrored = Vector2i.ZERO; video.DepthEyes.current = "both"
			check(film.subtitle_rule.auto and film.subtitle_rule.order == ["ja", "zh"] and film.subtitle_rule.reading is String, "subtitle settings carried")
			check(film.colors.size() == 12 and film.colors.values().all(func(hex): return hex.length() == 6 and hex.is_valid_hex_number()) and film.colors.panel == Hybrid.UiTheme.color("panel").to_html(false), "colours carried")
	check_sound_sent(host, hybrid, bridge, bar)
	bridge.calls = 0
	video.requested_play = true
	for item in [[0, 0, false], [1, 1, false], [2, 2, false], [3, 1, true], [4, 2, true]]:
		video.layout = item[0]
		check(hybrid.playing_film().layout == item[1] and hybrid.playing_film().half == item[2], "3D layout %d" % item[0])
		video.depth_requested = true
		check(hybrid.playing_film().depth == (item[0] == 0), "2D to 3D of a flat film only")
		video.depth_requested = false
	video.swap_eyes = true
	check(hybrid.playing_film().layout == 0, "exchanged eyes start flat")
	check(hybrid.playing_film().packed == 2, "a window with one eye still knows how they are packed")
	video.swap_eyes = false
	check_pairs_sent(video, hybrid)
	video.layout = 0
	video.media.frame_counter = 0; video.control.at = 0; video._open_start_ms = 4000
	check(hybrid.playing_film().position_ms == 4000, "still opening: where it opens")
	video.media.frame_counter = 40; video.control.at = 61250
	video.media.playback.details.audio_tracks[1].external = true
	check(not hybrid.playing_film().has("audio"), "added sound stays")
	check_subtitles_sent(video, hybrid)
	for uri in ["smb://nas/a.mp4", "cloud://id/a.mp4", "medialib://nas/scene/7", "http://192.168.1.2:8200/MediaItems/1.mp4"]:
		var here := video.local_uri
		video.local_uri = uri
		check(hybrid.playing_film().uri == uri, "a network film goes along %s" % uri)
		video.local_uri = here
	for change in [["local_uri", "webvideo://capture/1"], ["local_uri", "https://a/b.mp4"], ["local_uri", "usb://1/a.mp4"], ["local_uri", "cloud://hidden115-1/a.mp4"], ["_web_handoff", true],
		["local_uri", "file:///sdcard/a.ISO"], ["_layout_basename", "a.iso"], ["cast_token", 3], ["insta360", true]]:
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
	check_head_led(host, hybrid, bridge)
	bar.quest_hybrid = null

## The settings, and what was chosen for the film itself. The scene stays behind: there its speakers are the ring.
func check_sound_sent(host: Host, hybrid: Node, bridge: Bridge, bar: Node3D) -> void:
	for item in [["surround", "surround", "standard", true, true, 0], ["stereo", "surround", "h11", false, true, 1], ["surround", "stereo", "h14", true, false, 4], ["scene", "scene", "h12", true, true, 2]]:
		host.video.film_sound.preference = item[0]; host.video.film_sound.choice = item[1]; host.sound_ears.ears = item[2]
		bridge.calls = 0
		hybrid.switch_mode(bar)
		leave_dark(host, hybrid, bridge)
		var film: Dictionary = JSON.parse_string(bridge.film)
		check(film.sound.around == item[3] and int(film.sound.ears) == item[5], "sound settings carried %s" % [item])
		check(film.around == item[4], "the film's own surround choice carried %s" % [item])
		host.focused = false; host.video.parked = false
	host.video.film_sound.preference = "surround"; host.video.film_sound.choice = "surround"; host.sound_ears.ears = "standard"
	bridge.calls = 0

## Two views joined while decoding: the window must not cut the picture of one view in two.
func check_pairs_sent(video: Video, hybrid: Node) -> void:
	video.layout = 1
	var plain: Dictionary = hybrid.playing_film()
	check(not plain.paired and not plain.sequential and not plain.swapped, "a side-by-side file is no decoder's pair")
	video.media.format = {"stereo_mode": "sbs2l"}
	check(not hybrid.playing_film().paired, "nor is one whose container says so")
	video.media.format = {"stereo_mode": "sbsl"}
	check(hybrid.playing_film().paired and hybrid.playing_film().layout == 1, "MVC")
	video.media.format = {}
	video.spatial = true
	check(hybrid.playing_film().paired, "spatial video")
	video.swap_eyes = true
	check(hybrid.playing_film().paired and hybrid.playing_film().layout == 0, "with exchanged eyes flat")
	video.swap_eyes = false; video.spatial = false
	video._multiview_uri = video.local_uri
	check(hybrid.playing_film().paired, "both views from the headset's decoder")
	video._multiview_uri = ""
	video.frame_sequential = true
	for swap in [false, true]:
		video.swap_eyes = swap
		var film: Dictionary = hybrid.playing_film()
		check(film.paired and film.sequential and film.layout == 1 and film.swapped == swap, "alternating frames keep their eyes, exchanged: %s" % swap)
	video.frame_sequential = false; video.swap_eyes = false

func check_subtitles_sent(video: Video, hybrid: Node) -> void:
	var tracks := [{"id": 1.0, "external": false}, {"id": 2.0, "external": true, "title": "a.srt", "source_file": "a.srt", "encoding": "Big5"},
		{"id": 3.0, "external": true, "title": "Found.srt", "source_uri": "substore://local/x.srt", "source_file": "x.srt"}, {"id": 4.0, "external": true}]
	video.media.playback.details.subtitle_tracks = tracks
	check(not hybrid.playing_film().has("subtitle"), "no subtitle yet: the window looks itself")
	video._subtitle_auto_pending = false
	check(hybrid.playing_film().subtitle == {"id": 0}, "switched off stays off")
	video._track_restore = {"subtitle": {"id": 1}}
	check(not hybrid.playing_film().has("subtitle"), "a remembered one still loading is not off")
	video._track_restore = {}; video.subtitles.requested_delay = 1.5
	for item in [[1, {"id": 1, "delay": 1.5}], [2, {"id": 2, "delay": 1.5, "source": "a.srt", "title": "a.srt", "encoding": "Big5"}],
		[3, {"id": 3, "delay": 1.5, "source": "substore://local/x.srt", "title": "Found.srt", "encoding": "auto"}]]:
		video.subtitles.requested_track = item[0]
		check(hybrid.playing_film().subtitle == item[1], "subtitle %d carried" % item[0])
	for id in [4, 9, -1]:
		video.subtitles.requested_track = id
		check(not hybrid.playing_film().has("subtitle"), "nameless subtitle %d" % id)
	video.subtitles.requested_track = 0; video.subtitles.requested_delay = 0.0; video._subtitle_auto_pending = true

func check_subtitles_back(host: Host, hybrid: Node, film: Dictionary) -> void:
	var video := host.video
	for item in [[{"id": 0, "source": ""}, ["subtitle", 0]], [{"id": 1.0, "source": ""}, ["subtitle", 1]], [{"id": 0, "source": "a.srt"}, ["subtitle", 2]],
		[{"id": 0, "source": "substore://local/x.srt"}, ["subtitle", 3]], [{"id": 0, "source": "b.ass"}, ["file", "b.ass"]], [{"id": 0, "source": "substore://local/y.srt"}, ["address", "substore://local/y.srt"]]]:
		video.parked = true; video.log.clear()
		hybrid.receive(film.merged({"subtitle": item[0]}))
		video.log.clear()
		var details: Dictionary = video.media.playback.details
		video.media.playback.details = {}
		hybrid._process(0.1)
		check(video.log.is_empty(), "waits for the film to open")
		video.media.playback.details = details; video.refuse_subtitle = true
		hybrid._process(0.1)
		video.refuse_subtitle = false
		for frame in 3: hybrid._process(0.1)
		check(video.log == [item[1]], "subtitle of the window, once %s %s" % [item, video.log])
	video.parked = true
	hybrid.receive(film.merged({"subtitle": {"id": 1, "source": ""}}))
	video.log.clear()
	var uri := video.local_uri
	video.local_uri = "file:///sdcard/other.mp4"
	hybrid._process(0.1)
	video.local_uri = uri
	hybrid._process(0.1)
	check(video.log.is_empty() and hybrid.subtitle.is_empty(), "another film was opened meanwhile")

func check_depth_back(host: Host, hybrid: Node, film: Dictionary) -> void:
	var video := host.video
	for on in [true, false]:
		video.parked = true; video.log.clear()
		hybrid.receive(film.merged({"depth": on}))
		check(video.log == [["unpark", 75000, true]] and video.depth_requested == on, "opens the way it was watched there")
		video.log.clear()
		for frame in 3: hybrid._process(0.1)
		check(video.log.is_empty() and hybrid.depth.is_empty(), "once")
	# The strength chosen there holds here too, for this film and the next ones.
	video.parked = true; video.depth_requested = true; video.log.clear()
	hybrid.receive(film.merged({"depth_strength": 1.2}))
	for frame in 3: hybrid._process(0.1)
	check(video.log == [["unpark", 75000, true], ["strength", 1.2], "remembered"] and is_equal_approx(video.preferred_depth_strength, 1.2)
		and is_equal_approx(host.settings.get_value("video", "depth_strength"), 1.2), "strength of the window %s" % [video.log])
	video.parked = true; video.log.clear()
	hybrid.receive(film.merged({"depth": false, "depth_strength": 9.0}))
	for frame in 3: hybrid._process(0.1)
	check(video.log == [["unpark", 75000, true]] and is_equal_approx(video.preferred_depth_strength, 3.0), "not on a film that is flat now")
	video.depth_strength = 0.5; video.preferred_depth_strength = 0.5; video.log.clear()
	host.playing = false
	hybrid.receive(film.merged({"depth": true}))
	video.media.frame_counter = 0
	hybrid._process(0.1)
	check(video.log.is_empty(), "another film first reads its own memory")
	video.media.frame_counter = 40
	hybrid._process(0.1); hybrid._process(0.1)
	check(video.log == [["depth", true]], "then it converts")
	video.depth_requested = false; host.playing = true; host.opened = []; video.log.clear(); video.recent_files.saved.clear()

## On PICO OS 6 the window opens where the head points: first back from the button to the film.
func check_head_led(host: Host, hybrid: Node, bridge: Bridge) -> void:
	var video := host.video
	var camera := host.xr_camera
	bridge.head_led = true
	for case in [[0, -30.0, 0.0, false], [0, 0.0, 35.0, false], [0, -6.0, 5.0, true], [1, -30.0, 0.0, false], [1, -5.0, 80.0, true]]:
		bridge.calls = 0
		video.parked = false; video.requested_play = true; video.geometry = case[0]
		video.log.clear()
		host.video_menu.visible = true
		camera.rotation_degrees = Vector3(case[1], case[2], 0)
		hybrid.switch_mode(host.video_menu)
		check(video.log == ["saved", "paused"] and not host.video_menu.visible and not hybrid.can_switch(host.video_menu), "paused, the button gone %s" % [case])
		hybrid._process(0.1)
		check(video.parked == case[3], "waits for the head %s" % [case])
		camera.rotation_degrees = Vector3.ZERO if case[1] == -30.0 else camera.rotation_degrees
		hybrid._process(0.1)
		check(video.parked == (case[3] or case[1] == -30.0), "looks at the film %s" % [case])
		for frame in 14: hybrid._process(0.1)
		check(video.parked, "not for longer than this %s" % [case])
		for frame in hybrid.DARK_FRAMES: hybrid._process(0.1)
		check(bridge.calls == 1 and camera.cull_mask == 0, "the window opens %s" % [case])
		bridge.calls = 0
		hybrid._process(0.1)
	camera.rotation_degrees = Vector3.ZERO
	bridge.head_led = false
	video.geometry = 0

## The last picture the system keeps behind the window is black.
func leave_dark(host: Host, hybrid: Node, bridge: Bridge) -> void:
	check(bridge.calls == 0 and not hybrid.can_switch(host.menu), "black before the window opens")
	host.layers[0].position = Vector3(0, 1.5, -2) # as a menu does in every frame
	hybrid._process(0.1)
	check(host.xr_camera.cull_mask == 0 and host.xr_camera.environment.background_color == Color.BLACK and host.layers.all(func(layer): return layer.position.y < -900), "nothing left to see")
	check(host.layers[0].visible, "an invisible layer would free its swapchain")
	for frame in hybrid.DARK_FRAMES + 2: hybrid._process(0.1)
	check(bridge.calls == 1 and host.xr_camera.cull_mask == 0, "stays black while leaving")
	host.layers[1].position = Vector3.ZERO
	hybrid._process(0.1)
	check(host.layers[1].position.y < -900, "until the app stops")
	bridge.calls = 0
	hybrid._process(0.1)
	check(host.xr_camera.cull_mask == 5 and host.xr_camera.environment == null and host.layers[0].position.is_equal_approx(Vector3(0, 1.5, -2)) and host.layers[1].position == Vector3.ZERO, "the scene is back")
	bridge.calls = 1

func has(menu: Node3D, target: int) -> bool:
	return menu._buttons.any(func(b): return b.target == target)

func check_return(host: Host, hybrid: Node, bridge: Bridge) -> void:
	var video := host.video
	var film := {"uri": video.local_uri, "name": "a.mp4", "position_ms": 75000, "duration_ms": 90000, "playing": true, "open": true}
	# Every arrival with the headset asks an open window for its film, once, and waits for the answer.
	video.log.clear(); video.parked = true; bridge.silent = true; bridge.questions = 0
	hybrid.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	hybrid._process(0.1)
	check(bridge.questions == 0, "waits for the headset")
	host.focused = true
	for frame in 3: hybrid._process(0.1)
	check(bridge.questions == 1 and video.log.is_empty() and video.parked, "waits for the window's answer")
	bridge.returned = JSON.stringify(film.merged({"playing": false}, true)); bridge.silent = false
	for frame in 3: hybrid._process(0.1)
	check(video.log == [["unpark", 75000, false]] and bridge.questions == 1, "goes on where the window was, once")
	# What was opened here since then is never moved or paused by an older film.
	video.requested_play = true; host.playing = true
	for open in [true, false]:
		for uri in [video.local_uri, "file:///sdcard/known.mp4"]:
			video.log.clear(); video.recent_files.saved.clear()
			hybrid.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
			bridge.returned = JSON.stringify(film.merged({"uri": uri, "playing": false, "open": open}, true))
			for frame in 3: hybrid._process(0.1)
			check(video.log.is_empty() and video.requested_play and host.opened.is_empty(), "the playing film stays %s %s" % [open, uri])
			check(video.recent_files.saved.is_empty() == (uri == video.local_uri), "only another film keeps its place")
			check(bridge.returned.is_empty(), "nothing is left for later")
	check(host.eyes.is_empty(), "nothing was said about the eyes")
	for sent in [[film.merged({"depth_eyes": 2}), "right"], [{"depth_eyes": 1}, "left"], [{"depth_eyes": 0}, "both"]]: # with a film, and without one
		hybrid.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		bridge.returned = JSON.stringify(sent[0])
		for frame in 3: hybrid._process(0.1)
		check(host.eyes == sent[1], "the eye chosen in the window holds for the whole app: %s" % sent[1])
	video.recent_files.saved.clear(); video.log.clear()
	check_subtitles_back(host, hybrid, film)
	check_depth_back(host, hybrid, film)
	video.recent_files.saved.clear()
	video.log.clear(); video.parked = true
	hybrid.receive(film.merged({"position_ms": 90000, "playing": false, "open": false}, true))
	check(video.log == [["unpark", 88500, false]], "finished film rests before its end")
	# Its decoder went with the switch.
	for left in [[film, [["unpark", 75000, true]]], [film.merged({"playing": false, "open": false}, true), [["unpark", 75000, false]]], [{}, [["unpark", 61250, false]]]]:
		video.log.clear(); video.parked = true; bridge.returned = JSON.stringify(left[0]) if not left[0].is_empty() else ""
		hybrid._process(0.1); hybrid._process(0.1)
		check(video.log == left[1] and not video.parked, "reopened in place %s" % [left[1]])
	video.log.clear(); video.parked = true
	bridge.returned = JSON.stringify(film.merged({"uri": "file:///sdcard/known.mp4", "open": false}, true))
	hybrid._process(0.1); hybrid._process(0.1)
	check(video.log == [["unpark", 61250, false]] and video.recent_files.saved[0] == "file:///sdcard/known.mp4", "another film closed in the window: this one waits where it went")
	video.recent_files.saved.clear(); host.playing = false
	var other := film.merged({"uri": "file:///sdcard/known.mp4", "name": "known.mp4"}, true)
	hybrid.receive(other.merged({"playing": false}, true))
	check(host.opened == ["file:///sdcard/known.mp4", "known.mp4", {"uri": "file:///sdcard/known.mp4", "position_ms": 75000}], "another film opens at its place")
	check(not video.requested_play and video.resume_override.is_empty() and host.exact and not video.exact_start, "paused there, once")
	host.opened.clear()
	hybrid.receive(other.merged({"open": false}, true))
	check(host.opened.is_empty() and video.recent_files.saved == ["file:///sdcard/known.mp4", 75000, 90000, false, true], "closed film keeps its place")
	check_following(host, hybrid, other)
	video.recent_files.saved.clear(); video.history_enabled = false
	hybrid.receive(other.merged({"open": false}, true))
	check(video.recent_files.saved.is_empty(), "history off")

func check_book(host: Host, hybrid: Node, bridge: Bridge, menu: Node3D) -> void:
	var book := Shelf.new()
	book.platform = book
	host.book = book
	host.recent_menu = menu
	host.playing = false; host.video.parked = false
	var bar := host.video_menu
	menu.visible = true
	for section in [menu.Section.RECENT, menu.Section.LOCAL]:
		menu.section = section
		for case in [["file:///sdcard/a.epub", true, true], ["smb://n/a.epub", true, true], ["usb://1/a.epub", true, false],
				["cloud://hidden115-1/a.epub", true, false], ["file:///sdcard/a.pdf", false, false]]:
			book.uri = case[0]; book.carries = case[1]
			check(hybrid.can_switch(menu) == (case[2] or section == menu.Section.RECENT), "offered over a book %s %s" % [section, case])
	# A book that cannot go stays as it is; the window opens with its own library.
	menu.section = menu.Section.RECENT
	hybrid.switch_mode(menu)
	for frame in hybrid.DARK_FRAMES + 2: hybrid._process(0.1)
	check(not JSON.parse_string(bridge.film).has("book") and not hybrid.book_away and book.log.is_empty(), "left alone")
	bridge.calls = 0; hybrid._process(0.1)
	book.uri = "file:///sdcard/a.epub"; book.carries = true
	var back := {"uri": book.uri, "name": "a.epub", "at": "4/5/6", "size": 5, "speed": 1, "reading": true, "reading_at": "4/6/0", "open": true}
	for case in [["read on", {"book": back}, ["adopted", ["4/5/6", true, 3, 5]], false], ["closed there", {"book": back.merged({"open": false, "reading": false}, true)}, ["adopted", ["4/5/6", false, 3, 5]], true],
			["nothing left", {}, [], true]]:
		menu.visible = true
		hybrid.switch_mode(menu)
		check(book.log == ["quiet", "released"] and hybrid.book_away, "the voice makes room %s" % case[0])
		for frame in hybrid.DARK_FRAMES + 2: hybrid._process(0.1)
		check(JSON.parse_string(bridge.film).get("book") == book.carried(), "goes along %s" % case[0])
		bridge.calls = 0; book.log.clear(); book.font = 3
		bridge.returned = JSON.stringify(case[1]) if not case[1].is_empty() else ""
		for frame in 3: hybrid._process(0.1)
		check(book.log == case[2] and not hybrid.book_away, "%s %s" % [case[0], book.log])
		check(menu.visible == case[3], "the library makes way for the open book %s" % case[0])
		book.log.clear()
	# This app was ended meanwhile: the book is opened again, unless something else is open by now.
	book.active = false
	hybrid.receive_book(back)
	check(host.read == [back.uri, "a.epub", "4/5/6"] and host._late.needed.has("book") and book.log == ["adopted"], "opened again")
	host.read.clear(); book.log.clear()
	hybrid.receive_book(back.merged({"open": false}, true))
	host.playing = true
	hybrid.receive_book(back)
	check(host.read.is_empty() and book.log == ["adopted", [back.uri, "4/5/6"], "adopted", [back.uri, "4/5/6"]], "only its place")
	host.playing = false; book.active = true; book.log.clear()
	# The film the window played last takes over, the book first gets its place.
	host.video.parked = false; host.opened.clear(); bridge.returned = JSON.stringify({"uri": "file:///sdcard/known.mp4", "name": "known.mp4", "position_ms": 5, "duration_ms": 90000,
		"playing": true, "open": true, "book": back.merged({"open": false}, true)})
	hybrid.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	for frame in 3: hybrid._process(0.1)
	check(book.log.size() == 2 and host.opened.size() == 3, "both come back")
	# From the ring over the pages themselves
	host.opened.clear(); book.log.clear(); book.bar.visible = true; menu.visible = false; bridge.returned = ""
	for case in [["file:///sdcard/a.epub", true, true], ["usb://1/a.epub", true, false], ["file:///sdcard/a.pdf", false, false]]:
		book.uri = case[0]; book.carries = case[1]
		check(hybrid.can_switch(book.bar) == case[2], "on the ring %s" % [case])
	book.uri = "file:///sdcard/a.epub"; book.carries = true
	hybrid.switch_mode(book.bar)
	check(hybrid.book_away and book.bar.refreshed == 1 and not hybrid.can_switch(book.bar), "the ring lets go of its button")
	for frame in hybrid.DARK_FRAMES + 2: hybrid._process(0.1)
	var sent: Dictionary = JSON.parse_string(bridge.film)
	check(sent.book == book.carried() and int(sent.books.size) == book.font, "the book and how the others are set go along")
	check(book.bar.visible and book.bar.touched > 0, "the ring must not put itself away while the picture is black: its layer would lose its swapchain")
	var left: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(hybrid.PLACES))
	check(left == {"file:///sdcard/a.epub": "1/2/3", "smb://n/c.epub": "3/0/0"}, "places the window can open %s" % [left])
	# Another book was read there after it, and is still open
	bridge.calls = 0; book.log.clear()
	bridge.returned = JSON.stringify({"book": back.merged({"uri": "smb://n/c.epub", "name": "c.epub"}, true), "books": [
		{"uri": "file:///sdcard/new.txt", "name": "new.txt", "at": "0/9/0"}, {"uri": book.uri, "name": "a.epub", "at": "7/0/0"}]})
	host.read.clear()
	for frame in 3: hybrid._process(0.1)
	check(host.read == ["smb://n/c.epub", "c.epub", "4/5/6"] and not FileAccess.file_exists(hybrid.PLACES), "the one read last is opened here %s" % [host.read])
	check(book.log.has(["file:///sdcard/new.txt", "0/9/0", "new.txt"]), "one only read there keeps its place %s" % [book.log])
	host.opened.clear(); host.book = null; host.recent_menu = null; host.video_menu = bar
	book.free()

func check_following(host: Host, hybrid: Node, other: Dictionary) -> void:
	var video := host.video
	# Several films went by in the window, the last one comes back.
	host.video_queue.assign([{"uri": "file:///sdcard/1known.mp4", "title": "1"}, {"uri": other.uri, "title": "2"}])
	host.listed.assign([{"uri": "smb://n/else.mp4", "title": "else"}])
	video.recent_files.all.clear()
	hybrid.receive(other.merged({"passed": [{"uri": "file:///sdcard/1known.mp4", "position_ms": 89900.0, "duration_ms": 90000.0},
		{"uri": "file:///sdcard/2known.mp4", "position_ms": 1000.0, "duration_ms": 90000.0}, {"uri": "file:///sdcard/new.mp4", "position_ms": 5.0, "duration_ms": 9.0}]}))
	check(video.recent_files.all == {"file:///sdcard/1known.mp4": [89900, true], "file:///sdcard/2known.mp4": [1000, false]}, "the films before it keep their places")
	check(host.video_queue.size() == 2, "its neighbours stay in line")
	host.listed.assign([{"uri": other.uri, "title": "2"}])
	hybrid.receive(other)
	check(host.video_queue.size() == 1, "the open list decides where the film is in it")
	# What the window goes on with.
	host.video_queue.assign([{"uri": "file:///a.mp4", "title": "a.mp4", "metadata": {"location": {}}}, {"uri": "usb://1/b.mp4", "title": "b"},
		{"uri": "medialib://s/3", "title": "Three", "metadata": {"basename": "3_SBS.mkv"}}])
	host.video_queue_pages.context = {"type": "cloud", "path": "/v", "cloud_id": "7", "order": "name_desc", "next": 100}
	hybrid._leave_queue({"uri": "file:///a.mp4"})
	var left: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Hybrid.QUEUE))
	check(left.films == [{"uri": "file:///a.mp4", "name": "a.mp4", "title": "a.mp4"}, {"uri": "medialib://s/3", "name": "3_SBS.mkv", "title": "Three"}], "films the window can open")
	check(left.more == {"source": "cloud", "path": "/v", "folder": "7", "order": "name_desc", "offset": 100.0}, "next page of a drive")
	host.video_queue_pages.context = {"type": "server", "server_id": "e", "query": {"mode": "library"}, "next": 2}
	check(hybrid._more_films() == {"source": "server", "server": "e", "query": {"mode": "library"}, "page": 2}, "next page of a server")
	host.video_queue_pages.context = {"type": "server", "server_id": "e", "query": {}, "next": -1}
	hybrid._leave_queue({})
	left = JSON.parse_string(FileAccess.get_file_as_string(Hybrid.QUEUE))
	check(left.films.is_empty() and left.more == null, "no film, no list")
	DirAccess.remove_absolute(Hybrid.QUEUE)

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
		for locale in I18n.ids():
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
			check(not has_switch(menu), "hidden while the picture turns black")
			leave_dark(host, hybrid, bridge)
			check(bridge.calls == 1, "one switch on input")
			check(not has_switch(menu), "hidden while switching")
			menu._activate_footer(menu.SWITCH_QUEST_MODE)
			check(bridge.calls == 1, "no repeat during switch")
		bridge.calls = 0
		check_tilt(menu, session)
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
	check_book(host, hybrid, bridge, menu)
	menu.quest_hybrid = null
	hybrid.free()
	host.free()
	print("Quest hybrid checks=", checks, " failed=", failed)
	quit(1 if failed else 0)
