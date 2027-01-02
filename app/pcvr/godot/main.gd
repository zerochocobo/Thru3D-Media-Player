extends "res://scripts/main.gd"
## Keep shared OpenXR origins, controller poses, ray routing, menu hosts and video geometry.
signal xr_failed(reason: String)
const PcDisplay := preload("res://pcvr/display.gd")
const KeyRoom := preload("res://pcvr/key_room.gd")
const LocalFiles := preload("res://pcvr/files.gd")
const WebSurface := preload("res://pcvr/web_surface.gd")
const Inference := preload("res://pcvr/inference.gd")
const DeskInput := preload("res://pcvr/desk_input.gd")
const Surround := preload("res://pcvr/surround.gd")
var _xr_seen := false
var _xr_closed := false
var _pc_mirror_detached := false
var _absent := false
var log_upload: Node
var _log_sending := false
var _decor_stereo: Node
var key_room: Node
var desk: DeskInput

func _init() -> void:
	super()
	external_input = preload("res://pcvr/desk_keys.gd").new()

# The room needs a setting in the streaming app first, so the selected scene stays behind cut-outs by default.
func _alpha_keep_background() -> bool:
	return bool(settings.get_value("alpha","keep_background",true))

func _is_desktop_preview() -> bool: return false
func _eye_buffer_menus() -> bool: return true
func _co_watch_script() -> GDScript:
	if not OS.is_debug_build() or not FileAccess.file_exists("res://pcvr/decoder/rooms.gdextension"): return null
	return super._co_watch_script()

func _create_files() -> Node: return preload("res://pcvr/network.gd").new()

func _create_library_menu() -> Node3D:
	var library := preload("res://pcvr/library.gd").new()
	library.account_panel = preload("res://pcvr/account_panel.gd").new(library)
	library.section = LibraryMenu.Section.LOCAL
	return library

func _begin_subtitle_browse() -> void:
	if video and recent_menu and _subtitle_browse_session<=0:
		recent_menu.pc_secondary_picker = video.dual_subtitles.editing_secondary
	super._begin_subtitle_browse()

func _photo_menu_state() -> Dictionary:
	var state := super._photo_menu_state()
	if photo and photo.depth_enabled and Time.get_ticks_msec()<photo.pc_cpu_notice_until and not state.get("background_notice",""):
		state.background_notice = "Using CPU"
	return state

func _create_video_display() -> Node3D:
	return preload("res://pcvr/video.gd").new()

func _create_player_menu() -> Node3D:
	return preload("res://pcvr/player_menu.gd").new()

func _save_report() -> void:
	if (favorites and favorites.protected and not favorites.locked) or (video and
			(video.local_uri.begins_with("cloud://hidden115-") or (is_instance_valid(video.sources)
			and (not video.sources._hidden.is_empty() or not video.sources._active_private.is_empty())))):
		_report_due_ms = -1
		_report_saved_ms = Time.get_ticks_msec()
		return
	super._save_report()

## The key room gave up: nothing may go on waiting in it.
func room_lost() -> void:
	if _vr_passthrough_active(): _complete_vr_passthrough_exit()
	temporary_passthrough = false
	_end_window_passthrough()
	_update_background()

## The screen's glow fades out through half clear light. Over a key colour, there or not there, it would end in a hard rim.
func _update_passthrough_relight(delta: float) -> void:
	if key_room and key_room.shown:
		if passthrough_relight: passthrough_relight.suspend()
		return
	super._update_passthrough_relight(delta)

func _library_settings() -> Dictionary:
	var state := super._library_settings()
	var side := int(Inference.VIDEO_SIZES.get(MatteModel.load_value(settings),0))
	if side: state.alpha_profile = "%dx%d" % [side,side]
	if display_quality == Quality.AUTO and display is PcDisplay:
		state.display_quality_pending = not is_equal_approx(display.render_scale,
			PcDisplay.startup_scale(display.recommended, display.dynamic_resolution))
	if key_room and display.room==key_room: state[KeyRoom.SETTING] = key_room.choice
	state[Surround.SPEAKERS] = Surround.speakers
	return state

