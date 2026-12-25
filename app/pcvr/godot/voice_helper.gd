extends RefCounted
## Thru3D-Voice.exe does one step of making a voice and ends: list tracks, find speech, read captions,
## cut the sample, encode it. Its answers are read on a thread that may wait. Ending the process is how
## a step is given up. The recording's address goes through a private pipe and is never logged.
const Worker := preload("res://pcvr/inference.gd")
enum {END=1,REPLY=2,FRAMES=3,WAV=4,DIALOGUE=5,CODES=6,FAILED=9}
const LARGEST := 8*1024*1024
var word := "" # Why the last step failed. Empty after a good one.
var heard := 0 # When the helper last said something.
var _lock := Mutex.new()
var _rows := []
var _pid := 0
var _stopped := false
var _task: Thread

static func program() -> String:
	return Worker.program().get_base_dir().path_join("Thru3D-Voice.exe")

## Beside the player's other data. The samples and codes in here are the user's own.
static func folder() -> String: return ProjectSettings.globalize_path("user://voices")

func begin(packet: Dictionary,wav := PackedByteArray()) -> bool:
	heard = Time.get_ticks_msec()
	_task = Thread.new()
	if _task.start(run.bind(packet,wav))==OK: return true
	_task = null
	return false

func busy() -> bool: return _task!=null and _task.is_alive()

func run(packet: Dictionary,wav := PackedByteArray()) -> bool:
	word = "voice_unavailable"
	heard = Time.get_ticks_msec()
	if not FileAccess.file_exists(program()): return false
	var child := preload("res://pcvr/children.gd").start(program(),[])
	if child.is_empty(): return false
	_lock.lock()
	_rows.clear()
	_pid = child.pid
	var unwanted := _stopped
	_lock.unlock()
	if not unwanted: word = _talk(child.stdio,packet,wav)
	_lock.lock()
	_pid = 0
	_lock.unlock()
	preload("res://pcvr/children.gd").end(child.pid)
	return word.is_empty()

func _talk(pipe: FileAccess,packet: Dictionary,wav: PackedByteArray) -> String:
	var body := JSON.stringify(packet).to_utf8_buffer()
	var head := PackedByteArray()
	head.resize(8)
	head.encode_u32(0,body.size()+wav.size())
	head.encode_u32(4,body.size())
	head.append_array(body)
	head.append_array(wav)
	if not pipe.store_buffer(head): return "voice_unavailable"
	while true:
		head = _read(pipe,8)
		if head.size()!=8 or head.decode_u32(0)>LARGEST: break
		var data := _read(pipe,head.decode_u32(0))
		if data.size()!=head.decode_u32(0): break
		heard = Time.get_ticks_msec()
		match head.decode_u32(4):
			END: return ""
			FAILED: return data.get_string_from_ascii()
			var kind:
				_lock.lock()
				_rows.append([kind,data])
				_lock.unlock()
	return "voice_unavailable"

static func _read(pipe: FileAccess,count: int) -> PackedByteArray:
	var data := PackedByteArray()
	while data.size()<count:
		var more := pipe.get_buffer(count-data.size())
		if more.is_empty(): break
		data.append_array(more)
	return data

## What has been said since last time, as [kind, bytes].
func take() -> Array:
	_lock.lock()
	var rows := _rows
	_rows = []
	_lock.unlock()
	return rows

func stop() -> void:
	_lock.lock()
	_stopped = true
	if _pid: preload("res://pcvr/children.gd").end(_pid)
	_lock.unlock()

## A drive that no longer answers can hold the thread for a while after its process was ended.
func gone(wait := false) -> bool:
	if _task and (wait or not _task.is_alive()):
		_task.wait_to_finish()
		_task = null
	return _task==null

## Stands where the decoder would. The code that opens films hands over each address it resolves,
## and this one asks for the recording's tracks instead of a picture.
class Place extends RefCounted:
	var helper := new_helper()
	var where := {}
	var facts := {}
	static func new_helper() -> RefCounted: return load("res://pcvr/voice_helper.gd").new()
	func supports_gpu() -> bool: return false
	func get_open_failure() -> Dictionary: return {}
	func prepare_source(file: String,url: String,headers: String,_audio: int,_gpu: bool,proxy: String) -> bool:
		where = {"url":url,"headers":headers,"proxy":proxy} if file.is_empty() else {"file":file}
		facts = {}
		if not helper.run(where.merged({"op":"probe"})): return false
		for row: Array in helper.take():
			var reply: Variant = JSON.parse_string(row[1].get_string_from_utf8())
			if reply is Dictionary: facts = reply
		return facts.has("audio_tracks")
