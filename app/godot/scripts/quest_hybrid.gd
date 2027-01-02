extends Node
## Quest and PICO packages: opens the system window (QuestPanelActivity), a plain Android screen
## with its own player. The window shares files with this app, never live engine objects: the film on
## screen or the open book crosses over by its name and position, both ways.
const I18n := preload("res://scripts/i18n.gd")
const TrackLanguage := preload("res://scripts/track_language.gd")
const DepthPosition := preload("res://scripts/depth_position.gd")
const DepthForeground := preload("res://scripts/depth_foreground.gd")
const DepthEdgeSteady := preload("res://scripts/depth_edge_steady.gd")
const DepthEdgeFade := preload("res://scripts/depth_edge_fade.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthModel := preload("res://scripts/depth_model.gd")
const SoundField := preload("res://scripts/sound_field.gd")
const SoundEars := preload("res://scripts/sound_ears.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const Methods := preload("res://scripts/platform_methods.gd")
## The very end would finish the film again on arrival.
const END_MARGIN_MS := 1500
const SUBTITLE_WAIT_MS := 15000
const DARK_FRAMES := 4
const FACE_SECONDS := 1.5
const FACE_ANGLE := deg_to_rad(12.0)
## Both players can open these; http is a film of a DLNA server.
const CARRIED := ["file://", "smb://", "cloud://", "medialib://", "http://"]
const AWAY := -1000.0 # metres down
## The films after the one that moves; a list can be too long for the switch itself.
const QUEUE := "user://window_queue.json"
## Where the books stopped that the window may open from its own list.
const PLACES := "user://window_books.json"
const MAX_PLACES := 300
const WINDOW_COLORS := ["panel", "tile", "text", "muted", "accent", "primary_ink", "primary_hover", "selected", "hover", "track", "knob", "danger"]
var app: Node
var bridge: Object
enum { HERE, BACK, ASKED } # BACK: this app came to the front, ASKED: the window is asked for its film
var state := BACK
var subtitle := {} # chosen in the window, until its film is open here again
var _subtitle_until := 0
var depth := {} # 2D to 3D chosen in the window, the same
var _leaving := "" # the film for the window, while the last pictures turn black
var _leaving_frames := 0
var book_away := false # the open book is being read in the window
var _facing := 0.0 # seconds left to look back from the button to the film
var _left_menu: Node3D
var _hidden := {} # what the black picture replaced; empty while the scene shows

func _init(player: Node, plugin: Object) -> void:
	app = player
	process_priority = 10000 # after the menus have placed their layers, see _hide_layers
	bridge = plugin

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED: state = BACK

func _process(delta: float) -> void:
	if not _leaving.is_empty():
		if _facing > 0.0:
			_facing -= delta
			if _facing > 0.0 and not _looks_ahead(): return
			_facing = 0.0
			_go_dark()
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
	if state == HERE and not app.video.parked and not book_away: return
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
	var away := book_away
	book_away = false
	if FileAccess.file_exists(PLACES): DirAccess.remove_absolute(PLACES)
	if film is Dictionary:
		if film.has("depth_eyes"): app._set_depth_eyes(app.video.DepthEyes.VALUES[clampi(int(film.depth_eyes), 0, 2)])
		# Before a film that takes its place here, which would close it where it was.
		receive_books(film, away)
		if not str(film.get("uri", "")).is_empty(): receive(film)
	# The window left nothing for it: the film waits where it went, and so does the book.
	if app.video.parked: app.video.unpark(int(playing_film().get("position_ms", 0)), false)

## The film playing now if the window can play it too: an ordinary file, here or on a network source. The window
## reads those through this app's process (WindowSources). Discs and Insta360 and DJI recordings need this app's decoders.
func playing_film() -> Dictionary:
	var video = app.video
	if app.photo_active or not app._has_open_media() or video.cast_token > 0 or video.vr_passthrough.active(): return {}
	if not CARRIED.any(func(scheme): return video.local_uri.begins_with(scheme)) or video.local_uri.begins_with("cloud://hidden115-") or video._web_handoff: return {}
	if video.local_uri.to_lower().ends_with(".iso") or video._layout_basename.to_lower().ends_with(".iso"): return {}
	if video.disc.playing >= 0 or video.disc.menu_session or video.insta360_recording(): return {}
	var layout: int = video.stereo_layout()
	var packed: int = [0, 1, 2, 1, 2][layout]
	var at: int = video.control.display_position_ms()
	var film := {"uri": video.local_uri, "name": video._layout_basename, "duration_ms": video.control.duration_ms,
		# Before its first picture a film has no clock yet, only the place it opens at.
		"position_ms": at if at > 0 or video.media.frame_counter > 0 else video._open_start_ms,
		"playing": video.requested_play, "remember": video.history_enabled,
		# The system cannot exchange the eyes, so such a film starts flat. A window that shows only one eye reads "packed".
		# Alternating frames it can: there the pair is only made while playing.
		"layout": 0 if video.swap_eyes and not video.frame_sequential else packed, "packed": packed, "half": layout > 2,
		"depth": video.depth_requested and layout == 0, "sequential": video.frame_sequential,
		"swapped": video.frame_sequential and video.swap_eyes, "paired": _decoder_pair(video),
		"around": video.film_sound.choice != SoundField.STEREO}
	var details: Dictionary = video.media.playback.get("details", {})
	for track in details.get("audio_tracks", []):
		# Sound added by this app (a cloned voice) is not in the file.
		if int(track.get("id", 0)) == int(details.get("audio_track_id", 0)) and not track.get("external", false): film.audio = int(track.id)
	var shown := _shown_subtitle(details.get("subtitle_tracks", []))
	if not shown.is_empty(): film.subtitle = shown
	return film

## The two views are joined while decoding (MVC, spatial video, alternating frames): the file itself holds no
## side-by-side picture, and a window that cannot join them shows one view. "sbsl" is what the paired decoders
## report; the containers' own markers read "sbs2l".
func _decoder_pair(video) -> bool:
	return video.frame_sequential or video.is_spatial_video() or video._multiview_uri == video.local_uri \
		or str(video.media.format.get("stereo_mode", "")) == "sbsl"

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
		if depth.has("on") and video.depth_requested != depth.on: video.set_depth(depth.on)
		if depth.has("strength") and video.depth_requested and video.set_depth_strength(depth.strength): video._remember_mode()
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
	if film.has("depth_strength"):
		var strength: float = video.DepthStrength.remembered(float(film.depth_strength), video.DepthStrength.VIDEO_MAX, video.DepthStrength.VIDEO_DEFAULT)
		depth.merge({"uri": uri, "strength": strength})
		video.preferred_depth_strength = strength
		app.settings.set_value("video", "depth_strength", strength)
		app.settings.save(app.settings_path)
	_subtitle_until = Time.get_ticks_msec() + SUBTITLE_WAIT_MS
	if video.parked and video.local_uri == uri:
		video.unpark(position, film.get("playing", false), depth.get("on"))
	elif film.get("open", false) and (video.parked or not (app.photo_active or app._has_open_media())):
		video.resume_override = {"uri": uri, "position_ms": position}
		video.exact_start = true
		var queue: Array[Dictionary] = app.video_queue.duplicate()
		app._on_library_chosen(uri, str(film.name))
		# The library may stand elsewhere by now; the films around this one are still these.
		var here := func(row): return str(row.uri) == uri
		if not app.video_queue.any(here) and queue.any(here): app.video_queue.assign(queue)
		video.exact_start = false
		video.resume_override = {}
		if not film.get("playing", false): video.requested_play = false
	# Whatever was opened here since then stays; the window's film only keeps its place.
	elif video.history_enabled and (video.parked or video.local_uri != uri) and not video.recent_files.lookup(uri).is_empty():
		video.recent_files.save_progress(uri, position, duration, ended, true)
	# After the new film took over: closing the parked one has written where it was left here.
	if not video.history_enabled: return
	for seen in film.get("passed", []):
		var at := int(seen.position_ms)
		var length := int(seen.duration_ms)
		if seen.uri != uri and not video.recent_files.lookup(seen.uri).is_empty():
			video.recent_files.save_progress(seen.uri, at, length, at >= length - END_MARGIN_MS, true)

## The open book, if the window can go on with it.
func reading_book() -> Node3D:
	var book: Node3D = app.book
	if book == null or not book.can_carry() or not CARRIED.any(func(scheme): return book.uri.begins_with(scheme)): return null
	return null if book.uri.begins_with("cloud://hidden115-") else book

## The book the window had last, and those it closed before.
func receive_books(left: Dictionary, away: bool) -> void:
	var before: Array = left.get("books", [])
	if not left.get("book") is Dictionary and before.is_empty(): return
	app._late.need("book")
	var book: Node3D = app.book
	var laid: int = book.font
	var own := {} # the one still open here
	for row in before:
		if book.active and book.uri == row.uri: own = row
		else: book.keep_place(row.uri, row.at, row.name)
	if left.get("book") is Dictionary: receive_book(left.book, away)
	if own.is_empty(): return
	if book.active and book.uri == own.uri: book.resume(own, laid)
	else: book.keep_place(own.uri, own.at, own.name)

## [away]: the book open here went to the window, where another one has taken its place.
func receive_book(back: Dictionary, away: bool = false) -> void:
	app._late.need("book")
	var book: Node3D = app.book
	var uri := str(back.get("uri", ""))
	var laid: int = book.font
	var open: bool = back.get("open", false)
	book.adopt(back)
	if book.active and book.uri == uri:
		book.resume(back, laid)
		if open and book.bar.visible: book.bar.dismiss()
		if open and app.recent_menu.visible:
			app.recent_menu.dismiss()
			app.stick_controls.suspend()
	elif open and (away or not book.active) and not (app.photo_active or app.video.parked or app._has_open_media()): app._open_book(uri, str(back.get("name", "")), back)
	elif back.get("remember", true): book.keep_place(uri, str(back.get("at", "")), str(back.get("name", "")))

func can_switch(menu: Node3D) -> bool:
	if not bridge.can_switch() or not _leaving.is_empty(): return false
	if app.video.parked: return false # its film is still on its way here
	if menu == app.video_menu: return not playing_film().is_empty()
	if app.book and menu == app.book.bar: return reading_book() != null
	# An open book goes along, wherever its library stands.
	return (menu.section == menu.Section.RECENT or reading_book() != null) and not menu.archives.browsing and menu._file_browsing_plain() \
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
	else:
		var book := reading_book()
		if book:
			film.book = book.carried()
			book_away = true
			book.narration.stop()
			# The window loads the voice again in its own process: there is no memory for both on a small headset.
			if Methods.supports(book.platform, "comic_reader_release"): book.platform.comic_reader_release()
	app._late.need("book")
	if app.book: film.books = app.book.desk(app.platform_plugin)
	# Also for the films opened there.
	var languages := TrackLanguage.resolve(app.video.track_preferences, I18n.choice, OS.get_locale())
	film.subtitle_rule = {"auto": app.video.subtitle_auto_load, "order": languages.subtitle, "reading": languages.script}
	film.depth_view = _depth_view()
	film.sound = {"around": app.video.film_sound.preference != SoundField.STEREO, "ears": SoundEars.EARS.find(app.sound_ears.ears)}
	film.play_mode = app.playback_mode
	film.colors = _colors()
	_leave_queue(film)
	_leave_places()
	_leaving = JSON.stringify(film)
	_leaving_frames = DARK_FRAMES
	_left_menu = menu
	_facing = FACE_SECONDS if bridge.follows_head() else 0.0
	if app.book and menu == app.book.bar: menu.refresh()
	else: menu.refresh_session_controls()
	if _facing <= 0.0: _go_dark()
	elif menu == app.video_menu: menu.dismiss()

## The window's menus look as the ones here do (WindowColors).
func _colors() -> Dictionary:
	var colors := {}
	for role in WINDOW_COLORS: colors[role] = UiTheme.color(role).to_html(false)
	return colors

func _go_dark() -> void:
	if _left_menu == app.video_menu: app.video.park()
	_hide_scene()

## Towards the flat film or the library; around a VR film only level.
func _looks_ahead() -> bool:
	var camera: Camera3D = app.xr_camera
	var ahead := -camera.global_basis.z
	var target = _left_menu
	if _left_menu == app.video_menu:
		if app.video.geometry != Geometry.Geometry.FLAT: return absf(asin(clampf(ahead.y, -1.0, 1.0))) < FACE_ANGLE
		target = app.video
	return ahead.angle_to(target.global_position - camera.global_position) < FACE_ANGLE

func _leave_queue(film: Dictionary) -> void:
	var films := []
	if film.has("uri"):
		for row in app.video_queue:
			var uri := str(row.uri)
			if CARRIED.any(func(scheme): return uri.begins_with(scheme)):
				var file_name := str(row.get("metadata", {}).get("basename", ""))
				films.append({"uri": uri, "name": file_name if not file_name.is_empty() else str(row.title), "title": str(row.title)})
	var file := FileAccess.open(QUEUE, FileAccess.WRITE)
	if file: file.store_string(JSON.stringify({"films": films, "more": _more_films()}))

func _leave_places() -> void:
	var places: Dictionary = app.book.places(MAX_PLACES) if app.book else {}
	for uri in places.keys():
		if not CARRIED.any(func(scheme): return uri.begins_with(scheme)): places.erase(uri)
	var file := FileAccess.open(PLACES, FileAccess.WRITE)
	if file: file.store_string(JSON.stringify(places))

## Where the window finds the next page of the list, when not all of it was read here.
func _more_films() -> Variant:
	var context: Dictionary = app.video_queue_pages.context
	var next := int(context.get("next", -1))
	if next < 0: return null
	if context.type == "cloud":
		return {"source": "cloud", "path": context.path, "folder": context.cloud_id, "order": context.order, "offset": next}
	return {"source": "server", "server": context.server_id, "query": context.query, "page": next}

func _depth_view() -> Dictionary:
	var video = app.video
	return {"strength": video.depth_strength, "convergence": DepthPosition.convergence(video.depth_position),
		"foreground": DepthForeground.scale(video.depth_foreground), "stretch": app._depth_render_mode() == "stretch",
		"steady": DepthEdgeSteady.load_enabled(app.settings), "fade": DepthEdgeFade.load_enabled(app.settings),
		"eyes": video.DepthEyes.mode(), # the window shows no film flipped
		"motion": DepthMotion.mode(DepthMotion.load_value(app.settings)), "cpu": app._depth_backend() == DepthBackend.CPU,
		"own": DepthModel.load_value(app.settings) == DepthModel.OWN}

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
	if app.book and app.book.bar.visible: app.book.bar.touch() # it would put itself away
	for layer in app.find_children("*", "OpenXRCompositionLayer", true, false):
		if layer.position.y > AWAY / 2: layer.position.y += AWAY

func _show_scene() -> void:
	app.xr_camera.cull_mask = _hidden.mask
	app.xr_camera.environment = _hidden.environment
	for layer in app.find_children("*", "OpenXRCompositionLayer", true, false):
		if layer.position.y < AWAY / 2: layer.position.y -= AWAY
	_hidden = {}
