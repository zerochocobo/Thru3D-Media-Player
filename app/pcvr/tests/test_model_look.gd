extends SceneTree
## Imported models on Windows: they keep their metal, gloss and normals, their textures are not shrunk below what
## a headset shows, and a cloud of splats begins with every point.
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Files := preload("res://scripts/model_viewer/gaussian_file.gd")
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const POINTS := 1300000
const PARTS := 6
const SIZE := 2048
var checks := 0
var failed := false

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func picture(shade: Color,index: int,edge := SIZE) -> Image:
	var image := Image.create(edge,edge,false,Image.FORMAT_RGB8)
	image.fill(shade)
	image.fill_rect(Rect2i(0,0,edge/2,edge/2+index),shade.lightened(0.2))
	return image

## Spheres in a row, each with a colour, a normal and a metal-and-roughness picture of its own.
func model(path: String) -> void:
	var source := Node3D.new()
	for index in PARTS:
		var part := MeshInstance3D.new()
		part.name = "Part%d" % index
		var ball := SphereMesh.new()
		ball.radius = 0.4; ball.height = 0.8
		var surface := StandardMaterial3D.new()
		surface.resource_name = "Paint%d" % index
		surface.albedo_texture = ImageTexture.create_from_image(picture(Color.from_hsv(index/6.0,0.6,0.7),index))
		surface.normal_enabled = true
		surface.normal_texture = ImageTexture.create_from_image(picture(Color(0.5,0.5,1.0),index))
		surface.metallic = 1.0
		surface.metallic_texture = ImageTexture.create_from_image(picture(Color(0,0.2+index*0.1,1.0 if index%2 else 0.0),index))
		surface.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
		surface.roughness_texture = surface.metallic_texture
		surface.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		ball.material = surface
		part.mesh = ball
		part.position.x = index*0.9
		source.add_child(part)
		part.owner = source
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	check(document.append_from_scene(source,state)==OK and document.write_to_filesystem(state,path)==OK,"Write a model")
	source.free()

func splats(path: String) -> void:
	var bytes := PackedByteArray()
	bytes.resize(32)
	for axis in 3: bytes.encode_float(12+axis*4,0.003)
	for index in 4:
		bytes[24+index] = [200,120,80,255][index]
		bytes[28+index] = [255,128,128,128][index]
	var file := FileAccess.open(path,FileAccess.WRITE)
	var side := 1000
	var row := PackedByteArray()
	for index in POINTS:
		if index%side==0 and index>0: file.store_buffer(row); row.clear()
		bytes.encode_float(0,(index%side)*0.002-1.0)
		bytes.encode_float(4,(index/side)*0.002-1.3)
		bytes.encode_float(8,sin(index*0.01)*0.2)
		row.append_array(bytes)
	file.store_buffer(row)
	file.close()

func run() -> void:
	var folder := ProjectSettings.globalize_path("user://")
	var path := folder.path_join("look.glb")
	model(path)
	for place in [["scene",Budget.limits(Budget.HIGH)],["thing",Props.LIMITS[Budget.HIGH]]]:
		var began := Time.get_ticks_msec()
		var result := Loader.new().load_scene(path,Budget.HIGH,{"use_cache":false,"cull":false,"limits":place[1]})
		check(result.has("root"),"Opens as a "+place[0]+": "+str(result.get("error","")))
		if not result.has("root"): continue
		var surfaces := Surface.materials(result.root)
		check(surfaces.size()==PARTS and surfaces.all(func(one): return one.get_meta(Surface.KIND)==Surface.LIT),"Every part has its own surface")
		var widths := {}
		for one in surfaces:
			for uniform in one.shader.get_shader_uniform_list():
				var value: Variant = one.get_shader_parameter(uniform.name)
				if value is Texture2D: widths[uniform.name] = value.get_width()
		print("PCVR_LOOK ",place[0]," ms=",Time.get_ticks_msec()-began," MB=",int(result.info.stats.texture_bytes)/1048576," ",widths)
		check(widths.size()>=3 and widths.values().max()==SIZE and widths.values().min()>=SIZE/2,"Pictures stay sharp: "+str(widths))
		check(result.info.over_budget.is_empty(),"Within the allowance")
		if place[0]=="thing": await shine(result.root,surfaces)
		result.root.free()
	path = folder.path_join("look.splat")
	splats(path)
	var cloud: Dictionary = Files.new().read_for_viewer(path,false)
	check(not cloud.has("error") and int(cloud.get("resident",0))==POINTS,"Reads the points: "+str(cloud.get("error",cloud.get("resident"))))
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position.z = 3.5
	camera.make_current()
	var raster := Raster.new()
	raster.prepare_viewer(cloud,func(): return camera.global_transform)
	root.add_child(raster)
	check(raster.point_limit()==POINTS and raster.default_point_limit()==POINTS,"Starts with every point: "+str(raster.point_limit()))
	check(await until(func(): return raster.drawn_count()==POINTS),"Draws them: "+str(raster.drawn_count()))
	raster.set_viewer_limit(500000)
	check(await until(func(): return raster.drawn_count()<=500000 and raster.drawn_count()>300000),"The slider takes some away: "+str(raster.drawn_count()))
	raster.set_viewer_limit(0)
	check(await until(func(): return raster.drawn_count()==POINTS),"And its reset brings them back: "+str(raster.drawn_count()))
	raster.queue_free()
	await process_frame
	await process_frame
	for name in ["look.glb","look.splat"]: DirAccess.remove_absolute(folder.path_join(name))
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

func until(done: Callable,seconds := 15.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not done.call() and Time.get_ticks_msec()<end: await process_frame
	return done.call()

## Metal mirrors the studio, so a metal ball is neither black nor of one shade.
func shine(node: Node3D,surfaces: Array[ShaderMaterial]) -> void:
	Surface.set_light(surfaces,Surface.OBJECT,1.0)
	root.add_child(node)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(PARTS*0.45-0.45,0,4)
	camera.fov = 70
	camera.make_current()
	for index in 6: await process_frame
	await RenderingServer.frame_post_draw
	var shot := root.get_texture().get_image()
	shot.save_png(OS.get_user_data_dir().path_join("look.png"))
	for index in PARTS:
		var middle := camera.unproject_position(Vector3(index*0.9,0,0))
		var edge := camera.unproject_position(Vector3(index*0.9+0.4,0,0)).x-middle.x
		var shades := []
		for step in 9: shades.append(shot.get_pixelv(Vector2i(middle+Vector2(edge*0.3,edge*(step-4)*0.18))).get_luminance())
		check(shades.max()>0.15 and shades.max()-shades.min()>0.05,"Part %d is lit: %.2f to %.2f" % [index,shades.min(),shades.max()])
	root.remove_child(node)
	camera.queue_free()
