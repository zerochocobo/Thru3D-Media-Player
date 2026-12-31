extends SceneTree
## Turning to the next photo while photos are shown in space: neither the plain picture nor its plain pair is shown
## before the space is ready.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failures := 0
var photo: Node

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_PHOTO_SPACE "+label)

func _initialize() -> void: run.call_deferred()

func until(rule: Callable,limit := 60000) -> int:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec()-start<limit:
		if rule.call(): return Time.get_ticks_msec()-start
		await process_frame
	return -1

func in_space() -> bool: return photo.spatial_requested and is_instance_valid(photo._spatial) and photo._spatial.prepared and photo._spatial.visible

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var app := Harness.new()
	app.settings_path = "user://photo-space.cfg"
	root.add_child(app)
	current_scene = app
	photo = app.photo
	var images := []
	for i in 4:
		var path := ProjectSettings.globalize_path("user://space-%s-%d.png"%[Time.get_ticks_usec(),i])
		var image := Image.create(1920,1080,false,Image.FORMAT_RGB8)
		for y in 1080: image.fill_rect(Rect2i(0,y,1920,1),Color.from_hsv(0.15*i,0.4,0.3+0.6*y/1080.0))
		image.fill_rect(Rect2i(700+60*i,300,400,780),Color.YELLOW)
		check(image.save_png(path)==OK,"Sample")
		images.append({"title":path.get_file(),"uri":app.video.sources.video_uri(path),"kind":"image"})
	app.photo_active = true
	photo.set_depth_mode("fast")
	check(photo.open_image(images[0].uri,images[0].title,images) and await until(func(): return not photo.loading and photo._texture!=null and not photo._presentation_pending)>=0,"First photo")
	check(photo.set_depth(true) and await until(func(): return photo.depth_enabled)>=0,"3D")
	check(photo.set_spatial_mode(true,true) and await until(in_space)>=0,"In space")
	check(await until(func(): return photo._pc_next.has("raw"),8000)>=0,"The next photo's depth is prepared in space")
	for at in [1,2,3,2]:
		var before: int = photo.index
		check(photo.navigate(1 if at>before else -1),"Turn")
		var bare := [] # frames with the new picture out of its space
		var began := Time.get_ticks_msec()
		var took := await until(func():
			var arrived: bool = photo.index==at and not photo.loading and str(photo.local_uri)==images[at].uri
			if arrived and not in_space() and float(photo.material.get_shader_parameter("presentation_opacity"))>0.0 and photo.panel.visible:
				bare.append(Time.get_ticks_msec()-began)
			return arrived and in_space(),20000)
		check(took>=0,"Photo %d reaches its space"%at)
		check(bare.is_empty() or bare[0]>photo.SPACE_WAIT_MS,"Photo %d is not shown out of it first %s"%[at,str(bare.slice(0,4))])
		print("PCVR_PHOTO_SPACE photo ",at," ms=",took," bare frames=",bare.size())
		await until(func(): return photo._pc_next.has("raw"),4000)
	check(photo._pc_prefetch_hits>=2,"And used %d"%photo._pc_prefetch_hits)
	# A cutout turns 3D on, so photos shown in space follow it: its button must not stay locked there.
	check(in_space() and photo.snapshot().portrait_available,"A cutout is offered in space")
	check(photo.set_portrait(true) and photo.portrait_requested and not photo.spatial_requested and photo.spatial_preferred,"It takes over from the space")
	check(await until(func(): return photo.portrait_enabled or not photo.portrait_requested)>=0 and photo.portrait_error in ["","No person detected"],"It is looked for "+photo.portrait_error)
	photo.set_portrait(false)
	check(await until(in_space,20000)>=0,"The space returns after it")
	photo._pc_wait_until = 0
	photo._presentation_pending = true
	photo._pc_waiting = photo._display_request
	check(await until(func(): return not photo._presentation_pending,3000)>=0,"The wait has an end")
	photo.close_image()
	app.queue_free()
	await process_frame
	print("PCVR_PHOTO_SPACE checks=",checks," failures=",failures)
	quit(1 if failures else 0)
