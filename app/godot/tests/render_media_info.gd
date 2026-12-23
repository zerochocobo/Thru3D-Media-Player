extends SceneTree
## The grouped info page as the player and the picture viewer draw it (media_info_page.gd), next to
## a page whose file gave almost nothing, for review on the desktop.
## godot --xr-mode off --rendering-driver opengl3 --path app/godot --script res://tests/render_media_info.gd
## Output: build/output/media-info/ (MEDIA_INFO_PREVIEW_DIR overrides; MEDIA_INFO_LANGUAGE picks the language).

const PlayerMenu := preload("res://scripts/player_menu.gd")
const PhotoMenu := preload("res://scripts/photo_menu.gd")
const I18n := preload("res://scripts/i18n.gd")

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var output := OS.get_environment("MEDIA_INFO_PREVIEW_DIR")
	if output.is_empty(): output = ProjectSettings.globalize_path("res://../../build/output/media-info").simplify_path()
	DirAccess.make_dir_recursive_absolute(output)
	var language := OS.get_environment("MEDIA_INFO_LANGUAGE")
	if language.is_empty(): language = "zh"
	I18n.use(language)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1100)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var environment := WorldEnvironment.new(); environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR; environment.environment.background_color = Color(0.18, 0.19, 0.21)
	viewport.add_child(environment)
	var camera := Camera3D.new(); camera.fov = 62; viewport.add_child(camera)

	var details := {"video_stream": {"codec": "hevc", "width": "7680", "height": "3840", "fps": "59.940", "profile": "Main 10"},
		"hwdec_current": "mediacodec", "color_transfer": "pq", "file_size": "45419279155", "duration_seconds": "3735", "audio_track_id": "1",
		"audio_input_layout": "7.1", "audio_output_layout": "stereo", "audio_output_channels": 2,
		"audio_tracks": [{"id": 1, "language": "jpn", "codec": "pcm_s24le", "channels": 8, "samplerate": 48000},
			{"id": 2, "language": "eng", "codec": "eac3", "channels": 6, "layout": "5.1(side)", "samplerate": 48000}],
		"subtitle_tracks": [{"id": 3, "language": "chi", "title": "简体中文", "codec": "subrip", "external": true},
			{"id": 4, "language": "eng", "codec": "hdmv_pgs_subtitle"}]}
	var video := {"has_video": true, "title": "Alps_VR180_8K_HDR.mp4", "source_uri": "file:///storage/emulated/0/Movies/VR/Alps_VR180_8K_HDR.mp4",
		"media_details": details, "shown_picture": {"size": [3840, 1920], "reduced": true}, "position_ms": 723000, "duration_ms": 3735000,
		"subtitle_track": 3, "stereo": true, "geometry": 1, "capabilities_available": true}
	await _video(viewport, camera, video, output.path_join("info_video_%s.png" % language))
	var dv := video.duplicate(true)
	dv.title = "UHD Blu-ray · 4K"
	dv.media_details.dolby_vision_profile = "7"
	dv.media_details.dolby_vision_el_type = "FEL"
	dv.shown_picture = {"size": [3840, 2160], "fel_composited": true}
	dv.media_details.video_stream.width = 3840
	dv.media_details.video_stream.height = 2160
	dv.geometry = 0
	dv.stereo = false
	await _video(viewport, camera, dv, output.path_join("info_fel_%s.png" % language))
	await _video(viewport, camera, dv, output.path_join("info_fel_modern_%s.png" % language), true)
	dv.media_details.dolby_vision_el_type = "MEL"
	dv.shown_picture.erase("fel_composited")
	await _video(viewport, camera, dv, output.path_join("info_mel_%s.png" % language))
	# A network file that has said little yet: rows it has nothing for are left out.
	await _video(viewport, camera, {"has_video": true, "title": "clip\u0001name.mkv", "source_uri": "smb://user:pw@nas/share/films/clip.mkv",
		"media_details": {"audio_tracks": ["bad", {"id": "x"}], "video_stream": "bad"}, "duration_ms": 0}, output.path_join("info_sparse_%s.png" % language))

	var picture := {"has_image": true, "info_source": {"uri": "file:///storage/emulated/0/DCIM/Camera/DSC09812.JPG", "title": "DSC09812.JPG", "size": 12373196,
		"info": {"width": 6000, "height": 4000, "orientation": 1, "codec": "jpg", "panorama": false}}}
	var photo: Node3D = PhotoMenu.new()
	photo.state_provider = func(): return picture
	camera.add_child(photo); photo.set_process(false); photo.visible = true
	photo.position = Vector3(0, 0.08, -1.25)
	photo.section = 1
	photo.refresh()
	photo.cancel_pointer("right_hand")
	var settings_meshes := photo.find_children("*", "MeshInstance3D", true, false).size()
	var failures := 0
	for visit in 3:
		_click_tab(photo, 12)
		if photo.section != 2:
			push_error("Could not enter photo info")
			failures += 1
			break
		if visit == 0: await _save(viewport, output.path_join("info_image_%s.png" % language))
		_click_tab(photo, PhotoMenu.PHOTO_PICTURE_GROUP)
		var extra := photo.find_children("*", "MeshInstance3D", true, false).size() - settings_meshes
		if photo.section != 1 or extra != 0:
			push_error("Returning from photo info (visit %d): %d extra meshes" % [visit + 1, extra])
			failures += 1
	await _save(viewport, output.path_join("image_settings_after_info_%s.png" % language))
	print("media info renders: ", output)
	quit(0 if failures == 0 else 1)

func _click_tab(menu: Node3D, target: int) -> void:
	var tab: Dictionary = menu._buttons.filter(func(b): return b.target == target)[0]
	var origin: Vector3 = tab.node.global_position + menu.global_basis.z
	menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
	menu.cancel_pointer("right_hand")

func _video(viewport: SubViewport, camera: Camera3D, state: Dictionary, path: String, modern := false) -> void:
	var menu: Node3D = preload("res://scripts/modern_ui/player.gd").new() if modern else PlayerMenu.new()
	menu.state_provider = func(): return state
	camera.add_child(menu); menu.set_process(false); menu.visible = true
	menu.position = Vector3(0, -0.62, -1.25)
	menu.section = 2
	menu.refresh()
	await _save(viewport, path)
	menu.queue_free(); await process_frame

func _save(viewport: SubViewport, path: String) -> void:
	for frame in 4: await process_frame
	await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(path)
