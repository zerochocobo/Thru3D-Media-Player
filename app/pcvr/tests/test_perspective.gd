extends "res://pcvr_tests/test_player.gd"
## Straight lines of a VR180 film seen from further back, measured on the rendered eye picture.
const ONLY := 1<<19
var video: Node3D
var app: Node

func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not condition.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

## How far the bright line leaves the straight one between its ends, in pixels: the upright one
## below the middle of the view, and the level one left of it. Both ends stay within 60 degrees,
## beyond which the picture eases back to its own shape.
func bends(name: String) -> Vector2:
	for i in 4: await process_frame
	var image := root.get_texture().get_image()
	if OS.has_environment("THRU3D_SHOTS"): image.save_png(OS.get_environment("THRU3D_SHOTS").path_join("perspective-%s.png"%name))
	var c := image.get_size()/2
	var span := int(c.y*0.55)
	return Vector2(bend(image,Vector2i(c.x+4,c.y+2),Vector2i(0,1),Vector2i(1,0),span,c.y-4),
		bend(image,Vector2i(c.x-2,c.y-4),Vector2i(-1,0),Vector2i(0,-1),span,c.y-8))

func bend(image: Image, from: Vector2i, along: Vector2i, across: Vector2i, span: int, reach: int) -> float:
	var places: Array[Vector2] = []
	for i in range(0,span,4):
		var sum := 0.0; var at := 0.0
		for j in reach:
			var light := image.get_pixelv(from+along*i+across*j).r
			if light>0.3: sum += light; at += light*j
		if sum>0.0: places.append(Vector2(i,at/sum))
	if places.size()<span/8: return -1.0
	var a := places[0]; var b: Vector2 = places.back(); var worst := 0.0
	for p in places: worst = maxf(worst,absf(p.y-lerpf(a.y,b.y,(p.x-a.x)/(b.x-a.x))))
	return worst

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-perspective-tests.cfg"
	root.add_child(app)
	current_scene = app
	video = app.video
	video.audio_muted = true
	check(video.open_local(video.sources.video_uri(samples.path_join("pcvr-lines_180_LR.mp4")),"lines_180_LR.mp4",0,false),"Open")
	check(await until(func(): return video._frame_ready and video.media.state=="playing",15),"Playing")
	check(video.geometry==video.Geometry.Geometry.HALF_EQUIRECT and video.stereo_sbs,"Half a sphere, side by side")
	var camera := Camera3D.new()
	camera.fov = 90.0
	camera.cull_mask = ONLY
	root.add_child(camera)
	camera.make_current()
	video.view_camera = camera
	video.panel.layers |= ONLY
	video.reset_view()
	check(video.picture_perspective_blocker()=="","Offered")
	video.set_picture_quality(true)
	video.picture_sharpness = 0.0
	var near := await bends("near")
	video.view_zoom = 0.5
	var curved := await bends("curved")
	app.video_menu._state = app._menu_state()
	check(app.video_menu._picture_plugin_rows().front()[0].get_method()=="_picture_perspective_switch","First of the plugins")
	video.preview_picture("picture_perspective",true)
	var straight := await bends("straight")
	print("PCVR_PERSPECTIVE near ",near," curved ",curved," straight ",straight)
	check(near.x>=0.0 and near.x<1.5 and near.y>=0.0 and near.y<1.5,"Straight from the middle")
	check(curved.x>4.0 and curved.y>4.0,"Bent from further back")
	check(straight.x>=0.0 and straight.x<1.5 and straight.y>=0.0 and straight.y<1.5,"Straightened")
	video.view_zoom = 0.0
	check((await bends("back")).distance_to(near)<0.2,"Nothing changes from the middle")
	video.view_zoom = 0.5
	video.view_horizontal = 0.1
	check(video.picture_perspective_blocker()=="offset","Off to the side")
	await process_frame; await process_frame
	check(video.material.get_shader_parameter("pc_perspective_zoom")==0.0,"Waits")
	video.view_horizontal = 0.0
	video.set_space_lock(true)
	check(video.picture_perspective_blocker()=="lock","Held in space")
	video.set_space_lock(false)
	# On the PC it goes with the other effects: a headset locks these three while it is on.
	for effect in [["picture_denoise",1],["picture_upscale",1],["picture_interpolation",true]]:
		app._on_player_setting(effect[0],effect[1])
		check(video.get(effect[0])==effect[1],"Taken beside it: "+effect[0])
	var menu: Node3D = app.video_menu
	menu.visible = true
	menu.refresh()
	menu._activate(menu.PICTURE_OPEN)
	menu._activate(menu.PICTURE_QUALITY_TAB)
	check(menu._perspective_on(),"Shown as on")
	for key in ["picture_denoise","picture_upscale","picture_interpolation"]:
		var offered: Array = menu._buttons.filter(func(button): return menu.choices.targets.get(button.target,{}).get("key")==key)
		check(not offered.is_empty() and offered.any(func(button): return button.enabled),"Still offered: "+key)
	menu._activate(menu.PICTURE_OPEN)
	await process_frame; await process_frame
	check(video.material.get_shader_parameter("pc_perspective_zoom")>0.0,"Still straightened")
	for effect in [["picture_denoise",0],["picture_upscale",0],["picture_interpolation",false]]: app._on_player_setting(effect[0],effect[1])
	video.preview_picture("picture_quality",false)
	await process_frame; await process_frame
	check(video.material.get_shader_parameter("pc_perspective_zoom")==0.0,"Off with the picture quality mode")
	app._on_player_setting("picture_perspective",true)
	check(video.picture_quality and video.picture_perspective,"Turned on, it brings the mode with it")
	video.set_projection(3)
	check(video.picture_perspective_blocker()=="hidden","Only for half a sphere")
	video.close_video()
	await process_frame
	print("PCVR_PERSPECTIVE checks=",checks," failed=",failed)
	if not failed: print("PCVR_PERSPECTIVE_OK")
	quit(1 if failed else 0)
