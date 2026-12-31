extends RefCounted
const Methods := preload("res://scripts/platform_methods.gd")
const Capabilities := preload("res://scripts/cast_capabilities.gd")
var host: Node
var platform: Object
var enabled := false
var token := 0
var pending := {}
var previous := {}
var status := {}
var _next_poll := 0
var _ui_key := ""
var _presented := 0
## The active cast is a picture shown in photo mode; the sender's transport commands have nothing to act on.
var photo_cast := false
var _offer := {}
## Container names FFmpeg gives a still picture read as a "video" (jpeg_pipe, png_pipe, ...).
const STILL_FORMATS := ["image2", "gif", "apng", "avif"]
## Reception left on comes back with the next start, once the app is in front and the first page is drawn.
const RESTORE_DELAY_MS := 3000
## A headset just woken may not have its Wi-Fi yet, and the receiver gives up without a network.
const RESTORE_RETRY_MS := 15000
const RESTORE_TRIES := 8
var _restore_at := 0
var _restore_left := 0

func bind(owner_node: Node, bridge: Object) -> void:
	host = owner_node; platform = bridge
	if supported() and _remembered():
		_restore_at = Time.get_ticks_msec() + RESTORE_DELAY_MS; _restore_left = RESTORE_TRIES

func _remembered() -> bool:
	var settings: Variant = host.get("settings")
	return settings is ConfigFile and settings.get_value("casting", "receive", false) is bool and settings.get_value("casting", "receive", false)

## Only the viewer's own press is kept: closing the app or a failed start leaves the choice alone.
func _remember() -> void:
	var settings: Variant = host.get("settings")
	if not settings is ConfigFile: return
	settings.set_value("casting", "receive", enabled); settings.save(host.settings_path)

func _restore() -> void:
	if Time.get_ticks_msec() < _restore_at or (host.has_method("_input_focused") and not host._input_focused()): return
	_restore_at = 0
	if token > 0 or not pending.is_empty() or _mirroring(): return
	_restore_left -= 1
	enabled = platform.dlna_receiver_enable(true)
	DiagnosticLog.record("cast_restored", {"enabled": enabled, "tries_left": _restore_left})
	if not enabled and _restore_left > 0: _restore_at = Time.get_ticks_msec() + RESTORE_RETRY_MS
	refresh()

func _mirroring() -> bool:
	var airplay: Object = host.get("airplay_session")
	return is_instance_valid(airplay) and int(airplay.status.get("active", 0)) > 0

func supported() -> bool:
	return Methods.supports(platform, "dlna_receiver_enable")

func snapshot() -> Dictionary:
	var airplay: Object = host.get("airplay_session") if is_instance_valid(host) else null
	var airplay_status: Dictionary = airplay.status if is_instance_valid(airplay) else {}
	var airplay_error := str(airplay_status.get("receiver_error", ""))
	var mirror_protocol := str(airplay_status.get("protocol", "AirPlay"))
	if mirror_protocol == "AirPlay" and int(airplay_status.get("active", 0)) > 0:
		if airplay_error.is_empty(): airplay_error = str(airplay_status.get("error", ""))
		if airplay_error.is_empty(): airplay_error = str(airplay_status.get("audio_error", ""))
	return {"supported": supported(), "enabled": enabled, "active": token > 0, "pending": pending.duplicate() if _presented == int(pending.get("token", 0)) else {}, "return_available": token == 0 and not previous.is_empty(), "name": status.get("name", "Thru3D"), "error": status.get("error", ""),
		"airplay_state": airplay_status.get("state", "off"), "airplay_pin": airplay.pairing_code if is_instance_valid(airplay) else "", "airplay_error": airplay_error}

func refresh() -> void:
	if not is_instance_valid(host): return
	var state := snapshot()
	var key := str(state)
	if key == _ui_key: return
	if host.player_menu and host.player_menu.has_pointer_capture(): return
	if host.recent_menu.has_pointer_capture(): return
	_ui_key = key
	host.recent_menu.cast_state = state
	host.video_menu.cast_state = state
	host.recent_menu.refresh()
	host.video_menu.refresh()

func command(action: String) -> void:
	match action:
		"airplay_cancel":
			var airplay: Object = host.get("airplay_session")
			if is_instance_valid(airplay): airplay.disconnect_sender()
		"toggle":
			if not supported(): return
			_restore_at = 0; _restore_left = 0
			if enabled:
				finish(); detach(); platform.dlna_receiver_enable(false); enabled = false
			else:
				enabled = platform.dlna_receiver_enable(true); status = {}
			_remember()
		"accept": accept()
		"reject":
			if not pending.is_empty(): platform.dlna_receiver_reject(int(pending.token))
			pending = {}
		"return": restore()
		"dismiss": previous = {}
	refresh()

