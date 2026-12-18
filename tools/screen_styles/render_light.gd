extends "res://tests/render_screen_extension.gd"
## Use the existing offscreen player fixture and the real glow / strip shaders.
## godot --path app/godot --xr-mode off --script ../../tools/screen_styles/render_light.gd -- --write
const PHOTO := preload("res://backgrounds/previews/magic_cottage.jpg")
const THUMBS := "res://assets/screen_styles/"

func run() -> void:
	var output := THUMBS if "--write" in OS.get_cmdline_user_args() else OUTPUT
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output))
	view.size = Vector2i(1536,768)
	view.own_world_3d = true
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.fov = 50.
	camera.position.z = 2.0
	view.add_child(camera)
	view.add_child(player)
	view.add_child(lamp)
	lamp.show_floor = false
	lamp.tint_room = true
	lamp.set_wrap(0.,camera.global_position)
	player.material.shader = Binding.PAIR_SHADER
	player._binding.layer = true
	var panel := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = SIZE
	panel.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = PHOTO
	panel.material_override = mat
	view.add_child(panel)
	var source := PHOTO.get_image()
	if source.is_compressed(): source.decompress()
	source.convert(Image.FORMAT_RGBA8)
	var hashes := {}
	for mode in ["off","glow","extend","radial"]:
		if mode != "off":
			lamp.set_enabled(true)
			lamp.set_look(.93,1.)
			lamp.set_extension(mode != "glow",.55,1.,mode == "radial")
			lamp._apply(await lamp._sample_light(source,true),"layer")
			for index in 5: lamp._step(.25,true,true,frame,0.)
		var shot := await capture()
		if shot.is_empty(): quit(1); return
		shot.resize(384,192,Image.INTERPOLATE_LANCZOS)
		if hashes.has(hash(shot.get_data())): push_error("Duplicate light preview: "+mode); quit(1); return
		hashes[hash(shot.get_data())] = true
		if shot.save_png(output+"light_"+mode+".png") != OK: quit(1); return
		print("Light preview ",mode)
	view.queue_free()
	await process_frame
	quit(0)
