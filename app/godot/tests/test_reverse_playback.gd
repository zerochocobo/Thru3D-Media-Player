extends SceneTree
## Playing backwards: the button keeps it going, a held key only while it is down, and either way the film goes on
## from the picture on show. Playing forward never touches it.
const Video := preload("res://scripts/mpv_video_display.gd")
const Reverse := preload("res://scripts/reverse_playback.gd")
const LayerRoute := preload("res://scripts/layer_route.gd")
const ReverseHold := preload("res://scripts/reverse_hold.gd")
const SpeedHold := preload("res://scripts/speed_hold.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
const Library := preload("res://scripts/library_menu.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const Quick := preload("res://scripts/modern_ui/quick_actions.gd")
const I18n := preload("res://scripts/i18n.gd")
const FILM := "file:///film.mkv"
var checks := 0
var failures: Array[String] = []

class BindingProbe extends "res://scripts/pair_texture_binding.gd":
	func bind(target: ShaderMaterial, pair: Dictionary) -> bool:
		material = target; ticket = pair.duplicate(true); return true

class OldHost extends RefCounted:
	var revisions: Array = []
	var playing: Array = []
	var pair: Dictionary = {}
	func mpv_supported() -> bool: return true
	func revise_mpv_video(id: int, _stereo: bool, _alpha: bool, _profile: String, target: int,
		_depth: bool, _tb: bool, exact: bool, _forward: bool = false) -> int:
		revisions.append([target, exact]); return id + 1
	func set_mpv_playing(_id: int, value: bool) -> void: playing.append(value)
	func set_mpv_speed(_id: int, _value: float) -> bool: return true
	func close_mpv_video(_id: int) -> void: pass
	func claim_mpv_pair(_id: int, _token: int) -> String: return JSON.stringify(pair)
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func detach_mpv_pair(_id: int, _token: int) -> bool: return true

class Host extends OldHost:
	var calls: Array = []
	var ready := 1
	var accept := true
	var state := [0, 0, 0, 0, 1920, 1080, 60000, 0, 150]
	func mpv_reverse(_id: int, command: int, position: int, value: bool) -> bool:
		calls.append([command, position, value])
		if command == 1 and accept: state[0] = 1
		return accept
	func mpv_reverse_state(_id: int) -> PackedInt32Array: return PackedInt32Array(state + [ready])

class InputMain extends "res://scripts/main.gd":
	var focused := true
	func _input_focused() -> bool: return focused
	func _ray(_hand: String) -> Variant: return [Vector3(0, 1.6, 0), Vector3(3, 0, -1).normalized()]
	func _head_pose() -> Variant: return Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	func _move_pose(_hand: String) -> Variant: return Transform3D(Basis.IDENTITY, Vector3(0, 1.5, -0.5))

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

func show(video: Node3D, us: int) -> void:
	video.platform.pair = {"session_id": video.media.session_id, "logical_session_id": 7, "generation": 2,
		"format_revision": 1, "effect_revision": 1, "model_generation": 1, "color_target": "layer",
		"frame_id": us, "pts_us": us, "source_epoch": 2, "slot_token": 10, "width": 1920, "height": 1080,
		"alpha_requested": false, "inference_ran": false, "source_pts_verified": true}
	video._pending_pair = video.platform.pair
	video._present_pending()

func reset(video: Node3D, host: RefCounted, us := 10000000, uri := FILM) -> void:
	video.reverse = Reverse.new(video)
	video.platform = host
	video.control.close(); video._pending_revision.clear(); video._waiting_first = false
	video.local_uri = uri; video.picker_error = ""; video.cast_token = 0
	video.media.begin(7); video.media.state = "playing"; video.media.error = ""
	video.media.playback = {"details": {"seekable": "yes", "container_fps": "24.000000"}}
	video._layer_session = true; video.seek_mode = "speed"; video.requested_play = true
	video.control.observe(0, 600000)
	show(video, us)
	host.revisions.clear(); host.playing.clear()
	if host is Host: host.calls.clear(); host.accept = true; host.ready = 1; host.state[0] = 0

## The native side as it stands after a poll.
func at(video: Node3D, host: Host, phase: int, ms: int, fault := 0) -> void:
	host.state[0] = phase; host.state[1] = ms; host.state[7] = fault
	video.reverse._next_poll = 0; video.reverse.tick()

func offered(video: Node3D, host: Host) -> void:
	reset(video, host)
	check(video.reverse.available() and video.reverse.reason().is_empty(), "A film on the headset")
	reset(video, host, 10000000, "smb://nas/films/film.mkv")
	check(video.reverse.available(), "And on an SMB share")
	for uri in ["https://example.test/film.mkv", "cloud://115/film.mkv", "file:///disc.iso", "smb://nas/disc.ISO"]:
		reset(video, host, 10000000, uri)
		check(video.reverse.reason() == Reverse.ELSEWHERE and not video.reverse.start() and host.calls.is_empty(), "Not from elsewhere: " + uri)
	reset(video, host); video.cast_token = 5
	check(not video.reverse.available(), "Not a cast"); video.cast_token = 0
	for effect in ["depth_requested", "alpha_requested"]:
		reset(video, host); video.set(effect, true)
		check(video.reverse.reason() == Reverse.EFFECTS, "Says what to turn off: " + effect); video.set(effect, false)
	for voice in ["narration", "listening"]:
		reset(video, host); video.get(voice).set("enabled", true)
		check(video.reverse.reason() == Reverse.EFFECTS, "Says what to turn off: " + voice); video.get(voice).set("enabled", false)
	# Drawn in the eye buffers: an HDR film on PICO, or everything with Compatible chosen.
	for compatible in [false, true]:
		LayerRoute.eye_buffer = compatible
		reset(video, host); video._layer_session = false
		check(video.reverse.available() and video.reverse.toggle(), "In the eye buffers too, Compatible %s" % compatible)
		show(video, 9000000); at(video, host, 2, 8960)
		check(video.reversing and video.control.observed_position_ms == 8960, "The line follows it there")
		check(video.media.last_pair.pts_us == 9000000 and video._binding.ticket.pts_us == 9000000, "Each picture keeps the time it came with")
		video._layer_session = true; at(video, host, 2, 8900)
		check(not video.reversing and host.revisions == [[8900, true]], "Moved to the layer meanwhile: forward again")
	LayerRoute.eye_buffer = false
	reset(video, host); host.ready = 0
	check(video.reverse.reason() == Reverse.OTHERWISE and not video.reverse.start(), "The decoder has the last word")
	reset(video, host); video.media.playback.details.seekable = "no"; video.frame_step.clear()
	check(not video.reverse.available(), "Without seeking there is no way back")
	reset(video, host, 0)
	check(not video.reverse.start(), "Nothing before the first picture")
	reset(video, host); video.control.seek_absolute(5000)
	check(not video.reverse.start(), "Not while a seek is on its way")
	reset(video, OldHost.new())
	check(video.reverse.reason() == Reverse.OTHERWISE and not video.reverse.toggle(), "An older plugin is left alone")

func kept_going(video: Node3D, host: Host) -> void:
	reset(video, host)
	check(video.reverse.toggle() and host.calls == [[1, -1, true]] and video.reversing and video.requested_play, "The button starts from the picture on show")
	check(host.playing.is_empty() and host.revisions.is_empty() and video.media.state == "playing", "MPV gets neither a seek nor a play")
	check(video.reverse.caption() == "◀  Reverse playback", "The direction stays written down")
	video.reverse._shown_at -= Reverse.WAIT_MS + 1
	check(video.reverse.caption() == "◀  Reverse playback  Buffering…", "A share that keeps it waiting is named")
	host.state[2] += 1; at(video, host, host.state[0], host.state[1])
	check(not video.reverse.waiting(), "Until the next picture")
	at(video, host, 1, 10000)
	check(video.control.observed_position_ms == 10000, "Nothing moves before the first picture")
	at(video, host, 2, 9200)
	check(video.control.observed_position_ms == 9200 and video.media.last_pair.pts_us == 9200000 and video._binding.ticket.pts_us == 9200000, "The timeline runs back")
	check(int(video.bookmark_snapshot().get("position_ms", -1)) == 9200, "A bookmark takes the picture on show")
	video._on_state(video.media.session_id, JSON.stringify({"state": "paused", "layer_active": true,
		"details": {"seekable": "yes", "container_fps": "24.000000", "position_seconds": "10.0", "duration_seconds": "600", "paused": "yes", "paused_for_cache": "yes"}}))
	check(video.media.state == "playing" and video.control.observed_position_ms == 9200 and video.media.playback.details.paused_for_cache == "no", "Reports of the film as it was left change nothing")
	video.toggle_play()
	check(not video.requested_play and host.calls.back() == [2, 0, false] and video.reversing and host.playing.is_empty(), "Pause stops on a picture and keeps the direction")
	check(video.media.state == "paused", "And counts as paused")
	video.toggle_play()
	check(video.requested_play and host.calls.back() == [2, 0, true] and video.reversing, "Play goes on backwards")
	at(video, host, 2, 8000)
	check(video.reverse.toggle() and not video.reversing and video.requested_play, "The button again ends it")
	check(host.revisions == [[8000, true]] and host.playing.all(func(value): return not value), "With a precise seek to the picture on show")
	show(video, 8000000)
	check(host.playing.back() == true and video.control.observed_position_ms == 8000, "And the film plays on from there")
	# Paused backwards, then forward: still paused.
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 7000); video.toggle_play(); video.reverse.toggle()
	check(not video.requested_play and host.revisions == [[7000, true]], "Leaving while paused stays paused")
	show(video, 7000000); check(host.playing.back() == false, "Also after its picture")
	# The beginning.
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 300); at(video, host, 3, 0)
	check(not video.reversing and not video.requested_play and host.revisions == [[10, true]], "At the beginning it stops beside the first picture, which the headset would leave black")
	# The end of the film.
	reset(video, host, 599958000); video.media.state = "ended"
	check(video.reverse.toggle() and video.media.state == "playing", "From the last picture too")
	at(video, host, 2, 590000); video.toggle_play()
	check(not video.requested_play and host.revisions.is_empty(), "Pause there does not start the film over")

