extends RefCounted
## Reads the headers of a local film and starts its decoder on a worker, so the picture never stops for it.
const OpenFailure := preload("res://pcvr/open_failure.gd")
const Recording := preload("res://pcvr/recording.gd")
var facts := {} # why the last film did not open
var _serial := 0
var _current := 0
var _threads := {}

func open(path: String, stream: Object, audio: int, done: Callable) -> int:
	_serial += 1
	_current = _serial
	var worker := Thread.new()
	_threads[_serial] = worker
	if worker.start(_work.bind(_serial,path,stream,audio,stream.supports_gpu(),done))!=OK:
		_threads.erase(_serial)
		return 0
	return _serial

func _work(id: int, path: String, stream: Object, audio: int, gpu: bool, done: Callable) -> void:
	var why := {}
	if not (stream.prepare_source("",path,"",audio,gpu,"") if path.begins_with("pcvr-feed://") else Recording.open_file(stream,path,audio,gpu)):
		why = Recording.failure(stream)
		if why.get("kind")=="format": why.incomplete = OpenFailure.incomplete(path)
		if why.get("kind") in ["format","tracks"]: OpenFailure.look(why,OpenFailure.pieces(FileAccess.open(path,FileAccess.READ)))
		stream = null
	_ready.call_deferred(id,stream,why,done)

func _ready(id: int, stream: Object, why: Dictionary, done: Callable) -> void:
	if not _threads.has(id): return
	_threads[id].wait_to_finish()
	_threads.erase(id)
	if id!=_current: return
	_current = 0
	facts = why
	done.call(stream)

func cancel(id: int) -> void:
	if id==_current: _current = 0

func close() -> void:
	_current = 0
	for worker in _threads.values(): worker.wait_to_finish()
	_threads.clear()
