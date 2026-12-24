extends SceneTree
## Books of a share, a drive and a Komga server, and the reading progress that goes back.
var http := TCPServer.new()
var peers := {}
var told := [] # progress the server was sent: [route, body]
var asked := []
var epub := PackedByteArray()
var download := true
var remote := {}
var checks := 0
var failed := 0
var files: Node
var answers := {}
var pages := {}
var volumes := {} # numbered apart from books

const CHAPTERS := ["OEBPS/one.xhtml","OEBPS/two.xhtml","OEBPS/three.xhtml"]

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed += 1
	push_error("PCVR_TEST "+label)

func chapter(n: int) -> String:
	var text := "<html><body><h1>Chapter %d</h1>"%(n+1)
	for i in 60: text += "<p>Line %d of chapter %d, long enough to fill the width of a page and wrap once or twice.</p>"%[i,n+1]
	return text+"</body></html>"

func make_epub(path: String) -> void:
	var pack := ZIPPacker.new()
	check(pack.open(path)==OK,"Create EPUB")
	var items := ""
	var spine := ""
	for i in 3:
		items += '<item id="c%d" href="%s" media-type="application/xhtml+xml"/>'%[i,CHAPTERS[i].get_file()]
		spine += '<itemref idref="c%d"/>'%i
	items += '<item id="art" href="front.png" media-type="image/png" properties="cover-image"/>'
	var entries := {"mimetype":"application/epub+zip","META-INF/container.xml":'<container><rootfiles><rootfile full-path="OEBPS/book.opf"/></rootfiles></container>',
		"OEBPS/book.opf":'<package><metadata><title>Far Book</title><language>en</language></metadata><manifest>%s</manifest><spine>%s</spine></package>'%[items,spine]}
	for i in 3: entries[CHAPTERS[i]] = chapter(i)
	for name: String in entries:
		pack.start_file(name)
		pack.write_file(str(entries[name]).to_utf8_buffer())
		pack.close_file()
	var art := Image.create(600,900,false,Image.FORMAT_RGB8)
	art.fill(Color.RED)
	pack.start_file("OEBPS/front.png")
	pack.write_file(art.save_png_to_buffer())
	pack.close_file()
	pack.close()

func answer(request: String,body: String) -> Array:
	var route := request.get_slice(" ",0)+" "+request.get_slice(" ",1)
	asked.append(route)
	if route=="GET /plain/book.epub": return [200,"application/epub+zip",epub]
	if route=="GET /plain/missing.epub": return [404,"text/plain",PackedByteArray()]
	var book := route.get_slice("/api/v1/books/",1).get_slice("/",0)
	if route=="GET /api/v1/books/pages1":
		return [200,"",{"id":"pages1","metadata":{"title":"Pictures"},"media":{"mediaProfile":"DIVINA","status":"READY","pagesCount":9},
			"readProgress":{"page":4,"completed":false}}]
	if route=="GET /api/v1/books/epub1":
		return [200,"",{"id":"epub1","sizeBytes":epub.size(),"metadata":{"title":"Far Book"},"media":{"mediaProfile":"EPUB","status":"READY","pagesCount":30},
			"readProgress":{"page":12,"completed":false}}]
	if route.ends_with("/progression"):
		if route.begins_with("PUT"):
			told.append([book,JSON.parse_string(body)])
			return [204,"",PackedByteArray()]
		return [200,"",remote]
	if route=="GET /api/v1/books/epub1/file": return [200,"application/epub+zip",epub] if download else [403,"text/plain",PackedByteArray()]
	if route=="GET /api/v1/books/epub1/positions":
		var rows := []
		for i in 3:
			for part in 4: rows.append({"href":CHAPTERS[i],"type":"application/xhtml+xml","locations":{"progression":part/4.0,"position":i*4+part+1}})
		return [200,"",{"total":rows.size(),"positions":rows}]
	if route=="GET /api/v1/books/epub1/manifest":
		var order := []
		for i in 3: order.append({"href":"http://127.0.0.1/api/v1/books/epub1/resource/"+CHAPTERS[i],"type":"application/xhtml+xml"})
		return [200,"",{"metadata":{"title":"Far Book"},"readingOrder":order,"resources":[],"toc":[]}]
	for i in 3:
		if route=="GET /api/v1/books/epub1/resource/"+CHAPTERS[i]: return [200,"application/xhtml+xml",chapter(i).to_utf8_buffer()]
	print("PCVR_BOOKS unexpected ",route)
	return [404,"text/plain",PackedByteArray()]

