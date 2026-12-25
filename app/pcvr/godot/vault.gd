extends RefCounted
## Only the dedicated local process holds the unlocked key. No PIN in arguments or logs.
const FAILURE := '{"error":"Favorites unavailable"}'
const MAX_FRAME := 6*8388608+2048
var program := OS.get_executable_path().get_base_dir().path_join("Thru3D-Favorites.exe")
var child := {}
var task: Thread
var sequence := 0
var started := 0
var path := ""

func _matches(location: String) -> bool:
	var expected := preload("res://pcvr/portable.gd").data_dir(program).path_join("pcvr-favorites.vault").simplify_path()
	return location.simplify_path().nocasecmp_to(expected)==0

static func _request(pipe: FileAccess,op: String,pin: String,payload: String) -> String:
	var data := JSON.stringify({"operation":op,"password":pin,"payload":payload}).to_utf8_buffer()
	var size := PackedByteArray()
	size.resize(4)
	size.encode_u32(0,data.size())
	if data.size()>MAX_FRAME or not pipe.store_buffer(size) or not pipe.store_buffer(data): return FAILURE
	data.fill(0)
	var header := pipe.get_buffer(4)
	if header.size()!=4: return FAILURE
	var n := header.decode_u32(0)
	if n==0 or n>MAX_FRAME: return FAILURE
	var reply := pipe.get_buffer(n)
	return reply.get_string_from_utf8() if reply.size()==n else FAILURE

func _start(location: String) -> bool:
	if not _matches(location) or task or not FileAccess.file_exists(program): return false
	if child.is_empty():
		child = preload("res://pcvr/children.gd").start(program,[])
		if child.is_empty(): return false
		path = location
	return location==path

func begin(op: String,location: String,pin: String,payload: String) -> int:
	if op not in ["open","create"] or not _start(location): return -1
	task = Thread.new()
	started = Time.get_ticks_msec()
	if task.start(_request.bind(child.stdio,op,pin,payload))!=OK:
		task = null
		return -1
	sequence += 1
	return sequence

func result(id: int) -> String:
	if id!=sequence or not task: return FAILURE
	if task.is_alive():
		if Time.get_ticks_msec()-started<30000: return '{"pending":true}'
		stop()
		return FAILURE
	var value: String = task.wait_to_finish()
	task = null
	if value==FAILURE: stop()
	return value

func save(location: String,payload: String) -> bool:
	if task or child.is_empty() or location!=path: return false
	var reply: Variant = JSON.parse_string(_request(child.stdio,"save","",payload))
	return reply is Dictionary and reply.get("ok")==true

func sync(op: String,location: String,pin: String,payload: String) -> String:
	if not _start(location): return FAILURE
	return _request(child.stdio,op,pin,payload)

func stop() -> void:
	if task:
		if task.is_alive() and OS.is_process_running(child.pid): preload("res://pcvr/children.gd").end(child.pid)
		task.wait_to_finish()
		task = null
	# Pipe EOF ends the server. This also drops the key when the player crashes.
	child.clear()
	path = ""