func _menu_state() -> Dictionary:
	var state := super._menu_state()
	if state.is_empty(): return state
	state.pip_available = not photo_active and video.pip_available()
	state.subtitle_browse_available = video._has_desktop_video()
	state.subtitle_delay_available = state.subtitle_browse_available
	if photo_active: state.capture = {"available": false}
	state.packed_mask_available = video.packed_mask_available()
	state.chroma_available = video.chroma_available()
	return state

func _on_menu_action(operation: String) -> void:
	if operation=="diagnostic_save" and (photo_active or _menu_error().is_empty()):
		_on_setting_changed("diagnostic_log","save")
		return
	if preload("res://pcvr/capabilities.gd").allows(operation):
		super._on_menu_action(operation)

func _apply_pc_models() -> void:
	if not video: return
	var model := MatteModel.load_value(settings)
	var fixed := model in Inference.VIDEO_SIZES
	var next_matte := "rvm" if model==MatteModel.STANDARD else (model if fixed else "matte")
	var matte_cpu := _matte_backend()==MatteBackend.CPU
	var depth_cpu := _depth_backend()==DepthBackend.CPU
	var depth_model := DepthModel.load_value(settings)
	var vision: RefCounted = video.vision
	if (video.alpha_requested and (next_matte!=vision.matte_model or matte_cpu!=vision.matte_cpu)) \
			or (video.depth_requested and (depth_cpu!=vision.depth_cpu or depth_model!=Inference.depth_model)):
		vision.clear(video,true)
	Inference.depth_model = depth_model # The next start of a worker reads it.
	vision.matte_model = next_matte
	vision.matte_cpu = matte_cpu
	vision.depth_cpu = depth_cpu
	var light_size := int(_alpha_profile().get_slice("x",0))
	vision.matte_size = int(Inference.VIDEO_SIZES.get(model,light_size))
	vision.matte_interval = ceili(1000.0/clampi(_alpha_fps(),10,60))
	# The fixed video models do not change web input sizes.
	WebSurface.mask = {"model":"matte" if fixed else next_matte,"cpu":matte_cpu,"size":light_size,"interval":vision.matte_interval}
	vision.fill = _depth_render_mode()=="fill"
	vision.fade = DepthEdgeFade.load_enabled(settings)
	vision.full_size = DepthFullSize.load_enabled(settings,modern_gpu)
	if photo: photo.set_pc_cpu(depth_cpu)
	if _decor_stereo: _decor_stereo.force_cpu = depth_cpu

# The shared code matches answers to askers in the order they were asked. Two
# uploads may finish in either order here, so each answer brings its asker.
func _answer_log(origin: String,answer: Dictionary) -> void:
	_diagnostic_origins.push_front(origin)
	_on_diagnostic_log(JSON.stringify(answer))
	# Reading the warnings or saving a copy meanwhile leaves the upload running.
	if origin=="settings" and _log_sending:
		diagnostic_state.busy = "upload"
		if recent_menu and recent_menu.visible: recent_menu.refresh()

func _send_log(origin: String,report: Dictionary) -> void:
	if not log_upload:
		log_upload = preload("res://pcvr/log_upload.gd").new()
		add_child(log_upload)
	if video: video.network.report(false)
	var identity := str(quick_upload.get("identity",""))
	if origin=="settings": _log_sending = true
	var answer: Dictionary = await log_upload.send(await log_upload.compose(report,bool(diagnostic_state.get("full",false)),self))
	if origin=="settings": _log_sending = false
	# Another failure has taken the panel since.
	elif str(quick_upload.get("identity",""))!=identity: return
	_answer_log(origin,answer)

