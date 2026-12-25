extends SceneTree
# Plays a Dolby Vision Profile 7 film and keeps the picture of one moment for test_fel.py.
# Arguments: file, seconds, where the picture goes, pictures to watch from there on, [other places to seek to].
func _initialize() -> void: run.call_deferred()
func run() -> void:
	var a := OS.get_cmdline_user_args()
	var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
	# A disc image stands for a title of several clips, which comes from Thru3D-Stereo.dll.
	if a[0].get_extension().to_lower()=="iso": stream.set_meta("pcvr_stereo",6)
	print("PCVR_FEL_OPEN ",stream.prepare_source(a[0],"","",-1,true,""))
	var player := VideoStreamPlayer.new()
	root.add_child(player)
	player.stream = stream
	player.play()
	var shown: Texture2D = player.get_video_texture()
	shown.set_meta("pcvr_gl",RenderingServer.texture_get_native_handle(shown.get_rid()))
	await watch(shown,"start",int(a[3]))
	var places := [float(a[1])]
	for i in range(4,a.size()): places.push_front(float(a[i]))
	for place: float in places:
		var before := int(shown.get_meta("pcvr_seek_id",0))
		player.stream_position = place
		var end := Time.get_ticks_msec()+20000
		while int(shown.get_meta("pcvr_seek_id",0))<=before and Time.get_ticks_msec()<end: await process_frame
		if place==float(a[1]):
			player.paused = true
			for i in 4: await process_frame
			print("PCVR_FEL_PICTURE ",JSON.stringify({"pts":shown.get_meta("pcvr_pts_ms",0),"fel":shown.get_meta("pcvr_fel",false),
				"gpu":shown.get_meta("pcvr_gpu",false),"hdr":shown.get_meta("pcvr_hdr",0),"profile":shown.get_meta("pcvr_dolby_profile",0),
				"layer":shown.get_meta("pcvr_dolby_layer",0),"size":[shown.get_width(),shown.get_height()]}))
			shown.get_image().save_png(a[2])
			player.paused = false
		await watch(shown,"%.1f"%place,int(a[3]))
	print("PCVR_FEL_DONE")
	quit(0)
func watch(shown: Texture2D, name: String, count: int) -> void:
	var seen := {}
	var last := -1.0
	var both := 0
	var changes := ""
	var end := Time.get_ticks_msec()+count*80+4000
	while seen.size()<count and Time.get_ticks_msec()<end:
		var pts := float(shown.get_meta("pcvr_pts_ms",-1.0))
		if pts!=last and shown.has_meta("pcvr_fel"):
			last = pts
			var fel := bool(shown.get_meta("pcvr_fel"))
			seen[pts] = true
			both += int(fel)
			changes += "F" if fel else "-"
		await process_frame
	print("PCVR_FEL_WATCH ",JSON.stringify({"at":name,"seen":seen.size(),"both":both,"order":changes}))
