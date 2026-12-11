extends Node
## A co-watch room inside the player, Debug builds only for now: opens or joins one through the
## rooms servers, lets guests in one by one, keeps who is here and passes poses and the host's
## scene. The connection is Tube's (it may use our relay); the host's scene files take connections
## of their own that know no relay, so they go direct or not at all.

const People := preload("res://scripts/co_watch/people.gd")
const SceneRoom := preload("res://scripts/co_watch/scene_room.gd")
const Files := preload("res://scripts/co_watch/scene_files.gd")
const Transfer := preload("res://scripts/co_watch/scene_transfer.gd")
const Share := preload("res://scripts/co_watch/media_share.gd")

const APP_ID := "Thru3D-cowatch1"
## Cloudflare for the world (codes 0-4), our Alibaba Cloud server for China (5-9).
const ROOM_SERVERS: Array[String] = ["http://127.0.0.1:8787", "http://127.0.0.1:8788"]
const STUN: Array[String] = ["stun:stun.miwifi.com:3478", "stun:stun.cloudflare.com:3478"]
## Connections for scene files per guest, and how long to wait for one to open.
const FILE_LINKS := 2
## Direct connections for what the host is watching, after the scene's.
const MEDIA_LINKS := 3
const DIRECT_WAIT := 20.0
## Above this the guest is asked before the host's scene is fetched.
const ASK_ABOVE := 200 * 1024 * 1024
const POSE_CHANNEL := 0

enum State { IDLE, OPENING, KNOCKING, OPEN, CLOSED }

signal state_changed(state: State)
## Host: somebody asks to come in; answer with answer_knock().
signal knocked(peer_id: int)
signal people_changed
signal pose_received(peer_id: int, pose: Dictionary)
## An Opus packet of someone's voice.
signal voice_received(peer_id: int, packet: PackedByteArray)
## Guest: what the host is watching changed.
signal showing_received(info: Dictionary)
## Guest: where the host's video is and whether it plays.
signal clock_received(position_ms: int, playing: bool)
## Guest: the host's scene is ready to show. limited is true when files were missing and there
## was no direct connection to fetch them.
signal scene_ready(list: Dictionary, local: Dictionary, limited: bool)
## Guest: the scene needs this many bytes fetched; answer with fetch_scene(true or false).
signal scene_too_big(bytes: int)
signal scene_progress(fraction: float)
signal closed(reason: String)

class RoomContext extends TubeContext:
	var code := ""

	func generate_session_id() -> String:
		return code if not code.is_empty() else super()

	func is_session_id_valid(id: String) -> bool:
		return id.length() == 6 if not code.is_empty() else super(id)


var state := State.IDLE
var code := ""
var my_name := ""
## peer id -> {name, seat}; the host is 1 and sits in seat 0.
var people: Dictionary = {}
## Empty: the rooms servers; "lan": nearby headsets only (and the tests).
var rooms := "auto"
## The player, for the guest's own files when planning the host's scene; the parent when unset.
var app: Node
var files: Files
## Host: the scene list and the paths it names, made once when the room opens.
var scene_text := ""
var scene_paths: Array[String] = []

var client: TubeClient
var _room_url := ""
var _relay: Array[Dictionary] = []
var _knocking: Array[int] = []
## Vector2i(peer, index) -> {connection, channel}
var _links: Dictionary = {}
## peer -> Transfer.Sender (host)
var _senders: Dictionary = {}
var _receiver: Transfer.Receiver
var _scene_list: Dictionary = {}
var _scene_local: Dictionary = {}
var _scene_waiting := false
var _sequence := 0
var _last_sequence: Dictionary = {}
var _threads: Array[Thread] = []
## What the host is watching ({} for nothing); the host's own, or a guest's copy of it.
var showing: Dictionary = {}
## Host: stream id -> file path or the player's own address of a network source.
var media_streams: Dictionary = {}
var _media_servers: Dictionary = {}
## Guest: reads the host's media, and serves it to the player on the headset.
var media_client: Share.Client
var media_proxy: Share.Proxy


static func available() -> bool:
	return OS.is_debug_build() and FileAccess.file_exists("res://addons/webrtc_native/webrtc_native.gdextension") and ClassDB.class_exists("WebRTCPeerConnection") and WebRTCPeerConnection.new().initialize({}) == OK


