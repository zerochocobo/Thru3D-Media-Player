extends Node
## Windows text metrics and in-memory paper. Chapters, protection detection,
## search and excerpts are provided by Books and BookSearch in the service.
const URI := preload("res://scripts/media_uri.gd")
const MAX_PAGES := 12000
const MAX_CHARS := 6000000
var service := preload("res://pcvr/services.gd").new()
var id := 0
var pages := []
var paper: Sheet
var target: SubViewport
var queue := []
var busy := false
var info := {}
var cache := {}
var _serial := 0
var document := 0 # A PDF or a server's pages, already set in type.
var _tinted := false
var _place := {} # A turn the book's helper has not taken yet.
var _told_ms := -60000 # It took one, and may still be waiting to pass it on.
var _leaving := []
var _server := "" # The account the book came from.
var _copy := "" # The mark on the private copy of a book from elsewhere.
const COPIES := "user://reading-copies"
const FETCH_MS := 600000

class Sheet extends Node2D:
	var font: Font = SystemFont.new()
	var background: Texture2D
	var look := {}
	var lines := []
	var illustration: Texture2D
	var footer := ""
	var title := ""
	var printed: TextureRect

	## A whole page. White becomes the reader's paper and black the ink; a server's picture keeps its colours.
	func show_page(texture: Texture2D,tinted: bool) -> void:
		if not printed:
			printed = TextureRect.new()
			printed.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			printed.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			var shader := Shader.new()
			shader.code = "shader_type canvas_item; render_mode unshaded; uniform vec3 paper; uniform vec3 ink; void fragment(){COLOR=vec4(mix(ink,paper,texture(TEXTURE,UV).rgb),1.0);}"
			var ink := ShaderMaterial.new()
			ink.shader = shader
			for field in ["paper","ink"]:
				var c := Color(look[field])
				ink.set_shader_parameter(field,Vector3(c.r,c.g,c.b))
			if tinted: printed.material = ink
			add_child(printed)
		var margin := 1600*0.035 if tinted else 0.0
		var dims := texture.get_size()
		printed.texture = texture
		printed.size = dims*minf((1200-margin*2)/dims.x,(1600-margin*2)/dims.y)
		printed.position = (Vector2(1200,1600)-printed.size)*0.5

	func _init() -> void:
		(font as SystemFont).font_names = PackedStringArray(["Segoe UI","Microsoft YaHei UI","Yu Gothic UI","Malgun Gothic"])

	func prepare() -> void:
		var root := ProjectSettings.globalize_path("user://")
		var path := str(look.get("font",""))
		if path.get_file().begins_with("pcvr-font-") and root.path_join(path.get_file())==path and FileAccess.file_exists(path):
			var face := FontFile.new()
			if face.load_dynamic_font(path)==OK:
				face.fallbacks = [font]
				font = face
		var paper := preload("res://scripts/book_paper_picture.gd")
		if look.get("picture","")==paper.absolute() and paper.present():
			var info := preload("res://scripts/image_info.gd").read_header(paper.PATH)
			if Vector2i(int(info.get("width",0)),int(info.get("height",0)))!=paper.SIZE: return
			var image := Image.load_from_file(paper.PATH)
			if not image or image.is_empty(): return
			background = ImageTexture.create_from_image(image)
			# Same green channel and ink range as BookPages.paperTone.
			var card := TextureRect.new()
			card.texture = background
			card.size = Vector2(1200,1600)
			card.show_behind_parent = true
			var shader := Shader.new()
			shader.code = "shader_type canvas_item; render_mode unshaded; uniform vec3 paper; uniform vec3 ink; uniform float strength; void fragment(){COLOR=vec4(mix(paper,ink,(1.0-texture(TEXTURE,UV).g)*strength),1.0);}"
			var tint := ShaderMaterial.new()
			tint.shader = shader
			for field in ["paper","ink"]:
				var c := Color(look[field])
				tint.set_shader_parameter(field,Vector3(c.r,c.g,c.b))
			tint.set_shader_parameter("strength",clampf(float(look.get("picture_strength",0.36)),0,0.5))
			card.material = tint
			add_child(card)

	func _draw() -> void:
		if not background: draw_rect(Rect2(0,0,1200,1600),Color(look.paper))
		var faint := Color(look.faint)
		draw_string(font,Vector2(90,72),title,HORIZONTAL_ALIGNMENT_LEFT,1020,27,faint)
		draw_string(font,Vector2(90,1540),footer,HORIZONTAL_ALIGNMENT_CENTER,1020,28,faint)
		if illustration:
			var dims := illustration.get_size()
			var fit := dims * minf(1020.0/dims.x,1350.0/dims.y)
			draw_texture_rect(illustration,Rect2((Vector2(1200,1600)-fit)*0.5,fit),false)
		for line in lines:
			draw_string(font,line[0],line[1],line[2],line[3],line[4],Color(look.ink))