func _process(_delta: float) -> bool:
	while http.is_connection_available(): peers[http.take_connection()] = PackedByteArray()
	for peer: StreamPeerTCP in peers.keys():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()>0: peers[peer] += peer.get_data(peer.get_available_bytes())[1]
		var text: String = peers[peer].get_string_from_utf8()
		var head := text.find("\r\n\r\n")
		if head<0: continue
		var length := 0
		for line in text.left(head).split("\r\n"):
			if line.to_lower().begins_with("content-length:"): length = int(line.get_slice(":",1))
		if peers[peer].size()<head+4+length: continue
		var reply := answer(text,text.substr(head+4))
		var body: PackedByteArray = reply[2] if reply[2] is PackedByteArray else JSON.stringify(reply[2]).to_utf8_buffer()
		peer.put_data(("HTTP/1.1 %d X\r\nContent-Type: %s\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[reply[0],reply[1] if reply[1] else "application/json",body.size()]).to_utf8_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func wait(condition: Callable,ms := 12000) -> bool:
	var until := Time.get_ticks_msec()+ms
	while Time.get_ticks_msec()<until:
		if condition.call(): return true
		await process_frame
	return false

func style(more := {}) -> String:
	return JSON.stringify({"columns":24,"paper":"#fff8e8","ink":"#222222","faint":"#888888","font":"","picture":"","picture_strength":0.3,"spacing":1.6,
		"paragraph":0.4,"measure":0.9,"reading_cover":false,"at":"","komga_saved":0.0,"komga_web":false,"komga_back":false}.merged(more,true))

func open(uri: String,more := {}) -> Dictionary:
	var id: int = files.book_open(uri,style(more))
	if id<=0: return {"id":id,"state":"refused"}
	await wait(func(): return answers.has(id),40000)
	return answers.get(id,{}).merged({"id":id})

func leftovers() -> int:
	return DirAccess.get_files_at("user://reading-copies").size() if DirAccess.dir_exists_absolute("user://reading-copies") else 0

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var local := ProjectSettings.globalize_path("user://far.epub")
	make_epub(local)
	epub = FileAccess.get_file_as_bytes(local)
	check(http.listen(0,"127.0.0.1")==OK,"Fixture listener")
	var base := "http://127.0.0.1:%d"%http.get_local_port()
	files = preload("res://pcvr/network.gd").new()
	root.add_child(files)
	files._saved["home"] = {"id":"home","kind":"server","name":"Books","provider":"komga","url":base,"username":"demo","token":"demo"}
	files._saved["dav"] = {"id":"dav","kind":"cloud","name":"Drive","provider":"webdav","url":base+"/plain","username":"demo","password":"demo"}
	files.book_ready.connect(func(id,payload): answers[id] = JSON.parse_string(payload))
	files.book_page.connect(func(id,page,path): pages[[id,page]] = files.take_book_page(path))
	files.archive_ready.connect(func(id,payload): volumes[id] = JSON.parse_string(payload))
	var before := leftovers()

	var book: Dictionary = await open("cloud://dav/book.epub")
	check(book.get("state")=="ready" and book.get("title")=="Far Book" and int(book.get("pages",0))>3 and book.chapters.size()==3,"A book of a drive: %s"%[book.get("error",book.get("pages"))])
	check(files.book_render(book.id,0,1024) and await wait(func(): return pages.has([book.id,0])) and pages[[book.id,0]]!=null,"Its first page")
	check(leftovers()==before+1,"One private copy while it is open")
	check(not book.has("cover_jpg"),"No cover that nobody asked for")
	files.book_close(book.id)
	check(await wait(func(): return leftovers()==before,3000),"The copy goes with the book")
	book = await open("cloud://dav/book.epub",{"reading_cover":true})
	var picture := Image.new()
	check(picture.load_jpg_from_buffer(Marshalls.base64_to_raw(str(book.get("cover_jpg",""))))==OK and picture.get_size()==Vector2i(384,576) \
		and picture.get_pixel(100,100).r>0.9 and picture.get_pixel(100,100).b<0.1,"The cover for its card: %s"%picture.get_size())
	files.book_close(book.id)
	check(await wait(func(): return leftovers()==before,3000),"That copy goes too")
	book = await open("cloud://dav/missing.epub")
	check(book.get("state")=="error" and book.get("error")=="BOOK_UNAVAILABLE","A book that is not there: %s"%book)
	check((await open("cloud://other/book.epub")).state=="refused","An unknown drive")
	check((await open("https://invalid/book.epub")).state=="refused","No address of its own")

	var helper := preload("res://pcvr/services.gd").new() # A share's file has a path here.
	var copies := {"folder":ProjectSettings.globalize_path("user://reading-copies"),"mark":"0123456789abcdef"}
	check(helper.send({"op":"book","file":local,"name":"far.epub"}.merged(copies)).get("title")=="Far Book" and leftovers()==before+1,"A book of a share")
	check(helper.send({"op":"book","file":local.get_base_dir(),"name":"far.epub"}.merged(copies)).get("error")=="BOOK_UNAVAILABLE" and leftovers()==before,"Only a file")
	helper.close()

	# Pictures: the server's newer page wins over the place kept here, then hears of the last turn only.
	remote = {"modified":"2026-12-20T10:00:00Z","device":{"id":"another","name":"Tablet"},"locator":{"href":"pages/4","locations":{"position":4}}}
	book = await open("medialib://home/book/pages1.pages",{"at":"0/1/0","komga_saved":1000.0})
	check(book.get("state")=="ready" and int(book.get("pages",0))==9 and book.get("komga_at")=="0/3/0","Continue where another device stopped: %s"%[book.get("komga_at")])
	for at in ["5","6","7"]: files.komga_book_turn(book.id,at,false)
	check(await wait(func(): return not told.is_empty(),5000),"Turns reach the server")
	check(told.size()==1 and told[0][0]=="pages1" and told[0][1].locator.href=="pages/7" and int(told[0][1].locator.locations.position)==7 and told[0][1].device.name=="Thru3D","Only the last of three: %s"%[told])
	files.komga_book_turn(book.id+1,"8",false)
	files.book_close(book.id)
	book = await open("medialib://home/book/pages1.pages",{"at":"0/1/0","komga_saved":4000000000.0})
	check(book.get("state")=="ready" and book.get("komga_at")==null,"The newer place here is kept")
	files.book_close(book.id)
	told.clear()
	# The same volume in the picture viewer.
	var opened: int = files.pdf_open("medialib://home/book/pages1.pages")
	check(await wait(func(): return volumes.has(opened)),"Open the volume")
	var volume: Dictionary = volumes.get(opened,{})
	check(int(volume.get("source_file",{}).get("read_page",0))==4 and float(volume.source_file.get("modified",0))>1.7e9 and volume.source_file.own_device==false,"The viewer learns of the other device")
	files.komga_page_turn(str(volume.session),2)
	files.komga_page_turn(str(volume.session),3)
	files.komga_page_turn(str(volume.session),99)
	check(await wait(func(): return not told.is_empty(),5000) and told.size()==1 and told[0][1].locator.href=="pages/3","The viewer's page")
	files.set_playback_privacy("local",false)
	told.clear()
	files.komga_page_turn(str(volume.session),5)
	await create_timer(1.8).timeout
	check(told.is_empty(),"Nothing is sent without network history")
	files.set_playback_privacy("all",false)
	files.pdf_close(str(volume.session))

	# A server's own book file.
	remote = {"modified":"2026-12-20T10:00:00Z","device":{"id":"another","name":"Tablet"},"locator":{"href":CHAPTERS[1],"locations":{"progression":0.5,"position":7}}}
	book = await open("medialib://home/book/epub1.epub",{"at":"0/0/0","komga_saved":1000.0})
	check(book.get("state")=="ready" and int(book.get("pages",0))>3 and str(book.get("komga_at")).begins_with("1/"),"A server's EPUB at the other device's place: %s"%[book.get("komga_at",book.get("error"))])
	var last: String = book.at.back()
	files.komga_book_turn(book.id,"2/3/0",false)
	files.komga_book_turn(book.id,last,true)
	files.book_close(book.id) # at once: the turn still goes
	check(await wait(func(): return not told.is_empty(),8000),"A turn made just before closing")
	check(told.size()==1 and told[0][1].locator.href==CHAPTERS[2] and int(told[0][1].locator.locations.position)==12,"The end of the book: %s"%[told])
	check(await wait(func(): return leftovers()==before,5000),"No copy stays")
	told.clear()
	download = false
	book = await open("medialib://home/book/epub1.epub",{"at":"0/0/0","komga_saved":1000.0})
	check(book.get("state")=="ready" and int(book.get("komga_chapter",-1))==1 and int(book.get("komga_count",0))==3 and book.contents[2].komga_at=="2/0/0","One chapter at a time without download rights: %s"%[book.get("error",book.get("komga_chapter"))])
	check(files.book_render(book.id,0,1024) and await wait(func(): return pages.has([book.id,0])) and pages[[book.id,0]]!=null,"A page of that chapter")
	files.komga_book_turn(book.id,str(book.at[1]),false)
	check(await wait(func(): return not told.is_empty(),5000) and told[0][1].locator.href==CHAPTERS[1],"Its place")
	files._store("home",{})
	files.book_close(book.id)
	files.queue_free()
	http.stop()
	for i in 3: await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed>0)
	quit(1 if failed else 0)