func _init(store: Files = null) -> void:
	files = store if store != null else Files.new()


func _exit_tree() -> void:
	leave()
	for thread in _threads:
		thread.wait_to_finish()
	_threads.clear()


## Host: opens a room for the scene the viewer is in. gathered comes from SceneRoom.gather().
func open(name: String, gathered: Dictionary) -> bool:
	my_name = People.clean_name(name)
	if state != State.IDLE or my_name.is_empty():
		return false
	_set_state(State.OPENING)
	people = {1: {"name": my_name, "seat": 0}}
	var described: Dictionary = await _in_thread(func() -> Dictionary: return SceneRoom.describe(gathered, files))
	if state != State.OPENING:
		return false
	scene_text = JSON.stringify(described)
	scene_paths.assign(gathered.paths)
	var room_code := ""
	if rooms == "auto":
		rooms = await _fastest_server()
	if rooms != "lan":
		var reply := await _post("/v1/rooms")
		var data: Variant = JSON.parse_string((reply[3] as PackedByteArray).get_string_from_utf8()) if reply[1] == 201 else null
		if not data is Dictionary or not str(data.get("code", "")).is_valid_int():
			_finish("rooms_refused")
			return false
		room_code = str(data.code)
		_room_url = "%s/v1/rooms/%s/%s" % [rooms.replace("http", "ws"), room_code, str(data.key)]
		_use_relay(data.get("relay"))
	_make_client(room_code)
	client.create_session()
	_drop_local_signaling()
	return true


## Guest: asks to come into a room; the host lets the guest in or not.
func join(room_code: String, name: String) -> bool:
	my_name = People.clean_name(name)
	var valid := room_code.length() == 6 and room_code.is_valid_int() if rooms != "lan" else not room_code.is_empty()
	if state != State.IDLE or my_name.is_empty() or not valid:
		return false
	_set_state(State.KNOCKING)
	if rooms == "auto":
		rooms = ROOM_SERVERS[1] if int(room_code.left(1)) >= 5 else ROOM_SERVERS[0]
	if rooms != "lan":
		_room_url = "%s/v1/rooms/%s" % [rooms.replace("http", "ws"), room_code]
		var reply := await _post("/v1/relay")
		_use_relay(JSON.parse_string((reply[3] as PackedByteArray).get_string_from_utf8()) if reply[1] == 200 else null)
	if state != State.KNOCKING:
		return false
	_make_client(room_code if rooms != "lan" else "")
	code = room_code
	client.join_session(room_code)
	_drop_local_signaling()
	return true


func leave() -> void:
	# Tube says session_left while leaving, which reads as the room closing on us.
	var leaving := client
	if leaving != null:
		if leaving.session_left.is_connected(_on_session_left):
			leaving.session_left.disconnect(_on_session_left)
		leaving.leave_session()
	_finish("left")


## Host: lets a knocking guest in, or turns them away. A full room turns everyone away.
func answer_knock(peer_id: int, allow: bool) -> void:
	if not peer_id in _knocking:
		return
	_knocking.erase(peer_id)
	if allow and people.size() >= People.MAX_PEOPLE:
		allow = false
	var tracker := _tracker()
	if tracker:
		tracker.send_data({"action": "allow" if allow else "deny", "peer_id": _peer_hash(peer_id)})


## The rooms servers know a guest by Tube's twenty-digit form of its id, as a string.
func _peer_hash(peer_id: int) -> String:
	return str(peer_id).pad_zeros(20)


## Host: asks a guest to leave.
func remove(peer_id: int) -> void:
	if is_host() and peer_id != 1 and client != null:
		client.kick_peer(peer_id)


func is_host() -> bool:
	return client != null and client.is_server


func my_id() -> int:
	return multiplayer.get_unique_id() if client != null and multiplayer.has_multiplayer_peer() else 0


## Thirty times a second from the viewer: head and hands in the scene's own frame.
func send_pose(head: Transform3D, left: Variant, right: Variant) -> void:
	if state != State.OPEN or people.size() < 2:
		return
	_sequence = (_sequence + 1) & 0xFFFF
	_pose.rpc(People.pack_pose(_sequence, head, left, right))


