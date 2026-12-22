extends SceneTree
## Runs with an actual Windows GDExtension and a synthetic clip. No XR or headset required.
var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _check(value: bool, reason: String) -> void:
	if not value:
		failed = true
		push_error(reason)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not FileAccess.file_exists(args[0]) or not ClassDB.class_exists("VideoStreamFFmpeg"):
		push_error("Provide a clip and the PCVR extension. Args=%d file=%s extension=%s" % [args.size(),
			not args.is_empty() and FileAccess.file_exists(args[0]), ClassDB.class_exists("VideoStreamFFmpeg")])
		quit(2)
		return
	var player := VideoStreamPlayer.new()
	player.volume_db = -80
	root.add_child(player)
	var stream := ClassDB.instantiate("VideoStreamFFmpeg") as VideoStream
	stream.file = args[0]
	player.stream = stream
	player.play()
	var texture := player.get_video_texture()
	if not texture:
		push_error("Missing texture")
		quit(1)
		return
	preload("res://pcvr/video.gd").bind_output(texture)
	var deadline := Time.get_ticks_msec() + 6000
	while not texture.has_meta("pcvr_pts_ms") and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(texture.has_meta("pcvr_pts_ms"), "Missing decoded PTS")
	if not failed:
		var hw := bool(texture.get_meta("pcvr_d3d11"))
		print("PCVR_FRAME hardware=", hw, " pts=", texture.get_meta("pcvr_pts_ms"), " length=", player.get_stream_length(),
			" gpu=", texture.get_meta("pcvr_gpu", false), " fallback=", texture.get_meta("pcvr_gpu_fallback", ""))
		if OS.get_environment("THRU3D_PCVR_DECODER") == "software": _check(not hw, "Forced software")
		var previous := int(texture.get_meta("pcvr_seek_id"))
		player.stream_position = 1.2
		player.stream_position = 0.4
		var wanted := int(texture.get_meta("pcvr_request_id", -1))
		_check(wanted >= previous + 2, "Unique seek generations")
		deadline = Time.get_ticks_msec() + 4000
		while int(texture.get_meta("pcvr_seek_id")) != wanted and Time.get_ticks_msec() < deadline:
			await process_frame
		_check(int(texture.get_meta("pcvr_seek_id")) == wanted, "Stale seek")
		_check(absf(float(texture.get_meta("pcvr_pts_ms")) - 400.0) < 110, "Incorrect PTS after rapid seeks")
		print("PCVR_SEEK target=", wanted, " presented=", texture.get_meta("pcvr_seek_id"), " pts=", texture.get_meta("pcvr_pts_ms"))
	player.stop()
	player.stream = null
	var stride := args[0].get_base_dir().path_join("pcvr-stride.mp4")
	if FileAccess.file_exists(stride):
		stream = ClassDB.instantiate("VideoStreamFFmpeg") as VideoStream
		stream.file = stride
		player.stream = stream
		player.play()
		texture = player.get_video_texture()
		preload("res://pcvr/video.gd").bind_output(texture)
		deadline = Time.get_ticks_msec() + 5000
		while not texture.has_meta("pcvr_pts_ms") and Time.get_ticks_msec() < deadline:
			await process_frame
		await RenderingServer.frame_post_draw
		# Test-only readback like test_cinema_desktop_video.texture_hash.
		var frame := texture.get_image()
		_check(frame != null and frame.get_size() == Vector2i(1918, 1080), "Non-aligned source")
		if frame and frame.get_size() == Vector2i(1918, 1080):
			var red := frame.get_pixel(1917, 1030)
			var blue := frame.get_pixel(1917, 1079)
			_check(red.r > 0.85 and red.b < 0.1 and blue.r < 0.1 and blue.b > 0.85, "RGBA order/last pixel")
			print("PCVR_STRIDE ", red, " ", blue, " gpu=", texture.get_meta("pcvr_gpu", false),
				" fallback=", texture.get_meta("pcvr_gpu_fallback", ""))
		player.stop()
		player.stream = null
	player.queue_free()
	await process_frame
	if not failed: print("PCVR_DECODER_OK")
	quit(1 if failed else 0)