func seeks(video: Node3D, host: Host) -> void:
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 9000)
	var landed: Array = []
	var listen := func(request: int, ms: int) -> void: landed.append([request, ms])
	video.seek_presented.connect(listen)
	check(video.seek_absolute(300000) and host.calls.back() == [3, 300000, true] and host.revisions.is_empty(), "A jump goes on backwards from there")
	check(video.control.display_position_ms() == 300000 and video.control.in_flight > 0, "The timeline shows where it is going")
	host.state[0] = 2; host.state[1] = 8950; video.reverse.tick()
	check(landed.is_empty() and video.control.observed_position_ms == 9000, "A picture from before the jump does not answer it")
	at(video, host, 1, 300000); check(landed.is_empty(), "Nor does waiting for one")
	at(video, host, 2, 299980)
	check(landed == [[video.control.sequence, 299980]] and video.control.in_flight == 0 and video.control.observed_position_ms == 299980, "Its first picture does")
	check(video.seek_relative(10000) and host.calls.back() == [3, 309980, true], "A step counts from the picture on show")
	check(video.seek_relative(10000) and host.calls.back() == [3, 319980, true], "Quick steps add up")
	video.set_scrub_hold(true); at(video, host, 2, 319960)
	check(host.calls.back() == [2, 0, false] and video.requested_play, "A held stick waits on each picture")
	video.set_scrub_hold(false)
	check(host.calls.back() == [2, 0, true], "And lets it run when it is let go")
	video.seek_presented.disconnect(listen)
	video.step_frame(-1)
	check(not video.reversing and not video.requested_play and host.revisions.back()[1] and absi(host.revisions.back()[0] - 319918) <= 1, "Stepping leaves it, from the picture on show")

