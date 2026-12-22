extends SceneTree
var failed := false
var checks := 0
func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,what: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_AUDIO "+what)

func run() -> void:
	var samples := OS.get_cmdline_user_args()[0].get_base_dir().get_base_dir().path_join("music")
	var files := preload("res://pcvr/platform_services.gd").new()
	root.add_child(files)
	var importer := preload("res://scripts/background_audio_import.gd").new()
	var catalog := preload("res://scripts/background_audio_catalog.gd")
	var audio := preload("res://scripts/background_audio.gd").new()
	root.add_child(audio)
	audio.set_volume(0.0)
	var items := []
	for ext in ["m4a","flac","mka","opus","ac3","eac3","dts"]:
		var path := samples.path_join("audio."+str(ext))
		var out := importer._copy(path,path.get_file())
		check(out.get("state")=="ready" and importer.owned(out.path,true),"Verified import "+ext)
		if not out.has("path"): continue
		check(audio.library.add_import(out,""),"Save original library row "+ext)
		items.append(out.id)
		var stream := catalog.load_audio(out.path) as AudioStreamWAV
		check(stream and stream.stereo and stream.mix_rate==48000 and absf(stream.get_length()-1.5)<0.08,"Stereo duration "+ext)
		if stream:
			var pcm := stream.data
			var peak := 0
			for i in range(0,pcm.size(),64): peak=maxi(peak,absi(pcm.decode_s16(i)))
			check(peak>100,"Audible PCM "+ext)
		var job := files.preview_background_audio(files.video_uri(path))
		check(job>0 and files.control_audio_preview(job,true,0.0),"Preview "+ext)
		var until := Time.get_ticks_msec()+6000
		var state := {}
		while Time.get_ticks_msec()<until:
			state = JSON.parse_string(files.audio_preview_status())
			if state.get("state")!="loading": break
			await process_frame
		check(state.get("state")=="ready" and files.seek_audio_preview(job,0.4),"Preview seek "+ext)
		files.stop_audio_preview()
		check(not files.control_audio_preview(job,true,0),"Previous preview stopped "+ext)
	if items.size()>=2:
		check(audio.play_tracks(items,items[0]),"Start original queue")
		var until := Time.get_ticks_msec()+6000
		while Time.get_ticks_msec()<until and not audio.player.playing: await process_frame
		check(audio.player.playing and audio.duration()>1.4,"Imported track actually started")
		audio.toggle_pause()
		check(audio.paused and audio.seek(0.5),"Pause and seek")
		audio.toggle_pause()
		check(audio.select_track(items[1]),"Change music")
		until = Time.get_ticks_msec()+6000
		while Time.get_ticks_msec()<until and audio._loaded!=items[1]: await process_frame
		check(audio._loaded==items[1] and audio.player.playing,"Second track committed")
		audio.set_context(true,true)
		check(audio.blocked(),"Keep music suspended during video")
	var long_song := samples.path_join("long-test.flac")
	if FileAccess.file_exists(long_song):
		var track: AudioStream = catalog.load_audio(long_song)
		check(track and track.get_length()>720,"Over 128 MiB of decoded PCM")
		if track:
			var long_player := AudioStreamPlayer.new()
			root.add_child(long_player)
			long_player.volume_db = -60
			long_player.stream = track
			long_player.play(710)
			await create_timer(0.2).timeout
			check(long_player.playing and long_player.get_playback_position()>710,"Long music seeks beyond 11.6 minutes")
			long_player.stop()
			long_player.stream = null
			long_player.queue_free()
			track = null
	audio.queue_free()
	var bad := "user://test-invalid.flac"
	var f := FileAccess.open(bad,FileAccess.WRITE)
	f.store_string("not audio")
	f.close()
	check(not catalog.load_audio(bad),"Reject damaged file")
	importer.free()
	files.queue_free()
	# Let the dummy audio mixer release retiring playback objects.
	await create_timer(0.35).timeout
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
