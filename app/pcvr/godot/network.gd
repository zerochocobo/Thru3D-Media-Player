extends "res://pcvr/platform_services.gd"
## Only attached to the PC library. Work on per-request snapshots. Never expose auth via media_list.
signal cover_ready(id: int, image: Image)
const Sources := preload("res://pcvr/sources.gd")
const FIELDS := ["name","base","client","host","port","username","password"]
var vault := preload("res://pcvr/vault.gd").new()

func favorites_vault_begin(operation: String, path: String, password: String, payload: String) -> int:
	return vault.begin(operation,path,password,payload)

func favorites_vault_result(id: int) -> String:
	return vault.result(id)

func favorites_vault_open(path: String,password: String) -> String:
	return vault.sync("open",path,password,"")

func favorites_vault_create(path: String,password: String,payload: String) -> String:
	return vault.sync("create",path,password,payload)

func favorites_vault_save(path: String,payload: String) -> bool:
	return vault.save(path,payload)

func favorites_vault_lock() -> void:
	vault.stop()

var catalog := "user://pcvr-sources.dat"
const TRANSLATION_KEYS := "user://pcvr-translation.dat"
var _translation_locked := false

# The Windows user account holds the decryption key. Preserve an unreadable store
# when a portable copy has been opened by somebody else.
func translation_key_load() -> String:
	if not FileAccess.file_exists(TRANSLATION_KEYS): return ""
	_translation_locked = true
	var file := FileAccess.open(TRANSLATION_KEYS,FileAccess.READ)
	if not file or file.get_length()>16384: return ""
	var store = ClassDB.instantiate("PcvrStorage")
	var clear: PackedByteArray = store.protect(file.get_buffer(file.get_length()),false)
	if clear.is_empty() or clear.size()>4097 or clear[0]!=1: return ""
	var result := clear.slice(1).get_string_from_utf8()
	clear.fill(0)
	_translation_locked = false
	return result

func translation_key_save(value: String) -> bool:
	if _translation_locked: return false
	var data := PackedByteArray([1])
	data.append_array(value.to_utf8_buffer())
	if data.size()>4097: return false
	var store = ClassDB.instantiate("PcvrStorage")
	var encrypted: PackedByteArray = store.protect(data,true)
	data.fill(0)
	if encrypted.is_empty(): return false
	var pending := TRANSLATION_KEYS+".new"
	var file := FileAccess.open(pending,FileAccess.WRITE)
	if not file or not file.store_buffer(encrypted): return false
	file.flush()
	if file.get_error()!=OK: return false
	file.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(pending),ProjectSettings.globalize_path(TRANSLATION_KEYS))==OK

const Cloud := preload("res://pcvr/cloud.gd")
const OpenFailure := preload("res://pcvr/open_failure.gd")
const Recording := preload("res://pcvr/recording.gd")
var _cloud := Cloud.new()
var _saved := {}
var _hidden := {}
var _tickets := {}
var _active_private := {}

var _found := {}

func _servers() -> Array:
	var rows := []
	var servers := _found.duplicate()
	for a in _saved.values():
		if a.kind == "dlna": servers[a.id] = a
	for server in servers.values():
		rows.append({"id":server.id,"name":server.name,"location":server.location,"manual":_saved.has(server.id)})
	return rows

func media_dlna_servers() -> int:
	return _reply({"state":"ready","servers":_servers()})

func media_dlna_discover() -> int:
	return _dlna({"action":"discover"})

func media_dlna_save(raw: String) -> int:
	var q: Variant = JSON.parse_string(raw)
	if not q is Dictionary: return 0
	var host := str(q.get("host","")).strip_edges()
	var port := str(q.get("port",""))
	var scheme := str(q.get("scheme","http"))
	if not Sources.valid_host(host) or not port.is_valid_int() or int(port)<1 or int(port)>65535 or scheme not in ["http","https"]: return _reply(Sources.ERROR)
	var location := "%s://%s:%d" % [scheme,host,int(port)]
	var id := str(q.get("id",""))
	if not id.is_empty():
		var old: Dictionary = _saved.get(id,{})
		if old.get("kind") != "dlna": return 0
		if q.get("location")==old.location: location = old.location
	return _dlna({"action":"save","location":location,"id":id})

func media_dlna_remove(id: String) -> int:
	if _saved.get(id,{}).get("kind") != "dlna" or not _store(id,{}): return _reply(Sources.ERROR)
	return media_dlna_servers()

func media_dlna_browse(server: String, object_id: String) -> int:
	var a := _dlna_server(server)
	if a.get("kind")!="dlna": return _reply({"state":"error","error":"DLNA server unavailable"})
	return _dlna({"action":"browse","server_id":server,"object_id":object_id,"control_url":a.control_url,"service_type":a.service_type,
		"documents":_documents_named()})

func _dlna_server(id: String) -> Dictionary:
	var server: Dictionary = _saved.get(id,_found.get(id,{}))
	return server if server.get("kind")=="dlna" else {}

## A film from the history or the favourites may be on a server only an earlier run has found. Its address
## may have changed since, so it is looked for once more before the film counts as gone.
var _seeking := [] # [ticket, operation, server, query, callback]

func _dlna_dispatch(op: String,id: String,query: Dictionary,callback: Callable) -> int:
	var server := _dlna_server(id)
	if not server.is_empty(): return _dispatch(op,server,query,callback)
	if id.is_empty() or _saved.has(id): return 0
	_serial += 1
	var ticket := _serial
	_pending[ticket] = {"begin_ms":Time.get_ticks_msec(),"op":op,"args":query,"callback":callback,"owner":id}
	_seeking.append([ticket,op,id,query,callback])
	if _seeking.size()==1:
		_dlna({"action":"discover","seek":true})
		get_tree().create_timer(12.0).timeout.connect(func(): if not _seeking.is_empty() and _seeking[0][0]==ticket: _dlna_sought())
	return ticket

func _dlna_sought() -> void:
	var waiting := _seeking
	_seeking = []
	for row in waiting:
		if not _pending.has(row[0]): continue # cancelled meanwhile
		var server := _dlna_server(row[2])
		if server.is_empty(): _finish(row[0],{"failure":{"kind":"source","reason":"dlna_server_missing"}} if row[1]=="stream" else {})
		else: _dispatch(row[1],server,row[3],row[4],row[0])

const Files := preload("res://pcvr/files.gd")
## What the name of a server's file tells when the server does not (DlnaClient.didl).
const AUDIO_TYPES := {"mpeg":"mp3","mp4":"m4a","x-m4a":"m4a","flac":"flac","x-flac":"flac","ogg":"ogg","wav":"wav","x-wav":"wav","vnd.dts":"dts",
	"vnd.dts.hd":"dtshd","opus":"opus","x-opus":"opus","matroska":"mka","x-matroska":"mka","ac3":"ac3","x-ac3":"ac3","eac3":"eac3","x-eac3":"eac3"}
static func _named(name: String) -> String:
	var kind: String = Files.media_kind(name)
	var ext := name.get_extension().to_lower()
	return kind if not kind.is_empty() else "subtitle" if TEXT.known(ext) else ""

static func _documents_named() -> Array:
	return ["pdf"]+Files.BOOK_FORMATS+preload("res://pcvr/volume.gd").FORMATS+Files.Scenes.EXTENSIONS+TEXT.CODECS.keys()+TEXT.BITMAP.keys()

var _dlna_parents := {} # uri: the folder it was listed in

func _dlna_row(row: Dictionary,server: String,folder: String) -> void:
	if row.container: return
	row.uri = "dlna://"+server+"/"+str(row.id).uri_encode()
	if _dlna_parents.size()>=20000: _dlna_parents.erase(_dlna_parents.keys()[0])
	_dlna_parents[row.uri] = folder
	var name := str(row.get("file",""))
	var title := str(row.title)
	if row.kind=="file": row.kind = _named(name) if _named(name) not in ["","video","audio","image"] else _named(title)
	if _named(title)!=row.kind and _named(name)==row.kind: row.title = name if title.is_empty() else title+"."+name.get_extension()
	var mime := str(row.get("mime","")).trim_prefix("audio/")
	if row.kind=="audio" and _named(row.title)!="audio" and AUDIO_TYPES.has(mime): row.audio_import_title = row.title+"."+AUDIO_TYPES[mime]
	row.erase("file")
	row.erase("mime")

func _dlna(q: Dictionary,callback := Callable()) -> int:
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"dlna","owner":q.get("server_id",""),"args":q,"callback":callback}
	_cloud.send(_serial,"dlna",{"provider":"dlna"},q)
	return _serial

func _dlna_result(id: int,q: Dictionary,r: Dictionary) -> void:
	var callback: Callable = _pending.get(id,{}).get("callback",Callable())
	_pending.erase(id)
	var reply := {"state":"ready","source":"dlna"}
	match q.action:
		"computers":
			var local: Array = [smb_local_host()]
			for host in r.get("hosts",[]):
				if Sources.valid_host(host) and not local.has(host) and not IP.get_local_addresses().has(host): local.append(host)
			return _deliver(id,{"state":"ready","discovered":local.map(func(h): return {"name":h,"host":h})})
		"discover":
			if not r.get("servers",[]).is_empty(): _found.clear()
			for row in r.get("servers",[]):
				row.merge({"kind":"dlna","provider":"dlna"})
				_found[row.id] = row
			if q.get("seek",false): return _dlna_sought()
		"save":
			if not r.has("control_url"): return _deliver(id,Sources.ERROR)
			var key := str(q.id) if not q.id.is_empty() else str(r.id)
			r.merge({"kind":"dlna","provider":"dlna","id":key},true)
			if not _store(key,r): return _deliver(id,Sources.ERROR)
		"browse":
			for entry in r.get("entries",[]): _dlna_row(entry,str(q.server_id),str(q.object_id))
			if not callback.is_null():
				if callback.is_valid(): callback.call(r)
				return
			if not r.has("entries"): return _deliver(id,{"state":"error","error":"DLNA server unavailable"})
			reply.merge({"server_id":q.server_id,"object_id":q.object_id,"entries":r.entries})
			return _deliver(id,reply)
	reply.servers = _servers()
	_deliver(id,reply)

var report_interval := 10000
var _reports := []
var _report_state := {}
var _epochs := {}
var _sending := false
var _network_history := true

func set_playback_privacy(mode: String,_legacy: bool) -> void:
	_network_history = mode=="all"
	pc_windows.record(_network_history)
	if not _network_history:
		_page_turns.clear()
		if is_instance_valid(_reader): _reader._place = {}
		_report_state.clear()
		_watch.clear()
		_reports.clear()
		for id in _saved:
			if _saved[id].get("kind")=="server": _epochs[id] = _epochs.get(id,0)+1

func clear_playback_private_data() -> bool:
	var cleared := pc_web.clear_history()
	_reports.clear()
	_moves.clear()
	_shares.clear()
	share_stamps.clear()
	_local_files.clear()
	_objects.clear()
	_targets.clear()
	_tickets.clear()
	_active_private.clear()
	for kept in [_announced,_announced_sounds,_links,_dlna_parents,_dav_found]: kept.clear()
	clear_media_server_cache()
	for key in _forms.keys():
		if str(_forms[key].view.state).begins_with("hidden"):
			account_cancel(key)
	for id in _saved:
		var account: Dictionary = _saved[id]
		if account.get("kind")=="server": _epochs[id] = _epochs.get(id,0)+1
		if _hidden.has(id) and _hidden[id]!="locking" and account.has("mount"):
			_revoke(id)
			_hidden[id] = "locking"
			_hidden_request(account,0,{"action":"close"})
	return cleared

func set_media_server_report_interval(value: int) -> void:
	report_interval = preload("res://scripts/media_server_playback.gd").normalize_interval(value)

# Serial delivery prevents a delayed progress packet from overtaking Stop.
func media_server_playback(raw: String) -> void:
	if not _network_history: return
	var state: Variant = JSON.parse_string(raw)
	if not state is Dictionary or state.get("event") not in ["start","progress","stop"]: return
	var uri := str(state.get("uri",""))
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if a.get("kind") != "server" or not uri.begins_with("medialib://"+a.id+"/scene/"): return
	if a.get("provider") not in ["emby","jellyfin","stash"] or state.get("epoch") != _epochs.get(a.id,0): return
	var item := str(state.get("item",Sources.MediaUri.decode_path(uri.get_slice("/",4).get_slice("?",0))))
	if not Sources.valid_part(item): return
	var data := {"ItemId":item,"PositionTicks":maxi(0,int(state.position_ms))*10000}
	for pair in [["session","PlaySessionId"],["source","MediaSourceId"]]:
		if not str(state.get(pair[0],"")).is_empty(): data[pair[1]]=state[pair[0]]
	if state.event!="stop" or a.provider=="emby":
		data.merge({"IsPaused":bool(state.paused),"IsMuted":bool(state.muted),"CanSeek":true,
			"PlayMethod":"DirectPlay","VolumeLevel":clampi(int(state.volume),0,100)})
	if a.provider=="emby":
		data.PlaybackRate = state.speed
		data.QueueableMediaTypes = ["Video"]
		if state.event=="progress":
			data.EventName = "TimeUpdate"
			if _report_state.get("session")==state.get("session") and not _report_state.is_empty():
				if state.paused!=_report_state.paused: data.EventName = "Pause" if state.paused else "Unpause"
				elif state.get("audio")!=_report_state.get("audio"): data.EventName = "AudioTrackChange"
				elif state.get("subtitle")!=_report_state.get("subtitle"): data.EventName = "SubtitleTrackChange"
				elif state.volume!=_report_state.volume or state.muted!=_report_state.muted: data.EventName = "VolumeChange"
				elif state.speed!=_report_state.speed: data.EventName = "PlaybackRateChange"
	_report_state = {} if state.event=="stop" else state
	if a.provider=="stash": data = _watched(state,item)
	var row := {"server_id":a.id,"event":state.event,"body":data}
	if state.event == "progress" and not _reports.is_empty() and _reports.back().event == "progress" and _reports.back().server_id == a.id:
		var unsent: Dictionary = _reports.pop_back().body
		if unsent.get("ItemId")==item and data.has("PlayedMs"): data.PlayedMs += int(unsent.get("PlayedMs",0))
	if _reports.size()<32: _reports.append(row)
	_flush_reports()

var _watch := {} # the film being reported to Stash: {"item","at","paused","total"}

## Stash keeps the time watched and counts a play once enough was seen (StashClient.watched). A pause, a sleeping
## computer and a stall are not watching.
func _watched(state: Dictionary,item: String) -> Dictionary:
	var now := Time.get_ticks_msec()
	if state.event=="start" or _watch.get("item")!=item: _watch = {"item":item,"at":now,"paused":true,"total":0}
	var seen := 0 if _watch.paused else mini(now-int(_watch.at),2*report_interval)
	_watch.merge({"at":now,"paused":bool(state.paused),"total":int(_watch.total)+seen},true)
	return {"ItemId":item,"PositionTicks":maxi(0,int(state.position_ms))*10000,"PlayedMs":seen,"PlayedTotalMs":_watch.total,
		"Activity":state.get("activity",{}),"Last":state.event=="stop"}

## Stash streams one file of a scene. Another one is lent its place while it plays (StashPrimary in StashClient.kt), and
## the requests, each a process of its own, learn here what is lent. By server and scene: {"scene","own","shown"}.
var _loans := {}
var _film := ""
var _loans_due := false

func film_playing(uri: String) -> void:
	_film = uri.get_slice("?",0)
	_look_at_loans()

## Also of a film nobody waits for any more.
func _keep_loan(loan: Dictionary) -> void:
	var key := "medialib://%s/scene/%s" % [loan.server,loan.scene]
	if loan.has("own"): _loans[key] = loan.merged({"at":Time.get_ticks_msec()})
	else: _loans.erase(key)
	_look_at_loans()

