extends "res://tests/test_komga_shelf.gd"
const Compact := preload("res://tests/test_compact_library.gd")
const Recent := preload("res://scripts/recent_files.gd")
class Pages extends Platform:
	func pdf_retain(_ref: String) -> bool: return true
	func open_photo(_uri: String) -> int: return 201
	func cancel_photo(_id: int) -> void: pass
	func release_photo(_id: int) -> void: pass
	signal book_ready(id: int, payload: String)
	signal book_page(id: int, page: int, path: String)
	func book_open(_uri: String, _style: String) -> int: return 7
	func book_close(_session: int) -> void: pass
	func book_render(_session: int, _page: int, _edge: int) -> bool: return true
	func mobi_open(uri: String, _meta: String) -> int: opened = uri; return 71

func _run() -> void:
	for before in ["empty", "recent", "local"]:
		for via in ["back","stop","skip","capture"]:
			await probe_return(before,via)
	await probe_recent()
	print("RESULT ",checks," ",failures)
	quit(0 if failures.is_empty() else 1)

func probe_return(before: String, via: String) -> void:
	var main := Compact.Harness.new(); root.add_child(main)
	var platform := Pages.new()
	var video := Compact.Video.new(); main.add_child(video); main.video=video; video.set_process(false); video.platform=Compact.Host.new()
	var photo := Compact.Photo.new(); main.add_child(photo); main.photo=photo; photo.set_process(false); photo.platform=platform
	var player := Compact.Player.new(); main.add_child(player); main.video_menu=player; main.player_menu=player; player.set_process(false); player.state_provider=main._menu_state
	var bar := Compact.PhotoMenu.new(); main.add_child(bar); bar.set_process(false); main.photo_menu=bar; bar.state_provider=photo.snapshot; bar.queue_provider=func(): return photo.queue
	var menu := Menu.new(); main.add_child(menu); main.recent_menu=menu; menu.set_process(false)
	menu.attach_platform(platform)
	menu.current_file_provider=func(): return main._viewer().local_uri
	menu.catalog=Recent.new("user://komga-return-%d"%Time.get_ticks_usec())
	menu.chosen.connect(main._on_library_chosen)
	player.expanded_library=menu; bar.expanded_library=menu
	for panel in [player,bar,menu]: panel.layout_head_provider=main._head_pose
	main._show_recent_menu()
	if before=="local": menu.section=Menu.Section.LOCAL
	if before!="empty":
		main.platform_plugin=platform
		main.book=preload("res://scripts/book_reader.gd").new();main.add_child(main.book);main.book.set_process(false)
		main.book.closed.connect(main._on_book_closed)
		menu._choose({"uri":"file:///prior.epub","title":"prior.epub","kind":"book"})
		check(main.book.active,"prior reader open")
		main.book.close_book()
		check(not main.book.active and menu.visible and menu._playback_context.is_empty(),"prior reader releases its return location")
	menu.section=Menu.Section.MEDIA_SERVER
	var b:RefCounted=menu.server_browser
	b.server={"id":"srv","provider":"komga","name":"Books"}
	b.capabilities={"home_layout":"libraries","artwork":true,"bookshelf":true,"sorts":["created_at","title","volume"],"navigation":["series","readlists","collections"]}
	var book:={"id":"b-B","title":"Vol 1","kind":"pdf","uri":"medialib://srv/book/B.pages","format":"Comic","ready":true,"has_cover":true}
	b.view="scenes"; b.library_id="L"; b.query={"parent_id":"s-S","mode":"folders","q":"test","page":1}; b.entries=[book]; b.total=1; b.end_reached=true
	menu.refresh()
	if via=="skip": b.display_preferences["srv"]={"skip_book_details":true}
	b.shelf.open(book)
	if via!="skip":
		answer(platform,b,"book_info",{"detail":book})
		b.action(Browser.ACTION+80)

	var entries := []
	for i in 3: entries.append({"title":"page","uri":"pdfpage://71/%d" % i,"kind":"image","pdf_page":i,"pdf_pages":3})
	menu.archives.accept_result(71,JSON.stringify({"state":"ready","session":"71","source_file":{"read_page":2},"entries":entries}))
	menu.archives.tick()
	check(main.photo_active and main._has_open_media() and photo.archive_origin==book.uri,"open")
	if via=="capture":
		b.query.q="other"; b.view="home"; b.history.clear()
	if via!="stop": main._navigate_back()
	else: main._on_photo_action("stop")
	check(menu.visible and not main.photo_active and b.query.q=="test" and menu.section == Menu.Section.MEDIA_SERVER,"route "+before+" "+via)
	check(b.view==("scenes" if via=="skip" else "book_info"),"return to opening view")
	if via=="capture": check(not b.history.is_empty(),"return stack survives browsing")
	menu.visible=false; main.queue_free(); await process_frame; platform.free()

func probe_recent() -> void:
	var platform:=Pages.new()
	var menu:=Menu.new();root.add_child(menu);menu.set_process(false);menu.attach_platform(platform)
	menu.catalog=Recent.new("user://komga-history-%d"%Time.get_ticks_usec())
	for row in [["medialib://srv/book/B.pages","Komga","pdf"],["file:///A.pdf","A.pdf","pdf"],["file:///B.mobi","B.mobi","book"],["file:///C.epub","C.epub","book"],["file:///D.cbz","D.cbz","archive"]]:
		menu.catalog.opened(row[0],row[1],false,row[2])
	menu.catalog.set_reading("file:///B.mobi","magazine",2,3,true,true)
	menu.view_mode="grid";menu.toggle()
	var picked:=[]
	menu.chosen.connect(func(uri,_title): picked.append(uri))
	for kind in [0,2,4]:
		menu.media_filter=kind;menu.refresh()
		var count := menu._buttons.filter(func(button):return button.has("thumbnail_row")).size()
		check(count==(5 if kind==0 else 4),"reading cards with covers in filter %d" % kind)
	menu.media_filter=0;menu.refresh()
	for item in menu.rows.duplicate(true):
		if item.title in ["B.mobi","A.pdf","Komga"]:
			menu._choose(item)
			check(menu.archives.opened and menu.archives.mobi==(item.title=="B.mobi"),"default reader "+item.title)
			menu.archives.close()
			if not menu.visible:menu.toggle()
	menu.free();platform.free()
	await process_frame
