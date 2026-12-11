extends RefCounted
## What the host is watching, read by guests a range at a time over the room's direct connections
## (never the relay). The host's Server answers reads from its own files; a guest's Client asks
## for ranges, and its Proxy is a small web server on the headset itself (127.0.0.1) that the
## player opens like any network video, so seeking, buffering and the rest stay the player's own.
##
## A channel is anything with put_packet, get_packet, get_available_packet_count,
## get_buffered_amount and get_ready_state (WebRTCDataChannel, or a test double).
##
## Guest to host: [1][request u32][stream u16][offset u64][length u32] reads; [4][request u32] drops one.
## Host to guest: [2][request u32][offset u64] then up to CHUNK bytes; [3][request u32] when it cannot.

const ASK := 1
const DATA := 2
const FAILED := 3
const DROP := 4
const CHUNK := 16384
const SEND_BUFFER := 256 * 1024
const OPEN := 1


class Server extends RefCounted:
	## stream id -> a host file path, or the headset's own http://127.0.0.1 address of a network
	## source the player is reading (cloud, SMB, media servers)
	var streams: Dictionary = {}
	var sent := 0
	var _lanes: Array[Dictionary] = []
	var _handles: Dictionary = {}

	## Channels still open keep the reads they were given.
	func set_channels(channels: Array) -> void:
		var kept: Array[Dictionary] = []
		for channel in channels:
			var lane: Variant = null
			for old in _lanes:
				if old.channel == channel:
					lane = old
			kept.append(lane if lane is Dictionary else {"channel": channel, "queue": [], "http": null, "asked": false})
		_lanes = kept

	func poll() -> void:
		for lane in _lanes:
			var channel: Object = lane.channel
			if channel.get_ready_state() != OPEN:
				continue
			while channel.get_available_packet_count() > 0:
				var order: PackedByteArray = channel.get_packet()
				if order.size() >= 19 and order[0] == ASK:
					lane.queue.append({"id": order.decode_u32(1), "stream": order.decode_u16(5),
						"offset": order.decode_u64(7), "left": order.decode_u32(15)})
				elif order.size() >= 5 and order[0] == DROP:
					var id := order.decode_u32(1)
					if not (lane.queue as Array).is_empty() and int(lane.queue[0].id) == id:
						_end_http(lane)
					lane.queue = (lane.queue as Array).filter(func(item: Dictionary) -> bool: return int(item.id) != id)
			while channel.get_buffered_amount() < SEND_BUFFER and not (lane.queue as Array).is_empty():
				var read: Dictionary = lane.queue[0]
				var source: Variant = streams.get(int(read.stream))
				var data: PackedByteArray
				if source is String and (source as String).begins_with("http://"):
					var got: Variant = _from_http(lane, source, read)
					if got == null:
						break
					data = got
				else:
					data = _from_file(read)
				if data.is_empty():
					# Gone, past the end, or unreadable: the guest asks again or gives up.
					lane.queue.pop_front()
					_end_http(lane)
					var failed := PackedByteArray()
					failed.resize(5)
					failed[0] = FAILED
					failed.encode_u32(1, int(read.id))
					channel.put_packet(failed)
					continue
				var message := PackedByteArray()
				message.resize(13)
				message[0] = DATA
				message.encode_u32(1, int(read.id))
				message.encode_u64(5, int(read.offset))
				message.append_array(data)
				if channel.put_packet(message) != OK:
					break
				sent += data.size()
				read.offset = int(read.offset) + data.size()
				read.left = int(read.left) - data.size()
				if int(read.left) <= 0:
					lane.queue.pop_front()
					# One connection per read: the player's server may close after each answer.
					_end_http(lane)

	func _from_file(read: Dictionary) -> PackedByteArray:
		var file := _file(int(read.stream))
		if file == null or int(read.offset) >= file.get_length():
			return PackedByteArray()
		file.seek(int(read.offset))
		var want := mini(CHUNK, int(read.left))
		var data := file.get_buffer(want)
		return data if data.size() == want else PackedByteArray()

	## The next bytes of a read from the player's own web server; null while waiting, empty if it failed.
	func _from_http(lane: Dictionary, url: String, read: Dictionary) -> Variant:
		var http: HTTPClient = lane.http
		if http == null:
			http = HTTPClient.new()
			lane.http = http
			lane.asked = false
			var authority := url.trim_prefix("http://").get_slice("/", 0)
			if http.connect_to_host(authority.get_slice(":", 0), int(authority.get_slice(":", 1))) != OK:
				return PackedByteArray()
		http.poll()
		var status := http.get_status()
		if status in [HTTPClient.STATUS_DISCONNECTED, HTTPClient.STATUS_CONNECTION_ERROR] and not lane.asked and not read.get("again", false):
			# The last answer closed its connection: one new one for this read.
			read.again = true
			_end_http(lane)
			return null
		if status in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING]:
			return null
		if status == HTTPClient.STATUS_CONNECTED and not lane.asked:
			var path := url.substr(url.find("/", 7))
			var last := int(read.offset) + int(read.left) - 1
			if http.request(HTTPClient.METHOD_GET, path, ["Range: bytes=%d-%d" % [int(read.offset), last]]) != OK:
				return PackedByteArray()
			lane.asked = true
			return null
		if status == HTTPClient.STATUS_BODY:
			if http.get_response_code() not in [200, 206]:
				return PackedByteArray()
			var chunk := http.read_response_body_chunk()
			if chunk.size() > int(read.left):
				chunk = chunk.slice(0, int(read.left))
			return chunk if not chunk.is_empty() else null
		if status == HTTPClient.STATUS_CONNECTED and lane.asked:
			# The answer ended before the read was whole.
			return PackedByteArray()
		return PackedByteArray()

	func _end_http(lane: Dictionary) -> void:
		if lane.http != null:
			(lane.http as HTTPClient).close()
		lane.http = null
		lane.asked = false

	func _file(stream: int) -> FileAccess:
		if not streams.has(stream):
			return null
		if not _handles.has(stream):
			_handles[stream] = FileAccess.open(str(streams[stream]), FileAccess.READ)
		return _handles[stream]

	func close() -> void:
		for lane in _lanes:
			_end_http(lane)
		_handles.clear()
		_lanes.clear()


