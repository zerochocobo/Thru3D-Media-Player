extends SceneTree
## Only for an isolated, fresh user directory. Read the actual HUD in two live scenes.
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if not xr or (not xr.is_initialized() and not xr.initialize()) or xr.get_view_count()!=2:
		print("STEAM_TEST no two-eye runtime")
		quit(2)
		return
	if not "steamvr" in str(xr.get_system_info()).to_lower():
		print("STEAM_TEST wrong runtime ",xr.get_system_info().keys())
		quit(2)
		return
	var player := preload("res://pcvr/main.gd").new()
	player.settings_path = "user://steam-test.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","cinema")
	config.set_value("ui","show_fps",true)
	config.save(player.settings_path)
	root.add_child(player)
	current_scene = player
	player._show_recent_menu()
	var mirror := OS.get_environment("THRU3D_PCVR_MIRROR") == "1"
	if not root.use_xr or player._pc_mirror_detached == mirror:
		print("STEAM_TEST wrong mirror mode")
		quit(8)
		return
	var resize := "--resize" in OS.get_cmdline_user_args()
	var initial_size := root.size
	print("STEAM_TEST started ",xr.get_render_target_size()," msaa=",root.msaa_3d)
	if "--vr8k" in OS.get_cmdline_user_args():
		var result := await _measure_8k(player)
		player.queue_free()
		await process_frame
		quit(result)
		return
	if "--play" in OS.get_cmdline_user_args():
		var sample := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples/pcvr-range.mp4").simplify_path()
		player.video.audio_muted = true
		player.video.open_library(preload("res://scripts/environments/cinema_desktop_files.gd").video_uri(sample),"Sample")
	for scene in ["cinema","belfast"]:
		if scene!="cinema": player.scenery.select("global",scene)
		var start := Time.get_ticks_msec()
		for tick in 19:
			while Time.get_ticks_msec()-start < (tick+1)*1000:
				if player._xr_closed:
					print("STEAM_TEST rejected closed session")
					quit(3)
					return
				if player.video._frame_ready: player.video.loop_enabled = true
				await process_frame
			if tick >= 5 and not _drawing_eyes():
				print("STEAM_TEST no eye draws")
				quit(9)
				return
			if resize and scene == "cinema" and tick in [6,11]:
				root.size = Vector2i(960,540) if tick == 6 else initial_size
				print("STEAM_TEST window ",root.size)
			print("STEAM_TEST ",scene," ",tick+1," scene=",player._active_background().choice," ",player.display.session_state," ",player.fps_overlay.text.get_slice("\n",0)," scale=",player.display.render_fraction()," menu=",player.recent_menu.visible," video=",player.video._frame_ready)
	if resize:
		player._close_xr("TEST")
		if player._pc_mirror_detached or RenderingServer.frame_pre_draw.is_connected(player._detach_pc_mirror):
			quit(10)
			return
		root.use_xr = false
	player.queue_free()
	await process_frame
	quit()

func _drawing_eyes() -> bool:
	return root.use_xr and root.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME) > 0

# Only a synthetic local file in the isolated Test stage. Deliberately require
# playback, valid tracking, both eyes, correct geometry and advancing PTS.
func _measure_8k(player: Node) -> int:
	var path := ProjectSettings.globalize_path("res://../../test_8k60_180_SBS.mp4").simplify_path()
	if not FileAccess.file_exists(path): return 2
	var timeout := Time.get_ticks_msec() + 35000
	while player.display.session_state != "session_focussed" or not player._pc_present():
		if player._xr_closed or Time.get_ticks_msec() > timeout:
			print("STEAM_TEST rejected session=",player.display.session_state," tracked=",player._head_tracked()," present=",player._pc_present())
			return 3
		await process_frame
	player.video.audio_muted = true
	player.video.history_enabled = false
	player.recent_menu.dismiss()
	player.video.open_library(preload("res://scripts/environments/cinema_desktop_files.gd").video_uri(path),"Sample")
	timeout = Time.get_ticks_msec() + 15000
	while not player.video._frame_ready:
		if player._xr_closed or Time.get_ticks_msec() > timeout: return 3
		await process_frame
	player.video.set_projection(1)
	player.video.set_stereo_layout(1)
	var tex: Texture2D = player.video._desktop_texture
	if tex.get_width() < 7680 or tex.get_height() < 3840 or absf(float(tex.get_meta("pcvr_fps",0)) - 60) > 0.1: return 4
	var begin := Time.get_ticks_msec()
	var t0 := 0
	var pts0 := 0
	var frames0 := 0
	var below := 0
	var previous := -1
	var times: Array[int] = []
	var seen := -1
	for second in range(1,36):
		while Time.get_ticks_msec() - begin < second*1000:
			if player._xr_closed or not player._pc_present() or player.video._suspended or not player.video._frame_ready \
					or player.display.session_state != "session_focussed" or not player.video.panel.visible \
					or player.video.geometry != 1 or not player.video.stereo_sbs or player._active_menu() != null:
				print("STEAM_TEST rejected inactive playback")
				return 5
			if second>5 and player.video._drawn_pts!=seen:
				seen = player.video._drawn_pts
				times.append(int(tex.get_meta("pcvr_present_us",-1)))
			await process_frame
		var hud: String = player.fps_overlay.text.get_slice("\n",0)
		var pts := int(player.video._drawn_pts)
		var count := int(player.video.media.frame_counter)
		if second < 5: continue
		if not hud.begins_with("Video ") or not hud.contains("XR ") or pts <= previous: return 6
		previous = pts
		if second == 5:
			t0 = Time.get_ticks_msec()
			pts0 = pts
			frames0 = count
			continue
		if not _drawing_eyes(): return 9
		if hud.get_slice("XR ",1).to_int() < 60: below += 1
		print("STEAM_TEST VR180 ",second," ",hud," frames=",count-frames0," pts_ms=",pts-pts0,
			" direct=",tex.get_meta("pcvr_gpu",false)," sync=",tex.get_meta("pcvr_sync","legacy"),
			" transfer_us=",tex.get_meta("pcvr_present_us",-1)," region=",player.display.render_fraction()," scale=",player.display.render_scale*player.display.render_fraction())
	var elapsed := Time.get_ticks_msec()-t0
	var video_fps := (int(player.video.media.frame_counter)-frames0)*1000.0/elapsed
	times.sort()
	print("STEAM_TEST summary seconds=",elapsed/1000.0," video_fps=",video_fps," xr_below_60=",below,
		" present_p95_us=",times[floori(times.size()*0.95)] if times else -1,
		" busy=",tex.get_meta("pcvr_busy",-1)," switches=",tex.get_meta("pcvr_switches",-1)," drains=",tex.get_meta("pcvr_drains",-1))
	return 0 if below == 0 and video_fps >= 59.9 and absi(previous-pts0-elapsed) <= 100 else 7
