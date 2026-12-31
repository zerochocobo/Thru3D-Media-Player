extends "res://pcvr/files.gd"
## Windows adapters for shared Android-free service code. A session owns only
## its own pipe and is created on demand. Closing one never unlocks another.
const Host := preload("res://pcvr/services.gd")
var _receiver := Host.new()
var mirror: Node
var remote: Node
var _form_host := Host.new()
var _proxy_host := Host.new()
var _proxy_saved := ""
var _external := {}

func queue_local_video(args: PackedStringArray) -> bool:
	if args.size()!=2 or args[0]!="--open-local" or not _external.is_empty(): return false
	var path := args[1].replace("\\","/")
	if not path.is_absolute_path() or path.substr(1,2)!=":/" or path.substr(2).contains(":"): return false
	if path.get_extension().to_lower() not in VIDEO_EXTENSIONS or not FileAccess.file_exists(path): return false
	_external = {"uri":video_uri(path),"title":path.get_file(),"temporary":false,"source_scheme":"file","action":"open"}
	return true

func external_playback_poll() -> String:
	if _external.is_empty(): return "{}"
	var payload := JSON.stringify(_external)
	_external = {}
	return payload
const PROXY_FILE := "user://pcvr-proxy.dat"

func _load_policy() -> void:
	if not FileAccess.file_exists(PROXY_FILE): return
	var file := FileAccess.open(PROXY_FILE,FileAccess.READ)
	if not file or file.get_length()>65536:
		Host.active_policy = "invalid"
		return
	var store = ClassDB.instantiate("PcvrStorage")
	var data: PackedByteArray = store.protect(file.get_buffer(file.get_length()),false)
	_proxy_saved = data.get_string_from_utf8()
	Host.active_policy = _proxy_saved if not _proxy_saved.is_empty() else "invalid"

func _validated_proxy(payload: String) -> Dictionary:
	var packet := {"op":"proxy"}
	if not payload.is_empty(): packet.json = payload
	var response := _proxy_host.send(packet)
	var config: Dictionary = response.get("settings",{})
	config.error = response.get("error","" if not config.is_empty() else "invalid")
	config.restart_required = Host.active_policy=="invalid" or response.get("restart_required",false)
	return config

func network_link() -> String:
	return JSON.stringify(ClassDB.instantiate("PcvrStorage").network_link())

func network_proxy_settings() -> String:
	return JSON.stringify(_validated_proxy(_proxy_saved))

func network_proxy_save(json: String) -> String:
	if json.is_empty(): return '{"error":"invalid"}'
	var config := _validated_proxy(json)
	if config.error!="": return JSON.stringify(config)
	var next := config.duplicate()
	next.erase("error")
	next.erase("restart_required")
	next.browser_port = int(next.browser_port)
	next.playback_port = int(next.playback_port)
	var payload := JSON.stringify(next)
	if _validated_proxy(payload).error!="": return '{"error":"save"}'
	var store = ClassDB.instantiate("PcvrStorage")
	var bytes: PackedByteArray = store.protect(payload.to_utf8_buffer(),true)
	var temp := PROXY_FILE+"."+Crypto.new().generate_random_bytes(8).hex_encode()+".tmp"
	var failed := '{"error":"save"}'
	if bytes.is_empty(): return failed
	var output := FileAccess.open(temp,FileAccess.WRITE)
	if not output: return failed
	var ok := output.store_buffer(bytes)
	output.close()
	if not ok or FileAccess.get_file_as_bytes(temp)!=bytes or DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(PROXY_FILE))!=OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
		return failed
	_proxy_saved = payload
	return JSON.stringify(config)

func network_proxy_test(json: String) -> int:
	return int(_proxy_host.send({"op":"proxy_test","json":json}).get("id",0))

func network_proxy_test_result(id: int) -> String:
	return str(_proxy_host.send({"op":"proxy_result","id":id}).get("value",'{"error":"failed"}'))

func translation_proxy_for(scope: String,url: String) -> String:
	return Host.route(url,scope)
var _online := Host.new()
var _xml := Host.new()
var _segments := {}
var _segment_session := 0
var _cast_token := 0
var _cast_address := ""
var _poster_browser: WeakRef
var _poster_counts := "{}"
var _poster_lock := Mutex.new()

func bind_posters(browser: Object) -> void:
	_poster_browser = weakref(browser)

