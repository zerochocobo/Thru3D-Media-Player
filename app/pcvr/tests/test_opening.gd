extends SceneTree
# Where a film can come from and what the player says when it does not open: servers that send it on
# to another address, servers without ranges or without a size, refusals, broken and unfinished files.
const Failure := preload("res://pcvr/open_failure.gd")
var checks := 0
var failures := 0
var front := TCPServer.new()
var store := TCPServer.new() # another origin
var running := true
var film: PackedByteArray
var matroska: PackedByteArray
var asked := [] # what the second origin was sent
var expired := false
var crowded := 0
var waits := 0
var cuts := 0
var cut_since := 0
const SAID := "文件暂时无法访问"
var guard := Mutex.new()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_OPENING "+label)

func _initialize() -> void: run.call_deferred()

func serve() -> void:
	var peers := []
	while running:
		for server in [front,store]:
			while server.is_connection_available(): peers.append([server.take_connection(),"",server==store])
		for row in peers.duplicate():
			var peer: StreamPeerTCP = row[0]
			peer.poll()
			if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
				peers.erase(row)
				continue
			if peer.get_available_bytes()>0: row[1] += peer.get_utf8_string(peer.get_available_bytes())
			if not row[1].contains("\r\n\r\n"): continue
			_answer(peer,row[1],row[2])
			peer.disconnect_from_host()
			peers.erase(row)
		OS.delay_msec(2)

func _answer(peer: StreamPeerTCP,request: String,second: bool) -> void:
	var path := request.get_slice(" ",1)
	var from := 0
	for line in request.split("\r\n"):
		if line.to_lower().begins_with("range: bytes="): from = int(line.substr(13))
	var bytes := matroska if path.ends_with("mkv") else film
	var head := ""
	if second:
		guard.lock()
		asked.append(request)
		var old := expired
		guard.unlock()
		if old: head = "HTTP/1.1 403 Forbidden\r\n"
	match path.get_slice("/",1) if head.is_empty() else "":
		"":
			pass
		"range","key": head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\n"%[from,bytes.size()-1,bytes.size()]
		"whole","open":
			head = "HTTP/1.1 200 OK\r\n"
			from = 0
		"hop":
			guard.lock()
			expired = false
			guard.unlock()
			head = "HTTP/1.1 302 Found\r\nLocation: http://localhost:%d/key/film.mp4?t=%d\r\n"%[store.get_local_port(),Time.get_ticks_usec()]
		"near": head = "HTTP/1.1 307 Temporary Redirect\r\nLocation: /range/film.mp4\r\n"
		"loop": head = "HTTP/1.1 302 Found\r\nLocation: /loop\r\n"
		"denied": head = "HTTP/1.1 403 Forbidden\r\n"
		"full","freed":
			head = "HTTP/1.1 403 Forbidden\r\nX-Thru3D-Upstream-Reason: cdn_connections_limited\r\n"
			crowded += 1
			if path.get_slice("/",1)=="freed" and crowded>3: head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\n"%[from,bytes.size()-1,bytes.size()]
		"busy": head = "HTTP/1.1 503 Service Unavailable\r\n"
		"making","taken": # Busy the first time, or every time.
			waits += 1
			if waits==1 or path.begins_with("/taken"): head = "HTTP/1.1 409 Conflict\r\nRetry-After: 1\r\n"
			else: head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\n"%[from,bytes.size()-1,bytes.size()]
		"silent","tardy": # The film's size, and then none of it: every time, or for a while.
			guard.lock()
			if cuts==0: cut_since = Time.get_ticks_msec()
			cuts += 1
			var gone := path.begins_with("/silent") or Time.get_ticks_msec()-cut_since<2500
			guard.unlock()
			head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\n"%[from,bytes.size()-1,bytes.size()]
			if gone:
				peer.put_data((head+"Content-Length: %d\r\nConnection: close\r\n\r\n"%(bytes.size()-from)).to_utf8_buffer())
				return
		"packed","unwritten","short":
			bytes = {"packed":Marshalls.base64_to_raw("N3q8ryccAAQ=")+film.slice(0,90000),"unwritten":filled(90000,255),"short":filled(20000,255)}[path.get_slice("/",1)]
			head = "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\n"%[from,bytes.size()-1,bytes.size()]
		"told": head = "HTTP/1.1 502 Bad Gateway\r\nX-Thru3D-Read-Step: link\r\nX-Thru3D-Read-Error: provider\r\nX-Thru3D-Provider-Code: 990043\r\nX-Thru3D-Provider-Message: %s\r\n"%SAID.uri_encode()
		"nowhere": head = "HTTP/1.1 502 Bad Gateway\r\nX-Thru3D-Read-Step: link\r\nX-Thru3D-Read-Error: no_url\r\n"
		"refused","expired": head = "HTTP/1.1 502 Bad Gateway\r\nX-Thru3D-Read-Step: link\r\nX-Thru3D-Read-Error: provider\r\nX-Thru3D-Provider-Code: %s\r\n"%("990043" if path.begins_with("/refused") else "990001")
		"page":
			head = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
			bytes = "<html>Sign in</html>".to_utf8_buffer()
			from = 0
		_: head = "HTTP/1.1 404 Not Found\r\n"
	var code := int(head.get_slice(" ",1))
	if code>=300: bytes = PackedByteArray()
	var body := bytes.slice(from)
	if path.get_slice("/",1)!="open": head += "Content-Length: %d\r\n"%body.size()
	peer.put_data((head+"Connection: close\r\n\r\n").to_utf8_buffer())
	peer.put_data(body)