# One log per failure, as on the headset: a sent or saved one stays, a busy one is not asked twice.
func quick_diagnostic(identity: String,action: String,report: Dictionary) -> void:
	if identity.is_empty() or action not in ["upload","save"]: return
	if str(quick_upload.get("identity",""))!=identity:
		quick_upload.clear()
		quick_upload.identity = identity
	if quick_upload.has("busy") or quick_upload.has("code") or (action=="save" and quick_upload.has("path")): return
	for key in ["error","save_error"]: quick_upload.erase(key)
	quick_upload.busy = action
	_quick_diagnostic_changed()
	if action=="save":
		_answer_log("quick",preload("res://pcvr/diagnostics.gd").collect("save",bool(diagnostic_state.get("full",false)),self))
	else: _send_log("quick",report)

func _stands_in(event: InputEvent) -> bool:
	return event is InputEventKey and desk != null and desk.takes(event)

func _on_setting_changed(key: String, value: Variant) -> void:
	if desk and desk.change(key,value):
		Log.record("setting_changed",{"key":key,"value":value})
		return
	if key=="diagnostic_log" and str(value) in ["save","recent"]:
		var answer := preload("res://pcvr/diagnostics.gd").collect(str(value),bool(diagnostic_state.get("full",false)),self)
		_answer_log("settings",answer)
		return
	if key=="diagnostic_log" and str(value)=="upload":
		var category := str(diagnostic_state.get("category",""))
		if category.is_empty() or _log_sending: return
		diagnostic_state.report = false
		diagnostic_state.busy = "upload"
		_send_log("settings",{"category":category,"note":str(diagnostic_state.get("note",""))})
		return
	if key==KeyRoom.SETTING:
		if not key_room or str(value) not in KeyRoom.COLORS: return
		key_room.choose(str(value))
		settings.set_value("pcvr",KeyRoom.SETTING,key_room.choice)
		settings.save(settings_path)
		return
	if key==Surround.SPEAKERS:
		Surround.speakers = bool(value)
		settings.set_value("pcvr",key,Surround.speakers)
		settings.save(settings_path)
		Log.record("setting_changed",{"key":key,"value":Surround.speakers,"speakers":Surround.around()})
		return
	# Changing resolution exits the fixed video preset. Do not overwrite the last
	# variable resolution when merely selecting or leaving a dedicated model.
	if key=="alpha_profile" and str(value) in video.ALPHA_PROFILES and MatteModel.load_value(settings) in Inference.VIDEO_SIZES:
		super._on_setting_changed(MatteModel.KEY,MatteModel.LITE)
	super._on_setting_changed(key,value)
	if key in ["alpha_fps","alpha_profile",MatteModel.KEY,MatteBackend.KEY,DepthModel.KEY,DepthBackend.KEY,"depth_render",DepthEdgeFade.KEY,DepthFullSize.KEY]: _apply_pc_models()

func _apply_photo_originals_limit() -> void:
	if is_instance_valid(video) and is_instance_valid(video.sources): video.sources.set_photo_originals_limit(LibraryMenu.original_limit(settings.get_value("photo","originals_mb",LibraryMenu.ORIGINAL_LIMIT)))

func _sync_airplay_password() -> void:
	if video and is_instance_valid(video.sources) and is_instance_valid(video.sources.mirror):
		video.sources.mirror.airplay_receiver_require_password(bool(settings.get_value("casting","airplay_require_password",false)))

