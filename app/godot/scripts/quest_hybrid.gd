extends Node
## Isolated Quest Debug APK: opens the system window (QuestPanelActivity), a plain Android screen
## with its own player. The window shares files with this app, never live engine objects: the film on
## screen crosses over by its name and position, both ways.
const I18n := preload("res://scripts/i18n.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const DepthPosition := preload("res://scripts/depth_position.gd")
const DepthForeground := preload("res://scripts/depth_foreground.gd")
const DepthEdgeSteady := preload("res://scripts/depth_edge_steady.gd")
const DepthEdgeFade := preload("res://scripts/depth_edge_fade.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const DepthBackend := preload("res://scripts/depth_backend.gd")
## The very end would finish the film again on arrival.
const END_MARGIN_MS := 1500
const SUBTITLE_WAIT_MS := 15000
const DARK_FRAMES := 4
const AWAY := -1000.0 # metres down
var app: Node
var bridge: Object
enum { HERE, BACK, ASKED } # BACK: this app came to the front, ASKED: the window is asked for its film
var state := BACK
var subtitle := {} # chosen in the window, until its film is open here again
var _subtitle_until := 0
var depth := {} # 2D to 3D chosen in the window, the same
var _leaving := "" # the film for the window, while the last pictures turn black
var _leaving_frames := 0
var _hidden := {} # what the black picture replaced; empty while the scene shows

func _init(player: Node, plugin: Object) -> void:
	app = player
	process_priority = 10000 # after the menus have placed their layers, see _hide_layers
	bridge = plugin

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED: state = BACK

func _process(_delta: float) -> void:
	if not _leaving.is_empty():
		_hide_layers()
		_leaving_frames -= 1
		if _leaving_frames <= 0:
			bridge.switch_mode(_leaving)
			_leaving = ""
		return
	if not _hidden.is_empty():
		if bridge.busy():
			_hide_layers()
			return
		_show_scene()
	if not subtitle.is_empty() and not app.video.parked: _show_subtitle()
	if not depth.is_empty() and not app.video.parked: _show_depth()
	if state == HERE and not app.video.parked: return
	# With the headset only: until then the window may still be the one in use, or just opening.
	if not app._input_focused() or bridge.busy(): return
	if state != ASKED:
		state = ASKED
		bridge.ask_window()
		return
	if bridge.asking(): return
	state = HERE
	var left: String = bridge.take_film()
	var film: Variant = JSON.parse_string(left) if not left.is_empty() else null
	if film is Dictionary and not str(film.get("uri", "")).is_empty(): receive(film)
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
		"layout": 0 if video.swap_eyes else [0, 1, 2, 1, 2][layout], "half": layout > 2,
		"depth": video.depth_requested and layout == 0}
	var details: Dictionary = video.media.playback.get("details", {})
	for track in details.get("audio_tracks", []):
		# Sound added by this app (a cloned voice) is not in the file.
		if int(track.get("id", 0)) == int(details.get("audio_track_id", 0)) and not track.get("external", false): film.audio = int(track.id)
	var shown := _shown_subtitle(details.get("subtitle_tracks", []))
	if not shown.is_empty(): film.subtitle = shown
	return film

## A file goes by its name, or by its address when this app downloaded it: the window numbers files on its own.
func _shown_subtitle(tracks: Array) -> Dictionary:
	var video = app.video
	var id: int = video.subtitles.requested_track
	# Nothing found or chosen yet: the window looks by the same rules.
	if id < 0 or (id == 0 and (video._subtitle_auto_pending or video._track_restore.has("subtitle"))): return {}
	if id == 0: return {"id": 0}
	for track in tracks:
		if int(track.get("id", 0)) != id: continue
		var shown := {"id": id, "delay": video.subtitles.requested_delay}
		if track.get("external", false):
			shown.source = str(track.get("source_uri", track.get("source_file", "")))
			if shown.source.is_empty(): return {}
			shown.title = str(track.get("title", ""))
			shown.encoding = str(track.get("encoding", "auto"))
		return shown
	return {}

func _show_subtitle() -> void:
	var video = app.video
	if video.local_uri != subtitle.uri or Time.get_ticks_msec() > _subtitle_until:
		subtitle = {}
		return
	var details: Dictionary = video.media.playback.get("details", {})
	if not details.has("subtitle_tracks") or video._subtitle_load_request > 0: return
	var id := int(subtitle.get("id", 0))
	var source := str(subtitle.get("source", ""))
	if not source.is_empty():
		id = -1
		for track in details.subtitle_tracks:
			if track.get("external", false) and source in [str(track.get("source_uri", "")), str(track.get("source_file", ""))]: id = int(track.id)
		if id < 0:
			if video.select_subtitle_uri(source) if source.contains("://") else video.select_subtitle_file(source): subtitle = {}
			return
	if video.set_subtitle_track(id): subtitle = {}

## Another film than before: once it plays, its own memory has been read.
func _show_depth() -> void:
	var video = app.video
	if video.local_uri != depth.uri or Time.get_ticks_msec() > _subtitle_until: depth = {}
	elif video.media.frame_counter > 0:
		if video.depth_requested != depth.on: video.set_depth(depth.on)
		depth = {}

func receive(film: Dictionary) -> void:
	var video = app.video
	var uri := str(film.uri)
	var position := int(film.get("position_ms", 0))
	var duration := int(film.get("duration_ms", 0))
	var ended := duration > 0 and position >= duration - END_MARGIN_MS
	if ended: position = maxi(0, duration - END_MARGIN_MS)
	if film.get("subtitle") is Dictionary:
		subtitle = film.subtitle.merged({"uri": uri})
	if film.has("depth"): depth = {"uri": uri, "on": bool(film.depth)}
	_subtitle_until = Time.get_ticks_msec() + SUBTITLE_WAIT_MS
	if video.parked and video.local_uri == uri:
		video.unpark(position, film.get("playing", false), depth.get("on"))
	elif film.get("open", false) and (video.parked or not (app.photo_active or app._has_open_media())):
		video.resume_override = {"uri": uri, "position_ms": position}
		video.exact_start = true
		app._on_library_chosen(uri, str(film.name))
		video.exact_start = false
		video.resume_override = {}
		if not film.get("playing", false): video.requested_play = false
	# Whatever was opened here since then stays; the window's film only keeps its place.
	elif video.history_enabled and (video.parked or video.local_uri != uri) and not video.recent_files.lookup(uri).is_empty():
		video.recent_files.save_progress(uri, position, duration, ended, true)

func can_switch(menu: Node3D) -> bool:
	if not bridge.can_switch() or not _leaving.is_empty(): return false
	if app.video.parked: return false # its film is still on its way here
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
	# Also for the films opened there.
	var languages := TrackLanguage.resolve(app.video.track_preferences, I18n.choice, OS.get_locale())
	film.subtitle_rule = {"auto": app.video.subtitle_auto_load, "order": languages.subtitle, "reading": languages.script}
	film.depth_view = _depth_view()
	_leaving = JSON.stringify(film)
	_leaving_frames = DARK_FRAMES
	_hide_scene()
	menu.refresh_session_controls()

func _depth_view() -> Dictionary:
	var video = app.video
	return {"strength": video.depth_strength, "convergence": DepthPosition.convergence(video.depth_position),
		"foreground": DepthForeground.scale(video.depth_foreground), "stretch": app._depth_render_mode() == "stretch",
		"steady": DepthEdgeSteady.load_enabled(app.settings), "fade": DepthEdgeFade.load_enabled(app.settings),
		"motion": DepthMotion.mode(DepthMotion.load_value(app.settings)), "cpu": app._depth_backend() == DepthBackend.CPU}

## The system keeps this app's last picture behind the window until its home is loaded, 15 seconds on
## one Quest 3. It must not be the scene and the menu.
func _hide_scene() -> void:
	var camera: Camera3D = app.xr_camera
	_hidden = {"mask": camera.cull_mask, "environment": camera.environment}
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color.BLACK
	_hide_layers()

## Every frame, as the menus place their layers in every frame. They only move out of sight: an invisible
## layer frees its swapchain, and menu_composition.gd then crashes the engine when the session stops.
func _hide_layers() -> void:
	app.xr_camera.cull_mask = 0
	for layer in app.find_children("*", "OpenXRCompositionLayer", true, false):
		if layer.position.y > AWAY / 2: layer.position.y += AWAY

func _show_scene() -> void:
	app.xr_camera.cull_mask = _hidden.mask
	app.xr_camera.environment = _hidden.environment
	for layer in app.find_children("*", "OpenXRCompositionLayer", true, false):
		if layer.position.y < AWAY / 2: layer.position.y -= AWAY
	_hidden = {}
