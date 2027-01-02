extends RefCounted
## One request at a time per worker, and for films a second one that is already on its way. The render thread
## never waits for a model run.
const VIDEO_SIZES := {"p512":512,"p640":640,"p768":768}
const MODES := ["matte","rvm","depth","photo-fast","photo-quality","photo-matte","panorama",
	"sense-en","sense-zh","sense-ja","sense-ko","sense-yue","thumbnail","picture","shown","clip","moss"]
const LanguagePacks := preload("res://pcvr/language_packs.gd")
var task: Thread
var child := {}
var mode := ""
var submitted := 0
var started := 0 # the process
var reset := true
var backend := ""
var cpu := false
var _requested_cpu := false
var force_cpu := false
var epoch := 0
var ticket := 0
var timestamp := 0
var verified := false
var patient := false # Something else serves meanwhile, so a slow start may take its time.
var film := false
## Which depth model turns flat pictures into 3D (depth_model.gd), one choice for videos, pages and desktops.
static var depth_model := "thru3d"
var _depth_model := ""
var after := Callable() # Work on an answer that belongs on the same thread. Returns what to add to it.
var _following := {}
var _turn := Mutex.new()
var _valid := [0] # the epoch, for a request that has not reached the pipe yet

static func program() -> String:
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://../../inference/Thru3D-Inference.exe")
	return OS.get_executable_path().get_base_dir().path_join("Thru3D-Inference.exe")

static func data_dir() -> String:
	return preload("res://pcvr/portable.gd").data_dir(program())

static func available() -> bool:
	return FileAccess.file_exists(program())

## One of MODES, or a language of the small recognizers.
static func knows(wanted: String) -> bool:
	return wanted in MODES or LanguagePacks.catalog.has(wanted)

## What the program calls it. A small recognizer goes by its model and the model's own word for the language.
static func _word(wanted: String, depth: String) -> String:
	if wanted=="depth" and depth=="zipdepth": return "depth-zip"
	return "tiny-"+LanguagePacks.model_of(wanted)+"."+str(LanguagePacks.catalog[wanted].code) if LanguagePacks.catalog.has(wanted) else wanted

func invalidate() -> void:
	epoch += 1
	_valid[0] = epoch
	reset = true

func busy() -> bool:
	return task != null

func full() -> bool:
	return task!=null and (not verified or not _following.is_empty())

func _close() -> void:
	if not child.is_empty():
		var pid := int(child.pid)
		if task and task.is_alive() and OS.is_process_running(pid): preload("res://pcvr/children.gd").end(pid)
		if task: task.wait_to_finish()
		if not _following.is_empty():
			if _following.task.is_alive() and OS.is_process_running(pid): preload("res://pcvr/children.gd").end(pid)
			_following.task.wait_to_finish()
		child.clear()
	task = null
	_following = {}
	backend = ""
	verified = false
	reset = true

# Compare policy, not the provider used after a failed DirectML attempt.
func _policy() -> bool: return force_cpu or OS.get_environment("THRU3D_PCVR_AI").to_lower()=="cpu"

## False: what runs now is for something else and has to go first.
func keeps(wanted: String) -> bool: return mode.is_empty() or (mode==wanted and _policy()==_requested_cpu and (mode!="depth" or _depth_model==depth_model))

## Never read a model from disk on the render thread. The stable filenames stay
## the same across upgrades. test_matte_video verifies these SHA-256 prefixes.
const MATTE_REVISIONS := {
	"matte":"7db77371ba62-6066e9d9ea8f",
	"p512":"a046d3c99ec3",
	"p640":"12432cd83417",
	"p768":"e3890f1766c1",
}

static func ready_name(name: String) -> String:
	if name in MATTE_REVISIONS: return name+"-"+MATTE_REVISIONS[name]
	return "depth-thru3d" if name=="depth" and depth_model=="thru3d" else name

## A processor worker started to stand in takes the place of a graphics card that never answered.
func take_over() -> void:
	force_cpu = false
	_requested_cpu = _policy()

func stop() -> void:
	invalidate()
	_close()
	mode = ""

