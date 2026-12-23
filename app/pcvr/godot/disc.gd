extends "res://scripts/co_watch/media_share.gd".Client
## Same bounded HTTP Range server as co-watch, backed by authored DVD sectors.
## The disk child gets only the selected local path and read offsets over a private pipe.
const Share := preload("res://scripts/co_watch/media_share.gd")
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
var selection := preload("res://scripts/disc_titles.gd").new()
var _title := -1

func set_mpv_disc_title(playlist: int) -> void:
	_title = playlist

func mpv_disc_titles(_session: int) -> String:
	return JSON.stringify({"menu":report.menu,"titles":report.titles,"playlist":report.playlist})

func start(path: String,playlist: int,request: Dictionary) -> bool:
	if path.substr(1,2)!=":/": return false
	if path.get_file().to_upper()=="BDMV" and FileAccess.file_exists(path.path_join("index.bdmv")):
		path = path.get_base_dir()
	elif not FileAccess.file_exists(path): return false
	elif path.get_file().to_upper()=="VIDEO_TS.IFO":
		path = path.get_base_dir()
	elif path.get_extension().to_lower()!="iso": return false
	var exe := preload("res://pcvr/services.gd").program().get_base_dir().path_join("Thru3D-DVD.exe")
	if not FileAccess.file_exists(exe): return false
	child = OS.execute_with_pipe(exe,[],true)
	if child.is_empty(): return false
	source = request.uri
	if path.get_extension().to_lower()=="iso": image = {"path":path}
	selection.request(source,playlist)
	selection.before_open(self,source,false)
	opening = request
	expires = Time.get_ticks_msec()+15000
	if thread.start(_worker.bind(child.stdio,path,_title))==OK: return true
	stop()
	return false

static func _call(pipe: FileAccess,data: PackedByteArray,limit: int) -> PackedByteArray:
	if not pipe.store_buffer(data): return PackedByteArray()
	var header := pipe.get_buffer(4)
	if header.size()!=4: return PackedByteArray()
	var n := header.decode_u32(0)
	if n==0 or n>limit: return PackedByteArray()
	var body := pipe.get_buffer(n)
	return body if body.size()==n else PackedByteArray()

func _worker(pipe: FileAccess,path: String,playlist: int) -> void:
	var first := PackedByteArray()
	first.resize(8)
	var raw := path.to_utf8_buffer()
	first.encode_u32(0,raw.size())
	first.encode_s32(4,playlist)
	first.append_array(raw)
	var meta := _call(pipe,first,256*1024)
	if DirAccess.dir_exists_absolute(path.path_join("BDMV")):
		var told = JSON.parse_string(meta.get_string_from_utf8())
		if told is Dictionary and (told.get("stereo",false) or int(told.get("clips",1))>1):
			expires = Time.get_ticks_msec()+60000 # its small files are all read first
			_folder = preload("res://pcvr/services.gd").new()
			var url := str(_folder.send({"op":"disc_image","path":path}).get("url",""))
			if not url.is_empty(): image = {"loopback":url}
	gate.lock()
	outbox.append([0,meta])
	gate.unlock()
	if not meta.size(): return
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
		gate.lock()
		outbox.append([job[0],data])
		gate.unlock()
		if data.is_empty(): return

func read(stream: int, offset: int, length: int, on_data: Callable, on_end: Callable) -> int:
	if stream!=token or failed or stopping or _requests.size()>=96 or length<=0 or length>Share.Proxy.PIECE: return 0
	var id := _next_id
	_next_id += 1
	if _requests.is_empty(): expires = Time.get_ticks_msec()+15000
	_requests[id] = [offset,on_data,on_end]
	gate.lock()
	inbox.append([id,offset,length])
	gate.unlock()
	signal_work.post()
	return id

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
			expires = Time.get_ticks_msec()+15000
			request[1].call(request[0],data)
			request[2].call(true)
	if proxy and not failed: proxy.poll()

func address() -> String:
	return proxy.url(token,"title.m2ts" if report.get("bluray",false) else "title.vob")

func stop() -> void:
	if stopping: return
	if proxy:
		proxy.close()
		proxy = null
	gate.lock()
	stopping = true
	gate.unlock()
	signal_work.post()
	if not child.is_empty() and thread.is_alive() and OS.is_process_running(child.pid): OS.kill(child.pid)
	if _folder and OS.is_process_running(_folder.child.get("pid",0)): OS.kill(_folder.child.pid)
	if thread.is_started(): thread.wait_to_finish()
	if _folder: _folder.close()
	child.clear()
	_requests.clear()
