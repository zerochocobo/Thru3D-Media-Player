extends SceneTree
## What the site adapters hand the decoder: playlists, a second file with the sound, no length.
var failed := false
var root_dir := ""
var http := TCPServer.new()
var worker := Thread.new()
var stopping := false

func _check(value: bool,reason: String) -> void:
	if not value:
		failed = true
		push_error("PCVR_WEB_STREAM "+reason)

func _serve() -> void:
	var peers := []
	while not stopping:
		while http.is_connection_available(): peers.append([http.take_connection(),""])
		for row in peers.duplicate():
			var peer: StreamPeerTCP = row[0]
			peer.poll()
			if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
				peers.erase(row)
				continue
			if peer.get_available_bytes()>0: row[1] += peer.get_utf8_string(peer.get_available_bytes())
			if not row[1].contains("\r\n\r\n"): continue
			var path: String = row[1].get_slice(" ",1)
			var bytes := FileAccess.get_file_as_bytes(root_dir.path_join(path))
			var from := 0
			var to := bytes.size()-1
			var ranged := false
			for line: String in row[1].split("\r\n"):
				if line.to_lower().begins_with("range: bytes="):
					ranged = true
					var span := line.substr(13).split("-")
					from = int(span[0])
					if not span[1].is_empty(): to = mini(to,int(span[1]))
			var head := "HTTP/1.1 "+("404 Not Found" if bytes.is_empty() else "206 Partial Content" if ranged else "200 OK")+"\r\nConnection: close\r\nAccept-Ranges: bytes\r\nContent-Length: %d\r\n"%maxi(0,to-from+1)
			if ranged: head += "Content-Range: bytes %d-%d/%d\r\n"%[from,to,bytes.size()]
			peer.put_data((head+"\r\n").to_utf8_buffer())
			if to>=from: peer.put_data(bytes.slice(from,to+1))
			peer.disconnect_from_host()
			peers.erase(row)
		OS.delay_msec(2)

func _initialize() -> void: _run.call_deferred()

func _play(label: String,video: String,extra: Dictionary,length: float,seek := 0.0) -> void:
	var base := "http://127.0.0.1:%d/"%http.get_local_port()
	var player := VideoStreamPlayer.new()
	player.volume_db = -80
	root.add_child(player)
	var stream := ClassDB.instantiate("VideoStreamFFmpeg") as VideoStream
	if not extra.audio.is_empty(): extra.audio = base+extra.audio
	stream.set_meta("pcvr_web",extra)
	# The network worker prepares a source; so does this.
	var opener := Thread.new()
	Engine.print_error_messages = length>=0 # the refusal is the expected answer
	opener.start(func(): return stream.prepare_source("",base+video,"",-1,stream.supports_gpu(),""))
	while opener.is_alive(): await process_frame
	var opened: bool = opener.wait_to_finish()
	Engine.print_error_messages = true
	if length<0:
		_check(not opened,label+" must not open")
		print("PCVR_WEB_STREAM_CASE ",label," refused=",opened)
		player.queue_free()
		return
	_check(opened,label+" opens")
	if not opened:
		player.queue_free()
		return
	player.stream = stream
	player.play()
	var texture := player.get_video_texture()
	_check(texture!=null,label+" texture")
	if texture==null: return
	preload("res://pcvr/video.gd").bind_output(texture)
	var deadline := Time.get_ticks_msec()+8000
	while float(texture.get_meta("pcvr_pts_ms",-1.0))<900 and Time.get_ticks_msec()<deadline: await process_frame
	_check(float(texture.get_meta("pcvr_pts_ms",-1.0))>=900,label+" plays")
	_check(absf(player.get_stream_length()-length)<0.6,label+" length %f"%player.get_stream_length())
	var sound := AudioEffectCapture.new()
	AudioServer.add_bus_effect(0,sound,0)
	player.volume_db = 0
	if seek>0:
		player.stream_position = seek
		var wanted := int(texture.get_meta("pcvr_request_id",-1))
		deadline = Time.get_ticks_msec()+6000
		while int(texture.get_meta("pcvr_seek_id"))!=wanted and Time.get_ticks_msec()<deadline: await process_frame
		_check(absf(float(texture.get_meta("pcvr_pts_ms"))-seek*1000)<200,label+" seek landed at %s"%texture.get_meta("pcvr_pts_ms"))
	else:
		await create_timer(0.3).timeout
	# The capture holds a tenth of a second, so listen several times.
	var heard := 0
	for window in 5:
		sound.clear_buffer()
		await create_timer(0.2).timeout
		var peak := 0.0
		for sample in sound.get_buffer(sound.get_frames_available()): peak = maxf(peak,absf(sample.x))
		if peak>0.01: heard += 1
	AudioServer.remove_bus_effect(0,0)
	_check(heard>=3,label+" has sound")
	print("PCVR_WEB_STREAM_CASE ",label," pts=",texture.get_meta("pcvr_pts_ms")," heard=",heard)
	player.stop()
	player.stream = null
	player.queue_free()
	await process_frame

func _run() -> void:
	root_dir = OS.get_cmdline_user_args()[0].get_base_dir().path_join("web-stream")
	if not DirAccess.dir_exists_absolute(root_dir):
		push_error("PCVR_WEB_STREAM fixtures missing")
		quit(2)
		return
	http.listen(0,"127.0.0.1")
	worker.start(_serve)
	await _play("progressive","both.mp4",{"playlist":false,"audio":"","audio_playlist":false},8,5)
	await _play("separate files","video.mp4",{"playlist":false,"audio":"audio.m4a","audio_playlist":false},8,5)
	await _play("playlist","both.m3u8",{"playlist":true,"audio":"","audio_playlist":false},8,5)
	for at in [5.0,1.0]: await _play("long parts to %d"%at,"long.m3u8",{"playlist":true,"audio":"","audio_playlist":false},8,at)
	await _play("separate playlists","video.m3u8",{"playlist":true,"audio":"audio.m3u8","audio_playlist":true},8,5)
	await _play("live","live.m3u8",{"playlist":true,"audio":"","audio_playlist":false},0)
	await _play("foreign","foreign.m3u8",{"playlist":true,"audio":"","audio_playlist":false},-1)
	stopping = true
	worker.wait_to_finish()
	if not failed: print("PCVR_WEB_STREAM_OK")
	quit(1 if failed else 0)
