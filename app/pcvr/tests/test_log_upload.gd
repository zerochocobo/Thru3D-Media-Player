extends SceneTree
## Uploading a report against a local inbox that keeps the rules of cloud/log-upload/src/index.js.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Upload := preload("res://pcvr/log_upload.gd")
var checks := 0
var failed := false
var inbox := TCPServer.new()
var peers := []
var received := []
var answer := [201,{"code":"ABCD2345"}]
var hold := false

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_LOG "+label)

func _initialize() -> void: run.call_deferred()

func serve() -> void:
	while inbox.is_connection_available(): peers.append({"socket":inbox.take_connection(),"data":PackedByteArray()})
	for peer in peers.duplicate():
		peer.socket.poll()
		var size: int = peer.socket.get_available_bytes()
		if size>0: peer.data.append_array(peer.socket.get_data(size)[1])
		var head_end := -1
		for i in mini(peer.data.size()-3,8192):
			if peer.data[i]==13 and peer.data[i+1]==10 and peer.data[i+2]==13 and peer.data[i+3]==10:
				head_end = i
				break
		if head_end<0 or hold: continue
		var head: String = peer.data.slice(0,head_end).get_string_from_ascii()
		var length := 0
		for line in head.split("\r\n"):
			if line.to_lower().begins_with("content-length:"): length = line.get_slice(":",1).to_int()
		var body: PackedByteArray = peer.data.slice(head_end+4)
		if length<=0 or body.size()<length: continue
		received.append({"head":head,"text":body.decompress_dynamic(8*1024*1024,FileAccess.COMPRESSION_GZIP).get_string_from_utf8(),"gzip":body[0]==0x1f and body[1]==0x8b})
		var reply := JSON.stringify(answer[1])
		peer.socket.put_data(("HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s"%[answer[0],reply.length(),reply]).to_utf8_buffer())
		peers.erase(peer)