func start(uri: String, style: String) -> int:
	stop()
	if preload("res://scripts/pdf_pages.gd").named(uri): return _start_document(uri,style)
	if not uri.begins_with("file://"): return _start_remote(uri,style)
	var path := URI.decode_path(uri.trim_prefix("file://"))
	if path.begins_with("/") and path.substr(2,2)==":/": path = path.substr(1)
	if not path.is_absolute_path() or path.contains("://") or path.begins_with("//") or path.contains("\\"): return -1
	var settings: Variant = JSON.parse_string(style)
	if not settings is Dictionary or not service.begin({"op":"book","path":path}): return -1
	_begin(settings)
	_layout.call_deferred(id)
	return id

## A book of a share, a drive or a server. The helper brings it over and answers as for a file.
func _start_remote(uri: String,style: String) -> int:
	var settings: Variant = JSON.parse_string(style)
	var platform := get_parent()
	if not settings is Dictionary: return -1
	_copy = Crypto.new().generate_random_bytes(8).hex_encode()
	if uri.begins_with("medialib://"):
		var account: Dictionary = platform.book_account(uri)
		var asked := {}
		for name in ["at","komga_saved","komga_web","komga_back"]: asked[name] = settings.get(name)
		if account.is_empty() or not service.begin({"op":"book","folder":ProjectSettings.globalize_path(COPIES),"mark":_copy,"account":account,"uri":uri,"history":platform.keeps_history(),"settings":asked},FETCH_MS): return -1
		_begin(settings)
		_server = str(account.id)
		_layout.call_deferred(id)
		return id
	_begin(settings)
	if platform.book_source(uri,_found.bind(id,URI.filename(uri)))<=0:
		stop()
		return -1
	return id

func _found(reply: Dictionary,key: int,name: String) -> void:
	if key!=id: return
	var source: Dictionary = reply.get("source",{})
	var request := {"op":"book","folder":ProjectSettings.globalize_path(COPIES),"mark":_copy,"name":name}
	for part in ["file","url","headers"]:
		if source.has(part): request[part] = source[part]
	if source.is_empty() or not service.begin(request,FETCH_MS): _failed(key,"BOOK_UNAVAILABLE")
	else: _layout(key)

func _failed(key: int,error: String) -> void:
	stop()
	get_parent().book_ready.emit(key,JSON.stringify({"state":"error","error":error}))

## A place on the page now shown, for the server of the open book.
func turn(at: String,end: bool) -> void:
	if _server.is_empty(): return
	var waiting := not _place.is_empty()
	_place = {"op":"book_turn","at":at,"end":end}
	if not waiting: _tell(id)

func _tell(key: int) -> void:
	while key==id and service.thread: await get_tree().process_frame
	if key!=id or _place.is_empty(): return
	var said := _place
	_place = {}
	if service.begin(said):
		_told_ms = Time.get_ticks_msec()
		await _receive(key)

## The account is gone: nothing more is told to its server.
func expire(account: String) -> void:
	if account!=_server: return
	_server = ""
	_place = {}
	_told_ms = -60000

## The last turn of a book that was closed still goes to its server. Its copy goes with it.
static func _part(helper: RefCounted,tell: bool,place: Dictionary,mark: String) -> void:
	if tell:
		if helper.thread: helper.thread.wait_to_finish()
		helper.thread = null
		if not place.is_empty(): helper.send(place)
		helper.send({"op":"book_finish"})
	helper.close()
	for attempt in 40: # The helper removes it when it ends by itself, and holds it until then.
		if clear_copies(mark): return
		OS.delay_msec(50)

## True when none is left. Without a mark, all that an earlier run could not remove.
static func clear_copies(mark := "") -> bool:
	var left := false
	if not DirAccess.dir_exists_absolute(COPIES): return true
	for name in DirAccess.get_files_at(COPIES):
		if name.begins_with(mark) and DirAccess.remove_absolute(COPIES.path_join(name))!=OK and FileAccess.file_exists(COPIES.path_join(name)): left = true
	return not left

