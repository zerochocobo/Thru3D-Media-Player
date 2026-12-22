extends SceneTree
## Two local peers; no public signaling, no remote server and no microphone.
const Share := preload("res://scripts/co_watch/media_share.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Room := preload("res://scripts/co_watch/room.gd")
const People := preload("res://scripts/co_watch/people.gd")
const Voice := preload("res://pcvr/rooms.gd")
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failed := false
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void:
	run.call_deferred()

var peers := []
var candidate_count := 0
var destinations := [{},{}]
var pending := [[],[]]
var ready := [false,false]
func description(kind:String,data:String,index:int) -> void:
	var rc: int = peers[index].set_local_description(kind,data)
	var remote: int = peers[1-index].set_remote_description(kind,data)
	check(rc==OK and remote==OK,"Accepted "+kind)
	ready[index] = remote==OK
	if not ready[index]:
		pending[index].clear()
		return
	for item in pending[index]: candidate(item.media,item.index,item.data,index)
	pending[index].clear()

func candidate(media:String,index:int,data:String,side:int) -> void:
	# Both peers are on this machine. Test ICE over loopback only, independent
	# of Wi-Fi, VPN and virtual NIC selection. Use the real gathered UDP port.
	if not ready[side]:
		pending[side].append({"media":media,"index":index,"data":data})
		return
	var fields := data.split(" ",false)
	if fields.size()<8 or fields[2].to_lower()!="udp" or fields[7]!="host" or ":" in fields[4]: return
	if destinations[side].has(fields[5]): return
	destinations[side][fields[5]] = true
	fields[4] = "127.0.0.1"
	candidate_count += 1
	var rc: int = peers[1-side].add_ice_candidate(media,index," ".join(fields))
	if rc!=OK: push_error("ICE candidate rejected")

func run() -> void:
	check(Room.available(),"Original Debug room is offered")
	if failed:
		quit(1)
		return
	var app := Harness.new()
	app.settings_path = "user://pcvr-room-tests.cfg"
	root.add_child(app)
	current_scene = app
	var room: Node = app.co_watch
	check(room!=null and room.voice.muted() and room.voice.available(),"Room initialized with microphone off")
	var left := WebRTCPeerConnection.new()
	var right := WebRTCPeerConnection.new()
	check(left.initialize({})==OK and right.initialize({})==OK,"WebRTC native")
	peers = [left,right]
	for i in 2:
		peers[i].session_description_created.connect(description.bind(i))
		peers[i].ice_candidate_created.connect(candidate.bind(i))
	var a := left.create_data_channel("room",{"negotiated":true,"id":3})
	var b := right.create_data_channel("room",{"negotiated":true,"id":3})
	print("RTC offer ",left.create_offer())
	var deadline := Time.get_ticks_msec()+24000
	while Time.get_ticks_msec()<deadline and (a.get_ready_state()!=WebRTCDataChannel.STATE_OPEN or b.get_ready_state()!=WebRTCDataChannel.STATE_OPEN):
		left.poll()
		right.poll()
		a.poll()
		b.poll()
		await process_frame
	print("RTC states ",left.get_connection_state()," ",right.get_connection_state()," channels ",a.get_ready_state()," ",b.get_ready_state()," candidates ",candidate_count)
	check(a.get_ready_state()==WebRTCDataChannel.STATE_OPEN and b.get_ready_state()==WebRTCDataChannel.STATE_OPEN,"Local direct connection")
	if not failed:
		var pose := People.pack_pose(120,Transform3D(Basis.IDENTITY,Vector3(1,2,3)),null,null)
		a.put_packet(pose)
		deadline = Time.get_ticks_msec()+5000
		while not b.get_available_packet_count() and Time.get_ticks_msec()<deadline:
			left.poll()
			right.poll()
			b.poll()
			await process_frame
		var decoded := People.unpack_pose(b.get_packet())
		check(not decoded.is_empty() and decoded.head.origin.distance_to(Vector3(1,2,3))<0.01,"Pose round trip")
	var tx: RefCounted = room.voice.platform
	var rx := Voice.new()
	check(tx.co_watch_voice_start()=="ok" and rx.co_watch_voice_start()=="ok" and tx.pc_muted(),"No automatic recording")
	for style in 5:
		if failed: break
		tx.co_watch_voice_set(false,style,true)
		await create_timer(0.04).timeout
		var packet: PackedByteArray = tx.co_watch_voice_take()
		deadline = Time.get_ticks_msec()+4800
		while packet.is_empty() and Time.get_ticks_msec()<deadline:
			await process_frame
			packet = tx.co_watch_voice_take()
		check(packet.size()>2 and packet.decode_u16(0)==packet.size()-2,"Framed synthetic Opus "+str(style))
		if packet.size()<=2: continue
		a.put_packet(packet.slice(2))
		deadline = Time.get_ticks_msec()+3000
		while not b.get_available_packet_count() and Time.get_ticks_msec()<deadline:
			left.poll()
			right.poll()
			b.poll()
			await process_frame
		if not b.get_available_packet_count():
			check(false,"Voice transmission")
			continue
		rx.co_watch_voice_put(7,b.get_packet())
		var pcm := rx.co_watch_voice_pcm(7).to_float32_array()
		var peak := 0.0
		for sample in pcm: peak = maxf(peak,absf(sample))
		check(pcm.size()==960 and peak>0.00001 and peak<=1.5,"Decoded 48 kHz voice "+str(style))
	tx.co_watch_voice_set(true,0,false)
	check(tx.co_watch_voice_take().is_empty(),"Mute clears queued bytes")
	tx.co_watch_voice_stop()
	rx.co_watch_voice_stop()
	# A guest must never treat a host-provided URL as the local room proxy.
	room.room._showing({"kind":"video","id":"x","url":"http://127.0.0.1:8123/private"})
	check(room.room.showing.is_empty(),"Rejected foreign URL")
	check(not app.video.open_room_stream("https://invalid.test",{"stream":1},0),"Restrict guest decoder")
	check(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://co_watch")),"No extra room directory")
	if not failed:
		var movie := OS.get_cmdline_user_args()[0]
		var server := Share.Server.new()
		server.streams[42] = movie
		server.set_channels([a])
		var client := Share.Client.new()
		client.set_channels([b])
		var proxy := Share.Proxy.new(client)
		proxy.sizes[42] = FileAccess.get_size(movie)
		room.room.media_proxy = proxy
		var uri := proxy.url(42,"Video.mp4")
		check(app.video.open_room_stream(uri,{"name":"Video.mp4","stream":42},0,true,app),"Guest accepts room proxy")
		var source: String = app.video.room_pending
		deadline = Time.get_ticks_msec()+24000
		while Time.get_ticks_msec()<deadline and not app.video._has_desktop_video():
			left.poll()
			right.poll()
			a.poll()
			b.poll()
			server.poll()
			client.poll()
			proxy.poll()
			await process_frame
		check(server.sent>0 and app.video._has_desktop_video() and app.video.local_uri==source,"Room proxy delivers a real video frame")
		check(not Privacy.record_allowed(source) and not Privacy.persist_allowed(source) and not Privacy.cache_allowed(source),"No guest history or settings")
		check(Voice.local_movie(app,room.share)[0].is_empty(),"Guest cannot reshare")
		app.video.close_video()
		room.room.media_proxy = null
		proxy.close()
		check(server._handles.has(42),"File held during streaming")
		room.room._media_servers[42] = server
		server.streams = room.room.media_streams
		room.room.show_media({"kind":"video"},{43:movie})
		check(server._handles.is_empty() and server._file(42)==null,"Release invalidated host handles")
		check(server._file(43)!=null,"New source open")
		room.room.show_media({},{})
		check(server._handles.is_empty(),"No host handle after stopping")
		room.room._media_servers.erase(42)
		server.close()
	a.close()
	b.close()
	left.close()
	right.close()
	peers.clear()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
