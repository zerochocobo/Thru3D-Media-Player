extends SceneTree
## Reproduce a compositor-backed desktop without Android. Only the decoder and
## OpenXR submission are fakes. The display policy and eye-buffer shader are real.
const Fixture := preload("res://tests/test_pc_desktop.gd")
const Main := preload("res://scripts/main.gd")
var failures: Array[String] = []
var checks := 0

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok: failures.append(reason)

func _initialize() -> void: run.call_deferred()

func run() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(800,600)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.environment = Environment.new()
	viewport.add_child(camera)
	var main := Main.new()
	main.display.configure(viewport,camera.environment,null,true)
	main.display.preview = false
	var host := Fixture.Host.new()
	viewport.add_child(host)
	var pc := Fixture.PC.new()
	host.add_child(pc)
	await process_frame
	pc.screen.free()
	var screen := Fixture.StreamingScreen.new()
	host.add_child(screen)
	pc.screen = screen
	pc.active = true
	main.pc_desktop = pc
	var layer := Fixture.TestLayer.new()
	screen._direct = layer
	screen._hole = ShaderMaterial.new()
	screen._hole.shader = screen.HOLE
	screen._hole.render_priority = screen.VIDEO_PRIORITY
	screen.pixels = Vector2i(1920,1080)
	check(screen._desktop_output(true),"Attach native desktop")
	for mode in ["floating","curved","cinema"]:
		screen.reset_pose(Transform3D.IDENTITY)
		if mode=="curved":
			screen.curve = 40
			screen.resize()
		if mode=="cinema":
			screen.project({"width":2.2,"height":1.24,"viewer":Vector3.ZERO,
				"anchor":Transform3D(Basis.IDENTITY,Vector3(0,0,-1.85)),
				"beach":false,"free":false,"arc":0.0,"limit":120.0,"reach":1.85},{})
		check(screen.present()=="" and layer.submitted,mode+" desktop submitted")
		pc._controls()
		main.display.set_menu_layers(true)
		main._sync_display_policy()
		check(viewport.transparent_bg,mode+" with controls open")
		pc._live()
		main.display.set_menu_layers(false)
		main._sync_display_policy()
		check(not pc.visible and layer.submitted and viewport.transparent_bg and camera.environment.background_color.a==0.0,
			mode+" must remain clear when controls close")
		if OS.get_cmdline_user_args().has("--render"):
			for frame in 4: await process_frame; await RenderingServer.frame_post_draw
			var pixels := viewport.get_texture().get_image()
			var alpha := pixels.get_pixelv(viewport.size / 2).a
			print("PC projection ",mode," alpha=",alpha)
			check(alpha < .02,mode+" rendered hole is opaque")
		screen.hide()
		main._sync_display_policy()
		check(not viewport.transparent_bg,mode+" hidden desktop releases transparency")
	screen.show()
	screen.set_mode(1)
	screen.depth.available = true
	check(screen.present()=="" and screen.switched,"Switch to eye-buffer 3D")
	main._sync_display_policy()
	check(not viewport.transparent_bg,"3D releases the native desktop")
	screen.set_mode(0)
	screen.present()
	main._sync_display_policy()
	check(viewport.transparent_bg,"2D resumes without opening controls")
	screen.set_mode(0,true)
	main._sync_display_policy()
	check(not viewport.transparent_bg and not layer.submitted,"Preparing a cutout hides the full native desktop")
	screen.set_mode(0)
	screen.present()
	main._sync_display_policy()
	check(viewport.transparent_bg and layer.submitted,"Canceling the cutout restores the native desktop")
	var fallback := Fixture.TestFallback.new()
	fallback.material = ShaderMaterial.new()
	screen._fallback = fallback
	layer.fail = true
	screen.present()
	main._sync_display_policy()
	check(not viewport.transparent_bg and not layer.submitted,"Eye-buffer fallback needs no projection hole")
	layer.fail = false
	screen._desktop_output(true)
	screen.present()
	main._sync_display_policy()
	check(viewport.transparent_bg,"Native desktop reopens after texture fallback")
	screen.close()
	main._sync_display_policy()
	check(not viewport.transparent_bg,"Closed desktop releases transparency")
	main.display.set_video_layer(true)
	main._sync_display_policy()
	check(viewport.transparent_bg,"Independent video underlay remains visible")
	main.free()
	viewport.free()
	await process_frame
	for failure in failures: push_error(failure)
	print("PC projection: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)
