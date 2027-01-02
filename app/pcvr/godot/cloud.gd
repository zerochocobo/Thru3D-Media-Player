extends RefCounted
## Dedicated helper with private length-framed pipes. Only the main thread sends.
signal response(job: int, result: Dictionary)
signal disconnected
const Sources := preload("res://pcvr/sources.gd")
const PROVIDERS := {"115_open":"115","115_client":"115 Client","baidu":"百度网盘","aliyun_open":"阿里云盘",
	"quark_open":"夸克网盘","123_open":"123云盘","onedrive":"OneDrive","thunder":"迅雷云盘","guangya":"光鸭云盘","pikpak":"PikPak"}
const MAX_FRAME := 8388608
var program := OS.get_executable_path().get_base_dir().path_join("Thru3D-Cloud.exe")
var _child := {}
var _reader: Thread
var _waiting := {}
var _stopped := false
var _hints := {}
var _whole := {} # folders shown from first to last, by their address

func _start() -> bool:
	if _stopped: return false
	if not _child.is_empty(): return true
	if not FileAccess.file_exists(program): return false
	_child = preload("res://pcvr/children.gd").start(program, [])
	if _child.is_empty(): return false
	_reader = Thread.new()
	if _reader.start(_read.bind(_child.stdio)) != OK:
		_close()
		return false
	return true

func _write(data: Dictionary) -> bool:
	var bytes := JSON.stringify(data).to_utf8_buffer()
	if bytes.size() > MAX_FRAME: return false
	var frame := PackedByteArray()
	frame.resize(4)
	frame.encode_u32(0,bytes.size())
	frame.append_array(bytes)
	var pipe: FileAccess = _child.stdio
	var ok := pipe.store_buffer(frame)
	bytes.fill(0)
	frame.fill(0)
	return ok

func _read(pipe: FileAccess) -> void:
	while true:
		var header := pipe.get_buffer(4)
		if header.size() != 4: break
		var length := header.decode_u32(0)
		if length < 1 or length > MAX_FRAME: break
		var body := pipe.get_buffer(length)
		if body.size() != length: break
		var value: Variant = JSON.parse_string(body.get_string_from_utf8())
		if not value is Dictionary or not value.has("job"): break
		_received.call_deferred(int(value.job),value)
	_disconnected.call_deferred()

func _received(job: int, result: Dictionary) -> void:
	if _stopped or not _waiting.has(job): return
	if not result.has("progress"): _waiting.erase(job)
	result.erase("job")
	response.emit(job,result)

func _disconnected() -> void:
	if _stopped: return
	_close()
	disconnected.emit()
	for id in _waiting.keys(): _received(id,{"error":"Cloud connection failed"})

func _close() -> void:
	if _child.is_empty(): return
	var pid := int(_child.pid)
	if _reader and _reader.is_alive() and OS.is_process_running(pid): preload("res://pcvr/children.gd").end(pid)
	if _reader and _reader.is_started(): _reader.wait_to_finish()
	_child.clear()

func stop() -> void:
	if not _child.is_empty() and _reader and _reader.is_alive():
		_write({"op":"shutdown","job":0})
		# Keep the long acknowledgement deadline only when a cancelled write
		# or hidden-space transaction must reconcile with the server.
		var writing := _waiting.values().any(func(op): return op in ["manage","hidden","copy","remove","login"])
		var deadline := Time.get_ticks_msec() + (76000 if writing else 2500)
		while _reader.is_alive() and Time.get_ticks_msec() < deadline: OS.delay_msec(20)
	_stopped = true
	_waiting.clear()
	_close()

## Names of the files listed so far in the folder of [uri]. A drive's folder is known a page at a time.
func known(uri: String) -> Dictionary: return _hints.get(uri,{})

## Whether what lies beside a file is known without asking the drive again.
func listed(uri: String) -> bool: return _whole.has(uri.get_base_dir()) and _hints.has(uri)

