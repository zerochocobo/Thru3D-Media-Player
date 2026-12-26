extends RefCounted
## The parts of the player that the media library does not need. Compiling them took a third of the
## launch on a headset, so there they arrive after the first menu: a worker thread compiles the scripts
## of one part at a time and the main thread builds that part once they are in memory.
##
## Without [staged] (the PC, desktop previews, tests) [method add] builds a part on the spot, in the
## order main.gd names them. With it a part is missing for the first seconds: main.gd leaves a missing
## part alone wherever it only looks, and calls [method need] wherever the viewer asks for it.
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
## Frames left alone between two parts, so that building them never adds up to one long stop.
const REST_FRAMES := 12

var staged := false
var _parts := {}
var _order: Array[String] = []
var _wanted: Array[String] = []
var _scripts: Array[Resource] = []
var _requested: Array[String] = []
var _rest := 0
var _begun := 0

## [paths] are the scripts [make] loads. [now]: this part is on show from the first frame.
func add(id: String, paths: Array, make: Callable, now := false) -> void:
	_parts[id] = {"paths": paths, "make": make}
	_order.append(id)
	if not staged or now or id in _wanted: need(id)

## Builds [id] now if it is still missing, waiting for its scripts. One not named yet is built as it is.
func need(id: String) -> void:
	if not _parts.has(id):
		if staged and id not in _order and id not in _wanted: _wanted.append(id)
		return
	var part: Dictionary = _parts[id]
	_parts.erase(id)
	var started := Time.get_ticks_usec()
	for path in part.paths: _keep(path)
	var loaded := Time.get_ticks_usec()
	part.make.call()
	if staged:
		DiagnosticLog.record("late_part", {"part": id, "ms": Time.get_ticks_msec(),
			"waited_ms": (loaded - started) / 1000, "built_ms": (Time.get_ticks_usec() - loaded) / 1000})

## Everything still missing, at once: debug commands reach for any part, and drive headsets nobody wears.
func finish() -> void:
	for id in _order: need(id)

func waiting() -> bool:
	return not _parts.is_empty()

## Once a frame, from the first menu on.
func tick() -> void:
	if _parts.is_empty(): return
	if _begun == 0: _begun = Time.get_ticks_msec()
	if _rest > 0: _rest -= 1; return
	var id: String = ""
	for candidate in _order:
		if _parts.has(candidate): id = candidate; break
	for path in _parts[id].paths:
		if ResourceLoader.has_cached(path): continue
		if path not in _requested:
			if ResourceLoader.load_threaded_request(path) == OK: _requested.append(path); return
			continue # need() loads it here instead
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS: return
	need(id)
	_rest = REST_FRAMES
	if _parts.is_empty():
		DiagnosticLog.record("late_done", {"ms": Time.get_ticks_msec(), "took_ms": Time.get_ticks_msec() - _begun})

## A script stays compiled only while something holds it.
func _keep(path: String) -> void:
	var script: Resource
	if path in _requested:
		_requested.erase(path)
		script = ResourceLoader.load_threaded_get(path)
	else: script = load(path)
	if script and script not in _scripts: _scripts.append(script)
