extends SceneTree
## 3D for whole 360 pictures. --pano=picture and --shots=folder look at a real one from both eyes.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const SIZE := Vector2i(2048,1024)
var checks := 0
var failed := false
var app: Node
var photo: Node
var stamp := str(Time.get_ticks_usec())

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func wait(ready: Callable,seconds := 60.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		if ready.call(): return true
		await process_frame
	return false

func open(path: String) -> bool:
	var row := {"title":path.get_file(),"uri":app.video.sources.video_uri(path),"kind":"image"}
	app.photo_active = true
	return photo.open_image(row.uri,row.title,[row]) and await wait(func(): return not photo.loading and photo._texture!=null and not photo._presentation_pending)

func eye(which: int) -> Image:
	photo.material.set_shader_parameter("test_eye",which)
	for i in 3: await process_frame
	return root.get_texture().get_image()

## Columns of the picture's red box across the middle of the view, left and right end.
func box(image: Image) -> Vector2i:
	var found := Vector2i(-1,-1)
	for x in image.get_width():
		var c := image.get_pixel(x,image.get_height()/2)
		if c.r>0.5 and c.g<0.3:
			if found.x<0: found.x = x
			found.y = x
	return found

func synthetic() -> void:
	var image := Image.create_empty(SIZE.x,SIZE.y,false,Image.FORMAT_RGB8)
	for y in range(0,SIZE.y,32):
		for x in range(0,SIZE.x,32):
			image.fill_rect(Rect2i(x,y,32,32),Color(0.2,0.6,0.3) if (x+y)/32%2 else Color(0.2,0.35,0.6))
	image.fill_rect(Rect2i(944,452,160,120),Color(0.9,0.1,0.1)) # straight ahead, about 28 degrees wide
	var path := ProjectSettings.globalize_path("user://pano-%s.jpg"%stamp)
	image.save_jpg(path,0.95)
	check(await open(path),"Open a 2:1 picture")
	photo.set_projection(0)
	check(not photo.panorama_depth(),"A flat picture keeps its own way")
	photo.set_projection(3)
	check(photo.panorama_depth() and photo.snapshot().depth_available and photo.snapshot().depth_panorama,"3D is offered in 360")
	var began := Time.get_ticks_msec()
	check(photo.set_depth(true) and photo._depth_busy,"Start")
	check(await wait(func(): return photo.depth_enabled or not photo.depth_error.is_empty()),"Finishes")
	print("PCVR_TEST panorama ms=",Time.get_ticks_msec()-began," backend=",photo._pc_pano.runner.worker.backend," error=",photo.depth_error)
	check(photo.depth_enabled and photo.depth_error.is_empty() and photo.snapshot().depth_enabled,"3D")
	if not photo.depth_enabled: return
	# A map with known answers: the box is as near as can be, everything else infinitely far.
	var map := Image.create_empty(1036,518,false,Image.FORMAT_RF)
	map.fill_rect(Rect2i(944*1036/2048,452*518/1024,82,62),Color(1,0,0))
	photo._pc_pano.near = ImageTexture.create_from_image(map)
	photo._pc_pano._commit(photo)
	check(photo.set_depth_strength(1.0) and is_equal_approx(photo.panorama_strength,1.0),"Strength one")
	photo.panel.visible = true
	app.photo_menu.visible = false
	var left := box(await eye(0))
	var right := box(await eye(1))
	check(photo.set_depth_strength(2.0),"Strength two")
	var far_left := box(await eye(0))
	var camera := root.get_camera_3d()
	var degree := root.size.y*0.5/tan(deg_to_rad(camera.fov*0.5))*deg_to_rad(1.0)
	print("PCVR_TEST eyes left=",left," right=",right," double=",far_left," px per degree=",degree)
	check(left.x>0 and right.x>0,"The box is in view")
	var parallax := ((left.x+left.y)-(right.x+right.y))*0.5
	check(absf(parallax-2.4*degree)<0.5*degree,"The left eye sees a near thing 2.4 degrees to the right of where the right eye does")
	check(absf(((far_left.x+far_left.y)-(left.x+left.y))*0.5-1.2*degree)<0.35*degree,"And twice as much at twice the strength")
	check(absi((left.y-left.x)-(right.y-right.x))<=3,"Its width stays")
	photo.set_depth_strength(1.0)
	for axes: Vector2i in [Vector2i.RIGHT,Vector2i.ONE,Vector2i.DOWN]:
		photo.set_picture_mirror(axes)
		check(photo.active_mirror()==axes and photo.depth_enabled,"Flipped with its 3D %s"%axes)
		var flipped := [box(await eye(0)),box(await eye(1))]
		check(flipped[0].x>0 and flipped[1].x>0 and absf((flipped[0].x+flipped[0].y-flipped[1].x-flipped[1].y)*0.5-parallax)<0.2*degree,"A near thing stays as near when flipped %s: %s"%[axes,flipped])
	photo.set_picture_mirror(Vector2i.ZERO)
	check(photo.set_depth(false) and not photo.depth_enabled,"Back to 2D")
	var flat := box(await eye(0))
	check(absf((flat.x+flat.y)*0.5-(left.x+left.y+right.x+right.y)*0.25)<0.2*degree,"2D is in the middle")
	check(photo.set_depth(true) and photo.depth_enabled,"On again without running the model")
	photo.set_projection(0)
	check(not photo.depth_enabled or not photo.material.get_shader_parameter("pano_depth"),"Another projection drops it")
	photo.set_depth(false)
	photo.material.set_shader_parameter("test_eye",-1)

func in_3d(label: String) -> void:
	check(await wait(func(): return photo.depth_enabled or not photo.depth_error.is_empty()) and photo.depth_enabled and photo.depth_error.is_empty(),label+" "+photo.depth_error)

## Changing one's mind while the model or the whole picture is still being read.
func hasty() -> void:
	var paths := []
	for width: int in [8192,2048]:
		var image := Image.create_empty(width,width/2,false,Image.FORMAT_RGB8)
		image.fill(Color(0.2,0.35,0.6) if width==2048 else Color(0.6,0.35,0.2))
		paths.append(ProjectSettings.globalize_path("user://pano-%d-%s.jpg"%[width,stamp]))
		image.save_jpg(paths[-1],0.9)
	var pano: Object = photo._pc_pano
	pano.runner.worker.stop()
	check(await open(paths[0]),"Open a large panorama")
	photo.set_projection(3)
	check(photo._metadata.get("region_source","")!="","It is shown by its overview")
	check(photo.set_depth(true),"3D from a cold start")
	for i in 3: await process_frame
	photo.set_depth(false)
	await process_frame
	check(photo.set_depth(true),"Again before the first run ends")
	await in_3d("The second request is answered")
	check(await wait(func(): return pano._full_task!=null,5.0) or pano.full!=null,"The whole picture is being read")
	photo.set_depth(false)
	check(await wait(func(): return pano._full_task==null),"It is read while 3D is off")
	check(photo.set_depth(true) and await wait(func(): return pano.full!=null),"The whole picture comes after all")
	check(photo.material.get_shader_parameter("pano_whole") and photo.material.get_shader_parameter("pano_texture").get_width()==8192,"And is what the eyes see")
	check(await open(paths[1]),"Turn to an ordinary one")
	photo.set_projection(3)
	photo.set_depth(true)
	await in_3d("3D of the next picture")
	check(not photo.material.get_shader_parameter("pano_whole") and photo.material.get_shader_parameter("pano_texture")==null and pano.full==null,"Nothing of the last picture is left")

func real(path: String,shots: String) -> void:
	check(await open(path),"Open the real picture")
	photo.set_projection(3)
	app.photo_menu.visible = false
	var began := Time.get_ticks_msec()
	check(photo.set_depth(true) and await wait(func(): return photo.depth_enabled or not photo.depth_error.is_empty()),"3D of the real picture")
	print("PCVR_TEST real ms=",Time.get_ticks_msec()-began," size=",photo._size," source=",photo._metadata.get("region_source","")!="")
	if photo._metadata.get("region_source","")!="":
		check(await wait(func(): return photo._pc_pano.full!=null),"Both eyes get the whole picture")
		print("PCVR_TEST whole ms=",Time.get_ticks_msec()-began," ",photo._pc_pano.full.get_size() if photo._pc_pano.full else null)
	if shots.is_empty(): return
	for strength in [1.0,2.0]:
		photo.set_depth_strength(strength)
		for i in 2: (await eye(i)).save_png(shots.path_join("pano-%s-%d-%d.png"%[path.get_file().get_basename(),int(strength),i]))
	photo.set_depth(false)
	(await eye(0)).save_png(shots.path_join("pano-%s-flat.png"%path.get_file().get_basename()))

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var pictures := []
	var shots := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--pano="): pictures.append(argument.trim_prefix("--pano="))
		if argument.begins_with("--shots="): shots = argument.trim_prefix("--shots=")
	app = Harness.new()
	app.settings_path = "user://pcvr-photo-panorama.cfg"
	var config := ConfigFile.new()
	config.set_value("appearance","background","black")
	config.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	photo = app.photo
	check(preload("res://pcvr/panorama_depth.gd").available(),"The panorama model is beside the player")
	await synthetic()
	await hasty()
	for path in pictures: await real(path,shots)
	photo.close_image()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
