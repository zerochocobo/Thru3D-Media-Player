extends SceneTree
## Desktop GL with a synthetic image. Exercise the production JPEG
## decoder, packed-eye material and spherical mesh, including the back seam.
const Photo := preload("res://scripts/photo_display.gd")
const FRONT := [Color("ce3c37"), Color("0c77ba")]
const BACK := [Color("e4be34"), Color("4f39bd")]
const LEFT := [Color("b84c7e"), Color("00b479")]
const RIGHT := [Color("ec7724"), Color("004a7f")]
const SKY := [Color("b93a1d"), Color("16a694")]
const FLOOR := [Color("904d13"), Color("375bd5")]
var folder := ProjectSettings.globalize_path("res://../../build/toolbox/fulltb-regression")
var view := SubViewport.new()
var camera := Camera3D.new()
var photo := Photo.new()
var failures := 0
var checks := 0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _sample(path: String) -> void:
	var image := Image.create(3072,3072,false,Image.FORMAT_RGB8)
	for eye in 2:
		var y := eye * 1536
		image.fill_rect(Rect2i(0,y,3072,1536), BACK[eye])
		image.fill_rect(Rect2i(384,y,768,1536), LEFT[eye])
		image.fill_rect(Rect2i(1152,y,768,1536), FRONT[eye])
		image.fill_rect(Rect2i(1920,y,768,1536), RIGHT[eye])
		image.fill_rect(Rect2i(0,y,3072,384), SKY[eye])
		image.fill_rect(Rect2i(0,y+1152,3072,384), FLOOR[eye])
		# A near point lies to the right of centre in the left eye.
		image.fill_rect(Rect2i(1529+(28 if eye == 0 else -28),y+722,14,92), Color.WHITE)
	check(image.save_jpg(path,.96) == OK, "Write synthetic FullTB JPEG")

func _frame(eye: int, longitude: float, latitude := 0.0) -> Image:
	camera.basis = Basis(Vector3.UP,deg_to_rad(-longitude))*Basis(Vector3.RIGHT,deg_to_rad(latitude))
	photo.material.set_shader_parameter("test_eye",eye)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return view.get_texture().get_image()

func _delta(a: Color,b: Color) -> float:
	return maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("Thru3D-synthetic_360_FullTB.jpg")
	_sample(path)
	view.size = Vector2i(960,640)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	camera.fov = 72
	view.add_child(camera)
	view.add_child(photo)
	photo.view_camera = camera
	photo.history_enabled = false
	for retained in [{},{"projection":"sphere","layout":2}]:
		camera.basis = Basis.IDENTITY
		check(photo.open_image("file://"+path,path.get_file(),[],{},retained),"Open JPEG")
		for n in 300:
			await process_frame
			if not photo.loading: break
		check(not photo.loading and photo.geometry == 3 and photo.stereo_sbs and photo.top_bottom and not photo.swap_eyes,
			"FullTB from filename and from capture")
		check(photo.material.shader.resource_path == "res://shaders/photo.gdshader", "Production photo shader")
		await create_timer(.5).timeout
		for eye in 2:
			var front := await _frame(eye,0)
			check(_delta(front.get_pixel(480,320),FRONT[eye]) < .04,"Eye %d from correct JPEG half" % eye)
			check(_delta(front.get_pixel(505 if eye == 0 else 454,320),Color.WHITE) < .05,"Near disparity in eye %d" % eye)
			if not retained.is_empty(): continue
			for test in [[90,0,RIGHT],[-90,0,LEFT],[0,60,SKY],[0,-60,FLOOR]]:
				var result := await _frame(eye,test[0],test[1])
				check(_delta(result.get_pixel(480,320),test[2][eye])<.04,"Correct longitude and latitude")
			# Exactly 180 degrees can align the seam to a 2-pixel derivative
			# boundary. Also turn the view by one projected pixel either way.
			for sharpness in [0.0,.6]:
				photo.sharpness = sharpness
				check(is_equal_approx(photo.material.get_shader_parameter("sharpness"), sharpness), "Sharpness applied")
				for yaw in [180.0,179.87,-179.87,175.0,-175.0]:
					var frame := await _frame(eye,yaw)
					var worst := 0.0
					for x in range(410,550):
						for y in range(314,326):
							worst = maxf(worst,_delta(frame.get_pixel(x,y),BACK[eye]))
					var label := "eye%d-yaw%.2f-sharp%.1f" % [eye,yaw,sharpness]
					if worst>.018 or yaw==179.87: frame.save_png(folder.path_join(label+".png"))
					check(worst < .018, "No back seam %s, error=%.3f" % [label,worst])
		photo.close_image()
		await process_frame
	print("FullTB render: ",checks," checks, ",failures," failures")
	view.queue_free()
	await process_frame
	quit(1 if failures else 0)
