extends SceneTree
# The local library's media-server view: films, a series, NFO details, posters, a picture from a
# film without one, search, stars, stills beside a film, and changes on disk.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
class TestIndex extends "res://pcvr/local_index.gd":
	var folder := ""
	func _init() -> void: path = "user://pcvr-shelf-test.json" # never the real index
	func usual_folder(_kind: int) -> String: return folder

var checks := 0
var failures := 0
var menu: Node
var files: Node
var browser: RefCounted
var folder := ""

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_SHELF "+label)

func _initialize() -> void: run.call_deferred()

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

## What was known is shown at once. A change follows when the folders have been read.
func listed(q: String) -> Dictionary:
	var page := {}
	for attempt in 160: # a busy computer reads the folders slowly
		page = await ask({"action":"browse","q":q,"page":1})
		if page.get("entries",[]).size()==1: break
		await create_timer(0.25).timeout
	return page

func ask(q: Dictionary) -> Dictionary:
	var id: int = files.media_server_request(JSON.stringify({"server_id":"local","generation":1}.merged(q)))
	var found := [{}]
	var take := func(ticket: int,payload: String):
		if ticket==id: found[0] = JSON.parse_string(payload)
	var seen := func(ticket: int,image: Image):
		if ticket==id: found[0] = {"state":"ready","size":image.get_size()}
	files.media_list.connect(take)
	files.cover_ready.connect(seen)
	await until(func(): return not found[0].is_empty())
	files.media_list.disconnect(take)
	files.cover_ready.disconnect(seen)
	return found[0]

func put(name: String,text: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder.path_join(name).get_base_dir())
	var file := FileAccess.open(folder.path_join(name),FileAccess.WRITE)
	file.store_string(text)

func picture(name: String,size: Vector2i) -> void:
	var image := Image.create(size.x,size.y,false,Image.FORMAT_RGB8)
	image.fill(Color.STEEL_BLUE)
	image.save_jpg(folder.path_join(name))