func _ready() -> void:
	depth_gpu_default = true
	display = PcDisplay.new()
	display.automatic = func(): return display_quality == Quality.AUTO
	if not KeyRoom.native_room(XRServer.find_interface("OpenXR")):
		key_room = KeyRoom.new()
		add_child(key_room)
		key_room.attach(display)
	super._ready()
	Surround.speakers = bool(settings.get_value("pcvr",Surround.SPEAKERS,false))
	if scene_decor:
		_decor_stereo = preload("res://pcvr/decor_stereo.gd").new()
		add_child(_decor_stereo)
		scene_decor.set_picture_platform(_decor_stereo)
	_apply_pc_models()
	desk = DeskInput.new(self)
	recent_menu.controls_page.desk = desk
	add_child(desk)
	var files: Node
	var decoder: bool = video._load_decoder()
	if key_room:
		if not settings.has_section_key("pcvr",KeyRoom.SETTING):
			settings.set_value("pcvr",KeyRoom.SETTING,"green")
			# Turned off in an earlier version this only meant a dark surround. Now it shows the key colour,
			# which has to be set up in the streaming app first, so it is asked for anew.
			if settings.has_section_key("alpha","keep_background"):
				settings.erase_section_key("alpha","keep_background")
				settings.save(settings_path)
				_update_background()
		key_room.prepare(str(settings.get_value("pcvr",KeyRoom.SETTING)))
	if decoder and ClassDB.class_exists("PcvrStorage"):
		add_child(preload("res://pcvr/exit_guard.gd").new())
		files = _create_files()
		video.sources = files
		_apply_photo_originals_limit()
		favorites.platform = files
		background_audio.importer.platform = files
		if scene_import: scene_import.library.platform = files
		if scene_decor: scene_decor.library.platform = files
		preload("res://scripts/translation_service.gd").load_settings(settings,files,_on_translation_key_rejected)
		recent_menu.translation_settings.file_folders = [OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS),"user://"]
		_sync_server_report_interval()
		files.set_playback_privacy(Privacy.mode,false)
		files.cover_ready.connect(recent_menu.accept_cover)
		files.bind_posters(recent_menu.server_browser)
		files.pc_web.menu_ref = weakref(recent_menu)
		cast_session.bind(self,files)
		files.mirror = preload("res://pcvr/airplay.gd").new()
		files.add_child(files.mirror)
		files.remote = preload("res://pcvr/remote.gd").new()
		files.add_child(files.remote)
		airplay_session.platform = files.mirror
		_sync_airplay_password()
		photo.cast_source = weakref(files)
		photo.directory_source = files
		if scenery: scenery.library.platform = files
		video_menu.point_pictures.platform = files
	else:
		files = LocalFiles.new()
	add_child(files)
	if files.has_method("queue_local_video"): files.queue_local_video(OS.get_cmdline_user_args())
	recent_menu.attach_platform(files)
	cast_session.refresh()
	# _create_library_menu selects Local unless the first launch opened Getting started.
	recent_menu._load_section()
	video.file_picker_requested.connect(_show_recent_menu)
	display.status_changed.connect(_sync_xr)
	_sync_xr()
	if not _xr_closed and not display.preview and get_viewport() == get_tree().root \
			and get_viewport().use_xr and OS.get_environment("THRU3D_PCVR_MIRROR") != "1":
		# Keep submitting the original stereo viewport, even without a desktop target.
		_pc_mirror_detached = true
		RenderingServer.viewport_set_update_mode(get_viewport().get_viewport_rid(),RenderingServer.VIEWPORT_UPDATE_ALWAYS)
		RenderingServer.frame_pre_draw.connect(_detach_pc_mirror)
		tree_exiting.connect(_restore_pc_mirror,CONNECT_ONE_SHOT)
		_detach_pc_mirror()

func _detach_pc_mirror() -> void:
	# Window can reattach its screen rectangle on resize or DPI changes.
	RenderingServer.viewport_attach_to_screen(get_viewport().get_viewport_rid(),Rect2(),DisplayServer.INVALID_WINDOW_ID)

func _restore_pc_mirror() -> void:
	if not _pc_mirror_detached: return
	_pc_mirror_detached = false
	RenderingServer.frame_pre_draw.disconnect(_detach_pc_mirror)
	var window := get_window()
	RenderingServer.viewport_attach_to_screen(window.get_viewport_rid(),Rect2(Vector2.ZERO,Vector2(window.size)),window.get_window_id())

