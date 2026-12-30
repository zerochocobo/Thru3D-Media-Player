extends SceneTree

## Staged PC test with the built-in 432 x 768 studio clip. No online source.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var errors := 0
var checks := 0
var app: Node
var v: Node
var reference: FileAccess

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		push_error("PCVR_PORTRAIT "+label)
		errors += 1
	return ok

func wait_for(predicate: Callable, timeout_ms := 90000) -> bool:
	var end := Time.get_ticks_msec()+timeout_ms
	while not predicate.call() and Time.get_ticks_msec()<end:
		await process_frame
	return predicate.call()

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if not "Thru3D-PCVR-Test" in OS.get_user_data_dir() or args.size() not in [1,2] or not FileAccess.file_exists(args[0]):
		quit(2)
		return
	if args.size()==2:
		reference = FileAccess.open(args[1],FileAccess.READ)
		if not reference or reference.get_length()!=744*108*192:
			quit(2)
			return
	app = Harness.new()
	app.settings_path = "user://pcvr-matte-portrait.cfg"
	root.add_child(app)
	current_scene = app
	v = app.video
	v.audio_muted = true
	v.default_auto_depth = false
	v.subtitle_auto_load = false
	if check(v.open_local("file://"+args[0].replace("\\","/").uri_encode(),"Studio"),"open video") and \
			check(await wait_for(func(): return v._drawn_pts>=0),"presentation"):
		await exercise()
	v.set_alpha(false)
	v.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_PORTRAIT checks=",checks," failures=",errors)
	quit(1 if errors else 0)

func exercise() -> void:
	v.pause_playback()
	v.set_stereo_layout(0)
	v.set_projection(0)
	check(v._desktop_texture.get_size()==Vector2(432,768),"fixture size and orientation")
	v.set_alpha(false)
	app._on_setting_changed("alpha_profile","320x320")
	app._on_setting_changed("matte_model","lite")
	app._on_setting_changed("matte_backend","gpu")
	var bar: Node = app.video_menu
	bar.refresh()
	bar._activate(104)
	if not check(v.alpha_requested,"activate through the shared toolbar"): return
	if not await mask("matte",320,180): return
	for side: int in [512,640,768]:
		var name := "p%d" % side
		app._on_setting_changed("matte_model",name)
		check(app._alpha_profile()=="320x320","retained variable size "+name)
		check(app._library_settings().alpha_profile=="%dx%d" % [side,side],"visible profile "+name)
		check(preload("res://pcvr/web_surface.gd").mask.model=="matte" and \
				preload("res://pcvr/web_surface.gd").mask.size==320,"web unchanged "+name)
		if not await mask(name,side,side*9/16): return
	# Force transitions without a new decoded picture. The previous compact
	# texture must never be bound as a stereo or full-square result.
	v.set_stereo_layout(1)
	if not await mask("p768",768,768,1): return
	v.set_stereo_layout(0)
	if not await mask("p768",768,432): return
	app._on_setting_changed("alpha_profile","256x256")
	if not await mask("matte",256,144): return
	app._on_setting_changed("matte_model","fast")
	if not await mask("rvm",256,256): return
	app._on_setting_changed("matte_model","p640")
	if not await mask("p640",640,360): return
	var start: int = v._drawn_pts
	var first: int = v.vision.completed
	v.toggle_play()
	check(await wait_for(func():return v._drawn_pts>start+200 and v.vision.completed>first+3),"consecutive video masks")
	v.pause_playback()
	check(v.alpha_enabled and v.material.get_shader_parameter("alpha_enabled")==true,"compositor binding")
	# The temporary CPU answer during DirectML startup can round differently.
	if not check(await wait_for(func(): return v.vision.worker.verified and not v.vision.standin),
			"primary provider ready for deterministic seeks"): return
	# Visit the largest defects of the old 512, K512 and K640 in both directions.
	# A repeated, paused frame must not carry anything from a previous person.
	var initial := PackedByteArray()
	var sampled := PackedByteArray()
	for index: int in [488,519,634,488]:
		var requested := ceili(index*1000.0/24.0)
		var completed: int = v.vision.completed
		if not check(v.seek_absolute(requested,"exact"),"seek "+str(index)): return
		check(v.vision.held and v.vision.last==-1,"invalidate prediction on seek")
		var picture: Texture2D = v.material.get_shader_parameter("color_texture")
		if not check(picture!=null and picture==v.vision._held_picture and picture!=v._desktop_texture,
				"hold the paired portrait during the jump"): return
		check(picture.get_image().get_data()==v.vision._portrait_pixels,"same color pixels as the last mask")
		if not check(await wait_for(func(): return absi(v._drawn_pts-requested)<=42),"draw seek target"): return
		var drawn := Time.get_ticks_msec()
		var prior: int = v.vision.shown
		if v.vision.held:
			check(v.material.get_shader_parameter("color_texture")==picture,"new video must not show under an old mask")
		# Exercise a CPU answer that needs more than the moving-video grace period.
		if index==519 and v.vision.worker.backend=="CPU" and v.vision.held:
			v.vision.stale_at=Time.get_ticks_msec()-600
		var paired := true
		var deadline := Time.get_ticks_msec()+90000
		while v.vision.completed==completed and Time.get_ticks_msec()<deadline:
			paired = paired and v.alpha_ready() and v.vision.held and v.material.get_shader_parameter("color_texture")==picture
			await process_frame
		check(paired,"no unmasked frame while waiting")
		if not check(not v.vision.held and v.vision.completed>completed and \
				v.vision.shown==v._drawn_pts and v.alpha_ready(),"new frame and mask agree"): return
		check(v.vision._held_picture==null and v.material.get_shader_parameter("color_texture")==v._desktop_texture,
				"restore the original high-resolution surface with the new mask")
		print("PCVR_PORTRAIT seek=",index," shown=",v.vision.shown," previous=",prior," wait_ms=",Time.get_ticks_msec()-drawn)
		check(roundi(v.vision.shown*.024)==index,"exact frame "+str(index))
		if not await mask("p640",640,360): return
		if index==488:
			var current: PackedByteArray = v.vision.preview.get_image().get_data()
			var input: PackedByteArray = v.vision.target.get_texture().get_image().get_data()
			if initial.is_empty():
				initial=current
				sampled=input
			else:
				check(input==sampled and not sampled.is_empty(),"same decoded input after seek")
				check(current==initial,"seek reset must restore the same alpha")
	# Turning off the effect mid-jump must always release the temporary texture.
	check(v.seek_absolute(0,"exact") and v.vision._held_picture!=null,"begin final seek")
	v.set_alpha(false)
	check(v.vision._held_picture==null and v.vision._portrait_pixels.is_empty() and \
			v.material.get_shader_parameter("color_texture")==v._desktop_texture,"release portrait when disabled")