func titles(rows: Array) -> Array: return rows.map(func(row): return row.title)

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-shelf-test.cfg"
	root.add_child(app)
	current_scene = app
	app._show_recent_menu()
	menu = app.recent_menu
	files = menu.platform
	browser = menu.server_browser
	files.set_playback_privacy("local",false)
	var film := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples/synthetic-audio.mp4").simplify_path()
	folder = film.get_base_dir().get_base_dir().path_join("shelf-%d"%OS.get_process_id())
	for name in ["Films/星际穿越 (2014)/Interstellar.mp4","Shows/The Show/Season 1/The Show S01E01.mp4","Shows/The Show/Season 1/The Show S01E02.mp4","holiday 2020 trip.mp4"]:
		DirAccess.make_dir_recursive_absolute(folder.path_join(name).get_base_dir())
		DirAccess.copy_absolute(film,folder.path_join(name))
	put("Films/星际穿越 (2014)/Interstellar.nfo","<movie><title>星际穿越</title><year>2014</year><plot>飞船穿过虫洞。</plot><genre>科幻</genre><rating>8.7</rating><actor><name>Matthew</name><role>Cooper</role></actor></movie>")
	picture("Films/星际穿越 (2014)/poster.jpg",Vector2i(1000,1500))
	picture("Films/星际穿越 (2014)/fanart.jpg",Vector2i(1920,1080))
	put("Shows/The Show/tvshow.nfo","<tvshow><title>The Show</title><plot>A plot.</plot></tvshow>")
	DirAccess.make_dir_recursive_absolute(folder.path_join("photos"))
	picture("photos/one.jpg",Vector2i(800,600))
	DirAccess.make_dir_recursive_absolute(folder.path_join("songs"))
	DirAccess.copy_absolute(film.get_base_dir().path_join("pcvr-speech.mp4"),folder.path_join("songs/song.m4a"))
	picture("songs/cover.jpg",Vector2i(400,400))
	DirAccess.make_dir_recursive_absolute(folder.path_join("comics"))
	var page := Image.create(1000,1500,false,Image.FORMAT_RGB8)
	page.fill(Color.STEEL_BLUE)
	var volume := ZIPPacker.new()
	volume.open(folder.path_join("comics/Vol 1.cbz"))
	volume.start_file("001.jpg")
	volume.write_file(page.save_jpg_to_buffer())
	volume.close_file()
	volume.close()
	put("comics/Vol 2.cbr","no comic ".repeat(100))
	# As copied from a phone: the chosen folder is read all the same, one found on the way stays out.
	put(".nomedia","")
	put("Hidden/.nomedia","")
	DirAccess.make_dir_recursive_absolute(folder.path_join("Hidden/deep"))
	DirAccess.copy_absolute(film,folder.path_join("Hidden/unseen orchard.mp4"))
	DirAccess.copy_absolute(film,folder.path_join("Hidden/deep/wanted orchard.mp4"))

	files._index.shutdown()
	files._shelf.shutdown()
	for old in ["user://pcvr-shelf-test.json"]: DirAccess.remove_absolute(ProjectSettings.globalize_path(old))
	var index := TestIndex.new()
	index.folder = folder
	files._index = index
	var shelf := preload("res://pcvr/local_shelf.gd").new()
	shelf.folder = "user://shelf-test-%d"%OS.get_process_id()
	files._shelf = shelf
	index.setup(files)
	shelf.setup(files)

	menu._activate(menu.NAV_BASE+menu.Section.LOCAL)
	menu.local_library.open_server()
	check(menu.section==menu.Section.MEDIA_SERVER and browser.local.active(),"Opens as a media server")
	check(await until(func(): return browser.home_data.get("libraries",[]).size()>=5 and index.worker==null),"Home lists the kinds of media "+str(titles(browser.home_data.get("libraries",[]))))
	var shown := titles(browser.home_data.get("libraries",[]))
	print("PCVR_SHELF libraries ",shown)
	check(await until(func(): return browser.home_data.get("latest",[]).size()>=3),"Home shows the newest of each")

	var films := await ask({"action":"browse","library_id":"lib-movies","page":1,"sort":"title"})
	var found: Array = films.get("entries",[]).filter(func(row): return row.title=="星际穿越")
	check(found.size()==1,"The NFO names the film "+str(titles(films.get("entries",[]))))
	var movie: Dictionary = found[0] if found.size() else {"id":"x"}
	check(movie.get("uri")==files.video_uri(folder.path_join("Films/星际穿越 (2014)/Interstellar.mp4")),"The same address as the file list")
	check(int(movie.get("year",0))==2014 and movie.get("image_variants",{}).has("Backdrop"),"Year and backdrop")
	var detail: Dictionary = (await ask({"action":"detail","scene_id":movie.id})).get("detail",{})
	check(detail.get("description")=="飞船穿过虫洞。" and detail.get("actors",[]).size()==1 and detail.get("genres",[]).size()==1,"Details from the NFO")
	var cover := await ask({"action":"cover","scene_id":movie.id,"image_type":"Primary","max_width":300})
	check(cover.get("size",Vector2i.ZERO)==Vector2i(300,450),"The poster, scaled "+str(cover))
	cover = await ask({"action":"cover","scene_id":movie.id,"image_type":"Backdrop","max_width":1024})
	check(cover.get("size",Vector2i.ZERO)==Vector2i(1024,576),"The backdrop, scaled "+str(cover))

	var shows := await ask({"action":"browse","library_id":"lib-tvshows","page":1})
	check(titles(shows.get("entries",[]))==["The Show"],"One series "+str(titles(shows.get("entries",[]))))
	if shows.get("entries",[]).size():
		var episodes := await ask({"action":"browse","parent_id":shows.entries[0].id,"page":1})
		check(episodes.get("entries",[]).size()==2 and int(episodes.entries[0].episode_number)==1,"Its episodes in order "+str(titles(episodes.get("entries",[]))))
	var search := await ask({"action":"browse","q":"holiday","page":1})
	check(search.get("entries",[]).size()==1,"Search "+str(titles(search.get("entries",[]))))
	var clip: Dictionary = search.entries[0] if search.get("entries",[]).size() else {"id":"x"}

	var filled := func(): return browser.textures.keys().any(func(key): return clip.id in str(key))
	check(await until(filled),"The home page fills in a film without a poster")

	var music := await ask({"action":"browse","library_id":"lib-music","page":1})
	if check_one(music,"One record"):
		cover = await ask({"action":"cover","scene_id":music.entries[0].cover_image.id,"image_type":"Primary","max_width":300})
		check(cover.get("size",Vector2i.ZERO)==Vector2i(300,300),"The record's cover beside its songs "+str(cover))
	var photos := await ask({"action":"browse","library_id":"lib-photos","page":1})
	check_one(photos,"One album")

	# Comics: a front page read apart from the comic itself, and one that has none.
	var books := await ask({"action":"browse","library_id":"lib-books","page":1,"sort":"title","direction":"ASC"})
	check(titles(books.get("entries",[]))==["Vol 1","Vol 2"],"The comics are books "+str(titles(books.get("entries",[]))))
	for row: Dictionary in books.get("entries",[]):
		var asked_for := {"action":"cover","scene_id":row.id,"image_type":"Primary","max_width":300}
		cover = await ask(asked_for)
		var end := Time.get_ticks_msec()+15000
		while cover.get("error")=="Cover pending" and Time.get_ticks_msec()<end:
			await create_timer(0.1).timeout
			cover = await ask(asked_for)
		if row.title=="Vol 1": check(cover.get("size",Vector2i.ZERO)==Vector2i(300,450),"A comic shows its first page "+str(cover))
		else: check(cover.get("error")=="Cover unavailable","A damaged comic has none "+str(cover))
	check(await until(func(): return not shelf.making) and shelf._comics==null and shelf._front==null,"The comic reader leaves when the covers are done")

	check((await ask({"action":"favorite","scene_id":movie.id,"favorite":true})).get("state")=="ready","Star")
	var stars := await ask({"action":"browse","favorites":true,"page":1})
	check(titles(stars.get("entries",[]))==["星际穿越"],"Starred list "+str(titles(stars.get("entries",[]))))
	check((await ask({"action":"preview","uri":clip.get("uri",""),"position_ms":100})).get("state")=="ready","No stills beside the film is an answer")
	check((await ask({"action":"browse","library_id":"nonsense"})).get("state")=="error","A bad request fails alone")

	# Renamed by the player, then a new file from outside.
	var from := folder.path_join("holiday 2020 trip.mp4")
	DirAccess.rename_absolute(from,folder.path_join("renamed film.mp4"))
	index.changed(files.video_uri(from),{"moves":[{"old_uri":files.video_uri(from),"new_uri":files.video_uri(folder.path_join("renamed film.mp4")),"to":"renamed film.mp4"}]})
	search = await listed("renamed")
	check(titles(search.get("entries",[])).size()==1,"A rename is followed "+str(search).left(200))
	check((await ask({"action":"browse","q":"holiday","page":1})).get("entries",[1]).is_empty(),"And the old name is gone")
	DirAccess.copy_absolute(film,folder.path_join("later addition.mp4"))
	index.checked = -index.CHECK_MS
	index.built -= 5 # the index counts whole seconds
	await ask({"action":"home"})
	check(await until(func(): return index.entries.any(func(row): return row.title=="later addition.mp4")),"The index sees it")
	search = await listed("later")
	check(search.get("entries",[]).size()==1,"And so does this view")
	stars = await ask({"action":"browse","favorites":true,"page":1})
	check(titles(stars.get("entries",[]))==["星际穿越"],"Stars stay")

	# No poster: the first answer is "not yet", then a picture from the film itself.
	var added: Dictionary = search.entries[0] if search.get("entries",[]).size() else {"id":"x"}
	var told := [false]
	files.media_list.connect(func(_id: int,payload: String):
		var event: Variant = JSON.parse_string(payload)
		if event is Dictionary and event.get("state")=="local_covers" and added.id in event.get("added",[]): told[0] = true)
	cover = await ask({"action":"cover","scene_id":added.id,"image_type":"Primary","max_width":300})
	if cover.get("state")!="ready": # the home page may have asked for it already
		check(cover.get("error")=="Cover pending" and not cover.has("frame"),"A film without a poster waits "+str(cover))
		check(await until(func(): return told[0]),"Its picture is announced")
		cover = await ask({"action":"cover","scene_id":added.id,"image_type":"Primary","max_width":300})
	check(cover.get("size",Vector2i.ZERO).x>100,"And shows "+str(cover))

	# Both views, and the one used last.
	browser.local.show_files()
	check(await until(func(): return menu.section==menu.Section.LOCAL and menu.local_library.listing()),"Back to the file list")
	menu.local_library.open_server()
	check(menu.local_library.saved_mode()=="server","The view is remembered")
	menu.local_library.save_mode("files")
	var kept: String = ProjectSettings.globalize_path(shelf.folder)
	check(FileAccess.file_exists(kept.path_join("index.json")),"Kept for the next start")
	var again := preload("res://pcvr/local_shelf.gd").new()
	again.folder = shelf.folder
	again.setup(files)
	var q := {"action":"home_latest"}
	var began := Time.get_ticks_msec()
	var asked := [false]
	again.request(index,q,1,func(): asked[0] = true)
	check(await until(func(): return asked[0]) and again.answer(q).get("latest",[]).size()>=3,"Read back after a restart")
	print("PCVR_SHELF reopened in ",Time.get_ticks_msec()-began," ms")
	again.shutdown()
	index.request({"action":"local_clear"})
	check(await until(func(): return not FileAccess.file_exists(kept.path_join("index.json"))),"Clearing the library clears this view")
	var empty: Dictionary = await ask({"action":"home_latest"})
	await create_timer(1.0).timeout
	check(empty.get("state")=="ready" and empty.get("latest",[]).is_empty() and not FileAccess.file_exists(kept.path_join("index.json")),"And it stays empty "+str(empty).left(200))
	index.request({"action":"local_scan"})
	check(await until(func(): return index.built>0 and not index.worker),"Updated again")
	check((await ask({"action":"home_latest"})).get("latest",[]).size()>=3,"Everything is back")
	check((await ask({"action":"browse","q":"orchard","page":1})).get("entries",[1]).is_empty(),"A hidden folder on the way stays out")
	check(index.request({"action":"local_locations","paths":[folder,folder.path_join("Hidden/deep")]}).state=="ready" and index.request({"action":"local_scan"}).state=="ready","Choose a folder inside the hidden one")
	check(await until(func(): return index.built>0 and not index.worker),"Read with it")
	check(titles((await listed("orchard")).get("entries",[]))==["wanted orchard"],"Only the chosen one is shown "+str(titles((await ask({"action":"browse","q":"orchard","page":1})).get("entries",[]))))
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_SHELF checks=%d failures=%d"%[checks,failures])
	quit(1 if failures else 0)

func check_one(reply: Dictionary,label: String) -> bool:
	check(reply.get("entries",[]).size()==1,label+" "+str(titles(reply.get("entries",[]))))
	return reply.get("entries",[]).size()==1
