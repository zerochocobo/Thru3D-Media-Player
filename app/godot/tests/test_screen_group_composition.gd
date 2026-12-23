extends SceneTree
## Exercise the tilted settings surface above the transport with the real five-slot allocator.
const Player := preload("res://scripts/modern_ui/player.gd")
const Capture := preload("res://scripts/menu_composition.gd")
const DiscBar := preload("res://scripts/disc_menu_bar.gd")
const I18n := preload("res://scripts/i18n.gd")

var menu: Node3D
var capture: Node
var context := ""
var checks := 0
var failures: Array[String] = []

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(context + " " + message)

func control(target: int) -> Node3D:
	for button in menu._buttons:
		if button.target == target and button.node.is_visible_in_tree(): return button.node
	return null

func verify(tag: String, planes: int = 2) -> void:
	capture.update()
	var live: Array = capture.slots.filter(func(slot): return slot.used and not slot.empty)
	check(live.size() == planes and capture.layer_reservation() == 5, tag + " plane count " + str(capture.snapshot().quads))
	# An active capture can still leave surplus planes in the eye buffer.
	var items: Array[Dictionary] = []
	var peers: Array = capture._visible_peers()
	for panel in [menu] + peers:
		capture._gather(panel, items, capture._root_pose().affine_inverse(), false)
	var missed: Array[String] = []
	for item in items:
		if not item.shown: continue
		if (item.node.layers & capture.eye_camera.cull_mask) != 0 or not live.any(func(slot): return slot.nodes.has(item.node)):
			missed.append(item.node.text if item.node is Label3D else item.node.get_class())
	check(missed.is_empty(), tag + " content left in the eye buffer " + str(missed))
	var tab := control(Player.SETTINGS_CLOSE) # a page has a head in place of the tabs
	check(tab != null, tag + " missing panel head")
	for slot in live:
		var density: float = slot.raw.size.x / slot.layer.quad_size.x
		# Disc controls take the wide bar slot. The transport and list then share the
		# remaining slot shapes and use the floor from render_settings_fold_slot.
		# The low settings panel shares the wide shape with both bars: with the disc's bar up it takes
		# a square slot, still above the display's own density.
		var minimum := Capture.DENSITY * 0.9 if peers.is_empty() else 1000.0 if slot.nodes.has(tab) else 700.0
		check(density >= minimum * capture._scale(), "%s slot %d dropped to %.0f px/m" % [tag, slot.index, density])

func tap(target: int) -> void:
	var header := control(target)
	check(header != null, "Missing group header " + str(target))
	if not header: return
	var origin := header.to_global(Vector3(0, 0, 0.3))
	var direction := -header.global_basis.z
	check(menu.press_pointer("right_hand", origin, direction, true), "Press group header " + str(target))
	menu.release_pointer("right_hand", origin, direction, true)

## The first page carries [main]; every other group is a page whose head leads back.
func group(open: int, main: int, rows: Dictionary) -> void:
	var page := func() -> int: return menu._expanded_screen_group if menu._expanded_screen_group in menu._group_headers else main
	if page.call() not in [main, open]: tap(page.call())
	if open == main and page.call() != main: tap(page.call())
	elif page.call() != open: tap(open)
	check(page.call() == open, "Expected open group " + str(open))
	for id in rows:
		check((control(rows[id]) != null) == (open == id), "Group %d row visibility with %d open" % [id, open])
	verify("group " + str(open))

func ratio_popup(disc: Node3D) -> void:
	for id in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[id]
		if item.kind == "open" and item.key == "video_aspect_preset":
			menu._activate(id)
			break
	check(menu.choices.opened == "video_aspect_preset", "Ratio list opens")
	verify("ratio list", 3)
	var lock := control(Player.VIDEO_ASPECT_LOCK)
	check(lock != null, "Ratio lock remains available next to the list")
	if not lock: return
	menu.update_pointer("right_hand", lock.to_global(Vector3(0, 0, 0.3)), -lock.global_basis.z, true)
	check(menu._tooltip and menu._tooltip.visible, "Ratio lock shows its hint")
	verify("ratio list and hint", 4)
	disc.sync(true)
	verify("transport, settings, disc controls, ratio list and hint", 5)
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
	verify("hint hidden", 4)

func upright_arrows(world: Node3D, camera: Camera3D) -> void:
	var video := preload("res://scripts/mpv_video_display.gd").new()
	world.add_child(video); video.set_process(false); video.view_camera = camera
	video.local_uri = "file:///test.mp4"; video.media.format = {"width": 1920, "height": 1080}
	video.flat_pose = Transform3D(Basis.IDENTITY, Vector3(0, 0, -2))
	video._apply_geometry(); video.panel.visible = true
	video.cinema.configure(video, true, camera.global_transform)
	video.set_screen_rotation(90)
	var arrows := preload("res://scripts/screen_rotation_control.gd").new()
	world.add_child(arrows); capture.register_companion(arrows)
	arrows.sync(video, true)
	verify("upright rotation with corner", 3)
	arrows.sync(video, true, true, arrows.lower_left_corner(video))
	verify("upright rotation with angle", 3)
	capture.unregister_menu(arrows)
	arrows.free(); video.free()