func _look_at_loans() -> void:
	if _loans_due or _loans.is_empty() or _closing or not is_inside_tree(): return
	_loans_due = true
	get_tree().create_timer(3.0).timeout.connect(_give_back)

static func _return_of(loan: Dictionary) -> Dictionary: return {"action":"stash_primary","scene":loan.scene,"own":loan.own,"shown":loan.shown}

## Leaving the program with such a film open.
func _give_all_back() -> void:
	for loan in _loans.values():
		if not _saved.has(loan.server): continue
		var host: RefCounted = Host.new(); host.patience = 3000
		Sources.media(_saved[loan.server],_return_of(loan),host); host.close()
	_loans.clear()

## A film between its answer and its first picture is not known here yet, so a fresh loan is left alone for a while.
func _give_back() -> void:
	_loans_due = false
	if _closing: return
	var opening: bool = _pending.values().any(func(job): return job.op=="stream")
	for key in _loans.keys():
		if key==_film or opening or Time.get_ticks_msec()-int(_loans[key].at)<30000: continue
		var loan: Dictionary = _loans[key]
		_loans.erase(key)
		if _saved.has(loan.server): _dispatch("give_back",_saved[loan.server],_return_of(loan))
	if _loans.keys().any(func(key): return key!=_film): _look_at_loans()

func _flush_reports() -> void:
	if _sending or _closing: return
	while not _reports.is_empty():
		var row: Dictionary = _reports.pop_front()
		if not _saved.has(row.server_id): continue
		_sending = true
		_dispatch("report",_saved[row.server_id],row)
		return

var _report_outcomes := {} # by server: {"last","failed","lines"}

## "My progress does not reach the server": says so when it starts, changes and ends. In between only the 10th,
## 100th... failure in a row (MediaServerPlayback.kt). Never an address, a title or an item.
func _note_report(id: String,event: String,answer: Dictionary) -> void:
	var status := int(answer.get("http_status",0))
	var outcome := "ok" if answer.get("state")!="error" else "http_%d"%status if status>=100 and status<600 else "failed"
	var seen: Dictionary = _report_outcomes.get_or_add(id,{"last":"","failed":0,"lines":0})
	var before: int = seen.failed
	seen.failed = 0 if outcome=="ok" else before+1
	var worth: bool = outcome!=seen.last or seen.failed in [10,100,1000]
	seen.last = outcome
	if not worth or seen.lines>=40: return
	seen.lines += 1
	preload("res://scripts/diagnostic_log.gd").record("media_server_report",{"provider":str(_saved[id].get("provider","")),"operation":event,"outcome":outcome,"failed":maxi(before,seen.failed)})

func media_cloud_page(path: String, offset: int, refresh: bool) -> int:
	return media_cloud_page_options(path,offset,refresh,"source","",48,false)

func media_cloud_sorted_page(path: String, offset: int, refresh: bool, order: String) -> int:
	return media_cloud_page_options(path,offset,refresh,order,"",48,false)

func media_cloud_directory_page(path: String, offset: int, refresh: bool, order: String, folder_id: String) -> int:
	return media_cloud_page_options(path,offset,refresh,order,folder_id,48,false)

func media_clipboard_text() -> String:
	return DisplayServer.clipboard_get()

func _cloud_lost() -> void:
	_tickets.clear()
	_active_private.clear()
	for id in _hidden:
		_hidden[id] = "locking"
		_invalidate_targets(id)
	for form in _forms.values():
		if not _hidden.has(form.id): continue
		form.view.result = {}
		form.view.state = "hidden_lock"
		form.view.busy = false
		form.view.error = "Could not confirm hidden mode. Try again."
		form.view.revision += 1

func media_cloud_search(path: String, query: String, scope: String, kind: String, cursor: String, refresh: bool) -> int:
	return _search(path,{"query":query,"scope":scope,"kind":kind,"cursor":cursor,"refresh":refresh})

func media_cloud_search_resolve(path: String, token: String) -> int:
	return _search(path,{"token":token})

func _search(path: String, q: Dictionary) -> int:
	var id := path.get_slice("/",1)
	var a: Dictionary = _saved.get(id,{})
	if a.get("kind")=="cloud" and a.get("provider")=="webdav" and (path=="/"+id or path.begins_with("/"+id+"/")): return _search_dav(a,path,q)
	if not a.has("mount") or not path.begins_with("/"+id): return 0
	if q.has("scope") and q.scope not in Cloud.scopes(a.provider): return 0
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"search","owner":id,"args":q.merged({"path":path,"orders":Cloud.orders(a.provider)})}
	q.remote = "/" if path == "/"+id else path.trim_prefix("/"+id)
	_cloud.send(_serial,"searchresolve" if q.has("token") else "search",a,q)
	return _serial

## What was found stays for five minutes, for the later pages and for opening a row.
var _dav_found := {}
func _search_dav(a: Dictionary, path: String, q: Dictionary) -> int:
	q.path = path
	if not q.has("token") and (q.scope!="current" or q.query.strip_edges().is_empty() or q.kind not in ["all","video","image","folder","subtitle"]): return 0
	var at: PackedStringArray = str(q.get("token",q.get("cursor",""))).split(":")
	if at.size()==1 and not q.has("token"): return _dispatch("dav_search",a,q)
	_serial += 1
	var answer := {"state":"error","error":"Cloud search failed","source":"cloud_search_resolve" if q.has("token") else "cloud_search"}
	answer.merge(q)
	var kept: Dictionary = _dav_found.get(at[0],{})
	var index := int(at[1]) if at.size()==2 and at[1].is_valid_int() else -1
	if kept.get("path","")==path and Time.get_ticks_msec()<kept.until and index>=0 and index<kept.found.size():
		if q.has("token"): answer.merge({"state":"ready","entry":kept.found[index].merged({"cloud_id":"","sort_orders":Cloud.orders("webdav")})},true)
		elif kept.query==q.query and kept.kind==q.kind: answer = Cloud.dav_search_page(q,kept.found,at[0],index)
	if answer.state=="ready": answer.erase("error")
	_deliver.call_deferred(_serial,answer)
	return _serial

func _dav_searched(q: Dictionary, page: Dictionary) -> Dictionary:
	if not page.has("found"): return {"state":"error","error":"Cloud search failed","source":"cloud_search"}.merged(q)
	for key in _dav_found.keys():
		if Time.get_ticks_msec()>=_dav_found[key].until or _dav_found.size()>=4: _dav_found.erase(key)
	var key := _id()
	_dav_found[key] = {"path":q.path,"query":q.query,"kind":q.kind,"found":page.found,"until":Time.get_ticks_msec()+300000}
	return Cloud.dav_search_page(q,page.found,key,0)

## What a server said about a film's subtitles when it opened: film: [track], and where each one is.
var _announced := {}
var _announced_sounds := {}
var _links := {}

func _announce(film: String,captions: Array) -> void:
	if _announced.size()>=16:
		for track in _announced[_announced.keys()[0]]: _links.erase(track.uri)
		_announced_sounds.erase(_announced.keys()[0])
		_announced.erase(_announced.keys()[0])
	var tracks := []
	for i in captions.size():
		var row: Dictionary = captions[i]
		if not TEXT.known(str(row.get("extension",""))) or row.extension=="idx": continue
		# The name stays the same the next time, so that a remembered choice finds it.
		var uri := "sidecar://%s/%d.%s"%[film.sha256_text().left(16),i,row.extension]
		_links[uri] = {"url":str(row.url),"headers":str(row.get("headers",""))}
		tracks.append({"uri":uri,"title":str(row.get("title","")),"language":str(row.get("language",""))})
	_announced[film] = tracks

## The subtitles and comments that belong to a film elsewhere. The callback gets {"tracks":[{"uri","title"}],"comments":uri}.
func find_captions(uri: String,callback: Callable) -> int:
	var scheme := uri.get_slice("://",0)
	if scheme in ["medialib","dlna"]:
		callback.call_deferred({"tracks":_announced.get(uri,[]),"sounds":_announced_sounds.get(uri,[])})
		return 1
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if a.get("kind") not in ["cloud","smb"] or scheme!=a.kind: return 0
	if not a.has("mount"): return _dispatch("beside",a,{"uri":uri},callback)
	# A folder shown as a whole is not asked for again.
	if not _cloud.listed(uri): return _dispatch("beside",a,{"uri":uri},callback)
	callback.call_deferred(_drive_sidecars(uri))
	return 1

func _drive_sidecars(uri: String) -> Dictionary:
	var film := Sources.MediaUri.filename(uri)
	var names := _cloud.names_beside(uri)
	return _sidecar_uris(uri,{"files":Sidecars.ranked(film,names),"comments":Sidecars.comments(film,names),"sounds":Sidecars.sounds(film,names)})

const Sidecars := preload("res://pcvr/sidecars.gd")

static func _sidecar_uris(film: String,found: Dictionary) -> Dictionary:
	var place := func(name: String) -> String: return film.get_base_dir()+"/"+(name if film.begins_with("smb://") else Sources.encoded(name))
	return {"tracks":found.files.map(func(n): return {"uri":place.call(n),"title":n.get_file()}),
		"comments":place.call(found.comments) if not found.comments.is_empty() else "","sounds":found.sounds}

func _find_beside(a: Dictionary,uri: String) -> Dictionary:
	if a.kind=="smb":
		var there := Sources.resolve(a,uri)
		if not there.has("file"): return {}
		return _sidecar_uris(uri,Sidecars.around(there.file))
	var film := Sources.MediaUri.filename(uri)
	var page := Sources.dav(a,"/"+Sources.MediaUri.decode_path(uri.trim_prefix("cloud://")).get_base_dir(),false,true)
	var names: Array = page.get("entries",[]).filter(func(r): return not r.container).map(func(r): return r.title)
	return _sidecar_uris(uri,{"files":Sidecars.ranked(film,names),"comments":Sidecars.comments(film,names),"sounds":Sidecars.sounds(film,names)})

func fetch_comments(uri: String,callback: Callable) -> int:
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if a.get("kind") not in ["cloud","smb"] or uri.get_slice("://",0)!=a.kind or uri.get_extension().to_lower()!="xml": return 0
	return _dispatch("caption",a,{"uri":uri,"ext":"xml"},callback)

## [stream], [pick]: which language of an IDX, as captions.gd takes them.
func fetch_caption(uri: String, callback: Callable, stream := -1, pick := Callable()) -> int:
	if _links.has(uri): return _dispatch("caption",{"loopback":_links[uri].url},{"uri":uri,"ext":uri.get_extension(),"headers":_links[uri].headers,"loose":true},callback)
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if a.get("kind") not in ["cloud","smb"] or uri.get_slice("://",0) != a.kind: return 0
	var ext := Sources.MediaUri.filename(uri).get_extension().to_lower()
	if not TEXT.known(ext): return 0
	var q := {"uri":uri,"ext":ext,"stream":stream,"pick":pick}
	if ext!="idx": return _dispatch("caption",a,q,callback)
	# The pictures first, and then the index that says where each of them is.
	return _dispatch("caption",a,{"uri":TEXT.beside_index(uri),"ext":"sub"},func(found: Dictionary):
		if not found.has("bytes") or _dispatch("caption",a,q.merged({"sub":found.bytes}),callback)<=0: callback.call({}))

# Same page-session ownership as PdfDocuments. The menu and the image viewer
# hold separate references. Pages and credentials are never written to disk.
var _documents := {}

var _pdfs := preload("res://pcvr/pdf.gd").new(self)

func pdf_open(uri: String) -> int: return pdf_open_at(uri,"{}")

func pdf_open_at(uri: String,identity: String) -> int:
	if not preload("res://scripts/pdf_pages.gd").komga(uri):
		_serial += 1
		var id := _serial # Finding the file takes another number.
		var hint: Variant = JSON.parse_string(identity) if identity.length()<=16384 else {}
		return id if _pdfs.start(id,uri,hint if hint is Dictionary else {}) else -1
	var account: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if account.get("provider")!="komga": return -1
	var hint: Variant = JSON.parse_string(identity) if identity.length()<=16384 else {}
	var id := _dispatch("document",account,{"uri":uri,"action":"komga_open","history":_network_history,"settings":hint if hint is Dictionary else {}})
	_documents[str(id)] = {"refs":1,"uri":uri,"count":0}
	return id

func _book_ready(id: int,result: Dictionary) -> void:
	var key := str(id)
	if not _documents.has(key): return
	var n := int(result.get("page_count",0))
	if n<1 or n>20000 or result.get("uri")!=_documents[key].uri:
		archive_ready.emit(id,JSON.stringify({"state":"error","error":"PDF_NETWORK_UNAVAILABLE"}))
		return
	_documents[key].count = n
	_documents[key].profile = str(result.get("profile",""))
	var at: Variant = result.get("komga_at")
	result.erase("komga_at")
	var rows := []
	for page in n:
		rows.append({"title":"%05d.png"%(page+1),"kind":"image","uri":"pdfpage://%s/%d"%[key,page],
			"pdf_page":page,"pdf_pages":n,"book_at":"page/"+str(page)})
	archive_ready.emit(id,JSON.stringify({"state":"ready","session":key,"source_file":result,"entries":rows}.merged({"komga_at":at} if at is String else {})))

## Reading progress for the server a book came from. It hears of the last of several quick turns, a moment
## later. Its answer is not awaited, and a refused turn is never sent again: a newer one may have been made elsewhere.
var _page_turns := {}

func komga_page_turn(session: String,page: int) -> void:
	var book: Dictionary = _documents.get(session,{})
	if book.get("expired",false) or page<1 or page>book.get("count",0): return
	_page_turn(book,str(page),false)

func komga_book_turn(session: int,at: String,end: bool) -> void:
	if not is_instance_valid(_reader) or session<=0 or session!=_reader.id: return
	if _reader.document>0: _page_turn(_documents.get(str(_reader.document),{}),at,end)
	elif _network_history: _reader.turn(at,end)

func _page_turn(book: Dictionary,at: String,end: bool) -> void:
	if not _network_history or book.get("expired",false) or str(book.get("profile","")).is_empty(): return
	var row := {"action":"komga_turn","uri":book.uri,"profile":book.profile,"at":at,"end":end,
		"modified":int(Time.get_unix_time_from_system()*1000.0)}
	_page_turns[book.uri] = row
	get_tree().create_timer(1.2).timeout.connect(_send_turn.bind(row))

func _send_turn(row: Dictionary) -> void:
	if not is_same(_page_turns.get(row.uri),row): return
	_page_turns.erase(row.uri)
	var account: Dictionary = _saved.get(str(row.uri).get_slice("/",2),{})
	if _network_history and account.get("provider")=="komga": _dispatch("turn",account,row)

## What the reader's helper needs to fetch a server's own book file.
func book_account(uri: String) -> Dictionary:
	var account: Dictionary = _saved.get(uri.get_slice("/",2),{})
	return account if account.get("provider")=="komga" and uri.begins_with("medialib://"+str(account.id)+"/book/") else {}

func keeps_history() -> bool: return _network_history

## [route]: also the proxy to use, for a reader that is not told of it another way.
func book_source(uri: String,callback: Callable,route := false) -> int:
	if not uri.begins_with("dlna://"): return _photo_source(uri,callback,route)
	return _dlna_dispatch("photo",uri.get_slice("/",2),{"uri":uri,"location":true,"route":route},callback) if not uri.get_slice("/",3).is_empty() else 0

## Where a disc on a share or behind an address can be read in pieces: {"source":{...}} for the callback.
func disc_source(uri: String,callback: Callable) -> int:
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if Sources.is_disc_folder(uri): return _disc_folder(a,uri,callback)
	if a.get("kind")!="server" or uri.get_slice("://",0)!="medialib": return book_source(uri,callback,true)
	return _dispatch("photo",a,{"uri":uri,"location":true,"route":true},callback)

