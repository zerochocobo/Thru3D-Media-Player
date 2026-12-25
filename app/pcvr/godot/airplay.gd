extends Node
## One service, one decoder and one playback owner per mirror. Never use the movie's
## network proxy, expose the sender's URI or spool frames to a temporary file.
const Host := preload("res://pcvr/services.gd")
const ERROR := {"state":"failed","receiver_error":"AirPlay receiver unavailable"}
var _worker: Thread
var _lock := Mutex.new()
var _generation := 0
var _wanted := false
var _password := false
var identity := ""
var _foreground := true
var _pending := {}
var _pid := 0
var _restart := false
var _heartbeat := 0
var _snapshot := {}
var _frames := 0
var _pip: VideoStreamPlayer
var _muted := false
var _resuming := false
var epoch := 0
var player := false
var stream: VideoStream
var texture: Texture2D

func mirror_shader() -> Shader:
	var source := preload("res://shaders/airplay_mirror.gdshader")
	var shader := Shader.new()
	shader.code = source.code.replace("samplerExternalOES","sampler2D").replace("1.0 - UV.y","UV.y")
	return shader

func enable(on: bool) -> void:
	_lock.lock()
	_generation += 1
	_pending = {}
	_wanted = on
	_restart = on
	_lock.unlock()
	_snapshot = {"state":"starting"} if on else {}
	_clear()

func airplay_receiver_require_password(value: bool) -> void:
	if _password==value: return
	_password = value
	if _wanted: enable(true)

func _detach() -> void:
	if is_instance_valid(_pip):
		_pip.stop()
		_pip.stream = null
		_pip.queue_free()
	_pip = null
	if stream: stream.silence()
	player = false

func _clear() -> void:
	_detach()
	epoch = 0
	texture = null
	stream = null
	_frames = 0

func focus(value: bool) -> void:
	if _foreground==value: return
	_lock.lock()
	_foreground = value
	_pending = {}
	_lock.unlock()
	if not value:
		_detach()
		_snapshot.erase("pin")
	_resuming = true

func _process(_delta: float) -> void:
	if _worker:
		if _worker.is_alive():
			_lock.lock()
			var stalled: bool = _heartbeat>0 and Time.get_ticks_msec()-_heartbeat>18000
			_lock.unlock()
			if stalled: _kill_stalled()
			return
		_worker.wait_to_finish()
		_worker = null
	if _wanted and _restart:
		_worker = Thread.new()
		_restart = false
		_heartbeat = Time.get_ticks_msec()
		if _worker.start(_run.bind(_generation,_password))!=OK:
			_worker = null
			_snapshot = ERROR.duplicate()

func _kill_stalled() -> void:
	_lock.lock()
	if _pid>0 and OS.is_process_running(_pid):
		preload("res://pcvr/children.gd").end(_pid)
		_heartbeat = 0
	_lock.unlock()

func _exit_tree() -> void:
	enable(false)
	if _worker:
		var due := Time.get_ticks_msec()+1200
		while _worker.is_alive() and Time.get_ticks_msec()<due: OS.delay_msec(5)
		if _worker.is_alive(): _kill_stalled()
		_worker.wait_to_finish()
		_worker = null

static func _decode(target: VideoStream, batch: Array) -> Dictionary:
	var picture := {}
	var audio := PackedFloat32Array()
	for item: Array in batch:
		var config := Marshalls.base64_to_raw(item[2]) if not str(item[2]).is_empty() else PackedByteArray()
		var result: Dictionary = target.decode_unit(int(item[0]),int(item[1]),config,Marshalls.base64_to_raw(item[3]))
		if result.has("rgba"): picture = result
		if result.has("pcm"): audio.append_array(result.pcm)
	return {"picture":picture,"audio":audio}

func _run(serial: int,password: bool) -> void:
	var host := Host.new()
	var current := 0
	var target: VideoStream
	var first := true
	var held := {}
	while true:
		_lock.lock()
		var changed := serial!=_generation
		var focused := _foreground
		_lock.unlock()
		if changed: break
		if not host._open():
			_publish(serial,focused,ERROR.duplicate())
			break
		_lock.lock()
		_pid = int(host.child.pid)
		_heartbeat = Time.get_ticks_msec()
		_lock.unlock()
		var data := host.send({"op":"air_start" if first else "air_poll","password":password,"foreground":focused,"identity":identity})
		first = false
		if data.get("state","")!="ready":
			_publish(serial,focused,ERROR.duplicate())
			break
		var id := int(data.get("active",0))
		if id!=current:
			target = ClassDB.instantiate("PcvrLiveStream") if id else null
			current = id
			held = {}
		data.active = (serial<<24)+id if id else 0
		if target:
			var batch := _decode(target,data.get("packets",[]))
			if focused:
				if batch.picture.is_empty(): batch.picture = held
				held = {}
				data.stream = target
				data.merge(batch)
			elif not batch.picture.is_empty():
				held = batch.picture
		data.erase("packets")
		_publish(serial,focused,data)
		OS.delay_msec((6 if focused else 32) if current else 65)
	if not host.child.is_empty(): host.send({"op":"air_stop"})
	_lock.lock()
	_pid = 0
	_lock.unlock()
	host.close()

func _publish(serial: int,visible_now: bool,data: Dictionary) -> void:
	_lock.lock()
	if serial==_generation and visible_now==_foreground:
		if data.has("stream") and _pending.get("stream")==data.stream:
			if data.picture.is_empty(): data.picture = _pending.picture
			var pcm: PackedFloat32Array = _pending.audio
			pcm.append_array(data.audio)
			data.audio = pcm.slice(pcm.size()-17640) if pcm.size()>17640 else pcm
		_pending = data
	_lock.unlock()

func airplay_receiver_poll() -> String:
	_lock.lock()
	var data := _pending
	_pending = {}
	_lock.unlock()
	if not data.is_empty():
		var next := int(data.get("active",0))
		if next!=epoch or data.get("stream")!=stream:
			_clear()
			epoch = next
			stream = data.get("stream")
		if stream:
			texture = stream.present(data.picture,data.audio)
			if not data.picture.is_empty() and texture: _frames += 1
		for key in ["stream","picture","audio","port"]: data.erase(key)
		_snapshot = data
		_resuming = false
	_snapshot.foreground = _foreground and not _resuming
	_snapshot.video_ready = texture!=null and _snapshot.foreground
	_snapshot.resumable = _snapshot.video_ready
	_snapshot.muted = _muted
	_snapshot.player_active = player
	_snapshot.frames = _frames
	if texture:
		_snapshot.width = texture.get_width()
		_snapshot.height = texture.get_height()
	return JSON.stringify(_snapshot)

func attach_window(token: int) -> Texture2D:
	if not _foreground or _resuming or token!=epoch or not texture or player: return null
	if not is_instance_valid(_pip):
		_pip = VideoStreamPlayer.new()
		_pip.bus = preload("res://pcvr/ears.gd").bus()
		_pip.visible = false
		_pip.expand = true
		add_child(_pip)
		_pip.stream = stream
		airplay_receiver_muted(_muted)
		_pip.play()
	return texture

func airplay_receiver_suspend(token: int) -> bool:
	if epoch==token: _detach()
	return true

func airplay_receiver_open_player(token: int) -> bool:
	if token<=0 or not _foreground or _resuming or token!=epoch or not texture: return false
	_detach()
	player = true
	return true

func airplay_receiver_muted(value: bool) -> void:
	_muted = value
	if is_instance_valid(_pip): _pip.volume_db = -80 if value else 0

func airplay_receiver_disconnect(token: int) -> void:
	if _wanted and token>0 and token==epoch: enable(true)