## Twenty milliseconds of the viewer's voice, already coded; lost ones are not sent again.
func send_voice(packet: PackedByteArray) -> void:
	if state != State.OPEN or people.size() < 2 or packet.is_empty() or packet.size() > 1200:
		return
	_voice.rpc(packet)


## Host: what it watches now, and the files or addresses its streams read from.
func show_media(info: Dictionary, streams: Dictionary) -> void:
	showing = info
	media_streams.clear()
	media_streams.merge(streams)
	if state == State.OPEN and people.size() > 1:
		_showing.rpc(info)


## Host: its video's position, every second and when it pauses, plays or jumps.
func send_clock(position_ms: int, playing: bool) -> void:
	if state == State.OPEN and people.size() > 1:
		_clock.rpc(position_ms, playing)


## Guest: direct connections for the host's media, made once and kept while in the room.
func open_media_links() -> void:
	if is_host() or state != State.OPEN or media_client != null:
		return
	media_client = Share.Client.new()
	media_proxy = Share.Proxy.new(media_client)
	for index in MEDIA_LINKS:
		var key := Vector2i(1, FILE_LINKS + index)
		_links[key] = _make_link(1, key.y)
		_links[key].connection.create_offer()


func media_ready() -> bool:
	return media_client != null and media_client.ready()


## Guest: whether to fetch a scene above ASK_ABOVE.
func fetch_scene(yes: bool) -> void:
	if not _scene_waiting:
		return
	_scene_waiting = false
	if yes:
		_fetch_files()
	else:
		scene_ready.emit(SceneRoom.limited(_scene_list, _scene_local), _scene_local, true)


func _process(_delta: float) -> void:
	for key: Vector2i in _links:
		_links[key].connection.poll()
	for peer: int in _senders:
		_senders[peer].poll()
	if _receiver != null:
		_receiver.poll()
	for peer: int in _media_servers:
		_media_servers[peer].poll()
	if media_client != null:
		var open := _open_channels(1, true)
		if open.size() != media_client._lanes.size() or not open.all(func(channel: Object) -> bool: return media_client._lanes.has(channel)):
			media_client.set_channels(open)
		media_client.poll()
		media_proxy.poll()


# Connection

func _make_client(room_code: String) -> void:
	client = TubeClient.new()
	var context := RoomContext.new()
	context.code = room_code
	context.app_id = APP_ID
	context.session_id_characters_set = "0123456789"
	if rooms != "lan":
		context.trackers_urls.assign([_room_url])
		context.stun_servers_urls = STUN
		context.turn_servers.assign(_relay)
	client.context = context
	client.multiplayer_root_node = self
	client.peer_signaling_timeout = 5.0
	# The host may take a while to open the door.
	client.peer_signaling_max_attempts = 24
	client._tracker_initiated.connect(_watch_room)
	client.session_created.connect(func() -> void:
		code = client.session_id
		_set_state(State.OPEN))
	client.session_joined.connect(func() -> void: _set_state(State.OPEN))
	client.peer_connected.connect(_peer_connected)
	client.peer_disconnected.connect(_peer_left)
	client.session_left.connect(_on_session_left)
	client.error_raised.connect(func(error: int, _message: String) -> void:
		if error == TubeClient.SessionError.JOIN_SESSION_FAILED:
			_finish("join_failed"))
	add_child(client)


## Rooms through the rooms servers go only through them: Tube's broadcast on the local network
## would let anyone on the same Wi-Fi with the code in without knocking.
func _drop_local_signaling() -> void:
	if rooms != "lan" and client != null and client._local_signaling_peer != null:
		client._local_signaling_peer.close()
		client._local_signaling_peer = null


func _tracker() -> TubeTracker:
	if client == null:
		return null
	for tracker: TubeTracker in client._trackers:
		if tracker.socket.get_ready_state() == WebSocketPeer.STATE_OPEN:
			return tracker
	return null


