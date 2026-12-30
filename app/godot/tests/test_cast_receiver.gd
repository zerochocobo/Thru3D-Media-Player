extends SceneTree
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const Session := preload("res://scripts/cast_session.gd")
const Caps := preload("res://scripts/cast_capabilities.gd")
const CastPanel :=  preload("res://scripts/cast_panel.gd")
var checks := 0
var failures: Array[String] = []

class Bridge extends "res://tests/test_file_mode_memory.gd".Host:
	var enabled := false
	var offer := {}
	var batch: Array = []
	var active := 0
	var rejected: Array = []
	var published := {}
	var revisions: Array = []
	var navigation_result := 0
	var navigation_offer := {}
	var navigation_calls: Array = []
	var navigation_state := {}
	func dlna_receiver_navigate(id: int, direction: int) -> int:
		navigation_calls.append([id, direction])
		if navigation_result == 1:
			offer = navigation_offer.duplicate(true); batch.append(offer.duplicate(true))
		return navigation_result
	func dlna_receiver_enable(value: bool) -> bool: enabled = value; return true
	func dlna_receiver_poll() -> String:
		var result := {"running": enabled, "events": batch.duplicate(), "pending_token": offer.get("token", 0), "active_token": active}
		result.merge(navigation_state, true)
		batch.clear(); return JSON.stringify(result)
	func dlna_receiver_accept(id: int) -> String:
		if id != offer.get("token", 0): return "{}"
		navigation_state = {"has_previous": offer.get("has_previous", false), "has_next": offer.get("has_next", false)}
		active = id; var result := JSON.stringify(offer); offer = {}; return result
	func dlna_receiver_reject(id: int) -> void: rejected.append(id); offer = {}
	func dlna_receiver_detach() -> void: active = 0; offer = {}; batch.clear()
	func dlna_receiver_finish(id: int) -> void: active = 0 if active == id else active
	func dlna_receiver_publish(value: String) -> void: published = JSON.parse_string(value)
	func revise_mpv_video(_id: int, stereo: bool, alpha: bool, _profile: String, position: int, depth: bool = false, _tb: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		revisions.append({"depth": depth, "alpha": alpha, "stereo": stereo, "position": position}); next_id += 1; return next_id
	func send(id: int) -> void:
		offer = {"action": "request", "token": id, "uri": "http://192.168.1.20/movie.mp4", "title": "Phone video", "start_ms": 12000}
		batch.append(offer.duplicate())

class VolumeBridge extends Bridge:
	func system_media_volume() -> String: return "{}"
	func set_system_media_volume(_percent: float, _show_ui: bool) -> int: return 0

class StubMenu extends Node3D:
	var cast_state := {}
	var voice_manager := {"opened": false}
	var captured := false
	var typing := false
	func text_entry_active() -> bool: return typing
	func refresh() -> void: pass
	func dismiss() -> void: hide()
	func has_pointer_capture() -> bool: return captured

class Photo extends Node3D:
	var local_uri := ""
	var display_name := ""
	var ephemeral_uri := ""
	var opened: Array = []
	func close_image() -> void: local_uri = ""
	func open_image(uri: String, title: String, _entries: Array = [], _location: Dictionary = {}) -> bool:
		local_uri = uri; display_name = title; opened.append(uri); return true

class MirrorState extends Node:
	var status := {}
	var pairing_code := ""

class Owner extends Node:
	var airplay_session: Node
	var video: Node3D
	var photo := Photo.new()
	var photo_active := false
	var puzzle_game: Node = null
	var recent_menu := StubMenu.new()
	var video_menu := StubMenu.new()
	var player_menu: Node3D
	var photo_menu := StubMenu.new()
	var video_directory: Node = null
	var video_queue_pages := preload("res://scripts/video_queue_pages.gd").new()
	var video_queue: Array[Dictionary] = []
	var stick_controls := preload("res://scripts/player_stick_controls.gd").new()
	var playback_mode := "sequence"
	var restored: Array = []
	func _viewer() -> Node3D: return photo if photo_active else video
	func _cancel_video_queue_wait() -> void: pass
	func _prepare_cast_switch() -> void: pass
	func _show_full_library() -> void: recent_menu.show()
	func _show_player_menu() -> void: player_menu.show()
	var closed := 0
	func _close_current_media() -> void:
		closed += 1
		if photo_active: photo.close_image(); photo_active = false; player_menu = video_menu
		else: video.close_video()
	func _on_library_chosen(uri: String, title: String) -> void:
		restored.append([uri, title]); video.open_library(uri, title)
	func _on_menu_volume(value: float, muted: bool) -> void: video.audio_volume = value; video.audio_muted = muted
	func dispose() -> void: photo.free(); recent_menu.free(); video_menu.free(); photo_menu.free(); queue_free()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func poll(session: RefCounted) -> void:
	session._next_poll = 0; session.tick()

func _initialize() -> void: call_deferred("run")

## A sender that hands over an address and never presses play. The renderer passes it on as a question.
func unplayed_offer() -> void:
	var bridge := Bridge.new()
	var video := Video.new(); root.add_child(video); video.platform = bridge; video.set_process(false)
	video.history_enabled = false
	var owner := Owner.new(); owner.video = video; owner.player_menu = owner.video_menu
	owner.recent_menu.hide(); owner.video_menu.hide()
	var session := Session.new(); session.bind(owner, bridge); session.command("toggle")
	var question := func(id: int) -> void:
		bridge.send(id); bridge.offer["ask"] = true; bridge.batch.back()["ask"] = true
	question.call(1); poll(session)
	check(session.token == 0 and video.local_uri.is_empty() and owner.recent_menu.visible, "With nothing open the library comes up with the question, and nothing plays")
	check(session.snapshot().pending.get("token", 0) == 1 and session.snapshot().pending.get("idle", false), "The question is shown as one about an idle headset")
	var library := Library.new(); root.add_child(library); library.attach_platform(bridge); library.toggle()
	for idle in [true, false]:
		library.cast_state = {"pending": {"title": "Film", "idle": idle}}; library.refresh()
		var said := library.find_children("*", "Label3D", true, false).filter(func(node): return not node.is_queued_for_deletion()).map(func(node): return node.text)
		check(("Play" in said) == idle and ("Switch" in said) != idle, "The button says what agreeing does: " + str(said))
	library.queue_free()
	session.command("reject")
	check(bridge.rejected == [1] and session.pending.is_empty() and video.local_uri.is_empty(), "Ignoring it leaves everything as it was")
	question.call(2); poll(session); session.command("accept")
	check(session.token == 2 and video.local_uri.ends_with("movie.mp4") and video.requested_play, "Agreeing opens and plays it")
	# Something is playing now: the question waits in the player's own menu.
	owner.recent_menu.hide(); question.call(3); poll(session)
	check(session.token == 2 and owner.video_menu.visible and not owner.recent_menu.visible and not session.pending.get("idle", true), "A question during a film stays beside the film")
	session.finish(); video.close_video(); session.pending = {}; bridge.offer = {}
	# Play comes after the question: a request like any other, opened without waiting for an answer.
	question.call(4); poll(session)
	check(session.token == 0 and int(session.pending.get("token", 0)) == 4, "Still a question")
	bridge.offer.erase("ask"); bridge.batch.append(bridge.offer.duplicate()); poll(session)
	check(session.token == 4 and video.cast_token == 4, "A late Play opens it at once")
	session.finish(); video.queue_free(); owner.dispose()

func run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	unplayed_offer()
	var bridge := Bridge.new()
	var video := Video.new(); root.add_child(video); video.platform = bridge; video.set_process(false)
	video.history_enabled = false
	var owner := Owner.new(); owner.video = video; owner.player_menu = owner.video_menu
	var session := Session.new(); session.bind(owner, bridge); session.command("toggle")
	var mirror_state := MirrorState.new(); owner.airplay_session = mirror_state
	mirror_state.status = {"protocol": "Miracast", "active": 8, "state": "ready", "error": "Miracast decoder unavailable"}
	check(not session.snapshot().has("miracast_supported") and not session.snapshot().has("miracast_error") and session.snapshot().airplay_error.is_empty(), "Archived Miracast state stays outside the receive UI and AirPlay errors")
	mirror_state.status.active = 0; mirror_state.status.protocol = "AirPlay"
	check(session.snapshot().airplay_error.is_empty(), "A completed mirror's stale error cannot be attributed to the idle receiver")
	owner.airplay_session = null; mirror_state.free()
	video.open_local("http://192.168.1.8/original.mp4", "Original", 0, false)
	video.requested_play = false; video.control.observe(43000, 120000)
	video.depth_requested = true; video.auto_depth = true
	owner.video_queue.assign([{"uri": video.local_uri, "title": "Original"}])
	owner.video_menu.captured = true
	bridge.send(1); poll(session)
	check(session.snapshot().pending.is_empty(), "Incoming request waits for a pointer drag to finish")
	owner.video_menu.captured = false; poll(session)
	check(session.token == 0 and session.pending.token == 1, "Busy source waits for headset decision")
	check(video.local_uri.ends_with("original.mp4") and not video.requested_play, "Offer does not start or replace paused movie")
	session.command("reject")
	check(bridge.rejected == [1] and video.control.observed_position_ms == 43000, "Ignore retains old progress")
	bridge.send(2); poll(session); session.command("accept")
	check(session.token == 2 and video.cast_token == 2 and video.local_uri.ends_with("movie.mp4"), "Accept opens in the existing video display")
	check(bridge.calls.back()[1] == 12000, "Sender start position wins over file history")
	check(session.previous.position == 43000 and not session.previous.playing, "Return context preserves paused source and position")
	check(owner.video_queue.is_empty() and owner.playback_mode == "single", "Old directory queue cannot advance cast")
	check(not video._remember_file and not video._layer_wanted(), "Ephemeral source has no persisted identity and starts with accessible frames")
	check(not video.depth_requested and not video.stereo_sbs, "New cast starts as flat mono, not the previous film mode")
	check(not video.set_depth(true) and not video.seek_relative(1000), "Unknown stream cannot enable AI or seek")
	video.control.observe(12000, 120000)
	video.media.playback = {"details": {"seekable": "yes", "partially_seekable": "no", "audio_tracks": [{"id": 1}]}}
	video._waiting_first = false; video.media.state = "paused"; video.requested_play = false
	poll(session)
	check(bridge.published.state == "PAUSED_PLAYBACK" and bridge.published.position_ms == 12000, "Phone receives actual headset pause and progress")
	bridge.batch.append({"action": "volume", "token": 2, "value": 37}); poll(session)
	check(video.audio_volume == 37, "Accepted sender controls headset volume")
	var volume_bridge := VolumeBridge.new(); video.platform = volume_bridge
	video.audio_muted = true; video.audio_volume = 0; video.system_volume.last_nonzero = 64
	check(Session.unmute_level(video) == 64, "Phone unmute restores the last audible system volume")
	video.audio_muted = false; video.audio_volume = 37
	check(Session.unmute_level(video) == 37, "Unmuted system volume keeps its level")
	video.platform = bridge
	var opens := bridge.calls.size()
	check(video.set_depth(true), "Seekable flat cast can enable 2D to 3D")
	video._try_revision()
	check(bridge.calls.size() == opens and bridge.revisions.back().depth, "3D changes processing generation without reopening URL")
	check(video.cast_token == 2 and not video.requested_play, "3D keeps cast identity and paused intent")
	check(video.set_depth(false), "Can return to 2D")
	video._try_revision()
	check(bridge.calls.size() == opens, "Return to 2D does not reconnect phone server")
	video.stereo_sbs = true
	check(not video.set_depth(true), "Native stereo is not converted again")
	video.stereo_sbs = false
	check(not video.captures.ready(), "Unverified original-source exports are blocked at execution")
	check(video.bookmark_action("add", "", "").is_empty(), "Transient cast cannot write persistent bookmarks")
	var menu := Menu.new(); root.add_child(menu)
	var state := {"has_video": true, "title": "Phone video", "duration_ms": 120000, "position_ms": 12000, "geometry": 0, "stereo": false, "playing": true, "playback_state": "playing", "subtitle_browse_available": true}
	state = Caps.apply(state, Caps.capabilities(video)); menu.state_provider = func(): return state
	menu.show(); menu.refresh()
	for target in [101, menu.FAVORITE, menu.CAPTURE]:
		check(not menu._buttons.any(func(b): return b.target == target), "Unsupported cast button hidden: %d" % target)
	check(menu._buttons.any(func(b): return b.target == 103 and b.enabled), "Seekable cast shows the next-video ray button")
	check(menu._buttons.any(func(b): return b.target == 112 and b.enabled), "2D to 3D remains on cast bar")
	check(menu._buttons.any(func(b): return b.target == 100), "Library remains available")
	menu._activate(11)
	check(menu._buttons.any(func(b): return b.target == Menu.PLAYBACK_MODE_BUTTON + Menu.PLAYBACK_MODES.find("repeat_one") and b.enabled), "Seekable cast exposes the repeat-video button")
	menu._activate(Menu.SETTINGS_CLOSE)
	var main := preload("res://scripts/main.gd").new(); main.video = video; main.playback_mode = "single"; main.cast_session = session
	main._cycle_playback_mode()
	check(main.playback_mode == "repeat_one" and video.loop_enabled, "Cast loop shortcut enters repeat-one without a directory queue")
	main._cycle_playback_mode()
	check(main.playback_mode == "single" and not video.loop_enabled, "Cast loop shortcut returns to single")
	menu.action_requested.connect(main._on_menu_action)
	main.playback_mode = "repeat_one"; video.loop_enabled = true; video.requested_play = false
	var next_sequence: int = video.control.sequence
	menu._activate(103)
	check(video.control.sequence == next_sequence + 1 and video.control.target_ms == 119999, "Next button uses the same clamped endpoint as the timeline")
	check(video.requested_play and not video.loop_enabled and main.playback_mode == "single", "Next resumes a paused cast and disables repeat-one")
	check(session.token == 2 and video.cast_token == 2 and session.previous.position == 43000 and bridge.calls.size() == opens, "Next retains ownership, return context and current URL without reopening")
	video.media.state = "ended"; video._waiting_first = false
	poll(session)
	check(bridge.published.state == "STOPPED" and session.token == 2, "Real EOF is published without detaching the sender")
	main._navigate_video(1)
	check(video.control.target_ms == 119999 and video.requested_play, "Next at EOF does not restart the current clip")
	next_sequence = video.control.sequence
	main._navigate_video(-1)
	check(video.control.sequence == next_sequence, "Cast previous cannot navigate the local queue")
	video.media.playback = {"details": {"seekable": "yes", "partially_seekable": "yes"}}
	main._on_menu_action("next_video")
	check(video.control.sequence == next_sequence, "Partially seekable casts reject next at execution")
	video.media.playback = {"details": {"seekable": "yes"}}
	main.free()
	video.media.state = "ended"; video.requested_play = true
	var eof_sequence: int = video.control.sequence
	bridge.batch.append({"action": "play", "token": 2}); poll(session)
	check(video.control.sequence > eof_sequence, "Phone Play after EOF restarts the current movie")
	video.media.playback = {"details": {"seekable": "no"}}; video.control.duration_ms = 0
	check(not video.seek_relative(1000) and not video.set_depth(true) and not video.set_playback_speed(2.0), "Live capability changes block actual seek, 3D and speed operations")
	next_sequence = video.control.sequence
	check(not video.skip_cast_to_end() and video.control.sequence == next_sequence, "Live next is rejected without issuing a seek")
	state.cast = {"seek": false, "effects": false}; state.duration_ms = 0
	menu.refresh(); check(not menu._can_seek() and not menu._can_depth(), "Live stream disables timeline and AI controls")
	check(not menu._buttons.any(func(b): return b.target == 103), "Live stream hides next-video control")
	menu.section = 1; menu.refresh()
	check(not menu._buttons.any(func(b): return b.target == 453), "Live source has no speed slider")
	var library := Library.new(); root.add_child(library)
	library.attach_platform(bridge); library.toggle()
	var sidebar := library._buttons.filter(func(b): return b.target == CastPanel.TOGGLE or (b.target >= Library.NAV_BASE and b.target < Library.NAV_BASE + Library.NAV.size()))
	check(sidebar.any(func(b): return b.target == Library.NAV_BASE + Library.Section.TOOLBOX), "Toolbox is present alongside cast reception")
	check(not sidebar.is_empty() and sidebar.back().target == CastPanel.TOGGLE, "Cast reception is the last sidebar row")
	if sidebar.size() >= 2:
		var step: float = sidebar[0].node.position.y - sidebar[1].node.position.y
		for i in range(1, sidebar.size()):
			var row: Dictionary = sidebar[i]
			check(is_equal_approx(row.node.mesh.size.y, sidebar[0].node.mesh.size.y), "Sidebar row %d has the same visible height" % i)
			check(is_equal_approx(row.rect.size.y, sidebar[0].rect.size.y) and row.rect.size.y < step, "Sidebar row %d has an equal, separate ray target" % i)
			check(is_equal_approx(sidebar[i - 1].node.position.y - row.node.position.y, step), "Sidebar row %d is evenly spaced" % i)
	library.cast_state = {"pending": {"title": "New video"}}; library.refresh()
	check(library._buttons.any(func(b): return b.target == CastPanel.ACCEPT) and library._buttons.any(func(b): return b.target == CastPanel.REJECT), "Busy photo/library prompt has accept and ignore ray buttons")
	session.finish(); session.restore()
	check(video.local_uri.ends_with("original.mp4") and not video.requested_play, "Return restores original paused movie")
	check(bridge.calls.back()[1] == 43000 and video.auto_depth, "Return restores exact in-memory position and 3D choice")
	check(owner.video_queue.size() == 1 and owner.playback_mode == "sequence", "Return restores directory queue and playback mode")
	check(not video.skip_cast_to_end(), "Cast endpoint action cannot affect a restored local source")
	bridge.send(4); poll(session); session.command("accept")
	bridge.batch.append({"action": "pause", "token": 2}); session.local_selection(); poll(session)
	check(session.token == 0 and session.previous.is_empty() and bridge.active == 0, "Local selection revokes remote control and return context")
	bridge.batch.append({"action": "seek", "token": 4, "position_ms": 90000}); var before := video.control.sequence; poll(session)
	check(video.control.sequence == before, "Stale phone seek cannot reach local media")
	video.close_video(); bridge.send(3); poll(session)
	check(session.token == 3, "Closed media's retained URI does not falsely trigger busy confirmation")
	bridge.batch.append({"action": "stop", "token": 3}); bridge.send(5); poll(session)
	check(session.token == 5 and bridge.active == 5 and video.cast_token == 5, "Phone Stop then new URI in one poll switches to the new cast")
	session.finish(); check(video.media.session_id <= 0 and session.token == 0, "Ending cast releases media and ownership")
	owner.recent_menu.typing = true; bridge.send(6); poll(session)
	check(session.token == 0 and int(session.pending.get("token", 0)) == 6 and session.snapshot().pending.is_empty(), "Typing defers an idle cast instead of interrupting input")
	owner.recent_menu.typing = false; poll(session)
	check(session.token == 6, "Deferred cast starts once typing ends")
	var return_context := session.previous.duplicate(true)
	video.media.playback = {"details": {"seekable": "no"}}; video.control.duration_ms = 0
	bridge.navigation_state = {"has_previous": false, "has_next": true}; poll(session)
	state = Caps.apply(state, Caps.capabilities(video)); menu.section = 0; menu.refresh()
	check(menu._buttons.any(func(b): return b.target == 103 and b.enabled), "Preset next is available even for an unseekable current stream")
	bridge.navigation_result = 1
	bridge.navigation_offer = {"action": "request", "token": 7, "from_token": 6, "uri": "http://192.168.1.20/next.mp4", "title": "Next", "playing": true, "has_previous": true}
	next_sequence = video.control.sequence
	check(session.navigate(1) and video.control.sequence == next_sequence, "Known next queues a URI transition without seeking to EOF")
	poll(session)
	check(session.token == 7 and bridge.active == 7 and video.local_uri.ends_with("next.mp4"), "Authorized navigation is accepted without a replacement prompt")
	check(session.previous == return_context and video.requested_play, "Next preserves the original return context and starts playback")
	state = Caps.apply(state, Caps.capabilities(video)); menu.refresh()
	check(menu._buttons.any(func(b): return b.target == 101 and b.enabled), "Known history exposes previous-video control")
	bridge.offer = {"action": "request", "token": 8, "from_token": 7, "uri": "http://192.168.1.20/movie.mp4", "title": "Previous", "playing": false, "has_next": true}
	bridge.batch.append(bridge.offer.duplicate(true)); poll(session)
	check(session.token == 8 and video.local_uri.ends_with("movie.mp4") and not video.requested_play, "Remote previous preserves paused intent across open")
	video.control.duration_ms = 120000; video.media.playback = {"details": {"seekable": "no"}}
	check(not video.skip_cast_to_end() and not video.requested_play, "Known next capability alone cannot enable endpoint fallback or unpause an unseekable source")
	bridge.navigation_result = -1; next_sequence = video.control.sequence
	check(not session.navigate(1) and video.control.sequence == next_sequence, "Busy or stale native navigation cannot fall back to an endpoint seek")
	bridge.offer = {"action": "request", "token": 9, "from_token": 6, "uri": "http://192.168.1.20/stale.mp4", "title": "Stale"}
	bridge.batch.append(bridge.offer.duplicate(true)); poll(session)
	check(session.token == 8 and 9 in bridge.rejected, "Stale navigation cannot replace the current cast")
	bridge.navigation_result = 0
	video.control.duration_ms = 120000; video.media.playback = {"details": {"seekable": "yes"}}
	bridge.batch.append({"action": "next_end", "token": 8}); poll(session)
	check(video.control.target_ms == 119999 and video.requested_play, "Protocol Next without a preset uses the existing endpoint fallback")
	video._pending_revision.clear(); video._waiting_first = false; video.control.pending = false; video.control.in_flight = 0
	video.media.state = "ended"; video.media.error = ""
	var final_ticket := {"source_epoch": 1, "frame_id": 7, "pts_us": 119990000}
	video.media.last_pair = final_ticket.duplicate(); video.media.last_pair.slot_token = 11
	video.media.playback = {"eof_source_resolved": true, "eof_pair_post_draw": true, "eof_source_ticket": final_ticket, "eof_presented_slot": 11}
	poll(session); check(bridge.published.ended, "Verified presented EOF permits native preset continuation")
	video.loop_enabled = true; poll(session)
	check(not bridge.published.ended, "Repeat-one suppresses automatic preset continuation")
	video.loop_enabled = false; video.media.state = "failed"; poll(session)
	check(not bridge.published.ended and bridge.published.error, "Playback failure cannot consume the preset as natural EOF")
	session.finish()
	cast_default_depth(video, bridge)
	# A phone gallery casts photos to the same transport: they belong to photo mode.
	session.detach(); session.previous = {}; owner.photo_active = false; owner.player_menu = owner.video_menu; video.close_video()
	bridge.offer = {"action": "request", "token": 90, "uri": "http://192.168.1.20/item/90", "title": "Phone photo", "start_ms": 0, "kind": "image"}
	bridge.batch.append(bridge.offer.duplicate()); poll(session)
	check(session.token == 90 and session.photo_cast and owner.photo_active and owner.player_menu == owner.photo_menu, "A declared picture opens in photo mode")
	check(owner.photo.opened.back() == "http://192.168.1.20/item/90" and owner.photo.ephemeral_uri == owner.photo.local_uri and video.cast_token == 0 and not video.media.accepts(video.media.session_id), "The picture never reaches the video player and leaves no record")
	poll(session)
	check(bridge.published.get("state") == "PLAYING" and int(bridge.published.get("token", 0)) == 90, "The sender sees its picture as shown")
	bridge.batch.append({"action": "seek", "token": 90, "position_ms": 5000}); bridge.batch.append({"action": "pause", "token": 90}); poll(session)
	check(session.token == 90 and owner.photo_active, "Transport commands have nothing to act on for a picture")
	bridge.offer = {"action": "request", "token": 91, "uri": "http://192.168.1.20/item/91", "title": "Next photo", "start_ms": 0, "kind": "image"}
	bridge.batch.append(bridge.offer.duplicate()); poll(session)
	check(session.token == 91 and owner.photo.opened.back().ends_with("/91"), "Stepping through the phone gallery replaces the cast picture without asking")
	var closed_before: int = owner.closed
	bridge.batch.append({"action": "stop", "token": 91}); poll(session)
	check(session.token == 0 and not session.photo_cast and not owner.photo_active and owner.closed == closed_before + 1, "Sender Stop closes the cast picture")
	# No type from the sender, no extension: the demuxer's answer moves it before a minute of waiting.
	bridge.offer = {"action": "request", "token": 92, "uri": "http://192.168.1.20/item/92", "title": "Untyped", "start_ms": 0, "kind": ""}
	bridge.batch.append(bridge.offer.duplicate()); poll(session)
	check(session.token == 92 and not session.photo_cast and video.cast_token == 92, "An untyped offer starts in the video player")
	video.media.playback = {"details": {"file_format": "mov,mp4,m4a,3gp,3g2,mj2"}}; poll(session)
	check(not session.photo_cast and video.cast_token == 92, "A real video stays where it is")
	video.media.playback = {"details": {"file_format": "jpeg_pipe"}}; poll(session)
	check(session.photo_cast and owner.photo_active and owner.photo.opened.back().ends_with("/92") and video.cast_token == 0 and session.token == 92, "A still picture found by the demuxer moves to photo mode under the same cast")
	owner.photo.close_image(); owner.photo_active = false; owner.player_menu = owner.video_menu
	closed_before = owner.closed; poll(session)
	check(session.token == 0 and bridge.active == 0 and owner.closed == closed_before, "Leaving the picture in the headset ends the cast without closing what came after")
	session.close(); menu.free(); library.free(); video.free(); owner.dispose()
	await process_frame
	for message in failures: push_error(message)
	print("Cast receiver: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func cast_default_depth(video: Node3D, bridge: RefCounted) -> void:
	video.default_auto_depth = true
	for kind in ["mono", "stereo", "spatial", "large_flat", "live", "partial", "manual_off", "strength_off", "format_first", "opening_unknown", "no_duration", "no_state"]:
		video.open_cast("http://192.168.1.20/auto.mp4", "Phone video", 80, 12000, false)
		check(not video.depth_requested and video._default_depth_pending, "Cast waits for actual format and capabilities: " + kind)
		video.media.format = {"width": 1920, "height": 1080, "stereo_mode": "sbsl" if kind == "stereo" else "mono", "spatial_video": kind == "spatial"}
		if kind == "large_flat": video.media.format = {"width": 7680, "height": 4320}
		var before: int = bridge.revisions.size()
		if kind == "format_first": video._complete_layout()
		if kind == "manual_off": video.set_depth(false)
		if kind == "strength_off": video.set_depth_strength(0)
		if kind == "opening_unknown":
			video._on_state(video.media.session_id, JSON.stringify({"state": "opening", "details": {"seekable": "no"}}))
			check(video._default_depth_pending, "Incomplete opening capabilities cannot discard the default")
		if kind != "no_state": video._on_state(video.media.session_id, JSON.stringify({"state": "paused", "details": {"position_seconds": "12", "duration_seconds": "0" if kind == "no_duration" else "120", "seekable": "no" if kind == "live" else "yes", "partially_seekable": "yes" if kind == "partial" else "no"}}))
		video._complete_layout()
		var expected: bool = kind in ["mono", "live", "partial", "format_first", "opening_unknown", "no_duration", "no_state"]
		check(video.depth_requested == expected and video.auto_depth == expected, "Cast default obeys format, capability and manual override: " + kind)
		check(not video.requested_play and not video._remember_file, "Default conversion preserves paused intent and ephemeral privacy: " + kind)
		check(video._pending_revision.get("depth", false) == expected or (expected and bridge.revisions.size() > before and bridge.revisions.back().depth), "Eligible cast requests native depth conversion: " + kind)
	video.default_auto_depth = false
	video.open_cast("http://192.168.1.20/auto.mp4", "Phone video", 81, 0)
	check(not video._default_depth_pending and not video.depth_requested, "Disabled global default retains 2D casts")