# The PC browser keeps a bounded cache of textures in memory, never poster files.
# Collect dimensions on the UI thread. The cache settings worker only reads JSON.
func update_posters() -> void:
	var browser: Object = _poster_browser.get_ref() if _poster_browser else null
	var bytes := 0
	var count := 0
	if browser:
		for tex: Texture2D in browser.textures.values():
			count += 1
			bytes += tex.get_width()*tex.get_height()*4
	_poster_lock.lock()
	_poster_counts = JSON.stringify({"files":count,"bytes":bytes})
	_poster_lock.unlock()

# Called on a worker by the storage page.
func subtitle_storage_bytes(clear: bool) -> int:
	return preload("res://pcvr/subtitle_store.gd").storage(clear)

func media_server_cache_usage() -> String:
	_poster_lock.lock()
	var result := _poster_counts
	_poster_lock.unlock()
	return result

func clear_media_server_cache() -> bool:
	var browser: Object = _poster_browser.get_ref() if _poster_browser else null
	if browser: browser.clear_poster_memory()
	update_posters()
	return true

func phone_form_start(json: String) -> String:
	var spec: Variant = JSON.parse_string(json)
	if not spec is Dictionary: return "{}"
	return JSON.stringify(_form_host.send({"op":"phone_start","spec":spec}))

func phone_form_poll() -> String:
	if _form_host.child.is_empty(): return "{}"
	return JSON.stringify(_form_host.send({"op":"phone_poll"}))

func phone_form_stop() -> void:
	if not _form_host.child.is_empty(): _form_host.send({"op":"phone_stop"})
	_form_host.close()

func read_comments(path: String,session: int) -> void:
	close_comments()
	if path.is_empty() or path.begins_with("//"): return
	if _xml.begin({"op":"sidecar","path":path}): _segment_session = session

func take_comments(bytes: PackedByteArray,session: int) -> void:
	close_comments()
	if not bytes.is_empty() and _xml.begin({"op":"sidecar","bytes":Marshalls.raw_to_base64(bytes)}): _segment_session = session

func comments_ready(session: int) -> bool:
	if not _xml.thread: return false
	var result: Variant = _xml.poll()
	if result == null: return false
	_xml.close()
	if session!=_segment_session: return false
	_segments = result.get("segments",{})
	return not _segments.is_empty()

## The same film goes on under another number, with another sound track or decoder.
func keep_comments(from: int,to: int) -> void:
	if from>0 and from==_segment_session: _segment_session = to

func close_comments() -> void:
	_segment_session = 0
	_segments.clear()
	_xml.close()
	_online.close()

func mpv_danmaku_segment(id: int, segment: int) -> String:
	return _segments.get(str(segment),'{"items":[]}') if id==_segment_session else '{"items":[]}'

func bilibili_danmaku_fetch(cid: String, segment: int) -> int:
	return int(_online.send({"op":"fetch","cid":cid,"segment":segment}).get("id",0))

func bilibili_danmaku_poll(id: int) -> String:
	return _online.send({"op":"poll","id":id}).get("value","")

func bilibili_danmaku_cancel(id: int) -> void:
	if not _online.child.is_empty(): _online.send({"op":"cancel","id":id})

const CAST_CONFIG := "user://pcvr-cast.cfg"
var _cast_wanted := false
var _cast_focused := true
var _cast_saved_port := 0

func receiver_focus(value: bool) -> void:
	if _cast_focused==value: return
	_cast_focused = value
	if _cast_wanted and not _receiver.child.is_empty():
		_receiver.send({"op":"foreground","focused":value})

func dlna_receiver_enable(enabled: bool) -> bool:
	_cast_wanted = enabled
	var ready := _listen(enabled)
	var has_mirror := is_instance_valid(mirror) and mirror.is_inside_tree()
	if has_mirror: mirror.enable(enabled)
	# The common toggle owns both services, including AirPlay-only operation.
	_cast_wanted = enabled and (ready or has_mirror)
	return not enabled or _cast_wanted

