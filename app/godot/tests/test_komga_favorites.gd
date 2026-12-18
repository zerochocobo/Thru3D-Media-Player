extends "res://tests/test_komga_shelf.gd"
const Store := preload("res://scripts/favorite_store.gd")
const Stars := preload("res://scripts/komga_favorites.gd")
const Recent := preload("res://scripts/recent_files.gd")

func volume(id: String, account := "srv") -> Dictionary:
	return {"id":"b-"+id,"uri":"medialib://"+account+"/book/"+id+".pages","kind":"pdf","title":"Volume "+id,
		"format":"Comic","ready":true,"series_id":"S","has_cover":true}

func _run() -> void:
	var platform := Platform.new()
	var menu := Menu.new()
	root.add_child(menu); menu.set_process(false); menu.attach_platform(platform)
	var path := "user://komga-stars-%d" % Time.get_ticks_usec()
	var store := Store.new(path)
	menu.collections.store = store; menu.catalog = Recent.new(path)
	menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser
	b.display_preferences_path = path+"/views.cfg"; b.load_display_preferences()
	b.server = {"id":"srv","provider":"komga","name":"Test"}
	b.capabilities = {"home_layout":"libraries","artwork":true,"bookshelf":true,"sorts":["created_at","title","volume"],"navigation":["series","readlists","collections"]}
	b.library_id = "lib"; b.view = "scenes"
	b.query = {"q":"hero","page":1,"mode":"all","reading":"UNREAD","format":"DIVINA","ready":true}
	b.entries = [volume("A"),volume("B")]; b.total = 2; b.end_reached = true
	menu.refresh()
	var stars: RefCounted = b.shelf.stars
	stars.poll()
	check(stars.pending.is_empty() and not stars.enabled("srv"),"sync defaults off")
	click(menu,Stars.STAR_ROW); click(menu,Stars.STAR_ROW+1)
	check(store.contains(volume("A").uri) and store.contains(volume("B").uri),"independent book stars")
	var group := {"id":"s-S","title":"Series","shelf_group":"series","container":true}
	stars.toggle(group)
	var other := volume("A","other")
	store.toggle(other.uri,other.title,"book")
	click(menu,Browser.ACTION+84)
	check(stars.listed() and b.entries.size()==1 and b.entries[0].id=="s-S","series favorites")
	check(b.library_id.is_empty(),"account favorites do not retain an unrelated library filter")
	click(menu,Browser.ACTION+86)
	check(b.entries.size()==2 and b.entries.all(func(item):return item.uri.begins_with("medialib://srv/")),"books isolated")
	var reloaded := Store.new(path)
	check(reloaded.list_favorites().size()==4,"local persistence")
	click(menu,Stars.STAR_ROW)
	check(b.entries.size()==1 and store.list_favorites().size()==3,"remove one volume")
	b.back()
	check(b.query.q=="hero" and b.entries.size()==2,"back to original results")
	click(menu,Browser.ACTION+90)
	check(b.query.get("sample",false) and b.query.q=="hero" and b.query.format=="DIVINA" and b.query.library_id=="lib","random keeps filters")
	answer(platform,b,"browse",{"entries":[volume("X"),volume("Y")],"page":1,"total":2})
	check(b.end_reached and b.entries.size()==2,"batch has no pagination")
	b.shelf.open(volume("X"))
	answer(platform,b,"book_info",{"detail":volume("X")})
	click(menu,Browser.ACTION+87)
	check(store.contains(volume("X").uri),"star on details")
	b.back()
	check(b.query.get("sample",false) and b.entries[1].id=="b-Y","back preserves batch")
	b.shelf.sample()
	check(b.query.get("previous",[])==["b-X","b-Y"],"avoid previous batch")
	answer(platform,b,"browse",{"entries":[volume("Z")],"page":1,"total":1})
	b.back()
	check(not b.query.has("sample") and b.entries[0].id=="b-A","exit random results")
	click(menu,Browser.ACTION+180); click(menu,Stars.SYNC)
	check(stars.enabled("srv") and not stars.enabled("other"),"sync per account")
	click(menu,Browser.ACTION+181)
	b.load_display_preferences()
	check(stars.enabled("srv") and not stars.enabled("other"),"remember opt-in per account")
	stars.poll()
	check(stars.pending.size()==1,"sync request")
	if stars.pending.size()==1:
		var id: int = stars.pending.keys()[0]
		var request: Dictionary = platform.requests[id]
		check(request.action=="komga_stars" and request.local.size()==3 and request.local.has("s-S") and not JSON.stringify(request).contains("Volume"),"IDs only")
		stars.toggle(volume("X"))
		platform.answer(id,{"added":[volume("R")],"removed":[]})
		check(store.contains(volume("R").uri) and not store.contains(volume("X").uri),"keep concurrent local edits")
		stars.poll()
		check(stars.pending.size()==1,"follow-up sends new changes")
		if not stars.pending.is_empty():
			id = stars.pending.keys()[0]
			request = platform.requests[id]
			check(not request.local.has("b-X") and request.known.has("b-X".sha256_text()),"acknowledged IDs include concurrent removal")
			platform.answer(id,{"added":[],"removed":["b-R"]})
			check(not store.contains(volume("R").uri),"remove from other device")
	stars.poll()
	if not stars.pending.is_empty():
		var retry_id: int = stars.pending.keys()[0]
		platform.answer(retry_id,{"state":"error"})
		check(stars._retry.has("srv") and store.contains(Stars.record("srv",group).uri),"server failure keeps local data")
		stars._retry.srv = 0; stars._next = 0; stars.poll()
		check(not stars.pending.is_empty(),"retry after failure")
	stars.toggle_sync(); stars.poll()
	check(stars.pending.is_empty(),"disable sync")
	stars.open("series")
	menu.remember_playback_context()
	stars.locked()
	check(b.entries.is_empty() and not menu._playback_context.has("shelf"),"lock clears shelf snapshots")
	store.protected = true
	stars.toggle_sync(); stars.poll()
	check(stars.pending.is_empty() and not stars.enabled("srv"),"protected vault not synced")
	store.protected = false
	check(stars._entries("other").size()==1,"other account untouched")
	b.open_home()
	answer(platform,b,"home",{"capabilities":b.capabilities,"libraries":[{"id":"lib","title":"Library"}],"library_id":"lib",
		"latest":[{"library":{"id":"Recently added","title":"Recently added","shelf":{"ready":true}},"items":[volume("H")]}]})
	click(menu,Home.BOOK_STAR+Home.LATEST)
	check(store.contains(volume("H").uri) and b.view=="home","star without opening the home poster")
	b.query = {"mode":"series","q":"test","page":1}
	b.entries = [group]; b.view="scenes"; b.total=1
	b.set_display("list"); menu.refresh()
	click(menu,Stars.STAR_ROW)
	check(not store.contains(Stars.record("srv",group).uri) and b.view=="scenes","series list star")
	menu.section = Menu.Section.RECENT; menu.view_mode = "grid"
	for account in ["srv","other"]:
		var book := volume("C",account)
		menu.Thumbnails.forget(book.uri)
		menu.catalog.opened(book.uri,book.title,false,"pdf")
	menu.refresh(); menu.reading_covers.tick(menu)
	var servers := []
	for id in menu.reading_covers.pending:
		var req: Dictionary = platform.requests[id]
		if req.scene_id=="b-C": servers.append(req.server_id)
	check(servers.size()==2 and "srv" in servers and "other" in servers,"cover requests independent of current shelf")
	var image := Image.create(130,220,false,Image.FORMAT_RGB8)
	image.fill(Color.RED)
	image.fill_rect(Rect2i(0,0,130,50),Color.GREEN)
	image.fill_rect(Rect2i(0,170,130,50),Color.BLUE)
	var jpg := ProjectSettings.globalize_path(path+"/test.jpg")
	image.save_jpg(jpg)
	for id in menu.reading_covers.pending.keys():
		if platform.requests[id].server_id=="srv": platform.answer(id,{"path":jpg})
		else: platform.answer(id,{"state":"error"})
	for i in 120:
		menu.reading_covers.tick(menu)
		menu.Thumbnails.poll()
		if menu.Thumbnails.has(volume("C").uri) and menu.reading_covers.jobs.is_empty(): break
		await process_frame
	check(menu.Thumbnails.has(volume("C").uri) and not menu.Thumbnails.has(volume("C","other").uri),"decode only successful account")
	var cover := Image.load_from_file(menu.Thumbnails.path_for(volume("C").uri))
	if cover:
		check(cover.get_pixel(160,10).g>0.7 and cover.get_pixel(160,170).b>0.7,"full height preserved")
	else: check(false,"stored cover readable")
	menu.view_mode = "list"; menu.refresh()
	check(menu._buttons.filter(func(item):return item.has("thumbnail_row")).size()==2,"list thumbnails")
	menu.free(); platform.free()
	print("Komga favorites checks=",checks," failures=",failures)
	quit(0 if failures.is_empty() else 1)
