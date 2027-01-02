extends SceneTree
## Edge stretching where stills, pages and films are drawn: a near square on a striped wall, its two near
## maps made by the decoder extension, drawn for each eye by the staged shaders. The square's contour shows
## once, as far to the side as the strength says, and the other way for the other eye. Right beside it, on
## the side it covers, the wall keeps its place: with the other eye's map it would be spread there.
const Pair = preload("res://pcvr/depth_pair.gd")
const W := 1024
const H := 576
const PLANE := 0.35
var pair := Pair.new()
var port: SubViewport
var quad: MeshInstance3D
var failed := 0
var shown: Image # the last picture read back
var count := 0

func _initialize() -> void: run.call_deferred()

func picture(size: Vector2i,box: Rect2i,paper: Color,ink: Color) -> Image:
	var image := Image.create_empty(size.x,size.y,false,Image.FORMAT_RGB8)
	image.fill(paper)
	image.fill_rect(box,ink)
	return image

## Two maps side by side, as the models answer.
func maps(model: Vector2i,box: Rect2i,params: Dictionary) -> ImageTexture:
	var one := picture(model,box,Color.BLACK,Color.WHITE)
	one.convert(Image.FORMAT_R8)
	var both := Image.create_empty(model.x*2,model.y,false,Image.FORMAT_R8)
	for eye in 2: both.blit_rect(one,Rect2i(Vector2i.ZERO,model),Vector2i(eye*model.x,0))
	pair.invalidate()
	if not pair.render(params.texture,both.get_data(),params,1) or pair.output: return null
	return ImageTexture.create_from_image(Image.create_from_data(model.x*2,model.y,false,Image.FORMAT_R8,pair.limited))

func shader(path: String) -> ShaderMaterial:
	var code: String = load(path).code
	var coordinates := '#include "res://shaders/video_coordinates.gdshaderinc"'
	code = code.replace(coordinates,load("res://shaders/video_coordinates.gdshaderinc").code) \
		.replace("eye_index = int(VIEW_INDEX);","eye_index = test_eye;").replace("VIEW_INDEX == VIEW_RIGHT","test_eye == 1")
	if not code.contains("uniform int test_eye"): code = code.insert(code.find("\n",code.find("render_mode"))+1,"uniform int test_eye = 0;\n")
	var made := ShaderMaterial.new()
	made.shader = Shader.new()
	made.shader.code = code
	return made

## Where the square begins and ends along the line through its middle, and how often the line changes.
func edges(material: ShaderMaterial,eye: int,upright: bool) -> Array:
	material.set_shader_parameter("test_eye",eye)
	port.size = Vector2i(H,W) if upright else Vector2i(W,H)
	quad.mesh.size = Vector2(float(port.size.x)/port.size.y,1.0)
	quad.material_override = material
	for i in 2: await RenderingServer.frame_post_draw
	shown = port.get_texture().get_image()
	var found := []
	var last := false
	for i in W:
		var inside := (shown.get_pixel(H/2,i) if upright else shown.get_pixel(i,H/2)).r>0.5
		if inside!=last: found.append(i)
		last = inside
	return found

func check(label: String,material: ShaderMaterial,box: Vector2,reach: float,upright := false,against := false) -> void:
	for eye in 2:
		count += 1
		var found: Array = await edges(material,eye,upright)
		var moved := reach*(1.0-PLANE)*(1.0 if (eye==0)!=against else -1.0)
		# The map's outline stands up to three of its columns outside the square's.
		if found.size()!=2 or absf(found[0]-box.x-moved)>=9.0 or absf(found[1]-box.y-moved)>=9.0:
			failed += 1
			push_error("PCVR_EYES %s eye %d: %s, expected %s moved by %.1f"%[label,eye,found,box,moved])
			continue
		# The wall's green says which place it is. It lies behind the screen and moves the other way.
		var at: int = found[1]+12 if moved>0 else found[0]-13
		var place := (shown.get_pixel(H/2,at) if upright else shown.get_pixel(at,H/2)).g*W
		var still := at+0.5+moved*PLANE/(1.0-PLANE)
		if material.get_shader_parameter("mirror_axes") is Vector2: still = W-still
		if absf(place-still)<7.0: continue
		failed += 1
		push_error("PCVR_EYES %s eye %d: the wall at %d is from %.0f, not %.0f"%[label,eye,at,place,still])