## The answer to "beside": the files are kept as if they had been listed.
func found(uri: String,result: Dictionary) -> void:
	var folder := uri.get_base_dir()+"/"
	for item in result.get("items",[]):
		var there := folder+Sources.encoded(str(item.name))
		if not _hints.has(there): _remember(there,{"object_id":str(item.id),"size":int(item.size),"modified":int(item.modified),"folder_id":_hints.get(uri,{}).get("folder_id","")})

func names_beside(uri: String) -> Array:
	var folder := uri.get_base_dir()+"/"
	var names := []
	for known: String in _hints:
		if known.begins_with(folder) and not known.substr(folder.length()).contains("/"): names.append(Sources.MediaUri.decode_path(known.get_file()))
	return names

func web_input(id: int,command: Dictionary) -> void:
	if _waiting.has(id): _write({"op":"web_input","job":id}.merged(command))

func cancel(id: int) -> void:
	if _waiting.has(id): _write({"op":"cancel","job":id})

func send(id: int, op: String, account: Dictionary, args: Dictionary) -> void:
	var data := {"job":id,"op":op,"provider":account.provider,"mount":account.get("mount",""),"core_id":int(account.get("core_id",0))}
	match op:
		"dlna","hidden","copy","manage","search","searchresolve":
			data.merge(args)
		"login":
			data.vr = true
			data.server = args.get("server","")
			data.bypass = args.get("bypass","")
			data.sms = args.get("sms",false)
			if account.provider == "thunder":
				data.username = account.username
				data.password = account.password
		"list":
			var root := "/" + str(account.id)
			if args.path != root and not str(args.path).begins_with(root + "/"):
				response.emit.call_deferred(id,{})
				return
			data.remote = "/" if args.path == root else str(args.path).trim_prefix(root)
			for k in ["page_size","offset","order","refresh","folder_id"]: data[k] = args[k]
		"folder":
			data.remote = "/" + Sources.MediaUri.decode_path(str(args.uri).trim_prefix("cloud://" + str(account.id) + "/"))
			if args.dvd: data.remote = data.remote.get_base_dir()
			data.folder_id = _hints.get(args.uri,{}).get("folder_id","")
		"thumbnail": data.merge(args)
		"stream","caption","photo","beside":
			data.op = "beside" if op=="beside" else "stream"
			if args.has("ticket"):
				data.merge({"action":"consume","ticket":args.ticket})
				data.op = "hidden"
				return _send_job(id,data)
			var prefix := "cloud://" + str(account.id) + "/"
			if not str(args.uri).begins_with(prefix):
				response.emit.call_deferred(id,{})
				return
			data.remote = "/" + Sources.MediaUri.decode_path(str(args.uri).trim_prefix(prefix))
			data.merge(_hints.get(args.uri,{"modified":-1}))
	_send_job(id,data)

func _send_job(id: int, data: Dictionary) -> void:
	_waiting[id] = data.get("op","")
	if not _start() or not _write(data): _received.call_deferred(id,{"error":"Cloud connection failed"})

static func scopes(provider: String) -> Array:
	if provider=="webdav": return ["current"]
	if provider not in PROVIDERS: return []
	if provider in ["onedrive","baidu"]: return ["current","tree","all"]
	if provider in ["115_open","115_client"]: return ["current","all"]
	return ["current"]