func _listen(enabled: bool) -> bool:
	_cast_token = 0
	_cast_address = ""
	if not _receiver.child.is_empty():
		_receiver.send({"op":"listen","enabled":false})
		_receiver.close()
	if not enabled: return true
	var settings := ConfigFile.new()
	var read := settings.load(CAST_CONFIG)
	var id := str(settings.get_value("device","id",""))
	if id.length()!=32 or not id.is_valid_hex_number():
		var bytes := Crypto.new().generate_random_bytes(16)
		bytes[6] = (bytes[6]&15)|64
		bytes[8] = (bytes[8]&63)|128
		id = bytes.hex_encode()
	var uuid := "-".join([id.left(8),id.substr(8,4),id.substr(12,4),id.substr(16,4),id.right(12)])
	if is_instance_valid(mirror): mirror.identity = id.right(12)
	var reply := _receiver.send({"op":"listen","enabled":true,"focused":_cast_focused,"uuid":uuid,"port":int(settings.get_value("device","port",0))})
	if read in [OK,ERR_FILE_NOT_FOUND,ERR_CANT_OPEN]:
		settings.set_value("device","id",id)
		if int(reply.get("port",0))>0: settings.set_value("device","port",reply.port)
		settings.save(CAST_CONFIG)
	return reply.get("enabled",false)

func dlna_receiver_poll() -> String:
	var state: Dictionary = {} if _receiver.child.is_empty() else _receiver.send({"op":"status"})
	if state.is_empty() and _cast_wanted and is_instance_valid(mirror) and mirror._wanted:
		return JSON.stringify({"running":false,"name":"Thru3D","error":"DLNA receiver unavailable"})
	var port := int(state.get("port",0))
	if port>0 and port!=_cast_saved_port:
		var settings := ConfigFile.new()
		if settings.load(CAST_CONFIG)==OK:
			settings.set_value("device","port",port)
			if settings.save(CAST_CONFIG)==OK: _cast_saved_port = port
	for event in state.get("events",[]): event.erase("uri")
	return JSON.stringify(state)

func dlna_receiver_accept(token: int) -> String:
	var offer := _receiver.send({"op":"accept","token":token})
	if offer.is_empty() or int(offer.get("token",0))!=token: return "{}"
	_cast_token = token
	_cast_address = str(offer.uri)
	# Only the recipient of an accepted offer can resolve this token.
	offer.uri = "pcvr-cast://"+str(token)
	return JSON.stringify(offer)

func dlna_receiver_navigate(token: int,direction: int) -> int:
	return int(_receiver.send({"op":"navigate","token":token,"direction":direction}).get("result",-1))

func dlna_receiver_reject(token: int) -> void:
	if not _receiver.child.is_empty(): _receiver.send({"op":"reject","token":token})

func dlna_receiver_finish(token: int) -> void:
	if not _receiver.child.is_empty(): _receiver.send({"op":"finish","token":token})
	if token==_cast_token:
		_cast_token = 0
		_cast_address = ""

func dlna_receiver_detach() -> void:
	_cast_token = 0
	_cast_address = ""
	if not _receiver.child.is_empty(): _receiver.send({"op":"detach"})

func dlna_receiver_publish(json: String) -> void:
	if not _receiver.child.is_empty(): _receiver.send({"op":"publish","state":JSON.parse_string(json)})

var _preview := preload("res://pcvr/music_preview.gd").new()

func preview_background_audio(uri: String) -> int: return _preview.start(self,uri)
func stop_audio_preview() -> void: _preview.stop()
func control_audio_preview(id: int,playing: bool,volume: float) -> bool: return _preview.control(id,playing,volume)
func seek_audio_preview(id: int,position: float) -> bool: return _preview.seek_to(id,position)
func audio_preview_status() -> String: return _preview.snapshot()
func set_music_surround(order: String) -> void: preload("res://pcvr/surround.gd").songs(order)

signal book_ready(id: int, payload: String)
signal book_page(id: int, index: int, path: String)
signal book_found(id: int, token: int, payload: String)
var _reader: Node
var _book_audio := preload("res://pcvr/read_aloud.gd").new()
var _next_plan := preload("res://pcvr/services.gd").new()
var _ahead := {}
var _epoch_book := 0
var _book_slots := {}
var _book_language := ""
var _book_voice := ""
var _book_gain := 1.0
var _comics: Node
var _reading_speed := 1.0

func narration_supported() -> bool:
	return _book_audio.supported()

func comic_reader_speed(speed: float) -> void:
	if not is_finite(speed): return
	_reading_speed = clampf(speed,0.5,3)
	_book_audio.speed = _reading_speed
	if is_instance_valid(_comics): _comics.speech.speed = _reading_speed

func _comic() -> Node:
	if not is_instance_valid(_comics):
		_comics = preload("res://pcvr/comic.gd").new()
		_comics.speech.speed = _reading_speed
		add_child(_comics)
	return _comics

