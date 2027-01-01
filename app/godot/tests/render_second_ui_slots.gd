extends "res://tests/render_menu_slots.gd"
const Files := preload("res://scripts/modern_ui/library.gd")
const Video := preload("res://scripts/modern_ui/player.gd")
const Fixture := preload("res://tests/render_second_ui.gd")
const Navigation := preload("res://tests/test_library_navigation_memory.gd")
const CornerZoom := preload("res://scripts/modern_ui/corner_zoom.gd")

func measure(capture: Node, tag: String, scale: float, expected_slot: int) -> void:
	await settle(capture)
	var active := used(capture).filter(func(slot): return not slot.empty)
	var summary := []
	for slot in active:
		var density: float = slot.raw.size.x / slot.layer.quad_size.x
		summary.append([slot.index, slot.layer.quad_size, roundi(density)])
		# The wide board has as many pixels as the classic page's panel and side column together.
		check(density >= Capture.DENSITY * scale * (0.92 if slot.index == Capture.WIDE_SLOT and slot.rect.size.y < 1.5 else 0.95 if slot.index != Capture.WIDE_SLOT else 0.85), "%s density %.0f" % [tag, density])
	print(tag, " ", summary, " ", pixels(active), " pixels")
	check(active.any(func(slot): return slot.index == expected_slot), tag + " wrong slot")
	# A layer is drawn head-on and stays still: the softened small copies of the glyphs have no place in it.
	for slot in active:
		check(slot.nodes.all(func(node): return not node is Label3D or node.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR), "%s slot %d has soft text" % [tag, slot.index])
	if active.any(func(slot): return slot.index == Capture.WIDE_SLOT):
		var classic := Capture.slot_pixels(Capture.SLOT_METRES[0], scale); var column := Capture.slot_pixels(Capture.SLOT_METRES[1], scale)
		check(pixels(active) <= (classic.x * classic.y + column.x * column.y) * 1.01, "%s reads no more than the classic page: %d" % [tag, pixels(active)])

## The slot the library's main page is in.
func board(layout: String) -> int: return Capture.WIDE_SLOT if layout == "modern" else 0

## The timeline and captions share the bar's background. In the native layer
## their strokes must be present and the space around them must stay clear.
func check_transport(slot: Dictionary, player: Video, tag: String) -> PackedByteArray:
	var image: Image = slot.raw.get_texture().get_image()
	var stationary := PackedByteArray()
	for node in [player._title, player._progress, player._thumb, player._elapsed, player._duration, player._status]:
		check(slot.nodes.has(node), tag + " transport uses one HD layer")
	var areas := {"rail": Rect2(-player.BAR_SEEK * 0.5, player._progress.position.y - 0.006, player.BAR_SEEK, 0.012)}
	for label: Label3D in [player._elapsed, player._duration, player._status]:
		if not label.visible: continue
		var box := label.get_aabb()
		var size := Vector2(box.size.x, box.size.y)
		var centre := label.position + box.get_center()
		areas[label.text] = Rect2(Vector2(centre.x, centre.y) - size * 0.5, size)
	for key in areas:
		var rect: Rect2 = areas[key]
		var a: Vector2 = slot.camera.unproject_position(player.to_global(Vector3(rect.position.x, rect.end.y, 0)))
		var b: Vector2 = slot.camera.unproject_position(player.to_global(Vector3(rect.end.x, rect.position.y, 0)))
		var ink := 0
		var clear := 0
		for y in range(ceili(a.y), floori(b.y)):
			for x in range(ceili(a.x), floori(b.x)):
				var alpha := image.get_pixel(x, y).a
				if alpha > 0.8: ink += 1
				if alpha < 0.02: clear += 1
		check(ink > 0 and clear > 0, "%s %s must have visible details without a separate plate" % [tag, key])
		if key == "rail":
			# The fixture's thumb is in the first quarter. Compare the entire unused half.
			var start := Vector2i(ceili((a.x + b.x) * 0.5), ceili(a.y))
			stationary = image.get_region(Rect2i(start, Vector2i(b.floor()) - start)).get_data()
	return stationary

