extends "res://tests/test_pdf_reading.gd"
const Compact := preload("res://tests/test_compact_library.gd")
const History := preload("res://scripts/recent_files.gd")
func run() -> void:
	var host := Host.new()
	var folder := ProjectSettings.globalize_path("res://../../build/reading-cards")
	DirAccess.make_dir_recursive_absolute(folder)
	for i in 3:
		var image := Image.create(120+20*i,200,false,Image.FORMAT_RGBA8)
		image.fill([Color.RED,Color.BLUE,Color.GREEN][i])
		var path := folder.path_join("image-%d.png"%i); image.save_png(path); host.paths.append(path)
	var main:= Compact.Harness.new(); root.add_child(main)
	var menu:= Library.new();menu.platform=host; main.add_child(menu);main.recent_menu=menu;menu.set_process(false)
	var path:=folder.path_join("reading-%d"%Time.get_ticks_usec())
	menu.catalog=History.new(path)
	var photo:=Photo.new();photo.platform=host;photo.catalog=menu.catalog;main.photo=photo;main.photo_active=true;main.add_child(photo)
	host.photo_ready.connect(photo._on_ready)
	menu.chosen.connect(func(uri,title):
		if not uri.begins_with("pdfpage://"):return
		var item:Dictionary=menu.archives.history_entry()
		photo.open_image(uri,title,menu.archives.image_queue(),menu.collections.selected_location,{},item)
		photo.archive_origin=item.uri)
	var favorites:=[]
	for filename in ["a.pdf","a.mobi","b.mobi","A.pages","B.pages"]:
		menu.visible=true
		var remote:bool=filename.ends_with("pages")
		var uri:String=("medialib://srv/book/" if remote else "file:///test/")+filename
		var row:={"title":filename,"uri":uri,"kind":"book" if filename.ends_with("mobi") else "pdf"}
		if remote:
			menu.section=Library.Section.MEDIA_SERVER
			menu.server_browser.server={"provider":"komga","id":"srv"}
			menu.server_browser.folder_path=[{"id":"s-S","title":"Series","shelf_group":"series"}]
			row.id="b-"+filename.get_slice(".",0);row.series_id="S"
			menu.archives.open(row)
		else:
			menu.section=Library.Section.LOCAL;menu._local_stack=[{"id":"/test","title":"Test"}];menu.media_filter=2
			menu._choose(row)
		await opened(menu)
		if filename.ends_with("pdf"):
			check(menu.archives.browsing,"pdf index")
			menu._choose(menu.rows[0])
		await settle(photo)
		photo.set_layout_mode(4); await settle(photo)
		photo.magazine.shift(1); await settle(photo)
		check(photo.index==1 and photo.snapshot().magazine_pages==2,"spread")
		var fav:Dictionary=main._favorite_target()
		favorites.append(fav)
		photo.close_image();menu.archives.close()
		check(menu.catalog.save(),"saved history")
		var history:=History.new(path);history.load_saved()
		var saved:Dictionary=history.lookup(uri)
		check(saved.get("book_at","")==("0/1/0" if remote or filename.ends_with("pdf") else "1/0/0"),"position "+filename)
		check(saved.reading.mode=="magazine" and saved.reading.page==2 and saved.reading.last==3,"spread metadata")
		if not remote:
			check(menu.Thumbnails.has(uri),"first image cover")
			menu.section=Library.Section.RECENT;menu.media_filter=0;menu.visible=true;menu.refresh()
			photo.reading_layout=0
			menu._choose(saved)
			await opened(menu); await settle(photo)
			check(photo.index==1 and photo.snapshot().magazine_pages==2 and not menu.archives.browsing,"direct resume "+filename)
			photo.close_image();menu.archives.close()
	check(favorites[3].uri!=favorites[4].uri and favorites[1].uri!=favorites[2].uri,"distinct stars in the same folder")
	check(host.refs.is_empty(),"released sessions")
	main.queue_free();await process_frame
	print("RESULT ",checks," failures=",failures)
	quit(0 if failures.is_empty() else 1)