## A disc's folder on a drive, laid out as one image by the services. The image lives as long as a reader keeps
## its source, so another title of the same disc does not fetch the disc's small files again.
const DISC_MS := 240000
var _laid_out := {}
var _layouts := {} # the services still at it, by request

func _disc_folder(a: Dictionary,uri: String,callback: Callable) -> int:
	if a.get("kind")!="cloud": return 0
	# A drive's own names may hold what a Windows path may not; its helper checks them.
	if not a.has("mount") and not Sources.remote_path(Sources.MediaUri.decode_path(uri.trim_prefix("cloud://"+str(a.id)+"/"))): return 0
	var kept: Variant = _laid_out.get("service") # a WeakRef
	var service: RefCounted = kept.get_ref() if kept else null
	if service and _laid_out.uri==uri and _laid_out.owner==a.hash() and service.running():
		callback.call_deferred({"source":{"url":_laid_out.url,"folder":service}})
		_serial += 1
		return _serial
	service = preload("res://pcvr/services.gd").new()
	var id := _dispatch("folder",a,{"uri":uri,"dvd":not uri.get_file().to_upper()=="BDMV","service":service},callback)
	_layouts[id] = service
	return id

func _stop_laying_out(id: int) -> void:
	if not _layouts.has(id): return
	_layouts[id].abort()
	if not _workers.has(id): _layouts.erase(id)

func _disc_folder_ready(job: Dictionary,result: Dictionary) -> void:
	var q: Dictionary = job.args
	if not str(result.get("url","")).is_empty() and _saved.has(job.owner):
		_laid_out = {"uri":q.uri,"owner":_saved[job.owner].hash(),"url":result.url,"service":weakref(q.service)}
		result = {"source":{"url":result.url,"folder":q.service}}
	else: result = {"failure":{"kind":"source"}.merged({"reason":str(result.reason)} if not str(result.get("reason","")).is_empty() else {})}
	if job.callback.is_valid(): job.callback.call(result)

func _read_archive(id: int,uri: String,title: String,password: String,remember: Callable) -> bool:
	if uri.begins_with("file://"): return super._read_archive(id,uri,title,password,remember)
	var name := Sources.MediaUri.filename(uri)
	if name.get_extension().to_lower() not in _volume.FORMATS: name = title.get_file()
	if name.get_extension().to_lower() not in _volume.FORMATS: return false
	_volume.locate(id,uri)
	if disc_source(uri,_archive_found.bind(id,uri,name,password,remember))>0: return true
	_volume.release()
	return false

func _archive_found(result: Dictionary,id: int,uri: String,name: String,password: String,remember: Callable) -> void:
	var source: Dictionary = result.get("source",{})
	source.drive = uri.begins_with("cloud://")
	_volume.read_source(id,name,source,password,archive_ready.emit,remember)

signal scene_file_imported(id: int,payload: String)
signal background_audio_imported(id: int,payload: String)
var _incoming := preload("res://pcvr/incoming.gd").new()

func import_scene_file(uri: String,title: String) -> int: return _incoming.start("scene",uri,title,_incoming_place)
func import_prop_file(uri: String,title: String) -> int: return import_scene_file(uri,title)
func scene_file_import_progress(id: int) -> float: return _incoming.progress("scene",id)
func cancel_scene_file_import(id: int) -> void: _incoming.cancel("scene",id)
func background_audio_import_progress(id: int) -> float: return _incoming.progress("audio",id)
func cancel_background_audio_import(id: int) -> void: _incoming.cancel("audio",id)

func import_background_audio(uri: String,title: String) -> int:
	return _incoming.start("audio",uri,title,_incoming_place,_keep_song)

## The song is checked and named after its content by the code for files of this PC.
static func _keep_song(copy: String,title: String) -> Dictionary:
	var importer := preload("res://scripts/background_audio_import.gd").new()
	var result: Dictionary = importer._copy(copy,title)
	importer.free()
	DirAccess.remove_absolute(copy)
	return result

## Songs played from a folder without being kept (background_audio.gd, music_preview.gd).
var songs := preload("res://pcvr/songs.gd").new()

func preview_background_audio(uri: String) -> int: return _preview.start(self,uri,songs,_incoming_place)
func directory_song(uri: String,title: String,done: Callable) -> bool: return songs.bring("song",uri,title,_incoming_place,done)

func _incoming_place(uri: String,callback: Callable) -> int:
	return disc_source(uri,callback)

## The photo wall, picture windows and backgrounds each ask in their own name.
signal photo_preview_ready(id: int,payload: String)
signal pip_image_ready(id: int,payload: String)
signal background_image_ready(id: int,payload: String)
var pictures := preload("res://pcvr/pictures.gd").new()

func _picture(sort: String,uri: String) -> int:
	_serial += 1
	return pictures.start(_serial,sort,uri,fetch_photo)

func open_photo_preview(uri: String) -> int: return _picture("preview",uri)
func cancel_photo_preview(id: int) -> void: pictures.release(id)
func release_photo_preview(id: int) -> void: pictures.release(id)
func open_pip_image(uri: String) -> int: return _picture("pip",uri)
func cancel_pip_image(id: int) -> void: pictures.release(id)
func release_pip_image(id: int) -> void: pictures.release(id)
func open_background_image(uri: String) -> int: return _picture("background",uri)
func release_background_image(id: int) -> void: pictures.release(id)

func _picture_done(sort: String,id: int,result: Dictionary) -> void:
	var answer: Signal = {"preview":photo_preview_ready,"pip":pip_image_ready,"background":background_image_ready}[sort]
	answer.emit(id,JSON.stringify(result))

func _process(delta: float) -> void:
	super._process(delta)
	_incoming.pump()
	pictures.pump()
	songs.pump()

func _incoming_done(sort: String,id: int,result: Dictionary) -> void:
	(scene_file_imported if sort=="scene" else background_audio_imported).emit(id,JSON.stringify(result))

func pdf_retain(key: String) -> bool:
	if _pdfs.has(key): return _pdfs.retain(key)
	if not _documents.has(key) or _documents[key].get("expired",false) or not _documents[key].count: return false
	_documents[key].refs += 1
	return true

func pdf_close(key: String) -> void:
	if _pdfs.has(key): return _pdfs.release(key)
	if not _documents.has(key): return
	_documents[key].refs -= 1
	if not _documents[key].refs: _documents.erase(key)

## A page no larger than the reader shows it. Servers choose the size of theirs.
func document_page(uri: String,edge: int,callback: Callable) -> bool:
	return _pdfs.page(uri,callback,edge) if _pdfs.has(uri.get_slice("/",2)) else fetch_photo(uri,callback)>0

## Where a document can be read in pieces. It goes to the helper alone, never into a row or a log.
func _photo_source(uri: String,callback: Callable,route := false) -> int:
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if a.get("kind") not in ["cloud","smb"] or uri.get_slice("://",0)!=a.kind: return 0
	if a.has("mount") and not Sources.remote_path(Sources.MediaUri.decode_path(uri.get_slice("://",1).trim_prefix(str(a.id)+"/"))): return 0
	return _dispatch("photo",a,{"uri":uri,"location":true,"route":route},callback)

## Pictures viewed from a server, kept on this PC. The viewer says which (photo.gd).
var originals := preload("res://pcvr/photo_originals.gd").new()

func set_photo_originals_limit(megabytes: int) -> void: originals.set_limit(megabytes*1048576)
func clear_photo_originals() -> void: originals.clear()
func clear_photo_cache() -> void:
	super()
	originals.clear()
func photo_cache_usage() -> String:
	return JSON.stringify(JSON.parse_string(super.photo_cache_usage()).merged({"original_bytes":originals.bytes_kept()}))

## [limit]: a larger picture is not fetched. One prepared ahead need not fill the memory.
func fetch_photo(uri: String, callback: Callable, limit := MAX_PICTURE) -> int:
	if not originals.holds(uri,limit) or originals.unsure(uri)>0: return _fetch_photo(uri,callback,limit)
	var owner := str(_saved.get(uri.get_slice("/",2),{}).get("id",""))
	if owner.is_empty() and not uri.begins_with("dlna://"): return 0
	var q := {"uri":uri,"limit":limit,"kept":true}
	if owner.is_empty(): q.loose = true
	return _dispatch("photo",{"id":owner},q,func(reply: Dictionary):
		if reply.get("bytes",PackedByteArray()).is_empty() and _fetch_photo(uri,callback,limit)>0: return
		callback.call(reply))

func _fetch_photo(uri: String, callback: Callable, limit := MAX_PICTURE) -> int:
	if uri.begins_with("pdfpage://") and _pdfs.has(uri.get_slice("/",2)): return int(_pdfs.page(uri,callback))
	if uri.begins_with("pdfpage://"):
		var key := uri.get_slice("/",2)
		var doc: Dictionary = _documents.get(key,{})
		var page := int(uri.get_slice("/",3))
		if doc.get("expired",false) or page<0 or page>=doc.get("count",0) or uri!="pdfpage://%s/%d"%[key,page]: return 0
		var owner := str(doc.uri).get_slice("/",2)
		if not _saved.has(owner): return 0
		return _dispatch("document",_saved[owner],{"uri":doc.uri,"action":"komga_page","page":page,"key":key},callback)
	if uri.begins_with("dlna://"):
		return _dlna_dispatch("photo",uri.get_slice("/",2),{"uri":uri,"limit":limit},callback) if not uri.get_slice("/",3).is_empty() else 0
	if uri.begins_with("comic://"):
		_serial += 1
		return _serial if _volume.request(uri,callback) else 0
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	if a.get("kind")=="server" and uri.begins_with("medialib://"+str(a.id)+"/photo/"): return _dispatch("photo",a,{"uri":uri,"limit":limit},callback)
	if a.get("kind") not in ["cloud","smb"] or uri.get_slice("://",0)!=a.kind: return 0
	if Sources.MediaUri.filename(uri).get_extension().to_lower() not in Sources.Images: return 0
	if a.has("mount") and not Sources.remote_path(Sources.MediaUri.decode_path(uri.get_slice("://",1).trim_prefix(str(a.id)+"/"))): return 0
	return _dispatch("photo",a,{"uri":uri,"limit":limit},callback)

const MAX_PICTURE := 128*1024*1024 # camera files and moving pictures run to tens of megabytes

func _read_remote(a: Dictionary,q: Dictionary,limit: int) -> PackedByteArray:
	var server: bool = a.get("kind")=="server" and not a.has("loopback")
	if server: q._why = {}
	var target := {"url":a.loopback,"headers":q.get("headers","")} if a.has("loopback") else _server_call(a,q,"stream") if server else Sources.resolve(a,q.uri)
	q._name = str(target.get("name",""))
	var bytes := PackedByteArray()
	if target.has("file"):
		var reader := FileAccess.open(target.file,FileAccess.READ)
		q._large = reader and reader.get_length()>limit
		if not reader or q._large: return PackedByteArray()
		bytes = reader.get_buffer(reader.get_length())
	elif target.has("url"):
		var client = ClassDB.instantiate("PcvrStorage")
		var route: String = Host.route(target.url) if server or q.get("outside",false) else ""
		# No folder said how large it is. The answer does, before any of it is read.
		if q.get("_unsure",0)>0:
			var said: Dictionary = client.request(target.url,target.get("headers",""),"GET","",route,0)
			var kept := originals.take(q.uri) if said.get("length",-1)==q._unsure else {}
			if not kept.is_empty():
				q.kept = true
				return kept.bytes
			if said.has("length"): originals.forget(q.uri)
		var data: Dictionary = client.request(target.url,target.get("headers",""),"GET","",route,limit)
		q._large = data.get("too_large",false)
		if not data.has("body") or data.get("code")!=200: return PackedByteArray()
		bytes = data.body
	return bytes if bytes.size()<=limit else PackedByteArray()

func _caption_data(a: Dictionary,q: Dictionary) -> Dictionary:
	var pictures: bool = q.ext in ["sup","sub"]
	var bytes := _read_remote(a,q,TEXT.MAX_BITMAP if pictures else TEXT.MAX_BYTES)
	if bytes.is_empty(): return {}
	if q.ext in ["xml","sub"]: return {"bytes":bytes}
	var reader := TEXT.new()
	if TEXT.BITMAP.has(q.ext):
		reader.stream = q.get("stream",-1)
		reader.pick = q.get("pick",Callable())
		var shown := reader.read_fetched(q.ext,bytes,q.get("sub",PackedByteArray()))
		return {} if shown.is_empty() else shown.merged({"path":q.uri})
	var events := reader.read_text(bytes,q.ext)
	return {} if events.is_empty() else {"path":q.uri,"rows":events,"bytes":bytes}

var _shares := {}
var share_stamps := {} # of every file listed so far, for films ticked in more than one folder

# Only an entry from the current SMB listing can grant read access to a
# UNC thumbnail. Never interpret the path in an incoming URI as a host.
func local_thumbnail_request(json: String) -> int:
	var item: Variant = JSON.parse_string(json)
	if not item is Dictionary: return -1
	var uri := str(item.get("uri",""))
	if Apart.eligible(item): return _apart.start(item)
	if not uri.begins_with("smb://"): return super.local_thumbnail_request(json)
	var account: Dictionary = _saved.get(uri.get_slice("/",2),{})
	var row: Dictionary = _shares.get(uri,{})
	var source := {}
	if account.get("kind")=="smb" and not row.is_empty() and item.get("kind")==row.kind \
			and Sources.valid_host(str(account.host).get_slice("/",0)) and Sources.safe_path(account.host) \
			and Sources.safe_path(row.local) and uri=="smb://"+account.id+"/"+row.local:
		source = row.duplicate()
		source.path = "//"+account.host+"/"+row.local
		source.validate = _current_share.bind(uri,row)
	return _thumbnails.start(json,source)

const Apart := preload("res://pcvr/fetched_thumbnail.gd")
var _apart := _pictures_apart()

func _pictures_apart() -> Apart:
	var made := Apart.new()
	made.fetch = fetch_photo
	made.fetch_small = func(item: Dictionary,callback: Callable) -> int:
		var a: Dictionary = _saved.get(str(item.uri).get_slice("/",2),{})
		if a.get("kind")!="cloud" or not a.has("mount") or str(item.get("cloud_id","")).is_empty(): return 0
		return _dispatch("thumbnail",a,{"object_id":str(item.cloud_id),"size":int(item.size),"modified":int(item.modified)},callback)
	made.fetch_url = func(url: String,callback: Callable,limit: int) -> int:
		return _dispatch("photo",{"loopback":url},{"uri":url,"limit":limit,"loose":true},callback)
	made.children = func(uri: String,limit: int,callback: Callable) -> int:
		var a := _dlna_server(uri.get_slice("/",2))
		if a.is_empty(): return 0
		return _dlna({"action":"browse","server_id":uri.get_slice("/",2),"object_id":Sources.MediaUri.decode_path(uri.get_slice("/",3)),
			"control_url":a.control_url,"service_type":a.service_type,"documents":[],"limit":limit},callback)
	return made

func local_thumbnail_state(id: int) -> String: return _apart.poll(id) if id>Apart.FIRST else super.local_thumbnail_state(id)
func local_thumbnail_take(id: int) -> PackedByteArray: return _apart.take(id) if id>Apart.FIRST else super.local_thumbnail_take(id)
func local_thumbnail_abandon(id: int) -> void: local_thumbnail_cancel(id)
func local_thumbnail_cancel(id: int) -> void:
	if id>Apart.FIRST: _apart.cancel(id)
	else: super.local_thumbnail_cancel(id)

func _current_share(uri: String, row: Dictionary) -> bool:
	return is_same(_shares.get(uri),row)

const FileOps := preload("res://pcvr/file_operations.gd")
var _write_epoch := 0

