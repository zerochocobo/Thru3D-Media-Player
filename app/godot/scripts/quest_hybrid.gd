extends Node
## Isolated Quest Debug APK: opens the system window (QuestPanelActivity), a plain Android screen
## with its own player. The window shares files with this app, never live engine objects: the film on
## screen crosses over by its name and position, both ways.
const I18n := preload("res://scripts/i18n.gd")
const SeekPolicy := preload("res://scripts/seek_policy.gd")
## The very end would finish the film again on arrival.
const END_MARGIN_MS := 1500
const SAME_PLACE_MS := 500
var app: Node
var bridge: Object
var arriving := {} # the window's film, until this app has the headset

func _init(player: Node, plugin: Object) -> void:
	app = player
	bridge = plugin

func _ready() -> void:
	_take_film()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED: _take_film()

func _take_film() -> void:
	var left: String = bridge.take_film()
	var film: Variant = JSON.parse_string(left) if not left.is_empty() else null
	if film is Dictionary and not str(film.get("uri", "")).is_empty(): arriving = film

func _process(_delta: float) -> void:
	if not app._input_focused(): return
	if app.video.parked:
		if bridge.busy(): return # still leaving for the window
		_take_film()
	if not arriving.is_empty():
		var film := arriving
		arriving = {}
		receive(film)
	# The window left nothing for it: the film waits where it went.
	if app.video.parked: app.video.unpark(int(playing_film().get("position_ms", 0)), false)

## The film playing now if the window can play it too: an ordinary file in the headset's storage.
## Network sources need this app's readers; discs and frame-sequential 3D need its decoders.
func playing_film() -> Dictionary:
	var video = app.video
	if app.photo_active or not app._has_open_media() or video.cast_token > 0 or video.vr_passthrough.active(): return {}
	if not video.local_uri.begins_with("file://") or video.local_uri.to_lower().ends_with(".iso"): return {}
	if video.disc.playing >= 0 or video.disc.menu_session or video.frame_sequential: return {}
	var layout: int = video.stereo_layout()
	var at: int = video.control.display_position_ms()
	var film := {"uri": video.local_uri, "name": video._layout_basename, "duration_ms": video.control.duration_ms,
		# Before its first picture a film has no clock yet, only the place it opens at.
		"position_ms": at if at > 0 or video.media.frame_counter > 0 else video._open_start_ms,
		"playing": video.requested_play, "remember": video.history_enabled,
		# The system cannot exchange the eyes, so such a film starts flat.
		"layout": 0 if video.swap_eyes else [0, 1, 2, 1, 2][layout], "half": layout > 2}
	var details: Dictionary = video.media.playback.get("details", {})
	for track in details.get("audio_tracks", []):
		# Sound added by this app (a cloned voice) is not in the file.
		if int(track.get("id", 0)) == int(details.get("audio_track_id", 0)) and not track.get("external", false): film.audio = int(track.id)
	return film

func receive(film: Dictionary) -> void:
	var video = app.video
	var uri := str(film.uri)
	var position := int(film.get("position_ms", 0))
	var duration := int(film.get("duration_ms", 0))
	var ended := duration > 0 and position >= duration - END_MARGIN_MS
	if ended: position = maxi(0, duration - END_MARGIN_MS)
	if video.parked and video.local_uri == uri:
		video.unpark(position, film.get("playing", false))
	elif app._has_open_media() and not app.photo_active and video.local_uri == uri:
		video.requested_play = film.get("playing", false)
		if absi(position - video.control.display_position_ms()) > SAME_PLACE_MS: video.seek_absolute(position, SeekPolicy.EXACT)
		elif video.requested_play and not video._waiting_first: video._set_backend_playing(video.media.session_id, true)
		video.changed.emit()
	elif film.get("open", false):
		video.resume_override = {"uri": uri, "position_ms": position}
		video.exact_start = true
		app._on_library_chosen(uri, str(film.name))
		video.exact_start = false
		video.resume_override = {}
		if not film.get("playing", false): video.requested_play = false
	elif video.history_enabled and not video.recent_files.lookup(uri).is_empty():
		video.recent_files.save_progress(uri, position, duration, ended, true)

func can_switch(menu: Node3D) -> bool:
	if not bridge.can_switch(): return false
	if app.video.parked or not arriving.is_empty(): return false # the film is still on its way here
	if menu == app.video_menu: return not playing_film().is_empty()
	return menu.section == menu.Section.RECENT and not menu.archives.browsing and menu._file_browsing_plain() \
		and not menu.compact and not menu.playback_expanded and not app._has_open_media()

func sync_footer(menu: Node3D) -> void:
	# Anchor to the actual leftmost session button. Eye pointing is optional.
	var show := can_switch(menu)
	var pitch: float = menu.FOOTER_DIAMETER + menu.FOOTER_GAP
	var point := Vector2.ZERO
	var old := -1
	var neighbour: int = menu.EYE_SWITCH if menu._footer_state.get("eye_switch", false) else menu.FOLLOW
	for index in menu._buttons.size():
		var button: Dictionary = menu._buttons[index]
		if button.target == neighbour: point = button.rect.get_center() - Vector2(pitch, 0)
		if button.target == menu.SWITCH_QUEST_MODE: old = index
	if old >= 0:
		var previous: Dictionary = menu._buttons[old]
		if show and previous.rect.get_center().is_equal_approx(point): return
		previous.node.free()
		menu._buttons.remove_at(old)
		menu._tips.erase(menu.SWITCH_QUEST_MODE)
	elif not show: return
	if show:
		menu._footer_button(menu.SWITCH_QUEST_MODE, "floating_window", point,
			false, true, I18n.t("Window mode"))
	if menu != app.video_menu: # the player keeps its music entry elsewhere
		menu.music_quick.anchor.x = point.x - pitch if show else menu.MUSIC_ENTRY_X
		menu.refresh_music_quick_controls()

func switch_mode(menu: Node3D) -> void:
	if not can_switch(menu): return
	if app.settings.save(app.settings_path) != OK: return
	var film := {}
	if menu == app.video_menu:
		film = playing_film()
		app.video.checkpoint_playback()
		app.video.pause_playback()
		app.video.park()
	bridge.switch_mode(JSON.stringify(film) if not film.is_empty() else "")
	menu.refresh_session_controls()
