extends RefCounted
## Moves a room's scene files from the host to a guest over data channels, a piece at a time.
## Both ends are polled; neither owns a thread or a channel, so a dropped connection is handled by
## handing the receiver new channels: it asks again only for the pieces it has not stored.
##
## A channel is anything with put_packet, get_packet, get_available_packet_count,
## get_buffered_amount and get_ready_state (WebRTCDataChannel, or a test double).
##
## Guest to host: [1][count u16]{file u16, piece u32}... asks for pieces.
## Host to guest: [3][file u16][piece u32][offset u32] then up to CHUNK bytes of that piece.

const Files := preload("res://scripts/co_watch/scene_files.gd")
const ASK := 1
const DATA := 3
const HEADER := 11
const CHUNK := 16384
const SEND_BUFFER := 256 * 1024
## Pieces asked for and not yet stored, per channel.
const AHEAD := 3
const OPEN := 1


class Sender extends RefCounted:
	## file index -> host path
	var paths: Array[String] = []
	var _lanes: Array[Dictionary] = []

	func _init(file_paths: Array[String]) -> void:
		paths = file_paths

	func set_channels(channels: Array) -> void:
		_lanes.clear()
		for channel in channels:
			_lanes.append({"channel": channel, "queue": [], "data": PackedByteArray(), "file": -1, "piece": -1, "offset": 0})

	## Sends what fits; returns true when it did anything.
	func poll() -> bool:
		var busy := false
		for lane in _lanes:
			var channel: Object = lane.channel
			if channel.get_ready_state() != OPEN:
				continue
			while channel.get_available_packet_count() > 0:
				var order: PackedByteArray = channel.get_packet()
				if order.size() >= 3 and order[0] == ASK:
					var count := order.decode_u16(1)
					for at in count:
						var base := 3 + at * 6
						if base + 6 <= order.size():
							lane.queue.append(Vector2i(order.decode_u16(base), order.decode_u32(base + 2)))
			while channel.get_buffered_amount() < SEND_BUFFER:
				if lane.data.is_empty() or lane.offset >= lane.data.size():
					if lane.queue.is_empty():
						break
					var wanted: Vector2i = lane.queue.pop_front()
					if wanted.x >= paths.size():
						continue
					lane.file = wanted.x
					lane.piece = wanted.y
					lane.offset = 0
					lane.data = Files.read_piece(paths[wanted.x], wanted.y)
					if lane.data.is_empty():
						continue
				var size := mini(CHUNK, lane.data.size() - lane.offset)
				var message := PackedByteArray()
				message.resize(HEADER)
				message[0] = DATA
				message.encode_u16(1, lane.file)
				message.encode_u32(3, lane.piece)
				message.encode_u32(7, lane.offset)
				message.append_array(lane.data.slice(lane.offset, lane.offset + size))
				if channel.put_packet(message) != OK:
					break
				lane.offset += size
				busy = true
		return busy