## The corners' lines and figure stand in a layer as dense as the menu beside them, never in the eye
## buffer (they read as blurred there), take no layer from the page, and a pull paints only their own.
func check_corners(capture: Node, library: Node3D, zoom: Node3D, camera: Camera3D, tag: String, scale: float) -> void:
	await settle(capture)
	var texts := library.find_children("*", "Label3D", true, false).filter(func(label): return label.is_visible_in_tree() and label.layers & Capture.GROUP_MASK)
	var reserved: int = capture.layer_reservation()
	var eye := camera.global_position
	var aim := func(corner: int, times: float) -> Array:
		var middle: Vector3 = library.to_global(library.panel_centre())
		return [eye, (middle + (library.to_global(CornerZoom.point(library, corner)) - middle) * times - eye).normalized()]
	var free := func(_menu, _ray): return false
	for corners in [[0], [1], [2], [3], [0, 3]]:
		var rays := {}
		for corner in corners: rays["hand%d" % corner] = aim.call(corner, 1.0)
		for held in ([false, true] if corners.size() == 1 else [false]):
			var name := "%s corners %s%s" % [tag, corners, " held" if held else ""]
			if held: zoom.hold(library, corners[0], rays.values()[0], 1.0, Vector2(0.7, 1.3))
			for i in 2: zoom.place(library, rays, free, 1.0)
			await settle(capture)
			for corner in corners:
				var mine := used(capture).filter(func(slot): return slot.nodes.has(zoom._lines[corner]))
				check(mine.size() == 1 and not mine[0].empty, name + " drawn in a layer of its own")
				if mine.is_empty(): continue
				var density: float = mine[0].raw.size.x / mine[0].layer.quad_size.x
				check(density >= Capture.DENSITY * scale, "%s density %.0f" % [name, density])
				check(mine[0].nodes.all(func(node): return zoom.is_ancestor_of(node)), name + " which holds nothing of the page")
				if held:
					check(mine[0].nodes.has(zoom._figure) and mine[0].nodes.has(zoom._plate), name + " with its figure")
					var box: AABB = zoom._plate.get_aabb()
					var rect: Rect2 = mine[0].rect
					for i in 8:
						var at: Vector3 = mine[0].relative.affine_inverse() * (zoom._corners[corner].position + zoom._plate.position + box.get_endpoint(i))
						check(rect.has_point(Vector2(at.x, at.y)), name + " whole")
			check(texts.all(func(label): return label.layers & Capture.GROUP_MASK), name + " leaves the page its layers")
			check(capture.layer_reservation() == reserved, name + " adds no layer")
			if not held: continue
			# Once settled, new figures paint the corner's layer and leave the board as it is.
			for i in 4: await frames(1); capture.update()
			var board: Dictionary = used(capture).filter(func(slot): return slot.nodes.has(library._backdrop))[0]
			for times in [1.05, 1.1, 1.15]:
				zoom.pull(aim.call(corners[0], times)); zoom.place(library, {}, free, 0.1)
				capture.update()
				check(zoom.figure() == "%d%%" % roundi(times * 100.0) and board.tail == 0, "%s to %s paints only itself" % [name, zoom.figure()])
				for i in 4: await frames(1); capture.update()
			zoom.release()
	for i in 2: zoom.place(library, {}, free, 1.0)
	await settle(capture)
	check(not zoom.visible and used(capture).all(func(slot): return slot.nodes.all(func(node): return not zoom.is_ancestor_of(node))), tag + " and nothing is kept once they are gone")

