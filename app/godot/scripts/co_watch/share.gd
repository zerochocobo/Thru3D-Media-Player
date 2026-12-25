extends Node
## What the host watches, watched by everyone in the room. The host's video, picture or web page
## is described to guests as it changes; a guest's headset opens the same: a web page at its
## address, a public video at its address, and the host's own files (or network sources the host
## is playing) read from the host over direct connections and served to the guest's player on
## the headset itself (media_share.gd). The host's video position goes out every second; a guest
## more than DRIFT off jumps to it, and pauses and plays with the host.

const Share := preload("res://scripts/co_watch/media_share.gd")
const SYNC_EVERY := 1.0
## How far a guest may drift from the host before it jumps.
const DRIFT := 1.5
## A guest's video jumps at most this often, so a slow start does not loop on seeking.
const SEEK_GAP := 4.0
## A jump of the host's or this guest's position, in milliseconds, beyond any drift.
const JUMP := 3000
const DIRECT_WAIT := 20.0
const PICTURE_LIMIT := 64 * 1024 * 1024

var app: Node
var room: Node
## Guest: why the host's media is not shown here ("" when it is).
var notice := ""
## Host: what is shared now, for the report.
var current: Dictionary = {}

var _stream := 0
var _sources: Dictionary = {}
var _clock_due := 0.0
var _sent_playing := false
var _sent_position := -1
var _sent_at := 0.0
var _probing := ""
var _sizes: Dictionary = {}

var _followed := ""
var _opened := ""
var _applied_mode: Dictionary = {}
var _host_position := -1
var _host_playing := false
var _host_at := 0.0
var _seek_after := 0.0
var _sync_due := 0.0
## The guest paused or jumped on their own: left alone until the host pauses, plays or jumps.
var _own := false
var _set_play := -1
var _last_here := -1
var _last_here_at := 0.0
var _kept_picture := {}
var _busy := false


func setup(owner: Node, given_room: Node) -> void:
	app = owner
	room = given_room
	room.clock_received.connect(func(position_ms: int, playing: bool) -> void:
		if _host_position >= 0 and (playing != _host_playing or absi(position_ms - _host_estimate()) > JUMP):
			_detach(false)
		_host_position = position_ms
		_host_playing = playing
		_host_at = Time.get_ticks_msec() / 1000.0)
	room.closed.connect(func(_reason: String) -> void: _room_closed())


func _detach(own: bool) -> void:
	_own = own
	_set_play = -1
	_last_here = -1


func report() -> Dictionary:
	return {"current": current, "followed": _followed, "opened": _opened, "notice": notice, "own": _own,
		"host_position": _host_estimate(), "position": _position(), "playing": _playing(),
		"sent": _sent_bytes(), "received": room.media_client.received if room.media_client != null else 0,
		"page": _page_report()}


## What the share check sees of the browser: whether it counts as in front, and the page's site only.
func _page_report() -> Dictionary:
	var browser: Variant = _browser()
	if browser == null:
		return {}
	var url := str(browser.data.get("url", "")) if not browser.data.get("private", false) else ""
	return {"active": browser.active(), "opened": browser.opened, "site": url.get_slice("//", 1).get_slice("/", 0),
		"scheme": url.get_slice(":", 0), "public": _public(url)}


func _browser() -> Variant:
	var menu: Variant = app.get("recent_menu")
	return menu.get("web_browser") if menu != null else null


func _process(delta: float) -> void:
	if room.state != room.State.OPEN:
		return
	if room.is_host():
		_host_tick(delta)
	else:
		_guest_tick(delta)


# Host

func _host_tick(delta: float) -> void:
	var described := _describe()
	var info: Dictionary = described[0]
	if info != current:
		var key := str(info.get("id", ""))
		if key != str(current.get("id", "")):
			_sent_position = -1
		current = info
		room.show_media(info, described[1])
	if str(info.get("kind", "")) != "video":
		return
	var position := _position()
	var playing := _playing()
	var now := Time.get_ticks_msec() / 1000.0
	var expected := _sent_position + (int((now - _sent_at) * 1000.0) if _sent_playing else 0)
	_clock_due -= delta
	if _clock_due <= 0.0 or playing != _sent_playing or absi(position - expected) > 2000:
		_clock_due = SYNC_EVERY
		_sent_playing = playing
		_sent_position = position
		_sent_at = now
		room.send_clock(position, playing)


