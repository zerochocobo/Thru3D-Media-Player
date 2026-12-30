extends "res://scripts/co_watch/media_share.gd".Client
## Same bounded HTTP Range server as co-watch, backed by authored DVD sectors.
## The disk child gets only the selected local path and read offsets over a private pipe.
const Share := preload("res://scripts/co_watch/media_share.gd")
const OpenFailure := preload("res://pcvr/open_failure.gd")
var proxy: Share.Proxy
var child := {}
var thread := Thread.new()
var gate := Mutex.new()
var signal_work := Semaphore.new()
var inbox := []
var outbox := []
var stopping := false
var source := ""
var token := 0
var opening := {}
var report := {}
var expires := 0
var failed := false
## The disc as one image, for titles that its main sectors alone do not hold: a file, or the address of a
## folder's files laid out as one.
var image := {}
var _folder: RefCounted
## The film of a damaged disc, read from its clips: it has no titles, chapters or menu.
var _film := ""
const RECOVERY_MS := 65000 # more than WindowsDiscRecovery takes at most
## Where an image is that no path reaches: {"url","headers","proxy"}. The child asks for its pieces over the pipe.
var origin: Object
var _address := {}
var failure := {} # why it could not be read
var _shared := false # the child reads it from a share by itself
var left := false # its menu broke, and the film was asked for instead
## A connection that drops is tried again for this long. The film pauses meanwhile and says why.
const LOST_MS := 300000
## The disc's own menu instead of a title. Its bytes go to the decoder as they are made, a little ahead of
## what is shown, so a press is answered soon.
const MENU_AHEAD_MS := 500
const MENU_OPENING_MS := 1500 # the headers and the first pictures
var feed: Object
var menu_clock := -1 # what is shown, from the player
var _menu_state := ""
var _menu_plane := PackedByteArray()
var selection := preload("res://scripts/disc_titles.gd").new()
var _title := -1

func set_mpv_disc_title(playlist: int) -> void:
	_title = playlist

## What the disc calls its tracks, by the stream's own id: the stream does not carry it.
func track_names() -> Dictionary:
	var named := {}
	for row: Array in report.get("tracks",[]):
		named[int(row[0])] = {"language":str(row[1]),"lang":str(row[1]),"visual_impaired":int(row[2])==1,"commentary":int(row[2])==2}
	return named

func mpv_disc_titles(_session: int) -> String:
	return JSON.stringify({"menu":report.menu,"titles":report.titles,"playlist":report.playlist,"mvc":report.get("stereo",false)})

func mpv_disc_menu_state() -> String:
	gate.lock()
	var state := _menu_state
	gate.unlock()
	return state

## Only the plane of the newest state is kept.
func mpv_disc_menu_overlay(_version: int) -> PackedByteArray:
	gate.lock()
	var plane := _menu_plane
	gate.unlock()
	return plane

func mpv_disc_menu_input(kind: int, x: int, y: int) -> int:
	if not feed or stopping or failed: return 0
	gate.lock()
	inbox.append(kind<<26|clampi(x,0,8191)<<13|clampi(y,0,8191))
	gate.unlock()
	return 1

## [address]: see origin; the path is then only its name.
func start(path: String,playlist: int,request: Dictionary,address := {}) -> bool:
	_address = address
	if not _address.is_empty(): path = "?"
	elif path.substr(1,2)!=":/" and not (path.begins_with("//") and path.get_slice_count("/")>4): return false
	elif path.get_file().to_upper()=="BDMV" and FileAccess.file_exists(path.path_join("index.bdmv")):
		path = path.get_base_dir()
	elif not FileAccess.file_exists(path): return false
	elif path.get_file().to_upper()=="VIDEO_TS.IFO":
		path = path.get_base_dir()
	elif path.get_extension().to_lower()!="iso": return false
	var exe := program()
	if not FileAccess.file_exists(exe): return false
	child = preload("res://pcvr/children.gd").start(exe,[])
	if child.is_empty(): return false
	source = request.uri
	if _address.has("folder"): image = {"loopback":_address.url}
	elif not _address.is_empty(): image = {"network":true}
	elif path.get_extension().to_lower()=="iso": image = {"path":path}
	selection.request(source,playlist)
	selection.before_open(self,source,false)
	if selection.menu_session: feed = ClassDB.instantiate("PcvrFeed")
	opening = request
	expires = Time.get_ticks_msec()+15000
	_shared = path.begins_with("//")
	if not _address.is_empty(): origin = ClassDB.instantiate("PcvrSource")
	if origin or _shared: expires += 30000
	if thread.start(_worker.bind(child.stdio,path,_title))==OK: return true
	stop()
	return false

