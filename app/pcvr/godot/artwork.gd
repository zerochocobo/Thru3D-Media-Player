extends RefCounted
## Moving covers of the server pages (scripts/media_artwork_track.gd): the decoder process of a moving photo,
## one for each card that plays, at the size the card shows.
const Codec := preload("res://pcvr/photo_codec.gd")
const PLAYING := 5 # a row of chapter cards and the page's own picture
const KEPT := 64*1024*1024

class Session extends "res://pcvr/motion.gd":
	func _init() -> void: photo = weakref(null)

	func _start(request: int) -> bool: return request==id

	func begin(number: int,bytes: PackedByteArray,size: int) -> bool:
		_source = Codec.Source.new("",bytes)
		edge = size
		smaller = false
		id = number
		return _launch()

var _serial := 0
var _sessions := {}
var _files := {} # what a server sent and no card has taken yet
var _order := []
var _held := 0

func keep(bytes: PackedByteArray) -> String:
	_serial += 1
	var name := "pcvr-art://%d"%_serial
	_files[name] = bytes
	_order.append(name)
	_held += bytes.size()
	while _held>KEPT and _order.size()>1: _take(_order[0])
	return name

func _take(name: String) -> PackedByteArray:
	var bytes: PackedByteArray = _files[name]
	_order.erase(name)
	_files.erase(name)
	_held -= bytes.size()
	return bytes

func start(path: String,edge: int) -> int:
	if not _files.has(path): return 0
	var bytes := _take(path) # Pointed at again, a card asks its server again.
	if _sessions.size()>=PLAYING or not Codec.available(): return 0
	_serial += 1
	var session := Session.new()
	if not session.begin(_serial,bytes,clampi(edge,64,640)): return 0
	_sessions[_serial] = session
	return _serial

func frame(id: int) -> String:
	return _sessions[id].get_photo_animation_frame(id) if _sessions.has(id) else ""

func pixels(id: int,token: int) -> PackedByteArray:
	return _sessions[id].photo_animation_pixels(id,token) if _sessions.has(id) else PackedByteArray()

func stop(id: int) -> void:
	if not _sessions.has(id): return
	_sessions[id].stop()
	_sessions.erase(id)

func clear() -> void:
	for id in _sessions.keys(): stop(id)
	_files.clear()
	_order.clear()
	_held = 0