## Typing (passwords, server or account fields) must never be interrupted by a LAN sender.
func _typing() -> bool:
	return host.recent_menu.has_method("text_entry_active") and host.recent_menu.text_entry_active()

func busy() -> bool:
	return host.video.media.accepts(host.video.media.session_id) or host.photo_active or (host.puzzle_game and host.puzzle_game.active) or host.recent_menu.voice_manager.opened

## A held offer says why once per token: a sender that "does nothing" (QIYU user, 2026-11-19) left no trace.
var _held := ""
func _hold(reason: String) -> void:
	var key := str(pending.get("token", 0)) + ":" + reason
	if key == _held: return
	_held = key
	DiagnosticLog.record("cast_offer_held", {"token": int(pending.get("token", 0)), "reason": reason})

func _present_offer() -> void:
	if pending.is_empty() or _presented == int(pending.token): return
	if (host.video != null and host.video.vr_passthrough.active()): _hold("ai_passthrough"); return
	if (host.puzzle_game and host.puzzle_game.active) or host.recent_menu.voice_manager.opened or _typing(): _hold("editor_or_game"); return
	if host.recent_menu.has_pointer_capture() or (host.player_menu and host.player_menu.has_pointer_capture()): _hold("pointer_capture"); return
	var from_token := int(pending.get("from_token", 0))
	if from_token > 0:
		if from_token == token: accept()
		else:
			platform.dlna_receiver_reject(int(pending.token)); pending = {}
		return
	_presented = int(pending.token)
	var idle := not busy()
	# The sender handed over an address and never pressed play: the user decides, even with nothing open.
	var ask: bool = pending.get("ask", false)
	pending["idle"] = idle
	DiagnosticLog.record("cast_offer", {"token": _presented, "busy": not idle, "follow_up": from_token > 0, "ask": ask})
	# A sender stepping through its gallery replaces the picture it put there itself.
	if not ask and (idle or (photo_cast and token > 0)): accept()
	elif idle and host.recent_menu.visible: pass # The open library draws the question itself.
	elif idle or host.photo_active: host._show_full_library()
	else: host._show_player_menu()

func tick() -> void:
	if _restore_at > 0: _restore()
	if not enabled or Time.get_ticks_msec() < _next_poll: return
	_next_poll = Time.get_ticks_msec() + 200
	var data: Variant = JSON.parse_string(platform.dlna_receiver_poll())
	if not data is Dictionary: return
	status = data
	if _restore_left > 0:
		if data.get("running", false): _restore_left = 0
		elif _restore_at == 0 and not str(data.get("error", "")).is_empty(): _restore_at = Time.get_ticks_msec() + RESTORE_RETRY_MS
	if token > 0 and int(data.get("active_token", 0)) != token: finish()
	if token > 0 and photo_cast and not host.photo_active: finish()
	if not pending.is_empty() and int(data.get("pending_token", 0)) != int(pending.token): pending = {}
	if data.is_empty(): enabled = false
	if token > 0 and int(data.get("active_token", 0)) == token: _update_navigation(data)
	for event in data.get("events", []):
		if not event is Dictionary: continue
		if event.get("action") == "request":
			if int(event.get("token", 0)) == int(data.get("pending_token", 0)):
				# The sender pressed play after all: no longer a question, but a request like any other.
				if pending.get("ask", false) and not event.get("ask", false) and int(pending.get("token", 0)) == int(event.token): _presented = 0
				pending = event
		elif int(event.get("token", 0)) == token and token > 0:
			var video: Node = host.video
			if photo_cast:
				if str(event.get("action")) == "stop": finish()
				continue
			if (host.video != null and host.video.vr_passthrough.active()) and event.get("action") != "stop": continue
			match str(event.get("action")):
				"play":
					if not video.requested_play or video.media.state == "ended": video.toggle_play()
				"pause":
					if video.requested_play: video.toggle_play()
				"stop": finish()
				"seek": video.seek_absolute(int(event.position_ms))
				"next_end": navigate(1)
				"volume": host._on_menu_volume(float(event.value), false)
				"mute": host._on_menu_volume(unmute_level(video), bool(event.value))
	_present_offer()
	if token > 0 and not photo_cast and _still_picture(): _move_to_photo()
	if token > 0 and photo_cast:
		platform.dlna_receiver_publish(JSON.stringify({"token": token, "state": "PLAYING", "position_ms": 0, "duration_ms": 0, "seekable": false}))
	elif token > 0:
		var video: Node = host.video
		var state := "TRANSITIONING"
		if video.media.state in ["failed", "closed", "ended"]: state = "STOPPED"
		elif not video._waiting_first and video.media.state in ["playing", "paused", "ready"]: state = "PLAYING" if video.requested_play else "PAUSED_PLAYBACK"
		var caps := Capabilities.capabilities(video)
		platform.dlna_receiver_publish(JSON.stringify({"token": token, "state": state, "position_ms": video.control.observed_position_ms, "duration_ms": video.control.duration_ms, "seekable": caps.seek, "volume": video.system_volume.level() if video.system_volume.supported() else video.audio_volume, "muted": video.audio_muted or (video.system_volume.supported() and video.system_volume.level() == 0), "error": video.media.state == "failed", "ended": not video.loop_enabled and video.playback_end_ready()}))
	refresh()