func _writable(epoch: int) -> bool:
	_guard.lock()
	var allowed := _editing and epoch == _write_epoch
	_guard.unlock()
	return allowed

func _manage_file(action: String,uri: String,q: Dictionary) -> int:
	var smb := uri.begins_with("smb://")
	if q.get("folder",false):
		var folder: Dictionary = _folders.get(uri,{})
		var owner: Dictionary = _saved.get(uri.get_slice("/",2),{}) if smb else {}
		if action not in ["delete","delete_status","delete_prepare"] or folder.is_empty() or (smb and owner.get("kind")!="smb"): return 0
		return _dispatch("delete_file",owner,{"action":action,"uri":uri,"folder":true,"file":folder.duplicate(),"epoch":_write_epoch,"plan":str(q.get("plan",""))})
	var file: Dictionary = (_shares if smb else _local_files).get(uri,{})
	if action not in ["delete","delete_status","rename_prepare","rename"] or file.is_empty() or file.get("stamp","").is_empty(): return 0
	if q.get("size") != file.size or q.get("modified") != file.modified: return 0
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{}) if smb else {}
	if smb and a.get("kind") != "smb": return 0
	return _dispatch("delete_file",a,{"action":action,"uri":uri,"file":file.duplicate(),"epoch":_write_epoch,
		"new_name":str(q.get("new_name","")),"include_same_name":q.get("include_same_name",false)==true and file.get("kind")=="video","plan":str(q.get("plan",""))})

func _delete_verified(a: Dictionary, q: Dictionary) -> Dictionary:
	var file: Dictionary = q.file
	var client = ClassDB.instantiate("PcvrStorage")
	var path: String = file.local if a.is_empty() else Sources.smb_root(a,file.local)
	if path.is_empty(): return {}
	if q.get("folder",false): return FileOps.folder(client,path,q,_writable.bind(q.epoch)).duplicate()
	var stamp: String = client.file_stamp(path)
	if stamp.is_empty(): return {"state":"uncertain","error":"Delete result needs checking"}
	if q.action == "delete_status": return {"state":"ready","exists":true,"changed":stamp!=file.stamp}
	if not _writable(q.epoch) or stamp != file.stamp: return FileOps.CHANGED.duplicate()
	if q.action.begins_with("rename"): return FileOps.rename(client,path,q,_writable.bind(q.epoch))
	return FileOps.remove(client,path,stamp,not a.is_empty(),_writable.bind(q.epoch)).duplicate()

func account_hidden115_active(id: String) -> bool:
	return _hidden.get(id.trim_prefix("/")) in ["active","locking"]

func _revoke(id: String) -> void:
	for uri in _tickets.keys():
		if _tickets[uri].owner == id: _tickets.erase(uri)
	if _active_private.get("owner") == id: _active_private.clear()
	for job in _pending.keys():
		if not _pending.has(job) or _pending[job].owner != id: continue
		if _pending[job].op == "copy": media_file_copy_cancel(job)
		elif _pending[job].op in ["stream","photo","caption"]: _expire_stream(job)
	_invalidate_targets(id)

func _hidden_action(session: int, form: Dictionary, action: String, payload: String) -> void:
	var account: Dictionary = _saved.get(form.id,{})
	if account.get("provider") != "115_client" or not account.has("mount"): return
	var view: Dictionary = form.view
	var args: Variant = JSON.parse_string(payload) if not payload.is_empty() else {}
	if not args is Dictionary: return
	if _hidden.get(form.id) == "opening": return
	if _write_busy(form.id,action in ["hidden_key","hidden_close"] and _hidden.has(form.id)): return
	var op := action.trim_prefix("hidden_")
	var request := {}
	view.error = ""
	if op == "key" and view.state == "form":
		form.password = ""
		view.password_length = 0
		form.remote = str(args.get("path","/"))
		view.state = "hidden_key"
		if not _hidden.has(form.id): return
		if _hidden[form.id] == "locking":
			view.state = "hidden_lock"
			view.error = "Could not confirm hidden mode. Try again."
			return
		view.state = "hidden115"
		op = "resume"
	elif op == "unlock" and view.state == "hidden_key" and form.password.length() == 6:
		request.key = form.password
		form.password = ""
		view.password_length = 0
		request.id = form.remote
		_hidden[form.id] = "opening"
		_invalidate_targets(form.id)
	elif op == "close" and view.state in ["hidden115","hidden_lock"]:
		view.state = "hidden_lock"
		view.result = {}
		_hidden[form.id] = "locking"
		_revoke(form.id)
	elif view.state == "hidden115" and op in ["parent","prev","next","pick"]:
		request.id = str(args.get("id",""))
	else: return
	view.busy = true
	request.action = op
	_hidden_request(account,session,request)

func _hidden_request(account: Dictionary, session: int, request: Dictionary) -> void:
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"hidden","owner":account.id,"args":{"session":session,"action":request.action,"mount":account.mount}}
	_cloud.send(_serial,"hidden",account,request)

func _hidden_result(id: String, q: Dictionary, result: Dictionary) -> void:
	var account: Dictionary = _saved.get(id,{})
	if account.get("mount") != q.mount: return
	if _hidden.get(id) == "locking" and q.action != "close": return
	var form: Dictionary = _forms.get(q.session,{})
	var view: Dictionary = form.get("view",{})
	if not view.is_empty():
		view.busy = false
		view.revision += 1
	if result.get("closed",false):
		_hidden.erase(id)
		view.state = "hidden_closed"
		view.result = {}
	elif result.get("locking",false) or q.action == "close":
		_hidden[id] = "locking"
		view.state = "hidden_lock"
		view.result = {}
		view.error = "Could not confirm hidden mode. Try again."
	elif q.action == "unlock" and not result.has("page"):
		_hidden.erase(id)
		view.error = "Could not unlock. Check your 115 security key."
	elif form.is_empty():
		if q.action == "unlock":
			_hidden[id] = "locking"
			_hidden_request(account,0,{"action":"close"})
	elif result.has("page"):
		_hidden[id] = "active"
		view.state = "hidden115"
		view.result = result.page
	elif result.has("ticket") and _hidden.get(id) == "active":
		var remote := str(result.public_path)
		var uri := "cloud://hidden115-" + _id() + "/" + str(result.name) if remote.is_empty() else "cloud://" + id + Sources.encoded(remote)
		_tickets.clear()
		_tickets[uri] = {"owner":id,"ticket":result.ticket,"mount":q.mount}
		view.state = "hidden_play"
		view.result = {"uri":uri} if remote.is_empty() else {"uri":uri,"title":result.name}
	else: view.error = "Could not open this item."

const UPLOAD := ["115_open","115_client","baidu","aliyun_open","123_open","onedrive","webdav"]
var _editing := false
var _targets := {}
var _local_files := {}
var _folders := {} # of the page on show
var _moves := {}

func _remember_move(row: Dictionary, file: Dictionary) -> void:
	if file.kind not in ["video","image","audio","archive","scene","book","pdf"] or not row.can_delete: return
	row.move_key = file.stamp
	row.move_scope = row.uri.get_slice("/",2)+"/"+row.id.get_slice("/",0) if row.uri.begins_with("smb://") else row.id.get_base_dir().sha256_text()
	if _moves.size()>=4096: _moves.erase(_moves.keys()[0])
	_moves[row.uri] = file.duplicate()

func media_file_move(raw: String) -> int:
	var request: Variant = JSON.parse_string(raw)
	if not _editing or not request is Dictionary or request.get("operation") not in ["move","trash","restore"]: return 0
	var uri := str(request.get("uri",""))
	var file: Dictionary = _moves.get(uri,{})
	if file.is_empty() or file.size!=request.get("size") or file.modified!=request.get("modified"): return 0
	if request.get("move_key","")!=file.stamp: return 0
	if request.get("title")!=file.local.get_file() or not request.get("destination") is String: return 0
	var a: Dictionary = {}
	if uri.begins_with("smb://"):
		a = _saved.get(uri.get_slice("/",2),{})
		if a.get("kind")!="smb" or _write_busy(a.id): return 0
	return _dispatch("move",a,{"uri":uri,"file":file.duplicate(),"epoch":_write_epoch,"request":request})
var _objects := {}

func _deliver(id: int, result: Dictionary) -> void:
	if result.get("source") in ["local","smb"] and result.get("state")=="ready" and (result.source=="smb" or id==_latest):
		_folders.clear()
		for row in result.get("entries",[]):
			if not row.get("container",false) or not row.has("_stamp"): continue
			if not row._stamp.is_empty(): _folders[row.delete_uri] = {"local":row.id,"stamp":row._stamp}
			row.erase("_stamp")
	if result.get("source") == "local" and result.get("state") == "ready" and id == _latest:
		_local_files.clear()
		for row in result.get("entries",[]):
			if row.get("kind") not in ["video","image","audio","archive","scene","book","pdf"] or row.get("modified",0) <= 0: continue
			if not row.id.begins_with("//") and row.id.substr(1,2) == ":/" and row.id.simplify_path() == row.id and not row.get("_stamp","").is_empty():
				_local_files[row.uri] = {"name":row.title,"local":row.id,"size":row.size,"modified":row.modified,"stamp":row._stamp,"kind":row.kind}
				_remember_move(row,_local_files[row.uri])
			row.erase("_stamp")
	if result.get("source") == "smb" and result.get("state") == "ready":
		_shares.clear()
		for row in result.get("entries",[]):
			if row.get("can_delete",false) and not row.container:
				share_stamps[row.uri] = row._stamp
				_shares[row.uri] = {"local":row.id,"size":row.size,"modified":row.modified,"stamp":row._stamp,"kind":row.kind}
				_remember_move(row,_shares[row.uri])
				row.erase("_stamp")
	super._deliver(id,result)
	_drain_posters()

func _remember_objects(page: Dictionary, q: Dictionary) -> void:
	if q.subtitle: return
	for row in page.get("entries",[]):
		if not row.get("can_delete",false) and not row.get("can_rename",false): continue
		var uri := str(row.get("uri",row.get("delete_uri","")))
		if _objects.size() >= 4096: _objects.erase(_objects.keys()[0])
		_objects[uri] = {"object_id":row.cloud_id,"folder_id":q.folder_id,"folder":row.container,
			"size":int(row.get("size",0)),"modified":row.modified,"remote":str(row.id).trim_prefix("/"+uri.get_slice("/",2)),
			"can_delete":row.can_delete,"can_rename":row.can_rename}

func _invalidate_targets(id: String) -> void:
	for uri in _moves.keys():
		if uri.begins_with("smb://"+id+"/"): _moves.erase(uri)
	for token in _targets.keys():
		if _targets[token].id == id: _targets.erase(token)
	for uri in _objects.keys():
		if uri.get_slice("/",2) == id: _objects.erase(uri)

func media_file_management_enabled(enabled: bool) -> void:
	_guard.lock()
	if _editing!=enabled: _write_epoch += 1
	_editing = enabled
	_guard.unlock()
	if enabled: return
	_targets.clear()
	for id in _pending.keys():
		if _pending[id].op in ["copy","manage"]: _cloud.cancel(id)

func _write_busy(owner: String,allow_copy := false) -> bool:
	for job in _pending.values():
		if allow_copy and job.op=="copy": continue
		if job.owner!=owner: continue
		if job.op in ["manage","copy","share_path","remove","login","hidden","move","delete_file"] or _server_delete(job): return true
	return false

func media_file_copy_cancel(id: int) -> void:
	if _pending.get(id,{}).get("op") == "share_path": _pending[id].args.cancelled = true
	elif _pending.get(id,{}).get("op") == "copy": _cloud.cancel(id)

func media_file_copy(raw: String) -> int:
	if not _editing: return 0
	var q: Variant = JSON.parse_string(raw)
	if not q is Dictionary: return 0
	var action := str(q.get("op",""))
	if action == "targets":
		_targets.clear()
		var entries := []
		for a in _saved.values():
			if a.kind != "smb" and (a.kind != "cloud" or a.provider not in UPLOAD or _hidden.get(a.id,"") in ["opening","locking"]): continue
			var token := _id()
			_targets[token] = {"id":a.id,"folders":{},"unlocked":_hidden.get(a.id) == "active"}
			entries.append({"title":a.name,"target":token,"provider":a.provider})
		return _reply({"state":"ready","source":"file_copy","entries":entries})
	var target := str(q.get("target",""))
	var endpoint: Dictionary = _targets.get(target,{})
	var a: Dictionary = _saved.get(endpoint.get("id"),{})
	if a.is_empty() or _write_busy(a.id) or action not in ["folders","mkdir","copy"]: return 0
	var remote := str(q.get("path","/"))
	var folder := str(q.get("folder",""))
	var selected: Dictionary = endpoint.folders.get(folder,{})
	if remote == "/":
		if not folder.is_empty(): return 0
	elif selected.get("path") != remote: return 0
	var args := {"action":action,"unlocked":endpoint.unlocked,"remote":remote,"folder":selected.get("id",""),"offset":int(q.get("offset",0))}
	if action == "mkdir":
		var name := str(q.get("name",""))
		if not Sources.valid_part(name) or name.begins_with("."): return 0
		args.name = name
	if action == "copy":
		var files: Variant = q.get("files")
		if not files is Array or files.is_empty() or files.size()>1000: return 0
		args.files = []
		for file in files:
			if not file is Dictionary: return 0
			var entry: Dictionary = _local_files.get(file.get("uri"),{})
			if entry.is_empty() or entry.name != file.get("title") or entry.size != file.get("size") or entry.modified != file.get("modified"): return 0
			args.files.append(entry)
	if a.kind=="smb":
		if remote=="/" and not a.host.contains("/") and action!="folders": return 0
		return _dispatch("share_path",a,{"target":target,"action":action,"remote":remote,"name":args.get("name",""),"epoch":_write_epoch,"data":args})
	if a.provider == "webdav": args.merge({"address":a.url,"username":a.username,"password":a.password})
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"copy","owner":a.id,"args":{"action":action,"target":target,"remote":remote,"name":args.get("name","")}}
	_cloud.send(_serial,"copy",a,args)
	return _serial

## Subtitles go to the folder of a drive's film, never over a file that is there. Gives why not, or nothing: then
## [then] gets "copied", "exists", "moved", "folder", "large", "check" or "failed".
func save_beside(uri: String,name: String,data: PackedByteArray,then: Callable) -> String:
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	var prefix := "cloud://"+str(a.get("id",""))+"/"
	if not _editing: return "export_disabled"
	if a.get("kind")!="cloud" or not uri.begins_with(prefix): return "export_source"
	if a.provider not in UPLOAD or _hidden.has(a.id): return "export_drive"
	if _write_busy(a.id) or data.is_empty() or data.size()>5*1024*1024: return "export_failed"
	var args := {"action":"beside","unlocked":false,"remote":"/"+Sources.MediaUri.decode_path(uri.trim_prefix(prefix)),"name":name,
		"size":int(_cloud.known(uri).get("size",0)),"text":Marshalls.raw_to_base64(data)}
	if a.provider=="webdav": args.merge({"address":a.url,"username":a.username,"password":a.password})
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"copy","owner":a.id,"args":{"action":"beside","then":then}}
	_cloud.send(_serial,"copy",a,args)
	return ""

func _copy_folder(q: Dictionary, item: Dictionary) -> Dictionary:
	var token := _id()
	var path := str(q.remote).trim_suffix("/") + "/" + str(item.name)
	_targets[q.target].folders[token] = {"path":path,"id":item.id}
	return {"title":item.name,"path":path,"folder":token,"hidden":item.get("hidden",false)}

