extends SceneTree
## Desktop split of the per-frame cost of scrolling the library and settings with the thumbstick:
## the menu's own scroll handling (row placement, rebuilds) and the compositor capture update
## (bounds, signature). Main-thread times only; device frame pacing comes from menu_bench.
const Library := preload("res://scripts/library_menu.gd")
const Capture := preload("res://scripts/menu_composition.gd")
const Display := preload("res://scripts/xr_display.gd")
const FRAMES := 240

func _initialize() -> void: call_deferred("run")

func frames(count := 1) -> void:
	for i in count:
		await process_frame; await RenderingServer.frame_post_draw

func run() -> void:
	var viewport := SubViewport.new(); viewport.size = Vector2i(800, 600); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var origin := Node3D.new(); viewport.add_child(origin)
	var camera := Camera3D.new(); camera.position = Vector3(0, 0, 1.6); origin.add_child(camera)
	var world := WorldEnvironment.new(); world.environment = Environment.new(); viewport.add_child(world)
	var display := Display.new(); display.configure(viewport, world.environment, null, true)
	var library := Library.new(); origin.add_child(library); library.set_process(false)
	var capture := Capture.new(); viewport.add_child(capture)
	capture.configure(origin, camera, display, [library], false, true); capture.set_process(false)
	library.visible = true
	var report := {}
	for setup in ["settings_general", "settings_display", "files_list", "files_grid"]:
		match setup:
			"settings_general", "settings_display":
				library._activate(Library.NAV_BASE + Library.Section.SETTINGS)
				library._activate(Library.TAB_BASE + (Library.GENERAL_TAB if setup == "settings_general" else Library.DISPLAY_TAB))
			_:
				library.section = Library.Section.LOCAL
				library._local_stack = [{"id": "internal", "title": "Internal", "path": "/sdcard"}]
				var entries := []
				for i in 667: entries.append({"title": "Screenshot_%04d.jpg" % i, "uri": "file:///sdcard/Shots/%04d.jpg" % i, "size": 300000 + i, "modified": 1700000000 + i})
				library._local_entries = entries
				library.view_mode = "grid" if setup == "files_grid" else "list"
				library.scroll = 0.0
				library.refresh()
		await frames(3); capture.update(); await frames(2); capture.update()
		var menu_us := PackedInt64Array(); var capture_us := PackedInt64Array(); var signature_us := PackedInt64Array()
		var rebuilds := 0
		for i in FRAMES:
			var direction := -1.0 if (i / 60) % 2 == 0 else 1.0
			var line := library._first_line()
			var t0 := Time.get_ticks_usec()
			library.stick_scroll(direction, 1.0 / 72.0)
			var t1 := Time.get_ticks_usec()
			capture.update()
			var t2 := Time.get_ticks_usec()
			capture._visual_signature()
			var t3 := Time.get_ticks_usec()
			if library._first_line() != line: rebuilds += 1
			menu_us.append(t1 - t0); capture_us.append(t2 - t1); signature_us.append(t3 - t2)
			await frames(1)
		report[setup] = {"rows": library.rows.size(), "rebuilds": rebuilds, "nodes": _count(library),
			"menu_ms": _stats(menu_us), "capture_ms": _stats(capture_us), "signature_ms": _stats(signature_us)}
		print(setup, " ", JSON.stringify(report[setup]))
	quit(0)

func _count(node: Node) -> int:
	var total := 1
	for child in node.get_children(): total += _count(child)
	return total

static func _stats(values: PackedInt64Array) -> Dictionary:
	var sorted := values.duplicate(); sorted.sort()
	var total := 0
	for value in sorted: total += value
	return {"mean": snappedf(total / 1000.0 / sorted.size(), 0.01), "p50": snappedf(sorted[sorted.size() / 2] / 1000.0, 0.01),
		"max": snappedf(sorted[-1] / 1000.0, 0.01)}