func _update_navigation(data: Dictionary) -> void:
	var navigation := {"has_previous": bool(data.get("has_previous", false)), "has_next": bool(data.get("has_next", false)), "navigation_pending": bool(data.get("navigation_pending", false))}
	if host.video.cast_navigation == navigation: return
	host.video.cast_navigation = navigation
	host.video.changed.emit()

## Query the renderer atomically; stale UI or a pending foreign offer must never trigger fallback.
func navigate(direction: int) -> bool:
	if (host.video != null and host.video.vr_passthrough.active()): return false
	if token <= 0 or host.video.cast_token != token or direction not in [-1, 1]: return false
	if Methods.supports(platform, "dlna_receiver_navigate"):
		var result := int(platform.dlna_receiver_navigate(token, direction))
		if result < 0: return false
		if result > 0:
			_update_navigation({"navigation_pending": true}); _next_poll = 0
			return true
	if direction < 0 or not host.video.skip_cast_to_end(): return false
	host.playback_mode = "single"
	return true

## System volume reads 0 while muted; unmuting must return to the last audible level.
static func unmute_level(video: Node) -> float:
	if not video.system_volume.supported(): return video.audio_volume
	return video.system_volume.last_nonzero if video.audio_muted or video.audio_volume <= 0 else video.audio_volume

func accept() -> void:
	if (host.video != null and host.video.vr_passthrough.active()): return
	if pending.is_empty(): return
	# Independent editors/games must be closed by the user, never discarded by a LAN sender.
	if (host.puzzle_game and host.puzzle_game.active) or host.recent_menu.voice_manager.opened or _typing(): return
	var offer: Variant = JSON.parse_string(platform.dlna_receiver_accept(int(pending.token)))
	DiagnosticLog.record("cast_accept", {"token": int(pending.token), "opened": offer is Dictionary and not offer.is_empty()})
	pending = {}
	if not offer is Dictionary or offer.is_empty(): return
	_return_mirror()
	_save_previous()
	token = int(offer.token)
	_offer = {"uri": str(offer.uri), "title": str(offer.title)}
	if str(offer.get("kind", "")) == "image": _start_photo(str(offer.uri), str(offer.title), "declared")
	else: _start_player(str(offer.uri), str(offer.title), token, int(offer.get("start_ms", 0)), bool(offer.get("playing", true)))
	_update_navigation(offer)
	refresh()

func busy_editor() -> bool:
	return host.video.vr_passthrough.active() or (host.puzzle_game and host.puzzle_game.active) or host.recent_menu.voice_manager.opened or _typing()

## AirPlay supplies a live source to exactly the same player and transition as DLNA.
func open_mirror(uri: String, epoch: int) -> void:
	_save_previous()
	detach()
	_start_player(uri, "AirPlay", epoch, 0, true)
	refresh()

func _return_mirror() -> void:
	var airplay: Object = host.get("airplay_session")
	if is_instance_valid(airplay): airplay.return_to_pip()

func _save_previous() -> void:
	if str(host.video.local_uri).begins_with("airplayvideo://"): return
	if token == 0 and previous.is_empty():
		var viewer: Node = host._viewer()
		if host.photo_active or host.video.media.accepts(host.video.media.session_id):
			previous = {"photo": host.photo_active, "uri": viewer.local_uri, "title": viewer.display_name, "position": host.video.control.observed_position_ms, "playing": host.video.requested_play,
				"queue": host.video_queue.duplicate(true), "queue_context": host.video_queue_pages.context.duplicate(true), "mode": host.video.capture_cast_view(), "playback_mode": host.playback_mode,
				"metadata": host.video._bookmark_metadata.duplicate(true), "location": viewer.source_location.duplicate(true)}
			if host.photo_active:
				previous.photo_queue = host.photo.queue.duplicate(true)
				previous.photo_directory = host.photo.directory._context.duplicate(true)