class Client extends RefCounted:
	var received := 0
	var _lanes: Array = []
	var _next_id := 1
	## request id -> {lane, on_data: Callable(offset, bytes), on_end: Callable(ok)}
	var _requests: Dictionary = {}
	var _turn := 0

	func set_channels(channels: Array) -> void:
		_lanes = channels.duplicate()
		# Reads in flight on lost channels are asked again by whoever made them.
		for id in _requests.keys():
			if not _lanes.has(_requests[id].lane):
				var request: Dictionary = _requests[id]
				_requests.erase(id)
				(request.on_end as Callable).call(false)

	func ready() -> bool:
		return _lanes.any(func(channel: Object) -> bool: return channel.get_ready_state() == OPEN)

	## Asks for [offset, offset + length) of a stream; returns the request id, 0 if no channel.
	func read(stream: int, offset: int, length: int, on_data: Callable, on_end: Callable) -> int:
		var open := _lanes.filter(func(channel: Object) -> bool: return channel.get_ready_state() == OPEN)
		if open.is_empty():
			return 0
		_turn = (_turn + 1) % open.size()
		var channel: Object = open[_turn]
		var id := _next_id
		_next_id += 1
		var message := PackedByteArray()
		message.resize(19)
		message[0] = ASK
		message.encode_u32(1, id)
		message.encode_u16(5, stream)
		message.encode_u64(7, offset)
		message.encode_u32(15, length)
		if channel.put_packet(message) != OK:
			return 0
		_requests[id] = {"lane": channel, "on_data": on_data, "on_end": on_end, "left": length}
		return id

	func cancel(id: int) -> void:
		if not _requests.has(id):
			return
		var channel: Object = _requests[id].lane
		_requests.erase(id)
		if channel.get_ready_state() == OPEN:
			var message := PackedByteArray()
			message.resize(5)
			message[0] = DROP
			message.encode_u32(1, id)
			channel.put_packet(message)

	func poll() -> void:
		for channel: Object in _lanes:
			if channel.get_ready_state() != OPEN:
				continue
			while channel.get_available_packet_count() > 0:
				var message: PackedByteArray = channel.get_packet()
				if message.size() >= 5 and message[0] == FAILED:
					var gone: Variant = _requests.get(message.decode_u32(1))
					if gone is Dictionary:
						_requests.erase(message.decode_u32(1))
						(gone.on_end as Callable).call(false)
				elif message.size() >= 13 and message[0] == DATA:
					var id := message.decode_u32(1)
					var request: Variant = _requests.get(id)
					if not request is Dictionary:
						continue
					var data := message.slice(13)
					received += data.size()
					request.left = int(request.left) - data.size()
					(request.on_data as Callable).call(message.decode_u64(5), data)
					if int(request.left) <= 0:
						_requests.erase(id)
						(request.on_end as Callable).call(true)


