extends SceneTree
## Galaxy Concert with the Windows player's own film picture: the venue loads, all three screens show the
## film, also through the picture quality passes, and the scene leaves nothing behind.
const ID := "galaxy_concert"
const Layout := preload("res://environments/galaxy_concert/layout.gd")
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failures := 0
var app: Node3D
var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples")

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("PCVR_TEST "+label)

func _initialize() -> void: run.call_deferred()

func until(done: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not done.call() and Time.get_ticks_msec()<end: await process_frame
	return done.call()

func shot(name: String) -> Image:
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if OS.has_environment("THRU3D_SHOTS"): image.save_png(OS.get_environment("THRU3D_SHOTS").path_join("concert-%s.png"%name))
	return image

## The mean colour of nine places of a screen, as the seat sees it.
func seen(image: Image, face: Node3D, size: Vector2) -> Array:
	var camera: Camera3D = app.xr_camera
	var colours := []
	for y in [0.05,0.2,0.35]:
		for x in [-0.31,0.06,0.19]:
			var at: Vector2 = camera.unproject_position(face.global_transform*Vector3(x*size.x,y*size.y,0))
			var sum := Vector3.ZERO
			for i in 9:
				var p := Vector2i(at)+Vector2i(i%3-1,i/3-1)
				if not Rect2i(Vector2i.ZERO,image.get_size()).has_point(p): return []
				var c := image.get_pixelv(p)
				sum += Vector3(c.r,c.g,c.b)
			colours.append(sum/9.0)
	return colours

func same(a: Array, b: Array) -> float:
	if a.is_empty() or a.size()!=b.size(): return INF
	var worst := 0.0
	for i in a.size(): worst = maxf(worst,(a[i]-b[i]).length())
	return worst

func aim(at: Vector3) -> void:
	app.xr_camera.look_at(at,Vector3.UP)

func three(name: String) -> void:
	var screens: Node3D = app.concert_environment._model.screens
	check(await until(func(): return screens.showing,4.0),"All three screens "+name)
	if not screens.showing: return
	var size: Vector2 = app.video._flat.size
	aim(Layout.MAIN)
	var image := await shot(name)
	var centre := seen(image,app.video.panel,size)
	for face in screens._faces: # in the same picture: the film runs on
		var side := seen(image,face,size)
		check(not side.is_empty() and same(side,centre)<0.12,"%s shows the main picture, %s: %.3f"%[face.name,name,same(side,centre)])
	var bright := 0.0
	for c in centre: bright = maxf(bright,c.length())
	check(bright>0.2,"A film and not a dark screen "+name)

func run() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://pcvr-concert.cfg"))
	app = Harness.new()
	app.settings_path = "user://pcvr-concert.cfg"
	root.add_child(app)
	current_scene = app
	for i in 5: await process_frame
	var before := OS.get_static_memory_usage()
	var began := Time.get_ticks_msec()
	app.scenery.select("global",ID)
	check(await until(func(): return app._concert_active() and app.scenery._pending.is_empty(),90.0),"The venue opens "+str(app.scenery._error))
	if not app._concert_active():
		quit(1)
		return
	var host: Node3D = app.concert_environment
	check(await until(func(): return not host._warming,60.0),"Shaders prepared")
	print("PCVR_CONCERT ready in ",Time.get_ticks_msec()-began," ms")
	check(app.xr_camera.global_position.distance_to(Layout.EYE)<0.05,"On the seat")
	aim(Layout.MAIN)
	app.recent_menu.visible = false
	await shot("idle")
	check(not host._model.screens.showing,"No film yet")
	# The desk: a cue starts when the trigger lets go of the key it was pressed on.
	var desk: Node3D = host._model.desk
	for at in [0,3]:
		var middle: Vector3 = desk.global_transform*Vector3(desk._x(at),desk.CAP_Y,desk._height(at))
		var key: Dictionary = host.console_hit([Layout.EYE,(middle-Layout.EYE).normalized()])
		check(int(key.get("index",-1))==at and host.press_console("desktop",key) and host.release_console("desktop",key),"Desk key %d"%at)
	await create_timer(0.8).timeout
	await shot("cue")
	# A film.
	var film: String = samples.path_join("synthetic-audio.mp4")
	var video: Node3D = app.video
	check(video.open_local(video.sources.video_uri(film),"synthetic-audio.mp4",0,false),"Open a film")
	check(await until(func(): return video._desktop_texture!=null and not video.last_pair_empty() if video.has_method("last_pair_empty") else video._desktop_texture!=null,20.0),"First picture")
	await create_timer(0.5).timeout
	app.recent_menu.visible = false
	app.player_menu.visible = false
	await three("film")
	# Picture quality on: the wings borrow what the passes made of it.
	video.picture_quality = true
	video.picture_sharpness = 1.2
	video.picture_denoise = 2
	await create_timer(0.6).timeout
	await three("quality")
	video.picture_quality = false
	# The film's own light on the arena, and the crowd's colour.
	app._on_setting_changed("concert_color","#ff4080")
	await create_timer(0.5).timeout
	await shot("pink")
	check(host.fan.is_equal_approx(Color("#ff4080")),"Crowd colour")
	# Sphere pictures leave the hall; coming back restores the three.
	video.set_projection(3)
	await create_timer(0.4).timeout
	check(not app._concert_active() or not host._model.screens.showing,"No wings for a 360 film")
	video.set_projection(0)
	await create_timer(0.4).timeout
	await three("again")
	video.close_video()
	check(await until(func(): return not host._model.screens.showing,3.0),"Closing the film empties the wings")
	app.scenery.select("global","dark")
	check(await until(func(): return not app._concert_active() and app.scenery._pending.is_empty(),20.0),"Leave")
	await create_timer(1.0).timeout
	check(host._model==null,"The venue is let go of")
	print("PCVR_CONCERT memory MB ",(OS.get_static_memory_usage()-before)/1048576)
	app.queue_free()
	await process_frame
	print("PCVR_CONCERT checks=%d failures=%d"%[checks,failures])
	quit(1 if failures else 0)
