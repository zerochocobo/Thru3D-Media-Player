extends SceneTree
## Several browser windows through the whole app and the shared window scripts: opening, input, one sign-in for all,
## moving and joining tabs, a page that hangs, and closing in any order. Real browser processes over local pages.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failures := 0
var http := TCPServer.new()
var peers := []
var app: Node
var files: Node
var web: Object
var browser: RefCounted
var requests := {}

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_WEB_WINDOWS "+label)

func _process(_delta: float) -> bool:
	while http.is_listening() and http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()<=0: continue
		var asked := peer.get_utf8_string(peer.get_available_bytes())
		var name := asked.get_slice(" ",1).trim_prefix("/")
		requests[name] = requests.get(name,0)+1
		if name=="sample.mp4":
			var film := FileAccess.get_file_as_bytes(OS.get_cmdline_user_args()[0])
			peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: video/mp4\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%film.size()).to_utf8_buffer())
			peer.put_data(film)
			peer.disconnect_from_host()
			peers.erase(peer)
			continue
		var page := "<!doctype html><title>%s</title><style>body{margin:0;min-height:100vh;background:%s}</style><body onclick=\"document.title='%s clicked'\"><div id=t style='width:60vw;height:60vh'></div>"%[name,
			{"one":"#1273d1","two":"#be4805","three":"#128a3a"}.get(name,"#777"),name]
		page += "<script>let n=0;function u(){document.getElementById('t').style.background='hsl('+(n+=9)%360+',90%,50%)';requestAnimationFrame(u)}u();"
		if name=="one": page += "document.cookie='visitor=yes;max-age=600';"
		if name=="two": page += "document.title='two '+(document.cookie.includes('visitor=yes')?'known':'unknown');"
		if name=="stuck": page += "setTimeout(()=>{document.title='stuck now';setTimeout(()=>{for(;;);},300)},300);"
		page += "</script>"
		if name=="watch": page = "<!doctype html><title>watch</title><video autoplay muted loop controls src=/sample.mp4 style='width:90vw;height:90vh'></video>"
		peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[page.length(),page]).to_utf8_buffer())
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func until(rule: Callable,ms := 15000) -> bool:
	var end := Time.get_ticks_msec()+ms
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func at(name: String) -> String: return "http://127.0.0.1:%d/%s"%[http.get_local_port(),name]
func title(id: int) -> String: return str(web.page(id).state.get("title","")) if web.shown(id) else ""
func drawn(id: int) -> int: return web.page(id).frame_number
func say(q: Dictionary) -> void: files.web_browser_command(JSON.stringify(q))
func told() -> Dictionary: return JSON.parse_string(files.web_browser_status())
func moving(id: int,ms := 6000) -> bool:
	var from := drawn(id)
	return await until(func(): return drawn(id)>from+5,ms)
func on_show(id: int) -> bool:
	return browser.windows.has(id) and browser.windows[id].visible and browser.windows[id].surface.hole.visible \
		and browser.windows[id].surface.page.get_shader_parameter("page")==web.page(id).frame

