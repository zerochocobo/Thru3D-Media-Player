extends SceneTree
## A flat film hides glass behind it, also when the engine sorts that glass in front. What is nearer still shows,
## and a cut-out film hides nothing.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failures := 0
var shots := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_FILM_DEPTH "+label)

func _initialize() -> void: run.call_deferred()

func until(rule: Callable,limit := 12000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while Time.get_ticks_msec()<end:
		if rule.call(): return true
		await process_frame
	return false

func seen(at: Vector2) -> Color:
	for i in 4: await process_frame
	await RenderingServer.frame_post_draw
	var picture := root.get_texture().get_image()
	shots += 1
	if not OS.get_environment("PCVR_SHOTS").is_empty(): picture.save_png(OS.get_environment("PCVR_SHOTS").path_join("film-depth-%d.png"%shots))
	at *= Vector2(picture.get_size())/Vector2(root.get_visible_rect().size)
	return picture.get_pixelv(Vector2i(at.clamp(Vector2.ZERO,Vector2(picture.get_size()-Vector2i.ONE))))

## Against its green: the film may stand on a picture that is bright in red already.
static func redder(now: Color,before: Color) -> bool: return (now.r-now.g)-(before.r-before.g)>0.15

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test") or OS.get_cmdline_user_args().is_empty():
		quit(2)
		return
	var app := Harness.new()
	app.settings_path = "user://pcvr-film-depth.cfg"
	root.add_child(app)
	current_scene = app
	var v: Node = app.video
	v.audio_muted = true
	v.default_auto_depth = false

	v.subtitle_auto_load = false
	check(v.open_local("file://"+OS.get_cmdline_user_args()[0].replace("\\","/").uri_encode(),"Sample"),"Open")
	check(await until(func(): return v._drawn_pts>=0),"First picture")
	v.pause_playback()
	v.set_projection(0)
	v.set_stereo_layout(0)
	app.background.select("dark")
	app._update_background()
	app.player_menu.visible = false
	await create_timer(1.0).timeout
	var camera: Camera3D = root.get_camera_3d()
	var spot := camera.unproject_position(v.panel.global_position)
	var film := await seen(spot)
	var glass := MeshInstance3D.new()
	glass.mesh = QuadMesh.new()
	glass.mesh.size = Vector2(6,6)
	var red := StandardMaterial3D.new()
	red.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	red.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	red.cull_mode = BaseMaterial3D.CULL_DISABLED
	red.albedo_color = Color(1,0,0,0.6)
	glass.material_override = red
	glass.sorting_offset = 50.0
	app.add_child(glass)
	var away: Vector3 = (v.panel.global_position-camera.global_position).normalized()
	glass.global_transform = Transform3D(v.panel.global_basis.orthonormalized(),v.panel.global_position+away*0.4)
	check(not redder(await seen(spot),film),"Glass behind the film stays behind it")
	var beside := camera.unproject_position(v.panel.global_position+v.panel.global_basis.orthonormalized().y*(v._flat.size.y*0.5+0.12))
	glass.visible = false
	var room := await seen(beside)
	glass.visible = true
	check(redder(await seen(beside),room),"It still shows beside the film")
	glass.global_position = v.panel.global_position-away*0.4
	check(redder(await seen(spot),film),"Glass before the film covers it")
	glass.global_position = v.panel.global_position+away*0.4
	v.set_screen_style(Vector2(0.2,0.0))
	var corner := camera.unproject_position(v.panel.global_position+v.panel.global_basis.orthonormalized()*Vector3(-v._flat.size.x*0.5+0.01,v._flat.size.y*0.5-0.01,0))
	check(redder(await seen(corner),room),"And through a rounded corner")
	v.set_screen_style(Vector2.ZERO)
	v.alpha_enabled = true
	await process_frame
	await process_frame
	check(v.material.next_pass==null and v.material.render_priority==0,"A cut-out film hides nothing")
	v.alpha_enabled = false
	await process_frame
	await process_frame
	check(v.material.next_pass!=null,"The whole film does again")
	v.set_projection(1)
	await process_frame
	await process_frame
	check(v.material.next_pass==null,"A film all around does not")
	app.queue_free()
	await process_frame
	print("PCVR_FILM_DEPTH checks=",checks," failures=",failures)
	quit(1 if failures else 0)