func _watch_room(tracker: TubeTracker) -> void:
	tracker.socket.heartbeat_interval = 30.0
	tracker.received_data.connect(func(data: Dictionary) -> void:
		if is_host() and data.get("action") == "knock" and str(data.get("peer_id", "")).is_valid_int():
			var peer := int(data.peer_id)
			if people.size() >= People.MAX_PEOPLE:
				tracker.send_data({"action": "deny", "peer_id": _peer_hash(peer)})
			elif not peer in _knocking:
				_knocking.append(peer)
				knocked.emit(peer)
		elif is_host() and data.get("action") == "gone":
			_knocking.erase(int(data.get("peer_id", 0))))
	tracker.disconnected.connect(func() -> void:
		var refusal := tracker.socket.get_close_code()
		if not is_host() and state == State.KNOCKING:
			_finish({4003: "refused", 4004: "no_room", 4005: "host_away", 4008: "full"}.get(refusal, "join_failed"))
		elif is_host() and state == State.OPEN and refusal not in [4000, 4004]:
			# The phone network dropped the room socket: come back, the room keeps for 10 minutes.
			await get_tree().create_timer(5.0).timeout
			if is_host() and state == State.OPEN:
				client._initiate_tracker(_room_url))


# Rooms servers

func _fastest_server() -> String:
	var asked := Time.get_ticks_msec()
	var winner := {"url": ""}
	for url in ROOM_SERVERS:
		var request := HTTPRequest.new()
		request.timeout = 10.0
		add_child(request)
		request.request_completed.connect(func(result: int, status: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
			request.queue_free()
			if result == HTTPRequest.RESULT_SUCCESS and status < 500 and winner.url.is_empty():
				winner.url = url)
		request.request(url + "/v1/relay", [], HTTPClient.METHOD_POST)
	while winner.url.is_empty() and Time.get_ticks_msec() - asked < 10500:
		await get_tree().process_frame
	return winner.url if not winner.url.is_empty() else ROOM_SERVERS[0]


## [result, status, headers, body], three tries of 5 s.
func _post(path: String) -> Array:
	var reply: Array = [HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray()]
	for attempt in 3:
		var request := HTTPRequest.new()
		request.timeout = 5.0
		add_child(request)
		request.request(rooms + path, [], HTTPClient.METHOD_POST)
		reply = await request.request_completed
		request.queue_free()
		if reply[0] == HTTPRequest.RESULT_SUCCESS:
			break
	return reply


## Our TURN relay, for Tube's connection only: poses, names and voices may take it, scene files never.
func _use_relay(given: Variant) -> void:
	_relay.clear()
	if not given is Dictionary or not given.get("urls") is Array:
		return
	for url: Variant in given.urls:
		_relay.append({"urls": str(url), "username": str(given.get("username", "")), "credential": str(given.get("credential", ""))})


# People

func _peer_connected(id: int) -> void:
	if not is_host() and id == 1:
		_hello.rpc_id(1, my_name)


func _peer_left(id: int) -> void:
	for key: Vector2i in _links.keys():
		if key.x == id:
			_links[key].connection.close()
			_links.erase(key)
	_senders.erase(id)
	if _media_servers.has(id):
		_media_servers[id].close()
		_media_servers.erase(id)
	_last_sequence.erase(id)
	if people.erase(id) and is_host():
		_roster.rpc(people)
	people_changed.emit()


@rpc("any_peer", "call_remote", "reliable")
func _hello(name: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not is_host() or people.has(sender):
		return
	var clean := People.clean_name(name)
	var seat := People.free_seat(people.values().map(func(person: Dictionary) -> int: return int(person.seat)))
	if seat < 0:
		client.kick_peer(sender)
		return
	people[sender] = {"name": clean if not clean.is_empty() else "?", "seat": seat}
	_roster.rpc(people)
	people_changed.emit()
	_scene_list_for.rpc_id(sender, scene_text)
	if not showing.is_empty():
		_showing.rpc_id(sender, showing)


@rpc("authority", "call_remote", "reliable")
func _roster(given: Dictionary) -> void:
	var kept := {}
	for key: Variant in given:
		var person: Variant = given[key]
		if (key is int) and person is Dictionary and kept.size() < People.MAX_PEOPLE:
			kept[key] = {"name": People.clean_name(person.get("name")), "seat": clampi(int(person.get("seat", 0)), 0, People.MAX_PEOPLE - 1)}
	people = kept
	people_changed.emit()


@rpc("any_peer", "call_remote", "unreliable_ordered", POSE_CHANNEL)
func _pose(data: PackedByteArray) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if not people.has(sender):
		return
	var pose := People.unpack_pose(data)
	if pose.is_empty() or not People.newer(int(pose.sequence), int(_last_sequence.get(sender, -1))):
		return
	_last_sequence[sender] = int(pose.sequence)
	pose_received.emit(sender, pose)


@rpc("authority", "call_remote", "reliable")
func _showing(info: Dictionary) -> void:
	showing = info
	showing_received.emit(info)


@rpc("authority", "call_remote", "unreliable_ordered", POSE_CHANNEL)
func _clock(position_ms: int, playing: bool) -> void:
	clock_received.emit(position_ms, playing)


@rpc("any_peer", "call_remote", "unreliable_ordered", POSE_CHANNEL)
func _voice(data: PackedByteArray) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if people.has(sender) and data.size() <= 1200:
		voice_received.emit(sender, data)


# Scene

@rpc("authority", "call_remote", "reliable")
func _scene_list_for(text: String) -> void:
	var list := SceneRoom.read(text)
	if list.is_empty():
		scene_ready.emit({}, {}, true)
		return
	_scene_list = list
	var own: Array[String] = []
	var player: Node = app if app != null else get_parent()
	if player != null and player.get("scene_import") != null:
		own = SceneRoom.own_paths(player)
	var planned: Dictionary = await _in_thread(func() -> Dictionary: return SceneRoom.plan(list, files, own))
	if state != State.OPEN:
		return
	_scene_local = planned.local
	if (planned.wanted as Array).is_empty():
		scene_ready.emit(list, _scene_local, false)
	elif int(planned.bytes) > ASK_ABOVE:
		_scene_waiting = true
		scene_too_big.emit(int(planned.bytes))
	else:
		_fetch_files()


func _fetch_files() -> void:
	for index in FILE_LINKS:
		_links[Vector2i(1, index)] = _make_link(1, index)
		_links[Vector2i(1, index)].connection.create_offer()
	_receiver = Transfer.Receiver.new(files, _scene_list.files, _scene_local)
	var begun := Time.get_ticks_msec()
	var channels_set := false
	while state == State.OPEN and _receiver != null:
		var open := _open_channels(1)
		if not open.is_empty() and not channels_set:
			_receiver.set_channels(open)
			channels_set = true
		elif channels_set and open.size() != (_receiver._lanes as Array).size():
			if open.is_empty():
				channels_set = false
				begun = Time.get_ticks_msec()
			else:
				_receiver.set_channels(open)
		if not channels_set and Time.get_ticks_msec() - begun > DIRECT_WAIT * 1000.0:
			# No direct connection: the relay never carries scene files.
			_receiver = null
			_close_links(1)
			scene_ready.emit(SceneRoom.limited(_scene_list, _scene_local), _scene_local, true)
			return
		scene_progress.emit(_receiver.fraction())
		if _receiver.done():
			break
		await get_tree().process_frame
	if _receiver == null or state != State.OPEN:
		return
	for info: Dictionary in _scene_list.files:
		if files.has(str(info.sha)):
			_scene_local[str(info.sha)] = files.path_of(str(info.sha))
	_receiver = null
	_close_links(1)
	var complete := (_scene_list.files as Array).all(func(info: Dictionary) -> bool: return _scene_local.has(str(info.sha)))
	scene_ready.emit(_scene_list if complete else SceneRoom.limited(_scene_list, _scene_local), _scene_local, not complete)


func _open_channels(peer: int, media := false) -> Array:
	var open: Array = []
	for key: Vector2i in _links:
		if key.x == peer and (key.y >= FILE_LINKS) == media and _links[key].channel.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
			open.append(_links[key].channel)
	return open


## The scene's links only: those for media stay for the room.
func _close_links(peer: int) -> void:
	for key: Vector2i in _links.keys():
		if key.x == peer and key.y < FILE_LINKS:
			_links[key].connection.close()
			_links.erase(key)


## A connection for scene files: address discovery only, never the relay, so it goes direct or fails.
func _make_link(peer: int, index: int) -> Dictionary:
	var connection := WebRTCPeerConnection.new()
	connection.initialize({"iceServers": Array(STUN).map(func(url: String) -> Dictionary: return {"urls": url})} if rooms != "lan" else {})
	var channel := connection.create_data_channel("scene", {"negotiated": true, "id": 1, "ordered": true})
	connection.session_description_created.connect(func(type: String, sdp: String) -> void:
		connection.set_local_description(type, sdp)
		_link_description.rpc_id(peer, index, type, sdp))
	connection.ice_candidate_created.connect(func(media: String, line: int, sdp: String) -> void:
		# A relay candidate cannot appear without TURN servers; refuse one all the same.
		if not " typ relay" in sdp:
			_link_candidate.rpc_id(peer, index, media, line, sdp))
	return {"connection": connection, "channel": channel}


@rpc("any_peer", "call_remote", "reliable")
func _link_description(index: int, type: String, sdp: String) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if index < 0 or index >= FILE_LINKS + MEDIA_LINKS or not type in ["offer", "answer"] or not people.has(sender):
		return
	var key := Vector2i(sender, index)
	if not _links.has(key):
		if not is_host() or type != "offer":
			return
		_links[key] = _make_link(sender, index)
	_links[key].connection.set_remote_description(type, sdp)
	if is_host() and index >= FILE_LINKS:
		if not _media_servers.has(sender):
			_media_servers[sender] = Share.Server.new()
			# The same dictionary: a new video is served to everyone already linked.
			_media_servers[sender].streams = media_streams
		_watch_media(sender)
	elif is_host():
		if not _senders.has(sender):
			_senders[sender] = Transfer.Sender.new(scene_paths)
		_watch_sender(sender)


func _watch_sender(peer: int) -> void:
	if not _senders.has(peer) or _senders[peer].has_meta("watched"):
		return
	_senders[peer].set_meta("watched", true)
	var count := 0
	while _senders.has(peer) and state == State.OPEN:
		var open := _open_channels(peer)
		if open.size() != count:
			count = open.size()
			_senders[peer].set_channels(open)
		await get_tree().create_timer(0.25).timeout


func _watch_media(peer: int) -> void:
	if not _media_servers.has(peer) or _media_servers[peer].has_meta("watched"):
		return
	_media_servers[peer].set_meta("watched", true)
	var count := 0
	while _media_servers.has(peer) and state == State.OPEN:
		var open := _open_channels(peer, true)
		if open.size() != count:
			count = open.size()
			_media_servers[peer].set_channels(open)
		await get_tree().create_timer(0.25).timeout


@rpc("any_peer", "call_remote", "reliable")
func _link_candidate(index: int, media: String, line: int, sdp: String) -> void:
	var key := Vector2i(multiplayer.get_remote_sender_id(), index)
	if _links.has(key) and not " typ relay" in sdp:
		_links[key].connection.add_ice_candidate(media, line, sdp)


# Housekeeping

func _set_state(value: State) -> void:
	if state != value:
		state = value
		state_changed.emit(value)


func _on_session_left() -> void:
	_finish("closed")


func _finish(reason: String) -> void:
	if state == State.IDLE or state == State.CLOSED:
		return
	for key: Vector2i in _links:
		_links[key].connection.close()
	_links.clear()
	_senders.clear()
	_receiver = null
	for peer: int in _media_servers:
		_media_servers[peer].close()
	_media_servers.clear()
	if media_proxy != null:
		media_proxy.close()
	media_proxy = null
	media_client = null
	showing = {}
	media_streams.clear()
	_knocking.clear()
	people.clear()
	if client != null:
		var old := client
		client = null
		old.queue_free()
	# The next room may be on the other server: chosen again from its code or speed.
	if rooms != "lan":
		rooms = "auto"
	_set_state(State.CLOSED)
	closed.emit(reason)
	state = State.IDLE


## Runs work off the main thread and waits for it there.
func _in_thread(work: Callable) -> Variant:
	var thread := Thread.new()
	_threads.append(thread)
	thread.start(work)
	while thread.is_alive():
		await get_tree().process_frame
	_threads.erase(thread)
	return thread.wait_to_finish()
