extends RefCounted
## Every helper program is started and ended here. Godot keeps a handle of each one it started until it is
## told to end it, also when it has long left by itself. A number Windows gave to another program meanwhile
## must never be ended, so only programs that are on this list are.
static var _mutex := Mutex.new()
static var _started := {}

static func start(program: String,args := PackedStringArray()) -> Dictionary:
	_mutex.lock() # one at a time: a program started in between would hold the other's pipes open
	var child := OS.execute_with_pipe(program,args,true)
	for pid in _started.keys():
		if not OS.is_process_running(pid):
			_started.erase(pid)
			OS.kill(pid) # only lets go of it
	if child.has("pid"): _started[int(child.pid)] = true
	_mutex.unlock()
	return child

static func end(pid: int) -> void:
	_mutex.lock()
	if _started.erase(pid): OS.kill(pid)
	_mutex.unlock()

static func count() -> int:
	_mutex.lock()
	var held := _started.size()
	_mutex.unlock()
	return held