func _copy_result(id: int,q: Dictionary,r: Dictionary) -> void:
	if q.action=="beside":
		_pending.erase(id)
		if q.then.is_valid(): q.then.call(str(r.get("result","failed")))
		return
	var reply := {"source":"file_copy","state":"error","done":int(r.get("done",0))}
	if r.has("progress"):
		reply.state = "copying"
		reply.percent = int(r.progress)
	elif q.action == "folders" and _targets.has(q.target) and r.has("items"):
		reply.merge({"entries":[],"next":int(r.next),"can_copy":r.get("can_copy",true)})
		reply.state = "ready"
		for item in r.items:
			if not str(item.id).is_empty(): reply.entries.append(_copy_folder(q,item))
	elif q.action == "mkdir" and _targets.has(q.target) and r.get("result") == "created":
		reply.state = "ready"
		reply.entry = _copy_folder(q,{"name":q.name,"id":r.folder})
	elif q.action == "copy" and r.get("result") == "copied":
		reply.state = "ready"
		reply.percent = 100
	else:
		reply.error = {"exists":"A file with that name already exists","changed":"File changed; refresh the folder",
			"folder":"Could not open destination","check":"Copy result uncertain. Check destination"}.get(r.get("result",""),"Copy failed")
	if not r.has("progress"): _pending.erase(id)
	_deliver(id,reply)

func media_file_delete_prepare(raw: String) -> int: return _manage("delete_prepare",raw)
func media_file_delete_status(raw: String) -> int: return _manage("delete_status",raw)
func media_file_delete(raw: String) -> int: return _manage("delete",raw)
func media_file_rename_prepare(raw: String) -> int: return _manage("rename_prepare",raw)
func media_file_rename(raw: String) -> int: return _manage("rename",raw)

func _manage(action: String, raw: String) -> int:
	var q: Variant = JSON.parse_string(raw)
	if not q is Dictionary or not _editing: return 0
	var uri := str(q.get("uri",""))
	if uri.begins_with("file://") or uri.begins_with("smb://"): return _manage_file(action,uri,q)
	var a: Dictionary = _saved.get(uri.get_slice("/",2),{})
	var row: Dictionary = _objects.get(uri,{})
	if row.is_empty() or a.get("provider") not in ["115_client","115_open"] or _write_busy(a.id): return 0
	var rename := action.begins_with("rename")
	if not row["can_rename" if rename else "can_delete"]: return 0
	if q.get("cloud_id") != row.object_id or q.get("folder",false) != row.folder: return 0
	if not row.folder and (q.get("size") != row.size or q.get("modified") != row.modified): return 0
	var args := row.merged({"action":action,"plan":str(q.get("plan","")),"new_name":str(q.get("new_name","")),"include_same_name":q.get("include_same_name",false)==true})
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"manage","owner":a.id,"args":{"uri":uri,"action":action}}
	_cloud.send(_serial,"manage",a,args)
	return _serial

# The shared file list updates rows in place after a rename. Follow only
# previously listed objects that are still bound to the same identities.
func media_local_library_gone(uri: String) -> bool: return _index.gone(uri)

func _follow_rename(uri: String, result: Dictionary) -> void:
	var records := _shares if uri.begins_with("smb://") else _local_files
	var stamps: Array = result.get("_stamps",[])
	result.erase("_stamps")
	for i in result.moves.size():
		var move: Dictionary = result.moves[i]
		var old: Dictionary = records.get(move.old_uri,{})
		if i >= stamps.size() or old.is_empty() or old.stamp != stamps[i]: continue
		records.erase(move.old_uri)
		if records.has(move.new_uri): continue
		var entry := old.duplicate()
		entry.local = str(old.local).get_base_dir().path_join(move.to)
		if entry.has("name"): entry.name = move.to
		records[move.new_uri] = entry

func _mutation_result(id: int,q: Dictionary,r: Dictionary) -> void:
	_pending.erase(id)
	r.uri = q.uri
	if not r.has("state"): r.state = "uncertain" if q.action == "delete" else "error"
	if r.get("deleted",false) or r.get("renamed",false): _objects.erase(q.uri)
	for move in r.get("moves",[]):
		if move.has("new_uri"): continue
		move.old_uri = str(q.uri).get_base_dir() + "/" + str(move.from).uri_encode()
		move.new_uri = str(q.uri).get_base_dir() + "/" + str(move.to).uri_encode()
	if r.get("renamed",false): r.new_uri = r.moves[0].new_uri
	_deliver(id,r)

var _readable := true
var _recovered := false
var _index := preload("res://pcvr/local_index.gd").new()
var _shelf := preload("res://pcvr/local_shelf.gd").new()
## Why the stream that is reported right now did not open.
var open_facts := {}
var _idle_services := []

func _server_call(a: Dictionary,q: Dictionary,kind := "server") -> Dictionary:
	_guard.lock()
	var session: RefCounted = Host.new() if _idle_services.is_empty() else _idle_services.pop_back()
	_guard.unlock()
	var reply := {}
	match kind:
		"login": reply = Sources.login(a,session)
		"media": reply = Sources.media(a,q,session)
		"stream": reply = Sources.resolve(a,q.uri,session,q._why)
		_: reply = Sources.server(a,q,session)
	_guard.lock()
	var keep := _latest>=0 and _idle_services.size()<3
	if keep: _idle_services.append(session)
	_guard.unlock()
	if not keep: session.close()
	return reply

func media_local_browse(path: String) -> int:
	if path=="library://all":
		_serial += 1
		var id := _serial
		_guard.lock()
		_latest = id
		_guard.unlock()
		_index.when_ready(func(): _index.list_all(func(text: String,known: Dictionary):
			if _closing or _obsolete(id): return
			_local_files = known
			media_list.emit(id,text if not text.is_empty() else JSON.stringify({"source":"local","state":"error","path":path,"error":"Folder unavailable"}))))
		return id
	return super.media_local_browse(path)

var _forms := {}
var _pending := {}
const MAX_WORKERS := 10
const MAX_POSTER_WORKERS := 6
const MAX_MOVING_WORKERS := 3 # An animated cover is large, and goes on loading after its page is left.
var _moving := {}
const LOCAL := {"id":"local","kind":"local"}
var _poster_queue: Array[int] = []

func _ready() -> void:
	_load_policy()
	_cloud.response.connect(_cloud_response)
	_cloud.disconnected.connect(_cloud_lost)
	_incoming.sweep()
	preload("res://pcvr/reader.gd").clear_copies()
	_incoming.finished.connect(_incoming_done)
	pictures.finished.connect(_picture_done)
	_index.setup(self)
	_shelf.setup(self)
	var base := catalog
	var store = ClassDB.instantiate("PcvrStorage")
	# Never replace another Windows profile's sealed account list. Try existing
	# slots before assigning this profile a fresh one, and keep all originals.
	var available := ""
	for slot in 64:
		catalog = base if slot==0 else base.get_basename()+"-"+str(slot)+".dat"
		if not FileAccess.file_exists(catalog):
			if available.is_empty(): available = catalog
			continue
		_readable = false
		var data := FileAccess.get_file_as_bytes(catalog)
		var clear: PackedByteArray = store.protect(data,false)
		var accounts: Variant = JSON.parse_string(clear.get_string_from_utf8()) if not clear.is_empty() else null
		clear.fill(0)
		if not accounts is Dictionary:
			_recovered = true
			continue
		_saved = accounts
		_readable = true
		for account in _saved.values():
			if account.provider != "115_client" or not account.has("mount"): continue
			var filename := "pcvr-relock-" + str(account.mount).trim_prefix("/") + ".pending"
			if FileAccess.file_exists(preload("res://pcvr/portable.gd").data_dir(_cloud.program).path_join(filename)):
				_hidden[account.id] = "locking"
				_hidden_request(account,0,{"action":"close"})
		return
	_readable = not available.is_empty()
	if _readable: catalog = available

func _store(id: String, value: Dictionary) -> bool:
	if not _write_record(id,value): return false
	Sources.forget_home(id)
	for key in _documents.keys():
		if str(_documents[key].uri).get_slice("/",2)==id: _documents[key].expired = true
	_pdfs.expire(id)
	if is_instance_valid(_reader): _reader.expire(id)
	if _volume.owner==id: _volume.release()
	_epochs[id] = _epochs.get(id,0) + 1
	for uri in _shares.keys():
		if uri.get_slice("/",2)==id: _shares.erase(uri)
	for uri in share_stamps.keys():
		if uri.get_slice("/",2)==id: share_stamps.erase(uri)
	_invalidate_targets(id)
	_hidden.erase(id)
	_reports = _reports.filter(func(row): return row.server_id!=id)
	for job_id in _pending.keys():
		if not _pending.has(job_id) or _pending[job_id].owner != id: continue
		if _pending[job_id].op in ["stream","photo","caption","document","folder"]: _expire_stream(job_id)
		elif _pending[job_id].op not in ["login","report","turn","give_back"]: _pending.erase(job_id)
	return true

## What is learnt about a server that stays the same one. Nothing opened or listed from it is let go.
func _write_record(id: String, value: Dictionary) -> bool:
	if not _readable or id.is_empty(): return false
	var copy := _saved.duplicate(true)
	if value.is_empty(): copy.erase(id)
	else: copy[id] = value
	var bytes := JSON.stringify(copy).to_utf8_buffer()
	var store = ClassDB.instantiate("PcvrStorage")
	var sealed: PackedByteArray = store.protect(bytes,true)
	bytes.fill(0)
	if sealed.is_empty(): return false
	var file := FileAccess.open(catalog + ".new",FileAccess.WRITE)
	if not file or not file.store_buffer(sealed): return false
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	if not ok or DirAccess.rename_absolute(ProjectSettings.globalize_path(catalog + ".new"),ProjectSettings.globalize_path(catalog)) != OK:
		return false
	_saved = copy
	return true

func _public(kind: String) -> Array:
	var rows := []
	for a in _saved.values():
		if a.kind != kind: continue
		var row := {"id":a.id,"name":a.name,"provider":a.provider}
		if kind == "smb": row.merge({"host":a.host,"user":a.user,"has_password":not a.password.is_empty()})
		elif kind == "cloud": row.merge({"title":a.name,"container":true,"can_delete":false,"can_rename":false,"sort_orders":Cloud.orders(a.provider),"search_scopes":Cloud.scopes(a.provider)})
		else: row.capabilities = a.get("capabilities",Sources.CAP)
		rows.append(row)
	return rows

func account_list(kind: String) -> String:
	return JSON.stringify(_public(kind))

func _id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()

const SERVER_PORTS := {"emby":"8096","jellyfin":"8096","fnos":"8005","plex":"32400","komga":"25600","stash":"","xbvr":""}

func account_open(kind: String, provider: String, id: String, defaults: String) -> int:
	if kind=="discover":
		_serial += 1
		var session := _serial
		_forms[session] = {"id":"","provider":"","kind":kind,"view":{"state":"discover","busy":true,"revision":1}}
		_dispatch("form",{"provider":""},{"session":session,"action":"discover","form":true,"local":true})
		return session
	if not ((kind == "cloud" and (provider == "webdav" or provider in Cloud.PROVIDERS)) or (kind == "server" and provider in SERVER_PORTS)): return 0
	var old: Dictionary = _saved.get(id,{})
	if not id.is_empty() and old.get("provider") != provider: return 0
	var fields := {"host":"","base":"","username":"","port":SERVER_PORTS.get(provider,""),"name":"","client":""}
	if provider in Cloud.PROVIDERS: fields.name = Cloud.PROVIDERS[provider]
	var values: Variant = JSON.parse_string(defaults) if old.is_empty() else old
	if values is Dictionary:
		for key in fields:
			if values.has(key): fields[key] = str(values[key])
	_serial += 1
	_forms[_serial] = {"kind":kind,"provider":provider,"id":_id() if id.is_empty() else id,"password":"",
		"view":{"revision":1,"state":"form","fields":fields,"password_length":0,"busy":false,"has_password":not old.is_empty(),"editing_account":not old.is_empty(),
		"https":old.get("https",false),"port_default":"443" if old.get("https",false) else "80","error":""}}
	var session := _serial
	_forms[session].port_auto = old.is_empty()
	if _recovered and _saved.is_empty():
		_forms[session].view.error = "Saved accounts belong to another Windows profile. Sign in again."
	if kind=="server" and not str(fields.base).is_empty():
		account_input(session,"host","replace",fields.base)
	return session

func account_web_frame(session: int) -> PackedByteArray:
	var form: Dictionary = _forms.get(session,{})
	var bytes: PackedByteArray = form.get("frame",PackedByteArray())
	form.erase("frame")
	return bytes

func account_web_action(session: int, action: String, x: float, y: float, value: String) -> void:
	var form: Dictionary = _forms.get(session,{})
	if form.get("view",{}).get("state")!="web" or not form.has("job") or form.view.busy: return
	if action=="paste": value = DisplayServer.clipboard_get()
	if action=="move":
		form.motion = {"action":action,"x":x,"y":y}
		return
	form.erase("motion")
	_cloud.web_input(form.job,{"action":action,"x":x,"y":y,"text":value.left(2048)})

# Reuse the browser's Kotlin policy parser. No credential or signed URL
# crosses this service boundary. Cancel an obsolete form before launching it.
func _start_grant(id: int, session: int, credentials: Dictionary, sms: bool) -> void:
	var policy := Host.active_policy
	var route := {"server":"","bypass":""}
	if not policy.is_empty():
		var proxy := Host.new()
		var job := {"op":"web","event":"init","policy":policy,"saved":""}
		if policy=="invalid" or not proxy.begin(job):
			_cloud_response(id,{"error":"Proxy unavailable"})
			return
		var result: Variant = proxy.poll()
		while result==null:
			await get_tree().process_frame
			if _closing or not _pending.has(id) or _forms.get(session,{}).get("job")!=id:
				_pending.erase(id)
				proxy.close()
				return
			result = proxy.poll()
		proxy.close()
		if not result.has("server") or not result.has("bypass") or policy!=Host.active_policy:
			_cloud_response(id,{"error":"Proxy unavailable"})
			return
		route.server = result.server
		route.bypass = result.bypass
	_cloud.send(id,"login",credentials,{"sms":sms,"server":route.server,"bypass":route.bypass})

func account_cancel(session: int) -> void:
	if not _forms.erase(session): return
	for job in _pending.keys():
		if _pending[job].args.get("session") == session and _pending[job].args.get("action") != "close": _cloud.cancel(job)

func account_snapshot(session: int) -> String:
	var form: Dictionary = _forms.get(session,{})
	if form.has("job") and form.view.state=="web" and Time.get_ticks_msec()-form.last_web_ms>30000:
		# Abort this attempt only. A late mount must be discarded even if this
		# same account form has already issued a second login.
		if _pending.has(form.job):
			_pending[form.job].args.session = -1
			_pending[form.job].owner = ""
		_cloud.cancel(form.job)
		for field in ["job","frame","motion","last_web_ms"]: form.erase(field)
		form.view.erase("web")
		form.view.merge({"state":"form","busy":false,"error":"Cloud connection failed"},true)
		form.view.revision += 1
	return JSON.stringify(_forms.get(session,{}).get("view",{}))

func account_input_draft(session: int, key: String) -> String:
	var form: Dictionary = _forms.get(session,{})
	return form.get("password","") if key == "password" and form.get("view",{}).get("state") == "form" else ""

# Same policy as AccountManager.setHttps. Never overwrite an edited port.
func _form_scheme(form: Dictionary, https: bool) -> void:
	var view: Dictionary = form.view
	if view.https==https: return
	view.https = https
	view.port_default = "443" if https else "80"
	if not form.port_auto: return
	var usual := str(SERVER_PORTS.get(form.provider,""))
	if https and view.fields.port==usual: view.fields.port = ""
	elif not https and view.fields.port.is_empty(): view.fields.port = usual