func _leave() -> void:
	_leaving = _leaving.filter(func(row):
		if row.thread.is_alive(): return true
		row.thread.wait_to_finish()
		return false)
	var tell := is_inside_tree() and not _server.is_empty() and not (_place.is_empty() and Time.get_ticks_msec()-_told_ms>15000)
	if _copy.is_empty(): service.close()
	elif not is_inside_tree(): _part(service,false,{},_copy) # The player ends. No one would wait for a thread.
	else:
		var row := {"service":service,"thread":Thread.new()}
		if row.thread.start(_part.bind(service,tell,_place,_copy))==OK: _leaving.append(row)
		else: service.close()
		service = preload("res://pcvr/services.gd").new()
	_copy = ""
	_place = {}
	_told_ms = -60000
	_server = ""

func _exit_tree() -> void:
	for row in _leaving:
		if row.thread.is_alive() and OS.is_process_running(row.service.child.get("pid",0)): preload("res://pcvr/children.gd").end(row.service.child.pid)
		row.thread.wait_to_finish()
	_leaving.clear()

func _begin(settings: Dictionary) -> void:
	_serial += 1
	id = _serial
	target = SubViewport.new()
	target.disable_3d = true
	target.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(target)
	paper = Sheet.new()
	paper.look = settings
	paper.prepare()
	target.add_child(paper)

func _start_document(uri: String,style: String) -> int:
	var settings: Variant = JSON.parse_string(style)
	if not settings is Dictionary: return -1
	var platform := get_parent()
	if not platform.archive_ready.is_connected(_document_ready): platform.archive_ready.connect(_document_ready)
	document = platform.pdf_open_at(uri,JSON.stringify({"reading_cover":settings.get("reading_cover",false),"at":settings.get("at",""),"komga_saved":settings.get("komga_saved",-1.0)}))
	if document<=0:
		document = 0
		return -1
	settings.erase("picture") # A printed page covers the leaf in plain paper, as on the headset.
	_begin(settings)
	_tinted = not uri.begins_with("medialib://")
	info = {"title":str(settings.get("komga_title",URI.filename(uri).get_basename()))}
	return id

func _document_ready(number: int,payload: String) -> void:
	if number!=document or id<=0 or info.has("state"): return
	var data: Variant = JSON.parse_string(payload)
	if data is Dictionary and data.get("state")=="loading": return
	var key := id
	if not data is Dictionary or data.get("state")!="ready" or data.get("entries",[]).is_empty():
		var error := str(data.get("error","")) if data is Dictionary else ""
		error = {"PDF_NETWORK_UNAVAILABLE":"Server unavailable","PDF_PASSWORD_UNSUPPORTED":"BOOK_PROTECTED"}.get(error,error)
		stop()
		get_parent().book_ready.emit.call_deferred(key,JSON.stringify({"state":"error","error":error}))
		return
	var places := []
	var chapter := []
	pages = data.entries.map(func(row): return str(row.uri))
	for page in pages.size():
		places.append("0/%d/0"%page)
		chapter.append(0)
	info.merge({"state":"ready","pages":pages.size(),"contents":[],"at":places,"chapter":chapter,"chapters":[""],
		"fixed":true,"aspect":0.75})
	if data.has("cover_jpg"): info.cover_jpg = data.cover_jpg
	if data.has("komga_at"): info.komga_at = data.komga_at
	get_parent().book_ready.emit.call_deferred(key,JSON.stringify(info))
	info.erase("cover_jpg")

func _printed_page(key: int,index: int,edge: int) -> Texture2D:
	var got := {}
	if not get_parent().document_page(pages[index],edge,func(reply): got.merge({"bytes":reply.get("bytes",PackedByteArray())})): return null
	while key==id and not got.has("bytes") and is_inside_tree(): await get_tree().process_frame
	if key!=id or got.get("bytes",PackedByteArray()).is_empty(): return null
	var decoded := {}
	var task := WorkerThreadPool.add_task(_decode_page.bind(got.bytes,decoded),true,"Book page")
	while not WorkerThreadPool.is_task_completed(task): await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return ImageTexture.create_from_image(decoded.image) if key==id and decoded.has("image") else null

