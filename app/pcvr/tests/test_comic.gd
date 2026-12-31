extends SceneTree
## Comic pages from the picture viewer: bubbles, speech prepared ahead, translated speech, page turns
## and the shared path with books. Drawn pages, the real page reader and voice, no network.
const Files := preload("res://pcvr/files.gd")
const Drawn := preload("res://pcvr_tests/comic_pages.gd")

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
	var aim: Variant = null
	func _ray(hand: String) -> Variant: return aim if hand=="right_hand" else null

var failed := false
var checks := 0
var app: Node
var files: Node
var folder := ProjectSettings.globalize_path("user://comics")

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(condition: Callable,seconds := 60.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if condition.call(): return true
		await process_frame
	return false

func status(epoch: int,seen := -1) -> Dictionary: return JSON.parse_string(files.comic_reader_status(epoch,seen))

func texts(epoch: int) -> Array:
	var result := []
	for page in status(epoch).get("pages",[]):
		for row in page.blocks:
			if row.eligible: result.append([int(page.page),row.language,row.text])
	return result

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var first := Drawn.page(Drawn.FIRST)
	var second := Drawn.page(Drawn.SECOND)
	for item in [["1.png",first],["2.png",second]]: item[1].save_png(folder.path_join(item[0]))
	var config := ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.save("user://pcvr-comic-tests.cfg")
	app = Harness.new()
	app.settings_path = "user://pcvr-comic-tests.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	app._show_recent_menu()
	files = app.recent_menu.platform
	# [-- rules|viewer|strip] runs a part of it.
	var parts := {"rules":rules.bind(first,second),"viewer":viewer,"strip":strip}
	var chosen := Array(OS.get_cmdline_user_args()).filter(func(name): return parts.has(name))
	for name in parts:
		if not failed and (chosen.is_empty() or name in chosen): await parts[name].call()
	finish()

## The numbers are far from the viewer's own, which keeps asking about its page.
func rules(first: Image,second: Image) -> void:
	check(files.narration_supported(),"Voice installed")
	check(not files.comic_reader_configure("Nobody","auto") and not files.comic_reader_configure("Xiaoyu","xx") and files.comic_reader_configure("Xiaoyu","auto"),"Voices and languages")
	check(not files.comic_reader_page(1003,0,first.get_width(),first.get_height(),first.get_data()),"No page before its document")
	check(files.comic_reader_begin(1003),"Document")
	check(status(1003).state=="recognizing","Waiting for its page")
	check(not files.comic_reader_page(1003,0,10,10,PackedByteArray()) and files.comic_reader_page(1003,0,first.get_width(),first.get_height(),first.get_data())
		and not files.comic_reader_page(1003,0,first.get_width(),first.get_height(),first.get_data()),"One page, once")
	check(files.comic_reader_ahead(1003,0,second.get_width(),second.get_height(),second.get_data()),"The next page")
	check(await until(func(): return status(1003).state=="ready",120),"Page read")
	check(texts(1003)==[[0,"zh","今天天气真好我们出去玩吧"],[0,"en","WHERE ARE WE GOING?"]],"Its bubbles %s"%[texts(1003)])
	var seen := int(status(1003).revision)
	check(status(1004).get("epoch",0)==1003 and not status(1004).has("pages") and not status(1003,seen).has("pages"),"Only news is sent")
	var comic: Node = files._comics
	check(await until(func(): return status(1003).ready_audio==2,120),"Both bubbles spoken into memory")
	check(status(1003).speech=="idle" and status(1003).finished==0,"Not aloud yet")
	check(not files.comic_reader_read(1003,0,0,"Ava",1.0) and not files.comic_reader_read(1003,0,9,"Xiaoyu",1.0) and files.comic_reader_read(1003,0,0,"Xiaoyu",0.5),"One bubble")
	check(status(1003).speech=="speaking" and status(1003).warm_hit and comic.speech.audio.playing and is_equal_approx(comic.speech.audio.volume_linear,0.5),"Prepared speech starts at once")
	check(files.comic_reader_prepare(1003,0,1) and files.comic_reader_read(1003,0,1,"Xiaoyu",1.0) and status(1003).finished==0,"Another bubble instead")
	check(await until(func(): return status(1003).finished==1 and status(1003).speech=="idle",30),"Read to its end")
	# A long bubble comes in pieces and starts with the first.
	comic.pages[0].blocks.append({"id":2,"eligible":true,"language":"zh","text":"请等一下，付钱的人快回来了。我们先去买东西吧，你们在这里等我一下好吗？那边好像有一家商店。"})
	check(files.comic_reader_read(1003,0,2,"Xiaoyu",1.0) and status(1003).speech=="preparing","A long bubble")
	check(await until(func(): return status(1003).speech=="speaking",90) and not comic.speech.ready(comic._request(0,2).key),"Starts before it is finished")
	files.comic_reader_stop()
	check(status(1003).speech=="idle" and not comic.speech.audio.playing and status(1003).finished==1,"Stopped")
	# The page prepared ahead is known without another look.
	check(await until(func(): return comic.known.size()==2 and not comic._task,120),"Next page read ahead")
	OS.kill(comic._child.pid)
	files.comic_reader_clear()
	check(status(1003).state=="idle" and status(1003).epoch==0,"Left")
	check(files.comic_reader_begin(1004) and files.comic_reader_page(1004,1,second.get_width(),second.get_height(),second.get_data()),"Next document")
	check(await until(func(): return status(1004).state=="ready",10) and texts(1004)==[[1,"ja","日本の夏はとても暑い"]],"Known page %s"%[texts(1004)])
	# A translated page speaks its translation or nothing.
	check(files.comic_reader_translation_mode("a","zh") and not files.comic_reader_read(1004,1,0,"Xiaoyu",1.0),"Waits for the translation")
	check(not files.comic_reader_translations(1004,"b","[]") and not files.comic_reader_translations(1003,"a","[]")
		and not files.comic_reader_translations(1004,"a",JSON.stringify([{"page":1,"id":0,"text":" "}]))
		and files.comic_reader_translations(1004,"a",JSON.stringify([{"page":1,"id":0,"text":"日本的夏天非常热。"}])),"Current translations only")
	check(await until(func(): return status(1004).ready_audio==1,60),"Translation spoken into memory")
	check(comic._request(1,0).language=="zh" and files.comic_reader_read(1004,1,0,"Xiaoyu",1.0) and status(1004).speech=="speaking","Translation read")
	# The page reader was lost above. The next new page starts another.
	files.comic_reader_translation_mode("original","")
	files.comic_reader_speech_enabled(false)
	check(not files.comic_reader_read(1004,1,0,"Xiaoyu",1.0) and comic.speech.bubbles.is_empty() and comic.speech.engine.child.is_empty(),"Speech off")
	check(files.comic_reader_begin(1005),"New document")
	var plain := Image.create(64,48,false,Image.FORMAT_RGB8)
	plain.fill(Color(0.3,0.3,0.3))
	files.comic_reader_page(1005,0,64,48,plain.get_data())
	await until(func(): return status(1005).state!="recognizing",60)
	if status(1005).state=="unavailable":
		files.comic_reader_begin(1006)
		files.comic_reader_page(1006,0,64,48,plain.get_data())
		await until(func(): return status(1006).state!="recognizing",60)
		check(status(1006).state=="ready","A lost page reader is replaced")
	else: check(status(1005).state=="ready","A lost page reader is replaced")
	await turned(comic,first,second,plain)
	await pieces(comic,first,second)
	files.comic_reader_release()
	check(comic._child.is_empty() and comic.known.is_empty(),"Released")
	files.comic_reader_speech_enabled(true)

func show_page(epoch: int,index: int,image: Image,ahead := false) -> bool:
	if ahead: return files.comic_reader_ahead(epoch,index,image.get_width(),image.get_height(),image.get_data())
	return files.comic_reader_page(epoch,index,image.get_width(),image.get_height(),image.get_data())

## A strip's sections: many, each told once, let go of one by one, and spoken when asked for.
func pieces(comic: Node,first: Image,second: Image) -> void:
	check(files.comic_reader_begin(1020) and not files.comic_reader_page(1020,2,first.get_width(),first.get_height(),first.get_data()) and not files.comic_reader_forget(1020,0),"Facing pages are two")
	check(files.comic_reader_sections(1021) and show_page(1021,31,first) and show_page(1021,4,second) and not show_page(1021,32,first) and not show_page(1021,4,second),"Up to 32 sections")
	check(await until(func(): return comic.pages.size()==2,60) and texts(1021).size()==3,"Both read %s"%[texts(1021)])
	var seen := int(status(1021).revision)
	files.comic_reader_forget(1021,4)
	check(status(1021).pages.map(func(page): return int(page.page))==[31] and show_page(1021,4,second),"One is let go of and its place is free")
	check(await until(func(): return comic.pages.size()==2,20) and status(1021,seen).pages.map(func(page): return int(page.page))==[4],"Only the new one is told")
	await until(func(): return not comic._task,20)
	check(comic.speech.bubbles.values().all(func(bubble): return bubble.complete),"Nothing is spoken unasked")
	files.comic_reader_configure("Yuewen","auto")
	files.comic_reader_speech_enabled(true)
	var block := int(comic.pages[31].blocks.filter(func(row): return row.eligible)[0].id)
	check(files.comic_reader_queue(1021,31,block) and not files.comic_reader_queue(1021,31,999) and not files.comic_reader_queue(1020,31,block),"Asked for by its number %d of %s"%[block,[comic.speaking,comic.voice,comic.target]])
	check(await until(func(): return status(1021).ready_audio==1,60),"and spoken into memory")
	files.comic_reader_configure("Xiaoyu","auto")
	files.comic_reader_speech_enabled(false)

## Turning pages faster than they are read.
func turned(comic: Node,first: Image,second: Image,plain: Image) -> void:
	comic.known.clear()
	comic.known_order.clear()
	check(files.comic_reader_begin(1010) and show_page(1010,0,first),"A page to turn over")
	await until(func(): return comic._job.get("sent",false),20)
	var old: Dictionary = comic._job
	check(files.comic_reader_begin(1011) and show_page(1011,0,second),"The page after it")
	await until(func(): return comic._job!=old,20)
	check(old.dropped and comic.known.is_empty() and status(1011).state=="recognizing","The old page is given up and not taken for a result")
	check(await until(func(): return status(1011).state=="ready",60) and texts(1011)==[[0,"ja","日本の夏はとても暑い"]],"The new page is read %s"%[texts(1011)])
	# The page being read ahead is the right one of the next two.
	check(show_page(1011,0,first,true),"One page ahead")
	await until(func(): return comic._job.get("sent",false) and comic._job.ahead,20)
	old = comic._job
	check(old.ahead and files.comic_reader_begin(1012) and show_page(1012,0,plain) and show_page(1012,1,first),"Turned to it")
	check(await until(func(): return texts(1012).size()==2,60) and not old.dropped,"It is not started over")
	# Leaving the pictures ends the work as well.
	comic.known.clear()
	files.comic_reader_begin(1013)
	show_page(1013,0,second)
	await until(func(): return comic._job.get("sent",false),20)
	old = comic._job
	files.comic_reader_clear()
	check(await until(func(): return not comic._task,20) and old.dropped and comic.known.is_empty() and status(1013).state=="idle","Left while reading")

## Points from in front of the picture at a place on it.
func point(photo: Node,uv: Vector2) -> void:
	var axis: Vector3 = photo.panel.global_basis.z.normalized()
	app.aim = [photo.panel.to_global(photo.comic.position(uv))+axis,-axis]

func viewer() -> void:
	var menu: Node = app.recent_menu
	var photo: Node = app.photo
	menu.media_filter = 2
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":folder.substr(0,3),"title":"Disk"},{"id":folder,"title":"Comics"}])
	menu._load_section()
	var uri := Files.video_uri(folder.path_join("1.png"))
	check(await until(func(): return menu.rows.any(func(row): return row.get("uri","")==uri)),"Pictures listed")
	if failed: return
	menu._choose(menu.rows.filter(func(row): return row.get("uri","")==uri)[0])
	check(await until(func(): return app.photo_active and photo._texture!=null and not photo.loading),"Picture on screen")
	var reader: RefCounted = photo.comic
	var bar: Node = app.photo_menu
	check(reader.supported() and not reader.active() and (files._comics==null or files._comics._child.is_empty()),"Nothing runs until asked")
	if not bar.visible: bar.toggle()
	await process_frame
	var offered: Array = bar._buttons.filter(func(button): return button.target in [bar.PHOTO_TRANSLATION,bar.PHOTO_COMIC_VOICE])
	check(offered.size()==2 and offered.all(func(button): return button.get("enabled",false)),"Reading and translation in the picture bar")
	bar._activate(bar.PHOTO_COMIC)
	bar.toggle()
	check(reader.enabled and await until(func(): return reader.state=="ready",120),"Page read from the viewer "+str(reader.state))
	check(reader.readable_count()==2,"Two bubbles")
	var before: int = files._comics.speech.finished
	point(photo,Vector2(270.0/900,210.0/800))
	check(await until(func(): return reader.speech_state=="speaking",90),"Pointing at a bubble reads it %s active=%s"%[reader.speech_state,app._active_menu()])
	check(await until(func(): return files._comics.speech.finished==before+1,30),"To its end")
	app.aim = null
	# Translation covers the page and is what the voice says. Its answers are given here.
	var words: RefCounted = reader.translation
	words.llm_only = true
	check(words.option("translation_target","zh-Hans") and words.option("translation_enabled",true),"Translation on")
	reader.refresh_mode()
	check(await until(func(): return words.entries.size()==1,60),"Only the foreign bubble is translated %d"%words.entries.size())
	if words.entries.size()==1:
		words.cache[words.entries[0].key] = {"text":"我们要去哪里？","provider":"test"}
		words._overlay_dirty = true
		check(await until(func(): return reader._speech_ready.size()==2,20),"Both can be read")
		check(files._comics._request(0,1).get("text","")=="我们要去哪里？" and files._comics._request(0,1).language=="zh","The translation is spoken")
		check(await until(func(): return photo.material.get_shader_parameter("comic_overlay_enabled")==true,10),"The translation is shown")
	check(photo.select_image(1,1) and await until(func(): return photo.index==1 and not photo.loading,20),"Next picture")
	check(await until(func(): return reader.readable_count()==1 and words.entries.size()==1 and words.entries[0].source=="ja",120),"Next page read")
	photo.close_image()
	await process_frame
	check(not reader.enabled and not words.enabled and files._comics._child.is_empty() and files._comics.speech.engine.child.is_empty(),"All closed with the picture")

## A long page as a strip: read in sections that share a stretch, pointed at and read out.
func strip() -> void:
	var first := Drawn.page(Drawn.FIRST)
	var second := Drawn.page(Drawn.SECOND)
	var long := Image.create_empty(900,3200,false,Image.FORMAT_RGB8)
	for index in 4: long.blit_rect([first,second][index%2],Rect2i(0,0,900,800),Vector2i(0,index*800))
	DirAccess.make_dir_recursive_absolute(folder.path_join("strip"))
	long.save_png(folder.path_join("strip/a.png"))
	first.save_png(folder.path_join("strip/b.png"))
	var menu: Node = app.recent_menu
	var photo: Node = app.photo
	if not menu.visible: app._show_recent_menu()
	menu.media_filter = 2
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":folder.substr(0,3),"title":"Disk"},{"id":folder.path_join("strip"),"title":"Strip"}])
	menu._load_section()
	var uri := Files.video_uri(folder.path_join("strip/a.png"))
	check(await until(func(): return menu.rows.any(func(row): return row.get("uri","")==uri)),"Strip listed")
	if failed: return
	menu._choose(menu.rows.filter(func(row): return row.get("uri","")==uri)[0])
	check(await until(func(): return app.photo_active and photo._texture!=null and not photo.loading),"The long page is on show")
	menu.dismiss()
	photo.set_layout_mode(5)
	var reader: RefCounted = photo.comic
	var wrap: Node = photo.wrap
	app._show_player_menu()
	await process_frame
	var bar: Node = app.photo_menu
	check(bar._buttons.filter(func(button): return button.target in [bar.PHOTO_TRANSLATION,bar.PHOTO_COMIC_VOICE] and button.enabled).size()==2,"Both are offered for a strip")
	bar._activate(bar.PHOTO_COMIC)
	bar.toggle()
	check(reader.enabled,"Reading aloud goes on")
	if failed: return
	check(await until(func(): return reader.sections!=null and reader.sections.known.size()>=2 and reader.sections._waiting.is_empty() and not reader.sections._more,60),"Its sections are read %s %s %s"%[reader.state,reader.sections.known.values().map(func(section): return section.state) if reader.sections else [],wrap.pages.pages.values().map(func(entry): return [entry.get("state"),entry.get("native")])])
	if failed: return
	wrap.jump(0,0.7)
	await create_timer(0.3).timeout
	check(await until(func(): return reader.sections._waiting.is_empty() and not reader.sections._more and reader.sections._thread==null,60),"and those further down")
	var found: Array = reader.sections.live.map(func(one): return [one.at,roundi((one.rect.get_center().y*[3200.0,800.0][one.at]+[0,3200][one.at])/800.0-0.5),one.block.text])
	found.sort()
	var wanted := [[0,0,"WHERE ARE WE GOING?"],[0,0,"今天天气真好我们出去玩吧"],[0,1,"日本の夏はとても暑い"],[0,2,"WHERE ARE WE GOING?"],[0,2,"今天天气真好我们出去玩吧"],[0,3,"日本の夏はとても暑い"],[1,4,"WHERE ARE WE GOING?"],[1,4,"今天天气真好我们出去玩吧"]]
	check(found==wanted,"Each bubble once and where it is drawn: %s"%[found])
	var before: int = files._comics.speech.finished
	check(await until(func(): return wrap.resting(),5),"At rest")
	for one in reader.sections.live.filter(func(item): return item.at==0 and item.rect.position.y*3200>1600 and item.block.text==wanted[1][2]):
		var cell: Dictionary = wrap._walk(wrap._window().x,wrap._window().y).filter(func(item): return item.at==0)[0]
		var middle: Vector2 = one.balloon.get_center()
		var spot: Vector3 = preload("res://scripts/comic_arc.gd").point(wrap._frame(),wrap.view().distance,wrap.zero+(cell.from+(cell.to-cell.from)*middle.y)/wrap._k(),(middle.x-0.5)*wrap._height())
		var eye: Vector3 = app.xr_camera.global_position
		app.aim = [eye,(spot-eye).normalized()]
	check(app.aim!=null and await until(func(): return reader.speech_state=="speaking",40),"Pointing at a bubble of the strip reads it "+str(reader.speech_state))
	check(await until(func(): return files._comics.speech.finished==before+1,30),"to its end")
	app.aim = null
	photo.set_layout_mode(0)
	check(await until(func(): return not photo.loading and photo._texture!=null and reader.state in ["ready","no_dialogue"] and reader.pages.size()==1,60),"One picture reads as one page again "+str(reader.state))
	photo.close_image()
	await process_frame
	check(not reader.enabled and files._comics._child.is_empty(),"All closed again")

func finish() -> void:
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
