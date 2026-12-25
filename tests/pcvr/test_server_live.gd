extends SceneTree
## The media server page's requests against a real, blank server of the tester's own (never a user's):
## THRU3D_LIVE_SERVER = provider;host;port;user;password. It holds three films with captions beside them,
## one show with an episode or more and one album of pictures.
const Network := preload("res://pcvr/network.gd")
var net := Network.new()
var player := preload("res://pcvr/video.gd").new()
var responses := {}
var failures := 0
var checks := 0
var id := ""

func _initialize() -> void: run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_TEST "+what)

func until(ready: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not ready.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

func ask(action: String, more := {}) -> Dictionary:
	var ticket := net.media_server_request(JSON.stringify({"server_id":id,"generation":1,"action":action}.merged(more,true)))
	check(await until(func(): return responses.has(ticket),12),"An answer to "+action)
	var data: Dictionary = responses.get(ticket,{})
	check(data.get("state")=="ready",action+" "+str(data.get("message",data.get("error",""))).left(120))
	return data

func titles(page: Dictionary) -> Array: return page.get("entries",[]).map(func(row): return row.get("title",""))

func sign_in(at: PackedStringArray) -> void:
	var form := net.account_open("server",at[0],"","{}")
	for pair in [["name","live"],["host",at[1]],["port",at[2]],["username",at[3]],["password",at[4]]]:
		net.account_input(form,pair[0],"replace",pair[1])
	net.account_action(form,"save_server","{}")
	await until(func(): return not JSON.parse_string(net.account_snapshot(form)).busy,15)
	var state: Dictionary = JSON.parse_string(net.account_snapshot(form))
	check(state.state=="done","Signed in "+str(state.get("error","")))
	net.account_cancel(form)
	for row in JSON.parse_string(net.account_list("server")): id = row.id

func film(row: Dictionary) -> void:
	var detail: Dictionary = (await ask("detail",{"scene_id":row.id})).get("detail",{})
	print("PCVR_LIVE detail ",detail.keys())
	var start := Time.get_ticks_msec()
	check(player.open_library(row.uri,row.title,{},true),"Open the film")
	check(await until(func(): return player._desktop_texture!=null and player.local_uri==row.uri,15),"The film's picture")
	print("PCVR_LIVE opened in ",Time.get_ticks_msec()-start," ms")
	var beside := func(): return player._captions.tracks.filter(func(t): return t.get("external",false))
	check(await until(func(): return not beside.call().is_empty(),8),"Captions the server keeps beside the film")
	check(player.seek_absolute(60000,"exact"),"Seek")
	check(await until(func(): return player.control.observed_position_ms>=60500 and player.control.observed_position_ms<70000,10),"Goes on from the chosen place")
	await create_timer(3).timeout
	player.close_video()
	await until(func(): return not net._sending and net._reports.is_empty(),6)
	await create_timer(1).timeout
	var resume := await ask("home_resume")
	print("PCVR_LIVE resume ",JSON.stringify(resume).left(400))
	check(JSON.stringify(resume).contains(row.title),"The server remembers the place")

## Films changed without closing the one before. (A server that counts films at once and refuses is not tried
## here: a blank Emby 4.10.3 lets them all through, whatever limit its user has.)
func changes(rows: Array) -> void:
	for row in [rows[0],rows[1],rows[0],rows[2]]:
		var start := Time.get_ticks_msec()
		check(player.open_library(row.uri,row.title,{},true),"Change to "+row.title)
		check(await until(func(): return player._desktop_texture!=null and player.local_uri==row.uri and not player._opening,20),"Playing "+row.title+" "+str(player.media.error))
		print("PCVR_LIVE changed to ",row.title," in ",Time.get_ticks_msec()-start," ms")
		await create_timer(2.5).timeout
	player.close_video()
	await until(func(): return not net._sending and net._reports.is_empty(),6)

func pictures(library: String) -> void:
	var page := await ask("browse",{"library_id":library,"mode":"folders"})
	print("PCVR_LIVE photos ",page.get("entries",[]).map(func(r): return [r.title,r.get("kind",""),r.get("container",false)]))
	var rows: Array = page.get("entries",[])
	if rows.size()==1 and rows[0].get("container",false):
		page = await ask("browse",{"library_id":library,"mode":"folders","parent_id":rows[0].id})
		print("PCVR_LIVE album ",page.get("entries",[]).map(func(r): return [r.title,r.get("kind",""),r.get("uri","").get_slice("/",3)]))
	var photos: Array = page.get("entries",[]).filter(func(r): return r.get("kind")=="image")
	check(photos.size()==4,"Four pictures")
	if photos.is_empty(): return
	var viewer := preload("res://pcvr/photo.gd").new()
	root.add_child(viewer)
	viewer.cast_source = weakref(net)
	for row in photos:
		check(viewer.open_image(row.uri,row.title,photos),"Open "+row.title)
		check(await until(func(): return not viewer.loading and viewer._texture!=null,10),"Shown "+row.title)
		print("PCVR_LIVE picture ",row.title," ",viewer._texture.get_size() if viewer._texture else null," ",viewer.error)
	viewer.close_image()
	viewer.queue_free()

func run() -> void:
	net.catalog = "user://test-"+net._id()+".bin"
	root.add_child(net)
	net.media_list.connect(func(ticket: int, raw: String): responses[ticket] = JSON.parse_string(raw))
	net.cover_ready.connect(func(ticket: int, picture: Image): responses[ticket] = {"state":"ready","picture":picture})
	player.sources = net
	root.add_child(player)
	player.audio_muted = true
	check(player._load_decoder(),"PC extension")
	await sign_in(OS.get_environment("THRU3D_LIVE_SERVER").split(";"))
	if id.is_empty(): quit(1); return
	var home := await ask("home")
	var libraries: Array = home.get("libraries",[])
	print("PCVR_LIVE home ",libraries.map(func(l): return [l.get("title",l.get("name","")),l.get("collection_type",l.get("type",""))])," keys ",home.keys())
	var by := {}
	for l in libraries: by[l.get("title",l.get("name",""))] = str(l.get("id",l.get("library_id","")))
	check(by.has("Movies") and by.has("Shows") and by.has("Photos"),"Three libraries")
	var latest := await ask("home_latest",{"library_id":by.get("Movies","")})
	print("PCVR_LIVE latest ",JSON.stringify(latest).left(260))
	var movies := await ask("browse",{"library_id":by.get("Movies","")})
	print("PCVR_LIVE movies ",titles(movies)," row ",movies.get("entries",[{}])[0].keys())
	check(movies.get("entries",[]).size()==3,"Three films")
	for q in ["Test","Show"]: print("PCVR_LIVE search ",q," ",titles(await ask("browse",{"q":q,"all_libraries":true})))
	var shows := await ask("browse",{"library_id":by.get("Shows","")})
	print("PCVR_LIVE shows ",titles(shows))
	if not movies.get("entries",[]).is_empty():
		var row: Dictionary = movies.entries[0]
		var cover := await ask("cover",{"scene_id":row.id})
		check(cover.get("picture") is Image,"Cover")
		await film(row)
		await changes(movies.entries)
		check((await ask("favorite",{"scene_id":row.id,"favorite":true})).get("favorite")==true,"Favourite")
		check(titles(await ask("browse",{"favorites":true})).has(row.title),"Among the favourites")
		await ask("favorite",{"scene_id":row.id,"favorite":false})
	await pictures(by.get("Photos",""))
	await ask("remove")
	check(net.account_list("server")=="[]","Removed")
	net.queue_free(); player.queue_free()
	await process_frame; await process_frame
	print("PCVR_LIVE checks=",checks," failures=",failures)
	quit(1 if failures else 0)
