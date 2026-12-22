extends SceneTree
var http := TCPServer.new()
var peers := []
var response := {}
var page := {}
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("PCVR_PAGES "+label)

func _process(_delta: float) -> bool:
	if http.is_connection_available(): peers.append(http.take_connection())
	for peer: StreamPeerTCP in peers.duplicate():
		peer.poll()
		if peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
			peers.erase(peer)
			continue
		if peer.get_available_bytes()<=0: continue
		var request := peer.get_utf8_string(peer.get_available_bytes())
		var mime := "application/json"
		var body := PackedByteArray()
		if request.begins_with("GET /api/v1/books/book1 "):
			body = JSON.stringify({"id":"book1","metadata":{"title":"A book"},"media":{"mediaProfile":"DIVINA","status":"READY","pagesCount":2}}).to_utf8_buffer()
		elif request.begins_with("GET /api/v1/books/book1/pages/2?contentNegotiation=false "):
			mime = "image/png"
			body = FileAccess.get_file_as_bytes("res://../../build/output/cinema-desktop-video/samples/pcvr-photo.png")
		else:
			print("PCVR_PAGES unexpected fixture route")
		peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: %s\r\nConnection: close\r\nContent-Length: %d\r\n\r\n"%[mime,body.size()]).to_utf8_buffer())
		peer.put_data(body)
		peer.disconnect_from_host()
		peers.erase(peer)
	return false

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var browser := preload("res://pcvr/web.gd")
	var tab := browser.new()
	tab._accept_page({"tab_id":1,"navigation":2})
	tab.frame = ImageTexture.create_from_image(Image.create(2,2,false,Image.FORMAT_RGB8))
	tab._accept_page({"tab_id":2,"navigation":2})
	check(tab.frame==null,"No prior tab underneath an empty first frame")
	tab.frame = ImageTexture.create_from_image(Image.create(2,2,false,Image.FORMAT_RGB8))
	tab._accept_page({"tab_id":2,"navigation":3})
	check(tab.frame==null,"No prior page during navigation")
	for name in {"HostNameNotResolved":"dns","Timeout":"timeout","CertificateExpired":"certificate","Disconnected":"offline"}:
		var failure := {"error":name}
		browser.page_status(failure)
		check(failure.error=="page_load_failed" and not failure.error_reason.is_empty(),"WebView2 failure "+name)
	var sources := preload("res://pcvr/sources.gd")
	check(sources.dav_time("Sun, 06 Nov 1994 08:49:37 GMT")==784111777000 and sources.dav_time("invalid")==0,"WebDAV time")
	var sorted := preload("res://pcvr/cloud.gd").dav_page({"order":"modified_desc","fallback":false,"offset":0,"page_size":1},
		{"entries":[{"id":"x","modified":1,"container":false},{"id":"y","modified":3,"container":false}]})
	check(sorted.entries[0].id=="y" and sorted.next_offset==1,"WebDAV sort before page")
	var root_path := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var display := preload("res://scripts/photo_display.gd")
	var images := preload("res://pcvr/panorama.gd")
	var hdr := "#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 24 +X %d\n"
	check(images._float_size((hdr%48).to_ascii_buffer(),false)==Vector2i(48,24),"Radiance header")
	check(images._float_size((hdr%9000).to_ascii_buffer(),false)==Vector2i.ZERO,"Oversized Radiance")
	var sample := Image.create(48,24,false,Image.FORMAT_RGBF).save_exr_to_buffer()
	check(images._float_size(sample,true)==Vector2i(48,24),"EXR header")
	check(images._float_size(sample.slice(0,64),true)==Vector2i.ZERO,"Truncated EXR")
	for start in mini(1024,sample.size()-32):
		if sample.slice(start,start+10).get_string_from_ascii()=="dataWindow":
			sample.encode_s32(start+29,32000)
			break
	check(images._float_size(sample,true)==Vector2i.ZERO,"Oversized EXR")
	for extension in ["gif","tiff"]:
		var decoded := display._decode({"info":{"path":root_path.path_join("poster."+extension)},"id":1,"serial":1,"index":0})
		check(not decoded.has("error") and decoded.info.width==128,"Extended image "+extension)
	check(http.listen(0,"127.0.0.1")==OK,"Fixture listener")
	var files := preload("res://pcvr/network.gd").new()
	root.add_child(files)
	files._saved["test"] = {"id":"test","kind":"server","name":"Test","provider":"komga","url":"http://127.0.0.1:%d"%http.get_local_port(),"username":"demo","token":"demo"}
	files.archive_ready.connect(func(_id,payload): response = JSON.parse_string(payload))
	var pending := files.pdf_open("medialib://test/book/book1.pages")
	check(pending>0,"Open from shared Komga URI")
	var until := Time.get_ticks_msec()+9000
	while response.is_empty() and Time.get_ticks_msec()<until: await process_frame
	check(response.get("entries",[]).size()==2,"Page entries through native HTTP client")
	if response.get("entries",[]).size()==2:
		var key := str(response.session)
		check(files.pdf_retain(key),"Viewer acquired reference")
		files.pdf_close(key)
		var uri := str(response.entries[1].uri)
		check(files.fetch_photo(uri,func(result): page=result)>0,"Fetch page two")
		until = Time.get_ticks_msec()+9000
		while page.is_empty() and Time.get_ticks_msec()<until: await process_frame
		var image := Image.new()
		check(page.has("bytes") and image.load_png_from_buffer(page.bytes)==OK and image.get_width()==320,"Page two actual image")
		files.pdf_close(key)
		check(files.fetch_photo(uri,func(_reply):pass)==0,"Stale page rejected")
	files.queue_free()
	http.stop()
	await process_frame
	await process_frame
	print("PCVR_PAGES checks=",checks," failures=",failures)
	quit(1 if failures else 0)
