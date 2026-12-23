extends SceneTree
# A Dolby Vision Profile 5 file against libplacebo's conversion of the same frame (test_dolby.py makes it).
# Arguments: file, seconds, reference PNG in PQ BT.2020, its time in ms.
var failed := false
func _initialize() -> void: run.call_deferred()
func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)
func run() -> void:
	var a := OS.get_cmdline_user_args()
	var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
	check(stream.prepare_source(a[0],"","",-1,true,""),"Opened")
	var player := VideoStreamPlayer.new()
	root.add_child(player)
	player.stream = stream
	player.play()
	var shown: Texture2D = player.get_video_texture()
	shown.set_meta("pcvr_gl",RenderingServer.texture_get_native_handle(shown.get_rid()))
	for i in 60: await process_frame
	player.stream_position = float(a[1])
	var end := Time.get_ticks_msec()+15000
	while int(shown.get_meta("pcvr_seek_id",0))<1 and Time.get_ticks_msec()<end: await process_frame
	player.paused = true
	for i in 3: await process_frame
	check(bool(shown.get_meta("pcvr_gpu",false)),"Converted on the GPU")
	check(bool(shown.get_meta("pcvr_dolby",false)) and int(shown.get_meta("pcvr_hdr",0))==1,"Marked as Dolby Vision in PQ")
	check(absf(float(shown.get_meta("pcvr_pts_ms",0))-float(a[3]))<2,"The same frame")
	var ours := shown.get_image()
	var theirs := Image.load_from_file(a[2])
	check(ours.get_size()==theirs.get_size(),"The same size")
	ours.convert(Image.FORMAT_RGB8)
	theirs.convert(Image.FORMAT_RGB8)
	var x := ours.get_data()
	var y := theirs.get_data()
	var sum := 0
	var worst := 0
	var count := 0
	for i in range(0,mini(x.size(),y.size()),97):
		var d := absi(x[i]-y[i])
		sum += d
		worst = maxi(worst,d)
		count += 1
	check(count>0 and float(sum)/count<0.6 and worst<20,"libplacebo's colours, mean %.3f worst %d"%[float(sum)/maxi(count,1),worst])
	print("PCVR_DOLBY_%s mean %.3f worst %d"%["FAILED" if failed else "OK",float(sum)/maxi(count,1),worst])
	quit(1 if failed else 0)