## The guest's web server for the player: GET /<stream> with Range, answered from the Client.
class Proxy extends RefCounted:
	const PIECE := 128 * 1024
	## Bytes asked for ahead of what the player has taken, per connection.
	const WINDOW := 6 * 1024 * 1024
	const WRITE_AHEAD := 512 * 1024

	var client: Client
	var port := 0
	## stream id -> size in bytes
	var sizes: Dictionary = {}
	var _server := TCPServer.new()
	var _connections: Array[Dictionary] = []

	func _init(given: Client) -> void:
		client = given
		for attempt in 20:
			var candidate := 20000 + randi() % 30000
			if _server.listen(candidate, "127.0.0.1") == OK:
				port = candidate
				break

	func url(stream: int, name: String) -> String:
		return "http://127.0.0.1:%d/%d/%s" % [port, stream, name.uri_encode()]

	func close() -> void:
		for connection in _connections:
			_drop(connection)
		_connections.clear()
		_server.stop()

	func poll() -> void:
		while _server.is_connection_available():
			var peer := _server.take_connection()
			_connections.append({"peer": peer, "head": PackedByteArray(), "stream": -1, "next": 0, "end": 0,
				"asked": 0, "pieces": {}, "requests": [], "out": PackedByteArray(), "done": false})
		for connection in _connections.duplicate():
			var peer: StreamPeerTCP = connection.peer
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				_drop(connection)
				_connections.erase(connection)
				continue
			if connection.stream < 0:
				_read_head(connection)
			else:
				_fill(connection)
				_write(connection)
			if connection.done and (connection.out as PackedByteArray).is_empty():
				# Closing at once can lose the last bytes still in the socket: the player closes,
				# or it is closed a moment later.
				if not connection.has("closing"):
					connection.closing = Time.get_ticks_msec() + 2000
				elif Time.get_ticks_msec() > int(connection.closing):
					peer.disconnect_from_host()
					_drop(connection)
					_connections.erase(connection)

	func _read_head(connection: Dictionary) -> void:
		var peer: StreamPeerTCP = connection.peer
		var available := peer.get_available_bytes()
		if available > 0:
			var got: Array = peer.get_partial_data(available)
			if got[0] == OK:
				connection.head = (connection.head as PackedByteArray) + (got[1] as PackedByteArray)
		var text := (connection.head as PackedByteArray).get_string_from_utf8()
		if not "\r\n\r\n" in text:
			if (connection.head as PackedByteArray).size() > 16384:
				_answer(connection, "400 Bad Request", ["Content-Length: 0"], true)
			return
		var lines := text.split("\r\n")
		var parts := lines[0].split(" ")
		var path := parts[1] if parts.size() > 1 else ""
		var stream := int(path.trim_prefix("/").get_slice("/", 0)) if path.trim_prefix("/").get_slice("/", 0).is_valid_int() else -1
		if parts[0] not in ["GET", "HEAD"] or not sizes.has(stream):
			_answer(connection, "404 Not Found", ["Content-Length: 0"], true)
			return
		var size := int(sizes[stream])
		var first := 0
		var last := size - 1
		var ranged := false
		for line in lines:
			if line.to_lower().begins_with("range:"):
				var spec := line.substr(6).strip_edges().trim_prefix("bytes=")
				var bounds := spec.split("-")
				if bounds.size() == 2 and bounds[0].is_valid_int():
					ranged = true
					first = int(bounds[0])
					if bounds[1].is_valid_int():
						last = mini(int(bounds[1]), size - 1)
		if first >= size:
			_answer(connection, "416 Range Not Satisfiable", ["Content-Range: bytes */%d" % size, "Content-Length: 0"], true)
			return
		var headers := ["Content-Type: application/octet-stream", "Accept-Ranges: bytes", "Content-Length: %d" % (last - first + 1)]
		if ranged:
			headers.append("Content-Range: bytes %d-%d/%d" % [first, last, size])
		_answer(connection, "206 Partial Content" if ranged else "200 OK", headers, parts[0] == "HEAD")
		connection.stream = stream
		connection.next = first
		connection.asked = first
		connection.end = last + 1

	func _answer(connection: Dictionary, status: String, headers: Array, finished: bool) -> void:
		var text := "HTTP/1.1 %s\r\nConnection: close\r\n%s\r\n" % [status, "".join(headers.map(func(line: String) -> String: return line + "\r\n"))]
		connection.out = (connection.out as PackedByteArray) + text.to_utf8_buffer()
		connection.done = finished
		if finished:
			connection.stream = -2
		_write(connection)

	## Asks again for pieces whose read failed, then for more up to WINDOW ahead of what is written.
	func _fill(connection: Dictionary) -> void:
		var pieces: Dictionary = connection.pieces
		for offset: int in pieces.keys():
			if pieces[offset].failed and not _ask(connection, offset, int(pieces[offset].length)):
				return
		while int(connection.asked) < int(connection.end) and int(connection.asked) - int(connection.next) < WINDOW:
			var offset := int(connection.asked)
			var length := mini(PIECE, int(connection.end) - offset)
			connection.asked = offset + length
			if not _ask(connection, offset, length):
				return

	func _ask(connection: Dictionary, offset: int, length: int) -> bool:
		var piece := {"data": PackedByteArray(), "length": length, "done": false, "failed": false}
		connection.pieces[offset] = piece
		var id := client.read(int(connection.stream), offset, length,
			func(_at: int, bytes: PackedByteArray) -> void: piece.data = (piece.data as PackedByteArray) + bytes,
			func(ok: bool) -> void:
				piece.done = ok and (piece.data as PackedByteArray).size() == int(piece.length)
				piece.failed = not piece.done)
		if id == 0:
			piece.failed = true
			return false
		(connection.requests as Array).append(id)
		return true

	## Whole pieces, in order, as far as the player keeps up.
	func _write(connection: Dictionary) -> void:
		var peer: StreamPeerTCP = connection.peer
		var pieces: Dictionary = connection.pieces
		while (connection.out as PackedByteArray).size() < WRITE_AHEAD and int(connection.stream) >= 0 and pieces.has(int(connection.next)) and pieces[int(connection.next)].done:
			var piece: Dictionary = pieces[int(connection.next)]
			pieces.erase(int(connection.next))
			connection.out = (connection.out as PackedByteArray) + (piece.data as PackedByteArray)
			connection.next = int(connection.next) + int(piece.length)
			if int(connection.next) >= int(connection.end):
				connection.done = true
		var out: PackedByteArray = connection.out
		if out.is_empty():
			return
		var result: Array = peer.put_partial_data(out)
		if result[0] == OK and int(result[1]) > 0:
			connection.out = out.slice(int(result[1]))

	func _drop(connection: Dictionary) -> void:
		for id: int in connection.requests:
			client.cancel(id)
		(connection.requests as Array).clear()
		(connection.pieces as Dictionary).clear()
		connection.stream = -2
