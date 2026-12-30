extends SceneTree

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var main: Node3D = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var logo: MeshInstance3D = main.xr_camera.get_node_or_null("StartupLogo")
	if logo:
		logo.ready_to_present = func(): return true
		await logo.finished
	await process_frame
	var menu = main.recent_menu
	menu._activate(menu.NAV_BASE+menu.Section.TOOLBOX)
	var errors := 0
	if main.toolbox._preview.is_processing() or main.toolbox._preview.visible:
		errors += 1
		push_error("scan preview should be dormant on startup")
	var before: bool = main.temporary_passthrough
	var targets := {}
	for i in menu.ToolCards.ITEMS.size():
		var entry: Dictionary = menu.ToolCards.ITEMS[i]
		targets[entry.kind] = menu.ToolCards.BASE + i
		if entry.kind == "translation": continue
		if entry.kind == "doodle":
			main.video.captures.recording = {"id":"recording"}
			menu._activate(menu.ToolCards.BASE+i)
			if main.doodle.active or main.toolbox.capture or not main.toolbox.visible or main.toolbox._phase != "blocked" \
					or main.toolbox.kind != "doodle" or main.temporary_passthrough != before:
				errors += 1
				push_error("recording should block drawing without a camera or passthrough")
			main.video.captures.recording = {}
			main._navigate_back()
		menu._activate(menu.ToolCards.BASE+i)
		for tick in 3: await process_frame
		if entry.kind in ["pc","ps5"]:
			if main.pc_desktop.active or main._active_menu() != menu or menu.pc_setup != main.pc_desktop or not menu.visible or main.temporary_passthrough != before:
				errors += 1
				push_error("PC connection should keep the toolbox and its input active")
		elif entry.kind == "doodle":
			# As in test_doodle_session, the palette opens after the first brush warm-up.
			var until := Time.get_ticks_msec() + 30000
			while main.doodle.active and not main.doodle.panel.visible and Time.get_ticks_msec() < until:
				await process_frame
			if not main.doodle.active or not main.doodle.panel.visible or menu.visible or main._active_menu() != main.doodle.panel \
					or main.toolbox.visible or main.toolbox.capture or main.temporary_passthrough != before:
				errors += 1
				push_error("drawing should keep the current scene without requesting a camera")
		elif not main.toolbox.visible or menu.visible or main._active_menu() != main.toolbox or main.toolbox.kind != entry.kind:
			errors += 1
			push_error("tool entry "+entry.kind)
		if entry.kind == "ruler" and main.toolbox._phase != "ruler":
			errors += 1
			push_error("ruler should not need a camera")
		main._navigate_back()
		await process_frame
		if not menu.visible or menu.pc_setup or main.toolbox.visible or main.doodle.active or menu.section != menu.Section.TOOLBOX or main.temporary_passthrough != before:
			errors += 1
			push_error("tool exit "+entry.kind)
	if targets.has("scan"):
		errors += 1
		push_error("Object scanning should be hidden in the toolbox")
	# Exercise the internal scan-to-viewer handoff without exposing a card.
	var fixture := preload("res://tests/test_tool_scan.gd").new()
	var scanner := preload("res://scripts/toolbox/tool_scan.gd").new()
	scanner.add(fixture._pair(0,false))
	fixture.free()
	main._open_toolbox("scan")
	main.toolbox.leave({"generated":scanner.finish(12000),"title":"Check.splat"})
	await process_frame
	if not main.model_viewer.active or main.model_viewer.current != "photo_splat" or not main.model_viewer._photo_cpu_core:
		errors += 1
		push_error("generated scan did not reach viewer")
	main.model_viewer.close()
	var output := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(output)
	for layout in [1,0,2]:
		var sphere: bool = layout != 1
		var file := output.path_join("check-%d.jpg" % layout)
		var source := Image.create(512,512 if layout == 2 else 256,false,Image.FORMAT_RGB8)
		source.fill(Color.SKY_BLUE)
		if layout == 2: source.fill_rect(Rect2i(0,256,512,256),Color.ORANGE)
		source.save_jpg(file)
		menu._activate(targets["panorama" if sphere else "stereo"])
		main.toolbox.leave({"photo":{"path":"file://"+file,"name":file.get_file(),"layout":layout},"panorama":sphere})
		for tick in 120:
			await process_frame
			if not main.photo.loading: break
		if not main.photo_active or main.photo.loading or main.photo.geometry != (3 if sphere else 0) or main.photo.stereo_sbs != (layout != 0) or main.photo.top_bottom != (layout == 2) or main.photo.swap_eyes:
			errors += 1
			push_error("incorrect camera photo mode %d" % layout)
		main._close_current_media(false)
		await process_frame
		if layout == 2:
			# A fresh URI has no retained source or remembered display mode.
			var folder := file.get_base_dir().path_join("Download")
			DirAccess.make_dir_recursive_absolute(folder)
			var name := "Thru3D-check_360_FullTB.jpg"
			var copy := folder.path_join(name)
			source.save_jpg(copy)
			main.photo.open_image("file://"+copy,name)
			for tick in 120:
				await process_frame
				if not main.photo.loading: break
			if main.photo.loading or main.photo.geometry != 3 or not main.photo.stereo_sbs or not main.photo.top_bottom or main.photo.swap_eyes:
				errors += 1
				push_error("360 FullTB file did not reopen as left-over-right stereo")
			main.photo.close_image()
	print("Toolbox main: %d enter/back cycles, model, 3 camera modes and 360 FullTB reopen, %d failures" % [targets.size() - 1, errors])
	main.queue_free()
	await process_frame
	quit(1 if errors else 0)