static func search_page(q: Dictionary,result: Dictionary) -> Dictionary:
	var resolve := q.has("token")
	var response := {"state":"ready","source":"cloud_search_resolve" if resolve else "cloud_search","path":q.path}
	var error := {"state":"error","error":"Cloud search failed"}
	if resolve: response.token = q.token
	else:
		for key in ["scope","kind","cursor","query"]: response[key] = q[key]
		response.merge({"entries":[],"next_cursor":str(result.get("next_cursor","")),"limited":result.get("limited",false)})
	if not resolve and not result.get("content") is Array: return response.merged(error,true)
	for raw in ([result] if resolve else result.content):
		var path := str(raw.get("path",""))
		var name := str(raw.get("name",""))
		if not path.begins_with("/") or name.is_empty() or path.get_file()!=name or path.simplify_path()!=path: continue
		var full := "/" + str(q.path).get_slice("/",1) + path
		var uri := "cloud://" + Sources.encoded(full.trim_prefix("/"))
		var row := Sources.directory_entry(full,name,raw.is_dir,uri,int(raw.size),q.get("kind")=="subtitle" or (resolve and Sources.Captions.known(name.get_extension().to_lower())),true)
		if row.is_empty(): continue
		if resolve:
			row.cloud_id = str(raw.id)
			row.sort_orders = q.orders
			response.entry = row
		else:
			row.search_token = str(raw.token)
			row.relative_path = path
			row.search_path = q.path
			response.entries.append(row)
	if not resolve:
		var beside := {} # by folder: what macOS leaves belongs to the file it lies next to
		for row in response.entries: if not row.container: beside.get_or_add(str(row.relative_path).get_base_dir(),[]).append(row.title)
		response.entries = response.entries.filter(func(row):
			return row.container or not preload("res://pcvr/recording.gd").companions(beside[str(row.relative_path).get_base_dir()]).has(row.title))
	if resolve and not response.has("entry"): return response.merged(error,true)
	return response

## A WebDAV server has no search. The names of one folder are looked through here, 48 to a page.
static func dav_matches(rows: Array,query: String,kind: String) -> Array:
	var left: Dictionary = preload("res://pcvr/recording.gd").companions(rows.filter(func(row): return not row.container).map(func(row): return row.title))
	var found := rows.filter(func(row):
		return (row.container or not left.has(row.title)) and str(row.title).containsn(query) and (kind in ["all","folder"] if row.container else kind in ["all","subtitle",row.kind]))
	found.sort_custom(func(a,b):
		return a.container if a.container!=b.container else str(a.title).naturalnocasecmp_to(str(b.title))<0)
	return found

static func dav_search_page(q: Dictionary,found: Array,key: String,offset: int) -> Dictionary:
	var end := mini(offset+48,found.size())
	var rows := []
	for i in range(offset,end):
		var row: Dictionary = found[i].duplicate()
		row.merge({"search_token":key+":"+str(i),"search_path":q.path,"relative_path":str(row.id).trim_prefix("/"+str(row.id).get_slice("/",1))})
		rows.append(row)
	return {"state":"ready","source":"cloud_search","path":q.path,"scope":q.scope,"kind":q.kind,"cursor":q.cursor,"query":q.query,
		"entries":rows,"next_cursor":key+":"+str(end) if end<found.size() else "","limited":false,"search_scopes":scopes("webdav")}

static func orders(provider: String) -> Array:
	if provider == "guangya": return ["source"]
	if provider == "pikpak": return ["source","name_asc","name_desc","modified_desc","modified_asc"]
	if provider in ["123_open","thunder"]: return ["source","name_asc","name_desc"]
	var values := ["source","name_asc","name_desc","modified_desc","modified_asc"]
	if provider=="webdav":
		values.append_array(["size_desc","size_asc"])
		return values + values.map(func(key): return "mixed_" + key)
	if provider != "quark_open": values.append_array(["size_desc","size_asc"])
	if provider == "115_client": values.append_array(["created_desc","created_asc"])
	if provider in ["115_client","115_open"]:
		for key in values.slice(1): values.append("mixed_" + key)
	return values