func _call(pipe: FileAccess,data: PackedByteArray,limit: int) -> PackedByteArray:
	if not pipe.store_buffer(data): return PackedByteArray()
	var header := pipe.get_buffer(4)
	if header.size()!=4: return PackedByteArray()
	var n := header.decode_u32(0)
	while n==0xfffffffe and origin:
		var ask := pipe.get_buffer(12)
		if ask.size()!=12: return PackedByteArray()
		var piece := _piece(ask.decode_s64(4),ask.decode_u32(0))
		var answer := PackedByteArray()
		answer.resize(4)
		answer.encode_u32(0,piece.size())
		answer.append_array(piece)
		if not pipe.store_buffer(answer): return PackedByteArray()
		header = pipe.get_buffer(4)
		if header.size()!=4: return PackedByteArray()
		n = header.decode_u32(0)
	if n==0 or n>limit: return PackedByteArray()
	var body := pipe.get_buffer(n)
	return body if body.size()==n else PackedByteArray()

func _piece(offset: int,length: int) -> PackedByteArray:
	var until := Time.get_ticks_msec()+LOST_MS
	while true:
		var piece: PackedByteArray = origin.read(offset,length)
		if not piece.is_empty():
			expires = maxi(expires,Time.get_ticks_msec()+30000)
			return piece
		failure = origin.failure()
		var status := int(failure.get("status",0))
		var busy: bool = status in [408,429] or failure.get("refusal","")=="cdn_connections_limited"
		if (report.is_empty() or (status>=400 and status<500)) and not busy or Time.get_ticks_msec()>until or not _rest(): break
	return PackedByteArray()

## A second between two tries. False when no one waits any more.
func _rest() -> bool:
	for step in 20:
		if stopping: return false
		OS.delay_msec(50)
	return not stopping

## A share that drops ends the child: its open file went with it. Another one opens the same title.
func _again(first: PackedByteArray,meta: PackedByteArray) -> FileAccess:
	var until := Time.get_ticks_msec()+LOST_MS
	while Time.get_ticks_msec()<until and _rest():
		var next := preload("res://pcvr/children.gd").start(program(),[])
		if next.is_empty(): return null
		gate.lock()
		var over := stopping
		var last := child
		if not over: child = next
		gate.unlock()
		for old: Dictionary in ([next] if over else [last]):
			if OS.is_process_running(old.pid): preload("res://pcvr/children.gd").end(old.pid)
		if over: return null
		var told := _call(next.stdio,first,264*1024)
		if not told.is_empty(): return next.stdio if told==meta else null
	return null

static func program() -> String:
	return preload("res://pcvr/services.gd").program().get_base_dir().path_join("Thru3D-DVD.exe")

func _worker(pipe: FileAccess,path: String,playlist: int) -> void:
	var first := PackedByteArray()
	first.resize(8)
	if origin:
		if not origin.open(_address.get("url",""),_address.get("headers",""),_address.get("proxy","")):
			failure = origin.failure()
			failure.kind = "source"
			gate.lock()
			outbox.append([0,PackedByteArray()])
			gate.unlock()
			return
		path = "?%d" % origin.size()
	var raw := path.to_utf8_buffer()
	first.encode_u32(0,raw.size())
	first.encode_s32(4,playlist)
	first.append_array(raw)
	var meta := _call(pipe,first,264*1024)
	if meta.is_empty() and playlist==-1 and not feed and failure.is_empty():
		var holds := OpenFailure.disc_contents(OpenFailure.pieces(origin if origin else FileAccess.open(path,FileAccess.READ)))
		if holds!="film": meta = _recover(path)
		if meta.is_empty() and not holds.is_empty(): failure = {"reason":holds}
	elif DirAccess.dir_exists_absolute(path.path_join("BDMV")):
		var told = JSON.parse_string(meta.get_string_from_utf8())
		if told is Dictionary and (told.get("stereo",false) or int(told.get("clips",1))>1):
			expires = Time.get_ticks_msec()+60000 # its small files are all read first
			_folder = preload("res://pcvr/services.gd").new()
			var url := str(_folder.send({"op":"disc_image","path":path}).get("url",""))
			if not url.is_empty(): image = {"loopback":url}
	gate.lock()
	outbox.append([0,meta])
	gate.unlock()
	if not meta.size() or not _film.is_empty(): return
	if feed:
		_serve_menu(pipe)
		return
	while true:
		signal_work.wait()
		gate.lock()
		if stopping:
			gate.unlock()
			return
		var job: Array = inbox.pop_front() if not inbox.is_empty() else []
		gate.unlock()
		if job.is_empty(): continue
		var query := PackedByteArray()
		query.resize(12)
		query.encode_s64(0,job[1])
		query.encode_u32(8,job[2])
		var data := _call(pipe,query,job[2])
		for attempt in 3:
			if not data.is_empty() or not _shared: break
			pipe = _again(first,meta)
			if pipe==null: break
			data = _call(pipe,query,job[2])
		gate.lock()
		outbox.append([job[0],data])
		gate.unlock()
		if data.is_empty(): return