func run() -> void:
	port = SubViewport.new()
	port.own_world_3d = true
	port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(port)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = 1.0
	camera.position.z = 2.0
	port.add_child(camera)
	quad = MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	port.add_child(quad)
	var flat := picture(Vector2i(W,H),Rect2i(0,0,1,1),Color.BLACK,Color.BLACK)
	var upright := picture(Vector2i(H,W),Rect2i(0,0,1,1),Color.BLACK,Color.BLACK)
	for i in W:
		flat.fill_rect(Rect2i(i,0,1,H),Color(0.1,(i+0.5)/W,0.6))
		upright.fill_rect(Rect2i(0,i,H,1),Color(0.1,(i+0.5)/W,0.6))
	flat.fill_rect(Rect2i(384,96,256,384),Color.WHITE)
	upright.fill_rect(Rect2i(96,384,384,256),Color.WHITE)
	flat.generate_mipmaps()
	upright.generate_mipmaps()
	# One eye moving alone goes twice as far, and the other one sees the picture as it is.
	var texture_alone := ImageTexture.create_from_image(flat)
	var wide := pair.options(texture_alone,0.035*2.0,PLANE,0,Vector4(0,112.0/512,1,288.0/512),false,4096)
	wide.merge({"model":Vector2i(512,512),"texture":texture_alone},true)
	var alone := shader("res://shaders/photo.gdshader")
	var given := {"source_size":Vector2(flat.get_size()),"photo_texture":texture_alone,"photo_depth":true,
		"depth_texture":maps(Vector2i(512,512),Rect2i(192,160,128,192),wide),"depth_rect":wide.rect,"depth_strength":1.0,"depth_convergence":PLANE}
	for key: String in given: alone.set_shader_parameter(key,given[key])
	for mirrored in 2:
		if mirrored: alone.set_shader_parameter("mirror_axes",Vector2(1,0))
		for moving in 2:
			alone.set_shader_parameter("depth_eyes",Vector2(2,0) if moving==0 else Vector2(0,2))
			for eye in 2:
				count += 1
				var found: Array = await edges(alone,eye,false)
				var moved := 0.035*W*(1.0-PLANE)*(1.0 if eye==0 else -1.0) if eye==moving else 0.0
				if found.size()==2 and absf(found[0]-384-moved)<(9.0 if moved else 1.5) and absf(found[1]-640-moved)<(9.0 if moved else 1.5): continue
				failed += 1
				push_error("PCVR_EYES only eye %d moves, mirrored %d, eye %d: %s, expected a move of %.1f"%[moving,mirrored,eye,found,moved])
	for strength: float in [1.0,2.0]:
		for turns in 4:
			var image := upright if turns%2 else flat
			var texture := ImageTexture.create_from_image(image)
			var rect := Vector4(112.0/512,0,288.0/512,1) if turns%2 else Vector4(0,112.0/512,1,288.0/512)
			var params := pair.options(texture,0.035*strength,PLANE,turns,rect,false,4096)
			params.merge({"model":Vector2i(512,512),"texture":texture},true)
			var near := maps(Vector2i(512,512),Rect2i(160,192,192,128) if turns%2 else Rect2i(192,160,128,192),params)
			var still := shader("res://shaders/photo.gdshader")
			var axis: Vector2 = [Vector2.RIGHT,Vector2.UP,Vector2.LEFT,Vector2.DOWN][turns]
			var values := {"source_size":Vector2(image.get_size()),"photo_texture":texture,"photo_depth":true,"depth_texture":near,
				"depth_rect":rect,"depth_strength":strength,"depth_convergence":PLANE,"depth_shift_axis":axis}
			for key: String in values: still.set_shader_parameter(key,values[key])
			# The line runs along the source's columns or rows, a turned picture's against them.
			await check("still %d turns %d"%[strength*100,turns],still,Vector2(384,640),0.0175*strength*W,turns%2==1,turns in [1,2])
			still.set_shader_parameter("mirror_axes",Vector2(0,1) if turns%2 else Vector2(1,0))
			await check("mirrored still %d turns %d"%[strength*100,turns],still,Vector2(384,640),0.0175*strength*W,turns%2==1,turns in [1,2])
		var page_texture := ImageTexture.create_from_image(flat)
		for item in [["page",0.0175*strength,"res://shaders/web_browser_page.gdshader"],["film",0.0175*strength*1.25,"res://shaders/video_rvm_pair.gdshader"]]:
			var params := pair.options(page_texture,item[1],PLANE,0,Vector4(0,0,1,1),false,4096)
			params.texture = page_texture
			var near := maps(Vector2i(512,288),Rect2i(192,48,128,192),params)
			var surface := shader(item[2])
			var values := {"page":page_texture,"page_size":Vector2(W,H),"stereo":true,"pc_depth":near,"pc_parallax":Vector2(item[1]*0.5,PLANE)} if item[0]=="page" else \
				{"source_size":Vector2(W,H),"color_texture":page_texture,"alpha_enabled":false,"depth_enabled":true,"pc_depth_map":near,"depth_shift":item[1],"depth_convergence":PLANE}
			for key: String in values: surface.set_shader_parameter(key,values[key])
			await check("%s %d"%[item[0],strength*100],surface,Vector2(384,640),item[1]*0.5*W)
	pair.clear()
	print("PCVR_EYES samples=",count," failed=",failed)
	quit(1 if failed else 0)