func run() -> void:
	http.listen(0,"127.0.0.1")
	app = Harness.new()
	app.settings_path = "user://web-windows-%d.cfg"%Time.get_ticks_usec()
	root.add_child(app)
	current_scene = app
	app._show_recent_menu()
	var library: Node = app.recent_menu
	files = library.platform
	web = files.pc_windows
	browser = library.web_browser
	files.set_playback_privacy("all",false)
	library._activate(library.NAV_BASE+library.Section.WEB)
	library.web_video.address = at("one")
	check(library.web_video.home.action(library.web_video.home.BASE+1),"Address accepted")
	check(await until(func(): return title(1)=="one" and web.page(1).frame!=null,25000),"First window's page")
	check(not told().has("windows") and int(told().max_windows)==4,"One window is told as before")

	say({"action":"new_window","window":1})
	check(await until(func(): return web.ids()==[1,2] and told().get("windows",[]).size()==2),"A second window")
	check(web.focused==2 and int(told().focused_window)==2 and told().start_page,"It is in front with a start page")
	check(await until(func(): return browser.windows.has(2) and browser.windows[2].visible,5000),"Drawn by the shared script")
	files.web_browser_navigate(at("two"))
	check(await until(func(): return title(2).begins_with("two") and web.page(2).frame!=null,20000),"Its own page")
	check(title(2)=="two known","Signed in where the first window is: "+title(2))
	check(title(1)=="one","The first window keeps its page")
	check(await until(func(): return on_show(1) and on_show(2),5000),"Each surface shows its own page")
	var began := Time.get_ticks_msec()
	var from := [drawn(1),drawn(2)]
	await create_timer(3.0).timeout
	var each := [1000.0*(drawn(1)-from[0])/(Time.get_ticks_msec()-began),1000.0*(drawn(2)-from[1])/(Time.get_ticks_msec()-began)]
	print("PCVR_WEB_WINDOWS pictures a second ",each)
	check(each[0]>3 and each[1]>3,"Both pages move")

	for op in ["move","down","up"]: files.web_browser_window_pointer(1,op,0.9,0.9,0.0)
	check(web.focused==1,"A press brings a window to the front")
	check(await until(func(): return title(1)=="one clicked",6000) and title(2)=="two known","Only the pressed page is clicked: "+title(1)+" / "+title(2))
	files.web_browser_window_pointer(2,"move",0.5,0.5,0.0)
	check(web.focused==1,"Passing over does not")

	# An effect belongs to one window.
	var second: Node = browser.windows[2]
	second._activate(browser.BASE+16)
	check(await until(func(): return second.depth.state=="ready" and second.surface.page.get_shader_parameter("stereo"),30000),"3D in the second window: "+second.depth.state)
	check(not browser.windows[1].depth.enabled and not browser.windows[1].surface.page.get_shader_parameter("stereo") and await moving(1),"The first stays flat")
	second._activate(browser.BASE+16)

	# A film of the second window goes to the player; the first window stays where it is.
	say({"action":"focus","window":2})
	files.web_browser_navigate(at("watch"))
	check(await until(func(): return title(2)=="watch" and browser.data.get("pc_media",false),15000),"A page with a film")
	var paused := func(yes: bool) -> bool:
		var rows: Array = web.page(2).state.get("videos",[])
		return rows.size()==1 and rows[0].playing!=yes
	second._activate(browser.BASE+18)
	check(await until(func(): return app.video._frame_ready and app.video._web_handoff,12000),"The player has it")
	check(paused.call(true) and web.ids()==[1,2] and not web.page(1).paused and on_show(1),"Its page waits, the other window goes on")
	app._close_current_media()
	check(await until(func(): return browser.playback_return.is_empty() and web.ids()==[1,2] and paused.call(true) and on_show(1) and on_show(2) and title(2)=="watch",8000),"Back on its page, which waits: "+title(2))
	files.web_browser_navigate(at("two"))
	check(await until(func(): return title(2)=="two known",12000),"And on")
	files.web_browser_window_pointer(1,"down",0.5,0.95,0.0)
	files.web_browser_window_pointer(1,"cancel",0.5,0.95,0.0)

	say({"action":"new","window":1})
	check(await until(func(): return web.page(1).state.get("tab_list",[]).size()==2 and web.page(1).state.start_page),"A second tab")
	files.web_browser_navigate(at("three"))
	check(await until(func(): return title(1)=="three",12000),"Its page")
	var numbers: Array = told().tab_list.map(func(row): return int(row.id))
	check(numbers.size()==3 and numbers.all(func(n): return numbers.count(n)==1),"Tab numbers never meet "+str(numbers))
	var three := int(web.page(1).state.tab_id)
	say({"action":"move_tab","window":1,"tab":three,"destination":2})
	check(await until(func(): return web.page(2).state.get("tab_list",[]).size()==2 and web.page(1).state.get("tab_list",[]).size()==1),"The tab moves")
	check(await until(func(): return requests.get("three",0)==2 and title(1)=="one clicked",8000),"The old window shows its other tab as it was: "+title(1))
	check(title(2)=="two known" and web.focused==2,"What the other window shows stays on show")
	var there := func() -> Array: return told().tab_list.filter(func(row): return str(row.url)==at("three"))
	check(await until(func(): return there.call().size()==1,8000) and int(there.call()[0].window)==2,"Listed there")
	var moved: Array = there.call()
	say({"action":"detach","window":2,"tab":int(moved[0].id)})
	check(await until(func(): return web.ids()==[1,2,3] and title(3)=="three" and web.page(2).state.tab_list.size()==1,20000),"A tab becomes a window")
	check(await moving(3) and await until(func(): return on_show(3),5000),"Which is drawn")
	say({"action":"new_window","window":3})
	check(await until(func(): return web.ids()==[1,2,3,4],8000),"Four windows")
	say({"action":"new_window","window":4})
	check(told().get("operation_error","")=="window_limit" and web.ids().size()==4,"And no more")
	say({"action":"close_window","window":4})
	check(web.ids()==[1,2,3] and told().get("operation_error","")=="","One is closed")
	say({"action":"merge_window","window":3,"destination":1})
	check(await until(func(): return web.ids()==[1,2] and web.page(1).state.get("tab_list",[]).size()==2 and web.focused==1),"Two windows become one")
	check(title(1)=="one clicked","And show what was there")

	# A page in an endless loop holds up its own window only.
	say({"action":"focus","window":2})
	files.web_browser_navigate(at("stuck"))
	check(await until(func(): return title(2).begins_with("stuck"),12000),"A bad page")
	await create_timer(1.5).timeout
	check(await moving(1,4000),"The other window goes on")
	say({"action":"focus","window":1})
	say({"action":"select","window":1,"tab":int(web.page(1).state.tab_list.filter(func(row): return str(row.url)==at("three"))[0].id)})
	check(await until(func(): return title(1)=="three",8000),"And answers")
	var last := int(web.page(2).state.tab_list[0].id)
	say({"action":"close","window":2,"tab":last})
	check(web.ids()==[1] and not told().has("windows"),"The last tab takes its window with it")

	# The first window may go before the others. The library stays.
	say({"action":"new_window","window":1})
	files.web_browser_navigate(at("two"))
	check(await until(func(): return title(2)=="two known",20000),"Another second window")
	say({"action":"close_window","window":1})
	check(web.ids()==[2] and web.focused==2 and int(told().focused_window)==2 and told().windows.size()==1,"Only the second is left")
	check(await until(func(): return not browser.windows[1].visible,5000),"The first is no longer drawn")
	say({"action":"bookmark","window":2})
	check(await until(func(): return JSON.parse_string(files.web_browser_library()).get("bookmarks",[]).any(func(row): return row.url==at("two")),12000),"Its page can be kept")
	check(await until(func(): return JSON.parse_string(files.web_browser_library()).get("history",[]).any(func(row): return row.url==at("two")),12000),"And is in the history")
	check(files.web_video_resolve_beta(at("two"))>0,"The player asks the window in front")
	files.web_video_cancel()
	say({"action":"new_window","window":2})
	check(await until(func(): return web.ids()==[1,2] and web.focused==1 and web.page(1).state.get("tab_list",[]).size()==1,12000),"The first place is taken again")
	check(await until(func(): return web.page(1).state.get("tab_id",0)>1000,8000),"With new numbers")

	files.web_browser_action("hibernate")
	check(web.ids()==[1,2] and web.page(2).hidden and web.page(1).hidden,"All are put away")
	await create_timer(0.6).timeout
	var quiet := drawn(2)
	await create_timer(1.0).timeout
	check(drawn(2)==quiet,"Nothing is drawn meanwhile")
	files.web_browser_action("resume")
	check(await moving(2),"And come back")
	var hosts := [int(web.page(1).child.pid),int(web.page(2).child.pid)]
	files.web_browser_action("close_all")
	check(web.ids().is_empty() and (told().is_empty() or not told().get("active",false)),"All closed")
	check(await until(func(): return hosts.all(func(pid): return not OS.is_process_running(pid)),9000),"No host is left")
	# The tests share one library: take out what they put in.
	var kept := func() -> Array: return JSON.parse_string(files.web_browser_library()).get("bookmarks",[]).filter(func(row): return row.url.begins_with("http://127.0.0.1:"))
	for row in kept.call(): files.pc_web.edit({"action":"toggle_bookmark","url":row.url,"title":row.title})
	check(await until(func(): return kept.call().is_empty(),8000) and files.pc_web.clear_history(),"The library is left as it was")
	app.queue_free()
	for i in 5: await process_frame
	print("PCVR_WEB_WINDOWS checks=",checks," failures=",failures)
	quit(1 if failures else 0)