## No disc reader opens it. Where its navigation is blank, its largest clip still plays.
func _recover(path: String) -> PackedByteArray:
	var ask := {"op":"disc_image","recover":true,"path":path}
	if origin:
		ask = {"op":"disc_image","recover":true,"url":_address.url,"headers":_address.get("headers",""),"route":_address.get("proxy",""),"size":origin.size()}
		origin.close() # some drives count the connections
	expires = Time.get_ticks_msec()+RECOVERY_MS
	_folder = preload("res://pcvr/services.gd").new()
	_folder.patience = RECOVERY_MS-5000
	if stopping: return PackedByteArray()
	var told: Dictionary = _folder.send(ask)
	if str(told.get("url","")).is_empty(): return PackedByteArray()
	_film = told.url
	image = {}
	return JSON.stringify({"menu":"none","bluray":true,"stereo":false,"clips":1,"size":int(told.size),"playlist":-1,
		"titles":[],"interval":0,"addresses":[],"recovered":true}).to_utf8_buffer()

func _ask_menu(pipe: FileAccess, what: int, arg: int) -> PackedByteArray:
	var query := PackedByteArray()
	query.resize(12)
	query.encode_s64(0,what)
	query.encode_u32(8,arg)
	return _call(pipe,query,16*1024*1024)

func _serve_menu(pipe: FileAccess) -> void:
	var end := 0 # of what the decoder has
	var waits := false
	var resting := true
	var version := -1
	while true:
		gate.lock()
		var over := stopping
		var pressed := inbox
		inbox = []
		var ahead := end-menu_clock if menu_clock>=0 else end-MENU_OPENING_MS+MENU_AHEAD_MS
		gate.unlock()
		if over: return
		for press: int in pressed: _ask_menu(pipe,3,press)
		if waits or ahead<MENU_AHEAD_MS or not pressed.is_empty():
			var data := _ask_menu(pipe,0,0)
			if data.size()<16: break
			waits = data.decode_s64(0)==2
			end = data.decode_s64(8)
			if data.size()>16:
				feed.push(data,16)
				resting = false
			if waits and not resting:
				feed.pause()
				resting = true
			if data.decode_s64(0)==0:
				feed.finish()
				break
			if data.size()==16: OS.delay_msec(15)
		else: OS.delay_msec(10)
		var state := _ask_menu(pipe,1,0)
		if state.is_empty(): break
		var text := state.get_string_from_utf8()
		var told = JSON.parse_string(text)
		if not told is Dictionary: break
		var plane := _menu_plane
		if int(told.version)!=version:
			version = int(told.version)
			plane = _ask_menu(pipe,2,version) if told.get("buttons",false) else PackedByteArray()
		gate.lock()
		_menu_state = text
		_menu_plane = plane
		gate.unlock()
	gate.lock()
	failed = not stopping
	gate.unlock()

func read(stream: int, offset: int, length: int, on_data: Callable, on_end: Callable) -> int:
	if stream!=token or failed or stopping or _requests.size()>=96 or length<=0 or length>Share.Proxy.PIECE: return 0
	var id := _next_id
	_next_id += 1
	if _requests.is_empty(): expires = Time.get_ticks_msec()+_patience()
	_requests[id] = [offset,on_data,on_end]
	gate.lock()
	inbox.append([id,offset,length])
	gate.unlock()
	signal_work.post()
	return id

func _patience() -> int: return LOST_MS+60000 if origin or _shared else 15000

func cancel(id: int) -> void:
	if not _requests.erase(id): return
	gate.lock()
	for job: Array in inbox:
		if job[0]==id:
			inbox.erase(job)
			break
	gate.unlock()

func poll() -> void:
	if stopping: return
	if (report.is_empty() or not _requests.is_empty()) and Time.get_ticks_msec()>expires: failed=true
	gate.lock()
	var batch := outbox
	outbox = []
	gate.unlock()
	for item: Array in batch:
		var data: PackedByteArray = item[1]
		if data.is_empty():
			failed = true
			break
		if item[0]==0:
			var value = JSON.parse_string(data.get_string_from_utf8())
			if not value is Dictionary or (int(value.get("size",0))<2048 and image.is_empty()):
				failed = true
				break
			report = value
			if feed: continue
			token = Crypto.new().generate_random_bytes(8).decode_s64(0)&0x7fffffffffffffff
			proxy = Share.Proxy.new(self)
			if proxy.port<=0 or token<=0:
				failed = true
				break
			proxy.sizes[token] = int(report.size)
		elif _requests.has(item[0]):
			var request: Array = _requests[item[0]]
			_requests.erase(item[0])
			received += data.size()
			expires = Time.get_ticks_msec()+_patience()
			request[1].call(request[0],data)
			request[2].call(true)
	if proxy and not failed: proxy.poll()

func address() -> String:
	if not _film.is_empty(): return _film
	return proxy.url(token,"title.m2ts" if report.get("bluray",false) else "title.vob")

func stop() -> void:
	if stopping: return
	if proxy:
		proxy.close()
		proxy = null
	gate.lock()
	stopping = true
	gate.unlock()
	if feed: feed.close()
	if origin: origin.close()
	signal_work.post()
	if not child.is_empty() and thread.is_alive() and OS.is_process_running(child.pid): preload("res://pcvr/children.gd").end(child.pid)
	if _folder: _folder.abort()
	if thread.is_started(): thread.wait_to_finish()
	if _folder: _folder.close()
	_address = {}
	child.clear()
	_requests.clear()