func account_input(session: int, key: String, action: String, text: String) -> void:
	if key not in FIELDS or not _forms.has(session): return
	var form: Dictionary = _forms[session]
	var view: Dictionary = form.view
	if view.busy: return
	if view.state == "hidden_key":
		if key != "password": return
		if action == "append" and text.length()==1 and "0123456789".contains(text) and form.password.length()<6: form.password += text
		elif action == "backspace": form.password = str(form.password).left(maxi(0,form.password.length()-1))
		elif action == "clear": form.password = ""
		view.password_length = form.password.length()
		view.error = ""
		view.revision += 1
		return
	if view.state != "form": return
	var value := str(form.password if key == "password" else view.fields[key])
	match action:
		"append": value += text
		"paste": value += DisplayServer.clipboard_get()
		"backspace": value = value.left(maxi(0,value.length()-1))
		"replace": value = text
		"clear": value = ""
		_: return
	if key=="port": form.port_auto = false
	value = value.replace("\n","").replace("\r","").left(2048)
	if key == "host":
		var explicit := value.to_lower().begins_with("http://") or value.to_lower().begins_with("https://")
		if explicit:
			_form_scheme(form,value.to_lower().begins_with("https://"))
			value = value.substr(value.find("://")+3)
		# Keep an inline port intact during typing. The shared Kotlin address
		# parser gives it precedence, including for a pasted URL with a path.
	if key == "password":
		form.password = value
		view.password_length = value.length()
	else: view.fields[key] = value
	view.error = ""
	view.revision += 1

func account_action(session: int, action: String, extra: String) -> void:
	if not _forms.has(session): return
	var form: Dictionary = _forms[session]
	var view: Dictionary = form.view
	if view.busy: return
	view.revision += 1
	if action.begins_with("hidden_"):
		_hidden_action(session,form,action,extra)
		return
	if action in ["plex_authorize","plex_confirm","plex_select"] and form.provider=="plex":
		var data: Variant = JSON.parse_string(extra)
		if not data is Dictionary: return
		var account: Dictionary = view.fields.merged({"id":form.id,"https":view.https,"kind":"server","provider":"plex"})
		view.busy = true
		_dispatch("form",account,{"action":action,"form":true,"session":session,"private":form.get("private",{}),"server_id":data.get("server_id","")})
		return
	if view.state != "form" or _write_busy(form.id): return
	if _hidden.has(form.id):
		view.error = "Hide private files"
		return
	if action == "scheme":
		var data: Variant = JSON.parse_string(extra)
		if not data is Dictionary: return
		_form_scheme(form,bool(data.get("https",false)))
	elif action == "rename" and _saved.has(form.id):
		var renamed: Dictionary = _saved[form.id].duplicate()
		renamed.name = str(view.fields.name).strip_edges()
		if renamed.name.is_empty() or not _store(form.id,renamed): view.error = "Account settings unavailable"
		else: view.state = "done"
	elif form.provider in Cloud.PROVIDERS:
		if (form.provider == "thunder" and action != "password") or (form.provider != "thunder" and action not in ["web","web_sms"]): return
		if not _readable:
			view.error = "Account settings unavailable"
			return
		var label := str(view.fields.name).strip_edges()
		var account := {"id":form.id,"kind":"cloud","provider":form.provider,
			"name":Cloud.PROVIDERS[form.provider] if label.is_empty() else label}
		view.busy = true
		view.error = ""
		_serial += 1
		_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"login","owner":form.id,"args":{"session":session},"account":account}
		var credentials := account.merged({"username":view.fields.username,"password":form.password})
		form.job = _serial
		if action in ["web","web_sms"]:
			view.state = "web"
			view.web = {}
			form.last_web_ms = Time.get_ticks_msec()
		_start_grant(_serial,session,credentials,action=="web_sms")
		form.password = ""
		view.password_length = 0
	elif action in ["save_server","save_webdav"]:
		var value: Dictionary = view.fields.duplicate()
		value.merge({"https":view.https, "kind":form.kind,"provider":form.provider,"id":form.id,"password":form.password})
		var old: Dictionary = _saved.get(form.id,{})
		if not old.is_empty() and form.password.is_empty() and old.username == value.username:
			if old.has("password") and old.provider=="webdav" and old.url==Sources.endpoint(value):
				value.password = old.password
			elif old.has("token") and old.provider==form.provider:
				value.previous = {"token":old.token,"uid":old.uid,"url":old.url,
					"provider":old.provider,"username":old.username,"id":old.id}
		view.busy = true
		if form.kind=="server":
			view.error = ""
			view.error_detail = ""
			_dispatch("form",value,{"session":session,"action":"login","form":true})
		else: _dispatch("login",value,{"session":session})

func _discard(account: Dictionary) -> void:
	if not account.has("mount"): return
	_serial += 1
	_cloud.send(_serial,"remove",account,{})

func _cloud_response(id: int, result: Dictionary) -> void:
	if _asks.has(id):
		_asks[id].result = result
		_asks[id].done.post()
		_asks.erase(id)
		return
	if _closing or not _pending.has(id): return
	var job: Dictionary = _pending[id]
	var q: Dictionary = job.args
	if job.op in ["dlna","manage","copy","login","remove","search"] and not result.get("web",false):
		_trace_source(job,result)
	match job.op:
		"folder":
			if str(result.get("url","")).is_empty(): _finish(id,result)
			else:
				q.door = result.url
				_dispatch("folder",_saved.get(job.owner,{}),q,job.callback,id)
		"dlna": _dlna_result(id,q,result)
		"hidden":
			_pending.erase(id)
			_hidden_result(job.owner,q,result)
		"copy": _copy_result(id,q,result)
		"manage": _mutation_result(id,q,result)
		"login":
			if result.get("web",false):
				if not _forms.has(q.session): return
				var form: Dictionary = _forms[q.session]
				if form.get("job")!=id: return
				if form.has("motion"):
					_cloud.web_input(id,form.motion)
					form.erase("motion")
				if form.view.state!="web" or form.view.busy: form.view.revision += 1
				form.last_web_ms = Time.get_ticks_msec()
				form.view.state = "web"
				form.view.busy = false
				form.view.web = {"editing":result.get("editing",false),"height":result.get("height",720),
					"scroll_range":result.get("scroll_range",720),"scroll_y":result.get("scroll_y",0)}
				form.frame = Marshalls.base64_to_raw(result.frame)
				return
			_pending.erase(id)
			var account: Dictionary = job.account
			if result.has("mount"):
				account.mount = result.mount
				account.core_id = int(result.core_id)
			if not _forms.has(q.session):
				_discard(account)
				return
			var view: Dictionary = _forms[q.session].view
			view.busy = false
			view.revision += 1
			_forms[q.session].erase("job")
			_forms[q.session].erase("frame")
			_forms[q.session].erase("last_web_ms")
			_forms[q.session].erase("motion")
			view.state = "form"
			view.erase("web")
			var previous: Dictionary = _saved.get(account.id,{})
			if not account.has("mount"): view.error = str(result.get("error","Connection failed"))
			elif not _store(account.id,account):
				_discard(account)
				view.error = "Account settings unavailable"
			else:
				_discard(previous)
				view.state = "done"
		"remove":
			_pending.erase(id)
			if result.get("ok",false) and _store(job.owner,{}):
				_deliver(id,{"state":"ready","accounts":_public("cloud")})
			else: _deliver(id,Sources.ERROR)
		"search":
			_pending.erase(id)
			_deliver(id,Cloud.search_page(q,result))
		"cloud":
			var page := _cloud.page(q,result) if result.has("items") else {"state":"error","error":"Cloud connection failed"}
			page.search_scopes = Cloud.scopes(_saved[job.owner].provider)
			_remember_objects(page,q)
			_finish(id,page)
		"beside":
			_cloud.found(q.uri,result)
			_finish(id,_drive_sidecars(q.uri))
		"thumbnail": _finish(id,result)
		"stream","caption","photo":
			var url := str(result.get("url",""))
			var valid := (url.begins_with("http://") or url.begins_with("https://")) if q.get("dlna",false) else url.begins_with("http://127.0.0.1:")
			if not valid or (_workers.size() >= MAX_WORKERS+(4 if job.op=="photo" else 0) and job.op!="stream"):
				_finish(id,{"failure":{"kind":"source","reason":str(result.get("reason",""))}} if job.op=="stream" else {})
				return
			if q.has("ticket"): _active_private = {"uri":q.uri,"url":url,"owner":job.owner}
			if q.get("dlna",false) and job.op=="stream": q.captions = result.get("captions",[])
			var worker := Thread.new()
			_workers[id] = worker
			if worker.start(_work.bind(id,job.op,{"loopback":url},q)) != OK:
				_workers.erase(id)
				_finish(id,{})

func _reply(result: Dictionary) -> int:
	_serial += 1
	_deliver.call_deferred(_serial,result)
	return _serial

# Source names and phases are fixed, never supplied by a server. These
# events survive the numeric-only support export without including a URI,
# search term, media title, server error text or account identifier.
const LOG_OPERATIONS := ["form","login","smb_connect","smb","cloud","dlna","server","stream","photo","caption","document","remove","manage","copy","search","dav_search"]
const LOG_PHASES := ["request","discover","browse","list","search","login","connect","stream","save","delete","rename","upload","latest","details","playback","computers"]
static func _trace_source(job: Dictionary,result: Dictionary,timeout := false) -> void:
	var args: Dictionary = job.get("args",{})
	if args.has("ticket") or args.get("private_replay",false): return
	var op := str(job.get("op",""))
	var action := str(args.get("action",""))
	if op not in LOG_OPERATIONS or action=="cover": return
	if action not in LOG_PHASES: action = "request"
	var now := Time.get_ticks_msec()
	var status := int(result.get("http_status",0))
	var reason := 0
	if timeout: reason = 1
	elif result.is_empty(): reason = 2
	elif status in [401,403] or result.get("auth_required",false): reason = 3
	elif status>=400: reason = 4
	elif result.get("state","") in ["error","uncertain"] or not str(result.get("error","")).is_empty() or result.get("ok",true)==false: reason = 5
	var details := {"ok":reason==0,"error_code":reason,"status":status,
		"elapsed_ms":maxi(0,now-int(job.get("begin_ms",now))),
		"latest_rows":result.latest.size() if result.get("latest") is Array else 0}
	preload("res://scripts/diagnostic_log.gd").record("pcvr_source_"+op+"_"+action,details)

func _dispatch(op: String, account: Dictionary, query: Dictionary, callback := Callable(), ticket := 0) -> int:
	if ticket==0: _serial += 1
	var id := ticket if ticket>0 else _serial
	var worker := Thread.new()
	_pending[id] = {"begin_ms":Time.get_ticks_msec(),"op":op,"args":query,"callback":callback,"owner":account.get("id","")}
	if op=="stream" and query.get("stream"): preload("res://pcvr/surround.gd").mark(query.stream)
	if op=="folder" and ticket==0: get_tree().create_timer(DISC_MS/1000.0).timeout.connect(_expire_stream.bind(id))
	if op in ["photo","caption","document","thumbnail"]: get_tree().create_timer(60.0 if op=="photo" else 9.0 if op=="thumbnail" else 35.0 if op=="document" else 120.0 if query.get("ext") in ["sup","sub"] else 25.0).timeout.connect(_expire_stream.bind(id))
	if op in ["stream","photo"] and account.get("kind")=="dlna":
		query.dlna = true
		get_tree().create_timer(25.0).timeout.connect(_expire_stream.bind(id))
		_cloud.send(id,"dlna",account,{"action":"stream","control_url":account.control_url,"service_type":account.service_type,
			"object_id":Sources.MediaUri.decode_path(str(query.uri).get_slice("/",3)),"parent_id":_dlna_parents.get(str(query.uri),""),"documents":_documents_named()})
		return id
	if query.has("loopback"): account = {"loopback":query.loopback}
	if account.has("mount") and (op in ["cloud","stream","remove","caption","photo","beside","thumbnail"] or op=="folder" and not query.has("door")):
		if op == "stream": get_tree().create_timer(25.0).timeout.connect(_expire_stream.bind(id))
		_cloud.send(id,"list" if op == "cloud" else op,account,query)
		return id
	if op=="server" and query.get("action") in ["cover","cover_animation"] and not _poster_room(query):
		# Keep only request IDs. Cancellations discard their arguments, and
		# the account is looked up again when a worker becomes available.
		_poster_queue.append(id)
		return id
	# A picture that was asked for does not give way to covers and lists.
	if _workers.size() >= MAX_WORKERS+(4 if op=="photo" else 0) and op not in ["stream","turn","folder"]:
		_finish.call_deferred(id,{})
		return id
	if op == "stream": get_tree().create_timer(25.0).timeout.connect(_expire_stream.bind(id))
	_workers[id] = worker
	if op in ["smb","stream","photo","caption","share_path"] and Sources.follows(account):
		query._others = _saved.values().filter(func(s): return s.get("kind")=="smb" and s.id!=account.id and s.get("was","")!=str(account.host).get_slice("/",0)).map(func(s): return str(s.host).get_slice("/",0))
	if query.get("action")=="cover_animation": _moving[id] = true
	var told := account.duplicate(true)
	if account.get("provider")=="stash": told.loans = _loans.values().filter(func(loan): return loan.server==account.id)
	if worker.start(_work.bind(id,op,told,query)) != OK:
		_workers.erase(id)
		_finish.call_deferred(id,{})
	return id

func _expire_stream(id: int) -> void:
	if _closing or not _pending.has(id): return
	var callback: Callable = _pending[id].callback
	var direct: bool = _pending[id].op=="stream"
	var document: bool = _pending[id].op=="document"
	_trace_source(_pending[id],{},true)
	_stop_laying_out(id)
	_pending.erase(id)
	_cloud.cancel(id)
	open_facts = {"kind":"timeout"} if direct else {}
	if callback.is_valid(): callback.call(null if direct else {})
	elif document: _book_ready(id,{})

