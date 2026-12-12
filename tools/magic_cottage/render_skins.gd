extends "res://tests/render_cinema_player.gd"
## Seat views of the attic in one of its skins, in the production main scene.
## Args: <output dir> [skin .json] [packed skin room .res]
const VIEWS := [
	["front", Vector3(0,1.15,1.82), Vector3(0,1.6,-4.)],
	["front-left", Vector3(0,1.15,1.82), Vector3(-3.,1.2,-3.)],
	["front-right", Vector3(0,1.15,1.82), Vector3(3.,1.2,-3.)],
	["left", Vector3(0,1.15,1.82), Vector3(-4.,1.3,0.)],
	["right", Vector3(0,1.15,1.82), Vector3(4.,1.3,0.)],
	["up", Vector3(0,1.15,1.82), Vector3(0,4.5,-1.5)],
	["hearth", Vector3(2.4,1.3,-.2), Vector3(3.96,1.09,-.94)],
	["pot", Vector3(2.6,1.6,-2.6), Vector3(4.05,1.55,-3.64)],
	["window", Vector3(-2.6,1.5,-2.6), Vector3(-3.5,1.9,-5.1)],
	# The sitter's own seat, from where the screen hangs.
	["behind", Vector3(0,1.7,-3.2), Vector3(0,.8,1.9)],
	# The crystal ball by the right hand, as the sitter turns to it.
	["ball", Vector3(0,1.15,1.82), Vector3(1.66,.90,1.15)],
]

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[0]
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280,720)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	main = RenderMain.new()
	main.settings_path = output.path_join("settings.cfg")
	main.display = Logic.SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false)
	main.report_timer.stop()
	main.video.set_process(false)
	main.photo.set_process(false)
	main.video.history_enabled = false
	_close_menus()
	main.scenery.select("global","magic_cottage")
	for frame in 600:
		if main.cottage: break
		if not main._cottage_pending.is_empty(): main._sync_cottage(main._cottage_pending[0],main._cottage_pending[1])
		await process_frame
	for i in 4: await process_frame
	# The start-up mark rides on the camera and would sit in the middle of every view.
	for node in main.xr_camera.get_children():
		if node.get_script() and str(node.get_script().resource_path).ends_with("startup_logo.gd"): node.free()
	if args.size() > 2:
		var skin: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
		skin["scene"] = load(args[2])
		main.cottage.apply_skin(skin)
		main.cottage.apply_skin({})
		check(main.cottage.targets.has("Kettle") and main.cottage.targets.has("Atlas"), "The attic's own things answer again after a skin")
		main.cottage.apply_skin(skin)
		# As the player leaves it after a change of style: the small ball home stands beside the big one.
		main.cottage.style = str(skin.name)
		main.cottage.pick_next_style()
		var own: Array = main.cottage.targets.keys().filter(func(id): return id not in ["Ball", "Home"])
		check(own == skin.targets, "Only the skin's own things answer the wand", own)
	# advance() uses elapsed growth time and would reset a stage-only override.
	main.cottage.archive.effective_ms = main.cottage.archive.FULL
	main.cottage.archive.stage = 2
	main.cottage.redraw_plant()
	main._tick_cottage(.02)
	# The player's first-use shader curtain is camera-relative and would
	# otherwise end up in the published preview and on the crystal ball.
	const Warmup := preload("res://scripts/shader_warmup.gd")
	var veil := main.xr_camera.get_node_or_null("ShaderWarmVeil") as Node3D
	for frame in 600:
		if not Warmup.covering(main.cottage) and (not veil or not veil.visible): break
		await process_frame
	check(not Warmup.covering(main.cottage) and (not veil or not veil.visible), "The scene is ready before taking its preview")
	var room: Transform3D = main.cottage.room.global_transform
	for view in VIEWS:
		main.xr_camera.global_position = room * Vector3(view[1])
		main.xr_camera.look_at(room * Vector3(view[2]), Vector3.UP)
		await _shot(view[0])
	viewport.queue_free()
	await process_frame
	print("SKIN RENDER failures ", failures.size())
	quit(1 if failures.size() else 0)
