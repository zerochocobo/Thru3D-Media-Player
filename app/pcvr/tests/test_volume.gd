extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

## The book as a cloud drive serves it: byte ranges over HTTP.
const Share := preload("res://scripts/co_watch/media_share.gd")
class Served extends Share.Client:
	var file: FileAccess
	var bytes := 0
	func read(_stream: int, offset: int, length: int, on_data: Callable, on_end: Callable) -> int:
		file.seek(offset)
		var data := file.get_buffer(length)
		bytes += data.size()
		on_data.call(offset,data)
		on_end.call(true)
		return 1
	func cancel(_id: int) -> void: pass

var failed := false
var checks := 0
func _initialize() -> void:
	run.call_deferred()
func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

## Page 2 is blue and page 10 red. Side by side they are 524 pixels wide.
func spread(photo: Node,both: bool) -> bool:
	var end := Time.get_ticks_msec()+15000
	while Time.get_ticks_msec()<end:
		await process_frame
		if photo.loading or not photo._texture or photo._texture.get_width()!=(524 if both else 258): continue
		var image: Image = photo._texture.get_image()
		return image.get_pixel(60,180).b>0.9 and image.get_pixel(image.get_width()-60,180).r>0.9 if both else image.get_pixel(60,180).b>0.9
	return false

## The helper lists pages as they are stored. The panel puts them in order.
func page_named(title: String,answer: Dictionary) -> String:
	for row in answer.get("entries",[]):
		if row.title==title: return row.uri
	return ""