## [picture] follows the body as RGBA. It can be far larger than any body, so only the thread touches its pixels.
func send(wanted: String, body: PackedByteArray, flags: int, pts: int, behind := false, picture: Image = null) -> bool:
	if (full() if behind else busy()): return false
	var length := body.size()+(picture.get_width()*picture.get_height()*4 if picture else 0)
	var square := flags >> 16 if (wanted in VIDEO_SIZES or wanted=="matte") else 0
	if square:
		if flags & 14 or (square not in [256,320,384,512] if wanted=="matte" else square!=VIDEO_SIZES[wanted]): return false
		if body.is_empty() or body.size()>=square*square*4 or body.size()%(4*square)!=0: return false
	elif wanted in VIDEO_SIZES:
		var side: int = VIDEO_SIZES[wanted]
		if body.size()!=side*side*4*(2 if flags & 2 else 1): return false
	elif not knows(wanted) or length>{"photo-quality":518*518*4,"matte":2*512*512*4,"rvm":2*512*512*4,"panorama":1036*518*4,"shown":512*1024*1024}.get(wanted,1048576): return false
	var request_cpu := _policy()
	if not keeps(wanted) or mode.is_empty():
		stop()
		mode = wanted
		_requested_cpu = request_cpu
		cpu = request_cpu
		_depth_model = depth_model
	if child.is_empty():
		if not available(): return false
		var exe := program().get_base_dir().path_join("Thru3D-Film.exe") if film else program()
		if wanted=="moss": exe = program().get_base_dir().path_join("Thru3D-Speech.exe")
		child = preload("res://pcvr/children.gd").start(exe,PackedStringArray([_word(mode,_depth_model),"cpu" if cpu else "auto"]))
		if child.is_empty(): return false
		started = Time.get_ticks_msec()
	var request := PackedByteArray()
	request.resize(8)
	request.encode_u32(0,length)
	request.encode_u32(4,flags | int(reset))
	request.append_array(body)
	var thread := Thread.new()
	if thread.start(_exchange.bind(child.stdio,request,mode if not verified else "",_turn,_valid,epoch,after,picture)) != OK:
		stop()
		return false
	reset = false
	if task:
		_following = {"task":thread,"ticket":epoch,"timestamp":pts}
		return true
	task = thread
	ticket = epoch
	timestamp = pts
	submitted = Time.get_ticks_msec()
	return true

static func _exchange(pipe: FileAccess, request: PackedByteArray, verify: String, turn: Mutex, valid: Array, epoch: int, then: Callable, picture: Image) -> Dictionary:
	turn.lock()
	var reply := _ask(pipe,request,verify,picture) if valid[0]==epoch else {"skipped":true}
	turn.unlock() # The next picture need not wait for what follows.
	if then.is_valid() and reply.has("data"): reply.merge(then.call(reply.data))
	return reply

static func _ask(pipe: FileAccess, request: PackedByteArray, verify: String, picture: Image) -> Dictionary:
	# Recheck mutable downloads on the I/O thread before accepting model input.
	if verify.begins_with("sense-"):
		for item in preload("res://scripts/listening_model.gd").FILES:
			if FileAccess.get_sha256(data_dir().path_join(item.file))!=item.sha256: return {}
	elif LanguagePacks.catalog.has(verify):
		var files := LanguagePacks.downloads(data_dir(),verify)
		for path: String in files:
			if FileAccess.get_sha256(path)!=files[path]: return {}
	if not pipe.store_buffer(request): return {}
	if picture:
		picture.clear_mipmaps()
		picture.convert(Image.FORMAT_RGBA8)
		if not pipe.store_buffer(picture.get_data()): return {}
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
	if film or mode in ["moss","photo-quality","panorama"]: return 60000
	if not verified and (mode in VIDEO_SIZES or mode in ["depth","matte","rvm","photo-fast","photo-matte"]): return 150000 if patient else 45000
	return 15000

func poll() -> Dictionary:
	if not task: return {}
	if task.is_alive():
		if Time.get_ticks_msec()-submitted < _timeout_ms(): return {}
		_close()
	var reply: Dictionary = task.wait_to_finish() if task else {}
	task = null
	var asked := ticket
	var made_at := timestamp
	var took := Time.get_ticks_msec()-submitted
	if not reply.is_empty() and not _following.is_empty():
		task = _following.task
		ticket = _following.ticket
		timestamp = _following.timestamp
		submitted = Time.get_ticks_msec()
		_following = {}
	if reply.is_empty():
		_close()
		var fall: bool = not cpu and (mode in VIDEO_SIZES or mode in ["matte","rvm","depth","photo-fast","photo-quality","photo-matte","panorama"])
		if fall: cpu = true
		if asked!=epoch: return {}
		return {"retry":true} if fall else {"error":true}
	# An answer about a picture that is gone still says that the model is ready.
	if reply.has("backend"):
		verified = true
		backend = reply.backend
	if asked != epoch: return {}
	reply.pts = made_at
	reply.took = took
	return reply
