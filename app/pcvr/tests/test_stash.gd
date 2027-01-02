extends SceneTree
## A Stash server through PC's own sign-in, lists and player: the scene's own file, then its other one, which is lent
## the primary place and gives it back. tools/pcvr/test_stash.py is the server and checks what reached it.
const Network := preload("res://pcvr/network.gd")
var net := Network.new()
var player := preload("res://pcvr/video.gd").new()
var responses := {}
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,reason: String) -> void:
	if ok: return
	failures += 1
	push_error("PCVR_STASH "+reason)

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

func ask(body: Dictionary) -> Dictionary:
	var id: int = net.media_server_request(JSON.stringify(body))
	check(await until(func(): return responses.has(id)),"No answer to "+str(body.get("action")))
	return responses.get(id,{})

func login(port: String,key: String) -> String:
	var session: int = net.account_open("server","stash","","{}")
	for pair in [["name","Stash"],["host","127.0.0.1"],["port",port],["password",key]]: net.account_input(session,pair[0],"replace",pair[1])
	net.account_action(session,"save_server","{}")
	await until(func(): return not JSON.parse_string(net.account_snapshot(session)).busy)
	var state: Dictionary = JSON.parse_string(net.account_snapshot(session))
	net.account_cancel(session)
	if state.state!="done": print("PCVR_STASH login ",state.get("error",""))
	for row in JSON.parse_string(net.account_list("server")):
		if row.provider=="stash": return row.id
	return ""

func play(uri: String) -> void:
	check(player.open_library(uri,"Trip",{},true),"Opens "+uri.get_slice("?",1))
	check(await until(func(): return not player._opening and not player._candidate and player._desktop_texture!=null),"Plays "+uri.get_slice("?",1)+" "+str(player.picker_error))
	var at := func() -> int: return int(player._desktop_texture.get_meta("pcvr_pts_ms",-1)) if player._desktop_texture else -1
	await until(func(): return at.call()>2500,8000)
	check(at.call()>2000,"Goes on "+str(at.call()))
	player.close_video()
	await until(func(): return not net._sending and net._reports.is_empty(),8000)

func run() -> void:
	var port: String = OS.get_cmdline_user_args()[0]
	net.catalog = "user://test-"+net._id()+".bin"
	root.add_child(net)
	net.media_list.connect(func(id,raw): responses[id] = JSON.parse_string(raw))
	root.add_child(player)
	player.sources = net
	player.audio_muted = true
	net.set_media_server_report_interval(5000)
	check(player._load_decoder(),"PC extension")
	check((await login(port,"wrong")).is_empty(),"A wrong key is not saved")
	var id := await login(port,OS.get_cmdline_user_args()[1])
	check(not id.is_empty(),"Signed in")
	if not id.is_empty():
		var home := await ask({"server_id":id,"generation":1,"action":"home"})
		check(home.get("state")=="ready" and home.capabilities.get("favorite_people",false),"Home "+str(home).left(300))
		var listed := await ask({"server_id":id,"generation":1,"action":"browse","q":"","page":1,"library_id":"","all_libraries":true})
		check(listed.get("entries",[]).size()==1,"One scene, its two files of one length being one film "+str(listed).left(300))
		var detail: Dictionary = (await ask({"server_id":id,"generation":1,"action":"detail","scene_id":"4"})).get("detail",{})
		var files: Array = detail.get("parts",detail.get("versions",[]))
		check(files.size()==2,"Both are offered "+str(detail.keys()))
		var uri := "medialib://%s/scene/4" % id
		await play(uri)
		check(net._loans.is_empty(),"The scene's own file needs nothing")
		await play(uri+"?source=12")
		check(net._loans.size()==1 and net._loans.values()[0].own=="11" and net._loans.values()[0].shown=="12","The other file is lent the place "+str(net._loans))
		for loan in net._loans.values(): loan.at = int(loan.at)-30000
		net.film_playing("")
		check(await until(func(): return net._loans.is_empty() and net._pending.is_empty(),12000),"Given back")
		await until(func(): return false,1500)
	player.queue_free()
	net.queue_free()
	await process_frame
	await process_frame
	if failures==0: print("PCVR_STASH_OK")
	quit(1 if failures else 0)
