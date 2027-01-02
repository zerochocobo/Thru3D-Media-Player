extends SceneTree
## Frosted glass: who gets it, that every ink reads before the darkest and the brightest scene, and that the
## picture behind it is taken when a menu opens or comes to rest, never per frame and never of the real room.
const Colors := preload("res://scripts/ui_theme.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Composition := preload("res://scripts/menu_composition.gd")
const Glass := preload("res://scripts/menu_glass.gd")
class Shown extends RefCounted:
	var applied_passthrough := false
	var keep_scenery := false
	var scenery: Sky
	func set_menu_layers(_on: bool) -> void: pass
var checks := 0
var failures := 0
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures += 1; print("FAIL ", name)
func _initialize() -> void: run.call_deferred()

func choices() -> void:
	var prefs := Prefs.new(); prefs.layout = "modern"
	var config := ConfigFile.new()
	prefs.apply_theme(config)
	check(Colors.current == "pearl" and not Colors.glass and Colors.material == Colors.SOLID, "Nobody chose: solid Pearl")
	check(config.get_sections().is_empty(), "and nothing is written for them")
	# A colour chosen in an earlier version stays as it was.
	for id in ["default", "pearl", "ocean", "custom"]:
		config.clear(); config.set_value("ui", Colors.KEY, id)
		prefs.apply_theme(config)
		check(Colors.current == id and not Colors.glass and Colors.material == Colors.SOLID, "An earlier choice stays solid: " + id)
	# The two rows are independent.
	Colors.save_material(config, "glass")
	check(Colors.current == "custom" and Colors.glass and config.get_value("ui", Colors.MATERIAL_KEY) == "glass", "The material changes alone")
	Colors.save_choice(config, "jade")
	check(Colors.current == "jade" and Colors.glass, "The colour changes alone")
	prefs.layout = "classic"; prefs.apply_theme(config)
	check(Colors.current == "jade" and not Colors.glass and Colors.material.is_empty(), "The classic layout keeps its solid panels")
	prefs.layout = "modern"; prefs.apply_theme(config)
	check(Colors.glass, "and the modern one its glass")
	# Picking a colour never brings glass along, and glass needs no colour picked first.
	config.clear(); prefs.apply_theme(config); Colors.save_choice(config, "smoke")
	check(Colors.current == "smoke" and not Colors.glass and not config.has_section_key("ui", Colors.MATERIAL_KEY), "The first colour is solid")
	prefs.apply_theme(config)
	check(Colors.current == "smoke" and not Colors.glass, "also after a restart")
	config.clear(); prefs.apply_theme(config); Colors.save_material(config, "glass")
	check(Colors.current == "pearl" and Colors.glass and not config.has_section_key("ui", Colors.KEY), "The usual colour as glass")
	prefs.apply_theme(config)
	check(Colors.current == "pearl" and Colors.glass, "stays so")
	for junk in [7, null, [], "velvet"]:
		config.clear(); config.set_value("ui", Colors.KEY, "sand"); config.set_value("ui", Colors.MATERIAL_KEY, junk)
		prefs.apply_theme(config)
		check(Colors.current == "sand" and not Colors.glass, "A damaged material is solid: " + str(junk))

func inks() -> void:
	for id in ["default", "pearl", "sand", "jade", "ocean", "dusk", "smoke", "mist", "dark", "light"]:
		if id in ["dark", "light"]:
			Colors.set_custom({"background": "310d0d" if id == "dark" else "e8dcd0", "accent": "d9b4d7" if id == "dark" else "9a4f7c", "text": "auto"}); Colors.use("custom", false)
		else: Colors.use(id, false)
		var panel := Colors.color("panel"); var hue := Colors.color("accent").s
		Colors.use(Colors.current, true)
		check(Colors.color("panel") == panel, id + ": glass keeps the chosen colour")
		# Clearly more than the solid colour needs (2027-01-02), as far as black or white reaches on this panel.
		for face in ["panel", "tile"]:
			var least := {}
			for role in ["text", "muted", "accent", "danger", "warning"]:
				least[role] = INF
				for room in [0.0, 1.0]: least[role] = minf(least[role], Colors._contrast(Colors.color(role), Color(Colors.glass_face(Colors.color(face), room), 1.0)))
			var at := 0 if face == "panel" else 1
			var end := INF
			for room in [0.0, 1.0]: end = minf(end, Colors._contrast(Color.BLACK if Colors.light() else Color.WHITE, Color(Colors.glass_face(Colors.color(face), room), 1.0)))
			for role in ["text", "muted", "accent", "danger", "warning"]:
				var wanted: float = {"text": Colors.GLASS_TEXT, "muted": Colors.GLASS_QUIET, "accent": Colors.GLASS_ACCENT}.get(role, Colors.GLASS_MARK)[at]
				check(least[role] >= minf(wanted, end if role == "text" else least.text * Colors.GLASS_BELOW) - 0.06, "%s: %s on %s before the worst scene %.2f" % [id, role, face, least[role]])
			check(least.text >= 4.5 and least.muted >= 3.5, "%s: words on %s %.2f %.2f" % [id, face, least.text, least.muted])
		for face in ["selected", "hover"]:
			for room in [0.0, 1.0]:
				var ratio := Colors._contrast(Colors.color("text"), Color(Colors.glass_face(Colors.color(face), room), 1.0))
				check(ratio >= 3.15, "%s: text on %s %.2f" % [id, face, ratio])
			check(Colors._apart(Colors.color(face), panel) < Colors.glass_reach(), id + ": also glass: " + face)
		# Quiet words stay quieter than the others, and the accent keeps its hue.
		check(Colors._apart(Colors.color("text"), Colors.color("muted")) > 0.07, id + ": muted is not text %.2f" % Colors._apart(Colors.color("text"), Colors.color("muted")))
		check(Colors.color("accent").s > minf(0.2, hue * 0.9), id + ": the accent is a colour %.2f" % Colors.color("accent").s)
		# The main action stays one solid fill.
		check(Colors._apart(Colors.color("accent"), panel) >= Colors.glass_reach() + 0.06, id + ": the accent is never glass")
		check(Colors._contrast(Colors.color("primary_ink"), Colors.color("accent")) >= 4.4, id + ": words on the accent")
	Colors.set_custom({})

func rows() -> void:
	var library := Library.new(); library.settings_provider = func(): return {Colors.KEY: Colors.current}
	root.add_child(library); library.toggle(); library.section = Library.Section.SETTINGS; library.tab = Library.DISPLAY_TAB
	for layout in ["modern", "classic"]:
		library.ui_prefs.layout = layout; library.ui_prefs.apply_theme(ConfigFile.new()); library.refresh()
		var at: int = library.rows.find_custom(func(row): return row.get("key") == Colors.MATERIAL_KEY)
		check((at >= 0) == (layout == "modern"), "The material row: " + layout)
		if at >= 0: check(library.rows[at - 1].get("key") == Colors.KEY, "right under the colour")
	library.free()

func picture() -> void:
	var view := SubViewport.new(); view.size = Vector2i(64, 64); view.world_3d = World3D.new(); root.add_child(view)
	var origin := Node3D.new(); view.add_child(origin)
	var camera := Camera3D.new(); origin.add_child(camera)
	var library := Library.new(); origin.add_child(library); library.ui_prefs.layout = "modern"
	library.position = Vector3(0, 0, -1.6)
	var shown := Shown.new()
	var composition := Composition.new(); composition.eye_buffer_only = true; root.add_child(composition)
	composition.configure(origin, camera, shown, [library], false)
	var glass: Node = composition.glass
	check(glass != null, "Menus in the eye buffer get glass too")
	glass.set_process(false)
	library.ui_prefs.apply_theme(ConfigFile.new()); Colors.save_material(ConfigFile.new(), "glass")
	var run_for := func(ms: int) -> void:
		var until := Time.get_ticks_msec() + ms
		while Time.get_ticks_msec() < until: glass._process(0.0); await process_frame
	await run_for.call(50)
	check(glass.taken == 0, "No menu, no picture")
	library.toggle(); library.set_process(false)
	await run_for.call(300)
	check(glass.taken == 1 and is_equal_approx(glass._state.x, Colors.GLASS_SHARE), "One when it opens: %d" % glass.taken)
	check(glass._camera.near > 1.6 and glass._camera.near < 1.8, "of what is behind the menu, not of it: %.2f" % glass._camera.near)
	await run_for.call(Glass.AGAIN_MS)
	check(glass.taken == 2, "a second once the scene has its light: %d" % glass.taken)
	await run_for.call(700)
	check(glass.taken == 2, "and no more while nothing moves: %d" % glass.taken)
	for step in 12:
		library.position.x += 0.02; glass._process(0.0); await process_frame
	check(glass.taken == 2, "None while it is being moved: %d" % glass.taken)
	await run_for.call(400)
	check(glass.taken == 3, "one when it is put down: %d" % glass.taken)
	camera.position.x = 0.1; await run_for.call(300)
	check(glass.taken == 3, "A head that sways needs none")
	camera.position.x = 0.9; await run_for.call(300)
	check(glass.taken == 4, "a step aside does: %d" % glass.taken)
	shown.applied_passthrough = true; await run_for.call(300)
	check(glass.taken == 4 and glass._state.x == 0.0 and is_equal_approx(glass._state.y, 1.0 - Colors.GLASS_COVER), "Never of the real room: it shows through a little")
	shown.keep_scenery = true; await run_for.call(200)
	check(glass.taken == 5 and glass._state.y == 0.0, "The scene around a passthrough window is a scene: %d" % glass.taken)
	Colors.use("pearl", false); await run_for.call(100)
	check(glass._state == Vector4.ZERO and glass.taken == 5, "Solid panels cost nothing")
	Colors.use("pearl", true); library.visible = false; await run_for.call(100)
	check(glass.taken == 5, "and a closed menu neither")
	composition.free(); view.free()

func run() -> void:
	choices(); inks(); rows()
	await picture()
	Colors.material = ""; Colors.use("default", false)
	print("Menu glass: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)
