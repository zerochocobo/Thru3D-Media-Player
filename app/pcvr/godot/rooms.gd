extends RefCounted
## Windows endpoints only. Signaling, approval, poses, room clock, direct
## transfer and spatial players stay in scripts/co_watch.
const Privacy := preload("res://scripts/media_privacy.gd")
var _send: Object
var _peers := {}
var _pcm := {}
var _fx := preload("res://pcvr/services.gd").new()
var _input := PackedByteArray()
var _running := false
var _muted := true
var _tone := false
var _style := 0
var _fx_bytes := 0
var _due := 0
var _count := 0
var _level := 0.0
var _problem := ""

static func local_movie(app: Node,share: Node) -> Array:
	var video: Node = app.video
	if not video or not video._has_desktop_video() or app.photo_active or video.cast_token or not video.history_enabled or app._pc_private_cast(): return [{},{}]
	var uri := str(video.local_uri)
	if not uri.begins_with("file://") or not Privacy.record_allowed(uri) or video.recent_files.suppressed.has(video.ModeMemory.key_for(uri)): return [{},{}]
	var path := str(video._local_path(uri))
	if video._dvd or path.get_extension().to_lower() in ["iso","ifo"]: return [{},{}]
	if path.length()<4 or path.substr(1,2)!=":/" or not FileAccess.file_exists(path): return [{},{}]
	var size := FileAccess.get_size(path)
	if size<=0: return [{},{}]
	var stream := int(share._stream_for(path))
	# Map to a room-local identifier, never disclose a host filesystem path.
	return [{"kind":"video","id":"video:"+str(stream),"stream":stream,"size":size,"name":"Video."+path.get_extension().left(8),
		"layout":video.stereo_layout(),"geometry":int(video.geometry),"fov":int(video.fisheye_fov)},{stream:path}]

func pc_muted() -> bool:
	return _muted

func co_watch_voice_start() -> String:
	if not OS.is_debug_build() or not ClassDB.class_exists("PcvrStorage"): return "unavailable"
	_running = true
	_muted = true
	_problem = ""
	return "ok"

func co_watch_voice_stop() -> void:
	_running = false
	_muted = true
	_send = null
	_tone = false
	_input.clear()
	_peers.clear()
	_pcm.clear()
	_level = 0
	_fx.close()

func co_watch_voice_set(mute: bool,style: int,tone: bool) -> void:
	if _style!=style or mute or _tone!=tone:
		_fx.close()
		_fx_bytes = 0
		_input.clear()
	_style = clampi(style,0,4)
	if _tone==tone and mute==_muted: return
	_send = null
	_input.clear()
	_level = 0
	_tone = tone
	_muted = true
	_problem = ""
	if not _running or mute: return
	var host = ClassDB.instantiate("PcvrStorage")
	if not tone and (not OS.has_feature("template") or not host.voice_open()):
		_problem = "denied"
		return
	_send = host
	_due = Time.get_ticks_msec()
	_muted = false

func co_watch_voice_take() -> PackedByteArray:
	var packets := PackedByteArray()
	if not _running or _muted or not _send: return packets
	if _tone:
		var now := Time.get_ticks_msec()
		if now<_due and not _fx_bytes: return packets
		if now>=_due:
			_due = now+20
			_input.resize(640)
			for i in 320: _input.encode_s16(2*i,int(6000*sin(i*TAU/40.0)))
	else:
		var captured: PackedByteArray = _send.voice_read()
		if captured.size()%2:
			co_watch_voice_set(true,_style,false)
			_problem = "error"
			return packets
		_input.append_array(captured)
		if _input.size()>6400: _input = _input.slice(_input.size()-6400)
	var bytes := mini(_input.size()-_input.size()%640,6400)
	var raw := PackedByteArray()
	if _fx_bytes:
		var result = _fx.poll()
		if result==null and Time.get_ticks_msec()-_fx.started<3000: return packets
		if result is Dictionary: raw = Marshalls.base64_to_raw(str(result.get("pcm","")))
		if raw.size()!=_fx_bytes:
			co_watch_voice_set(true,_style,false)
			_problem = "error"
			return packets
		_fx_bytes = 0
	if bytes:
		var next := _input.slice(0,bytes)
		_input = _input.slice(bytes)
		if _style:
			if not _fx.begin({"op":"voice_effect","style":_style,"pcm":Marshalls.raw_to_base64(next)}):
				co_watch_voice_set(true,_style,false)
				_problem = "error"
				return packets
			_fx_bytes = bytes
		else: raw = next
	bytes = raw.size()
	if not bytes: return packets
	var power := 0.0
	for i in range(0,bytes,2): power += pow(raw.decode_s16(i)/32768.0,2)
	_level = sqrt(power/(bytes*0.5))
	for start in range(0,bytes,640):
		var packet: PackedByteArray = _send.voice_opus(raw.slice(start,start+640),true)
		if packet.is_empty() or packet.size()>1500: continue
		packets.append(packet.size()&255)
		packets.append(packet.size()>>8)
		packets.append_array(packet)
		_count += 1
	return packets

func co_watch_voice_put(peer: int,packet: PackedByteArray) -> void:
	if not _running or peer<=0 or packet.is_empty() or packet.size()>1500: return
	if not _peers.has(peer):
		if _peers.size()>=16: return
		_peers[peer] = ClassDB.instantiate("PcvrStorage")
	var data: PackedByteArray = _peers[peer].voice_opus(packet,false)
	if data.is_empty(): return
	var buffer: PackedByteArray = _pcm.get(peer,PackedByteArray())
	buffer.append_array(data)
	_pcm[peer] = buffer if buffer.size()<=96000 else buffer.slice(buffer.size()-96000)

func co_watch_voice_pcm(peer: int) -> PackedByteArray:
	var buffer: PackedByteArray = _pcm.get(peer,PackedByteArray())
	_pcm.erase(peer)
	return buffer

func co_watch_voice_drop(peer: int) -> void:
	_peers.erase(peer)
	_pcm.erase(peer)

func co_watch_voice_status() -> String:
	return JSON.stringify({"running":_running,"muted":_muted,"level":_level,"style":_style,"tone":_tone,
		"sent":_count,"problem":_problem,"echo":false})
