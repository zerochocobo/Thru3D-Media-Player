extends RefCounted
## One outstanding request per worker. The render thread never waits for a model run.
const MODES := ["matte","rvm","depth","photo-fast","photo-quality","ja","zh","en","de","es","ar",
	"sense-en","sense-zh","sense-ja","sense-ko","sense-yue","thumbnail","picture","clip","moss"]
var task: Thread
var child := {}
var mode := ""
var submitted := 0
var reset := true
var backend := ""
var cpu := false
var _requested_cpu := false
var force_cpu := false
var epoch := 0
var ticket := 0
var timestamp := 0
var verified := false
var film := false

static func program() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://../../inference/Thru3D-Inference.exe")
	return OS.get_executable_path().get_base_dir().path_join("Thru3D-Inference.exe")

static func data_dir() -> String:
	return preload("res://pcvr/portable.gd").data_dir(program())

static func available() -> bool:
	return FileAccess.file_exists(program())

func invalidate() -> void:
	epoch += 1
	reset = true

func busy() -> bool:
	return task != null

func _close() -> void:
	if not child.is_empty():
		var pid := int(child.pid)
		if task and task.is_alive() and OS.is_process_running(pid): OS.kill(pid)
		if task: task.wait_to_finish()
		child.clear()
	task = null
	backend = ""
	verified = false
	reset = true

func stop() -> void:
	invalidate()
	_close()
	mode = ""

func send(wanted: String, body: PackedByteArray, flags: int, pts: int) -> bool:
	if busy() or wanted not in MODES or body.size()>(518*518*4 if wanted=="photo-quality" else 1048576): return false
	# Compare policy, not the provider used after a failed DirectML attempt.
	var request_cpu := force_cpu or OS.get_environment("THRU3D_PCVR_AI").to_lower()=="cpu"
	if mode != wanted or request_cpu!=_requested_cpu:
		stop()
		mode = wanted
		_requested_cpu = request_cpu
		cpu = request_cpu
	if child.is_empty():
		if not available(): return false
		var exe := program().get_base_dir().path_join("Thru3D-Film.exe") if film else program()
		if wanted=="moss": exe = program().get_base_dir().path_join("Thru3D-Speech.exe")
		child = OS.execute_with_pipe(exe,PackedStringArray([mode,"cpu" if cpu else "auto"]),true)
		if child.is_empty(): return false
	ticket = epoch
	submitted = Time.get_ticks_msec()
	timestamp = pts
	var request := PackedByteArray()
	request.resize(8)
	request.encode_u32(0,body.size())
	request.encode_u32(4,flags | int(reset))
	request.append_array(body)
	task = Thread.new()
	if task.start(_exchange.bind(child.stdio,request,mode if not verified else "")) != OK:
		task = null
		stop()
		return false
	reset = false
	return true

static func _exchange(pipe: FileAccess, request: PackedByteArray, verify: String) -> Dictionary:
	# Recheck mutable downloads on the I/O thread before accepting model input.
	if verify.begins_with("sense-"):
		for item in preload("res://scripts/listening_model.gd").FILES:
			if FileAccess.get_sha256(data_dir().path_join(item.file))!=item.sha256: return {}
	elif verify in ["de","es","ar"]:
		var files: Dictionary = preload("res://scripts/listening_packs.gd").catalog[verify].files
		for name: String in files:
			if FileAccess.get_sha256(data_dir().path_join("moon-"+verify+"-"+name))!=files[name].sha256: return {}
	if not pipe.store_buffer(request): return {}
	var header := pipe.get_buffer(8)
	if header.size()==8 and header.decode_u32(0)==0 and header.decode_u32(4)==3: return {"commit":true,"backend":"CPU"}
	if header.size()!=8 or header.decode_u32(4) not in [1,2]: return {}
	var n := header.decode_u32(0)
	if n > 3840000: return {}
	var result := pipe.get_buffer(n) if n else PackedByteArray()
	if result.size()!=n: return {}
	return {"data":result,"backend":"DirectML" if header.decode_u32(4)==2 else "CPU"}

# Adapter, driver and graph initialization can exceed the steady state
# timeout. Repeated calls must still fail promptly if the worker is stuck.
func _timeout_ms() -> int:
	if mode=="clip": return 1800000
	if film or mode in ["moss","photo-quality"]: return 60000
	if mode in ["depth","matte","rvm","photo-fast"] and not verified: return 45000
	return 15000

func poll() -> Dictionary:
	if not task: return {}
	if task.is_alive():
		if Time.get_ticks_msec()-submitted < _timeout_ms(): return {}
		_close()
	var reply: Dictionary = task.wait_to_finish() if task else {}
	task = null
	if reply.is_empty():
		_close()
		if ticket!=epoch: return {}
		if mode in ["matte","rvm","depth","photo-fast","photo-quality"] and not cpu:
			cpu = true
			return {"retry":true}
		return {"error":true}
	if ticket != epoch: return {}
	verified = true
	backend = reply.backend
	reply.pts = timestamp
	return reply