func comic_reader_configure(voice: String,language: String) -> bool:
	if not narration_supported() or not _comic().configure(voice,language): return false
	if language!="auto":
		_book_language = language
		_book_voice = voice
	return true

func comic_reader_begin(epoch: int) -> bool:
	comic_reader_stop()
	return narration_supported() and _comic().begin(epoch)

func comic_reader_sections(epoch: int) -> bool:
	comic_reader_stop()
	return narration_supported() and _comic().begin(epoch,true)

func comic_reader_forget(epoch: int,index: int) -> bool:
	return is_instance_valid(_comics) and _comics.forget(epoch,index)

func comic_reader_queue(epoch: int,index: int,block: int) -> bool:
	return is_instance_valid(_comics) and _comics.queue(epoch,index,block)

func comic_reader_page(epoch: int,index: int,width: int,height: int,rgb: PackedByteArray) -> bool:
	return is_instance_valid(_comics) and _comics.page(epoch,index,width,height,rgb)

func comic_reader_ahead(epoch: int,index: int,width: int,height: int,rgb: PackedByteArray) -> bool:
	return is_instance_valid(_comics) and _comics.page(epoch,index,width,height,rgb,true)

func comic_reader_prepare(epoch: int,index: int,block: int) -> bool:
	return is_instance_valid(_comics) and _comics.prepare(epoch,index,block)

func comic_reader_preview(voice: String,language: String,volume: float) -> bool:
	return narration_supported() and _comic().preview(voice,language,volume)

func comic_reader_speech_enabled(enabled: bool) -> void: _comic().speech_enabled(enabled)

func comic_reader_translation_mode(mode: String,language: String) -> bool: return _comic().translation_mode(mode,language)

func comic_reader_translations(epoch: int,mode: String,json: String) -> bool:
	return is_instance_valid(_comics) and _comics.translations(epoch,mode,json)

func comic_reader_warm() -> void:
	if narration_supported(): _comic().warm()

func comic_reader_release() -> void:
	comic_reader_clear()
	if is_instance_valid(_comics): _comics.release()

func book_text(session: int,page: int) -> String:
	if not is_instance_valid(_reader) or _reader.id!=session or session<=0: return "{}"
	return JSON.stringify({"blocks":_reader.paragraphs(page)})

func book_reader_begin(epoch: int) -> bool:
	if not is_instance_valid(_reader) or _reader.id<=0 or epoch<=0 or _book_voice.is_empty(): return false
	comic_reader_stop()
	if is_instance_valid(_comics): _comics.clear()
	_epoch_book = epoch
	return true

func book_reader_page(epoch: int,slot: int,session: int,page: int,_reverse: bool) -> bool:
	if epoch!=_epoch_book or epoch<=0 or slot not in [0,1] or not is_instance_valid(_reader) or _reader.id!=session: return false
	_book_slots[slot] = _reader.paragraphs(page)
	return not _book_slots[slot].is_empty()

func _paragraph(epoch: int,slot: int,id: int) -> String:
	if epoch!=_epoch_book or epoch<=0 or id<0 or id>=_book_slots.get(slot,[]).size(): return ""
	return _book_slots[slot][id].text

func book_reader_next(epoch: int,slot: int,id: int) -> bool:
	var words := _paragraph(epoch,slot,id)
	if words.is_empty() or _next_plan.thread: return false
	_ahead = {"text":words,"voice":_book_voice}
	return _next_plan.begin({"op":"speech","language":_book_language,"voice":_book_voice,"folder":preload("res://pcvr/voice_helper.gd").folder(),
		"events":[{"text":words,"start":0,"end":10}]})

func comic_reader_read(epoch: int,slot: int,id: int,voice: String,gain: float) -> bool:
	if is_instance_valid(_comics) and _epoch_book==0 and epoch==_comics.document: return _comics.read(epoch,slot,id,voice,gain)
	var words := _paragraph(epoch,slot,id)
	if voice!=_book_voice or words.is_empty() or not is_finite(gain): return false
	_book_gain = clampf(gain,0.0,1.0)
	if _ahead.get("text")==words and _ahead.get("voice")==voice and not _ahead.get("cues",[]).is_empty():
		_book_audio.reset()
		_book_audio.continuous = true
		_book_audio.pending = _ahead.cues
		_ahead = {}
		return true
	return _book_audio.speak(words,voice,_book_language)