func left_otherwise(video: Node3D, host: Host) -> void:
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 9000)
	video._request_revision()
	check(not video.reversing and host.revisions == [[9000, true]] and host.calls.back() == [2, 0, false], "Whatever else changes the film finds it at the picture on show")
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 9000)
	video.listening.enabled = true; at(video, host, 2, 8900)
	check(not video.reversing and video.requested_play and host.revisions == [[8900, true]], "Live captions turned on: forward again"); video.listening.enabled = false
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 9000)
	host.calls.clear(); at(video, host, 0, 0)
	check(not video.reversing and host.calls.is_empty() and host.revisions.is_empty(), "Ended by the source itself: nothing is asked of it again")
	# A film it turns out not to manage.
	reset(video, host); video.reverse.toggle(); at(video, host, 4, 10000, 3)
	check(not video.reversing and video.requested_play and host.revisions == [[10000, true]], "On failure the film goes on")
	check(video.reverse.caption() == Reverse.FAILED_NOTICE, "And it is said")
	show(video, 10000000)
	check(video.reverse.reason() == Reverse.OTHERWISE, "That film is not offered again")
	reset(video, host); video.reverse.toggle(); at(video, host, 4, 10000, Reverse.FAULT_READ); show(video, 10000000)
	check(video.reverse.available(), "A read that failed may work the next time")
	reset(video, host); video.requested_play = false; video.reverse.toggle(); at(video, host, 4, 10000, 2)
	check(not video.requested_play, "A paused film stays paused after a failure")
	# Closing.
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 9000); video.close_video()
	check(not video.reversing, "Closing the film ends it")
	video.requested_play = true

