extends SceneTree
## Review all four tabs, including the actual TV thumbnail imports, plus a rolled surface.
const Menu := preload("res://scripts/scenery_menu.gd")
const Library := preload("res://scripts/background_library.gd")
const Style := preload("res://scripts/screen_style.gd")
const I18n := preload("res://scripts/i18n.gd")
const PHOTO := preload("res://backgrounds/previews/belfast.jpg")
const OUTPUT := "res://../../build/output/screen-styles/"
var view := SubViewport.new()
var menu := Menu.new()
var scene := "dark"
var style := Style.new()
var config := ConfigFile.new()
var output := ProjectSettings.globalize_path(OUTPUT)

func _initialize() -> void: run.call_deferred()

func save(id: String) -> void:
	if menu.visible and menu.view == "mood":
		var notice := menu.styles.notice(menu)
		if not notice.is_empty() and not menu._labels.any(func(label): return label.text == notice):
			push_error("Truncated screen style notice: " + id)
			quit(1)
			return
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	assert(image and not image.is_empty())
	image.save_png(output.path_join(id+".png"))

func _reflection_pages() -> void:
	var prefs := preload("res://scripts/modern_ui/preferences.gd").new()
	var state := {}
	menu.state_provider = func(_mode): return state
	var attic := preload("res://environments/magic_cottage/vistas/conditions.gd").options(null,"starship")
	var fixtures := {
		"cinema":{"cinema_free_screen":false,"cinema_seats":true},
		"private_beach":{"cinema_free_screen":false,"cinema_ready":true},
		"magic_cottage":{"attic_style":"starship","attic_world":attic,"attic_wand":Menu.Wand.DEFAULT_STYLE,
			"attic_lift":0,"seat_forward":0,"cottage_screen":{"play_dim":.5}},
		"dark":{"scene_import":{"active":"room","rows":[{"id":"room","title":"Studio"}],"own_sky":false,"baked":true}}
	}
	for layout in ["classic","modern"]:
		prefs.layout = layout
		prefs.apply_theme(ConfigFile.new())
		for locale in ["zh","zh_Hant","ja","en"]:
			I18n.use(locale)
			for id in fixtures:
				state.clear()
				state.merge({"selected":id,"choice":id})
				state.merge(fixtures[id])
				menu.view = "adjust"
				menu.refresh()
				if not menu._labels.any(func(label): return label.text == I18n.t("Reflected screen light")):
					push_error("Missing or truncated reflection label in %s %s" % [id,locale])
				await save("reflection-%s-%s-%s" % [layout,id,locale])

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	view.size = Vector2i(1100,840)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.70
	camera.position.y = -.09
	camera.position.z = 1.75
	view.add_child(camera)
	var library := Library.new()
	library.directory = output.path_join("render-library")
	view.add_child(library)
	menu.library = library
	menu.state_provider = func(_mode):
		return {"selected":scene,"choice":scene,"status":"","busy":false,"mood_light":{"on":true,
			"ambient_range":75.0,"ambient_brightness":85.0,"ambient_soft_edge":false,
			"video":style.video,"web":style.web,"pc":style.pc,"lights":style.lights}}
	menu.command.connect(func(op, data):
		if op == "screen_style": style.change(config,data.scope,data.key,data.value))
	view.add_child(menu)
	menu.open("global")
	menu._activate(menu.ENTRY_MOOD)
	I18n.use("zh")
	menu.refresh()
	await save("plain-zh")
	menu._activate(menu.styles.TARGET+2)
	menu._activate(menu.styles.CARD+2)
	await save("pc-zh")
	menu._activate(menu.styles.TARGET)
	for locale in ["zh","en","ja","zh_Hant"]:
		I18n.use(locale)
		var ui := menu.styles
		menu._activate(ui.TAB)
		menu._activate(ui.CARD+2)
		await save("border-"+locale)
		menu._activate(ui.TAB+1)
		menu._activate(ui.CARD+4)
		await save("tv-"+locale)
		menu._activate(ui.TAB+2)
		menu._activate(ui.TARGET+2)
		menu._activate(ui.CARD)
		await save("pc-light-off-"+locale)
		menu._activate(ui.CARD+3)
		await save("pc-light-"+locale)
		menu._activate(ui.TARGET)
		menu._activate(ui.CARD+1)
		menu._choice_changed("style_light_mode","breathing")
		menu._choice_changed("style_glow_wrap",90.)
		await save("light-"+locale)
		menu._activate(ui.CARD+2)
		menu._choice_changed("style_extension_wrap",150.)
		await save("extension-"+locale)
		menu._activate(ui.CARD+3)
		await save("radial-"+locale)
		menu._activate(ui.CARD+1)
		menu._activate(ui.TAB+3)
		menu._activate(ui.TARGET+1)
		menu._choice_changed("style_back","board")
		await save("background-"+locale)
		menu._activate(ui.TARGET)
		scene = "christmas_cabin"
		menu._activate(ui.TAB+1)
		await save("cabin-tv-"+locale)
		scene = "cinema"
		menu._activate(ui.TAB+2)
		await save("cinema-light-"+locale)
		menu._activate(ui.TAB)
		menu._activate(ui.TARGET+1)
		await save("cinema-web-"+locale)
		scene = "dark"
		menu._activate(ui.TARGET)
	await _reflection_pages()
	menu.hide()
	camera.position.y = 0
	var panel := MeshInstance3D.new()
	var matte := StandardMaterial3D.new()
	matte.albedo_texture = PHOTO
	matte.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	panel.material_override = matte
	var screen := QuadMesh.new()
	screen.size = Vector2(1.6,.9)
	panel.mesh = screen
	view.add_child(panel)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = 47
	for id in ["wood", "modern", "neon", "line"]:
		style.video.frame = id
		style.video.back = "shade"
		style.video.stand = "feet"
		Style._surround(panel,style.video,screen.size,{})
		panel.transform = Transform3D(Basis.from_euler(Vector3(-.18,-.32,.16)),Vector3(-.16 if id == "wood" else -.03,.03,-.88))
		await save("example-"+id)
	panel.hide()
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and not await _movie(args[0]):
		printerr("Could not display moving video")
		quit(1)
		return
	print("Screen style renders complete")
	quit()

## Optional: pass a local video after -- to exercise a decoded frame in the actual player.
func _movie(file: String) -> bool:
	var player := preload("res://scripts/environments/cinema_desktop_video.gd").new()
	view.add_child(player)
	var uri := preload("res://scripts/environments/cinema_desktop_files.gd").video_uri(file)
	if not player.open_local(uri, "Style test"): return false
	var deadline := Time.get_ticks_msec()+10000
	while Time.get_ticks_msec()<deadline and player.media.state!="playing": await process_frame
	if player.media.state!="playing" or not player.panel.visible: return false
	var start := player.control.display_position_ms()
	for frame in ["plain","round","feather","wood","neon"]:
		style.video.frame = frame
		style.video.back = "off"
		style.video.radius = 12.0
		style.video.feather = 200.0
		player.set_screen_rotation(-13.0)
		player.set_screen_scale(1.0)
		player.set_flat_world_pose(Transform3D(Basis(Vector3.UP,.12),Vector3(-.12,0,-1.45)))
		style.sync_video(player,true,false)
		await save("movie-"+frame)
	while player.control.display_position_ms() < start+250 and Time.get_ticks_msec()<deadline: await process_frame
	var elapsed := player.control.display_position_ms()-start
	player.close_video()
	print("Desktop video advanced %d ms" % elapsed)
	return elapsed >= 250 and not player.panel.visible