func run() -> void:
	var file := ProjectSettings.globalize_path("user://漫画 + 1.cbz")
	var z := ZIPPacker.new()
	check(z.open(file)==OK,"Create temporary book")
	for page in [10,2]:
		var img := Image.create(256+page,360,false,Image.FORMAT_RGB8)
		img.fill(Color.BLUE if page==2 else Color.RED)
		z.start_file(str(page)+".png")
		z.write_file(img.save_png_to_buffer())
		z.close_file()
	z.close()
	var app := Harness.new()
	app.settings_path = "user://pcvr-archive-tests.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	app._show_recent_menu()
	var menu: Node = app.recent_menu
	var books: RefCounted = menu.archives
	var files: Node = menu.platform
	var uri: String = files.video_uri(file)
	var vault = files._volume
	check(JSON.parse_string(files.archive_passwords("add","qa-only")).get("passwords",[])==["qa-only"],"Add password")
	books.manage()
	books.action(books.SELECT)
	check(books.password=="qa-only" and menu._tips.get(books.INPUT,"")!="qa-only" and menu._tips.get(books.SELECT,"")!="qa-only","Hide password tips")
	books.action(books.INPUT)
	check(menu.system_text_input.editor.secret,"Mask system text entry")
	menu.mask_passwords()
	check(not books.opened and books.password.is_empty() and books.passwords.is_empty(),"Clear secrets when unfocused")
	check(vault.verified(uri,"qa-only",true),"Verified association saved")
	vault._vault.close()
	check(not FileAccess.get_file_as_bytes(vault.store.path).hex_encode().contains("qa-only".to_utf8_buffer().hex_encode()),"No plaintext password")
	check(vault.keys({"action":"lookup","uri":uri}).get("password")=="qa-only","Exact password mapping restored")
	check(vault.keys({"action":"lookup","uri":uri+"2"}).get("password")=="","Other books get no password")
	check(JSON.parse_string(files.archive_passwords("delete","qa-only")).get("passwords",["bad"]).is_empty(),"Forget password")
	check(vault.keys({"action":"lookup","uri":uri}).get("password")=="","Association forgotten")
	menu.media_filter = 2
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":file.substr(0,3),"title":"Disk"},{"id":file.get_base_dir(),"title":"Samples"}])
	menu._load_section()
	var end := Time.get_ticks_msec()+8000
	var at := -1
	while Time.get_ticks_msec()<end and at<0:
		await process_frame
		at = menu.rows.find_custom(func(row): return row.get("uri","")==uri)
	check(at>=0 and menu.rows[at].kind=="archive","Archive in local library")
	if not failed:
		# The shared integration profile may already contain many screenshots.
		# Off-screen items reuse row slots. Scroll exactly as a user would.
		var was: int = menu._row_index(menu._row_slot(at))
		menu._set_scroll(float(at/menu._cols()))
		await process_frame
		var slot: int = menu._row_slot(at)
		print("PCVR_BOOK before=",was," after=",menu._row_index(slot)," target=",at)
		check(menu._row_index(slot)==at and menu.rows[at].uri==uri,"Visible archive slot")
		if not failed: menu._activate(menu.ROW_BASE+slot)
		end = Time.get_ticks_msec()+10000
		while Time.get_ticks_msec()<end and not books.browsing:
			await process_frame
			if books.pending==0 and not books.message.is_empty(): break
		check(books.browsing and books.entries.size()==2,"Original archive panel lists both pages "+books.message)
	if not failed:
		var pages: Array = menu.rows.filter(func(row): return row.get("kind")=="image")
		check(pages.size()==2 and pages[0].title=="2.png" and pages[1].title=="10.png","Natural page order")
		if not failed:
			var old_uri: String = pages[0].uri
			books.choose(pages[0])
			var photo: Node = app.photo
			end = Time.get_ticks_msec()+6000
			while Time.get_ticks_msec()<end and not photo._texture: await process_frame
			check(app.photo_active and photo.archive_mode and photo._texture and photo._texture.get_width()==258,"First archive image displayed")
			if not failed:
				check(photo.select_image(1,1),"Navigate to second page")
				end = Time.get_ticks_msec()+6000
				while Time.get_ticks_msec()<end and (not photo._texture or photo._texture.get_width()!=266): await process_frame
				check(photo._texture and photo._texture.get_width()==266,"Second page decoded")
				# Both pages side by side, from the first page and again from the reading record.
				check(photo.select_image(0,-1) and await spread(photo,false),"Back to the first page")
				app._on_photo_action("photo_layout_%d"%photo.Gallery.Layout.MAGAZINE)
				check(await spread(photo,true),"Two pages at once")
				photo.close_image()
				photo.reading_layout = photo.Gallery.Layout.SINGLE
				menu.section = menu.Section.RECENT
				menu.collections.switch_tab(0)
				menu._load_section()
				end = Time.get_ticks_msec()+8000
				while Time.get_ticks_msec()<end and not menu.rows.any(func(row): return row.get("uri","")==uri): await process_frame
				var last: Array = menu.rows.filter(func(row): return row.get("uri","")==uri)
				check(last.size()==1 and last[0].get("reading",{}).get("mode","")=="magazine","Two pages remembered")
				if last.size()==1: menu._choose(last[0])
				check(await spread(photo,true) and photo.magazine.active(),"Continued with two pages")
				old_uri = photo.queue[0].uri if not photo.queue.is_empty() else old_uri
			photo.close_image()
			files.archive_close("")
			check(not files.fetch_photo(old_uri,func(_response): pass),"Old session cannot fetch data")
			check(not FileAccess.file_exists(file.get_base_dir().path_join("2.png")),"No files extracted")
	if not failed: # A comic opened at a later page still gets its first page as the card's picture.
		var told := {}
		var hear := func(id: int,text: String): told[id] = JSON.parse_string(text)
		files.archive_ready.connect(hear)
		var opened: int = files.archive_open(uri,"","",false)
		end = Time.get_ticks_msec()+30000
		while Time.get_ticks_msec()<end and not told.has(opened): await process_frame
		end = Time.get_ticks_msec()+15000
		var cover: int = files.archive_cover(page_named("2.png",told.get(opened,{})))
		while Time.get_ticks_msec()<end and not told.has(cover): await process_frame
		var picture := Image.new()
		check(cover>0 and picture.load_jpg_from_buffer(Marshalls.base64_to_raw(told.get(cover,{}).get("cover_jpg","")))==OK \
			and picture.get_size()==Vector2i(258,360) and picture.get_pixel(60,180).b>0.9,"Cover of a comic: %d %d %s"%[opened,cover,str(told).left(300)])
		files.archive_close("")
		var served := Served.new()
		served.file = FileAccess.open(file,FileAccess.READ)
		var proxy := Share.Proxy.new(served)
		proxy.sizes[7] = served.file.get_length()
		process_frame.connect(proxy.poll)
		files._saved["dav"] = {"id":"dav","kind":"cloud","name":"Drive","provider":"webdav","url":"http://127.0.0.1:%d/7"%proxy.port,"username":"demo","password":"demo"}
		var places := {"drive":"cloud://dav/"+"漫画 + 1.cbz".uri_encode()}
		if DirAccess.dir_exists_absolute("//127.0.0.1/"+file.substr(0,1)+"$/"):
			files._saved["nas"] = {"id":"nas","kind":"smb","name":"Share","host":"127.0.0.1/"+file.substr(0,1)+"$","user":"","password":""}
			places.share = "smb://nas/"+file.substr(3)
		for kind in places:
			opened = files.archive_open(places[kind],"漫画 + 1.cbz","",false)
			check(opened>0,"Accepted from a "+kind)
			end = Time.get_ticks_msec()+20000
			while Time.get_ticks_msec()<end and not told.has(opened): await process_frame
			var answer: Dictionary = told.get(opened,{})
			var listed: Array = answer.get("entries",[])
			check(listed.size()==2 and not page_named("2.png",answer).is_empty(),"Listed from a %s %s"%[kind,answer.get("error","")])
			if listed.size()!=2: continue
			var got := {}
			check(files.fetch_photo(page_named("10.png",answer),func(reply): got.reply = reply)>0,"Page asked of a "+kind)
			while Time.get_ticks_msec()<end and not got.has("reply"): await process_frame
			var page := Image.new()
			var bytes: Variant = got.get("reply",{}).get("bytes")
			check(bytes is PackedByteArray and page.load_png_from_buffer(bytes)==OK and page.get_width()==266,"Page read from a "+kind)
			print("PCVR_BOOK from=",kind," read=",served.bytes)
			files.archive_close("")
		# Closed while the place is still being asked for: nothing opens later.
		opened = files.archive_open(places.drive,"漫画 + 1.cbz","",false)
		files.archive_close("")
		for frame in 90: await process_frame
		check(not told.has(opened) and files._volume.child.is_empty(),"Closed before it opened")
		opened = files.archive_open("cloud://gone/a.cbz","a.cbz","",false)
		while Time.get_ticks_msec()<end and opened>0 and not told.has(opened): await process_frame
		check(opened<0 or told[opened].get("state")=="error","No such drive")
		files.archive_ready.disconnect(hear)
		files.archive_close("")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