## [info, {stream id: source}] for what the host shows now.
func _describe() -> Array:
	# A page in front is what the host looks at, even with a picture or a video still open behind it.
	var browser: Variant = _browser()
	if browser != null and browser.active():
		var url := str(browser.data.get("url", ""))
		if _public(url) and not browser.data.get("private", false):
			return [{"kind": "web", "id": "web:" + url, "url": url}, {}]
	var photo: Node = app.get("photo")
	if app.get("photo_active") and photo != null and str(photo.local_uri).begins_with("file://"):
		var path := _path_of(str(photo.local_uri))
		if not path.is_empty():
			var stream := _stream_for(path)
			var size := _size_of(path)
			if size > 0 and size <= PICTURE_LIMIT:
				return [{"kind": "picture", "id": "picture:" + path, "stream": stream, "size": size,
					"name": str(photo.display_name), "ext": path.get_extension().to_lower(),
					"layout": _layout(photo), "geometry": int(photo.geometry)}, {stream: path}]
	var video: Node = app.get("video")
	if video != null and str(video.media.state) not in ["", "closed", "failed"] and not str(video.local_uri).is_empty():
		var uri := str(video.local_uri)
		var info := {"kind": "video", "id": "video:" + uri, "name": str(video.display_name),
			"layout": video.stereo_layout(), "geometry": int(video.geometry), "fov": int(video.fisheye_fov)}
		if _public(uri):
			info.url = uri
			return [info, {}]
		var source := _path_of(uri) if uri.begins_with("file://") else ""
		var size := _size_of(source) if not source.is_empty() else 0
		if source.is_empty() and preload("res://scripts/platform_methods.gd").supports(video.platform, "mpv_share_url"):
			# A cloud, SMB or media-server video: read from the player's own server on this headset.
			source = str(video.platform.call("mpv_share_url", int(video.media.session_id)))
			size = int(_sizes.get(source, 0))
			if size <= 0 and not source.is_empty():
				_probe(source)
		if source.is_empty():
			info.unavailable = true
			return [info, {}]
		if size <= 0:
			# Its size comes from the player's own server first.
			info.pending = true
			return [info, {}]
		var stream := _stream_for(source)
		info.stream = stream
		info.size = size
		return [info, {stream: source}]
	return [{}, {}]


## 0 flat, 1 side by side, 2 over-under, 3 and 4 their half-width forms.
static func _layout(surface: Node) -> int:
	if not surface.stereo_sbs:
		return 0
	return (4 if surface.top_bottom else 3) if surface.stereo_half else (2 if surface.top_bottom else 1)


func _stream_for(source: String) -> int:
	if not _sources.has(source):
		_stream = (_stream + 1) % 60000
		_sources[source] = _stream + 1
	return int(_sources[source])


static func _path_of(uri: String) -> String:
	var path := uri.trim_prefix("file://")
	if FileAccess.file_exists(path):
		return path
	var decoded := path.uri_decode()
	return decoded if FileAccess.file_exists(decoded) else ""


