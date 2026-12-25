extends SceneTree
## Private windows over the real browser: a sign-in of their own that outlives a hidden, hung or closed page, ends with
## the last of them and leaves nothing on the disk. The sites are made up and served through a local proxy.
## Set THRU3D_TEST_DOWNLOAD=1 to save two pictures to the real Downloads. Only those are removed again.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
const Host := preload("res://pcvr/services.gd")
const PAGE := """<!doctype html><title>Wait</title><style>body{margin:0}a{position:fixed;left:0;top:50vh;width:96vw;height:45vh;background:#1273d1}#t{width:60vw;height:30vh}</style><div id=t></div><a href="/poster-%d.png">Save</a>
<script>let n=0;(function f(){t.style.background='hsl('+(n+=9)%%360+',90%%,50%%)';requestAnimationFrame(f)})();
const name=location.pathname.slice(1),read=()=>(document.cookie.match(/sid=([^;]+)/)||[])[1]||'nobody';
const show=()=>document.title=name.split('-')[0]+' '+read()+' '+(localStorage.getItem('sid')||'nothing');
if(name.startsWith('login-')){
  const who=name.slice(6);document.cookie='sid='+who+';path=/;max-age=9999';localStorage.setItem('sid',who);
  const open=indexedDB.open('films',1);
  open.onupgradeneeded=()=>open.result.createObjectStore('rows');
  open.onsuccess=()=>{const w=open.result.transaction('rows','readwrite');w.objectStore('rows').put(who+'x'.repeat(5000),1);w.oncomplete=show};
}else show();
if(name=='stuck')setTimeout(()=>{for(;;);},400);</script>"""

var checks := 0
var failures := 0
var http := TCPServer.new()
var peers := []
var asked := [] # every request: address and cookies
var app: Node
var files: Node
var web: Object
var browser: RefCounted
var plain := "Plain"+Crypto.new().generate_random_bytes(8).hex_encode()
var secret := "Secret"+Crypto.new().generate_random_bytes(8).hex_encode()

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	# This goes to the log that is searched at the end.
	push_error("PCVR_WEB_PRIVATE "+label.replace(secret,"(secret)").replace("only.test","(only)"))

