extends RefCounted
## A support bundle is always user-initiated: saved here, or sent by log_upload.gd. Do not forward
## raw engine output, network addresses, page titles or account fields.
const Log := preload("res://scripts/diagnostic_log.gd")
const I18n := preload("res://scripts/i18n.gd")
# Text is kept only under these keys, and only when it is a fixed token of ours
# or one of the application's own messages. Titles, addresses and server
# replies match neither.
const WORDS := ["reason","stage","code","state","error","backend","model","kind","phase","route",
	"category","operation","mode","provider","sync","direction","step","input","outcome"]
# Numbers can still identify somebody.
const PRIVATE := ["id","uid","key","token","user","account","port","ip","host","serial","hash","code","pin","phone","title","name"]
static var _messages := {}

static func _message(text: String) -> String:
	if _messages.is_empty():
		for table: Dictionary in I18n.translations.values():
			for english in table:
				if english.contains("%") or english.contains("{"): continue
				_messages[english] = english
				_messages[str(table[english])] = english
	return str(_messages.get(text,""))

static func _token(text: String) -> bool:
	if text.length()>48 or text.is_empty() or not text.is_valid_identifier(): return false
	# snake_case, CONSTANT_CASE or one lower-case word
	return text==text.to_lower() or (text==text.to_upper() and text.contains("_"))

static func scrub(value: Variant,key := "",depth := 0) -> Variant:
	if value is bool: return value
	if value is int or value is float: return value if is_finite(float(value)) else null
	if value is String or value is StringName:
		var text := str(value)
		if key not in WORDS: return null
		if _token(text): return text
		var known := _message(text)
		return known if not known.is_empty() else null
	if value is Vector2i or value is Vector2: return [value.x,value.y]
	if value is Array:
		if value.size()>8 or not value.all(func(n): return n is bool or n is int or n is float): return null
		return value
	if value is Dictionary and depth<3:
		var out := {}
		for name in value:
			var label := str(name)
			if not label.is_valid_identifier() or label!=label.to_lower() or label.length()>40: continue
			var hidden: bool = Array(label.split("_")).any(func(part): return part in PRIVATE)
			if hidden and label not in ["session_id","error_code","code"]: continue
			var kept: Variant = scrub(value[name],label,depth+1)
			if kept!=null and not (kept is Dictionary and kept.is_empty()): out[label] = kept
		return out
	return null

static func _events(full: bool) -> PackedStringArray:
	var limit := 5000 if full else 350
	# Only the newest lines are parsed: both files together can hold 8 MB.
	var raw := PackedStringArray()
	for path in [Log.path,Log.rotated_path]:
		if raw.size()>=limit: break
		var text := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
		var part := text.split("\n",false)
		raw = part.slice(maxi(0,part.size()-limit+raw.size()))+raw
	var lines := PackedStringArray()
	var json := JSON.new()
	for line in raw:
		var event: Variant = json.data if json.parse(line)==OK else null
		if not event is Dictionary or not event.get("event") is String: continue
		var name := str(event.event).left(80)
		if not name.replace(".","_").is_valid_identifier(): continue
		var details: Dictionary = scrub(event.details) if event.get("details") is Dictionary else {}
		lines.append(JSON.stringify({"time":int(event.get("unix_seconds",0)),"event":name,"data":details}))
	return lines

static func _warnings() -> PackedStringArray:
	var out := PackedStringArray()
	var file := FileAccess.open("user://pcvr.log",FileAccess.READ)
	if not file: return out
	file.seek(maxi(0,file.get_length()-512*1024))
	# The engine names its own source line below a message. Neither part of it
	# can hold user input.
	var place := RegEx.create_from_string("^\\s+at: [\\w:.~<>@ ]*\\(((?:res://)?[\\w/]+\\.(?:gd|cpp|h|inc|gdshader):\\d+)\\)\\s*$")
	var fresh := false
	while file.get_position()<file.get_length():
		var line := file.get_line()
		if fresh:
			fresh = false
			var at := place.search(line)
			if at:
				out[-1] += " · "+at.get_string(1)
				continue
		if not line.begins_with("ERROR:") and not line.begins_with("WARNING:") and not line.begins_with("SCRIPT ERROR:"): continue
		var message := line.split(":",true,1)[1].strip_edges()
		# Group by source and known engine subsystem, without retaining user input.
		var category := line.get_slice(":",0)
		for token in ["OpenXR","Vulkan","WebView2","Layered fill","shader","OpenGL","FFmpeg","DirectML","PCVR","Audio","Texture","Parse Error"]:
			if message.contains(token): category += " · "+token; break
		out.append(category)
		fresh = true
	return out.slice(maxi(0,out.size()-100))