func _pc_private_cast() -> bool:
	if favorites and favorites.protected and not favorites.locked: return true
	if not video or not is_instance_valid(video.sources): return true
	if not video.sources._active_private.is_empty() or not video.sources._hidden.is_empty(): return true
	if video._bookmark_metadata.get("from_favorites",false): return true
	if not Privacy.persist_allowed(str(_viewer().local_uri)): return true
	return video_queue.any(func(row): return row.get("metadata",{}).get("from_favorites",false))

func _on_favorites_lock_changed() -> void:
	super._on_favorites_lock_changed()
	if favorites.locked and cast_session:
		cast_session.previous = {}
		if is_instance_valid(recent_menu): cast_session.refresh()

func _clear_private_history(network_only: bool) -> void:
	cast_session.previous = {}
	var clean: bool = not is_instance_valid(video.sources) or video.sources.clear_playback_private_data()
	super._clear_private_history(network_only)
	if not clean: _privacy_cleanup_failed()

func _sync_native_privacy() -> void:
	super._sync_native_privacy()
	if video and is_instance_valid(video.sources): video.sources.set_playback_privacy(Privacy.mode,false)

func _clear_file_settings(network_only: bool) -> void:
	if subtitle_tasks and not (subtitle_tasks.clear_network_cache() if network_only else subtitle_tasks.clear_local_cache()):
		_privacy_cleanup_failed()
		return
	super._clear_file_settings(network_only)

func _sync_server_report_interval() -> void:
	if video and is_instance_valid(video.sources):
		video.sources.set_media_server_report_interval(ServerPlayback.load_interval(settings))

func _pc_present() -> bool:
	return not _xr_closed and display != null and display.wearer_present and (display.preview or _head_tracked())

func _remote_focus(active: bool) -> void:
	var service: Node = video.sources.remote
	if not active and service._focused and pc_desktop and pc_desktop.platform==service:
		# Let the owner of the UI epoch cancel the request first. Otherwise a PIN
		# or pending probe can remain visible after the child has already stopped.
		if recent_menu.pc_setup==pc_desktop:
			pc_desktop.leave_setup()
			recent_menu.refresh()
		elif pc_desktop.active and pc_desktop._closing.is_empty():
			pc_desktop._stop("exit")
	service.focus(active)

## The headset says whether the player is in use. SteamVR or a click on the desktop taking the
## window's focus must not stop moving pictures, the slideshow, music or hands on a photo wall.
func _notification(what: int) -> void: # after the shared one
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT and _background_app_paused:
		_background_app_paused = false
		if background_audio: _sync_background_audio()

func _on_controller_button(action: String, hand: String = "") -> void:
	if action=="primary_click" and not _external_press:
		var tracker := _hand_action_tracker(hand)
		if tracker and str(tracker.get_tracker_profile()).ends_with("/htc/vive_controller"): return
	super._on_controller_button(action,hand)