func comic_reader_status(epoch: int,revision: int) -> String:
	if epoch!=_epoch_book or epoch<=0: return _comics.status(epoch,revision) if is_instance_valid(_comics) and _epoch_book==0 else "{}"
	if _next_plan.thread:
		var result: Variant = _next_plan.poll()
		if result!=null: _ahead.cues = _book_audio.voiced(result)
	_book_audio.tick_reader(self,_book_gain)
	return JSON.stringify({"finished":_book_audio.finished,"speech":_book_audio.state,"revision":epoch})

func comic_reader_stop() -> void:
	_epoch_book = 0
	_book_slots.clear()
	_book_audio.reset()
	_next_plan.close()
	_ahead = {}
	if is_instance_valid(_comics): _comics.stop()

func comic_reader_clear() -> void:
	comic_reader_stop()
	_book_audio.reset(true)
	if is_instance_valid(_comics): _comics.clear()

func book_open(uri: String,style: String) -> int:
	if not is_instance_valid(_reader):
		_reader = preload("res://pcvr/reader.gd").new()
		add_child(_reader)
	return _reader.start(uri,style)

func book_render(session: int,page: int,edge: int) -> bool:
	return is_instance_valid(_reader) and _reader.render(session,page,edge)

func take_book_page(path: String) -> Image:
	return _reader.cache.get(path) if is_instance_valid(_reader) else null

func book_discard(path: String) -> void:
	if is_instance_valid(_reader): _reader.cache.erase(path)

func book_close(session: int) -> void:
	if is_instance_valid(_reader) and session==_reader.id: comic_reader_clear()
	if is_instance_valid(_reader) and session==_reader.id: _reader.stop()

func book_search(session: int,query: String,token: int) -> bool:
	return is_instance_valid(_reader) and _reader.search(session,query,token)

func book_excerpt(session: int,at: String) -> String:
	if not is_instance_valid(_reader) or session<=0 or session!=_reader.id or _reader.info.is_empty() or _reader.document>0: return ""
	return str(_reader.service.send({"op":"book_excerpt","at":at}).get("text",""))

func device_status() -> String:
	return JSON.stringify(preload("res://pcvr/device.gd").battery())

func total_memory_mb() -> int:
	return maxi(0,int(OS.get_memory_info().get("physical",0)))/1048576

func background_resource_policy() -> String:
	# Budget from live available RAM, never infer GPU headroom from this.
	var memory := OS.get_memory_info()
	var reserve := maxi(1073741824,int(memory.get("physical",0))/8)
	var spare := maxi(0,int(memory.get("available",memory.get("free",0)))-reserve)
	return JSON.stringify({"work":spare>=134217728,"spare_bytes":spare,
		"retain":spare>=268435456,"cache_limit":mini(134217728,spare/8)})

var _thumbnails := preload("res://pcvr/thumbnail_pool.gd").new()
func local_thumbnail_request(json: String) -> int: return _thumbnails.start(json)
func local_thumbnail_state(id: int) -> String: return _thumbnails.poll(id)
func local_thumbnail_take(id: int) -> PackedByteArray: return _thumbnails.take(id)
func local_thumbnail_abandon(id: int) -> void: _thumbnails.cancel(id)
func local_thumbnail_cancel(id: int) -> void: _thumbnails.cancel(id)

var pc_web := preload("res://pcvr/web.gd").new()
var pc_windows := preload("res://pcvr/web_windows.gd").new(self)
var _web_page: RefCounted # the window whose video goes to the player
# Only the short-lived handle is exposed to common history, UI and logs.
var _web_ticket := ""
var _web_stream := ""
var _web_headers := ""
var _web_result := {}
var _web_sequence := 0

var _web_extra := {}
var _web_projection := {}
var _site_pause := 0 # the page the adapters hold, by its pause token
var _site_page: RefCounted

func web_video_resolve_beta(address: String) -> int:
	var web: RefCounted = pc_windows.current()
	return web_video_resolve_selected(address,"") if web.sites.live(web.state) else _web_video_file(address)

func web_video_resolve_selected(address: String,selection: String) -> int:
	_web_sequence += 1
	_web_result = {}
	_web_page = pc_windows.current()
	_web_page.sites.resolve(_web_sequence,address,selection)
	return _web_sequence

func web_video_projection(uri: String) -> String:
	return JSON.stringify(_web_projection) if uri==_web_ticket else "{}"

