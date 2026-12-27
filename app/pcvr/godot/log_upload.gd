extends Node
## Optional report delivery. Public builds have no destination until a maintainer supplies one.
const Diagnostics := preload("res://pcvr/diagnostics.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const MAX_BYTES := 4*1024*1024
const PACKAGE := "com.wapok.thru3d.pcvr"
static var endpoint := ""
static var timeout_seconds := 45.0

# The page fields come from web_browser_panel.failure_page, which already drops
# sign-in parts, private servers and unknown query values. The browser's tip
# tells the user that they are included. File names in it are masked as
# DiagnosticLogs.redact does on the headset.
const PAGE := ["site","page"]

const MEDIA := "mp4|mkv|mov|avi|wmv|ts|m2ts|mts|iso|webm|flv|rmvb|m4v|insv|lrv|osv|m3u8|mpd|jpe?g|png|hei[cf]|webp|gif|avifs?|bmp|tiff?|pdf|cb[zr]|zip|rar|7z|epub|srt|ass|ssa|vtt|sup|aac|mp3|m4a|flac|wav|ogg|opus|mka|ac3|eac3|dts"
static func mask(text: String) -> String:
	text = RegEx.create_from_string("(?i)([/\\\\]|^)[^/\\\\\\n\"'<>]{1,200}\\.(%s)\\b"%MEDIA).sub(text,"$1***.$2",true)
	return RegEx.create_from_string("[A-Za-z0-9._%+-]+(?:@|%40)[A-Za-z0-9.-]+\\.[A-Za-z]{2,}").sub(text,"***",true)

static func report_line(report: Dictionary) -> String:
	var out: Dictionary = Diagnostics.scrub(report)
	var category := str(report.get("category",""))
	out.category = category if _word(category) else "other"
	# Fixed words of ours that the event rules do not list.
	for key in ["source","trigger","entry","error_code"]:
		if report.get(key) is String and Diagnostics._token(report[key]): out[key] = report[key]
	for key in PAGE:
		if report.get(key) is String: out[key] = mask(str(report[key]).strip_escapes().left(300))
	if report.get("page_params") is Dictionary:
		out.page_params = {}
		for key in report.page_params: out.page_params[str(key).left(16)] = str(report.page_params[key]).strip_escapes().left(64)
	# The user typed this one for the developer.
	out.note = mask(str(report.get("note","")).strip_escapes().left(200))
	return "Report: "+JSON.stringify(out)

static func _word(text: String) -> bool:
	return not text.is_empty() and text.length()<=32 and text==text.to_lower() and text.is_valid_identifier()

## Reading and masking the log runs on a worker: a full one takes long enough to
## be seen in the headset.
func compose(report: Dictionary,full: bool,owner: Node) -> String:
	var head := _head(report,full,owner)
	Diagnostics._message("") # built once, before the worker reads it
	var done := {}
	var job := WorkerThreadPool.add_task(func(): done.text = _tail(full),false,"PCVR log")
	while not WorkerThreadPool.is_task_completed(job): await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(job)
	return head+str(done.get("text",""))

static func _tail(full: bool) -> String:
	var lines := Diagnostics._events(full)
	lines.append("== Engine warnings ==")
	lines.append_array(Diagnostics._warnings())
	return "\n".join(lines)+"\n"

static func _head(report: Dictionary,full: bool,owner: Node) -> String:
	var summary: Dictionary = Diagnostics.summary()
	summary.debug = OS.is_debug_build()
	var lines := PackedStringArray([
		"Thru3D diagnostic log "+Time.get_datetime_string_from_system(false,true),
		"Device: PC %s · Windows %s"%[str(summary.cpu).strip_edges(),str(summary.windows)],
		"App: %s %s (versionCode=0)"%[PACKAGE,str(summary.version)],
		"Detail: "+("full" if full else "compact"),
		report_line(report),
		"Player: "+JSON.stringify(summary),
		"== PC session ==",
		JSON.stringify(Diagnostics.session(owner)),
		"== Recent events (all sessions, newest last) =="])
	return "\n".join(lines)+"\n"

## {"ok":true,"code":…} or {"ok":false,"error":reason}, in the shape of the Android plugin's answer.
func send(text: String) -> Dictionary:
	var answer := await _send(text)
	answer.action = "upload"
	if not answer.ok: Log.record("pcvr_log_upload",{"ok":false,"reason":answer.error})
	return answer

func _send(text: String) -> Dictionary:
	if endpoint.is_empty(): return {"ok":false,"error":"disabled"}
	var body := text.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP)
	if body.is_empty(): return {"ok":false,"error":"format"}
	if body.size()>MAX_BYTES: return {"ok":false,"error":"too_large"}
	var http := HTTPRequest.new()
	http.timeout = timeout_seconds
	http.use_threads = true
	http.max_redirects = 0
	http.body_size_limit = 64*1024
	add_child(http)
	var app := "%s %s"%[PACKAGE,str(ProjectSettings.get_setting("application/config/version",""))]
	var headers := PackedStringArray(["Content-Type: application/gzip","X-Thru3D-App: "+app])
	var category := RegEx.create_from_string("(?m)^Report: .*\"category\":\"([a-z_]{1,32})\"").search(text)
	if category: headers.append("X-Thru3D-Category: "+category.get_string(1))
	if http.request_raw(endpoint,headers,HTTPClient.METHOD_POST,body)!=OK:
		http.queue_free()
		return {"ok":false,"error":"connection"}
	var reply: Array = await http.request_completed
	http.queue_free()
	if reply[0]!=HTTPRequest.RESULT_SUCCESS:
		return {"ok":false,"error":{HTTPRequest.RESULT_CANT_RESOLVE:"dns",HTTPRequest.RESULT_TIMEOUT:"timeout",
			HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:"tls"}.get(reply[0],"connection")}
	var json := JSON.new()
	var data: Dictionary = json.data if json.parse((reply[3] as PackedByteArray).get_string_from_utf8())==OK and json.data is Dictionary else {}
	if reply[1]<200 or reply[1]>299:
		var reason := str(data.get("error",""))
		return {"ok":false,"error":reason if _word(reason) else "http_%d"%reply[1]}
	var code := str(data.get("code",""))
	if not RegEx.create_from_string("^[A-Z0-9]{6,12}$").search(code): return {"ok":false,"error":"bad_reply"}
	return {"ok":true,"code":code}