static func filled(size: int,value: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(size)
	bytes.fill(value)
	return bytes

func opened(url: String,headers := "",path := "") -> Array:
	var stream = ClassDB.instantiate("VideoStreamFFmpeg")
	var ok: bool = stream.prepare_source(path,url,headers,-1,false,"")
	return [ok,stream,stream.get_open_failure()]

func why(url: String,source := "server") -> String: return Failure.report(opened(url)[2],source).reason

func plays(stream: VideoStream,label: String,place := 0.6) -> void:
	var player := VideoStreamPlayer.new()
	player.volume_db = -80
	root.add_child(player)
	player.stream = stream
	player.play()
	var texture := player.get_video_texture()
	preload("res://pcvr/video.gd").bind_output(texture)
	for at in [place,0.1]:
		player.stream_position = at
		var end := Time.get_ticks_msec()+6000
		while Time.get_ticks_msec()<end and (int(texture.get_meta("pcvr_seek_id",-1))!=int(texture.get_meta("pcvr_request_id",-2)) or not texture.has_meta("pcvr_pts_ms")): await process_frame
		check(absf(float(texture.get_meta("pcvr_pts_ms",-9999.0))-at*1000)<140,"%s at %.1f: %s"%[label,at,texture.get_meta("pcvr_pts_ms",null)])
	player.stop()
	player.stream = null
	player.queue_free()
	await process_frame

## Nothing after the first seconds can be decoded, by the graphics card or the processor.
func damaged(source: String,path: String) -> void:
	DirAccess.copy_absolute(source,path)
	var size := FileAccess.get_size(path)
	var file := FileAccess.open(path,FileAccess.READ_WRITE)
	var noise := PackedByteArray()
	noise.resize(1<<20)
	noise.fill(0x5a)
	file.seek(size/5)
	while file.get_position()<size*49/50: file.store_buffer(noise.slice(0,mini(noise.size(),size*49/50-file.get_position())))
	file.close()
	var stream = ClassDB.instantiate("VideoStreamFFmpeg")
	check(stream.prepare_source(path,"","",-1,true,""),"A damaged film opens")
	var player := VideoStreamPlayer.new()
	player.volume_db = -80
	root.add_child(player)
	player.stream = stream
	player.play()
	var texture := player.get_video_texture()
	preload("res://pcvr/video.gd").bind_output(texture)
	await create_timer(0.5).timeout
	check(not texture.get_meta("pcvr_undecodable",false),"Its beginning plays")
	player.stream_position = player.get_stream_length()*0.25
	var end := Time.get_ticks_msec()+20000
	while Time.get_ticks_msec()<end and not texture.get_meta("pcvr_undecodable",false): await process_frame
	check(texture.get_meta("pcvr_undecodable",false),"Says that it cannot be decoded")
	print("PCVR_OPENING undecodable after ms=",20000-end+Time.get_ticks_msec())
	player.stream_position = 0.2
	end = Time.get_ticks_msec()+8000
	while Time.get_ticks_msec()<end and int(texture.get_meta("pcvr_seek_id",-1))!=int(texture.get_meta("pcvr_request_id",-2)): await process_frame
	check(absf(float(texture.get_meta("pcvr_pts_ms",-9999.0))-200)<140 and not texture.get_meta("pcvr_undecodable",true),"The good part still plays pts=%s broken=%s"%[texture.get_meta("pcvr_pts_ms",null),texture.get_meta("pcvr_undecodable",null)])
	player.stop()
	player.stream = null
	player.queue_free()
	await process_frame

func run() -> void:
	var sample: String = OS.get_cmdline_user_args()[0]
	film = FileAccess.get_file_as_bytes(sample.get_base_dir().path_join("synthetic-audio.mp4"))
	matroska = FileAccess.get_file_as_bytes(sample.get_base_dir().path_join("synthetic-audio.mkv"))
	front.listen(0,"127.0.0.1")
	store.listen(0,"127.0.0.1")
	var worker := Thread.new()
	worker.start(serve)
	var base := "http://127.0.0.1:%d/"%front.get_local_port()

	var row := opened(base+"range/film.mp4")
	check(row[0] and row[2].is_empty(),"Ranges")
	await plays(row[1],"ranges")
	row = opened(base+"whole/film.mp4")
	check(row[0],"A server without ranges")
	await plays(row[1],"no ranges")
	row = opened(base+"open/film.mkv")
	check(row[0],"A server without a size")
	await plays(row[1],"no size")

	# The usual "302 direct link" set-up: the sign-in stays with the media server.
	row = opened(base+"hop/film.mp4","Authorization: secret\r\nUser-Agent: Test/1\r\n")
	check(row[0],"Sent on to another address")
	guard.lock()
	var told: String = asked[0] if asked.size() else ""
	guard.unlock()
	check(not told.contains("secret") and told.contains("User-Agent: Test/1") and told.contains("?t="),"The sign-in stays behind "+told)
	guard.lock()
	expired = true
	guard.unlock()
	await plays(row[1],"after the link expired")
	row = opened(base+"near/film.mp4","Authorization: secret\r\n")
	check(row[0],"Sent on within the server")
	row = []

	check(why(base+"loop")=="redirect_failed","Endless redirects "+why(base+"loop"))
	check(why(base+"denied/film.mp4")=="access_denied","Denied")
	check(why(base+"nothing.mp4")=="not_found","Missing")
	check(Failure.report({"kind":"source","status":429},"server").reason=="server_rate_limited" and Failure.report({"kind":"source","status":429},"cloud").reason=="download_limited","Too many questions")
	var disc: Object = ClassDB.instantiate("VideoStreamFFmpeg")
	disc.set_meta("pcvr_stereo",4)
	check(not disc.prepare_source("",base+"range/film.mp4","",0,true,""),"Not every image is a Blu-ray")
	var unread: Dictionary = disc.get_open_failure()
	check(Failure.unread_disc(unread,4) and not Failure.unread_disc(unread,0),"And the reader says so "+str(unread))
	disc = ClassDB.instantiate("VideoStreamFFmpeg")
	disc.set_meta("pcvr_stereo",4)
	disc.prepare_source("",base+"busy/film.mp4","",0,true,"")
	check(not Failure.unread_disc(disc.get_open_failure(),4),"A server's refusal stays one "+str(disc.get_open_failure()))
	var client: Object = ClassDB.instantiate("PcvrStorage")
	var small: Array = []
	for limit in [1000,16777216]:
		var reading := Thread.new()
		reading.start(func(): return client.request(base+"whole/film.mp4","","GET","","",limit))
		while reading.is_alive(): await process_frame
		small.append(reading.wait_to_finish())
	check(small[0].get("too_large",false) and not small[0].has("body") and small[1].get("body",PackedByteArray()).size()==film.size(),"A file beyond the limit is told apart from one that is missing")
	check(why(base+"busy/film.mp4")=="server_busy" and why(base+"busy/film.mp4","cloud")=="http_error","Busy server, not a busy drive")
	crowded = 0
	var told_full := Time.get_ticks_msec()
	check(why(base+"full/film.mp4","cloud")=="connections_limited","Too many connections")
	var refused := Failure.report(opened(base+"refused/film.mp4")[2],"cloud")
	check(refused.reason=="cloud_refused" and Failure.message(refused).contains("990043"),"The drive's own number "+str(refused)+" "+Failure.message(refused))
	check(why(base+"expired/film.mp4","cloud")=="login_required","A sign-in the drive no longer takes")
	told_full = Time.get_ticks_msec()-told_full
	check(told_full>12000 and told_full<20000 and crowded<14,"Asked again for a while, not for ever and not all the time: %d ms, %d times"%[told_full,crowded])
	check(why(base+"nowhere/film.mp4","cloud")=="cloud_no_address","A drive that left the address out")
	var net: Node = preload("res://pcvr/network.gd").new()
	root.add_child(net)
	for again in ["making","taken"]:
		waits = 0
		net._cast_token += 1
		net._cast_address = base+again+"/film.mp4"
		var got := []
		var began := Time.get_ticks_msec()
		check(net.prepare("pcvr-cast://%d"%net._cast_token,-1,func(stream): got.append(stream))!=0,"Cast film asked for")
		while got.is_empty() and Time.get_ticks_msec()-began<15000: await process_frame
		var took := Time.get_ticks_msec()-began
		check(got.size()==1 and (got[0]!=null)==(again=="making") and took>=1900,"A server making room is asked once more: %s %s %d ms, %d requests"%[again,got,took,waits])
	# A server that hangs up without a word is asked twice more. What it sends instead of a film is named.
	for way in ["tardy","silent"]:
		cuts = 0
		net._cast_token += 1
		net._cast_address = base+way+"/film.mp4"
		var got := []
		var began := Time.get_ticks_msec()
		check(net.prepare("pcvr-cast://%d"%net._cast_token,-1,func(stream): got.append(stream))!=0,"Silent film asked for")
		while got.is_empty() and Time.get_ticks_msec()-began<20000: await process_frame
		var took := Time.get_ticks_msec()-began
		check(got.size()==1 and (got[0]!=null)==(way=="tardy") and took>=2900 and took<9000,"Asked again after a silent close: %s %s %d ms, %d requests %s"%[way,got,took,cuts,net.open_facts])
		if way=="silent": check(Failure.report(net.open_facts,"dlna").reason=="source_cut" and Failure.report(net.open_facts,"cloud").reason!="source_cut","Named "+str(net.open_facts))
	for way in {"packed":"archive_file","unwritten":"media_blank","short":"unknown_format"}:
		net._cast_token += 1
		net._cast_address = base+way+"/film.mp4"
		var got := []
		check(net.prepare("pcvr-cast://%d"%net._cast_token,-1,func(stream): got.append(stream))!=0,"Asked for "+way)
		var end := Time.get_ticks_msec()+15000
		while got.is_empty() and Time.get_ticks_msec()<end: await process_frame
		check(got==[null] and Failure.report(net.open_facts,"dlna").reason=={"packed":"archive_file","unwritten":"media_blank","short":"unknown_format"}[way],"%s over the network: %s"%[way,net.open_facts])
	net.queue_free()
	var declined := Failure.report(opened(base+"told/film.mp4")[2],"cloud")
	check(declined.reason=="cloud_refused" and declined.get("cloud",{})=={"provider_code":"990043","provider_message":SAID} and SAID in Failure.message(declined) and "990043" in Failure.message(declined),"The drive's own words "+str(declined)+" "+Failure.message(declined))
	check(Failure.words("a%3Cb%3E").is_empty() and Failure.words("x".repeat(81)).is_empty() and Failure.words("a%0Ab").is_empty() and Failure.words("one+two")=="one two","Only plain words")
	crowded = 0
	row = opened(base+"freed/film.mp4")
	check(row[0] and crowded>3,"A drive that let go of the last films")
	row = []
	check(why(base+"page/film.mp4")=="not_media","A sign-in page")
	check(why("http://127.0.0.1:1/film.mp4")=="connection_failed","Nobody listens "+str(opened("http://127.0.0.1:1/film.mp4")[2]))
	check(why("http://nobody.invalid/film.mp4")=="host_not_found","No such host "+str(opened("http://nobody.invalid/film.mp4")[2]))

	# Files.
	var folder := ProjectSettings.globalize_path("user://opening-%d"%OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	for piece in {"cut.mp4":film.slice(0,film.size()*2/3),"noise.mp4":Crypto.new().generate_random_bytes(20000),"empty.mkv":PackedByteArray()}:
		var bytes: PackedByteArray = {"cut.mp4":film.slice(0,film.size()*2/3),"noise.mp4":Crypto.new().generate_random_bytes(20000),"empty.mkv":PackedByteArray()}[piece]
		FileAccess.open(folder.path_join(piece),FileAccess.WRITE).store_buffer(bytes)
	var zeros := PackedByteArray()
	zeros.resize(200000)
	FileAccess.open(folder.path_join("zeros.mp4"),FileAccess.WRITE).store_buffer(zeros)
	FileAccess.open(folder.path_join("ff.mp4"),FileAccess.WRITE).store_buffer(filled(200000,255))
	FileAccess.open(folder.path_join("packed.mp4"),FileAccess.WRITE).store_buffer(Marshalls.base64_to_raw("UmFyIRoHAQA=")+Crypto.new().generate_random_bytes(60000))
	# Files named as disc images.
	var image := func(bytes: PackedByteArray) -> String:
		var path := folder.path_join("image.iso")
		FileAccess.open(path,FileAccess.WRITE).store_buffer(bytes)
		return Failure.disc_contents(Failure.pieces(FileAccess.open(path,FileAccess.READ)))
	var marked := filled(60000,0)
	for at in 5: marked[32769+at] = "BEA01".unicode_at(at)
	check(image.call(film+filled(60000,1))=="film" and image.call(filled(60000,0))=="media_blank" and image.call(filled(60000,7))=="not_a_disc"
		and image.call(marked)=="" and image.call(filled(40000,7))=="","What a file named .iso holds")
	check(Failure.disc_contents(Failure.pieces(null))=="","None that cannot be read")
	var opener := preload("res://pcvr/film_opener.gd").new()
	var results := {}
	for piece in ["cut.mp4","noise.mp4","zeros.mp4","ff.mp4","packed.mp4","empty.mkv","none.mp4"]:
		var done := [false]
		opener.open(folder.path_join(piece),ClassDB.instantiate("VideoStreamFFmpeg"),-1,func(stream): done[0] = true; results[piece] = "opened" if stream else Failure.report(opener.facts,"file").reason)
		while not done[0]: await process_frame
	opener.open(sample.get_base_dir().path_join("synthetic-audio-only.wav"),ClassDB.instantiate("VideoStreamFFmpeg"),-1,func(stream): results.sound = "opened" if stream else Failure.report(opener.facts,"file").reason)
	while not results.has("sound"): await process_frame
	print("PCVR_OPENING files ",results)
	check(results["noise.mp4"]=="unknown_format" and results["none.mp4"]=="not_found" and results.sound=="nothing_to_play","Files that are no film")
	check(results["ff.mp4"]=="media_blank" and results["packed.mp4"]=="archive_file","Space never written, and an archive")
	check(results["zeros.mp4"]=="media_blank","A copy that kept the size and not the data")
	var index_first: bool = film.slice(0,2000).get_string_from_ascii().contains("moov") # a cut copy may still play its first part
	check(results["cut.mp4"] in (["opened","media_incomplete"] if index_first else ["media_incomplete"]),"A file that was not copied to the end")
	# A file this account may not read, as a share gives it.
	var kept := ProjectSettings.globalize_path(folder).path_join("kept.mp4")
	FileAccess.open(kept,FileAccess.WRITE).store_buffer(film)
	var me := OS.get_environment("USERNAME")
	OS.execute("icacls",[kept.replace("/","\\"),"/deny",me+":(R)"])
	var barred := [{}]
	opener.open(kept,ClassDB.instantiate("VideoStreamFFmpeg"),-1,func(stream): barred[0] = {"opened":true} if stream else opener.facts)
	while barred[0].is_empty(): await process_frame
	OS.execute("icacls",[kept.replace("/","\\"),"/remove:d",me])
	DirAccess.remove_absolute(kept)
	check(Failure.report(barred[0],"smb").reason=="smb_file_denied" and Failure.report(barred[0],"file").reason=="access_denied","Kept from this account "+str(barred[0]))
	# Only the last request counts, and closing waits for what is still being read.
	var shown := []
	opener.open(sample,ClassDB.instantiate("VideoStreamFFmpeg"),-1,func(_s): shown.append(1))
	opener.open(sample,ClassDB.instantiate("VideoStreamFFmpeg"),-1,func(_s): shown.append(2))
	var end := Time.get_ticks_msec()+8000
	while shown.is_empty() and Time.get_ticks_msec()<end: await process_frame
	await create_timer(0.3).timeout
	check(shown==[2],"The latest film wins "+str(shown))
	opener.open(sample,ClassDB.instantiate("VideoStreamFFmpeg"),-1,func(_s): shown.append(3))
	opener.close()
	await process_frame
	check(shown==[2],"Closed")
	await damaged(sample.get_base_dir().path_join("pcvr-speech.mp4"),folder.path_join("damaged.mp4"))
	for piece in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(piece))
	DirAccess.remove_absolute(folder)
	running = false
	worker.wait_to_finish()
	print("PCVR_OPENING checks=%d failures=%d"%[checks,failures])
	quit(1 if failures else 0)