class Receiver extends RefCounted:
	var files: Files
	## [{sha, bytes, pieces}] in the host's file order
	var wanted: Array = []
	var total := 0
	var stored := 0
	var bad := 0
	## Vector2i(file, piece) not yet asked for
	var _todo: Array[Vector2i] = []
	var _lanes: Array[Dictionary] = []
	## "file:piece" -> {parts: {offset: bytes}, got, lane}
	var _pieces: Dictionary = {}
	## file index -> bytes stored this time
	var _stored_by_file: Dictionary = {}

	## list is the host's whole file list (asks name files by their place in it); skip holds the
	## hashes the guest already has elsewhere, such as in its own libraries.
	func _init(store: Files, list: Array, skip: Dictionary = {}) -> void:
		files = store
		wanted = list
		for index in list.size():
			var item: Dictionary = list[index]
			if skip.has(str(item.sha)):
				continue
			# An empty file has nothing to ask for.
			if int(item.bytes) == 0 and not files.has(str(item.sha)):
				files.put_piece(str(item.sha), item, 0, PackedByteArray())
			var missing := files.missing(str(item.sha), int(item.bytes))
			# Every piece came last time but the whole was not checked yet: check it now.
			if missing.is_empty() and not files.has(str(item.sha)):
				files.finish(str(item.sha), int(item.bytes))
			for piece in missing:
				_todo.append(Vector2i(index, piece))
				total += _size(index, piece)

	func _size(file: int, piece: int) -> int:
		var bytes := int(wanted[file].bytes)
		return mini(Files.PIECE, bytes - piece * Files.PIECE) if bytes > 0 else 0

	## New channels after a drop: pieces half-received are asked for again, stored ones are not.
	func set_channels(channels: Array) -> void:
		for key in _pieces.keys():
			var parts: PackedStringArray = str(key).split(":")
			_todo.push_front(Vector2i(int(parts[0]), int(parts[1])))
		_pieces.clear()
		_lanes.clear()
		for channel in channels:
			_lanes.append({"channel": channel, "out": 0})

	func done() -> bool:
		return _todo.is_empty() and _pieces.is_empty() and not files.finishing()

	func fraction() -> float:
		return 1.0 if total == 0 else clampf(stored / float(total), 0.0, 1.0)

	func poll() -> bool:
		var busy := false
		for sha in files.settle():
			_start_over(sha)
		for lane_index in _lanes.size():
			var lane: Dictionary = _lanes[lane_index]
			var channel: Object = lane.channel
			if channel.get_ready_state() != OPEN:
				continue
			var asks: Array[Vector2i] = []
			while lane.out + asks.size() < AHEAD and not _todo.is_empty():
				var next: Vector2i = _todo.pop_front()
				asks.append(next)
				_pieces["%d:%d" % [next.x, next.y]] = {"parts": {}, "got": 0, "lane": lane_index}
			if not asks.is_empty():
				var order := PackedByteArray()
				order.resize(3 + asks.size() * 6)
				order[0] = ASK
				order.encode_u16(1, asks.size())
				for at in asks.size():
					order.encode_u16(3 + at * 6, asks[at].x)
					order.encode_u32(5 + at * 6, asks[at].y)
				if channel.put_packet(order) == OK:
					lane.out += asks.size()
				else:
					for ask in asks:
						_pieces.erase("%d:%d" % [ask.x, ask.y])
						_todo.push_front(ask)
			while channel.get_available_packet_count() > 0:
				busy = true
				_take(channel.get_packet())
		return busy

	## A file failed its whole check: all of it is asked for again.
	func _start_over(sha: String) -> void:
		bad += 1
		for file in wanted.size():
			if str(wanted[file].sha) != sha:
				continue
			stored -= int(_stored_by_file.get(file, 0))
			_stored_by_file.erase(file)
			for piece in Files.piece_count(int(wanted[file].bytes)):
				if not _todo.has(Vector2i(file, piece)) and not _pieces.has("%d:%d" % [file, piece]):
					_todo.append(Vector2i(file, piece))

	func _take(message: PackedByteArray) -> void:
		if message.size() < HEADER or message[0] != DATA:
			return
		var file := message.decode_u16(1)
		var piece := message.decode_u32(3)
		var offset := message.decode_u32(7)
		var key := "%d:%d" % [file, piece]
		if not _pieces.has(key):
			return
		var entry: Dictionary = _pieces[key]
		var size := _size(file, piece)
		var body := message.slice(HEADER)
		if offset + body.size() > size or entry.parts.has(offset):
			return
		entry.parts[offset] = body
		entry.got += body.size()
		if entry.got < size:
			return
		_pieces.erase(key)
		_lanes[entry.lane].out -= 1
		var offsets: Array = entry.parts.keys()
		offsets.sort()
		var data := PackedByteArray()
		for at in offsets:
			data.append_array(entry.parts[at])
		var item: Dictionary = wanted[file]
		if files.put_piece(str(item.sha), item, piece, data):
			stored += size
			_stored_by_file[file] = int(_stored_by_file.get(file, 0)) + size
			return
		bad += 1
		if files.has(str(item.sha)):
			return
		var missing := files.missing(str(item.sha), int(item.bytes))
		if missing.size() < Files.piece_count(int(item.bytes)):
			_todo.append(Vector2i(file, piece))
			return
		# The whole-file check failed and the part is gone: the file starts over.
		stored -= int(_stored_by_file.get(file, 0))
		_stored_by_file.erase(file)
		for other in missing:
			if not _todo.has(Vector2i(file, other)) and not _pieces.has("%d:%d" % [file, other]):
				_todo.append(Vector2i(file, other))
