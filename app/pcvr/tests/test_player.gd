extends SceneTree
## The test substitutes only tracking. Production never starts in preview mode.
class Harness extends "res://pcvr/main.gd":
	var focus := true
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return focus

var failed := false
var checks := 0
var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples")
var confirmations := []

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST " + what)

func photo_effect(menu: Node3D, index: int) -> bool:
	var matches: Array = menu._buttons.filter(func(b):return b.target==menu.PHOTO_FILL_BASE+index and b.enabled)
	if matches.is_empty(): return false
	var center: Vector2 = matches[0].rect.get_center()
	var origin := menu.to_global(Vector3(center.x,center.y,1))
	menu.press_pointer("right_hand",origin,-menu.global_basis.z,true)
	menu.release_pointer("right_hand",origin,-menu.global_basis.z,true)
	return true

func run() -> void:
	var unicode_clip := samples.path_join("测试 %20 影片.mp4")
	if not FileAccess.file_exists(unicode_clip):
		check(DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"), unicode_clip) == OK, "Unicode test fixture")
	var pc_display := preload("res://pcvr/display.gd")
	check(pc_display.startup_scale(Vector2(1800,1920),true)==1.0,"Small runtime target stays native")
	check(pc_display.startup_scale(Vector2(2900,3104),false)==1.0,"Dynamic off keeps native resolution")
	check(pc_display.startup_scale(Vector2(3200,3600),true)==0.8,"Auto scale respects floor")
	var scale: float = pc_display.startup_scale(Vector2(2900,3104),true)
	check(scale>0.8 and scale<0.82,"Limit oversized SteamVR swapchains")
	var adaptive := preload("res://pcvr/display.gd").new()
	adaptive.render_scale = scale
	adaptive.dynamic_resolution = true
	adaptive.climb_enabled = false
	for tick in range(1,451): adaptive.note_frame(tick*20000,90.0,true)
	check(is_equal_approx(adaptive.render_fraction(),1.0),"Auto never compounds startup below 80 percent")
	adaptive.render_scale = 1.0
	var least := 1.0
	for tick in range(451,900):
		adaptive.note_frame(tick*20000,90.0,true)
		least = minf(least,adaptive.render_fraction())
	check(least<1.0,"Unprotected scene can adapt")
	check(is_equal_approx(adaptive.render_fraction(),1.0),"And is given back its size where that brings no frames")
	adaptive.set_scale_allowed(false)
	check(adaptive.render_fraction()==1.0,"Eye-buffer media immediately restores resolution")
	adaptive.set_scale_allowed(true)
	adaptive.automatic = func():return false
	for tick in range(900,1401): adaptive.note_frame(tick*20000,90.0,true)
	check(adaptive.render_fraction()==1.0,"Manual render scale is not reduced")
	adaptive.automatic = func():return true
	for tick in range(1,4001): adaptive.note_frame(28000000+tick*11111,90.0,true)
	check(is_equal_approx(adaptive.render_fraction(),1.0),"Sustained recovery restores full allocated resolution")
	var app := Harness.new()
	app.settings_path = "user://pcvr-tests.cfg"
	root.add_child(app)
	current_scene = app
	var library: Node3D = app.recent_menu
	var video: Node3D = app.video
	if not library or not video:
		push_error("Missing player")
		quit(1)
		return
	var bg: Dictionary = app.video_menu._setting_choices("alpha_keep_background")
	check(bg.get("choices",[]).size()==2 and bg.get("key")=="alpha_keep_background","PC scene passthrough switch available")
	for keep in [false,true]:
		app._on_setting_changed("alpha_keep_background",keep)
		check(app._alpha_keep_background()==keep,"Passthrough background setting applied")
	video.audio_muted = true
	await check_music(video.sources)
	var sample := samples.path_join("pcvr-photo.png")
	if not FileAccess.file_exists(sample):
		var tile := Image.create(120,180,false,Image.FORMAT_RGB8)
		tile.fill(Color.RED)
		tile.fill_rect(Rect2i(60,0,60,180),Color.WHITE)
		check(tile.save_png(sample)==OK,"Synthetic photo")
	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		app._show_recent_menu()
		library.section = library.Section.TOOLBOX
		library._load_section()
		var drawing: int = library.ToolCards.ITEMS.find_custom(func(row): return row.kind=="doodle")
		if drawing>=0: library._activate(library.ToolCards.BASE+drawing)
		await process_frame
		check(drawing>=0 and app.doodle.active and not library.visible,layout+" drawing toolbox")
		if app.doodle.active: app.doodle._close(false)
		await process_frame
	app.ui_prefs.layout = "classic"
	library.section = library.Section.LOCAL
	library._load_section()
	var panel: RefCounted = library.account_panel
	panel.open("server")
	check(panel.rows().size()==8 and panel.rows()[0].has("account_discover"),"Unfiltered original server picker")
	panel.start("server","emby")
	for key in "nas:8096": library.platform.account_input(panel.session,"host","append",key)
	panel.poll()
	check(panel.data.fields.host=="nas:8096" and panel.fields.has("client"),"Typed inline port and original fields")
	library.platform.account_input(panel.session,"host","replace","http://nas")
	panel.poll()
	check(panel.data.fields.port=="8096","Pasted HTTP keeps default port")
	library.platform.account_input(panel.session,"port","replace","9443")
	library.platform.account_input(panel.session,"host","replace","https://nas")
	panel.poll()
	check(panel.data.https and panel.data.fields.port=="9443","Pasted HTTPS keeps user port")
	panel.close()
	panel.open("cloud")
	panel.start("cloud","115_client")
	var net: Node = library.platform
	var session: int = panel.session
	net._serial += 1
	var grant: int = net._serial
	net._forms[session].job = grant
	net._pending[grant] = {"op":"login","args":{"session":session},"account":{"id":"fixture"},"owner":"fixture"}
	var frame := Image.create(80,48,false,Image.FORMAT_RGB8)
	frame.fill(Color.RED)
	net._cloud_response(grant,{"web":true,"frame":Marshalls.raw_to_base64(frame.save_jpg_to_buffer())})
	panel.poll()
	panel.tick(0.3)
	check(panel.view=="web" and panel.web_texture!=null,"115 sign-in frame visible inside VR form")
	net._cloud_response(grant,{"error":"Connection failed"})
	panel.poll()
	check(panel.view=="form" and not panel.web_texture and not panel.data.busy,"Failed grant can retry after first frame")
	panel.close()
	library.section = library.Section.LOCAL
	library._load_section()
	var demos: Array = library.experience.entries("zh",true)
	check(not demos.is_empty() and demos.all(func(row):return row.enabled and row.uri.begins_with("file://")),"Experience content packed and accessible")
	await check_book(app)
	await check_thumbnail(video.sources)
	check(not video.sources.queue_local_video(["--open-local","https://invalid/clip.mp4"]),"No URL in local opener")
	check(video.sources.queue_local_video(["--open-local",unicode_clip]),"Queue Unicode path")
	app._external_video_poll_ms = 0
	app._poll_external_video()
	var open_until := Time.get_ticks_msec()+6000
	while not video._has_desktop_video() and Time.get_ticks_msec()<open_until: await process_frame
	check(video._has_desktop_video() and video.local_uri==library.platform.video_uri(unicode_clip),"External file reaches player")
	check(video.sources.external_playback_poll()=="{}","External request consumed once")
	video.close_video()
	app._show_recent_menu()
	await process_frame
	video.seek_presented.connect(func(id, pts): confirmations.append([id, pts]))
	check(app.display.preview and app.menu_composition.eye_buffer_only, "eye buffer test path")
	check(library._navigation_items() == [library.Section.RECENT, library.Section.LOCAL, library.Section.SMB,
		library.Section.DLNA, library.Section.MEDIA_SERVER, library.Section.CLOUD, library.Section.WEB, library.Section.TOOLBOX, library.Section.SETTINGS], "PCVR media providers")
	library._activate(library.NAV_BASE + library.Section.WEB)
	check(library.section == library.Section.WEB and library.web_browser.supported(), "Windows VR browser entry")
	library._activate(library.NAV_BASE + library.Section.LOCAL)
	app._show_recent_menu()
	await create_timer(0.5).timeout
	check(not library._local_volumes.is_empty(), "Windows volumes")
	for tab in [library.Section.SMB, library.Section.CLOUD, library.Section.MEDIA_SERVER]:
		library._activate(library.NAV_BASE + tab)
		await create_timer(0.15).timeout
		check(library.section == tab, "Select network tab " + str(tab))
		if tab == library.Section.SMB:
			check(not library._smb_found.is_empty() and library._smb_found[0].host == library.platform.smb_local_host(),
				"Local SMB host available before network discovery")
		if tab == library.Section.SMB:
			library._activate(library.ADD)
			check(not library._editor.is_empty(), "SMB connection editor")
			library._editor = {}
		else:
			var cloud: bool = tab == library.Section.CLOUD
			library.account_panel.open("cloud" if cloud else "server")
			var options: Array = library.account_panel.rows()
			var providers: Array = ["115_open","baidu","aliyun_open","quark_open","123_open","onedrive","thunder","guangya","pikpak","webdav"] if cloud else [null,"emby","jellyfin","plex","stash","xbvr","fnos","komga"]
			check(options.map(func(r): return r.get("account_provider")) == providers, "Supported account providers")
			if not options.is_empty():
				library.account_panel.choose(options.front() if cloud else options[1])
				check(library.account_panel.view == "form" and library.account_panel.session > 0,"Account form")
				library.account_panel.revealed = true
				library.mask_passwords()
				check(not library.account_panel.revealed, "Mask account fields on XR focus loss")
			library.account_panel.close()
	library._activate(library.NAV_BASE + library.Section.LOCAL)
	await create_timer(0.15).timeout
	var root_path := samples.substr(0, 3)
	library._local_stack.assign([{"id":root_path, "title":root_path}, {"id":samples, "title":"Samples"}])
	library._load_section()
	var limit := Time.get_ticks_msec() + 5000
	var index := -1
	while Time.get_ticks_msec() < limit and index < 0:
		await process_frame
		index = library.rows.find_custom(func(row): return row.get("title", "") == "测试 %20 影片.mp4")
	check(index >= 0, "Unicode folder listing")
	if index >= 0:
		var scheduler: RefCounted = library.thumbnail_prefetch
		scheduler.configure(true,12,false,false,false) # preview runs at 60 Hz without a headset
		var until := Time.get_ticks_msec()+6500
		var generated := false
		while not generated and Time.get_ticks_msec()<until:
			await process_frame
			for choice in scheduler._visible_choices():
				if choice.kind=="video" and preload("res://scripts/thumbnail_cache.gd").has(choice.uri):
					generated = true
					break
		print("PCVR_PREFETCH ",scheduler.budget.reason," ",scheduler._blocked_reason()," folder=",not scheduler._current_folder().is_empty()," entries=",scheduler._visible_choices().size()," sampled=",scheduler.used)
		check(generated,"Real library thumbnail prefetch and cache")
		scheduler.configure(true,12,true,true,true)
		library.file_actions.set_enabled(true)
		check(library.file_actions.copier.supported(library.rows[index]),"Local copy entry in real UI")
		check(library.file_actions.delete_supported(library.rows[index]),"Local delete entry in real UI")
		library.file_actions.set_enabled(false)
		index = library.rows.find_custom(func(row):return row.get("title","")=="测试 %20 影片.mp4")
		library._set_scroll(float(index/library._cols()))
		check(library._row_index(library._row_slot(index))==index,"Unicode fixture scrolled to visible slot")
		library._activate(library.ROW_BASE + library._row_slot(index))
	limit = Time.get_ticks_msec() + 5000
	while not app._has_open_media() and Time.get_ticks_msec() < limit:
		await process_frame
	check(app._has_open_media(), "activate real library row")
	if app._has_open_media():
		check(video.media.format.width == 320 and video.media.format.height == 180, "decoded source dimensions")
		check(video.material.get_shader_parameter("color_texture") == video._desktop_player.get_video_texture(), "decoder bound to production shader")
		print("PCVR_PLAYER decoder=", video.media.decoder)
		var bar: Node3D = app.video_menu
		bar.refresh()
		bar._activate(102)
		check(not video.requested_play and video._desktop_player.paused, "pause")
		await check_quality(video,app)
		for layout in ["classic", "modern"]:
			app.ui_prefs.layout = layout
			bar.refresh()
			check(bar._enabled("play") and bar._enabled("mute") and bar._enabled("stop"), layout + " transport")
			check(bar._enabled("audio") and bar._enabled("subtitles"), layout + " tracks")
			bar._activate(110)
			check(bar._subtitle_open, layout + " subtitle panel")
			bar._activate(111)
			check(bar._audio_open and not bar._subtitle_open, layout + " audio panel")
			bar._activate(111)
			for action in ["alpha", "depth"]:
				check(bar._enabled(action) and video.mode_action_allowed(action), layout + " inference " + action)
			check(bar._enabled("stereo_fs3d") and video.mode_action_allowed("stereo_fs3d"), layout + " frame sequential")
			check(bar._buttons.any(func(item): return item.target == bar.PIP and item.enabled), layout + " shortcut")
			bar._activate(bar.PIP)
			check(bar._pip_open,layout+" pip controls")
			bar._activate(bar.PIP_ADD)
			# Inspect the material after the first submitted render, including
			# the case where the previous check returned at frame_post_draw.
			await process_frame
			await RenderingServer.frame_post_draw
			check(video.pip.active() and video._binding.shown_texture()==video._desktop_texture.get_rid(),layout+" pip texture")
			if video.pip.active():
				var win: Node3D = video.pip.windows.values()[0]
				check(win.frame.visible and RenderingServer.material_get_param(win.picture.get_rid(),"color_texture")==video._desktop_texture.get_rid(),layout+" actual shared picture")
				check(not video.captures.ready(),"No uncomposited pip capture")
				bar._activate(bar.PIP_CLOSE+1)
				check(not video.pip.active(),layout+" close pip")
			if bar._pip_open: bar._activate(bar.PIP)
			await process_frame
			bar.refresh()
			check(video.captures.ready(),layout+" capture enabled")
			if layout=="classic":
				check(bar._buttons.any(func(item): return item.target==bar.CAPTURE and item.enabled),"Capture on classic bar")
				bar._activate(bar.CAPTURE)
				check(bar._buttons.any(func(item): return item.target==bar.CAPTURE_PICTURE and item.enabled),"Capture popup ready")
			bar._activate(bar.CAPTURE_PICTURE)
			check(video.captures.busy("screenshot") and video.captures.last_result.is_empty(),layout+" new screenshot")
			await check_capture(video,"screenshot")
			if layout == "modern":
				var old: Array = app.ui_prefs.toolbar.duplicate()
				var reduced: Array = old.duplicate()
				reduced[reduced.find("video.pip")] = ""
				app.ui_prefs.apply_toolbar(reduced)
				bar.refresh()
				bar._activate(bar.MORE)
				check(bar._more and bar._overflow.has("video.pip") and bar._overflow["video.pip"].enabled, "overflow")
				bar._activate(bar.MORE)
				app.ui_prefs.apply_toolbar(old)
		app.ui_prefs.layout = "classic"
		bar.refresh()
		bar._activate(bar.CAPTURE_RECORD)
		check(not video.captures.recording.is_empty(),"Record command")
		video.toggle_play()
		await create_timer(0.55).timeout
		video.pause_playback()
		bar.refresh()
		bar._activate(bar.CAPTURE_RECORD)
		await check_capture(video,"clip")
		check(video.captures.export_loop({"id":"test","a_ms":0,"b_ms":1200}),"Start loop export")
		check(video.captures.cancel_export(video.local_uri),"Cancel loop export")
		await create_timer(0.35).timeout
		check(video.captures.last_result.get("state")=="cancelled","Loop cancelled before publishing")
		app.focus = false
		app._sync_xr()
		app.focus = true
		app._sync_xr()
		check(video._desktop_player.paused, "manual pause survives focus cycle")
		for i in 4:
			app._on_menu_action("projection_" + str(i))
			check(video.geometry == i and video.panel.mesh != null, "mesh " + str(i))
		app._on_menu_action("projection_0")
		app.background.select("dark")
		app._update_background()
		app._sync_cinema_screen()
		app._set_cinema_mode(true)
		check(video.cinema.active(video), "cinema screen enabled")
		app._set_cinema_mode(false)
		check(not video.cinema.active(video), "cinema screen restored")
		var previous_background: String = app.background.choice
		check(app.background.select("cinema"), "choose auditorium")
		app._update_background()
		limit = Time.get_ticks_msec() + 25000
		while (app.shader_warmup.busy() or app.cinema_environment.loading) and Time.get_ticks_msec() < limit:
			await create_timer(0.05).timeout
		app._update_background()
		app._sync_cinema_screen()
		check(app._cinema_scene_active() and app._cinema_video_locked() and video.panel.visible, "cinema projection")
		check(video.material.get_shader_parameter("color_texture") == video._desktop_texture, "cinema texture")
		video.toggle_play()
		video.pause_playback()
		check(video._desktop_player.paused, "scene pause")
		app.background.select(previous_background)
		app._update_background()
		app._sync_cinema_screen()
		check(not app._cinema_video_locked(), "leave auditorium")
		var layouts := ["stereo_2d","stereo_sbs","stereo_tb","stereo_half_sbs","stereo_half_tb"]
		for i in layouts.size():
			app._on_menu_action(layouts[i])
			check(video.stereo_layout() == i and video.material.get_shader_parameter("top_bottom") == (i in [2,4])
				and video.material.get_shader_parameter("stereo_sbs") == (i != 0), layouts[i])
		check(video.seek_absolute(1700,"exact") and video.seek_absolute(600,"exact"), "seek requests")
		limit = Time.get_ticks_msec() + 4000
		while video.control.in_flight and Time.get_ticks_msec() < limit:
			await process_frame
		check(confirmations.size() == 1 and absf(float(confirmations[0][1]) - 600.0) < 100.0, "present only latest seek")
		check(video._desktop_player.paused and not video.requested_play, "silent pause after seek")
		var initial: int = video._drawn_pts
		for direction in [1,-1]:
			check(video.frame_step.available() and video.step_frame(direction),"Shared frame step")
			limit = Time.get_ticks_msec()+3000
			while video.control.in_flight and Time.get_ticks_msec()<limit: await process_frame
			print("PCVR_STEP direction=",direction," before=",initial," after=",video._drawn_pts," target=",video.control.target_ms," fps=",video.frame_step.details().get("container_fps"))
			check(not video.requested_play and (video._drawn_pts>initial if direction==1 else absi(video._drawn_pts-initial)<2),"Displayed step direction")
		check(video.set_audio_delay(0.151) and is_equal_approx(float(video._desktop_texture.get_meta("pcvr_delay_ms")),150.0),"Track audio delay")
		check(video.media.frame_counter>0,"Verified rendered frame count")
		check(video.set_audio_delay(-1.0) and is_equal_approx(float(video._desktop_texture.get_meta("pcvr_delay_ms")),-1000.0),"Sound ahead of the picture")
		check(video.commit_audio_delay(0.15,video.local_uri,video.audio_timing_key()),"Store timing")
		video._audio_timing_key = ""
		video._sync_audio_timing()
		check(is_equal_approx(video.audio_delay,0.15),"Restore timing by track")
		check(video.commit_audio_delay(0,video.local_uri,video.audio_timing_key()),"Clear audio delay")
		check(not video.open_library(samples.path_join("missing.mp4"), "Unavailable") and not video.requested_play,
			"failed replacement preserves paused intent")
		check(video.set_audio_options(-1, 25.0, false) and is_equal_approx(video._desktop_player.volume_db, linear_to_db(0.25)), "volume")
		check(video.toggle_mute() and video._desktop_player.volume_db <= -79, "mute")
		app._on_menu_action("play")
		app.focus = false
		app._sync_xr()
		check(video.requested_play and video._desktop_player.paused, "focus loss")
		app.focus = true
		app._sync_xr()
		check(not video._desktop_player.paused, "resume after focus")
		var original_store: RefCounted = app.favorites
		var presence_store := preload("res://scripts/favorite_store.gd").new("user://pcvr-test-focus")
		app.favorites = presence_store
		presence_store.protected = true
		presence_store.lock_level = "strict"
		app.display._on_presence_changed(false)
		check(video._desktop_player.paused and video.requested_play, "headset removed")
		check(app.focus and presence_store.locked, "strict lock on removal even with XR focus")
		app.display._on_presence_changed(true)
		check(presence_store.locked and presence_store.away_since<0, "wearing again never unlocks favorites")
		app.favorites = original_store
		check(not video._desktop_player.paused, "wearer returned")
		var original: String = video.local_uri
		check(not video.open_local("https://invalid/", "unsupported") and video.local_uri == original, "failed replacement preserves video")
		bar._activate(107)
		await process_frame
		check(not app._has_open_media() and video._desktop_player == null, "close")
		check(library.visible and library.section == library.Section.LOCAL and library._local_path() == samples, "return to original folder")
		video.close_video()
		check(FileAccess.file_exists(samples.path_join("pcvr-photo.png")),"Photo fixture available")
		if FileAccess.file_exists(samples.path_join("pcvr-photo.png")):
			library.media_filter = 2
			library._load_section()
			index = -1
			limit = Time.get_ticks_msec() + 5000
			while Time.get_ticks_msec() < limit and index < 0:
				await process_frame
				index = library.rows.find_custom(func(row): return row.get("title", "") == "pcvr-photo.png")
			check(index >= 0, "image row")
			if index >= 0:
				library._set_scroll(float(index/library._cols()))
				check(library._row_index(library._row_slot(index))==index,"Photo fixture scrolled to visible slot")
				library._activate(library.ROW_BASE + library._row_slot(index))
				limit = Time.get_ticks_msec() + 5000
				while Time.get_ticks_msec() < limit and not app.photo._texture: await process_frame
				check(app.photo_active and app.photo._texture and app.photo._texture.get_width() == 320, "photo display")
				check(app.photo.snapshot().depth_available,"Flat photo conversion")
				if not app.photo.depth_requested: app._on_photo_action("depth")
				check(app.photo.depth_requested,"Photo 3D action reaches conversion")
				limit = Time.get_ticks_msec() + 14000
				while Time.get_ticks_msec() < limit and app.photo._depth_busy: await process_frame
				check(app.photo.depth_enabled and app.photo.material.get_shader_parameter("photo_depth")==true,"Photo depth shader")
				check(app.photo._pc_model_size==Vector2i(512,512) and app.photo._pc_depth.worker.mode=="photo-fast","Fast square ZipDepth")
				limit = Time.get_ticks_msec()+32000
				while Time.get_ticks_msec()<limit and app.photo._pc_model_size.x!=518: await process_frame
				check(app.photo._pc_model_size==Vector2i(518,518) and app.photo._pc_fine.worker.mode=="photo-quality" and app.photo.depth_enabled,"Progressive refines in place with DAv2")
				check(app.photo._stereo_texture!=null and app.photo.material.get_shader_parameter("photo_stereo"),"Photo layered pair")
				check(preload("res://pcvr_tests/test_inference.gd").different_eyes(app.photo._stereo_texture),"Photo fill has two nonempty distinct eyes")
				var photo_menu: Node3D = app.photo_menu
				if not photo_menu.visible: photo_menu.toggle()
				photo_menu._activate(11)
				photo_menu._activate(photo_menu.PHOTO_STEREO_GROUP)
				check(photo_effect(photo_menu,1),"Photo ray selects stretch")
				await process_frame
				await process_frame
				check(app.photo._stereo_texture==null and app.photo.depth_enabled,"Photo stretch takes effect")
				check(photo_effect(photo_menu,0),"Photo ray selects fill")
				await process_frame
				await process_frame
				check(app.photo.fill_mode=="fill" and app.photo._stereo_texture!=null,"Photo fill restored")
				check(app.photo.set_depth_strength(1.25) and is_equal_approx(app.photo.material.get_shader_parameter("depth_strength"),app.photo.depth_strength),"Photo depth adjustment")
				check(app.photo.set_depth(false) and not app.photo.depth_enabled,"Photo off")
				for stage in ["fast","quality"]:
					app.photo.set_pc_cpu(stage=="fast")
					check(app.photo.set_depth_mode(stage) and app.photo.set_depth(true),"Change preset while off")
					limit = Time.get_ticks_msec()+18000
					while Time.get_ticks_msec()<limit and app.photo._pc_id: await process_frame
					check(app.photo.depth_enabled and app.photo._pc_model_size.x==(512 if stage=="fast" else 518),"Correct model after switching while off")
					if stage=="fast": check(app.photo._pc_depth.worker.backend=="CPU","Reload photo worker on CPU preference")
					app.photo.set_depth(false)
				app.photo.close_image()
		# Test the final frame without the library's optional automatic next-item action.
		var isolated := preload("res://pcvr/video.gd").new()
		root.add_child(isolated)
		isolated.audio_muted = true
		var ends := []
		isolated.playback_completed.connect(func(): ends.append(true))
		check(isolated.open_local(samples.path_join("synthetic-audio.mkv"), "Movie_180_SBS.mkv", 500), "MKV resume")
		limit = Time.get_ticks_msec() + 6000
		while not isolated._has_desktop_video() and Time.get_ticks_msec() < limit:
			await process_frame
		check(isolated._has_desktop_video() and isolated.layout_snapshot().decoded_pts_ms >= 450, "resume first frame")
		check(isolated.stereo_sbs and isolated.geometry == 1, "automatic VR180 SBS naming")
		if isolated._has_desktop_video():
			check(isolated.seek_absolute(3900,"exact"), "near end seek")
			limit = Time.get_ticks_msec() + 3500
			while not isolated.playback_end_ready() and Time.get_ticks_msec() < limit:
				await process_frame
			check(isolated.playback_end_ready() and ends.size() == 1, "exactly one end")
			isolated.toggle_play()
			await create_timer(0.45).timeout
			check(isolated.media.state == "playing" and not isolated.control.in_flight, "replay")
			await check_stereo_size(isolated, samples)
		isolated.close_video()
		isolated.queue_free()
	print("PCVR_TEST checks=", checks, " failed=", failed)
	app.queue_free()
	await process_frame
	await process_frame
	quit(1 if failed else 0)

# Size belongs to one file and follows the viewer's eyes, not the film's axes.
func check_stereo_size(video: Node, samples: String) -> void:
	var eye := Camera3D.new()
	root.add_child(eye)
	video.view_camera = eye
	# Only library addresses are remembered, never a bare path.
	var address := func(leaf: String) -> String: return "file://" + ProjectSettings.globalize_path(samples).simplify_path().path_join(leaf).uri_encode()
	check(await open_file(video, address.call("synthetic-audio.mkv")), "Open by address")
	check(video.supports_stereo_size() and video.set_stereo_size(30), "Set stereo size")
	for i in 3: await process_frame
	var ahead: Vector3 = video.material.get_shader_parameter("focus_offset")
	eye.rotate_y(PI / 2.0)
	for i in 3: await process_frame
	var turned: Vector3 = video.material.get_shader_parameter("focus_offset")
	check(ahead.length() > 0.01 and absf(ahead.normalized().dot(turned.normalized())) < 0.1, "Stereo size follows the eyes")
	# A colour key draws with its own copy of the material.
	check(video.set_chroma_key(true) and video.chroma_active(), "Key over stereo size")
	var key: ShaderMaterial = video.chroma.material_or_null()
	eye.rotate_y(-PI / 2.0)
	for i in 3: await process_frame
	var keyed: Vector3 = key.get_shader_parameter("focus_offset")
	check(video.panel.material_override == key and keyed.is_equal_approx(ahead) and not keyed.is_equal_approx(turned), "Stereo size reaches the key")
	check(video.set_stereo_alignment("stereo_horizontal", 1.0) and key.get_shader_parameter("stereo_offset").is_equal_approx(video.material.get_shader_parameter("stereo_offset"))
		and not key.get_shader_parameter("stereo_offset").is_zero_approx(), "Alignment reaches the key")
	video.set_stereo_alignment("stereo_horizontal", 0.0)
	check(video.set_chroma_key(false) and video.panel.material_override == video.material, "Leave the key")
	video.commit_stereo_view()
	for step in [["synthetic-audio.mp4", 0, "Stereo size stays with its file"], ["synthetic-audio.mkv", 30, "Stereo size remembered"]]:
		check(await open_file(video, address.call(step[0])), "Open " + step[0])
		check(video.stereo_size == step[1], step[2])
	video.set_stereo_size(0)
	video.commit_stereo_view()
	video.view_camera = null
	eye.queue_free()

func open_file(video: Node, uri: String) -> bool:
	if not video.open_local(uri, "Movie_180_SBS." + uri.get_extension()): return false
	var limit := Time.get_ticks_msec() + 6000
	while (video._opening or video._candidate or video.local_uri != uri) and Time.get_ticks_msec() < limit: await process_frame
	for i in 3: await process_frame
	return video.local_uri == uri and video.stereo_sbs and video.geometry == 1

func check_capture(video: Node, kind: String) -> void:
	var deadline := Time.get_ticks_msec()+6500
	while video.captures.busy(kind) and Time.get_ticks_msec()<deadline:
		await process_frame
	var result: Dictionary = video.captures.last_result
	print("PCVR_CAPTURE ",kind," ",result.get("state","missing")," ",result.get("error",""))
	check(result.get("state")=="saved" and result.get("kind")==kind,kind+" saved")
	if result.get("state")!="saved": return
	var path := str(result.directory).path_join(str(result.name))
	check(FileAccess.get_size(path)>128,kind+" nonempty")
	if kind=="screenshot":
		var image := Image.load_from_file(path)
		check(image!=null and image.get_size()==Vector2i(320,180),"Decoded screenshot size")
		var layout := preload("res://pcvr/capture.gd").read_layout(path)
		check(int(layout.get("geometry",-1))==video.geometry,"PNG capture projection")
	else:
		var reopened := preload("res://pcvr/video.gd").new()
		root.add_child(reopened)
		reopened.audio_muted = true
		check(reopened.open_local(path,path.get_file()),"Reopen recorded clip")
		deadline = Time.get_ticks_msec()+4000
		while not reopened._has_desktop_video() and Time.get_ticks_msec()<deadline:
			await process_frame
		check(reopened._has_desktop_video() and reopened.geometry==video.geometry and reopened.stereo_sbs==video.stereo_sbs,"Recorded clip playback and projection")
		reopened.close_video()
		reopened.queue_free()

func check_thumbnail(host: Node) -> void:
	var path := samples.path_join("synthetic-audio.mp4")
	var item := {"uri":host.video_uri(path),"kind":"video","sample_limit":1}
	var key := int(host.local_thumbnail_request(JSON.stringify(item)))
	check(key>0,"Prefetch video ticket")
	var state := {}
	var deadline := Time.get_ticks_msec()+3500
	while key>0 and Time.get_ticks_msec()<deadline:
		state = JSON.parse_string(host.local_thumbnail_state(key))
		if state.get("state")!="reading": break
		await process_frame
	var bytes: PackedByteArray = host.local_thumbnail_take(key)
	print("PCVR_THUMB ",state.get("state","")," ",state.get("reason","")," ",bytes.size())
	var photo := Image.new()
	check(state.get("state")=="ready" and state.get("uri")==item.uri and not bytes.is_empty() and photo.load_jpg_from_buffer(bytes)==OK and photo.get_size()==Vector2i(320,180),"Verified video thumbnail")
	check(host.local_thumbnail_take(key).is_empty(),"Thumbnail consumed once")
	var file := samples.path_join("pcvr-photo.png")
	var image_id := int(host.local_thumbnail_request(JSON.stringify({"kind":"image","uri":host.video_uri(file)})))
	deadline = Time.get_ticks_msec()+4500
	while image_id>0 and Time.get_ticks_msec()<deadline:
		state = JSON.parse_string(host.local_thumbnail_state(image_id))
		if state.get("state")!="reading": break
		await process_frame
	var preview := Image.new()
	check(image_id>0 and state.get("facts",{}).get("kind")=="image" and preview.load_jpg_from_buffer(host.local_thumbnail_take(image_id))==OK,"Photo thumbnail from original decoder")
	key = int(host.local_thumbnail_request(JSON.stringify(item)))
	host.local_thumbnail_cancel(key)
	check(key>0 and host.local_thumbnail_take(key).is_empty(),"Cancelled thumbnail")
	check(host.local_thumbnail_request('{"uri":"https://invalid","kind":"video"}')<=0,"Local thumbnail rejects remote input")
	# Three pictures are read side by side, a fourth waits its turn, and one taken makes room again.
	var began := Time.get_ticks_msec()
	var side_by_side := []
	for count in 3: side_by_side.append(int(host.local_thumbnail_request(JSON.stringify(item))))
	check(side_by_side.all(func(id): return id>0) and side_by_side[0]!=side_by_side[1] and side_by_side[1]!=side_by_side[2] and side_by_side[0]!=side_by_side[2],"Three thumbnails at a time "+str(side_by_side))
	check(int(host.local_thumbnail_request(JSON.stringify(item)))<=0,"A fourth waits")
	host.local_thumbnail_cancel(side_by_side[1])
	var replaced := int(host.local_thumbnail_request(JSON.stringify(item)))
	check(replaced>0 and replaced!=side_by_side[1] and JSON.parse_string(host.local_thumbnail_state(side_by_side[1])).state=="gone","A cancelled one makes room")
	side_by_side[1] = replaced
	var pictures := 0
	for id: int in side_by_side:
		while Time.get_ticks_msec()<began+9000 and JSON.parse_string(host.local_thumbnail_state(id)).get("state")=="reading": await process_frame
		pictures += int(not host.local_thumbnail_take(id).is_empty())
	print("PCVR_THUMB three in ",Time.get_ticks_msec()-began," ms")
	check(pictures==3,"All three arrive "+str(pictures))

func check_quality(video: Node,app: Node) -> void:
	check(app._menu_state().get("picture_quality_available",false),"Quality controls reachable")
	video.set_picture_quality(true)
	video.picture_denoise = 2
	video.picture_upscale = 1
	video.picture_sharpness = 0.7
	for i in 4: await process_frame
	var displayed: Texture2D = video.material.get_shader_parameter("color_texture")
	var expected: Vector2i = video.picture_upscale_sizes().moderate
	check(video.pc_picture.passes.size()==3 and video.shown_picture().upscaled,"Denoise + EASU + RCAS")
	check(displayed!=video._desktop_texture and Vector2i(displayed.get_size())==expected,"Shared upscale dimensions")
	var output := displayed.get_image()
	if output:
		output.resize(8,8)
		var distinct := {}
		for i in 64: distinct[output.get_pixel(i%8,i/8).to_html()] = true
		check(distinct.size()>5,"Upscale renders source colors")
	else: check(false,"Read enhanced image")
	video.set_picture_quality(false)
	video.picture_upscale = 0
	video.picture_denoise = 0
	await process_frame
	await process_frame
	check(video.pc_picture.passes.is_empty() and video.material.get_shader_parameter("color_texture")==video._desktop_texture,"Unbind all passes")
	var filters := preload("res://pcvr/picture.gd").new()
	for split in [Vector2(2,1),Vector2(1,2)]:
		var tile := Image.create(64,64,false,Image.FORMAT_RGB8)
		tile.fill(Color.BLUE)
		tile.fill_rect(Rect2i(Vector2i.ZERO,Vector2i(Vector2(64,64)/split)),Color.RED)
		var texture: Texture2D = ImageTexture.create_from_image(tile)
		texture = filters._stage(video,filters.Kernels.DENOISE,texture,Vector2i(64,64),split,video.DENOISE[2])
		texture = filters._stage(video,filters.Kernels.EASU,texture,Vector2i(96,96),split,Vector2.ZERO)
		texture = filters._stage(video,filters.Kernels.RCAS,texture,Vector2i(96,96),split,Vector2(0.8,0))
		for entry in filters.passes: entry.port.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var result := texture.get_image()
		var step := Vector2i(split-Vector2.ONE)
		var center := Vector2i(48,48)
		var a := result.get_pixelv(center-step)
		var b := result.get_pixelv(center)
		check(a.r>0.96 and a.b<0.04 and b.b>0.96 and b.r<0.04,"Separate eyes at seam "+str(split))
		filters.clear(video)

func check_book(app: Node) -> void:
	var host: Node = app.video.sources
	var file := "user://reader-"+Crypto.new().generate_random_bytes(12).hex_encode()+".txt"
	var out := FileAccess.open(file,FileAccess.WRITE)
	out.store_string("An unusual landmark. 书页的起点。\n"+"测试页。 A line for the shared reader.\n".repeat(94))
	out.close()
	var uri := str(host.video_uri(ProjectSettings.globalize_path(file)))
	var wallpaper := preload("res://scripts/book_paper_picture.gd")
	var chosen := {"path":samples.path_join("pcvr-photo.png")}
	check(wallpaper._make(chosen) and wallpaper._make(chosen) and not wallpaper._make({"path":wallpaper.absolute()}),"Create, replace and protect paper picture")
	app.book.picture = true
	app._open_book(uri,"Local.txt")
	var book: Node = app.book
	var deadline := Time.get_ticks_msec()+8000
	while book.active and book._textures.is_empty() and Time.get_ticks_msec()<deadline:
		await process_frame
	check(book.active and book.count>1 and not book._textures.is_empty(),"Local book opening and paper")
	check(host._reader.paper.background!=null,"User paper prepared on rendered book")
	var session := int(book.session)
	if session>0 and book.count>1:
		var first: Image = book._textures.values()[0].get_image() if not book._textures.is_empty() else null
		check(first!=null and first.get_width()>500 and first.get_pixel(5,5).a>0.99,"Readable sheet texture")
		var results := []
		book.found.connect(func(_key,result): results.append(result),CONNECT_ONE_SHOT)
		check(book.search("landmark")>0,"Shared book search")
		while results.is_empty() and Time.get_ticks_msec()<deadline:
			await process_frame
		check(not results.is_empty() and results[0].get("hits",[]).size()==1,"Chapter hit")
		check(host.book_excerpt(session,"0/0/0").contains("landmark"),"Bookmark uses shared excerpt")
		book.go_to(book.count-1)
		check(book.first_page()>0,"Reader goes to final spread")
	app._close_book_quietly()
	check(not host.book_render(session,0,1024),"No stale page after close")
	var epub := file.get_basename()+".epub"
	var pack := ZIPPacker.new()
	check(pack.open(epub)==OK,"Create test EPUB")
	var picture := Image.create(64,64,false,Image.FORMAT_RGB8)
	picture.fill(Color(0.1,0.95,0.2))
	var entries := {"META-INF/container.xml":'<rootfile full-path="OPS/content.opf"/>'.to_utf8_buffer(),
		"OPS/content.opf":'<package><manifest><item id="a" href="a.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="a"/></spine></package>'.to_utf8_buffer(),
		"OPS/a.xhtml":'<html><body><img src="art/book.png"/><p>Second page.</p></body></html>'.to_utf8_buffer(),
		"OPS/art/book.png":picture.save_png_to_buffer()}
	for entry in entries:
		pack.start_file(entry)
		pack.write_file(entries[entry])
		pack.close_file()
	pack.close()
	app._open_book(host.video_uri(ProjectSettings.globalize_path(epub)),"Illustrated.epub")
	deadline = Time.get_ticks_msec()+8000
	while book.active and not book._textures.has(0) and Time.get_ticks_msec()<deadline:
		await process_frame
	check(book.active and book.count>=2 and book._textures.has(0),"EPUB illustration pagination")
	if book._textures.has(0):
		var leaf: Image = book._textures[0].get_image()
		var color := leaf.get_pixel(leaf.get_width()/2,leaf.get_height()/2)
		check(color.g>0.8 and color.r<0.45,"Read embedded image into actual page")
	app._close_book_quietly()

func check_music(host: Node) -> void:
	var path := samples.path_join("synthetic-audio-only.wav")
	var uri := str(host.video_uri(path))
	var generation := int(host.preview_background_audio(uri))
	check(generation>0 and host.control_audio_preview(generation,true,0.0),"Silent preview")
	var until := Time.get_ticks_msec()+3500
	var state := {}
	while Time.get_ticks_msec()<until:
		state = JSON.parse_string(host.audio_preview_status())
		if state.get("state")!="loading": break
		await process_frame
	check(state.get("state")=="ready" and host.seek_audio_preview(generation,0.25),"Preview with seek")
	host.stop_audio_preview()
	check(not host.control_audio_preview(generation,true,0.0),"Stale preview")
	var importer := preload("res://scripts/background_audio_import.gd").new()
	var result := importer._copy(path,path.get_file())
	check(result.get("state")=="ready" and importer.owned(result.path),"Flat music import")
	check(not importer.owned("user://original.wav"),"No unrelated deletion authority")
	var replaced := "user://pcvr-audio-import_"+Crypto.new().generate_random_bytes(32).hex_encode()+".wav"
	var other := FileAccess.open(replaced,FileAccess.WRITE)
	other.store_string("replacement"); other.close()
	check(not importer.remove_copy(replaced) and FileAccess.file_exists(replaced),"Replaced file stays intact")
	importer.free()