func press(main: Node3D, hand: String, stick: Vector2, frames := 1) -> void:
	for frame in frames:
		main._process_sticks(stick if hand == "left_hand" else Vector2.ZERO, stick if hand == "right_hand" else Vector2.ZERO, 0.02)
		main._tick_speed_hold(); main._tick_reverse_hold()

func held_keys(video: Node3D, host: Host) -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/reverse-playback/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	var main := InputMain.new(); main.video = video; main.settings_path = directory.path_join("settings.cfg")
	var menu := preload("res://scripts/player_menu.gd").new(); menu.state_provider = main._menu_state
	root.add_child(menu); menu.set_process(false); menu.dismiss(); main.player_menu = menu; main.video_menu = menu
	var library := Library.new()
	root.add_child(library); library.set_process(false); library.dismiss(); main.recent_menu = library
	var keys: RefCounted = main.controller_bindings
	check(keys.bindings(ReverseHold.REVERSE) == Bindings.HANDS.map(func(hand): return Bindings.bind(hand, "stick_down", Bindings.MODIFIERS)), "Grip + trigger + stick down on either hand")
	var down := Vector2(0.1, -0.95)
	for hand in Bindings.HANDS:
		for was_playing in [true, false]:
			reset(video, host); video.requested_play = was_playing
			var place := "%s playing %s" % [hand, was_playing]
			press(main, hand, Vector2.ZERO)
			for input in Bindings.MODIFIERS: main._on_controller_button(input, hand)
			press(main, hand, Vector2.ZERO)
			check(not video.reversing, "Both keys alone change nothing: " + place)
			press(main, hand, down, 5)
			check(video.reversing and video.reverse.held and host.calls == [[1, -1, true]], "Pushed down: backwards: " + place)
			check(main._playback_status_caption().get("caption", "") == "◀  Reverse playback", "Shown while it lasts: " + place)
			at(video, host, 2, 6000)
			main.speed_hold._ready.clear()
			check(not SpeedHold.available(video), "No speeding up meanwhile: " + place)
			main.reverse_hold.refreshed_ms -= SpeedHold.STICK_GAP_MS + 50; press(main, hand, Vector2.ZERO)
			check(not video.reversing and video.requested_play == was_playing and host.revisions == [[6000, true]], "Let go: as before, from the picture on show: " + place)
			show(video, 6000000)
			for input in Bindings.MODIFIERS: main._on_controller_release(input, hand)
			press(main, hand, Vector2.ZERO)
			check(not menu.visible, "The controls stay away: " + place)
	# At the beginning the picture waits for the key.
	reset(video, host)
	for input in Bindings.MODIFIERS: main._on_controller_button(input, "right_hand")
	press(main, "right_hand", Vector2.ZERO); press(main, "right_hand", down)
	at(video, host, 3, 0)
	check(video.reversing and host.revisions.is_empty(), "Held at the beginning: the first picture waits")
	main._on_controller_release("trigger_click", "right_hand"); main._tick_reverse_hold()
	check(not video.reversing and video.requested_play and host.revisions == [[10, true]], "Then the film starts")
	main._on_controller_release("grip_click", "right_hand"); press(main, "right_hand", Vector2.ZERO)
	# The button's own mode is not the key's to end, and the other way round.
	reset(video, host); video.reverse.toggle(); at(video, host, 2, 9000)
	check(not main._stock_combination("right_hand", ReverseHold.REVERSE), "Already backwards: the key keeps its usual work")
	video.reverse.release(); check(video.reversing, "A key let go does not end what the button started")
	video.reverse.toggle(); show(video, 9000000)
	reset(video, host, 10000000, "https://example.test/film.mkv")
	check(not main._stock_combination("right_hand", ReverseHold.REVERSE), "A film that cannot leaves the stick its usual work")
	# A key that can do nothing says why: the same keys as above, on films that cannot.
	var why := func(text: String) -> String: return "Reverse playback\n" + text
	check(video.reverse.caption().is_empty(), "Nothing is said unasked")
	for input in Bindings.MODIFIERS: main._on_controller_button(input, "right_hand")
	press(main, "right_hand", Vector2.ZERO); press(main, "right_hand", down, 3)
	check(not video.reversing and main._playback_status_caption().get("caption", "") == why.call(Reverse.ELSEWHERE), "Not this source: " + str(main._playback_status_caption()))
	video.reverse.notice_until = 0
	check(video.reverse.caption().is_empty(), "For a moment only")
	reset(video, host); video.depth_requested = true
	press(main, "right_hand", Vector2.ZERO); press(main, "right_hand", down)
	check(video.reverse.caption() == why.call(Reverse.EFFECTS), "What to turn off: " + video.reverse.caption())
	video.depth_requested = false
	for input in Bindings.MODIFIERS: main._on_controller_release(input, "right_hand")
	press(main, "right_hand", Vector2.ZERO)
	reset(video, host); video._waiting_first = true
	video.reverse.refuse()
	check(video.reverse.caption().is_empty(), "A film still opening is no refusal")
	# Another key of the viewer's own.
	reset(video, host)
	check(keys.place(ReverseHold.REVERSE, Bindings.bind("right_hand", "ax_button"), "video_flat").ok, "A plain key can hold it")
	main._on_controller_button("ax_button", "right_hand"); at(video, host, 2, 9500)
	check(video.reversing and video.reverse.held, "Pressed: backwards at once")
	main._on_controller_release("ax_button", "right_hand"); main._tick_reverse_hold()
	reset(video, host); host.ready = 0
	main._on_controller_button("ax_button", "right_hand")
	check(not video.reversing and video.reverse.caption() == why.call(Reverse.OTHERWISE), "The viewer's own key says why too: " + video.reverse.caption())
	main._on_controller_release("ax_button", "right_hand")
	reset(video, host); main._on_controller_button("ax_button", "right_hand"); at(video, host, 2, 9500)
	main.focused = false; main._tick_reverse_hold()
	check(not video.reversing and host.revisions == [[9500, true]], "A system menu ends the hold")
	main.focused = true; main._on_controller_release("ax_button", "right_hand"); show(video, 9500000)
	keys.restore_all()
	var own := Bindings.bind("left_hand", "stick_down", Bindings.MODIFIERS)
	var saved := Bindings.new(); saved.restore({"version": 1, "bindings": {"mute": [own]}})
	check(saved.bindings("mute") == [own] and saved.bindings(ReverseHold.REVERSE) == [Bindings.bind("right_hand", "stick_down", Bindings.MODIFIERS)], "A key saved before keeps its work")
	# What the bar gets.
	reset(video, host); main._execute_shortcut("reverse", "")
	check(video.reversing and not video.reverse.held and main._menu_state().reversing, "The bar's button keeps it going")
	at(video, host, 2, 9000)
	check(not video.captures.start(), "No recording meanwhile")
	video.reverse.toggle()
	menu.free(); library.free(); main.free()

