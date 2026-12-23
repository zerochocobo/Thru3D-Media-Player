extends SceneTree
## PDF from the library to the picture viewer and the book: local and WebDAV, page memory, refusals.
const Files := preload("res://pcvr/files.gd")
const LOCKED := ["eNqFkr9rFEEUx/sV7MVmmpRx3vzcXVi2MMmBeJLzTm2OFG/nx3nm3D12J5DYChY2/gO2FkoqOytt/NFaiH1aFS0EBUHcO0NWvYBTDMz3fT/vOzze2mCzt84uyIgRIFVxK8oyeu1g7ugGBpxVEzrAiWsIb6vDPI9caRcm/o95aaIb1V4ZCKOXp7YZiwWx0yHiFKS9atciy+70irNTvFjtj6F9CgAiAXbo0DXVXm1ck2V53kaUoSUaIv/+kOy69105CTeJEnnehNrh7ehL+eL10SGwRw8/HX57cvXNuXv3j86/f/Zql8317vMzyYO3/e9f3/34PO7ffdkLow9nPz79+XjR+Zg/zlArGXASserWnbs3nQVX01HA0mJt6Y12RkPC6YCsS7qdeWU1anSIKZdgJfc6sdKlXnkljUuFSZQBlSDnaD1HkCAUK1RqABKrIKfXM4c8ZcIax1WMXKY65iwxRQwcvWBgC46FRHTGO4E+VnFqE/AosQWcizHvRrlfOx8BiSM4OUQrJRTxpNNS8rtSdpqSKxoDtaqlqyw/RRPyDzbUOJ25ejHN0fSOIzEdVlW7a8vF2SpNfTAPRC9flzbHmVaGsdgyEAVgqplFaay2UvgYUyd0/n/HYnWbgHVYzkMJiNbWtrZ70S+fBu4Q",817]

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

