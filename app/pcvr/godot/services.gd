extends RefCounted
## Synchronous requests belong on the calling worker for any network I/O.
## Each session has its own anonymous pipes, separate from protected favorites.
const LIMIT := 48 * 1024 * 1024
var child := {}
var thread: Thread
var started := 0
var patience := 60000
# Immutable while the player runs. Saving a new policy only changes next launch.
static var active_policy := ""

static func route(url: String,scope := "playback") -> String:
	if active_policy.is_empty() or scope not in ["browser","playback"] or not (url.to_lower().begins_with("http://") or url.to_lower().begins_with("https://")): return ""
	var answer: Dictionary = new().send({"op":"proxy_for","scope":scope,"url":url})
	# Fail closed if a configured proxy cannot be resolved.
	return str(answer.get("url","http://127.0.0.1:0")).trim_prefix("http://")

static func program() -> String:
	return preload("res://pcvr/inference.gd").program().get_base_dir().path_join("Thru3D-Services.exe")

# Blocked pipe reads must have a deadline independent of the caller.
class PipeDeadline:
	var task := Thread.new()
	var state := {"mutex":Mutex.new(),"wake":Semaphore.new(),"due":0,"pid":0,"closed":false,"waiting":false}

	static func monitor(shared: Dictionary) -> void:
		while true:
			shared.mutex.lock()
			if shared.closed:
				shared.mutex.unlock()
				return
			var due: int = shared.due
			if due and Time.get_ticks_msec()>=due:
				if OS.is_process_running(shared.pid): preload("res://pcvr/children.gd").end(shared.pid)
				shared.due = 0
			shared.waiting = due==0
			shared.mutex.unlock()
			if due: OS.delay_msec(25)
			else: shared.wake.wait()

	func arm(pid: int,timeout: int) -> bool:
		if not task.is_started() and task.start(PipeDeadline.monitor.bind(state),Thread.PRIORITY_LOW)!=OK: return false
		state.mutex.lock()
		state.pid = pid
		state.due = Time.get_ticks_msec()+timeout
		if state.waiting:
			state.waiting = false
			state.wake.post()
		state.mutex.unlock()
		return true

	func disarm() -> void:
		state.mutex.lock()
		state.due = 0
		state.mutex.unlock()

	func _notification(what: int) -> void:
		if what!=NOTIFICATION_PREDELETE or not task.is_started(): return
		state.mutex.lock()
		state.closed = true
		state.mutex.unlock()
		state.wake.post()
		task.wait_to_finish()

var _deadline: PipeDeadline

func _bounded(packet: Dictionary) -> Dictionary:
	if not _deadline: _deadline = PipeDeadline.new()
	var timeout := 5000 if packet.get("op") in ["status","foreground","publish"] else patience
	if not _deadline.arm(child.pid,timeout): return {}
	var result := _exchange(child.stdio,packet)
	_deadline.disarm()
	return result

func running() -> bool: return not child.is_empty() and OS.is_process_running(child.pid)

## From another thread than the one that waits for an answer, or is about to ask: it gets none.
var aborted := false
func abort() -> void:
	aborted = true
	if running(): preload("res://pcvr/children.gd").end(child.pid)

func close() -> void:
	_deadline = null
	if thread:
		if thread.is_alive() and OS.is_process_running(child.pid): preload("res://pcvr/children.gd").end(child.pid)
		thread.wait_to_finish()
		thread = null
	child.clear()

func _open() -> bool:
	if not child.is_empty(): return true
	if not FileAccess.file_exists(program()): return false
	child = preload("res://pcvr/children.gd").start(program(),[])
	return not child.is_empty()

func begin(packet: Dictionary,wait_ms := 60000) -> bool:
	if thread or not _open(): return false
	patience = wait_ms
	thread = Thread.new()
	started = Time.get_ticks_msec()
	if thread.start(_exchange.bind(child.stdio,packet))==OK: return true
	thread = null
	close()
	return false

func poll() -> Variant:
	if not thread: return {}
	if thread.is_alive():
		if Time.get_ticks_msec()-started<patience: return null
		close()
		return {}
	var result: Dictionary = thread.wait_to_finish()
	thread = null
	return _accept(result)

func send(packet: Dictionary) -> Dictionary:
	if aborted or thread or not _open(): return {}
	if aborted: preload("res://pcvr/children.gd").end(child.pid)
	return _accept(_bounded(packet))

func _accept(result: Dictionary) -> Dictionary:
	if not result.get("success",false):
		close()
		return {}
	result.erase("success")
	return result

# A move is the only operation with a two-way Store callback. It never
# accepts a source path from the helper, only the player's selected record.
func transact(packet: Dictionary, storage: Callable) -> Dictionary:
	if thread or not child.is_empty() or not _open(): return {}
	var result := _bounded(packet)
	for turn in 128:
		if not result.has("store"): return _accept(result)
		result = _bounded(storage.call(result))
	close()
	return {}

func _exchange(pipe: FileAccess,packet: Dictionary) -> Dictionary:
	if not active_policy.is_empty() and (packet.get("op","") in ["media","proxy","proxy_for","fetch","move","subtitle_run","book"] or str(packet.get("op","")).begins_with("web_")):
		if active_policy!="invalid" or packet.op!="proxy":
			packet = packet.merged({"proxy":active_policy},true)
	var data := JSON.stringify(packet).to_utf8_buffer()
	var size := PackedByteArray()
	size.resize(4)
	size.encode_u32(0,data.size())
	if data.size()>LIMIT or not pipe.store_buffer(size) or not pipe.store_buffer(data): return {}
	data.fill(0)
	var header := pipe.get_buffer(4)
	if header.size()!=4: return {}
	var n := header.decode_u32(0)
	if n==0 or n>LIMIT: return {}
	# One read returns one write of the other side, 64 KB of a longer reply.
	var reply := pipe.get_buffer(n)
	while reply.size()<n:
		var more := pipe.get_buffer(n-reply.size())
		if more.is_empty(): return {}
		reply.append_array(more)
	var value: Variant = JSON.parse_string(reply.get_string_from_utf8())
	return value if value is Dictionary else {}
