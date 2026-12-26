extends SceneTree
## Edge extensions over the real browser. This test is the store: it signs packages of its own, serves them and
## the store's pages from this PC, and shows what the page, the list and the disk make of them.
## It adds and removes extensions, so never over a package, whose browser holds the user's own.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
const Extensions := preload("res://pcvr/extensions_panel.gd")
const Prompts := preload("res://scripts/web_browser_prompt_panel.gd")
## The store's page as it was on 2026-12-26. With ?late its button comes after the player has put up its own.
const DEAD := """<!doctype html><title>Store</title><h1>Shown</h1><div id=shelf></div>
<script>const put=()=>shelf.innerHTML='<div><button id=installButton-%s disabled style="position:fixed;left:0;top:0;width:50vw;height:50vh">Get</button><div id=note aria-live=polite><p><svg></svg>Not compatible with your browser</p></div></div>';
if(location.search=='?late'){const wait=setInterval(()=>{if(document.querySelector('.thru3d-own')){clearInterval(wait);setTimeout(put,1000);}},100);}else put();
setInterval(()=>{const all=document.querySelectorAll('button'),b=all[0];if(b)document.title='Store '+(b.dataset.thru3d||'dead')+(b.disabled?' off':' on')+(!window.note||getComputedStyle(note).display=='none'?'':' note')+(all.length>1?' twice':b.className?' own':'')},100)</script>"""
const POPUP := """<!doctype html><title>Wait</title><style>button{position:fixed;width:50vw;height:33vh;left:0}</style>
<button id=g style="top:0">Grant</button><button id=o style="top:33vh">Options</button><button id=c style="top:66vh">Close</button><script src="popup.js"></script>"""
const POPUP_JS := """const short=u=>String(u).split('/').pop();
(async()=>{
  const mine=await chrome.tabs.query({active:true,currentWindow:true}),theirs=await chrome.runtime.sendMessage('tab');
  const allowed=await chrome.permissions.contains({permissions:['bookmarks']});
  document.title=['Popup',mine.length,short(mine[0]&&mine[0].url),short(theirs),allowed?'bookmarks':'plain',chrome.runtime.getManifest().version].join(' ');
})();
g.onclick=()=>chrome.permissions.request({permissions:['bookmarks']});
o.onclick=()=>chrome.runtime.openOptionsPage();
c.onclick=()=>window.close();"""
const WORKER := "import {find} from './more.js'; chrome.runtime.onMessage.addListener((m,s,r)=>{find().then(r);return true;});"
const MORE := "export const find=async()=>((await chrome.tabs.query({active:true,currentWindow:true}))[0]||{}).url;"

var checks := 0
var failures := 0
var http := TCPServer.new()
var peers := []
var served := {} # address without its query: how often
var packages := {} # extension number: bytes to serve
var versions := {}
var crypto := Crypto.new()
var app: Node
var files: Node
var web: RefCounted
var panel: RefCounted
var menu: Node
var steps := []

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_WEB_EXTENSIONS "+label)