func bar() -> void:
	check(Prefs.ACTIONS.has("video.reverse") and not Prefs.DEFAULT_BAR.has("video.reverse") and Quick.KEYS.has("video.reverse"), "Waits in More until the viewer places it")
	var total := 0
	for group in Prefs.GROUPS:
		total += int(group[1]); check(int(group[1]) <= 7, "Seven to a line: " + group[0])
	check(total == Prefs.ACTIONS.size(), "Every action has its line in the editor")
	for text in [Reverse.TITLE, Reverse.FAILED_NOTICE, Reverse.ELSEWHERE, Reverse.EFFECTS, Reverse.OTHERWISE, "Hold for reverse playback", "Unavailable during reverse playback"]:
		for language in I18n.translated_ids():
			I18n.use(language); check(I18n.t(text) != text, "Translated: %s %s" % [language, text])
	I18n.use("en")

func run() -> void:
	I18n.use("en")
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video._binding = BindingProbe.new(); video._remember_file = false; video.history_enabled = false
	var host := Host.new()
	offered(video, host)
	kept_going(video, host)
	seeks(video, host)
	left_otherwise(video, host)
	held_keys(video, host)
	bar()
	for message in failures: printerr("REVERSE_PLAYBACK failure: ", message)
	print("REVERSE_PLAYBACK checks=", checks, " failures=", failures.size())
	video.platform = null; video.free()
	quit(failures.size())