## The sender gave no type and the address has no extension: the player's demuxer is the first to know.
func _still_picture() -> bool:
	var video: Node = host.video
	if video.cast_token != token or video.media.frame_counter > 0 or _offer.is_empty(): return false
	var format := str(video.media.playback.get("details", {}).get("file_format", ""))
	return format.ends_with("_pipe") or format in STILL_FORMATS

func _move_to_photo() -> void:
	_start_photo(str(_offer.uri), str(_offer.title), "detected")

func _start_photo(uri: String, title: String, reason: String) -> void:
	DiagnosticLog.record("cast_photo", {"token": token, "reason": reason})
	host._cancel_video_queue_wait()
	if host.video_directory: host.video_directory.cancel()
	host.video_queue_pages.cancel(); host.video_queue_pages.context = {}; host.video_queue.clear()
	host.recent_menu.dismiss(); host.video_menu.dismiss()
	host._prepare_cast_switch()
	host.stick_controls.suspend()
	host.video.close_video(); host.video.cast_token = 0; host.video.cast_navigation = {}
	host.playback_mode = "single"
	photo_cast = true
	host.photo_active = true; host.player_menu = host.photo_menu
	host.photo.ephemeral_uri = uri
	host.photo.open_image(uri, title, [], {"cast": true})
	host._show_player_menu()

func _start_player(uri: String, title: String, owner_token: int, start_ms: int, playing: bool) -> void:
	photo_cast = false
	host._cancel_video_queue_wait()
	if host.video_directory: host.video_directory.cancel()
	host.video_queue_pages.cancel(); host.video_queue_pages.context = {}; host.video_queue.clear()
	host.photo.close_image(); host.photo_active = false; host.player_menu = host.video_menu
	host.recent_menu.dismiss(); host.video_menu.dismiss()
	host._prepare_cast_switch()
	host.stick_controls.suspend()
	host.video.close_video()
	host.playback_mode = "single"
	host.video.open_cast(uri, title, owner_token, start_ms, playing)
	host._show_player_menu()

func detach() -> void:
	if supported(): platform.dlna_receiver_detach()
	token = 0; pending = {}; _presented = 0; host.video.cast_token = 0; host.video.cast_navigation = {}
	photo_cast = false; _offer = {}
	refresh()

func local_selection() -> void:
	_return_mirror()
	detach(); previous = {}
	refresh()

## Phone Stop / lost ownership: end only this cast. A newer offer from the same
## poll batch (Stop → SetAVTransportURI → Play) must stay acceptable.
func finish() -> void:
	var ended := token
	if ended > 0 and Methods.supports(platform, "dlna_receiver_finish"): platform.dlna_receiver_finish(ended)
	var picture := photo_cast
	token = 0; host.video.cast_token = 0; host.video.cast_navigation = {}
	photo_cast = false; _offer = {}
	# A picture the user already left is not "current media" any more: leave what they opened since.
	if ended > 0 and (not picture or host.photo_active): host._close_current_media()
	refresh()

func restore() -> void:
	if token > 0 or previous.is_empty(): return
	_return_mirror()
	var saved := previous.duplicate(true)
	previous = {}
	host._prepare_cast_switch()
	host.recent_menu.dismiss()
	host.photo_active = saved.photo
	if saved.photo:
		host.player_menu = host.photo_menu
		host.photo.open_image(str(saved.uri), str(saved.title), saved.photo_queue, saved.location)
		host.photo.start_directory(saved.photo_directory)
	else:
		host.player_menu = host.video_menu
		host.video_queue.assign(saved.queue); host.video_queue_pages.context = saved.queue_context
		host.playback_mode = saved.playback_mode
		host.video.requested_play = bool(saved.playing)
		# Reuse the still-granted source and metadata, independent of the current library folder.
		host.video.open_local(str(saved.uri), str(saved.title), int(saved.position), true, false, "", saved.metadata)
		host.video.restore_cast_view(saved.mode)
	host._show_player_menu()
	refresh()

func close() -> void:
	if supported(): platform.dlna_receiver_enable(false)
	enabled = false; token = 0; pending = {}; previous = {}