func _process(_delta: float) -> bool:
	while http.is_listening() and http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED: peers.erase(peer)
		elif peer.get_available_bytes()>0:
			var address := peer.get_utf8_string(peer.get_available_bytes()).get_slice(" ",1)
			var path := address.get_slice("?",0)
			served[path] = served.get(path,0)+1
			var status := "200 OK"
			var body := "<!doctype html><title>Page</title>".to_utf8_buffer()
			var id := path.get_file()
			if path=="/extensionwebstorebase/v1/crx":
				status = "302 Found\r\nLocation: /files/"+address.get_slice("id%3D",1).left(32)
			elif path.begins_with("/files/"):
				if packages.has(id): body = packages[id]
				else: status = "404 Not Found"
			elif path.begins_with("/addons/getproductdetailsbycrxid/"): body = JSON.stringify({"version":versions.get(id,"1.0")}).to_utf8_buffer()
			elif path.begins_with("/addons/detail/"): body = (DEAD%id).to_utf8_buffer()
			elif path.begins_with("/addons/"): body = "<!doctype html><title>Store home</title>".to_utf8_buffer()
			peer.put_data(("HTTP/1.1 %s\r\nContent-Type: text/html\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[status,body.size()]).to_utf8_buffer())
			peer.put_data(body)
			peer.disconnect_from_host()
			peers.erase(peer)
	return false

func until(rule: Callable,ms := 15000) -> bool:
	var start := Time.get_ticks_msec()
	while not rule.call() and Time.get_ticks_msec()-start<ms: await process_frame
	steps.append(Time.get_ticks_msec()-start)
	return rule.call()

static func varint(value: int) -> PackedByteArray:
	var out := PackedByteArray()
	while value>127:
		out.append(value&127|128)
		value >>= 7
	out.append(value)
	return out

static func field(number: int,data: PackedByteArray) -> PackedByteArray: return varint(number<<3|2)+varint(data.size())+data

static func number_of(key: PackedByteArray) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(key)
	var id := ""
	for digit in hash.finish().hex_encode().left(32): id += char(97+digit.hex_to_int())
	return id

func key() -> Dictionary:
	var pair := crypto.generate_rsa(2048)
	var open := Marshalls.base64_to_raw("".join(Array(pair.save_to_string(true).split("\n")).filter(func(line): return not line.begins_with("-"))))
	return {"pair":pair,"open":open,"id":number_of(open)}

func zip(parts: Dictionary) -> PackedByteArray:
	var path := OS.get_user_data_dir().path_join("extension-%d.zip"%OS.get_process_id())
	var packer := ZIPPacker.new()
	packer.open(path)
	for name in parts:
		packer.start_file(name)
		packer.write_file(parts[name] if parts[name] is PackedByteArray else str(parts[name]).to_utf8_buffer())
		packer.close_file()
	packer.close()
	var data := FileAccess.get_file_as_bytes(path)
	DirAccess.remove_absolute(path)
	return data

## A package as the store makes it. [claimed] is the number written in it, signed by whoever has [by].
func crx(by: Dictionary,archive: PackedByteArray,claimed := "") -> PackedByteArray:
	var id := PackedByteArray()
	var name: String = by.id if claimed.is_empty() else claimed
	for i in 16: id.append((name.unicode_at(i*2)-97)<<4|name.unicode_at(i*2+1)-97)
	var data := field(1,id)
	var size := PackedByteArray([0,0,0,0])
	size.encode_u32(0,data.size())
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update("CRX3 SignedData".to_ascii_buffer()+PackedByteArray([0])+size+data+archive)
	var header := field(2,field(1,by.open)+field(2,crypto.sign(HashingContext.HASH_SHA256,hash.finish(),by.pair)))+field(10000,data)
	var lead := "Cr24".to_ascii_buffer()+PackedByteArray([3,0,0,0,0,0,0,0])
	lead.encode_u32(8,header.size())
	return lead+header+archive

## One that marks every page, in a language folder, with a background module, a popup and settings.
func parts(version: String,more := {}) -> Dictionary:
	var icon := Image.create(128,128,false,Image.FORMAT_RGBA8)
	icon.fill(Color.CRIMSON)
	return {"manifest.json":JSON.stringify({"manifest_version":3,"name":"__MSG_title__","description":"Marks\npages","version":version,"default_locale":"en",
			"permissions":["tabs","storage"],"optional_permissions":["bookmarks"],"host_permissions":["http://localhost/*"],"icons":{"128":"icon.png"},
			"background":{"service_worker":"code/worker.js","type":"module"},"action":{"default_popup":"popup.html"},"options_ui":{"page":"settings.html","open_in_tab":true},
			"content_scripts":[{"matches":["http://localhost/*"],"js":["mark.js"]}]}.merged(more,true)),
		"_locales/en/messages.json":'{"Title":{"message":"Page Marker"}}',"_locales/zh_CN/messages.json":'{"title":{"message":"Page Marker"}}',
		"_metadata/verified_contents.json":"{}","code/worker.js":WORKER,"code/more.js":MORE,"icon.png":icon.save_png_to_buffer(),
		"popup.html":POPUP,"popup.js":POPUP_JS,"settings.html":"<!doctype html><title>Marker settings</title>",
		"mark.js":"document.title='Marked %s'"%version}

func state() -> Dictionary: return web.state.get("extensions",{})
func item(id: String) -> Dictionary:
	var found: Array = state().get("items",[]).filter(func(row): return row.id==id)
	return found[0] if not found.is_empty() else {}
func title() -> String: return str(web.state.get("title",""))
func titled(text: String,label: String,ms := 15000) -> void:
	check(await until(func(): return title()==text,ms),"%s: %s at %s, asked %s"%[label,title(),web.state.get("url",""),state().get("ask")])
func say(q: Dictionary) -> void: files.web_browser_command(JSON.stringify(q))
func press(x: float,y: float) -> void:
	for op in ["move","down","up"]: web.enqueue({"action":"pointer","command":op,"x":x,"y":y,"scroll":0.0})
func visit(url: String) -> void: files.web_browser_navigate(url)
func page(host := "localhost") -> String: return "http://%s:%d/film"%[host,http.get_local_port()]
func detail(id: String) -> String: return "http://127.0.0.1:%d/addons/detail/marker/%s"%[http.get_local_port(),id]
func notice() -> String: return str(web.state.get("page_notice",{}).get("kind",""))
func serial() -> int: return int(web.state.get("page_notice",{}).get("serial",0))

## The answer to the question that is open, once it is one of this kind.
func answer(kind: String,allow: bool,label: String) -> Dictionary:
	var there := func(): return state().get("ask",{}).get("kind","")==kind
	check(await until(there),"%s asks: %s, notice %s"%[label,state().get("ask"),notice()])
	var ask: Dictionary = state().get("ask",{}).duplicate(true)
	if not ask.is_empty():
		check(await until(func(): return panel.dialog_open(panel.focused_window)),label+": the question is over the page")
		panel.extensions.answer(int(ask.id),allow)
	return ask

## A package that must not get in, and what the viewer is told.
func refused(id: String,data: Variant,kind: String,label: String) -> void:
	packages.erase(id)
	if data!=null: packages[id] = data
	var before := serial()
	var address := detail(id)+"?"+str(checks)
	visit(address)
	check(await until(func(): return web.state.get("url")==address and title()=="Store add on"),label+": offered, "+title())
	press(0.25,0.25)
	check(await until(func(): return serial()>before) and notice()==kind,"%s: %s"%[label,notice()])
	check(item(id).is_empty() and not DirAccess.dir_exists_absolute(root_folder().path_join(id)),label+": nothing stays")

func root_folder() -> String: return web.program().get_base_dir().path_join("WebExtensions")

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test") or preload("res://pcvr/web.gd").new().program().get_base_dir().get_file()=="runtime" or http.listen(0,"127.0.0.1")!=OK:
		quit(2)
		return
	OS.set_environment("THRU3D_PCVR_EXTENSION_STORE","http://127.0.0.1:%d"%http.get_local_port())
	app = Harness.new()
	app.settings_path = "user://extensions.cfg"
	root.add_child(app)
	current_scene = app
	files = app.video.sources
	web = files.pc_web
	files.set_playback_privacy("all",false)
	app._show_recent_menu()
	menu = app.recent_menu
	menu._activate(menu.NAV_BASE+menu.Section.WEB)
	panel = menu.web_browser
	menu.web_video.address = page()
	check(menu.web_video.home.action(menu.web_video.home.BASE+1),"The browser starts")
	check(await until(func(): return title()!="",25000),"An ordinary page") # marked, if an earlier run was cut short
	check(await until(func(): return state().get("ready",false)) and panel.extensions.available(),"The browser reports extensions: "+str(state()))
	for left in state().get("items",[]): say({"action":"extension_remove","id":left.id})
	check(await until(func(): return state().get("items",[1]).is_empty()),"None at first")
	check(web.clear_history(),"No history yet")

	# From the store. The first answer is no.
	var own := key()
	var id: String = own.id
	packages[id] = crx(own,zip(parts("1.0")))
	panel.toggle_overlay("extensions")
	check(await until(func(): return panel.history.opened),"The list opens")
	check(panel.extensions.action(Extensions.STORE),"Get extensions")
	await titled("Store home","The store opens")
	visit(detail(id)+"?late")
	await titled("Store add on own","A page without a button gets one")
	await titled("Store add on","The store's dead button works, without its note or a second one")
	press(0.25,0.25)
	var ask := await answer("install",false,"Install")
	check(ask.get("name")=="Page Marker" and ask.get("permissions")==["tabs","storage"] and ask.get("origins")==["http://localhost/*"],"What it may do: "+str(ask))
	await titled("Store add on","Refused")
	check(item(id).is_empty() and not DirAccess.dir_exists_absolute(root_folder().path_join(id)),"Nothing is added")
	press(0.25,0.25)
	await answer("install",true,"Install again")
	await titled("Store added on","Added")
	check(notice()=="extension_added","The viewer is told: "+notice())
	var row := item(id)
	check(row.get("name")=="Page Marker" and row.get("description")=="Marks pages" and row.get("version")=="1.0" and row.get("enabled") and row.get("options") and row.get("action"),"Listed: "+str(row))
	var picture: Texture2D = panel.library.preview({"preview_path":row.get("icon","")})
	check(picture!=null and picture.get_image().get_pixel(48,48).is_equal_approx(Color.CRIMSON),"Its picture")
	visit(page())
	await titled("Marked 1.0","It works on a page")

	# The popup is about the page it was opened over, for its background as well.
	say({"action":"extension_run","id":id})
	await titled("Popup 1 film film plain 1.0","The popup")
	check(web.state.get("extension_page")=="Page Marker","It goes by its name: "+str(web.state.get("extension_page")))
	press(0.25,0.5)
	await titled("Marker settings","Settings from the popup")
	say({"action":"close_tab","tab":web.state.tab_id})
	await titled("Popup 1 film film plain 1.0","Closed, back to the popup")
	press(0.25,0.15)
	ask = await answer("optional",true,"One more permission")
	check(ask.get("permissions")==["bookmarks"],"Only what it asked for: "+str(ask))
	await titled("Popup 1 film film bookmarks 1.0","Allowed")
	press(0.25,0.85)
	await titled("Marked 1.0","The popup closes itself, back to the page")
	check(not JSON.stringify(JSON.parse_string(web.snapshot())).contains("chrome-extension"),"Its pages stay out of the history")

	# Off, on, and a newer version that wants more.
	say({"action":"extension_enable","id":id,"on":false})
	check(await until(func(): return item(id).get("enabled")==false),"Switched off")
	visit(page()+"2")
	await titled("Page","Off")
	say({"action":"extension_enable","id":id,"on":true})
	check(await until(func(): return item(id).get("enabled")==true),"Switched on")
	packages[id] = crx(own,zip(parts("2.0",{"permissions":["tabs","storage","history"]})))
	versions[id] = "2.0"
	var listed := root_folder().path_join("list.json")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(listed))
	for kept in saved.list: kept.checked = 0
	FileAccess.open(listed,FileAccess.WRITE).store_string(JSON.stringify(saved))
	ask = await answer("update",true,"An update that wants more")
	check(ask.get("permissions")==["history"] and ask.get("origins")==[],"Only what is new: "+str(ask))
	check(await until(func(): return item(id).get("version")=="2.0"),"Updated: "+str(item(id)))
	visit(page())
	await titled("Marked 2.0","The new version works")
	say({"action":"extension_run","id":id})
	await titled("Popup 1 film film bookmarks 2.0","What was allowed stays allowed")
	say({"action":"close_tab","tab":web.state.tab_id})
	check(Array(DirAccess.get_directories_at(root_folder().path_join(id))).size()==1,"Only the version in use is kept")

	# From a folder, picked in the player.
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var folder := samples.get_base_dir().path_join("unpacked-%d"%OS.get_process_id())
	var source := folder.path_join("My extension")
	for sub in ["js","_metadata"]: DirAccess.make_dir_recursive_absolute(source.path_join(sub))
	DirAccess.make_dir_recursive_absolute(folder.path_join("Something else"))
	var write := func(name: String,text: String): FileAccess.open(source.path_join(name),FileAccess.WRITE).store_string(text)
	write.call("manifest.json",'{ // by hand\n"manifest_version":2,"name":"Own // one","version":"0.1",/* old */"permissions":["storage"],\n"content_scripts":[{"matches":["http://127.0.0.1/*"],"js":["js/m.js"]}]}')
	write.call("js/m.js","document.title='Own mark'")
	write.call("_metadata/x","x")
	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		menu.pick_extension()
		check(menu.extension_picker_mode and menu.section==menu.Section.LOCAL and not panel.active() and menu.visible,layout+": the picker is open")
		check(menu._picker_sections()==[menu.Section.LOCAL],layout+": only this PC")
		menu.dismiss()
		check(not menu.extension_picker_mode and not menu.voice_picker_mode and panel.active() and panel.history.opened,layout+": cancelled, back to the list")
	menu.pick_extension()
	menu._local_stack.assign([{"id":folder,"title":"unpacked"}])
	menu._local_entries = []
	menu._load_section()
	menu.refresh()
	check(await until(func(): return menu.rows.size()==2),"The folders are listed: "+str(menu.rows.map(func(r): return r.title)))
	var there: Array = menu.rows.filter(func(r): return r.title=="My extension" and r.icon=="puzzle")
	check(there.size()==1,"The one with an extension is marked")
	if there.size()==1: menu._choose(there[0])
	check(panel.active(),"Back in the browser")
	ask = await answer("install",true,"From a folder")
	check(ask.get("name")=="Own // one" and ask.get("origins")==["http://127.0.0.1/*"],"Its own words: "+str(ask))
	check(await until(func(): return state().items.size()==2),"Both are listed: "+str(state().items.map(func(r): return r.name)))
	var other: String = state().items.filter(func(r): return r.id!=id)[0].id if state().items.size()==2 else ""
	check(FileAccess.file_exists(source.path_join("_metadata/x")) and not FileAccess.get_file_as_string(source.path_join("manifest.json")).contains("\"key\""),"The user's folder is left as it was")
	_remove(folder)
	visit(page("127.0.0.1"))
	await titled("Own mark","It works without the folder it came from")

	# The history off: no page runs them, and the list says why. On again: both are still there, wherever the player was moved.
	files.set_playback_privacy("none",false)
	visit(page())
	check(await until(func(): return state().get("off",false)),"Off with the history: "+str(state()))
	await titled("Page","Unmarked while nothing is recorded")
	check(state().get("items")==[],"None to use")
	files.set_playback_privacy("all",false)
	await until(func(): return not web.active and web._closing.is_empty(),20000)
	saved = JSON.parse_string(FileAccess.get_file_as_string(listed))
	for kept in saved.list:
		if kept.id!=id: continue
		DirAccess.rename_absolute(root_folder().path_join(kept.folder),root_folder().path_join(id).path_join("77"))
		kept.folder = id+"\\77"
	FileAccess.open(listed,FileAccess.WRITE).store_string(JSON.stringify(saved))
	visit(page())
	check(await until(func(): return state().get("items",[]).size()==2,25000),"Both after a new start: "+str(state()))
	visit(page()+"3")
	await titled("Marked 2.0","And at work")

	# A second window shares them.
	say({"action":"new_window"})
	var second := func() -> RefCounted: return files.pc_windows.page(2)
	check(await until(func(): return second.call()!=null and second.call().state.get("extensions",{}).get("items",[]).size()==2,25000),"A second window has both")
	say({"action":"extension_remove","id":other,"window":2})
	check(await until(func(): return state().items.size()==1),"What it removes is gone here")
	say({"action":"close_window","window":2})
	visit(page("127.0.0.1"))
	await titled("Page","Removed")
	check(not DirAccess.dir_exists_absolute(root_folder().path_join(other)),"With its files")

	# What must not get in.
	var bad := key()
	var good := crx(bad,zip(parts("1.0")))
	var broken := good.duplicate()
	broken[broken.size()-40] ^= 1
	await refused(bad.id,broken,"extension_damaged","Changed on the way")
	await refused(bad.id,crx(own,zip(parts("1.0")),bad.id),"extension_damaged","Signed by another")
	await refused(bad.id,packages[id],"extension_damaged","Another extension")
	await refused(bad.id,crx(bad,zip(parts("1.0").merged({"../../escaped.txt":"x"}))),"extension_damaged","A file outside its folder")
	check(not FileAccess.file_exists(root_folder().path_join("escaped.txt")) and not FileAccess.file_exists(root_folder().get_base_dir().path_join("escaped.txt")),"Nothing outside")
	await refused(bad.id,crx(bad,zip(parts("1.0",{"minimum_chrome_version":"999"}))),"extension_incompatible","Too new")
	await refused(bad.id,null,"extension_network","Not to be had")

	say({"action":"extension_remove","id":id})
	check(await until(func(): return state().items.is_empty()),"The last one goes")
	visit(page())
	await titled("Page","And leaves the pages alone")
	check(Array(DirAccess.get_directories_at(root_folder())).is_empty(),"No folder is left: "+str(DirAccess.get_directories_at(root_folder())))
	app.queue_free()
	for i in 4: await process_frame
	http.stop()
	print("PCVR_TEST waits ",steps," ms")
	print("PCVR_WEB_EXTENSIONS checks=",checks," failures=",failures)
	quit(1 if failures else 0)

## Only what this test made.
static func _remove(folder: String) -> void:
	for name in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(name))
	for name in DirAccess.get_directories_at(folder): _remove(folder.path_join(name))
	DirAccess.remove_absolute(folder)