## An address to a file plays as it is. Any other goes to the extractor for that page.
func web_video_resolve(address: String) -> int:
	address = address.strip_edges()
	var web: RefCounted = pc_windows.current()
	var shown: bool = web.active and address==web.state.get("url")
	if (shown and web.plain and not web.state.get("native_supported",false)) or _web_file(address): return _web_video_file(address)
	_web_sequence += 1
	_web_result = {}
	_web_page = web
	web.sites.resolve_page(_web_sequence,address,web.enqueue if web.active else Callable())
	return _web_sequence

static func _web_file(address: String) -> bool:
	return address.get_slice("?",0).get_slice("#",0).get_extension().to_lower() in VIDEO_EXTENSIONS

func _web_video_file(address: String) -> int:
	var web: RefCounted = pc_windows.current()
	_web_page = web
	web.sites.cancel()
	_web_sequence += 1
	_web_result = {"id":_web_sequence,"state":"error","error_code":"browser_playback_required"}
	var page: bool = web.active and address==web.state.get("url") and web.plain
	if not page and not _web_file(address): return _web_sequence
	var stream: String = web.media if page else address
	if stream.length()>8192 or stream.contains("\r") or stream.contains("\n") or stream.contains("\\"): return _web_sequence
	if not stream.begins_with("https://") and not stream.begins_with("http://"): return _web_sequence
	if stream.get_slice("/",2).is_empty() or stream.get_slice("/",2).contains("@"): return _web_sequence
	_web_ticket = "webvideo://capture/"+Crypto.new().generate_random_bytes(16).hex_encode()
	_web_stream = stream
	_web_extra = {}
	_web_projection = {}
	var origin: String = web.media_referer if page else ""
	_web_headers = ""
	if not origin.is_empty() and address.begins_with(origin) and not origin.contains("\r") and not origin.contains("\n"):
		_web_headers = "Referer: "+origin+"\r\n"
	_web_result = {"id":_web_sequence,"state":"ready","uri":_web_ticket,"title":web.state.get("title","Web video") if page else "Web video"}
	return _web_sequence

func web_video_status() -> String:
	var chosen: Dictionary = _web_page.sites.resolved if _web_page else {}
	if not chosen.is_empty():
		if not chosen.has("stream"): return JSON.stringify(chosen)
		_web_ticket = "webvideo://capture/"+Crypto.new().generate_random_bytes(16).hex_encode()
		_web_extra = chosen.stream
		_web_stream = _web_extra.url
		_web_headers = ""
		_web_projection = chosen.projection
		# The signed addresses stay out of history, UI and logs.
		_web_result = chosen.merged({"uri":_web_ticket},true)
		_web_result.erase("stream")
		_web_result.erase("projection")
		_web_page.sites.resolved = {}
	return JSON.stringify(_web_result)

func web_video_cancel() -> void:
	if _web_page: _web_page.sites.cancel()
	_web_result = {}
	_web_ticket = ""
	_web_stream = ""
	_web_headers = ""

func web_browser_library() -> String:
	return pc_web.snapshot()

func web_browser_library_edit(request: String) -> int:
	var command = JSON.parse_string(request)
	return pc_web.edit(command) if command is Dictionary else -1

func web_browser_status() -> String:
	return JSON.stringify(pc_windows.state())

func pc_web_frame() -> Texture2D:
	return pc_web.frame

func web_browser_navigate(url: String) -> void:
	pc_windows.navigate(url)

func web_browser_action(command: String) -> void:
	pc_windows.action(command)

func web_browser_command(request: String) -> void:
	var command = JSON.parse_string(request)
	if not command is Dictionary or pc_windows.command(command): return
	var web: RefCounted = pc_windows.target(command)
	if not web: return
	if command.has("window"): command.window = 1 # every host knows its own window only
	if command.get("action")=="close":
		command.action = "close_tab"
	if command.get("action") in ["site_data","clear_site","clear_sites"]:
		command.visited = pc_web.visited()
		# Every window is a browser of its own over the same store: each clears, and reloads its pages.
		for page in pc_windows.every():
			if page==web or command.action!="site_data": page.enqueue(command)
		return
	if _site_command(command,web): return
	if command.get("action") in ["prompt","pause_tab","resume_tab","select","close_tab","pick_mode","element_action","copy_selection","locate_video"]:
		web.enqueue(command)
	if str(command.get("action","")).begins_with("extension"):
		web.enqueue(command)
	if command.get("action")=="bookmark":
		web.bookmark(command.get("crop"))
	if command.get("action","") in ["new","reload","back","forward"]:
		web.action(command.action)