static func _decode_page(bytes: PackedByteArray,result: Dictionary) -> void:
	var decoded := preload("res://pcvr/sources.gd")._cover(bytes,2048)
	if not decoded.has("image"): return
	decoded.image.generate_mipmaps()
	result.image = decoded.image

func stop() -> void:
	id = 0
	if document>0 and is_instance_valid(get_parent()): get_parent().pdf_close(str(document))
	document = 0
	_leave()
	if is_instance_valid(target): target.queue_free()
	target = null
	pages.clear()
	info = {}
	queue.clear()
	cache.clear()
	busy = false

func _receive(key: int) -> Dictionary:
	while id==key and is_inside_tree():
		var answer: Variant = service.poll()
		if answer!=null: return answer
		await get_tree().process_frame
	return {}

func _layout(key: int) -> void:
	var data: Dictionary = await _receive(key)
	if key!=id: return
	if data.has("error"):
		_failed(key,str(data.error))
		return
	var only := int(data.get("komga_chapter",-1)) # A server that hands out one chapter at a time.
	var sections: Array = data.get("chapters",[])
	var look := paper.look
	var width := roundi(1020*clampf(float(look.measure),0.5,1.0))
	var size := roundi(1020/clampf(float(look.columns),12,40))
	var places := []
	var chapter := []
	var budget := MAX_CHARS
	var next_tick := Time.get_ticks_usec()+3000
	var valid := true
	for index in sections.size():
		if only>=0 and index!=only: continue
		if not service.begin({"op":"chapter","index":index}):
			valid = false
			break
		var flow: Dictionary = await _receive(key)
		if key!=id: return
		if not flow.has("blocks"):
			valid = false
			break
		var first := pages.size()
		var starts := {}
		var y := 1600
		for block in flow.blocks.size():
			var part: Dictionary = flow.blocks[block]
			var words := str(part.get("text",""))
			budget -= words.length()
			if budget<0 or words.length()>131072 or pages.size()>MAX_PAGES:
				valid = false
				break
			if part.has("image"):
				starts[block] = pages.size()
				places.append("%d/%d/0"%[index,block])
				chapter.append(index)
				pages.append({"op":"book_image","chapter":index,"block":block})
				y = 1600
				continue
			if words.is_empty(): continue
			var heading := bool(part.get("heading",false))
			var pts := roundi(size*1.22) if heading else size
			var alignment := HORIZONTAL_ALIGNMENT_CENTER if heading or part.get("centered",false) else HORIZONTAL_ALIGNMENT_LEFT
			var advance := roundi(pts*clampf(float(look.spacing),1.25,2.5))
			var paragraph := TextParagraph.new()
			paragraph.width = width
			paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			paragraph.add_string(words,paper.font,pts)
			for n in paragraph.get_line_count():
				var span := paragraph.get_line_range(n)
				if y+advance>1470:
					# BookSearch offsets count UTF-16 code units like Kotlin.
					places.append("%d/%d/%d"%[index,block,words.left(span.x).to_utf16_buffer().size()/2])
					chapter.append(index)
					pages.append([])
					y = 115
				if n==0: starts[block] = pages.size()-1
				pages.back().append([Vector2((1200-width)/2,y+pts),words.substr(span.x,span.y-span.x),alignment,width,pts,block])
				y += advance
			y += roundi(advance*float(look.paragraph))
			if Time.get_ticks_usec()>=next_tick:
				await get_tree().process_frame
				if key!=id: return
				next_tick = Time.get_ticks_usec()+3000
		if not valid: break
		for item in data.get("contents",[]):
			if int(item.chapter)==index:
				item.page = starts.get(int(flow.get("anchors",{}).get(item.get("anchor",""),0)),first)
	if not valid or pages.is_empty() or pages.size()>MAX_PAGES:
		stop()
		get_parent().book_ready.emit(key,'{"state":"error"}')
		return
	info = data
	info.merge({"state":"ready","pages":pages.size(),"at":places,"chapter":chapter,"aspect":0.75})
	for item in info.get("contents",[]): item.page = clampi(int(item.get("page",0)),0,pages.size()-1)
	if look.get("reading_cover",false) and service.begin({"op":"book_cover"}):
		var reply: Dictionary = await _receive(key)
		if key!=id: return
		var jpg: String = await cover(get_tree(),Marshalls.base64_to_raw(str(reply.get("bytes",""))))
		if key!=id: return
		if not jpg.is_empty(): info.cover_jpg = jpg
	get_parent().book_ready.emit(key,JSON.stringify(info))
	info.erase("cover_jpg")

