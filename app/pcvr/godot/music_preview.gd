extends RefCounted
## Audio timing, fades, preview limit and focus stay in background_audio.gd.
const Library := preload("res://scripts/background_audio_catalog.gd")
const Uri := preload("res://scripts/media_uri.gd")
var player: AudioStreamPlayer
var generation := 0
var task: Thread
var _retired: Array[Thread] = []
var status := "off"
var intent := false
var volume := 0.0

static func _load(path: String) -> AudioStream:
	var size := FileAccess.get_size(path)
	if size<=0 or size>Library.MAX_BYTES: return null
	return Library.load_audio(path)

var _songs: RefCounted

func start(parent: Node,uri: String,songs: RefCounted = null,find := Callable()) -> int:
	stop()
	if _retired.size()>=2: return 0
	_songs = songs
	if songs and songs.remote(uri):
		_player(parent)
		status = "loading"
		var asked := generation
		if songs.bring("trial",uri,uri.get_file(),find,func(path: String): if asked==generation and not _begin(path): status = "failed"): return generation
		status = "failed"
		return 0
	if not uri.begins_with("file://"): return 0
	var path := Uri.decode_path(uri.trim_prefix("file://"))
	if path.begins_with("/") and path.substr(2,2)==":/": path = path.substr(1)
	if not path.is_absolute_path() or path.begins_with("//") or path.contains("://"): return 0
	if Library.extension(path) not in Library.EXTENSIONS: return 0
	_player(parent)
	return generation if _begin(path) else 0

func _player(parent: Node) -> void:
	if not is_instance_valid(player):
		player = AudioStreamPlayer.new()
		player.finished.connect(func(): status = "ended")
		parent.add_child(player)
	intent = false
	volume = 0.0

func _begin(path: String) -> bool:
	if path.is_empty(): return false
	status = "loading"
	task = Thread.new()
	if task.start(_load.bind(path))==OK: return true
	status = "failed"
	task = null
	return false

func control(id: int,play: bool,gain: float) -> bool:
	if id!=generation or not player or not is_finite(gain): return false
	intent = play
	volume = clampf(gain/100.0,0,1)
	player.volume_linear = volume
	player.stream_paused = not intent
	return true

func seek_to(id: int,value: float) -> bool:
	if id!=generation or status!="ready" or not is_finite(value): return false
	player.seek(clampf(value,0,player.stream.get_length()))
	return true

func snapshot() -> String:
	if task and not task.is_alive():
		player.stream = task.wait_to_finish()
		task = null
		status = "failed"
		if player.stream and player.stream.get_length()>0:
			player.volume_linear = volume
			player.play()
			player.stream_paused = not intent
			status = "ready"
	var state := {"generation":generation,"state":status}
	if player and player.stream:
		state.merge({"position":player.get_playback_position(),"duration":player.stream.get_length(),"seekable":true})
	return JSON.stringify(state)

func collect(finish := false) -> void:
	for worker in _retired.duplicate():
		if finish or not worker.is_alive():
			worker.wait_to_finish()
			_retired.erase(worker)

func stop() -> void:
	generation += 1
	if _songs: _songs.stop("trial")
	if task:
		_retired.append(task)
		task = null
	collect()
	if is_instance_valid(player):
		player.stop()
		player.stream = null
	status = "off"
