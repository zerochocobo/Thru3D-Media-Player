extends RefCounted
## Up to three list pictures at a time, each with its own reader (local_thumbnail.gd). The shared list decides
## how many it asks for: three on this PC, two from a share, one again when a server is slow.
const Maker := preload("res://pcvr/local_thumbnail.gd")
const MOST := 3
var makers: Array[Maker] = []

func start(payload: String, source: Dictionary = {}) -> int:
	for slot in MOST:
		if makers.size()<=slot: makers.append(Maker.new())
		var id := makers[slot].start(payload,source)
		if id>0: return id*MOST+slot
	return -1

func _maker(id: int) -> Maker:
	return makers[id%MOST] if id>=MOST and id%MOST<makers.size() else null

func poll(id: int) -> String:
	var maker := _maker(id)
	return maker.poll(id/MOST) if maker else '{"state":"gone"}'

func take(id: int) -> PackedByteArray:
	var maker := _maker(id)
	return maker.take(id/MOST) if maker else PackedByteArray()

func cancel(id: int) -> void:
	var maker := _maker(id)
	if maker: maker.cancel(id/MOST)

func shutdown() -> void:
	for maker in makers: maker.shutdown()