func fixture(language: String, low_end: bool) -> void:
	context = "%s low_end=%s" % [language, low_end]
	I18n.use(language)
	var world := Node3D.new(); root.add_child(world)
	var camera := Camera3D.new(); world.add_child(camera)
	var state := {"has_video": true, "playing": true, "source_uri": "file:///test.mp4", "title": "test.mp4",
		"duration_ms": 120000, "position_ms": 30000, "geometry": 0, "screen_curve_modes_available": true}
	menu = Player.new()
	menu.ui_prefs.layout = "modern" if OS.get_cmdline_user_args().has("modern") else "classic"
	world.add_child(menu); menu.set_process(false)
	menu.state_provider = func(): return state
	menu.position = Vector3(0, -0.45, -1.4)
	menu.transform = Player.LayoutPrefs.resized(menu.transform, menu.panel_centre(), menu.ui_prefs.size_factor(false))
	menu.set_layout_viewer(Transform3D.IDENTITY)
	menu.toggle(); menu._activate(Player.SCREEN_SETTINGS)
	capture = Capture.new(); world.add_child(capture)
	capture.configure(world, camera, null, [menu], low_end, true); capture.set_process(false)
	var flat := {Player.SCREEN_PLACEMENT_GROUP: 450, Player.SCREEN_SHAPE_GROUP: Player.VIDEO_ASPECT_FACTOR,
		Player.SCREEN_ROTATION_GROUP: 452, Player.SCREEN_RECENTER_GROUP: Player.SCREEN_SET_DEFAULT}
	group(Player.SCREEN_PLACEMENT_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	group(Player.SCREEN_ROTATION_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	check(control(Player.GRIP_ROTATION_ON) != null, "Rotation includes the grip switch")
	group(Player.SCREEN_RECENTER_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	group(Player.SCREEN_PLACEMENT_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	state.merge({"screen_cinema": true, "spatial_video": true, "spatial_metadata": {"horizontal_fov_degrees": 70.0}}, true)
	menu.refresh()
	check(control(Player.SCREEN_PRESET) != null and control(Player.SPATIAL_FOV) != null, "Longest upright placement shows presets and spatial FOV")
	verify("upright placement")
	group(Player.SCREEN_ROTATION_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	check(control(Player.ROTATION_PRESET) != null and control(Player.GRIP_ROTATION_ON) == null, "Upright rotation offers explicit angles without wrist tilt")
	upright_arrows(world, camera)
	state.merge({"screen_cinema": false, "spatial_video": false, "screen_scene_locked": true, "cabin_distance_range": Vector3(3., 6.545, .1)}, true)
	menu.refresh()
	check(control(Player.ROTATION_PRESET) != null and control(Player.GRIP_ROTATION_ON) == null, "Cabin offers manual rotation without wrist tilt")
	verify("cabin rotation")
	state.cabin_distance_range = Vector3.ZERO
	menu.refresh()
	check(control(Player.ROTATION_PRESET) == null and control(Player.MIRROR_HORIZONTAL) != null, "Other fixed screens keep flip only")
	state.merge({"screen_scene_locked": false, "disc_menu_session": true}, true)
	menu.refresh()
	group(Player.SCREEN_SHAPE_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	var disc := DiscBar.new(); world.add_child(disc)
	disc.position = Vector3(0, -0.3, -1.1)
	capture.register_companion(disc)
	ratio_popup(disc)
	disc.sync(false)
	group(Player.SCREEN_PLACEMENT_GROUP, Player.SCREEN_PLACEMENT_GROUP, flat)
	check(menu.choices.opened.is_empty(), "Switching groups closes the ratio list")
	menu.dismiss()
	state.merge({"geometry": 1, "stereo": true, "disc_menu_session": false}, true)
	menu.toggle(); menu._activate(Player.SCREEN_SETTINGS)
	var immersive := {Player.VR_VIEW_GROUP: Player.VR_HORIZONTAL,
		Player.VR_ORIENTATION_GROUP: 452}
	group(Player.VR_VIEW_GROUP, Player.VR_VIEW_GROUP, immersive)
	group(Player.VR_RECENTER_GROUP, Player.VR_VIEW_GROUP, immersive)
	var options: Array = menu.choices.targets.values().filter(func(item): return item.get("key") == "recenter_with_head")
	check(options.size() == 2, "Two recenter modes share the screen settings surface")
	group(Player.VR_ORIENTATION_GROUP, Player.VR_VIEW_GROUP, immersive)
	group(Player.VR_VIEW_GROUP, Player.VR_VIEW_GROUP, immersive)
	capture.shutdown("test_complete"); capture.free()
	world.free()

func run() -> void:
	for language in ["zh", "zh_Hant", "en", "ja"]:
		for low_end in [false, true]: fixture(language, low_end)
	for failure in failures: push_error(failure)
	print("Screen group composition: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