func wait_for(test: Callable,ms := 8000) -> bool:
	var end := Time.get_ticks_msec()+ms
	while not test.call() and Time.get_ticks_msec()<end:
		serve()
		await process_frame
	return test.call()

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	check(inbox.listen(0,"127.0.0.1")==OK,"Local inbox")
	check(Upload.endpoint.is_empty(),"No upload destination in public builds")
	Upload.endpoint = "http://127.0.0.1:%d/v1/logs"%inbox.get_local_port()
	var app := Harness.new()
	app.settings_path = "user://log_upload.cfg"
	root.add_child(app)
	current_scene = app
	var state: Dictionary = app.diagnostic_state
	var menu: Node = app.recent_menu
	menu._diagnostic_expanded = true
	var keys := func() -> Array: return menu._diagnostic_rows(state).filter(preload("res://pcvr/capabilities.gd").supports_row).map(func(row): return row.get("setting",[]))
	var offered: Array = keys.call()
	check(["diagnostic_report",true] in offered and ["diagnostic_log","save"] in offered,"Upload and save are offered")
	check(["diagnostic_log","share"] not in offered,"No Wi-Fi sharing on a computer")
	app._on_setting_changed("diagnostic_report",true)
	app._on_setting_changed("diagnostic_log","upload")
	check(not state.has("busy"),"A problem type is needed")
	app._on_setting_changed("diagnostic_category","picture")
	app._on_setting_changed("diagnostic_note","left eye\nis dark")
	check(["diagnostic_log","upload"] in keys.call(),"Send row")
	preload("res://scripts/diagnostic_log.gd").record("media_failed",{"code":"MPV_READ_STALL","source":"TEST_SECRET.mp4","title":"TEST_SECRET","host_port":912345678})
	hold = true
	app._on_setting_changed("diagnostic_log","upload")
	check(state.get("busy")=="upload","Shows uploading")
	app._on_setting_changed("diagnostic_log","recent")
	check(state.get("busy")=="upload","Still uploading after reading the warnings")
	app._on_setting_changed("diagnostic_log","upload")
	hold = false
	check(await wait_for(func(): return state.get("code","")=="ABCD2345"),"Code shown "+str(state))
	check(not state.has("busy") and not state.has("category") and not state.has("note"),"The next report starts empty")
	check(received.size()==1,"One upload")
	var sent: Dictionary = received[0]
	check(sent.gzip and sent.text.begins_with("Thru3D diagnostic log "),"The inbox accepts it")
	check(sent.head.begins_with("POST /v1/logs ") and sent.head.contains("X-Thru3D-Category: picture") and sent.head.contains("X-Thru3D-App: com.wapok.thru3d.pcvr ") and sent.head.contains("application/gzip"),"Headers "+sent.head)
	check(sent.text.contains("\nDevice: PC ") and sent.text.contains("\nApp: com.wapok.thru3d.pcvr ") and sent.text.contains("\"note\":\"left eyeis dark\""),"Sender and note")
	check(sent.text.contains("media_failed") and sent.text.contains("MPV_READ_STALL") and not sent.text.contains("TEST_SECRET") and not sent.text.contains("912345678"),"Masked events")
	var copy := FileAccess.open("user://log_upload.txt",FileAccess.WRITE)
	copy.store_string(sent.text)
	copy.close()
	answer = [429,{"error":"rate_limited"}]
	app._on_setting_changed("diagnostic_category","web")
	app._on_setting_changed("diagnostic_log","upload")
	check(await wait_for(func(): return state.has("upload_error")),"Refusal arrives")
	check(state.upload_error==preload("res://scripts/i18n.gd").t("Too many uploads, try again later") and state.get("category")=="web","A refused report keeps its choices")
	# One tap from a failure.
	answer = [201,{"code":"QUICK234"}]
	var report := {"category":"web","trigger":"web_beta","stage":"handoff","error_code":"unknown","site":"example.com",
		"page":"https://example.com/watch","page_params":{"v":"abc"},"error":"TEST_SECRET free text","token":"TEST_SECRET"}
	app.quick_diagnostic("web:1","upload",report)
	app.quick_diagnostic("web:1","upload",report)
	check(await wait_for(func(): return app.quick_upload.get("code","")=="QUICK234"),"Quick code "+str(app.quick_upload))
	check(received.size()==3 and menu.diagnostic_quick.get("code","")=="QUICK234","One log per failure, shared with the browser")
	var line: String = Array(received[2].text.split("\n")).filter(func(row): return row.begins_with("Report: "))[0]
	var parsed: Dictionary = JSON.parse_string(line.trim_prefix("Report: "))
	check(parsed.trigger=="web_beta" and parsed.site=="example.com" and parsed.page_params.v=="abc" and parsed.stage=="handoff" and not line.contains("TEST_SECRET"),"Failure in the report "+line)
	hold = true
	app.quick_diagnostic("web:2","upload",report)
	app.quick_diagnostic("web:3","save",report)
	check(app.quick_upload.has("path") and FileAccess.file_exists(str(app.quick_upload.path)),"Save for a newer failure")
	hold = false
	check(await wait_for(func(): return received.size()==4),"Older upload ends")
	for i in 20:
		serve()
		await process_frame
	check(not app.quick_upload.has("code") and app.quick_upload.identity=="web:3" and app._diagnostic_origins.is_empty(),"A late answer leaves the newer failure alone")
	answer = [200,{"code":"bad code"}]
	app.quick_diagnostic("web:4","upload",report)
	check(await wait_for(func(): return app.quick_upload.has("error")),"Bad reply is a failure")
	check(Upload.mask("https://site.com/v/Some.Movie.mp4")=="https://site.com/v/***.mp4" and Upload.mask("https://site.com/u/me%40mail.com/x")=="https://site.com/u/***/x" \
		and Upload.mask("https://example.com/watch")=="https://example.com/watch" and Upload.mask("My Film.mkv 看不了")=="***.mkv 看不了","File names and addresses are masked")
	# A long log keeps its newest events and leaves the picture running.
	var log_file := preload("res://scripts/diagnostic_log.gd")
	var long := FileAccess.open(log_file.path,FileAccess.READ_WRITE)
	long.seek_end()
	for i in 12000: long.store_line(JSON.stringify({"event":"filler_%d"%i,"unix_seconds":1,"details":{"state":"ready","size":[1920,1080],"stats":{"a":i,"b":2.5,"title":"TEST_SECRET"}}}))
	long.close()
	log_file.record("newest_event",{})
	var began := Time.get_ticks_msec()
	var before := began
	var longest := 0
	answer = [201,{"code":"LNGL2345"}]
	app._on_setting_changed("diagnostic_detail",true)
	app._on_setting_changed("diagnostic_category","other")
	app._on_setting_changed("diagnostic_log","upload")
	while state.get("code","")!="LNGL2345" and Time.get_ticks_msec()-began<15000:
		longest = maxi(longest,Time.get_ticks_msec()-before)
		before = Time.get_ticks_msec()
		serve()
		await process_frame
	var tail: String = received[-1].text
	check(state.get("code","")=="LNGL2345" and tail.contains("Detail: full") and tail.contains("newest_event") and tail.contains("filler_11999") and not tail.contains("filler_1000\"") and not tail.contains("TEST_SECRET"),"Full log keeps the newest events")
	print("PCVR_LOG full_ms=%d longest_frame_ms=%d bytes=%d"%[Time.get_ticks_msec()-began,longest,tail.length()])
	inbox.stop()
	Upload.timeout_seconds = 3.0 # Windows keeps trying a closed port for a while
	app.quick_diagnostic("web:5","upload",report)
	check(await wait_for(func(): return app.quick_upload.has("error")),"Unreachable inbox is a failure")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=%d failed=%s"%[checks,failed])
	quit(1 if failed else 0)
