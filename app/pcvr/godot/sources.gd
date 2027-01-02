extends RefCounted
## PC transport for the same library_menu, account_panel and media_server_browser contracts.
## Never put resolved URLs, service responses, headers or passwords in public rows.
const Shared := preload("res://pcvr/services.gd")
const DiscTitles := preload("res://scripts/disc_titles.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const Videos := preload("res://scripts/environments/cinema_desktop_files.gd").VIDEO_EXTENSIONS
const Images := preload("res://pcvr/files.gd").IMAGE_EXTENSIONS
const Captions := preload("res://pcvr/captions.gd")
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
const CAP := {"navigation":["libraries"], "search":true, "sorts":["title","created_at"],
	"facets":[], "filters":["watched"], "favorite_scope":"server", "home_layout":"libraries", "artwork":false}
const ERROR := {"state":"error", "error":"Server unavailable"}

static func valid_part(value: String) -> bool:
	if value.is_empty() or value.length() > 255 or value.strip_edges() != value or value.ends_with("."): return false
	for ch in value:
		if ch.unicode_at(0) < 32 or ch in ['"',":","/","\\","<",">","|","?","*"]: return false
	return true

static func safe_path(path: String) -> bool:
	if path.length() > 8192: return false
	for part in path.split("/"):
		if not valid_part(part): return false
	return true

## A name on a server that is not Windows may hold ? : " * and the like. Only what would lead elsewhere is refused.
static func remote_path(path: String) -> bool:
	if path.is_empty() or path.length()>8192: return false
	for part in path.split("/"):
		if part in ["",".",".."] or part.contains("\\") or part.length()>1024: return false
		for ch in part: if ch.unicode_at(0)<32: return false
	return true

static func valid_host(host: String) -> bool:
	return valid_part(host) \
		and not host.contains("@") and not host.contains(" ") and not host.contains("%") and not host.contains("#")

static func media(a: Dictionary,q: Dictionary,service: RefCounted = null) -> Dictionary:
	var session: RefCounted = service if service else Shared.new()
	return session.send({"op":"media","account":a,"query":q})

static func endpoint(form: Dictionary) -> String:
	if form.provider != "webdav": return media(form,{"action":"endpoint"}).get("url","")
	var raw: String = form.base.strip_edges()
	if not raw.contains("://"): raw = "https://" + raw
	var scheme := raw.get_slice("://",0).to_lower()
	if scheme not in ["http","https"] or raw.count("://") != 1 or raw.contains("?") or raw.contains("#") or raw.contains("\\"): return ""
	var rest := raw.get_slice("://",1)
	var authority := rest.get_slice("/",0)
	var host := authority.get_slice(":",0)
	var port := authority.get_slice(":",1) if authority.contains(":") else str(form.port)
	if authority.count(":") > 1 or not valid_host(host): return ""
	if not port.is_empty():
		if not port.is_valid_int() or int(port) < 1 or int(port) > 65535: return ""
		host += ":" + str(int(port))
	var path := rest.substr(authority.length()).trim_suffix("/")
	if not path.is_empty():
		path = MediaUri.decode_path(path.trim_prefix("/"))
		if not safe_path(path): return ""
		path = "/" + encoded(path)
	return scheme + "://" + host + path

static func encoded(path: String) -> String:
	var parts := path.split("/")
	for i in parts.size(): parts[i] = parts[i].uri_encode()
	return "/".join(parts)

static func headers(a: Dictionary) -> String:
	if a.provider == "webdav":
		if a.username.is_empty(): return ""
		return "Authorization: Basic " + Marshalls.utf8_to_base64(a.username + ":" + a.password) + "\r\n"
	return ""

static func login(a: Dictionary,service: RefCounted = null) -> Dictionary:
	if a.provider != "webdav": return media(a,{"action":"login"},service).get("account",{})
	a.url = endpoint(a)
	if a.url.is_empty(): return {}
	if a.name.is_empty(): a.name = a.url.get_slice("/",2)
	return a if dav(a,"/"+a.id,false).get("state")=="ready" else {}

static func _cover(bytes: PackedByteArray, width := 1024, limit := 8388608) -> Dictionary:
	if bytes.size() < 16 or bytes.size() > limit: return ERROR
	var image := Image.new()
	var rc := ERR_INVALID_DATA
	if bytes[0] == 0xff and bytes[1] == 0xd8: rc = image.load_jpg_from_buffer(bytes)
	elif bytes[0] == 0x89 and bytes[1] == 0x50: rc = image.load_png_from_buffer(bytes)
	elif bytes.slice(8,12).get_string_from_ascii() == "WEBP": rc = image.load_webp_from_buffer(bytes)
	if rc != OK or image.is_empty(): return ERROR
	width = clampi(width,64,2048)
	if image.get_width() > width or image.get_height() > width*1.5:
		var scale := minf(float(width) / image.get_width(),width*1.5 / image.get_height())
		image.resize(maxi(1,roundi(image.get_width()*scale)),maxi(1,roundi(image.get_height()*scale)))
	return {"image":image}

static func server(a: Dictionary,q: Dictionary,service: RefCounted = null) -> Dictionary:
	if a.get("kind")!="server": return ERROR
	var value: Dictionary = media(a,q,service)
	if value.is_empty(): return ERROR
	if value.get("state")=="error": return value
	if q.action=="cover": return _cover(Marshalls.base64_to_raw(value.get("image","")),int(q.get("max_width",1024)))
	if q.action=="preview" and not crop_preview(value): return ERROR
	value.state = "ready"
	return value

## A sheet of stills arrives whole, with the one that was asked for marked on it.
static func crop_preview(value: Dictionary) -> bool:
	if not value.has("pc_cell"): return true
	var rect: Array = value.pc_cell
	var sheet := Image.new()
	if rect.size()!=4 or sheet.load_jpg_from_buffer(Marshalls.base64_to_raw(value.image))!=OK: return false
	var crop := Rect2i(int(rect[0]),int(rect[1]),int(rect[2]),int(rect[3]))
	if not crop.has_area() or not Rect2i(Vector2i.ZERO,sheet.get_size()).encloses(crop): return false
	value.image = Marshalls.raw_to_base64(sheet.get_region(crop).save_jpg_to_buffer(0.94))
	value.erase("pc_cell")
	return true

static func directory_entry(path: String, name: String, folder: bool, uri: String, size: int, subtitle: bool, remote := false) -> Dictionary:
	if remote:
		if name in ["",".",".."] or name.contains("/") or name.contains("\\") or name.length() > 1024: return {}
	elif not valid_part(name): return {}
	var row := {"id":path, "title":name, "container":folder, "can_delete":false, "can_rename":false}
	if not folder:
		var ext := name.get_extension().to_lower()
		if subtitle and not Captions.known(ext): return {}
		row.kind = "subtitle" if subtitle else preload("res://pcvr/files.gd").media_kind(name)
		if row.kind.is_empty(): return {}
		row.size = size
		row.uri = uri
	return row

## A disc's folder on a drive: the row that plays it, named after the disc. Whether it is whole shows when it opens.
static func disc_row(row: Dictionary, name: String, uri: String, subtitle: bool) -> Dictionary:
	if subtitle: return row
	if DiscTitles.folder_index(name) and not row.get("container",false):
		return row.merged({"title":DiscTitles.folder_title(uri,name),"kind":"video","uri":uri,"container":false,"can_delete":false,"can_rename":false},true)
	if row.get("container",false) and name.to_upper()=="BDMV": row.disc_uri = uri
	return row

static func is_disc_folder(uri: String) -> bool:
	var leaf := MediaUri.decode_path(uri.get_file())
	return uri.get_slice("://",0)=="cloud" and (DiscTitles.folder_index(leaf) or leaf.to_upper()=="BDMV")

## What the disc reader asks a WebDAV server for, listed before it starts. By folder inside the disc's own.
static func dav_disc(a: Dictionary, root: String, dvd: bool, service: RefCounted) -> Dictionary:
	var tree := {}
	var wanted := [""]
	while not wanted.is_empty():
		if service.aborted: return {}
		var inside: String = wanted.pop_front()
		var page := dav(a,root if inside.is_empty() else root+"/"+inside,false,true)
		if not page.has("entries"): return {}
		tree[inside] = page.entries.map(func(r): return {"name":r.title,"size":r.size,"folder":r.container})
		if dvd: break
		for row in page.entries:
			var name := str(row.title).to_upper()
			if row.container and (inside.is_empty() and name in ["PLAYLIST","CLIPINF","STREAM","AUXDATA"] or inside.to_upper()=="STREAM" and name=="SSIF"):
				wanted.append(row.title if inside.is_empty() else inside+"/"+str(row.title))
	return tree

static func listed(rows: Array) -> Dictionary:
	rows.sort_custom(func(a,b):
		if a.container != b.container: return a.container
		return str(a.title).naturalnocasecmp_to(str(b.title)) < 0)
	return {"state":"ready","entries":rows, "total":rows.size()}

static func share_error(status: int) -> Dictionary:
	match status:
		1219: return {"state":"error","error":"Windows uses another account for this server. Sign out of Windows, then try again"}
		5,86,1326,1909,1331: return {"state":"error","auth_required":true,"error":"Check the SMB account and permissions"}
	if status in UNKNOWN: return {"state":"error","reason":"smb_no_answer","error":PlaybackErrors.REASONS.smb_no_answer}
	return ERROR.duplicate()

## Windows says the same of a share that is gone and of a computer that is off. Only the computer tells them apart:
## it is asked for itself, unless it kept us waiting already.
static func lost(status: int,a: Dictionary,began: int) -> Dictionary:
	if status not in UNKNOWN or Time.get_ticks_msec()-began>5000: return share_error(status)
	var there := _connect_share(place_of(a).get_slice("/",0),"",a.user,a.password)
	if there!=0 and there!=TAKEN and not share_error(there).get("auth_required",false): return share_error(status)
	return {"state":"error","reason":"smb_share_missing","error":PlaybackErrors.REASONS.smb_share_missing}

## Why nothing can be listed in a share that no account was named for.
static func _shut(a: Dictionary,root: String,began: int) -> Dictionary:
	if Time.get_ticks_msec()-began>5000: return share_error(UNKNOWN[0])
	return lost(_connect_share(root.get_slice("/",2),root.get_slice("/",3),a.user,a.password),a,began)

## A share saved by its address and a name is found again when the router gives its server another address.
## Until a connection breaks, nothing is asked. By the record and the address it was saved with.
const HOME_MS := 30000
static var _homes := {}
static var _homes_gate := Mutex.new()

static func follows(a: Dictionary) -> bool:
	if a.get("kind")!="smb": return false
	var host := str(a.get("host","")).get_slice("/",0)
	var label := str(a.get("name","")).strip_edges()
	return host.is_valid_ip_address() and not host.contains(":") and not label.is_empty() and not label.get_slice("/",0).is_valid_ip_address()

static func _home(a: Dictionary) -> Dictionary:
	_homes_gate.lock()
	var known: Dictionary = _homes.get(str(a.get("id",""))+"|"+str(a.get("host","")),{})
	_homes_gate.unlock()
	return known

static func _set_home(a: Dictionary,facts: Dictionary) -> void:
	_homes_gate.lock()
	_homes[str(a.id)+"|"+str(a.host)] = facts
	_homes_gate.unlock()

## The host to use now, which may differ from the saved one.
static func home_of(a: Dictionary) -> String: return str(_home(a).get("host",a.get("host",""))) if follows(a) else str(a.get("host",""))

## The record says something else now: what was found for it, or for that address of it, counts no more.
static func forget_home(id: String,host := "") -> void:
	_homes_gate.lock()
	for key: String in _homes.keys(): if key==id+"|"+host or host.is_empty() and key.begins_with(id+"|"): _homes.erase(key)
	_homes_gate.unlock()

static func knock(host: String,wait_ms := 700,port := 445) -> bool:
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host(host,port)!=OK: return false
	var until := Time.get_ticks_msec()+wait_ms
	while peer.get_status()==StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec()<until:
		peer.poll()
		OS.delay_msec(5)
	var there := peer.get_status()==StreamPeerTCP.STATUS_CONNECTED
	peer.disconnect_from_host()
	return there

## On a worker, before a share is used. [others]: the addresses of the other saved servers.
static func settle(a: Dictionary,others: Array) -> void:
	if not follows(a): return
	var known := _home(a)
	if known.get("good",false) or known.has("at") and Time.get_ticks_msec()-int(known.at)<HOME_MS: return
	# The saved address goes before a found one whenever it answers again.
	var saved := str(a.host)
	var now := home_of(a)
	if knock(saved.get_slice("/",0)):
		_set_home(a,{"host":saved,"good":true})
		return
	if now!=saved and knock(now.get_slice("/",0)):
		_set_home(a,known.merged({"good":true},true))
		return
	var found: Dictionary = preload("res://pcvr/services.gd").new().send({"op":"smb_home","host":saved,"name":a.name,
		"computer":a.get("computer",""),"avoid":others})
	_set_home(a,{"host":str(found.get("host",saved)),"computer":str(found.get("computer","")),"at":Time.get_ticks_msec()})

## A connection broke: the next one looks again. [refused]: the server found by its name does not know this account
## or folder, so it is another one, and is left alone.
static func doubt(a: Dictionary,refused := false) -> void:
	var known := _home(a)
	if refused and home_of(a)!=str(a.host): _set_home(a,{"host":str(a.host),"at":Time.get_ticks_msec()})
	elif known.get("good",false): _set_home(a,known.merged({"good":false},true))

static func smb_root(a: Dictionary, relative: String, failure: Dictionary = {}) -> String:
	if a.get("kind") != "smb" or not safe_path(a.host) or not valid_host(a.host.get_slice("/",0)): return ""
	if not relative.is_empty() and not safe_path(relative): return ""
	var full := "//" + place_of(a) + ("" if relative.is_empty() else "/" + relative)
	if not a.user.is_empty():
		var began := Time.get_ticks_msec()
		var status := _join(a,full)
		if status!=0:
			failure.merge(lost(status,a,began),true)
			return ""
		full = "//" + place_of(a) + ("" if relative.is_empty() else "/" + relative)
	return full

## Windows keeps one account for each spelling of a server until the user signs out of Windows. A mapped drive, an
## Explorer window or an earlier try may hold another one. The server's name and its address each get their own.
const TAKEN := 1219
const UNKNOWN := [53,67,1203,1231] # nothing is found under this spelling
static var _spellings := {} # by server and user: what to call the server instead
static var _spellings_gate := Mutex.new()

static func _spelling_key(server: String,user: String) -> String: return server.to_lower()+"|"+user.to_lower()

static func _called(server: String,user: String) -> String:
	_spellings_gate.lock()
	var known := str(_spellings.get(_spelling_key(server,user),server))
	_spellings_gate.unlock()
	return known

static func _call_it(server: String,user: String,spelling: String) -> void:
	_spellings_gate.lock()
	_spellings[_spelling_key(server,user)] = spelling
	_spellings_gate.unlock()

## Where the share is reached now: home_of() under the spelling that this account got.
static func place_of(a: Dictionary) -> String:
	var home := home_of(a)
	var server := home.get_slice("/",0)
	return _called(server,str(a.get("user","")))+home.substr(server.length())

static func _connect_share(server: String,share: String,user: String,password: String) -> int:
	return int(ClassDB.instantiate("PcvrStorage").connect_share("\\\\"+server+"\\"+("IPC$" if share.is_empty() else share),user,password))

static func _join(a: Dictionary,full: String) -> int:
	var server := full.get_slice("/",2)
	var share := full.get_slice("/",3)
	var home := home_of(a).get_slice("/",0)
	var status := _connect_share(server,share,a.user,a.password)
	if server!=home and status in UNKNOWN: # Names come and go on a home network.
		_call_it(home,a.user,home)
		server = home
		status = _connect_share(server,share,a.user,a.password)
	if status!=TAKEN: return status
	for other in other_spellings(a,home):
		if other==server: continue
		var answer := _connect_share(other,share,a.user,a.password)
		if answer==TAKEN or answer in UNKNOWN: continue
		if answer==0: _call_it(home,a.user,other)
		return answer
	# The account that Windows is signed in with may do. Only a folder that opens tells.
	if share.is_empty() or _connect_share(server,share,"","")!=0 or not DirAccess.open("//"+server+"/"+share): return status
	return 0

## The account goes nowhere but to the same machine: a name counts only where it leads to this very address.
static func other_spellings(a: Dictionary,server: String) -> Array[String]:
	var found: Array[String] = []
	if not server.is_valid_ip_address():
		for address in IP.resolve_hostname_addresses(server,IP.TYPE_IPV4): if address.is_valid_ip_address() and address not in found: found.append(address)
		return found
	var names := [str(a.get("computer","")),str(_home(a).get("computer","")),str(a.get("name","")).get_slice("/",0)]
	names.push_front(str(preload("res://pcvr/services.gd").new().send({"op":"smb_name","host":server}).get("computer","")))
	for name: String in names:
		name = name.strip_edges()
		if name.is_empty() or name.is_valid_ip_address() or not valid_host(name): continue
		for spelling: String in [name] if name.contains(".") else [name,name+".local"]:
			if spelling not in found and server in Array(IP.resolve_hostname_addresses(spelling,IP.TYPE_IPV4)): found.append(spelling)
	return found

static func smb(a: Dictionary, path: String, subtitle: bool) -> Dictionary:
	var failure := {}
	var began := Time.get_ticks_msec()
	var root := smb_root(a,path,failure)
	if root.is_empty(): return ERROR if failure.is_empty() else failure
	var rows := []
	if root.count("/") == 2:
		var network = ClassDB.instantiate("PcvrStorage")
		for name in network.shares(root.replace("/","\\")):
			if valid_part(name): rows.append(directory_entry(name,name,true,"",0,false))
		return listed(rows) if not rows.is_empty() else _shut(a,root,began)
	var storage = ClassDB.instantiate("PcvrStorage")
	var folder := DirAccess.open(root)
	if not folder or folder.list_dir_begin() != OK: return _shut(a,root,began)
	var dates: Dictionary = storage.folder_dates(root) if storage.has_method("folder_dates") else {}
	var name := folder.get_next()
	while not name.is_empty():
		var relative := name if path.is_empty() else path + "/" + name
		var row := directory_entry(relative,name,folder.current_is_dir(),"smb://" + a.id + "/" + relative,0,subtitle)
		if row.is_empty() and not subtitle and DiscTitles.folder_index(name):
			row = {"id":relative,"title":name,"container":false,"kind":"video","uri":"smb://"+a.id+"/"+relative}
		if not row.is_empty():
			if row.container or subtitle: row.modified = int(dates.get(name,-1))
			if row.container and not subtitle:
				if name.to_upper()=="BDMV" and FileAccess.file_exists(root.path_join(name).path_join("index.bdmv")): row.disc_uri = "smb://"+a.id+"/"+relative
				row.delete_uri = "smb://" + a.id + "/" + relative
				row._stamp = storage.folder_stamp(root.path_join(name))
				row.can_delete = not row._stamp.is_empty()
			if not row.container:
				var file := root.path_join(name)
				row.size = maxi(0,FileAccess.get_size(file))
				if not subtitle and storage.has_method("file_stamp"):
					row.modified = FileAccess.get_modified_time(file)*1000
					row._stamp = storage.file_stamp(file)
					row.can_delete = not row._stamp.is_empty()
					row.can_rename = row.can_delete
				if DiscTitles.folder_index(name) and not subtitle:
					row.title = DiscTitles.folder_title(row.uri,name)
					row.can_delete = false
					row.can_rename = false
			rows.append(row)
		if rows.size() > 10000:
			folder.list_dir_end()
			return {"state":"error","error":"Too many files in this folder"}
		name = folder.get_next()
	folder.list_dir_end()
	return listed(rows)

static func dav_time(value: String) -> int:
	var fields := value.strip_edges().split(" ",false)
	if fields.size()!=6 or fields[5]!="GMT": return 0
	var month := ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"].find(fields[2])+1
	var clock := fields[4].split(":")
	if month==0 or clock.size()!=3: return 0
	for item in [fields[1],fields[3],clock[0],clock[1],clock[2]]:
		if not str(item).is_valid_int() or str(item).length()>4: return 0
	var day := int(fields[1])
	var year := int(fields[3])
	if year<1970 or year>9999 or day<1 or day>31 or mini(int(clock[0]),mini(int(clock[1]),int(clock[2])))<0 or int(clock[0])>23 or maxi(int(clock[1]),int(clock[2]))>59: return 0
	return Time.get_unix_time_from_datetime_dict({"year":year,"month":month,"day":day,
		"hour":int(clock[0]),"minute":int(clock[1]),"second":int(clock[2])})*1000

## [every]: also the files no list shows.
static func dav(a: Dictionary, path: String, subtitle: bool, every := false) -> Dictionary:
	if a.get("kind") != "cloud" or (path != "/" + a.id and not path.begins_with("/" + a.id + "/")): return ERROR
	var relative := path.trim_prefix("/" + a.id).trim_prefix("/")
	if not relative.is_empty() and not remote_path(relative): return ERROR
	var url := str(a.url) + "/" + (encoded(relative) + "/" if not relative.is_empty() else "")
	var http = ClassDB.instantiate("PcvrStorage")
	var response: Dictionary = http.request(url,headers(a) + "Depth: 1\r\nContent-Type: application/xml\r\n","PROPFIND",
		'<propfind xmlns="DAV:"><prop><resourcetype/><getcontentlength/><getlastmodified/></prop></propfind>')
	if not response.has("body") or response.code != 207: return ERROR
	var parser := XMLParser.new()
	if parser.open_buffer(response.body) != OK: return ERROR
	var prefix := MediaUri.decode_path(url.substr(url.find("/",url.find("://") + 3)))
	var rows := []
	var field := ""
	var href := ""
	var modified := 0
	var size := 0
	var folder := false
	var complete := false
	while parser.read() == OK:
		match parser.get_node_type():
			XMLParser.NODE_ELEMENT:
				field = parser.get_node_name().get_slice(":",parser.get_node_name().count(":")).to_lower()
				if field == "response":
					href = ""
					modified = 0
					size = 0
					folder = false
				elif field == "collection": folder = true
			XMLParser.NODE_TEXT:
				if field == "href": href = parser.get_node_data().strip_edges()
				elif field == "getcontentlength": size = int(parser.get_node_data())
				elif field == "getlastmodified": modified = dav_time(parser.get_node_data())
			XMLParser.NODE_ELEMENT_END:
				field = ""
				var tag := parser.get_node_name().to_lower()
				if tag.ends_with("multistatus"): complete = true
				if tag != "response" and not tag.ends_with(":response"): continue
				if href.begins_with(url): href = prefix.uri_encode().replace("%2F","/") + href.substr(url.length())
				var full := MediaUri.decode_path(href).trim_suffix("/")
				if not full.begins_with(prefix): continue
				var name := full.substr(prefix.length())
				if name.contains("/") or not remote_path(name): continue
				var id := path + "/" + name
				var uri := "cloud://" + encoded(id.trim_prefix("/"))
				var row := {"title":name,"container":folder} if every else directory_entry(id,name,folder,uri,size,subtitle,true)
				if not every:
					var disc := disc_row(row if not row.is_empty() else {"id":id},name,uri,subtitle)
					if disc.has("title"): row = disc
				if not row.is_empty():
					row.size = size
					row.modified = modified
					rows.append(row)
	return listed(rows) if complete else ERROR

# The service already parsed both URLs and rejected embedded credentials.
# Allow same-origin streams. For alternate origins require standard HTTPS,
# and keep LAN aliases and literal addresses on the selected server.
static func direct_media(resolved: Dictionary) -> String:
	var url := str(resolved.get("direct",""))
	var server := str(resolved.get("url",""))
	if url.is_empty() or server.is_empty(): return ""
	for ch in ["@", "\\", "\r", "\n", "#"]:
		if url.contains(ch): return ""
	var authority := url.get_slice("/",2).get_slice("?",0).to_lower()
	if authority.is_empty(): return ""
	if url.get_slice("/",0)==server.get_slice("/",0) and authority==server.get_slice("/",2).to_lower(): return url
	if not url.begins_with("https://"): return ""
	var host := authority.trim_suffix(":443").trim_suffix(".")
	if host.contains(":") or host.is_valid_ip_address() or not host.contains("."): return ""
	if host.get_extension() in ["lan","local","localhost","internal","localdomain","home","arpa","intranet"]: return ""
	return url

static func resolve(a: Dictionary, uri: String, service: RefCounted = null, why := {}) -> Dictionary:
	if a.is_empty(): return {}
	var scheme := str(uri.get_slice("://",0))
	var prefix := scheme + "://" + str(a.id) + "/"
	if not uri.begins_with(prefix): return {}
	var relative := uri.substr(prefix.length())
	if scheme == "smb":
		var told := {}
		var began := Time.get_ticks_msec()
		var local := smb_root(a,relative,told)
		if not local.is_empty() and FileAccess.file_exists(local): return {"file":local}
		why.kind = "source"
		var folder := not local.is_empty() and DirAccess.dir_exists_absolute(local.get_base_dir())
		if not local.is_empty() and not folder: told = _shut(a,local,began)
		why.reason = "access_denied" if told.get("auth_required",false) else "not_found" if folder else told.get("reason","connection_failed")
		return {}
	if scheme == "cloud" and a.kind == "cloud":
		var path := MediaUri.decode_path(relative)
		if not remote_path(path): return {}
		return {"url":a.url + "/" + encoded(path), "headers":headers(a)}
	if scheme == "medialib" and a.kind == "server" and relative.begins_with("photo/"):
		var original := media(a,{"action":"photo","uri":uri},service)
		return original if not str(original.get("url","")).is_empty() else {}
	if scheme == "medialib" and a.kind == "server" and relative.begins_with("scene/"):
		var stream := media(a,{"action":"stream","uri":uri},service)
		if not str(stream.get("url","")).is_empty(): return stream
		why.kind = "source"
		why.status = int(stream.get("status",0))
		why.reason = {"DNS":"host_not_found","TIMEOUT":"server_timeout","REFUSED":"connection_failed","TLS":"tls_failed",
			"NETWORK":"connection_failed"}.get(stream.get("transport",""),"")
		return {}
	return {}
