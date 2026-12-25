extends SceneTree
## The optional speech model through the whole app: what the choice says while the download connects, while
## it runs slowly and after no site answered, and what a report says about it. Serves its own bytes.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Live := preload("res://scripts/live_interpretation.gd")
const Files := preload("res://pcvr/files.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var checks := 0
var failures := 0
var server := TCPServer.new()
var peers: Array = []
var sending := false
var sent := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_DOWNLOAD "+label)

func _initialize() -> void: run.call_deferred()

## A site that says how long the model is and then sends as much as it is told to.
func serve() -> void:
	while server.is_connection_available(): peers.append({"peer":server.take_connection(),"asked":"","open":false})
	for one: Dictionary in peers:
		var peer: StreamPeerTCP = one.peer
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: continue
		if peer.get_available_bytes()>0: one.asked += peer.get_utf8_string(peer.get_available_bytes())
		if not one.open and one.asked.contains("\r\n\r\n") and sending:
			one.open = true
			peer.put_data(("HTTP/1.1 200 OK\r\nContent-Length: %d\r\n\r\n" % Live.Model.FILES[0].bytes).to_utf8_buffer())
		if one.open and sending:
			var piece := PackedByteArray()
			piece.resize(16384)
			if peer.put_data(piece)==OK: sent += piece.size()

func until(rule: Callable,limit := 9000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end:
		serve()
		await process_frame
	return rule.call()

func label(app: Node) -> String:
	return str(Live.model_choices(app.video.listening.model_state())[0].label)

func run() -> void:
	server.listen(0,"127.0.0.1")
	var app := Harness.new()
	app.settings_path = "user://pcvr-download-test.cfg"
	root.add_child(app)
	current_scene = app
	Privacy.mode = Privacy.ALL
	var speech = app.video.listening
	var live: Node = speech.model
	check(live!=null and live.is_inside_tree(),"Downloader in the app")
	check(live._pc_kind=="listening_model.gd","Downloader knows itself: "+live._pc_kind)
	check(live.remove(),"Start without a model")
	speech._refresh_installation()
	var site := ["127.0.0.1",server.get_local_port(),false,"/"]
	live.sites = [site]
	live.retry_wait_ms = 100
	app._show_recent_menu()
	# The page a viewer has open meanwhile. What it says is read off the page itself.
	var menu: Node = app.recent_menu
	menu.section = menu.Section.TOOLBOX
	menu._load_section()
	menu.translation_settings.open()
	menu.translation_settings.show_page("model")
	var page := func() -> String: return str(menu.rows[0].get("title","")) if not menu.rows.is_empty() else ""
	app._on_setting_changed("listening_model","sensevoice")
	check(speech._action=="confirm","Asks first")
	app._on_setting_changed("listening_model","install")
	check(await until(func(): return live.busy() and not peers.is_empty() and peers[0].asked.contains("GET ")),"Asked the site")
	print("PCVR_DOWNLOAD waiting: ",label(app))
	check(not label(app).contains("%"),"Nothing has come: "+label(app))
	sending = true
	check(await until(func(): return label(app).contains("MB")),"Shows what has come: "+label(app))
	var first := label(app)
	check(first.begins_with("0%"),"Still less than one per cent: "+first)
	check(await until(func(): return label(app)!=first),"Moves below one per cent: "+label(app))
	print("PCVR_DOWNLOAD running: ",first," then ",label(app)," sent=",sent)
	check(await until(func(): return live.percent()>=1,20000),"Reaches one per cent")
	print("PCVR_DOWNLOAD later: ",label(app))
	check(await until(func(): return page.call().contains("MB"),4000),"The page moves too: "+page.call())
	print("PCVR_DOWNLOAD page: ",page.call()," while ",label(app))
	# The same in the settings and in the player's own panel.
	menu.translation_settings.leave()
	menu.section = menu.Section.SETTINGS
	menu.open_settings_page("listening")
	var row := func() -> String:
		for item in menu.rows: if item.get("key")=="listening_model": return str(item.choices[0].label)
		return ""
	var told_before: String = row.call()
	check(told_before.contains("MB"),"Settings show it: "+told_before)
	check(await until(func(): return row.call()!=told_before,4000),"Settings move: "+row.call())
	menu.dismiss()
	check(app.video.open_local(Files.video_uri(OS.get_cmdline_user_args()[0]),"Movie.mp4"),"Open a film meanwhile")
	check(await until(func(): return app.video._frame_ready),"Film runs")
	app._show_player_menu()
	app.player_menu.section = 0
	app.player_menu._subtitle_open = true
	app.player_menu.refresh()
	var bar: String = app.player_menu._bar_key()
	check(bar.contains("MB"),"Player's panel shows it")
	check(await until(func(): return app.player_menu._state.get("listening_model_note","")!="" and app.player_menu._bar_key()!=bar,4000),"Player's panel moves")
	print("PCVR_DOWNLOAD settings: ",told_before," then ",row.call()," player: ",app.player_menu._state.get("listening_model_note",""))
	app._on_setting_changed("listening_model","stop")
	check(await until(func(): return not live.busy()),"Stops")
	check(await until(func(): return label(app).contains("Moonshine")),"Choice is back: "+label(app))

	# No site at all: an address nobody has, then one that refuses.
	sending = false
	server.stop()
	var began := Time.get_ticks_msec()
	var lost := HTTPClient.new()
	lost.connect_to_host("10.255.255.1",80)
	while lost.get_status()==HTTPClient.STATUS_CONNECTING or lost.get_status()==HTTPClient.STATUS_RESOLVING:
		lost.poll()
		await process_frame
		if Time.get_ticks_msec()-began>12000: break
	var took := Time.get_ticks_msec()-began
	print("PCVR_DOWNLOAD silent address given up after ",took," ms")
	check(took<8000 and took<live.connect_ms/3,"Time is left for the other addresses of a site")
	live.sites = [["127.0.0.1",1,false,"/"]]
	app._on_setting_changed("listening_model","sensevoice")
	app._on_setting_changed("listening_model","install")
	check(await until(func(): return speech._action=="failed",30000),"Says that it failed")
	print("PCVR_DOWNLOAD failed: ",Live.model_title(speech.model_state())," / ",label(app))
	var told := FileAccess.get_file_as_string(Log.path) if Log.path!="" else ""
	var lines := Array(told.split("\n")).filter(func(line): return line.contains("pcvr_download"))
	for line: String in lines.slice(-3): print("PCVR_DOWNLOAD log ",line.right(230))
	check(lines.any(func(line): return line.contains("127.0.0.1") and line.contains("detail")),"A report names the site and the reason")
	check(lines.any(func(line): return line.contains("\"state\":\"failed\"") and line.contains("listening_model")),"A report has the end")
	live.remove()
	for one: Dictionary in peers: one.peer.disconnect_from_host()

	# A site this PC cannot reach by itself, and a proxy that other programs use.
	const Proxy := preload("res://pcvr/system_proxy.gd")
	var set_in_windows: String = ClassDB.class_call_static("PcvrStorage","system_proxy","example.com")
	check(set_in_windows.is_empty() or int(set_in_windows.get_slice(":",set_in_windows.get_slice_count(":")-1))>0,"Windows' own setting is read")
	print("PCVR_DOWNLOAD Windows proxy set: ",not set_in_windows.is_empty())
	peers.clear()
	server.listen(0,"127.0.0.1")
	Proxy.known["127.0.0.1"] = ["http://127.0.0.1:%d"%server.get_local_port(),Time.get_ticks_msec()]
	live.sites = [["127.0.0.1",1,true,"/"]]
	app._on_setting_changed("listening_model","sensevoice")
	app._on_setting_changed("listening_model","install")
	check(await until(func(): return peers.any(func(one): return one.asked.begins_with("CONNECT 127.0.0.1:1 ")),20000),"The second time round goes through the proxy")
	app._on_setting_changed("listening_model","stop")
	for one: Dictionary in peers: one.peer.disconnect_from_host()
	check(await until(func(): return not live.busy(),15000),"Stops there too")
	live.remove()
	print("PCVR_TEST checks=%d failed=%s" % [checks,failures>0])
	app.queue_free()
	for i in 5: await process_frame
	quit(1 if failures else 0)