func page(q: Dictionary, result: Dictionary) -> Dictionary:
	var items: Array = result.get("items",[])
	var rows := []
	var identities := []
	var folder := "cloud://"+Sources.encoded(str(q.path).trim_prefix("/"))
	if int(result.offset)==0 and int(result.next_offset)<0:
		if _whole.size()>=512: _whole.clear()
		_whole[folder] = true
	else: _whole.erase(folder)
	for item in items:
		var path: String = q.path + "/" + item.name
		identities.append(str(item.id) if not str(item.id).is_empty() else path)
		var uri := "cloud://" + Sources.encoded(path.trim_prefix("/"))
		var row := Sources.directory_entry(path,item.name,item.folder,uri,int(item.size),q.subtitle,true)
		# Never listed, but a film of this page may want it (names_beside).
		var ext := str(item.name).get_extension().to_lower()
		if not item.folder and row.is_empty() and (Sources.Captions.known(ext) or ext in ["sub","xml","m4a"]):
			_remember(uri,{"object_id":str(item.id),"size":int(item.size),"modified":int(item.modified),"folder_id":q.folder_id})
		row = Sources.disc_row(row if not row.is_empty() else {"id":path,"size":int(item.size)},item.name,uri,q.subtitle)
		if not row.has("title"): continue
		if row.has("disc_uri"): _remember(uri,{"object_id":"","size":-1,"modified":-1,"folder_id":str(item.id)})
		row.cloud_id = str(item.id)
		row.modified = int(item.modified)
		row.created = int(item.created)
		if item.get("thumb",false) and not row.container and not row.has("disc_uri"): row.thumb = true # the drive has a picture of it
		var whole: bool = not q.subtitle and not Sources.DiscTitles.folder_index(item.name) # a disc is not renamed by one of its files
		row.can_delete = whole and item.get("can_delete",false)
		row.can_rename = whole and item.get("can_rename",false)
		if row.can_delete: row.delete_effect = "recycle"
		if row.container and (row.can_delete or row.can_rename): row.delete_uri = uri
		if not row.container:
			_remember(uri,{"object_id":row.cloud_id,"size":row.size,"modified":row.modified,"folder_id":q.folder_id})
		rows.append(row)
	rows = preload("res://pcvr/recording.gd").leave_out(rows) # within the page
	return {"state":"ready","entries":rows,"total":int(result.total),"offset":int(result.offset),
		"page_size":int(result.page_size),"next_offset":int(result.next_offset),"raw_count":items.size(),"order":q.order,
		"sort_orders":q.orders,"order_fallback":q.fallback,"raw_ids":identities}

func _remember(uri: String,facts: Dictionary) -> void:
	if _hints.size() >= 4096: _hints.erase(_hints.keys()[0])
	# A drive may hold two files of one name in a folder, and both have this address.
	var before: Dictionary = _hints.get(uri,{})
	if not str(before.get("object_id","")).is_empty() and before.object_id!=facts.object_id:
		if _twins.size()>=256: _twins.clear()
		_twins.get_or_add(uri,{}).merge({before.object_id:before,facts.object_id:facts},true)
	_hints[uri] = facts

var _twins := {} ## address -> {object id: its facts}
## The row that was pressed, of two with one address.
func choose(uri: String,object_id: String) -> void:
	var facts: Dictionary = _twins.get(uri,{}).get(object_id,{})
	if not facts.is_empty(): _hints[uri] = facts

static func dav_page(q: Dictionary, result: Dictionary) -> Dictionary:
	if not q.has("offset") or not result.has("entries"): return result
	var all: Array = result.entries
	if q.order!="source":
		# The menu's own rule for its other lists, over the whole folder before it is cut into pages.
		var by := str(q.order).trim_prefix("mixed_")
		var grouped := by==str(q.order)
		if by=="source": by = "name_asc"
		var keyed := all.map(func(row):
			var at := {"title":str(row.get("title","")),"size":int(row.get("size",-1)),"modified":int(row.get("modified",0)),"row":row}
			if at.modified<=0: at.modified = -1
			at["container" if row.container else "uri"] = {"id":str(row.id)} if row.container else str(row.get("uri",""))
			return at)
		keyed.sort_custom(func(a,b): return preload("res://scripts/library_order.gd").before(a,b,by,grouped))
		all = keyed.map(func(at): return at.row)
	var end := mini(all.size(),q.offset+q.page_size)
	result.entries = all.slice(q.offset,end)
	result.search_scopes = scopes("webdav")
	result.merge({"offset":q.offset,"raw_count":result.entries.size(),"page_size":q.page_size,
		"next_offset":end if end < all.size() else -1,"order":q.order,"sort_orders":orders("webdav"),"order_fallback":q.fallback,
		"raw_ids":result.entries.map(func(row): return row.id)})
	return result
