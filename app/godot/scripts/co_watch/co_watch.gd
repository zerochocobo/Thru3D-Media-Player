extends Node
## Co-watch in the player, Debug builds only for now: the room (room.gd), the host's scene shown to
## guests (scene_room.gd), everyone's head and hands sent thirty times a second and shown as
## avatars, and each guest put in a seat beside the host. The scene menu's room page drives it
## through command() and reads snapshot().

const Room := preload("res://scripts/co_watch/room.gd")
const SceneRoom := preload("res://scripts/co_watch/scene_room.gd")
const People := preload("res://scripts/co_watch/people.gd")
const Avatar := preload("res://scripts/co_watch/avatar.gd")

const SEND_EVERY := 1.0 / 30.0
## A guest keeps trying to take a seat this long after the host's scene is on show.
const PLACE_FOR := 10.0
const PLACE_EVERY := 0.5
## How long the reason a room ended stays on the room page.
const NOTICE_FOR := 8.0

var app: Node
var room: Room
var visit: SceneRoom
## Host: who knocks, in order.
var knocks: Array[int] = []
## Guest: the host's scene, while it comes and after.
var progress := -1.0
var too_big := 0
var limited := false
var notice := ""
var _notice_until := 0.0
var _avatars: Dictionary = {}
var _holder: Node3D
var _send_due := 0.0
## Guest: the host's scene is on show, and whether this guest has been seated in it.
var _visited := false
var _placed := false
var _place_since := 0.0
var _place_due := 0.0
var _host_head: Variant = null


static func offered() -> bool:
	return Room.available()


func setup(owner: Node) -> void:
	app = owner
	room = Room.new()
	room.name = "Room"
	room.app = app
	add_child(room)
	visit = SceneRoom.new()
	visit.name = "Visit"
	visit.app = app
	add_child(visit)
	_holder = Node3D.new()
	_holder.name = "CoWatchPeople"
	app.add_child.call_deferred(_holder)
	room.state_changed.connect(func(_state: int) -> void: _changed())
	room.knocked.connect(_knocked)
	room.people_changed.connect(_sync_avatars)
	room.pose_received.connect(_pose_received)
	room.scene_ready.connect(_scene_ready)
	room.scene_too_big.connect(func(bytes: int) -> void:
		too_big = bytes
		_show_page())
	room.scene_progress.connect(func(fraction: float) -> void: progress = fraction)
	room.closed.connect(_closed)


func my_name() -> String:
	return People.clean_name(app.settings.get_value("co_watch", "name", ""))


## What the room page shows.
func snapshot() -> Dictionary:
	if notice != "" and Time.get_ticks_msec() / 1000.0 > _notice_until and room.state == Room.State.IDLE:
		notice = ""
	var people: Array = []
	var mine := room.my_id()
	var ids: Array = room.people.keys()
	ids.sort_custom(func(a: int, b: int) -> bool: return int(room.people[a].seat) < int(room.people[b].seat))
	for id: int in ids:
		people.append({"id": id, "name": str(room.people[id].name), "seat": int(room.people[id].seat), "me": id == mine, "host": id == 1})
	return {"state": ["idle", "opening", "knocking", "open", "idle"][room.state], "host": room.is_host(), "code": room.code,
		"name": my_name(), "allowed": SceneRoom.room_allowed(app), "people": people, "knocks": knocks.duplicate(),
		"progress": progress, "too_big": too_big, "limited": limited, "notice": notice,
		"visiting": visit.visiting, "saving": visit.manifest.get("save") == true}


func command(value: Dictionary) -> void:
	match str(value.get("op", "")):
		"name":
			var cleaned := People.clean_name(value.get("value", ""))
			if not cleaned.is_empty():
				app.settings.set_value("co_watch", "name", cleaned)
				app.settings.save(app.settings_path)
		"open": _open()
		"join":
			if not my_name().is_empty() and room.state == Room.State.IDLE:
				_reset_guest()
				notice = ""
				room.join(str(value.get("code", "")), my_name())
		"leave": room.leave()
		"allow", "deny":
			var peer := int(value.get("peer", 0))
			knocks.erase(peer)
			room.answer_knock(peer, value.op == "allow")
		"remove": room.remove(int(value.get("peer", 0)))
		"fetch":
			too_big = 0
			room.fetch_scene(bool(value.get("yes", false)))
	_changed()


func _open() -> void:
	if room.state != Room.State.IDLE or my_name().is_empty() or not SceneRoom.room_allowed(app):
		return
	notice = ""
	knocks.clear()
	# Everyone in the room sees the same scene: it stays as it is until the room closes.
	app.set_room_scene_locked(true)
	var opened: bool = await room.open(my_name(), SceneRoom.gather(app, false))
	if not opened and room.state == Room.State.IDLE and not visit.visiting:
		app.set_room_scene_locked(false)


func _knocked(peer: int) -> void:
	if not knocks.has(peer):
		knocks.append(peer)
	_show_page()


func _scene_ready(list: Dictionary, local: Dictionary, was_limited: bool) -> void:
	too_big = 0
	progress = -1.0
	limited = was_limited
	if list.is_empty() or room.state != Room.State.OPEN:
		return
	var shown: bool = await visit.visit(list, local)
	if not shown and not visit.failed.is_empty():
		# The host's scene does not load here: staying would mean sitting in the dark.
		push_warning("co-watch: the host's scene did not load: " + visit.failed)
		room.leave()
		_set_notice("unshown")
		return
	if not shown:
		limited = true
		return
	_visited = true
	_placed = false
	_place_since = Time.get_ticks_msec() / 1000.0
	_changed()