func _process(_delta: float) -> bool:
	while http.is_listening() and http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()<=0: continue
		var request := peer.get_utf8_string(peer.get_available_bytes())
		var address := request.get_slice(" ",1)
		var cookies := ""
		for line in request.split("\r\n"):
			if line.to_lower().begins_with("cookie:"): cookies = line.substr(7).strip_edges()
		asked.append({"address":address,"cookies":cookies})
		var name := address.get_file()
		var status := "200 OK"
		var kind := "text/html"
		var body := PackedByteArray()
		if request.begins_with("CONNECT "): status = "502 Bad Gateway"
		elif name.ends_with(".png"):
			kind = "image/png\r\nContent-Disposition: attachment; filename="+name
			body = Image.create(16,16,false,Image.FORMAT_RGB8).save_png_to_buffer()
		elif name=="sample.mp4":
			kind = "video/mp4"
			body = FileAccess.get_file_as_bytes(OS.get_cmdline_user_args()[0])
		elif name=="watch": body = "<!doctype html><title>watch</title><video autoplay muted loop src=/sample.mp4 style='width:90vw;height:90vh'></video>".to_utf8_buffer()
		else: body = (PAGE%OS.get_process_id()).to_utf8_buffer()
		peer.put_data(("HTTP/1.1 %s\r\nContent-Type: %s\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[status,kind,body.size()]).to_utf8_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func until(rule: Callable,ms := 15000) -> bool:
	var end := Time.get_ticks_msec()+ms
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func title(id: int) -> String: return str(web.page(id).state.get("title","")) if web.shown(id) else ""
func say(q: Dictionary) -> void: files.web_browser_command(JSON.stringify(q))
func told() -> Dictionary: return JSON.parse_string(files.web_browser_status())
func rows(id: int) -> Array: return told().get("tab_list",[]).filter(func(row): return int(row.window)==id)

## Whom the page of window [id] knows, after it has been loaded once more.
func known(id: int,site := "films.test") -> String:
	say({"action":"focus","window":id})
	files.web_browser_navigate("http://%s/look-%d"%[site,asked.size()])
	var address: String = "http://%s/look-%d"%[site,asked.size()]
	await until(func(): return web.shown(id) and web.page(id).state.get("url","")==address and title(id).begins_with("look "),60000)
	if not web.shown(id): return "no window: "+str(told())
	var state: Dictionary = web.page(id).state
	if state.get("url","")==address and title(id).begins_with("look "): return title(id).trim_prefix("look ")
	return "%s at %s, loading %s, error %s, asked %s"%[title(id),state.get("url"),state.get("loading"),state.get("error"),asked.any(func(q): return q.address==address)]

func knows(id: int,whom: String,label: String) -> void:
	var got := await known(id)
	check(got==whom,"%s: %s"%[label,got])

func sign_in(id: int,who: String,site := "films.test") -> bool:
	say({"action":"focus","window":id})
	files.web_browser_navigate("http://%s/login-%s"%[site,who])
	return await until(func(): return title(id)=="login %s %s"%[who,who],25000)

## The files below [folder] in which [mark] can be read, as plain or as wide characters.
static func holding(folder: String,mark: String) -> Array:
	var found := []
	var wants := [mark.to_ascii_buffer().hex_encode(),mark.to_utf16_buffer().hex_encode()]
	var left := [folder]
	while not left.is_empty():
		var at: String = left.pop_back()
		for sub in DirAccess.get_directories_at(at): left.append(at.path_join(sub))
		for name in DirAccess.get_files_at(at):
			if mark in name: found.append(at.path_join(name))
			var file := FileAccess.open(at.path_join(name),FileAccess.READ)
			while file and file.get_position()<file.get_length():
				var part := file.get_buffer(1048576).hex_encode()
				if wants.any(func(want): return part.contains(want)):
					found.append(at.path_join(name))
					break
				if file.get_position()<file.get_length(): file.seek(file.get_position()-64)
	return found

func run() -> void:
	var store := web_folder()
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test") or store.is_empty() or http.listen(0,"127.0.0.1")!=OK:
		quit(2)
		return
	app = Harness.new()
	app.settings_path = "user://web-private.cfg"
	root.add_child(app)
	current_scene = app
	app._show_recent_menu()
	var library: Node = app.recent_menu
	files = library.platform
	web = files.pc_windows
	browser = library.web_browser
	files.set_playback_privacy("all",false)
	var routing: Dictionary = JSON.parse_string(files.network_proxy_settings())
	routing.merge({"browser_mode":"manual","browser_host":"127.0.0.1","browser_port":http.get_local_port(),"playback_mode":"default","playback_port":7890},true)
	var policy := str(Host.active_policy)
	Host.active_policy = JSON.stringify(routing)
	library._activate(library.NAV_BASE+library.Section.WEB)
	check(told().private_windows and not told().get("active",false),"Offered before anything is open")
	library.web_video.address = "http://films.test/login-"+plain
	library.web_video.home.action(library.web_video.home.BASE+1)
	check(await until(func(): return title(1)=="login %s %s"%[plain,plain],30000),"An ordinary window signs in: "+title(1))
	check(not told().get("private",false) and not rows(1)[0].private and browser.private_windows(),"It is told as ordinary")

	# A sign-in of their own, both ways.
	say({"action":"new_private_window"})
	check(web.ids()==[1,2] and web.focused==2 and told().get("private",false) and told().windows[1].private and not told().windows[0].private,"A private window is one at once")
	await knows(2,"nobody nothing","It is signed out")
	check(asked.filter(func(q): return "/look-" in q.address)[-1].cookies=="","And sends no cookie")
	check(rows(2).size()==1 and rows(2)[0].private and not rows(1)[0].private,"Its tab is told as private")
	check(await until(func(): return browser.windows.has(2) and browser.windows[2].visible and browser.is_private(2) and not browser.is_private(1),5000),"The shared script draws it as one")
	check(await sign_in(2,secret),"Signed in there: "+title(2))
	await knows(1,plain+" "+plain,"The ordinary window does not notice")
	check(await until(func(): return browser.windows[2].surface.page.get_shader_parameter("page")==web.page(2).frame and web.page(2).frame!=null,5000),"Its page is drawn")

	# Tabs stay among their own kind.
	say({"action":"new","window":2})
	check(await until(func(): return rows(2).size()==2 and rows(2).all(func(row): return row.private)),"A tab of a private window is private")
	var before: Array = told().tab_list
	say({"action":"move_tab","window":2,"tab":int(rows(2)[0].id),"destination":1})
	say({"action":"merge_window","window":2,"destination":1})
	say({"action":"merge_window","window":1,"destination":2})
	say({"action":"move_tab","window":1,"tab":int(rows(1)[0].id),"destination":2})
	await create_timer(1.0).timeout
	check(web.ids()==[1,2] and told().tab_list.map(func(row): return [row.id,row.window])==before.map(func(row): return [row.id,row.window]) and str(told().get("operation_error",""))=="","Nothing crosses over")
	check(browser.peers(2).is_empty() and browser.peers(1).is_empty(),"Nor is it offered")
	say({"action":"merge_window","window":2})
	check(told().get("operation_error","")=="window_limit" and web.ids()==[1,2],"No other private window to join")
	say({"action":"close","window":2,"tab":int(rows(2).filter(func(row): return row.url=="about:blank")[0].id)})
	check(await until(func(): return rows(2).size()==1),"One of two tabs closes")
	await knows(2,secret+" "+secret,"Still signed in")

	# One sign-in for all private windows, for as long as there is one.
	say({"action":"new_private_window"})
	await knows(3,secret+" "+secret,"Another private window shares it")
	say({"action":"new_window"})
	await knows(4,plain+" "+plain,"Another ordinary one does not")
	check(not told().get("private",false),"And is ordinary")
	say({"action":"new_private_window"})
	check(told().get("operation_error","")=="window_limit" and web.ids().size()==4,"Four in all")
	say({"action":"close_window","window":4})
	say({"action":"close_window","window":2})
	await knows(3,secret+" "+secret,"Closing one of two keeps it")
	files.web_browser_action("hibernate")
	await create_timer(2.0).timeout
	files.web_browser_action("resume")
	await knows(3,secret+" "+secret,"So does putting the browser away")
	files.web_browser_navigate("http://films.test/stuck")
	check(await until(func(): return title(3).begins_with("stuck")),"A page that hangs")
	await create_timer(3.0).timeout
	await knows(3,secret+" "+secret,"Replaced, and signed in")
	say({"action":"new_private_window"})
	say({"action":"close_window","window":3})
	check(web.ids()==[1,2] and not web.page(3)._closing.is_empty(),"Closed before the next one has started")
	await knows(2,secret+" "+secret,"Which takes the sign-in over")
	check(await until(func(): return web.page(3)._closing.is_empty(),9000),"The browser left behind ends")
	say({"action":"detach","window":2,"tab":int(rows(2)[0].id)})
	check(await until(func(): return web.ids()==[1,3] and web.secret(3) and title(3)=="look %s %s"%[secret,secret],20000),"A private tab stays private in a window of its own: "+title(3))

	# 3D is made in a private window too.
	var private: Node = browser.windows[3]
	private._activate(browser.BASE+16)
	check(await until(func(): return private.depth.state=="ready" and private.surface.page.get_shader_parameter("stereo"),30000),"3D: "+private.depth.state)
	private._activate(browser.BASE+16)

	# A film goes to the player; what the player asks for carries nobody's sign-in.
	var here := "127.0.0.1:%d"%http.get_local_port()
	check(await sign_in(1,plain,here) and await sign_in(3,secret,here),"Signed in to a site with a film")
	files.web_browser_navigate("http://%s/watch"%here)
	check(await until(func(): return title(3)=="watch" and browser.data.get("pc_media",false)),"Its page")
	asked.clear()
	private._activate(browser.BASE+18)
	check(await until(func(): return app.video._frame_ready and app.video._web_handoff,15000),"Played")
	check(asked.any(func(q): return "sample.mp4" in q.address) and asked.all(func(q): return not plain in q.cookies),"Without the ordinary sign-in "+str(asked))
	app._close_current_media()
	check(await until(func(): return browser.playback_return.is_empty() and title(3)=="watch",8000),"And back")
	# A page of a known video site hands its own window's sign-in to the extractor.
	check(await sign_in(1,plain,"www.mgtv.com") and await sign_in(3,secret,"www.mgtv.com"),"Signed in to a video site")
	for id in [3,1]:
		say({"action":"focus","window":id})
		var sites: RefCounted = web.page(id).sites
		var given := []
		files.web_video_resolve("http://www.mgtv.com/b/1/2.html")
		await until(func():
			for call in sites._calls:
				if call.op=="web_resolve" and call.has("cookies"): given.append_array(call.cookies)
			return not given.is_empty(),9000)
		files.web_video_cancel()
		check(given.any(func(row): return row.name=="sid" and row.value==(secret if id==3 else plain)) and given.all(func(row): return row.name!="sid" or row.value!=(plain if id==3 else secret)),"Window %d gives its own"%id)

	# The rules for known sites are told of which kind a page is. Their adapters want https, so this goes to them directly.
	for kind in [true,false]:
		var rules: RefCounted = preload("res://pcvr/sites.gd").new()
		var at := "https://www.mgtv.com/b/1/2.html"
		rules.report([{"native":"open","port":"one","tab":1,"url":at,"top":true,"private":kind}])
		var shown := {"tab_id":1,"url":at,"title":"","navigation":1,"tab_list":[{"id":1}]}
		await until(func():
			rules.pump(shown,true,func(_command): pass)
			return rules.state.has("private"),40000)
		check(rules.state.get("private")==kind,"The rules know the kind: "+str(rules.state.get("private")))
		rules.shutdown()

	# The website data page means the ordinary windows, wherever it is opened.
	check(await sign_in(3,secret,"only.test"),"A site only the private window has been to")
	say({"action":"site_data","window":3,"open":true})
	var listed := func() -> Array: return web.page(3).state.get("site_data",{}).get("sites",[]).map(func(row): return row.site)
	check(await until(func(): return web.page(3).state.get("site_data",{}).get("state","")=="ready",20000) and listed.call().has("films.test") and not listed.call().has("only.test"),"Ordinary sites alone: "+str(listed.call()))
	say({"action":"clear_site","window":3,"site":"films.test"})
	check(await until(func(): return web.page(3).state.site_data.state=="ready" and not listed.call().has("films.test"),20000),"One is cleared")
	say({"action":"site_data","window":3,"open":false})
	await knows(1,"nobody nothing","Signed out in the ordinary window")
	await knows(3,secret+" "+secret,"And nowhere else")
	check(await sign_in(1,plain),"Signed in again")

	# Downloads.
	if OS.get_environment("THRU3D_TEST_DOWNLOAD")=="1":
		asked.clear()
		for id in [1,3]:
			say({"action":"focus","window":id})
			for op in ["move","down","up"]: files.web_browser_window_pointer(id,op,0.4,0.7,0.0)
			check(await until(func(): return web.page(id).state.get("downloads",[]).any(func(row): return row.state=="done"),12000),"Window %d saves: %s at %s"%[id,web.page(id).state.get("downloads"),title(id)])
			var sent := asked.filter(func(q): return ".png" in q.address)
			check(sent.size()>0 and (secret if id==3 else plain) in sent[-1].cookies and not (plain if id==3 else secret) in sent[-1].cookies,"With its own sign-in "+str(sent))
		var folder := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
		for name in DirAccess.get_files_at(folder):
			if name.begins_with("poster-%d"%OS.get_process_id()) and name.ends_with(".png"): DirAccess.remove_absolute(folder.path_join(name))
		check(told().downloads.map(func(row): return row.private)==[false,true],"Told apart")
		check(await until(func(): browser.next_poll = 0; return browser.focused_window==3 and browser.downloads().size()==1,3000),"One list shows one of them")
		say({"action":"new_private_window"})
		check(await until(func(): return web.page(2).state.has("navigation"),20000),"Another private window")
		say({"action":"close_window","window":3})
		var list: Array = told().downloads.map(func(row): return row.private)
		check(list.count(true)==1 and list.count(false)==1 and browser.downloads().size()==1,"The list outlives the window: "+str(list))
		await knows(2,secret+" "+secret,"So does the sign-in")

	# The last private tab takes the window and the sign-in with it. A new window may come at once.
	for id in web.secrets():
		for row in rows(id): say({"action":"close","window":id,"tab":int(row.id)})
	check(web.ids()==[1] and not told().get("private",false) and told().tab_list.all(func(row): return not row.private) and told().get("downloads",[]).all(func(row): return not row.private),"Nothing is left of them")
	say({"action":"new_private_window"})
	await knows(2,"nobody nothing","A new one is signed out")
	check(await sign_in(2,secret),"Signed in anew: "+title(2))
	await knows(1,plain+" "+plain,"The ordinary one still is")
	say({"action":"close_window","window":2})
	await create_timer(4.0).timeout
	say({"action":"new_private_window"})
	await knows(2,"nobody nothing","Nor later")
	check(await sign_in(2,secret),"Signed in once more")

	# From the browser's home, with nothing open. It has a browser to itself.
	files.web_browser_action("close_all")
	check(await until(func(): return not browser.opened,5000),"All closed")
	check(library.web_video.home.action(library.web_video.home.PRIVATE) and await until(func(): return web.ids()==[1] and told().get("private",false) and told().has("navigation"),60000),"The mask opens the first window as a private one")
	await knows(1,"nobody nothing","Signed out")
	check(await sign_in(1,secret) and web.page(1).incognito>0,"And in")
	files.set_playback_privacy("none",false)
	files.set_playback_privacy("all",false)
	check(web.ids()==[1],"The history setting closes no private window")
	await knows(1,secret+" "+secret,"Nor signs it out")
	say({"action":"close","window":1,"tab":int(rows(1)[0].id)})
	check(web.ids().is_empty() and told().private_windows and not told().get("private",false) and not str(told()).contains(secret),"Its last tab closes the browser")
	check(await until(func(): return not browser.opened,5000),"And the home is back")
	browser.open()
	check(await until(func(): return told().has("navigation"),20000) and not told().get("private",false),"What opens next is ordinary")
	await knows(1,plain+" "+plain,"And signed in as before")

	# Traces.
	var kept: Array = JSON.parse_string(files.web_browser_library()).get("history",[]).map(func(row): return str(row.url)+str(row.get("title","")))
	check(kept.any(func(row): return plain in row) and not kept.any(func(row): return secret in row or "only.test" in row),"History of the ordinary windows only")
	var hosts: Array = web.every().filter(func(page): return not page.child.is_empty()).map(func(page): return int(page.child.pid))
	files.web_browser_action("close_all")
	check(await until(func(): return hosts.all(func(pid): return not OS.is_process_running(pid)) and web.every().all(func(page): return page._closing.is_empty()),9000),"No host is left")
	check(files.pc_web._flush() and files.pc_web.clear_history(),"The library is left as it was")
	Host.active_policy = policy
	app.queue_free()
	for i in 5: await process_frame
	await create_timer(3.0).timeout # WebView2 writes on for a moment after its last page
	var began := Time.get_ticks_msec()
	check(not holding(store,plain).is_empty(),"The ordinary windows leave their name in the browser's folder")
	for folder in [store,OS.get_user_data_dir()]:
		for mark in [secret,"only.test"]:
			var found := holding(folder,mark)
			check(found.is_empty(),"The private ones do not: "+str(found))
	print("PCVR_WEB_PRIVATE searched in ",Time.get_ticks_msec()-began," ms")
	http.stop()
	print("PCVR_WEB_PRIVATE checks=",checks," failures=",failures)
	quit(1 if failures else 0)

## The browser's own folder beside the programs, never one of an installed player: that holds the user's sign-ins.
func web_folder() -> String:
	var programs: String = preload("res://pcvr/web.gd").new().program().get_base_dir()
	return "" if programs.get_file()=="runtime" else programs.path_join("WebView2")