# What the player is doing now. Only shapes, formats, rates and fixed states.
static func session(owner: Node) -> Dictionary:
	var out := {}
	var video: Node = owner.get("video") if owner else null
	if video:
		var media: Dictionary = {"state":video.media.state,"error":video.media.error,"format":{},"playback":{}}
		for field in ["width","height","fps","rotation","hdr","bitrate"]:
			if video.media.format.has(field): media.format[field] = video.media.format[field]
		for field in ["buffering","hardware","depth_error","alpha_error"]:
			if video.media.playback.has(field): media.playback[field] = video.media.playback[field]
		var texture: Texture2D = video._desktop_texture
		if texture:
			for field in ["d3d11","gpu","present_us","decode_us","read_us","reuse_us","busy","switches","drains","dolby_profile","dolby_layer","fel"]:
				if texture.has_meta("pcvr_"+field): media[field] = texture.get_meta("pcvr_"+field)
		media.merge({"geometry":video.geometry,"stereo_sbs":video.stereo_sbs,"top_bottom":video.top_bottom,
			"depth":video.depth_requested,"depth_on":video.depth_enabled,"alpha":video.alpha_requested,"alpha_on":video.alpha_enabled,
			"suspended":video._suspended,"seeking":video.control.in_flight!=0,"duration_ms":video.control.duration_ms})
		var worker: Object = video.vision.worker
		media.inference = {"backend":str(video.vision._live().backend).to_lower(),"completed":video.vision.completed,"cpu_only":worker.force_cpu}
		# How a cut-out film is drawn: its edge, its screen and what stands around both.
		if video.alpha_requested or video.packed_mask_on() or video.chroma.wanted():
			media.cutout = {"model":video.vision.matte_model,"size":video.vision.matte_size,"edge":[video.alpha_edge.x,video.alpha_edge.y],"packed":video.packed_mask_on(),
				"key":video.chroma.wanted(),"curve":video.screen_curve,"quality":video.picture_quality,"warped":video._binding.warped,"over_scene":video._cinema_alpha_overlay,
				"surround":video.panel!=null and video.panel.has_node("ScreenSurround"),"room":owner.get("key_room")!=null and owner.key_room.shown,"scene":str(owner.background.choice) if owner.get("background") else ""}
		out.video = media
		var files: Node = video.sources
		if is_instance_valid(files) and files.get("pc_web"):
			var web: Object = files.pc_web
			out.web = {"active":web.active,"hidden":web.hidden,"frames":web.frame_number,"capture":web.capture_stats.duplicate(),
				"state":"loading" if web.state.get("loading",false) else "ready","tabs":web.state.get("tab_list",[]).size(),"windows":files.pc_windows.ids().size(),
				"error":web.state.get("error",""),"reason":web.state.get("error_reason",""),"http_status":web.state.get("http_status",0)}
		if is_instance_valid(files) and files.get("_index"): out.library = files._index.status()
	return scrub(out)

static func summary() -> Dictionary:
	var out := {"engine":Engine.get_version_info().string,"gpu":RenderingServer.get_video_adapter_name(),
		"driver":RenderingServer.get_video_adapter_vendor(),"renderer":RenderingServer.get_current_rendering_method(),
		"version":ProjectSettings.get_setting("application/config/version"),"windows":OS.get_version(),"language":I18n.language,"system_locale":OS.get_locale(),
		"cpu":OS.get_processor_name(),"threads":OS.get_processor_count(),"memory_mb":int(OS.get_memory_info().get("physical",0))/1048576,
		"video_memory_mb":int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))/1048576,
		"fps":Engine.get_frames_per_second(),"uptime_s":Time.get_ticks_msec()/1000,"xr":XRServer.primary_interface!=null}
	var xr: XRInterface = XRServer.primary_interface
	if xr:
		var info := xr.get_system_info()
		out.runtime = str(info.get("XRRuntimeName","")).left(80)
		out.runtime_version = str(info.get("XRRuntimeVersion","")).left(40)
		out.eye = [int(xr.get_render_target_size().x),int(xr.get_render_target_size().y)]
		if xr.has_method("get_display_refresh_rate"): out.refresh = xr.get_display_refresh_rate()
	return out

static func collect(action: String,full: bool,owner: Node = null) -> Dictionary:
	var warnings := _warnings()
	if action=="recent": return {"action":"recent","ok":true,"lines":warnings.slice(maxi(0,warnings.size()-12))}
	var reply := {"action":"save","ok":false}
	var dest := "user://Thru3D-PCVR-%s-%s.zip"%[Time.get_datetime_string_from_system().replace(":",""),Time.get_ticks_usec()]
	var zip := ZIPPacker.new()
	if zip.open(dest)!=OK: return reply
	var files := {"system.json":JSON.stringify(summary()),"session.json":JSON.stringify(session(owner)),"events.jsonl":"\n".join(_events(full)),"warnings.txt":"\n".join(warnings)}
	var ok := true
	for name in files:
		if zip.start_file(name)!=OK or zip.write_file(str(files[name]).to_utf8_buffer())!=OK or zip.close_file()!=OK:
			ok = false
			break
	reply.ok = zip.close()==OK and ok
	reply.path = ProjectSettings.globalize_path(dest)
	return reply