class Share:
	var server := TCPServer.new()
	var peers := []
	var body := PackedByteArray()
	var asked := []
	var broken := false
	var stalled := false # Takes the request and never answers.
	var held := []
	var port := 0
	func start() -> bool:
		for candidate in range(47340,47370):
			if server.listen(candidate,"127.0.0.1")==OK:
				port = candidate
				return true
		return false
	func tick() -> void:
		while server.is_connection_available(): peers.append(server.take_connection())
		for peer in peers.duplicate():
			peer.poll()
			if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
				peers.erase(peer)
				continue
			if peer.get_available_bytes()<=0: continue
			var text: String = peer.get_utf8_string(peer.get_available_bytes())
			var range := RegEx.create_from_string("(?i)range: bytes=(\\d+)-(\\d+)").search(text)
			asked.append([text.get_slice(" ",1),text.contains("Authorization: Basic "+Marshalls.utf8_to_base64("reader:fixture")),range!=null])
			peers.erase(peer)
			if stalled:
				held.append(peer)
				continue
			if broken or not range:
				peer.put_data("HTTP/1.1 503 Busy\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8_buffer())
			else:
				var from := int(range.get_string(1))
				var end := mini(int(range.get_string(2)),body.size()-1)
				peer.put_data(("HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"%[from,end,body.size(),end-from+1]).to_utf8_buffer())
				peer.put_data(body.slice(from,end+1))
			peer.disconnect_from_host()

var failed := false
var checks := 0
var share := Share.new()
var app: Node
var menu: Node
var files: Node
var answers := {}
var folder := ProjectSettings.globalize_path("user://documents")

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(condition: Callable,seconds := 15.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		share.tick()
		if condition.call(): return true
		await process_frame
	return false

## Pages of 300 x 400 points, black above and red, green or blue below.
static func document(count: int) -> PackedByteArray:
	var kids := ""
	for page in count: kids += "%d 0 R "%(3+page*2)
	var objects := ["<</Type/Catalog/Pages 2 0 R>>","<</Type/Pages/Count %d/Kids[%s]>>"%[count,kids]]
	for page in count:
		var drawing: String = "0 0 0 rg 0 200 300 200 re f "+["1 0 0","0 1 0","0 0 1"][page%3]+" rg 0 0 300 200 re f"
		objects.append("<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 400]/Resources<<>>/Contents %d 0 R>>"%(4+page*2))
		objects.append("<</Length %d>>stream\n%s\nendstream"%[drawing.length(),drawing])
	var text := "%PDF-1.4\n"
	var table := ""
	for index in objects.size():
		table += "%010d 00000 n \n"%text.length()
		text += "%d 0 obj\n%s\nendobj\n"%[index+1,objects[index]]
	return (text+"xref\n0 %d\n0000000000 65535 f \n%strailer\n<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%EOF\n"%[objects.size()+1,table,objects.size()+1,text.length()]).to_utf8_buffer()

func save(name: String,bytes: PackedByteArray) -> String:
	var file := FileAccess.open(folder.path_join(name),FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	return Files.video_uri(folder.path_join(name))

func opened(uri: String) -> Dictionary:
	var id: int = files.pdf_open_at(uri,"{}")
	if id<=0: return {}
	await until(func(): return answers.get(id,{}).get("state","") in ["ready","error"])
	return answers.get(id,{}).merged({"id":id})

func fetched(uri: String) -> Image:
	var got := {}
	if not files.fetch_photo(uri,func(reply): got.merge(reply.merged({"done":true}))): return null
	await until(func(): return got.has("done"))
	var image := Image.new()
	return image if not got.get("bytes",PackedByteArray()).is_empty() and image.load_jpg_from_buffer(got.bytes)==OK else null

func shows(image: Image,color: Color) -> bool:
	if not image or image.is_empty(): return false
	var low := image.get_pixel(image.get_width()/2,image.get_height()*3/4)
	var high := image.get_pixel(image.get_width()/2,image.get_height()/4)
	return absf(low.r-color.r)+absf(low.g-color.g)+absf(low.b-color.b)<0.15 and high.get_luminance()<0.08

func helpers() -> int: return files._pdfs.open.values().filter(func(row): return row.helper!=null).size()

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var uri := save("图册 + 1.pdf",document(5))
	app = Harness.new()
	app.settings_path = "user://pcvr-pdf-tests.cfg"
	root.add_child(app)
	current_scene = app
	await process_frame
	app._show_recent_menu()
	menu = app.recent_menu
	files = menu.platform
	files.archive_ready.connect(func(id,payload): answers[id] = JSON.parse_string(payload))
	# Rules first, without any menu.
	var data := await opened(uri)
	var key := str(data.get("session",""))
	check(data.get("entries",[]).size()==5 and data.entries[4].pdf_page==4,"Five pages")
	if failed: return finish()
	check(shows(await fetched(data.entries[1].uri),Color.GREEN),"Page two")
	check((await fetched(data.entries[1].uri)).get_height()==4096,"Sharp enough to zoom")
	check(await until(func(): return files._pdfs.open[key].kept.size()>=3),"Following pages drawn ahead")
	OS.kill(files._pdfs.open[key].helper.child.pid)
	files._pdfs.open[key].kept.clear()
	await fetched(data.entries[4].uri)
	check(shows(await fetched(data.entries[4].uri),Color.GREEN),"A lost helper is replaced")
	check(files.pdf_retain(key),"Second reader")
	files.pdf_close(key)
	check(helpers()==1,"Kept for the first reader")
	files.pdf_close(key)
	check(helpers()==0 and files.fetch_photo(data.entries[0].uri,func(_reply): pass)==0,"Closed")
	for item in [["locked.pdf",Marshalls.base64_to_raw(LOCKED[0]).decompress(LOCKED[1],FileAccess.COMPRESSION_DEFLATE),"PDF_PASSWORD_UNSUPPORTED"],["broken.pdf","nothing".to_utf8_buffer(),"PDF_UNAVAILABLE"]]:
		data = await opened(save(item[0],item[1]))
		check(data.get("error","")==item[2],"Refused "+item[0])
		files.pdf_close(str(data.get("id",0)))
	check(files._pdfs.open.is_empty() and files.pdf_open("file:///C:/Windows/../secret.pdf")==-1 and files.pdf_open("https://example.invalid/a.pdf")==-1,"Unknown places")
	# A drive reached over WebDAV gives the account to the helper only.
	check(share.start(),"Drive on this computer")
	share.body = document(5)
	files._saved["dav"] = {"id":"dav","kind":"cloud","provider":"webdav","name":"Drive","url":"http://127.0.0.1:%d/dav"%share.port,"username":"reader","password":"fixture"}
	data = await opened("cloud://dav/Folder/%E5%9B%BE.pdf")
	check(data.get("entries",[]).size()==5 and not JSON.stringify(data).contains("fixture"),"Remote document")
	check(share.asked.size()>0 and share.asked.all(func(row): return row[0]=="/dav/Folder/%E5%9B%BE.pdf" and row[1] and row[2]),"Read in pieces, signed in")
	if data.get("entries",[]).size()==5:
		check(shows(await fetched(data.entries[2].uri),Color.BLUE),"Remote page")
		files._pdfs.expire("dav")
		check(helpers()==0 and files.fetch_photo(data.entries[3].uri,func(_reply): pass)==0,"Removed account")
	files.pdf_close(str(data.get("id",0)))
	await vanished()
	share.broken = true
	data = await opened("cloud://dav/Folder/%E5%9B%BE.pdf")
	check(data.get("error","")=="PDF_NETWORK_UNAVAILABLE","Drive unavailable")
	files.pdf_close(str(data.get("id",0)))
	files._saved.erase("dav")
	await library(uri)
	await book(uri)
	finish()

## An account that goes away while its server is silent: everyone who waits is told, once, at once.
func vanished() -> void:
	var pdfs = files._pdfs
	var told := []
	var listen := func(id,payload): told.append([id,JSON.parse_string(payload).get("state","")])
	files.archive_ready.connect(listen)
	share.stalled = true
	var id: int = files.pdf_open_at("cloud://dav/Folder/%E5%9B%BE.pdf","{}")
	check(await until(func(): return share.held.size()>0),"Silent server asked")
	pdfs.expire("dav")
	await until(func(): return told.any(func(row): return row[1]=="error"))
	for frame in 20: await process_frame
	check(told.filter(func(row): return row==[id,"error"]).size()==1,"Unopened document refused once %s"%str(told))
	files.pdf_close(str(id))
	# The cover is the last step of opening. Losing the account there is no success either.
	share.stalled = false
	told.clear()
	id = files.pdf_open_at("cloud://dav/Folder/%E5%9B%BE.pdf",JSON.stringify({"reading_cover":true}))
	check(await until(func(): return told.has([id,"ready"])),"Opened with its cover")
	told.clear()
	var early = pdfs.open[str(id)]
	pdfs._stop(early)
	early.jobs = [{"op":"page","index":0,"edge":384,"callback":pdfs._covered.bind(str(id),early)}]
	pdfs.expire("dav")
	await until(func(): return not told.is_empty())
	check(told.filter(func(row): return row==[id,"error"]).size()==1 and not told.has([id,"ready"]),"Refused before the cover %s"%str(told))
	files.pdf_close(str(id))
	files.archive_ready.disconnect(listen)
	# A page in hand and one waiting behind it, with a helper that neither answers nor ends, as on
	# a share that is gone.
	var data := await opened("cloud://dav/Folder/%E5%9B%BE.pdf")
	var document = pdfs.open[str(data.id)]
	pdfs._stop(document)
	var stuck = pdfs.Helper.new()
	stuck.child = OS.execute_with_pipe("powershell.exe",["-NoProfile","-Command","Start-Sleep 60"],true)
	var pid: int = stuck.child.pid
	stuck.child.pid = 0
	document.helper = stuck
	stuck.thread.start(pdfs._serve.bind(str(data.id),document,stuck))
	var heard := []
	for page in [3,4]: files.fetch_photo(data.entries[page].uri,func(reply): heard.append([page,reply.bytes.size(),reply.error]))
	check(await until(func(): return document.given.size()==1 and document.jobs.size()==1),"One in hand, one waiting")
	var begun := Time.get_ticks_msec()
	pdfs.expire("dav")
	check(Time.get_ticks_msec()-begun<200 and stuck.thread.is_alive(),"Not held up by a stuck helper")
	await until(func(): return heard.size()>=2,3)
	check(heard==[[3,0,"PDF_NETWORK_UNAVAILABLE"],[4,0,"PDF_NETWORK_UNAVAILABLE"]],"Waiting pages told %s"%str(heard))
	check(pdfs._retired.has(stuck),"Kept until it ends")
	OS.kill(pid)
	check(await until(func(): pdfs._reap(); return pdfs._retired.is_empty()),"Collected")
	files.pdf_close(str(data.id))
	share.stalled = false

func library(uri: String) -> void:
	menu.media_filter = 2
	menu.section = menu.Section.LOCAL
	menu._local_stack.assign([{"id":folder.substr(0,3),"title":"Disk"},{"id":folder,"title":"Documents"}])
	menu._load_section()
	check(await until(func(): return menu.rows.any(func(row): return row.get("uri","")==uri)),"PDF in the picture filter")
	var found: Array = menu.rows.filter(func(item): return item.get("uri","")==uri)
	if found.is_empty(): return
	var row: Dictionary = found[0]
	check(row.get("kind","")=="pdf","PDF row")
	var books = menu.archives
	menu._choose(row)
	check(await until(func(): return books.browsing),"Pages listed "+str(books.message))
	if not books.browsing: return
	var pages: Array = menu.rows.filter(func(item): return item.get("kind")=="image")
	check(pages.size()==5,"Five page rows")
	books.choose(pages[0])
	var photo: Node = app.photo
	check(await until(func(): return photo._texture!=null and not photo.loading),"First page on screen")
	check(app.photo_active and photo._texture and photo._texture.get_height()==4096,"Picture viewer at full size")
	check(photo.select_image(3,1),"Go to page four")
	check(await until(func(): return photo.index==3 and photo._texture!=null and not photo.loading and shows(photo._texture.get_image(),Color.RED)),"Page four on screen")
	var record: Dictionary = photo.catalog.lookup(uri)
	check(record.get("book_at","")=="0/3/0" and record.get("kind","")=="pdf","Page remembered %s"%record.get("book_at","none"))
	app._on_photo_action("photo_layout_%d"%photo.Gallery.Layout.MAGAZINE)
	check(await spread(photo,3,Color.RED,Color.GREEN),"Pages four and five at once")
	check(photo.select_image(photo.magazine.target(-1),-1) and await spread(photo,1,Color.GREEN,Color.BLUE),"Two pages back")
	photo.close_image()
	check(helpers()==1 and books.browsing,"The page list is still open")
	books.close()
	check(helpers()==0,"Document closed with its list")
	photo.reading_layout = photo.Gallery.Layout.SINGLE
	menu.section = menu.Section.RECENT
	menu.collections.switch_tab(0)
	menu._load_section()
	check(await until(func(): return menu.rows.any(func(item): return item.get("uri","")==uri)),"PDF in recent")
	var last: Array = menu.rows.filter(func(item): return item.get("uri","")==uri)
	check(last.size()==1 and last[0].get("reading",{}).get("mode","")=="magazine","Two pages remembered")
	if last.size()==1: menu._choose(last[0])
	check(await spread(photo,1,Color.GREEN,Color.BLUE) and photo.magazine.active(),"Continued with two pages")
	photo.close_image()
	books.close()
	files._pdfs.shutdown()

func spread(photo: Node,at: int,left: Color,right: Color) -> bool:
	if not await until(func(): return photo.index==at and not photo.loading and photo._texture and photo._texture.get_width()==2*photo._texture.get_height()*3/4,30): return false
	var image: Image = photo._texture.get_image()
	var half := Vector2i(image.get_width()/2,image.get_height())
	return shows(image.get_region(Rect2i(Vector2i.ZERO,half)),left) and shows(image.get_region(Rect2i(Vector2i(half.x,0),half)),right)

func book(uri: String) -> void:
	menu.media_filter = menu.BOOK_FILTER
	var pages := {}
	files.book_page.connect(func(_id,index,ticket): pages[index] = files.take_book_page(ticket) if not ticket.is_empty() else null)
	var ready := {}
	files.book_ready.connect(func(id,payload): ready[id] = JSON.parse_string(payload))
	var look := {"paper":"#f0e0c0","ink":"#302010","faint":"#806040","measure":1.0,"columns":24,"spacing":1.5,"paragraph":0.5,"font":"","reading_cover":true}
	var session: int = files.book_open(uri,JSON.stringify(look))
	check(session>0 and await until(func(): return ready.has(session)),"Book opens")
	var info: Dictionary = ready.get(session,{})
	check(info.get("state","")=="ready" and info.get("pages",0)==5 and info.get("fixed",false) and info.at[3]=="0/3/0" and str(info.get("cover_jpg","")).length()>100,"Book details")
	if info.get("state","")=="ready":
		check(files.book_render(session,1,1024) and files.book_render(session,2,1536),"Two pages asked")
		check(await until(func(): return pages.has(1) and pages.has(2)),"Two pages drawn")
		var leaf: Image = pages.get(1)
		check(leaf and leaf.get_size()==Vector2i(768,1024),"Leaf size")
		if leaf:
			var edge := leaf.get_pixel(8,8)
			var dark := leaf.get_pixel(384,256)
			var green := leaf.get_pixel(384,768)
			check(absf(edge.r-0.94)<0.03 and absf(edge.b-0.75)<0.03,"Paper around the page %s"%edge)
			check(absf(dark.r-0.19)<0.04,"Ink instead of black %s"%dark)
			check(green.g>green.r+0.4,"Colour kept %s"%green)
		check(JSON.parse_string(files.book_text(session,1)).blocks.is_empty(),"No text to read")
	files.book_close(session)
	check(await until(func(): return helpers()==0),"Book closed")
	session = files.book_open(Files.video_uri(folder.path_join("locked.pdf")),JSON.stringify(look))
	check(await until(func(): return ready.has(session)) and ready[session].state=="error" and ready[session].error=="BOOK_PROTECTED","Protected book %s"%ready.get(session,{}).get("error",""))
	files.book_close(session)

func finish() -> void:
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