func _work(id: int, op: String, a: Dictionary, q: Dictionary) -> void:
	var result := {}
	if q.has("_others"): Sources.settle(a,q._others)
	match op:
		"smb_name": result = preload("res://pcvr/services.gd").new().send({"op":"smb_name","host":Sources.home_of(a)})
		"move": result = preload("res://pcvr/move_store.gd").new().run(a,q,_writable.bind(q.epoch))
		"folder":
			var ask := {"op":"disc_image","dvd":q.dvd}
			if q.has("door"): ask.door = q.door
			else:
				var folder := "/"+Sources.MediaUri.decode_path(str(q.uri).trim_prefix("cloud://"))
				if q.dvd: folder = folder.get_base_dir()
				ask.tree = Sources.dav_disc(a,folder,q.dvd,q.service)
				ask.base = str(a.url)+"/"+Sources.encoded(folder.trim_prefix("/"+str(a.id)).trim_prefix("/"))
				ask.headers = Sources.headers(a)
			if q.has("door") or not ask.tree.is_empty():
				q.service.patience = DISC_MS
				result = q.service.send(ask)
		"delete_file": result = _delete_verified(a,q).duplicate()
		"caption": result = _caption_data(a,q)
		"beside": result = _find_beside(a,q.uri)
		"document":
			result = _server_call(a,q)
			if q.has("page"): result = {"bytes":Marshalls.base64_to_raw(result.get("page_data",""))}
		"photo":
			if q.get("location",false):
				result.source = {"url":a.loopback} if a.has("loopback") else _server_call(a,q,"stream") if a.get("kind")=="server" else Sources.resolve(a,q.uri)
				# Asking for the way there can take a while the first time.
				if q.get("route",false) and result.source.has("url") and not str(q.uri).begins_with("cloud://"):
					result.source = result.source.merged({"proxy":Host.route(result.source.url)},true)
			elif q.get("kept",false): result = originals.take(q.uri)
			else:
				if not q.has("loose"): q._unsure = originals.unsure(q.uri) if originals.holds(q.uri,q.get("limit",MAX_PICTURE)) else 0
				result.bytes = _read_remote(a,q,q.get("limit",MAX_PICTURE))
				result.name = q._name
				if q.get("_large",false): result.error = "PHOTO_TOO_LARGE"
		"login": result = _server_call(a,q,"login")
		"form","turn","give_back": result = _server_call(a,q,"media")
		"smb_connect": result = Sources.smb(a,"",false)
		"share_path":
			if q.remote=="/" and not a.host.contains("/"):
				var list := Sources.smb(a,"",false)
				if list.has("entries"):
					result = {"items":[],"next":-1,"can_copy":false}
					for row in list.entries: result.items.append({"name":row.title,"id":row.title})
			else: result.address = Sources.smb_root(a,str(q.remote).trim_prefix("/"))
		"report":
			var suffix: String = {"start":"","progress":"/Progress","stop":"/Stopped"}[q.event]
			result = _server_call(a,{"action":"report","suffix":suffix,"body":q.body},"media")
		"smb": result = _tidy(Sources.smb(a,q.path,q.subtitle))
		"dav_search":
			var page := _tidy(Sources.dav(a,q.path,q.kind=="subtitle"))
			if page.has("entries"): result.found = Cloud.dav_matches(page.entries,q.query.strip_edges(),q.kind)
		"cloud": result = Cloud.dav_page(q,_tidy(Sources.dav(a,q.path,q.subtitle)))
		"server":
			if a.get("kind")=="local": result = _shelf.answer(q)
			elif q.action!="delete_file" or _writable(q.get("_epoch",-1)): result = _server_call(a,q)
		"stream":
			q._why = {}
			var begun := Time.get_ticks_msec()
			var resolved := {"file":a.path} if a.has("path") else {"url":a.loopback,"headers":a.get("web_headers","")} if a.has("loopback") else (_server_call(a,q,"stream") if a.get("kind")=="server" else Sources.resolve(a,q.uri,null,q._why))
			if resolved.has("loan"): result.loan = resolved.loan.merged({"server":a.id})
			var direct := Sources.direct_media(resolved) if a.get("kind")=="server" else ""
			# Retry the same selected source through its media server on open failure.
			# The external reader receives neither server credentials nor its proxy.
			var opened := false
			var source := {"file":resolved.get("file",""),"url":resolved.get("url",""),"headers":resolved.get("headers",""),
				"proxy":"" if not q.get("outside",false) and (a.get("kind","") in ["cloud","smb"] or str(q.uri).begins_with("cloud://")) else Host.route(resolved.get("url",""))}
			var name := _film_name(a,q,resolved)
			var beside := _beside.bind(a,q,source,name)
			var names := _names_beside.bind(a,q,source)
			if q.has("sound") and not resolved.is_empty():
				var there := _sound(a,q,source,name,resolved)
				if there.is_empty(): resolved = {}
				else: q.stream.set_meta("pcvr_sound",{"id":q.sound.id,"path":there.get("file",""),"url":there.get("url",""),
					"headers":there.get("headers",""),"proxy":there.get("proxy","")})
				if there.is_empty(): direct = ""
			if not direct.is_empty(): opened = Recording.open(q.stream,{"url":direct,"proxy":Host.route(direct)},name,q.audio,q.gpu,beside,names)
			if not opened and not resolved.is_empty(): opened = Recording.open(q.stream,source,name,q.audio,q.gpu,beside,names)
			# A media server still busy with the reader before this one, or making room for it. The headset asks once more too.
			if not opened and a.has("loopback") and (q.get("dlna",false) or str(q.uri).begins_with("pcvr-cast://")) \
				and int(Recording.failure(q.stream).get("status",0)) in [409,503]:
				OS.delay_msec(2000)
				opened = Recording.open(q.stream,source,name,q.audio,q.gpu,beside,names)
			# One that told the film's size and closed without sending any of it: again after one second, and after two more.
			for pause in [1000,2000]:
				if opened or OpenFailure.source_of(q.uri) not in ["dlna","server"] or not Recording.failure(q.stream).get("cut",false): break
				OS.delay_msec(pause)
				opened = Recording.open(q.stream,source,name,q.audio,q.gpu,beside,names)
			if opened:
				result.sounds = resolved.get("sounds",[]).map(func(s): return str(s.title))
				result.captions = q.get("captions",resolved.get("captions",[]).map(func(c): return c.merged({"headers":resolved.get("headers","")})))
				if resolved.has("report"): q.stream.set_meta("pcvr_report",resolved.report.merged({"epoch":q.get("epoch",0)}))
				result.stream = q.stream
			else:
				result.failure = Recording.failure(q.stream)
				if resolved.is_empty(): result.failure = q._why
				elif OpenFailure.unread_disc(result.failure,int(q.stream.get_meta("pcvr_stereo",0))): result.failure.reason = "network_disc"
				elif result.failure.get("kind") in ["format","tracks"]:
					var file := str(source.file)
					if not file.is_empty():
						if result.failure.kind=="format": result.failure.incomplete = OpenFailure.incomplete(file)
						OpenFailure.look(result.failure,OpenFailure.pieces(FileAccess.open(file,FileAccess.READ)))
					# The request is given up after 25 s, and the reason with it.
					elif OpenFailure.source_of(q.uri)!="web" and Time.get_ticks_msec()-begun<10000:
						var film: Object = ClassDB.instantiate("PcvrSource")
						if film.open(source.url,source.headers,source.proxy): OpenFailure.look(result.failure,OpenFailure.pieces(film))
						film.close()
	_finish.call_deferred(id,result)

static func _tidy(result: Dictionary) -> Dictionary:
	if result.has("entries"):
		result.entries = Recording.leave_out(result.entries)
		result.total = result.entries.size()
	return result

## On a worker: the file name a source goes by. Only an Insta360 recording is looked up by it.
static func _film_name(a: Dictionary, q: Dictionary, resolved: Dictionary) -> String:
	if not str(resolved.get("name","")).is_empty(): return resolved.name
	if a.has("loopback") and q.get("dlna",false): return str(resolved.url).get_slice("?",0).get_file().uri_decode()
	return Sources.MediaUri.decode_path(str(q.uri).get_file()) if str(q.uri).get_slice("://",0) in ["smb","cloud"] else ""

## On a worker: where the source keeps another file of the same folder, or {}.
func _beside(file: String, a: Dictionary, q: Dictionary, source: Dictionary, name: String) -> Dictionary:
	if not str(source.file).is_empty(): return Recording.beside_file(source.file,file)
	if q.has("drive"):
		var got := _ask_drive(q.drive,str(q.uri).get_base_dir()+"/"+Sources.encoded(file))
		return {"url":got.url} if str(got.get("url","")).begins_with("http://127.0.0.1:") else {}
	if a.get("kind")=="server":
		var found := _server_call(a,{"action":"stream","uri":q.uri,"beside":file},"media")
		return {"url":found.url,"headers":found.get("headers",""),"proxy":Host.route(found.url)} if not str(found.get("url","")).is_empty() else {}
	return Recording.beside_url(source,name,file) if q.get("dlna",false) or a.get("kind")=="cloud" else {}

## On a worker: where the sound chosen beside a film is, or {}. A server says so itself, by the file's name.
func _sound(a: Dictionary, q: Dictionary, source: Dictionary, name: String, resolved: Dictionary) -> Dictionary:
	if a.get("kind")!="server": return _beside(q.sound.name,a,q,source,name)
	for row: Dictionary in resolved.get("sounds",[]):
		if row.title==q.sound.name: return {"url":row.url,"headers":resolved.get("headers",""),"proxy":Host.route(row.url)}
	return {}

func _names_beside(a: Dictionary, q: Dictionary, source: Dictionary) -> Array:
	if not str(source.file).is_empty(): return Recording.names_beside(source.file)
	if q.has("near"): return q.near
	if a.get("kind")!="cloud": return []
	var page := Sources.dav(a,"/"+Sources.MediaUri.decode_path(str(q.uri).trim_prefix("cloud://")).get_base_dir(),false)
	return page.get("entries",[]).filter(func(r): return not r.container).map(func(r): return r.title)

var _asks := {}
## On a worker. The drives' own process is spoken to from the main thread.
func _ask_drive(account: Dictionary, uri: String) -> Dictionary:
	var ask := {"done":Semaphore.new(),"result":{}}
	_send_ask.call_deferred(account,uri,ask)
	var until := Time.get_ticks_msec()+12000
	while not ask.done.try_wait():
		if _closing or Time.get_ticks_msec()>until: return {}
		OS.delay_msec(15)
	return ask.result

func _send_ask(account: Dictionary, uri: String, ask: Dictionary) -> void:
	if _closing: return
	_serial += 1
	_asks[_serial] = ask
	_cloud.send(_serial,"stream",account,{"uri":uri})

func _poster_room(query: Dictionary) -> bool:
	return _workers.size()<MAX_POSTER_WORKERS and (query.get("action")!="cover_animation" or _moving.size()<MAX_MOVING_WORKERS)

func _drain_posters() -> void:
	var at := 0
	while not _closing and at<_poster_queue.size() and _workers.size()<MAX_POSTER_WORKERS:
		var id: int = _poster_queue[at]
		if _pending.has(id) and not _poster_room(_pending[id].args):
			at += 1
			continue
		_poster_queue.remove_at(at)
		if not _pending.has(id): continue
		var job: Dictionary = _pending[id]
		var account: Dictionary = _saved.get(job.owner,{}) if job.owner!="local" else LOCAL
		if account.get("kind","") not in ["server","local"]:
			_finish.call_deferred(id,{})
			continue
		var worker := Thread.new()
		_workers[id] = worker
		if job.args.get("action")=="cover_animation": _moving[id] = true
		if worker.start(_work.bind(id,job.op,account.duplicate(true),job.args))!=OK:
			_workers.erase(id)
			_finish.call_deferred(id,{})

func _finish(id: int, result: Dictionary) -> void:
	if _workers.has(id):
		_workers[id].wait_to_finish()
		_workers.erase(id)
		_moving.erase(id)
		_drain_posters()
	_layouts.erase(id)
	if result.has("loan") and not _closing: _keep_loan(result.loan)
	if _closing or not _pending.has(id): return
	var job: Dictionary = _pending[id]
	_pending.erase(id)
	var q: Dictionary = job.args
	_trace_source(job,result)
	if job.op=="smb_name":
		if _saved.has(job.owner) and _saved[job.owner].host==q.host and not str(result.get("computer","")).is_empty():
			_write_record(job.owner,_saved[job.owner].merged({"computer":result.computer},true))
		return
	if q.has("_others") and job.op in ["smb","stream"]: _keep_home(str(job.owner),job.op=="stream" and result.has("stream") or result.get("state")=="ready",result,
		job.op=="stream" or not str(q.get("path","")).is_empty())
	if job.op=="form":
		if not _forms.has(q.session): return
		var form: Dictionary = _forms[q.session]
		var view: Dictionary = form.view
		view.busy = false
		view.revision += 1
		view.error = ""
		view.error_detail = ""
		if result.has("account"):
			if not _store(result.account.id,result.account): view.error = "Account settings unavailable"
			else:
				form.erase("private")
				form.password = ""
				view.state = "done"
		elif result.has("private"):
			form.private = result.private
			view.state = result.state
			view.result = {"code":result.code,"link":"plex.tv/link"} if result.has("code") else {"servers":result.servers}
		elif q.action=="discover":
			if q.get("local",false):
				view.result = {"servers":result.get("servers",[])}
				_dispatch("form",{"provider":""},{"session":q.session,"action":"discover","form":true,"local":false})
			else:
				var seen := {}
				for row in view.result.servers: seen[row.base] = true
				for row in result.get("servers",[]):
					if not seen.has(row.base): view.result.servers.append(row)
				if view.result.servers.is_empty() and not result.has("servers"): view.error = "Connection failed"
		else:
			view.error = result.get("form_error","Connection failed")
			view.error_detail = result.get("server_message","")
		return
	if job.op == "login":
		if not _forms.has(q.session): return
		var view: Dictionary = _forms[q.session].view
		view.busy = false
		view.revision += 1
		if result.is_empty(): view.error = "Connection failed"
		elif not _store(result.id,result): view.error = "Account settings unavailable"
		else: view.state = "done"
		return
	if job.op=="share_path":
		if not _writable(q.epoch) or not _targets.has(q.target) or q.get("cancelled",false) or not _saved.has(job.owner):
			_copy_result(id,q,{})
		elif not str(result.get("address","")).is_empty():
			job.op = "copy"
			_pending[id] = job
			_cloud.send(id,"copy",_saved[job.owner],q.data.merged({"address":result.address}))
		else: _copy_result(id,q,result)
		return
	if job.op=="dav_search":
		if _saved.has(job.owner): _deliver(id,_dav_searched(q,result))
		return
	if job.op in ["turn","give_back"]: return
	if job.op == "report":
		_sending = false
		if _saved.has(job.owner): _note_report(job.owner,str(q.event),result)
		_flush_reports()
		return
	if job.op == "smb_connect":
		if result.get("state")!="ready":
			var failure := {"state":"error","auth_required":result.get("auth_required",false)}
			if result.has("error"): failure.error = result.error
			_deliver(id,failure)
		elif not _store(q.account.id,q.account): _deliver(id,Sources.ERROR)
		else: _deliver(id,{"state":"ready","server_id":q.account.id,"entries":result.entries,"servers":_public("smb")})
		return
	if job.op=="document":
		if not _saved.has(job.owner): result = {}
		if q.has("page"):
			if job.callback.is_valid(): job.callback.call(result if _documents.has(q.key) else {})
		else: _book_ready(id,result)
		return
	if job.op=="folder":
		_disc_folder_ready(job,result)
		return
	if job.op in ["caption","photo","beside","thumbnail"]:
		if not q.has("loose") and not _saved.has(job.owner) and not (q.get("dlna",false) and _found.has(job.owner)): result = {}
		if job.op=="photo" and not q.has("loose") and not q.get("kept",false) and result.has("bytes"):
			var name := str(result.get("name",""))
			originals.keep(q.uri,name if name.contains(".") else Sources.MediaUri.filename(q.uri),result.bytes)
		if job.callback.is_valid(): job.callback.call(result)
		return
	if job.op == "move":
		if result.get("state")=="ready":
			var file: Dictionary = q.file.duplicate()
			file.local = result._path
			file.name = result.new_title
			result.erase("_path")
			_moves.erase(q.uri)
			_moves[result.new_uri] = file
			_local_files.erase(q.uri)
			_shares.erase(q.uri)
		result.merge({"state":"error","error":"Move result unknown. Check both folders"} if result.is_empty() else {})
		result.uri = q.uri
		result.source = "file_move"
		_deliver(id,result)
		return
	if job.op == "delete_file":
		if result.get("renamed",false): _follow_rename(q.uri,result)
		elif result.get("deleted",false):
			_local_files.erase(q.uri)
			_shares.erase(q.uri)
			_folders.erase(q.uri)
		_mutation_result(id,q,result)
		_index.changed(str(q.uri),result)
		return
	if job.op == "stream":
		if not result.has("stream") and q.has("ticket"): _active_private.clear()
		open_facts = result.get("failure",{})
		if result.has("stream") and str(q.uri).get_slice("://",0) in ["medialib","dlna"]:
			_announce(q.uri,result.get("captions",[]))
			_announced_sounds[q.uri] = result.get("sounds",[])
		if job.callback.is_valid(): job.callback.call(result.get("stream"))
		return
	if job.op=="server" and q.get("action")=="cover_animation" and result.get("state")=="ready":
		var moving := Marshalls.base64_to_raw(str(result.get("image","")))
		result.erase("image")
		if not moving.is_empty(): result.path = _artwork.keep(moving)
	if job.op == "server" and result.get("image") is Image:
		cover_ready.emit(id,result.image)
		return
	if result.has("frame"):
		_shelf.make(result.frame)
		result.erase("frame")
	var response := result.duplicate()
	if response.is_empty(): response = Sources.ERROR.duplicate()
	response.source = job.op
	if q.has("path"): response.path = q.path
	if q.has("generation"): response.generation = q.generation
	if q.has("server_id"): response.server_id = q.server_id
	_deliver(id,response)