func mask(mode: String, side: int, width: int, layout := 0) -> bool:
	var expected := Vector2i(width*2,side)
	var ok := await wait_for(func():return not v.alpha_requested or (v.alpha_ready() and v.vision.worker.mode==mode \
			and v.vision.layout==layout and v.vision.preview and Vector2i(v.vision.preview.get_size())==expected))
	print("PCVR_PORTRAIT ",mode," ",v.vision.worker.backend," expected=",expected," got=",
			v.vision.preview.get_size() if v.vision.preview else Vector2.ZERO)
	if not check(ok and v.alpha_requested and v.alpha_ready(),"mask "+mode+" "+str(expected)): return false
	check(v.material.get_shader_parameter("model_size")==Vector2(width,side),"shader shape "+mode)
	if layout==0:
		var texture: Texture2D = v.material.get_shader_parameter("alpha_texture")
		if not check(texture==v.vision.preview,"current alpha binding "+mode): return false
		var both := texture.get_image()
		var left := both.get_region(Rect2i(0,0,width,side))
		var right := both.get_region(Rect2i(width,0,width,side))
		check(left.get_data()==right.get_data(),"mono pair "+mode)
		left.resize(108,192,Image.INTERPOLATE_BILINEAR)
		var pixels := left.get_data()
		var fg := 0
		for p in pixels:
			if p>=128: fg+=1
		check(fg>pixels.size()/16 and fg<pixels.size()/2,"nonempty portrait "+mode)
		if reference:
			var index := clampi(roundi(v.vision.shown*.024),0,743)
			reference.seek(108*192*index)
			var ref := reference.get_buffer(108*192)
			var common := 0
			var total := 0
			for i in ref.size():
				if ref[i]>=128 or pixels[i]>=128: total+=1
				if ref[i]>=128 and pixels[i]>=128: common+=1
			var overlap := float(common)/maxi(total,1)
			print("PCVR_PORTRAIT ",mode," frame=",index," overlap=",overlap)
			# Loose integration bound. Exact per-frame quality is checked separately.
			check(overlap>.70,"person correctly aligned "+mode)
	return true