func _sync_xr() -> void:
	if _xr_closed or not video: return
	if display.session_state in ["failed", "session_loss_pending", "instance_exiting"]:
		recent_menu.mask_passwords()
		if background_audio: background_audio.set_context(false,false)
		_close_xr(display.error_code if display.error_code else display.session_state)
		return
	var active := _input_focused() and _pc_present()
	if not active and background_audio: background_audio.set_context(false,false)
	# Some runtimes retain session focus while reporting that the headset is off.
	# Forward absence to the existing lock timer, including a PIN job just completed.
	if not display.wearer_present:
		_absent = true
		if favorites: favorites.focus_changed(false,Time.get_ticks_msec())
	elif _absent and active:
		_absent = false
		if favorites: favorites.focus_changed(true,Time.get_ticks_msec())
	# SteamVR may display the scene while the dashboard owns input. Valid head
	# tracking counts for startup only. Keep playback, passwords and input gated.
	if active or (display.session_state == "session_visible" and _head_tracked()): _xr_seen = true
	if not active: recent_menu.mask_passwords()
	if not active and book and book.narration.on: book.narration.stop()
	if is_instance_valid(video.sources):
		_remote_focus(active)
		# The shared desktop branch returns before the ordinary AirPlay tick.
		# Park the window and drain disconnects even while it owns the screen.
		var desktop_active: bool = pc_desktop and pc_desktop.active
		video.sources.receiver_focus(active)
		video.sources.mirror.focus(active and not desktop_active)
		if desktop_active and is_instance_valid(airplay_session): airplay_session.tick()
		video.sources.pc_windows.focus(active)
	if not active: _leave_pc_room()
	video.suspend_for_xr(not active)
	video.pc_device.user_control = active and not video.cast_token
	if active: video.system_volume.poll()

func _process(delta: float) -> void:
	if _xr_closed: return
	_sync_xr()
	if _xr_closed: return
	super._process(delta)
	if fps_overlay and fps_overlay.visible and Time.get_ticks_msec() >= _next_hud_log:
		_sample_pc_hud()

var _next_hud_log := 0
func _sample_pc_hud() -> void:
	_next_hud_log = Time.get_ticks_msec() + 3000
	if _pc_private_cast() or video.cast_token or video._web_handoff or not Privacy.cache_allowed(str(_viewer().local_uri)): return
	var label := fps_overlay.text.get_slice("\n",0)
	if not label.contains("XR "): return
	var stats := {"fps":label.get_slice("XR ",1).to_int(), "state":display.session_state,
		"scale":display.render_fraction()*display.render_scale, "menu":_active_menu()!=null, "tracked":_head_tracked(),
		"mirror":not _pc_mirror_detached,"adapter":RenderingServer.get_video_adapter_name(),
		"draws":get_viewport().get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)}
	if video._frame_ready and video._desktop_texture and not video._suspended:
		var frame: Texture2D = video._desktop_texture
		stats.size = str(frame.get_size())
		stats.hardware = frame.get_meta("pcvr_d3d11",false)
		stats.direct = frame.get_meta("pcvr_gpu",false)
		stats.present_us = frame.get_meta("pcvr_present_us",0)
		stats.sync = frame.get_meta("pcvr_sync","legacy")
		for key in ["reuse_us","reuse_max_us","busy","switches","drains","decode_us","read_us"]:
			stats[key] = frame.get_meta("pcvr_"+key,0)
		stats.frames = video.media.frame_counter
		stats.projection = video.geometry
		stats.stereo = video.stereo_sbs
		if label.begins_with("Video "): stats.video_fps = label.get_slice(" ",1).to_float()
	Log.record("pcvr_hud",stats)

func _leave_pc_room() -> void:
	if not co_watch: return
	if co_watch.voice and not co_watch.voice.muted(): co_watch.voice.set_muted(true)
	var session: Node = co_watch.room
	if session and session.state in [session.State.OPENING,session.State.KNOCKING,session.State.OPEN]:
		session.leave()

func _finish_app(restart: bool, trial: bool = false) -> bool:
	var ending := super(restart,trial)
	if ending: preload("res://pcvr/exit_guard.gd").arm()
	return ending

func _close_xr(reason: String) -> void:
	if _xr_closed: return
	_xr_closed = true
	_restore_pc_mirror()
	if is_instance_valid(video.sources):
		video.sources.mirror.enable(false)
		_remote_focus(false)
		video.sources.pc_windows.close()
	_leave_pc_room()
	video.pc_device.user_control = false
	if book and book.narration.on: book.narration.stop()
	video.close_video()
	set_process(false)
	xr_failed.emit(reason)

func _unhandled_input(_event: InputEvent) -> void: pass
func _unhandled_key_input(_event: InputEvent) -> void: pass