## Pausing, returning and the in-page button belong to the adapters on a site they serve.
func _site_command(command: Dictionary,web: RefCounted) -> bool:
	var op := str(command.get("action",""))
	match op:
		"page_beta_visibility":
			web.sites.act(command)
			return true
		"pause_tab":
			_site_pause = int(command.get("pause_token",0)) if web.sites.live(web.state) else 0
			_site_page = web
		"retain_page":
			if command.get("hide",false): pc_windows.action("hibernate")
		"resume_retained_page": pc_windows.action("resume")
	if op not in ["pause_tab","resume_tab","retain_page","release_retained_page","resume_retained_page"] and not op.begins_with("restore_"): return false
	if not _site_pause or int(command.get("pause_token",0))!=_site_pause: return false
	return _site_page.sites.act(command)

func web_browser_input(command: String,text: String) -> void:
	var web: RefCounted = pc_windows.current()
	if command=="custom" and web.accepts_input():
		var packet = JSON.parse_string(text)
		if packet is Dictionary:
			packet.action = "custom"
			web.enqueue(packet)
	elif command in ["show","close"]: web.action(command)

func web_browser_window_pointer(window: int, command: String,x: float,y: float,scroll: float) -> void:
	if command in ["down","select_down","context"]: pc_windows.focus_window(window)
	if window==pc_windows.focused: web_browser_pointer(command,x,y,scroll)

func web_browser_pointer(command: String,x: float,y: float,scroll: float) -> void:
	pc_windows.current().enqueue({"action":"pointer","command":command,"x":x,"y":y,"scroll":scroll})


signal archive_ready(id: int,payload: String)
var _volume := preload("res://pcvr/volume.gd").new()

func archive_open(uri: String,title: String,password: String,persist: bool) -> int:
	_serial += 1
	var id := _serial
	if password.is_empty(): password = str(_volume.keys({"action":"lookup","uri":uri}).get("password",""))
	var remember := Callable()
	if not password.is_empty(): remember = _volume.verified.bind(uri,password,persist)
	return id if _read_archive(id,uri,title,password,remember) else -1

func _read_archive(id: int,uri: String,_title: String,password: String,remember: Callable) -> bool:
	return _volume.read_book(id,uri,password,archive_ready.emit,remember)

## The first page as the card's picture, when a comic opens at a later one.
func archive_cover(uri: String) -> int:
	_serial += 1
	return _serial if _volume.request(uri,_comic_cover.bind(_serial)) else 0

func _comic_cover(reply: Dictionary,id: int) -> void:
	var jpg: String = await preload("res://pcvr/reader.gd").cover(get_tree(),reply.get("bytes",PackedByteArray()))
	archive_ready.emit(id,JSON.stringify({"cover_jpg":jpg}))

func archive_close(session: String) -> void:
	if session.is_empty() or session==_volume.session: _volume.release()

func archive_passwords(operation: String,value: String) -> String:
	if operation not in ["add","list","delete"]: return "{}"
	var reply := _volume.keys({"action":operation,"value":value})
	return JSON.stringify(reply if reply.has("passwords") else {"error":"Archive password book unavailable"})

func _process(_delta: float) -> void:
	if not _preview._retired.is_empty(): _preview.collect()
	_volume.pump()
	pc_windows.pump()

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed: return
	var web: RefCounted = pc_windows.current()
	if not web.accepts_input() or not web.state.get("keyboard_visible",false): return
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed: return
	var op := "enter" if event.keycode==KEY_ENTER else "backspace" if event.keycode==KEY_BACKSPACE else "insert"
	if event.unicode<32 and op=="insert": return
	web.enqueue({"action":"custom","command":op,"text":String.chr(event.unicode) if op=="insert" else "",
		"navigation":web.state.navigation,"epoch":web.state.keyboard_epoch})
	get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	_volume.shutdown()
	pc_windows.shutdown()
	comic_reader_clear()
	_proxy_host.close()
	_thumbnails.shutdown()
	if is_instance_valid(_reader): _reader.stop()
	_preview.stop()
	_preview.collect(true)
	dlna_receiver_enable(false)
	phone_form_stop()
	close_comments()
	super._exit_tree()