## After a share answered: where its server was found is saved, and the name it gives itself is learnt once.
var _introduced := {}

## [inside]: something in the share was read. Any server may show its list of shares, so that proves nothing.
func _keep_home(id: String,answered: bool,result: Dictionary,inside := true) -> void:
	var a: Dictionary = _saved.get(id,{})
	if not Sources.follows(a): return
	if not answered:
		Sources.doubt(a,result.get("auth_required",false) or result.has("reason"))
		return
	var known := Sources._home(a)
	if _write_busy(id): return # what is being written was checked against the record as it is
	if Sources.home_of(a)!=a.host:
		if not inside and not str(a.host).contains("/"): return
		var moved := {"host":known.host,"was":str(a.host).get_slice("/",0)} # another record of the same server may still have that
		if not str(known.get("computer","")).is_empty(): moved.computer = known.computer
		if _write_record(id,a.merged(moved,true)):
			result.servers = _public("smb") # an edit must not bring the old address back
			Sources.forget_home(id,str(known.host)) # it may have been there before; requests under way still go by the old one
		a = _saved[id]
	if str(a.get("computer","")).is_empty() and not _introduced.has(id):
		_introduced[id] = true
		_dispatch("smb_name",a,{"host":a.host})

func media_smb_servers() -> int:
	return _reply({"state":"ready","servers":_public("smb")})

func media_smb_save(raw: String) -> int:
	var data: Variant = JSON.parse_string(raw)
	if not data is Dictionary: return _reply(Sources.ERROR)
	var host := str(data.get("host","")).strip_edges().replace("\\","/").trim_prefix("//").trim_suffix("/")
	if not Sources.safe_path(host) or not Sources.valid_host(host.get_slice("/",0)): return _reply(Sources.ERROR)
	var id := str(data.get("id",""))
	if not id.is_empty() and (_write_busy(id) or _saved.get(id,{}).get("kind") != "smb"): return _reply(Sources.ERROR)
	if id.is_empty(): id = _id()
	var account := {"id":id,"kind":"smb","provider":"smb","user":str(data.get("user","")),
		"name":str(data.get("name","")).strip_edges(),"host":host,"password":str(data.get("password",""))}
	if account.name.is_empty(): account.name = host
	var old: Dictionary = _saved.get(id,{})
	if account.password.is_empty() and old.get("host") == host and old.get("user") == account.user:
		account.password = old.password
	if old.get("host")==host and old.has("computer"): account.computer = old.computer
	if not _store(id,account): return _reply(Sources.ERROR)
	return _reply({"state":"ready","servers":_public("smb"),"saved_id":id})

func media_smb_remove(id: String) -> int:
	if _write_busy(id) or _saved.get(id,{}).get("kind") != "smb" or not _store(id,{}): return _reply(Sources.ERROR)
	return media_smb_servers()

func media_smb_browse(id: String, path: String) -> int:
	return _dispatch("smb",_saved.get(id,{}),{"server_id":id,"path":path,"subtitle":false})

func media_subtitle_smb_browse(id: String, path: String) -> int:
	return _dispatch("smb",_saved.get(id,{}),{"server_id":id,"path":path,"subtitle":true})

func media_smb_cancel_browse() -> void:
	for id in _pending.keys():
		if _pending[id].op in ["smb","smb_connect"]: _pending.erase(id)

func smb_local_host() -> String:
	var host := OS.get_environment("COMPUTERNAME").strip_edges()
	return host if Sources.valid_host(host) else "localhost"

func media_smb_discover() -> int:
	# NetServerEnum blocked for over 45 seconds on a local machine. The
	# helper's bounded WS-Discovery request never waits for the legacy browser.
	return _dlna({"action":"computers"})

func media_smb_connect(raw: String) -> int:
	var q: Variant = JSON.parse_string(raw)
	if not q is Dictionary or not Sources.valid_host(str(q.get("host",""))): return 0
	var a := {"kind":"smb","provider":"smb","id":_id(),"name":str(q.get("name",q.host)),"host":q.host,"user":"","password":""}
	return _dispatch("smb_connect",a,{"account":a})

func media_cloud_accounts() -> int:
	return _reply({"state":"ready","accounts":_public("cloud")})

func media_cloud_browse(path: String, refresh: bool) -> int:
	return media_cloud_page_options(path,0,refresh,"source","",48,false)

func media_subtitle_cloud_page(path: String, offset: int, refresh: bool, order: String, folder_id: String) -> int:
	return media_cloud_page_options(path,offset,refresh,order,folder_id,48,true)

func media_cloud_page_options(path: String, offset: int, refresh: bool, order: String, folder_id: String, size: int, subtitle: bool) -> int:
	if path.is_empty():
		var rows := _public("cloud")
		for row in rows: row.id = "/" + row.id
		return _reply({"source":"cloud","state":"ready","entries":rows,"path":"","total":rows.size()})
	var a: Dictionary = _saved.get(path.get_slice("/",1),{})
	if a.get("kind") != "cloud" or offset < 0 or size < 1 or size > 1000: return _reply(Sources.ERROR)
	var orders := Cloud.orders(a.provider)
	var actual := order if order in orders else ("name_asc" if a.provider == "quark_open" else "source")
	return _dispatch("cloud",a,{"path":path,"subtitle":subtitle,"offset":offset,"page_size":size,"folder_id":folder_id,
		"order":actual,"orders":orders,"fallback":actual!=order,"refresh":refresh})

func media_cloud_choose(uri: String, object_id: String) -> void: _cloud.choose(uri,object_id)

func media_cloud_remove(id: String) -> int:
	var account: Dictionary = _saved.get(id,{})
	if account.get("kind") != "cloud" or _write_busy(id): return _reply(Sources.ERROR)
	_revoke(id)
	if account.has("mount"): return _dispatch("remove",account,{})
	if not _store(id,{}): return _reply(Sources.ERROR)
	return media_cloud_accounts()

func media_cloud_cancel(id: int) -> void:
	if _pending.has(id) and _pending[id].op in ["cloud","search","dav_search"]:
		_cloud.cancel(id)
		_pending.erase(id)

func media_server_request(raw: String) -> int:
	var q: Variant = JSON.parse_string(raw)
	if not q is Dictionary: return 0
	var id := str(q.get("server_id",""))
	if id=="local":
		_serial += 1
		var ticket := _serial
		if q.get("action")=="local_playing": _shelf.playing = q.get("playing",false)==true
		elif str(q.get("action","")).begins_with("local_"): _index.when_ready(func(): _deliver(ticket,_index.request(q)))
		elif q.get("action") in ["home","home_latest","browse","detail","candidates","favorite","cover","preview"]:
			_index.when_ready(func():
				if _closing: return
				if q.action=="home": _index.look()
				_shelf.request(_index,q,ticket,func(): _dispatch("server",LOCAL,q,Callable(),ticket)))
		else: _deliver.call_deferred(ticket,Sources.ERROR.merged({"server_id":id,"generation":int(q.get("generation",0))}))
		return ticket
	var response := {"server_id":id,"generation":int(q.get("generation",0)),"state":"ready"}
	match q.get("action"):
		"servers": response.servers = _public("server")
		"remove":
			if _write_busy(id) or _saved.get(id,{}).get("kind") != "server" or not _store(id,{}):
				response.merge(Sources.ERROR,true)
		"home","home_latest","home_resume","detail","browse","cover","cover_animation","favorite","person","candidates","book_info","book_refresh","komga_stars","episode_group","folder_artwork","preview","preview_backdrops":
			return _dispatch("server",_saved.get(id,{}),q)
		"delete_file":
			if not _editing or _write_busy(id) or str(q.get("token","")).is_empty(): return _reply(Sources.ERROR)
			q._epoch = _write_epoch
			return _dispatch("server",_saved.get(id,{}),q)
		_: response.merge(Sources.ERROR,true)
	return _reply(response)

static func _server_delete(job: Dictionary) -> bool:
	return job.get("op")=="server" and job.args.get("action")=="delete_file"

## Moving covers. The pictures stay in memory.
var _artwork := preload("res://pcvr/artwork.gd").new()

func media_artwork_start(path: String,edge: int) -> int: return _artwork.start(path,edge)
func media_artwork_frame(id: int) -> String: return _artwork.frame(id)
func media_artwork_pixels(id: int,token: int) -> PackedByteArray: return _artwork.pixels(id,token)
func media_artwork_upload(_id: int,_token: int,_texture: int) -> bool: return false # frames arrive as pixels here
func media_artwork_stop(id: int) -> void: _artwork.stop(id)

func media_server_cancel(id: int) -> void:
	_poster_queue.erase(id)
	_shelf.cancel(id)
	if not _server_delete(_pending.get(id,{})): _pending.erase(id)

var steady := true # hold an Insta360 recording still
## A reader takes the decoder's place when something else than the picture is wanted from the same address.
func prepare(uri: String, audio: int, callback: Callable, switching := false, views := 0, reader: RefCounted = null, sound := {}) -> int:
	if not switching: _active_private.clear()
	if uri.begins_with("webvideo://capture/"):
		if uri!=_web_ticket or _web_stream.is_empty(): return 0
		var web_stream = reader if reader else ClassDB.instantiate("VideoStreamFFmpeg")
		if not _web_extra.is_empty(): web_stream.set_meta("pcvr_web",_web_extra)
		return _dispatch("stream",{"loopback":_web_stream,"web_headers":_web_headers},
			{"uri":uri,"stream":web_stream,"audio":audio,"gpu":web_stream.supports_gpu()},callback)
	if _cast_token>0 and uri=="pcvr-cast://"+str(_cast_token):
		if not (_cast_address.begins_with("http://") or _cast_address.begins_with("https://")): return 0
		var cast_stream = reader if reader else ClassDB.instantiate("VideoStreamFFmpeg")
		return _dispatch("stream",{"loopback":_cast_address},
			{"uri":uri,"stream":cast_stream,"audio":audio,"gpu":cast_stream.supports_gpu()},callback)
	if Strm.named(uri) and (uri.begins_with("file://") or _saved.get(uri.get_slice("/",2),{}).get("kind") in ["cloud","smb"]) and not _tickets.has(uri):
		return _follow(uri,audio,callback,views,reader)
	var ticket: Dictionary = _tickets.get(uri,{})
	_tickets.erase(uri)
	var replay: bool = switching and _active_private.get("uri")==uri
	var account: Dictionary = _saved.get(ticket.get("owner",_active_private.owner if replay else uri.get_slice("/",2)),{})
	if uri.begins_with("dlna://"):
		account = _dlna_server(uri.get_slice("/",2))
		if account.is_empty(): account = {"kind":"dlna","sought":true}
	elif account.get("kind") == "dlna": return 0
	if account.is_empty(): return 0
	var stream = reader if reader else ClassDB.instantiate("VideoStreamFFmpeg")
	if not stream.has_method("prepare_source"): return 0
	if views: stream.set_meta("pcvr_stereo",views)
	stream.set_meta("pcvr_steady",steady)
	var args := {"uri":uri,"stream":stream,"audio":audio,"gpu":stream.supports_gpu()}
	if not sound.is_empty(): args.sound = sound
	if account.has("mount"):
		if ticket.is_empty() and (not sound.is_empty() or Recording.kind(Sources.MediaUri.decode_path(uri.get_file()))):
			args.drive = account.duplicate()
			args.near = _cloud.names_beside(uri)
	if account.kind == "server": args.epoch = _epochs.get(account.id,0)
	if not ticket.is_empty():
		if account.get("mount") != ticket.mount or _hidden.get(account.id) != "active": return 0
		args.ticket = ticket.ticket
	elif replay:
		if _hidden.get(account.id) != "active": return 0
		args.private_replay = true
		args.loopback = _active_private.url
	return _dlna_dispatch("stream",uri.get_slice("/",2),args,callback) if account.has("sought") else _dispatch("stream",account,args,callback)

const Strm := preload("res://pcvr/strm.gd")

## A .strm: what it says is read first, under the number the caller cancels by.
func _follow(uri: String,audio: int,callback: Callable,views: int,reader: RefCounted) -> int:
	var stream = reader if reader else ClassDB.instantiate("VideoStreamFFmpeg")
	if not stream.has_method("prepare_source"): return 0
	if views: stream.set_meta("pcvr_stereo",views)
	stream.set_meta("pcvr_steady",steady)
	_serial += 1
	_pending[_serial] = {"begin_ms":Time.get_ticks_msec(),"op":"stream","callback":callback,"owner":"",
		"args":{"uri":uri,"stream":stream,"audio":audio,"gpu":stream.supports_gpu()}}
	get_tree().create_timer(25.0).timeout.connect(_expire_stream.bind(_serial))
	_read_shortcut(_serial,[uri])
	return _serial

func _read_shortcut(ticket: int,way: Array) -> void:
	var uri: String = way[-1]
	var read := _shortcut_read.bind(ticket,way)
	if uri.begins_with("file://"):
		var file := FileAccess.open(Strm.place(uri),FileAccess.READ)
		read.call_deferred({"bytes":file.get_buffer(Strm.MOST+1)} if file else {})
	elif uri.begins_with("http"):
		var door := Strm.signed(uri)
		_dispatch("photo",{"loopback":door.url},{"uri":uri,"limit":Strm.MOST,"loose":true,"headers":door.headers,"outside":true},read)
	else: _dispatch("photo",_saved[uri.get_slice("/",2)],{"uri":uri,"limit":Strm.MOST},read)

func _shortcut_read(reply: Dictionary,ticket: int,way: Array) -> void:
	if not _pending.has(ticket): return
	var job: Dictionary = _pending[ticket]
	var to := Strm.parse(reply.bytes) if reply.has("bytes") and (not reply.bytes.is_empty() or way[-1].begins_with("file://")) else \
		{"reason":"STRM_TOO_LARGE" if reply.has("error") else "STRM_READ_FAILED"}
	if to.has("line"): to = Strm.target(way[-1],to.line,_saved)
	if to.has("uri") and Strm.named(to.uri):
		if way.size()<Strm.DEPTH and not way.has(to.uri): return _read_shortcut(ticket,way+[to.uri])
		to = {"reason":"STRM_RECURSIVE"}
	if to.has("reason"): return _finish(ticket,{"failure":{"kind":"source","reason":to.reason}})
	var account: Dictionary = _saved.get(to.uri.get_slice("/",2),{})
	if to.uri.begins_with("http"):
		var door := Strm.signed(to.uri)
		account = {"loopback":door.url,"web_headers":door.headers}
		job.args.outside = true
	elif to.uri.begins_with("file://"): account = {"path":Strm.place(to.uri)}
	else: job.args.uri = to.uri
	_dispatch("stream",account,job.args,job.callback,ticket)

func cancel_prepare(id: int) -> void:
	_cloud.cancel(id)
	_stop_laying_out(id)
	_pending.erase(id)

func _exit_tree() -> void:
	_give_all_back()
	for service in _layouts.values(): service.abort()
	_poster_queue.clear()
	_artwork.clear()
	vault.stop()
	_pdfs.shutdown()
	_cloud.stop()
	_index.shutdown()
	_shelf.shutdown()
	_incoming.shutdown()
	pictures.shutdown()
	_apart.shutdown()
	originals.shutdown()
	songs.shutdown()
	super._exit_tree()
	for session in _idle_services: session.close()
	_idle_services.clear()
