extends Node
## Voices in a co-watch room. The headset's own side (CoWatchVoice.kt) reads the microphone in call
## mode, changes the voice if asked, and codes it as Opus; here the packets go out over the room's
## connection (which may take the relay), and what comes back is decoded there and played from
## each person's head. Open microphone by default, muted from the room page.

const Methods := preload("res://scripts/platform_methods.gd")
const PERMISSION := "android.permission.RECORD_AUDIO"
const STYLES: Array[String] = ["Own voice", "Deeper", "Brighter", "Robot", "Whisper"]
const MIX_RATE := 48000.0
## The most voice queued behind a head before older sound is dropped.
const MAX_QUEUED := 0.3
const SPEAKING := 0.02

signal changed

var app: Node
var room: Node
var platform: Object
## "", "permission" while the system asks, "denied", "unavailable" or "error".
var problem := ""
var running := false
## Debug: a sung tone instead of the microphone.
var tone := false
var _asked := false
var _players: Dictionary = {}
var _levels: Dictionary = {}
var _own_level := 0.0
var _status_due := 0.0
var _received: Dictionary = {}


func setup(owner: Node, given_room: Node) -> void:
	app = owner
	room = given_room
	if Engine.has_singleton("QuestPlayer"):
		platform = Engine.get_singleton("QuestPlayer")
	room.voice_received.connect(_received_packet)
	room.state_changed.connect(func(_state: int) -> void: _follow_room())
	room.people_changed.connect(_forget_gone)


func available() -> bool:
	return Methods.supports(platform, "co_watch_voice_start")


func muted() -> bool:
	return bool(app.settings.get_value("co_watch", "muted", false))


func style() -> int:
	return clampi(int(app.settings.get_value("co_watch", "voice", 0)), 0, STYLES.size() - 1)


func set_muted(value: bool) -> void:
	app.settings.set_value("co_watch", "muted", value)
	app.settings.save(app.settings_path)
	_apply()


func set_style(value: int) -> void:
	app.settings.set_value("co_watch", "voice", clampi(value, 0, STYLES.size() - 1))
	app.settings.save(app.settings_path)
	_apply()


## How loud each person sounds now, 0 to 1, by peer id; the viewer's own under 0.
func levels() -> Dictionary:
	var seen := _levels.duplicate()
	seen[0] = _own_level
	return seen


func speaking(peer: int) -> bool:
	return float(_levels.get(peer, 0.0)) > SPEAKING


func report() -> Dictionary:
	var native: Variant = JSON.parse_string(str(platform.call("co_watch_voice_status"))) if available() else null
	return {"running": running, "problem": problem, "muted": muted(), "style": style(), "tone": tone,
		"own": _own_level, "levels": _levels.duplicate(), "received": _received.duplicate(), "native": native}


func _follow_room() -> void:
	var open: bool = room.state == room.State.OPEN
	if open and not running:
		_start()
	elif not open and running:
		_stop()


func _start() -> void:
	if not available():
		problem = "unavailable"
		return
	_apply()
	var answer := str(platform.call("co_watch_voice_start"))
	if answer == "ok":
		running = true
		problem = ""
	elif answer == "permission":
		problem = "permission"
		if not _asked:
			_asked = true
			var tree := get_tree()
			if not tree.on_request_permissions_result.is_connected(_permission_result):
				tree.on_request_permissions_result.connect(_permission_result)
			if OS.request_permission(PERMISSION):
				_start.call_deferred()
		else:
			problem = "denied"
	else:
		problem = answer
	changed.emit()


func _permission_result(permission: String, granted: bool) -> void:
	if permission != PERMISSION:
		return
	if granted and room.state == room.State.OPEN and not running:
		_start()
	elif not granted:
		problem = "denied"
		changed.emit()


func _stop() -> void:
	if available():
		platform.call("co_watch_voice_stop")
	running = false
	_asked = false
	for peer: int in _players.keys():
		_drop(peer)
	_levels.clear()
	_received.clear()
	_own_level = 0.0
	changed.emit()


func _apply() -> void:
	if available():
		platform.call("co_watch_voice_set", muted(), style(), tone)


func _received_packet(peer: int, packet: PackedByteArray) -> void:
	if not running or not available():
		return
	_received[peer] = int(_received.get(peer, 0)) + 1
	platform.call("co_watch_voice_put", peer, packet)


func _forget_gone() -> void:
	for peer: int in _players.keys():
		if not room.people.has(peer):
			_drop(peer)


func _drop(peer: int) -> void:
	var player: Variant = _players.get(peer)
	if player is Dictionary and is_instance_valid(player.node):
		(player.node as Node).queue_free()
	_players.erase(peer)
	_levels.erase(peer)
	if available():
		platform.call("co_watch_voice_drop", peer)


func _process(delta: float) -> void:
	if not running:
		return
	var packets: PackedByteArray = platform.call("co_watch_voice_take")
	var at := 0
	while at + 2 <= packets.size():
		var size := packets[at] | (packets[at + 1] << 8)
		at += 2
		if size <= 0 or at + size > packets.size():
			break
		room.send_voice(packets.slice(at, at + size))
		at += size
	_status_due -= delta
	if _status_due <= 0.0:
		_status_due = 0.25
		var native: Variant = JSON.parse_string(str(platform.call("co_watch_voice_status")))
		if native is Dictionary:
			_own_level = float(native.get("level", 0.0))
			if not native.get("running", false) and running:
				running = false
				problem = str(native.get("problem", "error"))
				changed.emit()
	for peer: int in room.people:
		if peer == room.my_id():
			continue
		var pcm: PackedByteArray = platform.call("co_watch_voice_pcm", peer)
		if pcm.is_empty():
			_levels[peer] = maxf(0.0, float(_levels.get(peer, 0.0)) - delta)
			continue
		_play(peer, pcm.to_float32_array())


func _play(peer: int, samples: PackedFloat32Array) -> void:
	var player: Variant = _players.get(peer)
	if not player is Dictionary or not is_instance_valid(player.node):
		var head: Variant = app.co_watch.avatar_head(peer) if app.get("co_watch") != null else null
		if not head is Node3D:
			return
		var node := AudioStreamPlayer3D.new()
		node.name = "Voice"
		var stream := AudioStreamGenerator.new()
		stream.mix_rate = MIX_RATE
		stream.buffer_length = 0.5
		node.stream = stream
		node.unit_size = 3.0
		node.max_distance = 40.0
		node.volume_db = 2.0
		(head as Node3D).add_child(node)
		node.play()
		player = {"node": node, "playback": node.get_stream_playback()}
		_players[peer] = player
	var playback: AudioStreamGeneratorPlayback = player.playback
	var sum := 0.0
	var frames := PackedVector2Array()
	frames.resize(samples.size())
	for index in samples.size():
		var value := samples[index]
		sum += value * value
		frames[index] = Vector2(value, value)
	_levels[peer] = sqrt(sum / maxf(1.0, samples.size()))
	# Never more than MAX_QUEUED behind: what is late is dropped, the voice stays live.
	var queued := 0.5 * MIX_RATE - playback.get_frames_available()
	var room_left := int(MAX_QUEUED * MIX_RATE - queued)
	if room_left <= 0:
		return
	if frames.size() > room_left:
		frames = frames.slice(frames.size() - room_left)
	playback.push_buffer(frames)