## A picture as the small JPEG that recent cards keep, or "".
static func cover(tree: SceneTree,bytes: PackedByteArray) -> String:
	if bytes.is_empty(): return ""
	var made := {}
	var task := WorkerThreadPool.add_task(_encode_cover.bind(bytes,made),false,"Reading cover")
	while not WorkerThreadPool.is_task_completed(task): await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return str(made.get("jpg",""))

static func _encode_cover(bytes: PackedByteArray,made: Dictionary) -> void:
	var decoded := preload("res://pcvr/sources.gd")._cover(bytes,384)
	if decoded.has("image"): made.jpg = Marshalls.raw_to_base64(decoded.image.save_jpg_to_buffer(0.86))

func paragraphs(page: int) -> Array:
	var blocks := []
	if document>0 or page<0 or page>=pages.size(): return blocks
	var previous := -1
	for row in pages[page]:
		if not row is Array or row.size()<6: continue
		var top: float = row[0].y-row[4]
		var bottom: float = row[0].y
		if previous!=int(row[5]):
			previous = row[5]
			blocks.append({"id":blocks.size(),"eligible":true,"text":"","hit_rect":[row[0].x,top,row[0].x+row[3],bottom]})
		var part: Dictionary = blocks.back()
		part.text += str(row[1])
		part.hit_rect[3] = bottom
	return blocks

func search(key: int,query: String,token: int) -> bool:
	if document>0 and key==id and info.has("state"):
		get_parent().book_found.emit.call_deferred(key,token,'{"hits":[],"more":false}')
		return true
	if key!=id or id<=0 or info.is_empty() or not service.begin({"op":"book_search","query":query}): return false
	_find.call_deferred(key,token)
	return true

func _find(key: int,token: int) -> void:
	var result: Dictionary = await _receive(key)
	if key==id: get_parent().book_found.emit(key,token,JSON.stringify(result))

func render(key: int, index: int, edge: int) -> bool:
	if key!=id or index<0 or index>=pages.size() or info.is_empty() or (document>0 and not info.has("state")): return false
	if queue.size()>=20:
		var dropped: Array = queue.pop_front()
		get_parent().book_page.emit(key,int(dropped[0]),"")
	queue.append([index,clampi(edge,512,2048)])
	if not busy:
		busy = true
		_draw_pages.call_deferred(key)
	return true

func _draw_pages(key: int) -> void:
	while key==id and not queue.is_empty():
		var job: Array = queue.pop_front()
		var index := int(job[0])
		target.size = Vector2i(job[1]*3/4,job[1])
		paper.scale = Vector2.ONE*job[1]/1600.0
		paper.illustration = null
		paper.lines = []
		if document>0:
			var printed: Texture2D = await _printed_page(key,index,job[1])
			if key!=id: return
			if not printed:
				get_parent().book_page.emit(key,index,"")
				continue
			paper.show_page(printed,_tinted)
		elif pages[index] is Dictionary:
			# Lazy one-page decode, no arbitrary paths or remote resources.
			while service.thread and key==id:
				await get_tree().process_frame
			if key!=id: return
			if service.begin(pages[index]):
				var reply: Dictionary = await _receive(key)
				if key!=id: return
				if reply.has("bytes"):
					var decoded := preload("res://pcvr/sources.gd")._cover(Marshalls.base64_to_raw(reply.bytes))
					if decoded.has("image"): paper.illustration = ImageTexture.create_from_image(decoded.image)
			if not paper.illustration:
				get_parent().book_page.emit(key,index,"")
				continue
		else:
			paper.lines = pages[index]
		if document<=0:
			paper.title = str(info.chapters[info.chapter[index]])
			paper.footer = "%d / %d"%[index+1,pages.size()]
		paper.queue_redraw()
		target.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if key!=id: return
		var image := target.get_texture().get_image()
		var ticket := "pcvr-book://%d/%d"%[id,index]
		if image and not image.is_empty():
			image.generate_mipmaps()
			cache[ticket] = image
		get_parent().book_page.emit(key,index,ticket if cache.has(ticket) else "")
		cache.erase(ticket)
	if key==id: busy = false