func run() -> void:
	for low in [false, true]:
		var viewport := SubViewport.new()
		viewport.size = Vector2i(800, 600)
		viewport.own_world_3d = true
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(viewport)
		var origin := Node3D.new()
		viewport.add_child(origin)
		var camera := Camera3D.new()
		camera.position.z = 1.6
		origin.add_child(camera)
		var world := WorldEnvironment.new()
		world.environment = Environment.new()
		viewport.add_child(world)
		var display := Display.new()
		display.configure(viewport, world.environment, null, true)
		var library := Files.new()
		library.catalog = Fixture.Catalog.new()
		origin.add_child(library)
		while library.experience.preparing(): await process_frame
		library.attach_platform(Navigation.Platform.new())
		var player := Video.new()
		player.state_provider = Fixture.video_state
		player.ui_prefs = library.ui_prefs
		origin.add_child(player)
		player.set_process(false)
		var photo := Fixture.PhotoHost.new()
		photo.state_provider = Fixture.photo_state
		photo.ui_prefs = library.ui_prefs
		origin.add_child(photo)
		photo.set_process(false)
		var capture := Capture.new()
		viewport.add_child(capture)
		capture.configure(origin, camera, display, [library, player, photo], low, true)
		capture.set_process(false)
		var scale := Capture.LOW_END_SCALE if low else 1.0
		var zoom := CornerZoom.new()
		origin.add_child(zoom)
		capture.register_companion(zoom)
		library.visible = true
		library.load_view_mode("grid")
		for layout in ["modern", "classic", "modern"]:
			library.ui_prefs.layout = layout
			library.scale = Vector3.ONE * library.ui_prefs.size_factor(true)
			library.ui_prefs.apply_theme(ConfigFile.new())
			library.refresh()
			await measure(capture, layout + " home", scale, board(layout))
			if layout == "modern": await check_corners(capture, library, zoom, camera, "home", scale)
			library.collections.switch_tab(Files.Collections.GUIDE)
			await measure(capture, layout + " getting started", scale, board(layout))
			var main: Dictionary = capture.slots[board(layout)]
			for button in library._buttons:
				if button.target in [Files.StartPage.PLAY, Files.StartPage.PHOTO, Files.StartPage.SCENE, Files.StartPage.BOOK, Files.StartPage.MODEL, Files.StartPage.OPEN]:
					check(main.nodes.has(button.node), layout + " guide action on main plane " + str(button.target))
			library._activate(Files.StartPage.OPEN)
			await measure(capture, layout + " sources", scale, board(layout))
			library.collections.switch_tab(0)
		library.section = Files.Section.LOCAL
		library._local_stack = [{"id": "/disk", "title": "Disk"}]
		library._load_section()
		await process_frame
		library.refresh()
		await measure(capture, "directory", scale, board("modern"))
		await check_corners(capture, library, zoom, camera, "directory", scale)
		for section in [Files.Section.SETTINGS, Files.Section.TOOLBOX, Files.Section.WEB]:
			library.section = section; library.refresh()
			await check_corners(capture, library, zoom, camera, "section %d" % section, scale)
		library.section = Files.Section.LOCAL; library.refresh()
		library.directory_music.report = {"label":"Evening", "added":3, "existing":1, "failed":2}
		library.refresh()
		await measure(capture, "directory with retry", scale, board("modern"))
		library.directory_music.report = {}
		# Both library headers must keep the live label on the main panel as its width changes.
		var browser := library.server_browser
		for layout in ["classic", "modern"]:
			library.ui_prefs.layout = layout
			library.scale = Vector3.ONE * library.ui_prefs.size_factor(true)
			library.ui_prefs.apply_theme(ConfigFile.new())
			for server in [false, true]:
				var tag := "%s library update server=%s" % [layout, server]
				library.section = Files.Section.MEDIA_SERVER if server else Files.Section.LOCAL
				library._local_stack = [{"id": library.local_library.ALL, "title": "Library"}]
				if server:
					browser.server = browser.local.server_entry()
					browser.capabilities = browser.server.capabilities
					browser.view = "home"
				library.local_library.scanning = {}
				library.refresh()
				await settle(capture)
				# The tall focused server plane exceeds the ordinary directory slot's nominal
				# height. Compare its own idle dimensions, pixel budget and layers to the scan.
				var idle_size: Vector2 = capture.slots[board(layout)].layer.quad_size
				var idle_pixels := pixels(used(capture).filter(func(slot): return not slot.empty))
				library.local_library.event({"state":"local_scan", "scan":{"found":12}})
				await settle(capture)
				var label: Label3D = library.local_library._update_label
				library.local_library.event({"state":"local_scan", "scan":{"phase":"organize", "organized":12000, "total":20000}})
				if server: await settle(capture)
				else: await measure(capture, tag, scale, board(layout))
				var panel: Dictionary = capture.slots[board(layout)]
				print(tag, " idle and scanning ", idle_size, " -> ", panel.layer.quad_size, " density ", roundi(panel.raw.size.x / panel.layer.quad_size.x))
				check(idle_size.is_equal_approx(panel.layer.quad_size), tag + " unchanged panel density")
				check(idle_pixels == pixels(used(capture).filter(func(slot): return not slot.empty)), tag + " unchanged layer budget")
				check(is_instance_valid(label) and "12000" in label.text and used(capture).any(func(slot): return slot.index == board(layout) and slot.nodes.has(label)), tag + " progress in main layer")
				if server: browser.local.forget()
		library.local_library.scanning = {}
		library.section = Files.Section.LOCAL
		library._local_stack = [{"id": "/disk", "title": "Disk"}]
		library.dismiss()
		library.visible = false
		player.visible = true
		for layout in ["classic", "modern"]:
			player.ui_prefs.layout = layout
			var movie := Fixture.video_state()
			player.state_provider = func(): return movie
			player.ui_prefs.apply_theme(ConfigFile.new())
			player.scale = Vector3.ONE * player.ui_prefs.size_factor(false)
			player._layout_eye = player.to_local(camera.global_position)
			player.refresh()
			await measure(capture, layout + " video", scale, 4)
			check(used(capture).any(func(slot): return slot.index == 4 and slot.nodes.has(player._status)), layout + " video details in bar layer")
			var bar: Dictionary = capture.slots[4]
			check_transport(bar, player, layout + " bookmarks")
			movie.mode_match = "Recheck current video"
			player._activate(player.MODE)
			await measure(capture, layout + " recheck mode", scale, 4)
			var controls := player._buttons.filter(func(b): return b.target in [player.MODE_RECHECK, player.MODE_REUSE])
			check(controls.size() == 2 and used(capture).any(func(slot): return slot.nodes.has(controls[0].node) and slot.nodes.has(controls[1].node)), layout + " mode footer on one layer")
			player._activate(player.MODE)
			movie.erase("mode_match")
			await settle(capture)
			bar = capture.slots[4]
			# Names that stay on a sample's controls belong to the bar's own layer: no extra layer, no lower density.
			var plain := used(capture).filter(func(slot): return not slot.empty).size()
			var plain_size: Vector2 = bar.layer.quad_size
			movie.merge({"depth_requested": false, "alpha_requested": false, "depth_enabled": false, "alpha_available": true, "depth_available": true}, true)
			player.sample_guides = {movie.source_uri: ["alpha", "depth"]}
			player.refresh()
			await measure(capture, layout + " invited controls", scale, 4)
			check(player._invited.size() == 2, layout + " both controls invite")
			for button in player._invited:
				check(capture.slots[4].nodes.has(button.invite_plate) and capture.slots[4].nodes.has(button.invite_arrow), layout + " name and arrow are in the bar layer")
			check(used(capture).filter(func(slot): return not slot.empty).size() == plain and capture.slots[4].layer.quad_size.is_equal_approx(plain_size), layout + " invitations add no layer and keep the bar's density")
			player.sample_guides = {}
			movie.merge(Fixture.video_state(), true)
			player.refresh(); await settle(capture)
			bar = capture.slots[4]
			movie.bookmarks = []
			movie.shown_picture = {"size":[3840,2160]}
			player.refresh()
			await settle(capture)
			var rail := check_transport(bar, player, layout + " flat")
			var pose: Transform3D = bar.layer.global_transform
			var size: Vector2 = bar.layer.quad_size
			movie.position_ms += 1000
			movie.output_fps = 72
			player.refresh_values()
			await settle(capture)
			check(player._elapsed.text == "15:25" and player._status.text.ends_with("72 fps"), layout + " live clocks and output")
			check(not rail.is_empty() and rail == check_transport(bar, player, layout + " tick"), layout + " no rail pixel shifts on a clock and FPS tick")
			check(bar.layer.global_transform.is_equal_approx(pose) and bar.layer.quad_size.is_equal_approx(size), layout + " moving time and FPS keep the same bar projection")
			movie.picture_quality = false
			player.refresh_values()
			await settle(capture)
			check(not player._status.visible, layout + " quality off hides video details")
			check(rail == check_transport(bar, player, layout + " off"), layout + " quality off leaves the rail fixed")
			player.state_provider = Fixture.video_state
			player._activate(109)
			# The open slider and transport share one taller plane (menu_composition._kind).
			await measure(capture, layout + " volume", scale, 0)
			check(used(capture).any(func(slot): return slot.index == 0 and slot.nodes.has(player._volume_label) and slot.nodes.has(player._status)), layout + " volume label in popup")
			player.navigate_back()
			player.state_provider = Fixture.listening_state
			player._subtitle_open = true
			player._set_subtitle_detail("listening")
			player.refresh()
			await measure(capture, layout + " live captions", scale, 4)
			check(player._subtitle_panel_bounds.size.y < 0.80, layout + " automatic start and display fit within the previous listening panel")
			check(used(capture).any(func(slot): return slot.index not in [0, 4] and slot.nodes.has(player._listening_detail_label)), layout + " counters use spare space on the left")
			player._reset_navigation()
			player.state_provider = Fixture.stereo_state
			player.section = 1
			player._adjustment = "stereo_view"
			player.refresh()
			await measure(capture, layout + " stereo size", scale, 4)
			var size_label: Label3D = player._adjust_rows[player.STEREO_SIZE].label
			check(used(capture).any(func(slot): return slot.index in [0, 4] and slot.nodes.has(size_label)), layout + " stereo size in full-width settings panel")
			player._reset_navigation()
			player.state_provider = Fixture.video_state
		var extra := Fixture.video_state().merged(Fixture.extra_actions(), true)
		player.state_provider = func(): return extra
		player.refresh()
		player.music_quick.expanded = true
		player.refresh_music_quick_controls()
		await measure(capture, "music", scale, 4)
		player.music_quick.reset()
		player._activate(Video.MORE)
		player._activate(player.DANMAKU_OPEN)
		await measure(capture, "danmaku", scale, 4)
		player.state_provider = Fixture.danmaku_state
		player.refresh()
		await measure(capture, "modern danmaku position", scale, 4)
		player.choices.opened = "danmaku_ring_position"
		player.refresh()
		await measure(capture, "modern danmaku options", scale, 4)
		check(player.choices.popup.get("choices", []).size() == 4, "modern danmaku choices")
		player._reset_navigation()
		player.state_provider = Fixture.video_state
		player.refresh()
		player._activate(Video.MORE)
		await measure(capture, "more", scale, 4)
		player._activate(Video.EDIT)
		await measure(capture, "editor", scale, 0)
		player.navigate_back()
		player._activate(11)
		await measure(capture, "settings", scale, 4)
		player._activate(player.SCREEN_SETTINGS)
		await measure(capture, "screen settings", scale, 4)
		player._activate(player.PLAYBACK_SETTINGS)
		player.navigate_back()
		await measure(capture, "return", scale, 4)
		library.reparent(player, false)
		library.scale = Vector3.ONE
		player.expanded_library = library
		library.visible = true
		for compact in [true, false]:
			library.playback_expanded = not compact
			library.set_compact(compact)
			library.refresh()
			await measure(capture, "attached compact=%s" % compact, scale, 4)
		library.dismiss()
		# Classic shortcuts extend beyond the usual slot with capture, music and
		# danmaku all present. The next movie must not inherit the wider projection.
		player.ui_prefs.layout = "classic"
		player.scale = Vector3.ONE * player.ui_prefs.size_factor(false)
		player._layout_eye = player.to_local(camera.global_position)
		player.state_provider = Fixture.video_state
		player.refresh()
		await settle(capture)
		var normal_bar: Vector2 = capture.slots[4].layer.quad_size
		player.state_provider = Fixture.danmaku_state
		player.refresh()
		await settle(capture)
		var base_bar: Vector2 = capture.slots[4].layer.quad_size
		player._activate(player.DANMAKU_OPEN)
		for opened in [false, true]:
			if opened:
				player.choices.opened = "danmaku_ring_position"
				player.refresh()
			await settle(capture)
			var layers := used(capture).filter(func(slot): return not slot.empty)
			print("classic danmaku options=", opened, " bar ", base_bar, " -> ", capture.slots[4].layer.quad_size, " ", pixels(layers), " pixels")
			check(base_bar.is_equal_approx(capture.slots[4].layer.quad_size), "classic danmaku keeps bar density")
			check(layers.size() == (3 if opened else 2), "classic danmaku layers")
			for slot in layers:
				if slot.index != 4: check(slot.raw.size.x / slot.layer.quad_size.x >= Capture.DENSITY * scale * 0.95, "classic danmaku panel density")
		player._reset_navigation()
		player.state_provider = Fixture.video_state
		player.refresh()
		await settle(capture)
		var restored_bar: Vector2 = capture.slots[4].layer.quad_size
		print("classic bar normal / wide / normal ", normal_bar, " -> ", base_bar, " -> ", restored_bar)
		check(restored_bar.is_equal_approx(normal_bar), "Normal movie regains the original pixel density after a wider bar")
		player.dismiss()
		player.ui_prefs.layout = "modern"
		photo.visible = true
		photo.scale = Vector3.ONE * photo.ui_prefs.size_factor(false)
		photo._layout_eye = photo.to_local(camera.global_position)
		photo.refresh()
		await measure(capture, "photo", scale, 4)
		photo._activate(photo.Transport.MORE)
		await measure(capture, "photo more", scale, 4)
		photo._activate(photo.Transport.EDIT)
		await measure(capture, "photo editor", scale, 0)
		photo.navigate_back()
		await measure(capture, "photo again", scale, 4)
		photo._activate(photo.PHOTO_LAYOUT)
		await measure(capture, "photo layout", scale, 4)
		for action in [photo.MODE, photo.PHOTO_GALLERY, photo.PHOTO_DEPTH]:
			photo._reset_navigation()
			photo.refresh()
			photo._activate(action)
			# The vertical depth rail and bar form a single tall plane in the main slot.
			await measure(capture, "photo action %d" % action, scale, 0 if action == photo.PHOTO_DEPTH else 4)
		photo.state_provider = Fixture.magazine_state
		for layout in ["classic", "modern"]:
			photo.ui_prefs.layout = layout
			photo.scale = Vector3.ONE * photo.ui_prefs.size_factor(false)
			photo._reset_navigation()
			photo.refresh()
			photo._activate(photo.MODE)
			# Classic captures the complete photo menu in the main slot. Modern
			# marks photo_options separately and keeps the bar in slot 4.
			await measure(capture, layout + " magazine SBS", scale, 4 if layout == "modern" else 0)
			var tile: Dictionary = photo._buttons.filter(func(b): return b.target == photo.MODE_STEREO + 1)[0]
			check(capture.slots[0].nodes.has(tile.node), layout + " SBS choice in main slot")
		library.ui_prefs.layout = "classic"
		check(not library.wants_wide_layer() and capture.layer_reservation() == Capture.SLOT_METRES.size() + 1, "Back in the classic layout the wide layer, still attached, stays counted")
		viewport.free()
		await frames()
	for failure in failures: push_error(failure)
	print("Second UI slots: %d checks, %d failures" % [checks, failures.size()])
	quit(int(not failures.is_empty()))