static func _size_of(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_length() if file else 0


## An address a guest's headset can reach too: not this headset, not the home network.
static func _public(uri: String) -> bool:
	if not (uri.begins_with("http://") or uri.begins_with("https://")):
		return false
	var authority := uri.get_slice("//", 1).get_slice("/", 0).get_slice("?", 0).get_slice("#", 0)
	# get_slice(…, -1) is empty in Godot: take the part after the last "@" by count.
	var host := authority.get_slice("@", authority.get_slice_count("@") - 1).get_slice(":", 0).to_lower()
	if host in ["localhost", ""] or host.ends_with(".local") or host.begins_with("127.") or host.begins_with("10.") or host.begins_with("192.168.") or host.begins_with("169.254."):
		return false
	if host.begins_with("172."):
		var second := int(host.get_slice(".", 1))
		if second >= 16 and second <= 31:
			return false
	return true


## The size of a network source, from the player's own server (a one-byte read).
func _probe(url: String) -> void:
	if _probing == url:
		return
	_probing = url
	var request := HTTPRequest.new()
	request.timeout = 10.0
	add_child(request)
	request.request(url, ["Range: bytes=0-0"])
	var reply: Array = await request.request_completed
	request.queue_free()
	_probing = ""
	for header: String in reply[2]:
		if header.to_lower().begins_with("content-range:") and "/" in header:
			var total := header.get_slice("/", 1).strip_edges()
			if total.is_valid_int():
				_sizes[url] = int(total)


func _position() -> int:
	var video: Node = app.get("video")
	return int(video.control.display_position_ms()) if video != null and video.get("control") != null else -1


func _playing() -> bool:
	var video: Node = app.get("video")
	return video != null and bool(video.requested_play) and str(video.media.state) not in ["ended", "closed", "failed"]


func _sent_bytes() -> int:
	var total := 0
	for peer: int in room._media_servers:
		total += int(room._media_servers[peer].sent)
	return total


# Guest

func _host_estimate() -> int:
	if _host_position < 0:
		return -1
	return _host_position + (int((Time.get_ticks_msec() / 1000.0 - _host_at) * 1000.0) if _host_playing else 0)


func _guest_tick(delta: float) -> void:
	# The host's scene first: opening media during the visit would be undone by it.
	if _busy or not app.co_watch._visited:
		return
	var info: Dictionary = room.showing
	var key := str(info.get("id", ""))
	if info.get("pending", false):
		return
	if key != _followed:
		_follow(info)
		return
	if _opened == "video":
		_sync_video(delta)
		_apply_mode(info)


func _follow(info: Dictionary) -> void:
	_busy = true
	var key := str(info.get("id", ""))
	notice = ""
	match str(info.get("kind", "")):
		"web":
			_close_ours("web")
			_open_web(str(info.url))
			_opened = "web"
		"picture":
			room.open_media_links()
			if await _wait_direct():
				var path: String = await _fetch_picture(info)
				if not path.is_empty() and str(room.showing.get("id", "")) == key:
					_close_ours("picture")
					_open_picture(path, info)
					_opened = "picture"
			else:
				notice = "no_direct"
		"video":
			if info.get("unavailable", false):
				notice = "unshareable"
			elif info.has("url"):
				_open_video(str(info.url), info)
			else:
				room.open_media_links()
				if await _wait_direct():
					room.media_proxy.sizes[int(info.stream)] = int(info.size)
					_open_video(room.media_proxy.url(int(info.stream), str(info.get("name", "video"))), info)
				else:
					notice = "no_direct"
		_:
			_close_ours("")
			_opened = ""
	_followed = key
	_busy = false
	app.co_watch._changed()


func _wait_direct() -> bool:
	var since := Time.get_ticks_msec()
	while room.state == room.State.OPEN and not room.media_ready() and Time.get_ticks_msec() - since < DIRECT_WAIT * 1000.0:
		await get_tree().process_frame
	return room.media_ready()


## Closes what this guest opened to follow the host, unless the next thing replaces it anyway.
func _close_ours(next: String) -> void:
	if _opened.is_empty() or _opened == next:
		return
	if _opened == "video" or _opened == "picture":
		app._close_current_media(false)
	elif _opened == "web":
		app.recent_menu.web_browser.close(true)
		app.recent_menu.refresh()
	_opened = ""
	_applied_mode = {}


func _open_web(url: String) -> void:
	if app.get("video") != null and _opened in ["video", "picture"]:
		app._close_current_media(false)
	app._show_full_library()
	app.recent_menu._activate(app.recent_menu.NAV_BASE + app.recent_menu.Section.WEB)
	app.recent_menu.web_browser.open(url)


func _open_video(uri: String, info: Dictionary) -> void:
	if _opened == "web":
		app.recent_menu.web_browser.close(true)
	if _opened == "picture" or app.get("photo_active"):
		app.photo.close_image()
		app.photo_active = false
		app.player_menu = app.video_menu
	var video: Node = app.video
	video.cast_token = 0
	video.loop_enabled = false
	video.requested_play = _host_playing or _host_position < 0
	var start := maxi(0, _host_estimate())
	# Not kept in this guest's history or remembered modes: the address is the room's, for now.
	if video.open_local(uri, str(info.get("name", "Video")), start, false, false, "", {"external_temporary": true}):
		_opened = "video"
		_applied_mode = {}
		_detach(false)
		_seek_after = Time.get_ticks_msec() / 1000.0 + SEEK_GAP
		app._show_player_menu()
	else:
		notice = "unshareable"


func _apply_mode(info: Dictionary) -> void:
	var video: Node = app.video
	var mode := {"layout": int(info.get("layout", 0)), "geometry": int(info.get("geometry", 0)), "fov": int(info.get("fov", 0))}
	if mode == _applied_mode or str(video.media.state) in ["", "opening", "closed", "failed"]:
		return
	_applied_mode = mode
	if int(video.geometry) != mode.geometry:
		video.set_projection(mode.geometry)
	if video.stereo_layout() != mode.layout:
		video.set_stereo_layout(mode.layout)
	if mode.fov > 0 and int(video.fisheye_fov) != mode.fov:
		video.set_fisheye_fov(mode.fov)


func _sync_video(delta: float) -> void:
	_sync_due -= delta
	if _sync_due > 0.0:
		return
	_sync_due = 0.5
	var video: Node = app.video
	if str(video.media.state) in ["", "opening", "closed", "failed"] or _host_position < 0:
		return
	var here := _position()
	var now := Time.get_ticks_msec() / 1000.0
	if not _own and _took_over(video, here, now):
		_own = true
	_last_here = here
	_last_here_at = now
	if _own:
		return
	if _host_playing != bool(video.requested_play):
		if _host_playing:
			video.toggle_play()
		else:
			video.pause_playback()
	_set_play = 1 if _host_playing else 0
	var host := _host_estimate()
	if here >= 0 and absf(host - here) > DRIFT * 1000.0 and now > _seek_after:
		_seek_after = now + SEEK_GAP
		video.seek_absolute(host)


## A pause, play or jump this headset did not get from the host. A stall only holds the position
## still, so only a jump back, or ahead of where playing would have taken it, counts.
func _took_over(video: Node, here: int, now: float) -> bool:
	if _set_play >= 0 and bool(video.requested_play) != (_set_play == 1):
		return true
	if here < 0 or _last_here < 0 or now < _seek_after:
		return false
	var ahead := int((now - _last_here_at) * 1000.0) if bool(video.requested_play) else 0
	return here < _last_here - JUMP or here > _last_here + ahead + JUMP


static func _length_of(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ) if not path.is_empty() else null
	return file.get_length() if file != null else -1


## The host's picture, whole, into the visit's viewing folder.
func _fetch_picture(info: Dictionary) -> String:
	var size := int(info.size)
	# Back to the picture shown before (a page over it closed): the copy here is still good.
	if _kept_picture.get("id") == str(info.get("id", "")) and _length_of(str(_kept_picture.get("path", ""))) == size:
		return str(_kept_picture.path)
	var data := PackedByteArray()
	var offset := 0
	while offset < size:
		var length := mini(256 * 1024, size - offset)
		var piece := {"data": PackedByteArray(), "end": false, "ok": false}
		var id: int = room.media_client.read(int(info.stream), offset, length,
			func(_start: int, bytes: PackedByteArray) -> void: piece.data = (piece.data as PackedByteArray) + bytes,
			func(ok: bool) -> void:
				piece.end = true
				piece.ok = ok)
		if id == 0:
			return ""
		var since := Time.get_ticks_msec()
		while not piece.end and room.state == room.State.OPEN and Time.get_ticks_msec() - since < 30000:
			await get_tree().process_frame
		if not piece.ok or (piece.data as PackedByteArray).size() != length:
			return ""
		data.append_array(piece.data)
		offset += length
	var folder := "user://co_watch/viewing"
	DirAccess.make_dir_recursive_absolute(folder)
	var path := ProjectSettings.globalize_path(folder.path_join("picture-%d.%s" % [int(info.stream), str(info.get("ext", "jpg"))]))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return ""
	file.store_buffer(data)
	file.close()
	_kept_picture = {"id": str(info.get("id", "")), "size": size, "path": path}
	return path


func _open_picture(path: String, info: Dictionary) -> void:
	if _opened == "web":
		app.recent_menu.web_browser.close(true)
	app.video.close_video()
	app.photo_active = true
	app.player_menu = app.photo_menu
	var uri := "file://" + path
	app.photo.open_image(uri, str(info.get("name", path.get_file())), [{"uri": uri, "title": str(info.get("name", "")), "kind": "image"}])
	app._show_player_menu()
	# The copy's name says nothing of its shape: the host's choice is applied once it shows.
	await get_tree().create_timer(0.5).timeout
	if int(info.get("geometry", 0)) != int(app.photo.geometry):
		app.photo.set_projection(int(info.geometry))
	var layout := int(info.get("layout", 0))
	layout = 1 if layout == 3 else 2 if layout == 4 else layout
	if layout != _layout(app.photo):
		app.photo.set_stereo_layout(layout)


func _room_closed() -> void:
	if not room.is_host() and not _opened.is_empty():
		_close_ours("")
	_followed = ""
	_opened = ""
	current = {}
	notice = ""
	_sources.clear()
	_host_position = -1
	_applied_mode = {}
	_kept_picture = {}
	_detach(false)
