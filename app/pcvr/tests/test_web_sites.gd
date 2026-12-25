## The website data page over the real browser: two hosts of this PC keep cookies, stored text and a database.
## One is cleared, then all: never run it over a package, whose browser holds the user's own sign-ins.
extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
const Sites := preload("res://scripts/web_browser_sites_panel.gd")
const History := preload("res://scripts/web_browser_history_panel.gd")
const PAGE := """<!doctype html><title>Wait</title><script>
const had=[document.cookie?1:0,localStorage.getItem('kept')?1:0].join('');
document.cookie='name=1;max-age=9999';document.cookie='other=1;max-age=9999';localStorage.setItem('kept','1');
const open=indexedDB.open('films',1);
open.onupgradeneeded=()=>open.result.createObjectStore('rows');
open.onsuccess=()=>{const t=open.result.transaction('rows','readwrite');t.objectStore('rows').put('x'.repeat(200000),1);t.oncomplete=()=>document.title='Had '+had}
</script>"""

var checks := 0
var failures := 0
var http := TCPServer.new()
var peers := []
var app: Node
var web: RefCounted
var served := 0
var waits := []

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func _process(_dt: float) -> bool:
	if not http.is_listening(): return false
	while http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: peers.erase(peer)
		elif peer.get_available_bytes()>0:
			if peer.get_utf8_string(peer.get_available_bytes()).begins_with("GET / "): served += 1
			peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: %d\r\n\r\n%s"%[PAGE.length(),PAGE]).to_utf8_buffer())
			peer.disconnect_from_host()
			peers.erase(peer)
	return false

func until(rule: Callable,limit := 25000) -> bool:
	var start := Time.get_ticks_msec()
	while not rule.call() and Time.get_ticks_msec()-start<limit: await process_frame
	waits.append(Time.get_ticks_msec()-start)
	print("PCVR_TEST step ",waits.size()," at ",Time.get_ticks_msec()," took ",waits[-1])
	return rule.call()

func visit(host: String,had: String) -> void:
	var before := served
	app.video.sources.web_browser_navigate("http://%s:%d/"%[host,http.get_local_port()])
	check(await until(func(): return served>before and str(web.state.get("url","")).contains(host) and str(web.state.get("title",""))=="Had "+had),
		"%s remembers %s: %s"%[host,had,web.state.get("title","")])

func names(panel: RefCounted) -> Array: return panel.sites.items().map(func(row): return row.site)

func ready(panel: RefCounted) -> bool: return not panel.sites.busy()

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test") or preload("res://pcvr/web.gd").new().program().get_base_dir().get_file()=="runtime" or http.listen(0,"127.0.0.1")!=OK:
		quit(2)
		return
	app = Harness.new()
	app.settings_path = "user://sites.cfg"
	root.add_child(app)
	current_scene = app
	web = app.video.sources.pc_web
	app.video.sources.set_playback_privacy("all",false)
	app._show_recent_menu()
	app.recent_menu._activate(app.recent_menu.NAV_BASE+app.recent_menu.Section.WEB)
	# What an earlier run left behind.
	var library: Node = app.recent_menu
	var panel: RefCounted = library.web_browser
	library.web_video.address = "127.0.0.1:%d/"%http.get_local_port()
	check(library.web_video.home.action(library.web_video.home.BASE+1) and await until(func(): return str(web.state.get("title","")).begins_with("Had")),"The browser starts")
	check(web.clear_history() and await until(func(): return web.visited().is_empty()),"No history yet")
	var before := served
	panel.sites.clear()
	check(await until(func(): return served>before and web.state.get("title","")=="Had 00"),"Cleared with the list closed: "+str(web.state.get("title","")))
	await visit("localhost","00")
	await visit("127.0.0.1","11")
	check(await until(func(): return panel.sites.available() and web.visited().size()==2 and "127.0.0.1" in web.visited()[0]),"The browser tells of website data: "+str(web.visited()))
	panel.history.open_tab("sites")
	check(await until(ready.bind(panel)) and names(panel).has("127.0.0.1") and names(panel).has("localhost"),"Both are listed: "+str(panel.sites.state()))
	check(names(panel).slice(0,2)==["127.0.0.1","localhost"],"The last one visited first")
	for row in panel.sites.items():
		if row.site in ["127.0.0.1","localhost"]: check(int(row.cookies)==2 and float(row.bytes)>0,"What it keeps: "+str(row))
	# The page in view is reloaded and starts anew; the other keeps its data.
	before = served
	panel.sites.clear("127.0.0.1")
	check(await until(func(): return served>before and web.state.get("title","")=="Had 00"),"The page in view starts signed out: "+str(web.state.get("title","")))
	check(await until(ready.bind(panel)) and names(panel).has("localhost"),"The other one stays: "+str(panel.sites.state()))
	await visit("localhost","11")
	before = served
	panel.sites.clear()
	check(await until(func(): return served>before and web.state.get("title","")=="Had 00"),"All of them: "+str(web.state.get("title","")))
	await visit("127.0.0.1","00")
	check(web.state.get("page_notice",{}).is_empty(),"No failure reported")
	# One entry of the history, then all.
	var kept := func() -> Array: return JSON.parse_string(web.snapshot()).get("history",[]).map(func(row): return row.url)
	var gone: String = "http://localhost:%d/"%http.get_local_port()
	check(await until(func(): return kept.call().has(gone)),"The history has both: "+str(kept.call()))
	panel.history._edit({"action":"remove","collection":"history","urls":[gone]})
	check(await until(func(): return not kept.call().has(gone) and kept.call().size()==1),"One entry goes: "+str(kept.call()))
	panel.history._edit({"action":"clear_history"})
	check(await until(func(): return kept.call().is_empty()),"All entries go")
	app.queue_free()
	for i in 4: await process_frame
	http.stop()
	print("PCVR_TEST waits ",waits," ms")
	print("PCVR_WEB_SITES checks=",checks," failures=",failures)
	quit(1 if failures else 0)