func _closed(reason: String) -> void:
	knocks.clear()
	_set_notice(reason)
	for peer: int in _avatars.keys():
		_avatars[peer].queue_free()
	_avatars.clear()
	if visit.visiting:
		await visit.leave()
	app.set_room_scene_locked(false)
	_reset_guest()
	_changed()


func _reset_guest() -> void:
	_visited = false
	_placed = false
	_host_head = null
	progress = -1.0
	too_big = 0
	limited = false


func _set_notice(reason: String) -> void:
	var text: String = {"refused": "The host did not let you in", "no_room": "No room with this code",
		"host_away": "The host is away", "full": "The room is full", "join_failed": "Could not reach the room",
		"rooms_refused": "Could not open a room", "closed": "The room has closed",
		"unshown": "The host's scene could not be shown here"}.get(reason, "")
	notice = text
	_notice_until = Time.get_ticks_msec() / 1000.0 + NOTICE_FOR


func _sync_avatars() -> void:
	var mine := room.my_id()
	for peer: int in _avatars.keys():
		if not room.people.has(peer):
			_avatars[peer].queue_free()
			_avatars.erase(peer)
	for peer: int in room.people:
		if peer == mine:
			continue
		var person: Dictionary = room.people[peer]
		var avatar: Node3D = _avatars.get(peer)
		if avatar != null and (avatar.person_name != str(person.name) or avatar.colour != People.COLOURS[clampi(int(person.seat), 0, People.COLOURS.size() - 1)]):
			avatar.queue_free()
			avatar = null
		if avatar == null:
			avatar = Avatar.new(str(person.name), int(person.seat))
			avatar.name = "Person%d" % peer
			_holder.add_child(avatar)
			_avatars[peer] = avatar
	_changed()


func _pose_received(peer: int, pose: Dictionary) -> void:
	if _avatars.has(peer):
		_avatars[peer].push(pose, Time.get_ticks_msec() / 1000.0)
	if peer == 1:
		_host_head = pose.head


## The scene's own frame, without its scale: imported scenes move under the viewer, the built-in
## ones keep still and move the viewer. Null where no room's scene is on show.
func frame() -> Variant:
	var scenes: Node = app.get("scene_import")
	if scenes != null and not str(scenes.active_id).is_empty():
		var root: Variant = scenes.get("_root")
		if root is Node3D and (root as Node3D).is_inside_tree():
			var place: Transform3D = (root as Node3D).global_transform
			return Transform3D(place.basis.orthonormalized(), place.origin)
		return null
	if app._cinema_scene_active() or app._beach_active():
		return (app.cinema_environment as Node3D).global_transform
	return null


func _process(delta: float) -> void:
	if room == null or room.state != Room.State.OPEN:
		return
	# Until the host's scene is on show, a guest's place means nothing in it: it neither sends
	# its head nor shows the others.
	var showing := room.is_host() or _visited
	if _holder:
		_holder.visible = showing
	var place: Variant = frame()
	if place == null or not showing:
		return
	var inverse := (place as Transform3D).affine_inverse()
	var camera: Node3D = app.xr_camera
	var head := inverse * camera.global_transform
	_holder.global_transform = place
	for peer: int in _avatars:
		_avatars[peer].viewer_head = head.origin
	_send_due -= delta
	if _send_due <= 0.0:
		_send_due += SEND_EVERY
		if _send_due < 0.0:
			_send_due = SEND_EVERY
		room.send_pose(head, _hand(inverse, app.left_controller), _hand(inverse, app.right_controller))
	if not room.is_host() and _visited and not _placed:
		_take_seat(place)


func _hand(inverse: Transform3D, controller: XRController3D) -> Variant:
	if controller == null or not controller.get_is_active() or not controller.get_has_tracking_data():
		return null
	return inverse * controller.global_transform


## Guest: once the host's scene is on show and the host's head has come, sits beside the host.
func _take_seat(place: Transform3D) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - _place_since > PLACE_FOR:
		_placed = true
		return
	if not _host_head is Transform3D or now < _place_due:
		return
	_place_due = now + PLACE_EVERY
	var mine := room.my_id()
	if not room.people.has(mine):
		return
	var cinema: bool = app._cinema_scene_active() and app.cinema_environment == app.get("grand_cinema_environment")
	var seat := People.seat_transform(_host_head, int(room.people[mine].seat), cinema)
	var world := place * seat
	var forward := -world.basis.z
	var heading := atan2(-forward.x, -forward.z)
	var others: Array = []
	for peer: int in _avatars:
		if (_avatars[peer] as Node3D).visible:
			others.append(place * (_avatars[peer].head_position() as Vector3))
	var host: Node = app.cinema_environment if app._cinema_scene_active() or app._beach_active() else app.get("scene_import")
	if host != null and host.has_method("place_viewer") and host.place_viewer(world.origin, heading, others):
		_placed = true


func _changed() -> void:
	var menu: Node = app.get("scenery_menu")
	if menu != null and menu.visible and menu.get("view") == "room":
		menu.refresh()


## Brings up the room page: someone knocks, or the host's scene needs asking about.
func _show_page() -> void:
	var menu: Node = app.get("scenery_menu")
	var scenery: Node = app.get("scenery")
	if menu == null or scenery == null:
		return
	if not menu.visible:
		scenery.open()
	menu.show_room()
