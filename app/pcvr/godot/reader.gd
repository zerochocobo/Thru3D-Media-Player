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

class Sheet extends Node2D:
	var font: Font = SystemFont.new()
	var background: Texture2D
	var look := {}
	var lines := []
	var illustration: Texture2D
	var footer := ""
	var title := ""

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
	if not uri.begins_with("file://"): return -1
	var path := URI.decode_path(uri.trim_prefix("file://"))
	if path.begins_with("/") and path.substr(2,2)==":/": path = path.substr(1)
	if not path.is_absolute_path() or path.contains("://") or path.begins_with("//") or path.contains("\\"): return -1
	var settings: Variant = JSON.parse_string(style)
	if not settings is Dictionary or not service.begin({"op":"book","path":path}): return -1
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
	_layout.call_deferred(id)
	return id

func stop() -> void:
	id = 0
	service.close()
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
	get_parent().book_ready.emit(key,JSON.stringify(info))

func paragraphs(page: int) -> Array:
	var blocks := []
	if page<0 or page>=pages.size(): return blocks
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
	if key!=id or id<=0 or info.is_empty() or not service.begin({"op":"book_search","query":query}): return false
	_find.call_deferred(key,token)
	return true

func _find(key: int,token: int) -> void:
	var result: Dictionary = await _receive(key)
	if key==id: get_parent().book_found.emit(key,token,JSON.stringify(result))

func render(key: int, index: int, edge: int) -> bool:
	if key!=id or index<0 or index>=pages.size() or info.is_empty(): return false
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
		if pages[index] is Dictionary:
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
