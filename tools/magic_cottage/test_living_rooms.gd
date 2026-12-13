extends SceneTree
## Exercises the workshop itself, including seat offsets and transition to film.
## With desktop rendering also capture the adjustment page in all four languages.
const Workshop = preload("res://environments/magic_cottage/workshop.gd")
const Conditions = preload("res://environments/magic_cottage/vistas/conditions.gd")
const Menu = preload("res://scripts/scenery_menu.gd")
const Library = preload("res://scripts/background_library.gd")
const I18n = preload("res://scripts/i18n.gd")
const Hand := "left_hand"
const Other := "right_hand"
var cfg := ConfigFile.new()
var w := Workshop.new()
var checks := 0
var errors := 0
var out := ProjectSettings.globalize_path("res://../../build/attic-living-20261213").simplify_path()

func _initialize() -> void:
	run.call_deferred()

func verify(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error(w.style+" "+label)
		errors += 1

func run() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	w.archive.directory = out.path_join("test-living-"+str(Time.get_ticks_usec()))
	w.scene_settings = cfg
	w.ambient_enabled = true
	root.add_child(w)
	w.align_to(Transform3D(Basis.IDENTITY,w.SEAT))
	verify(Conditions.phase("auto",2.) == Conditions.PHASES.night,"midnight")
	verify(Conditions.phase("auto",7.) == Vector4(.5,.5,0,0),"sunrise")
	verify(Conditions.phase("auto",18.) == Conditions.PHASES.dusk,"dusk")
	for high in [false,true]:
		w.high_quality = high
		for id: String in Workshop.Skins.SKINS:
			w.set_style(id)
			verify(w.vista != null,"environment missing")
			if w.vista == null: continue
			var v := w.vista
			verify(v.exterior.get_shader_parameter("fine") == high,"quality tier")
			verify(v.surfaces.has(w.outdoor_motion),"outdoor batch")
			verify(not v.keepsakes.targets.is_empty(),"tray missing")
			for level in [0.,w.LIFT_MAX]:
				w.set_seat_lift(level,true)
				for key: String in v.keepsakes.targets:
					var grip: Vector3 = w.room.to_global(w.targets[key][0])
					var ray := [w.SEAT,(grip-w.SEAT).normalized()]
					verify(w.target(ray)==key,"ray misses "+key)
					w.aim(Hand,ray,.02)
					verify(w.press(Hand,ray),"tray press "+key)
					verify(not w.press(Other,ray),"tray double ownership "+key)
					w.aim(Hand,ray,.04)
					w.tick(.04,0,null)
					verify(w.release(Hand,ray),"release "+key)
					w.cancel(Hand)
					verify(not w.owners.has(Hand) and v.keepsakes.hand=="","release ownership")
			for choice in ["clear","mist","storm"]:
				verify(Conditions.save(cfg,id,"attic_weather",choice),"save weather")
				w.refresh_environment()
				w.tick(2.,0,null)
				verify(v.drift.visible == (choice=="storm"),"weather visibility "+choice)
				verify(is_equal_approx(w.outdoor_motion.get_shader_parameter("weather"),v.weather),"rain "+choice)
			Conditions.save(cfg,id,"attic_time","night")
			Conditions.save(cfg,id,"attic_volume",45)
			w.refresh_environment()
			w.tick(4.,0,null)
			verify(v.phase.w==1. and is_equal_approx(v.audio.volume,.45),"time and volume")
			verify(Conditions.options(cfg,id).time=="night","persisted night")
			v.next_visit = 0.
			w.tick(.08,0,null)
			verify(v.encounter.visible and v.seconds>0.,"event not visible")
			var key: String = v.keepsakes.targets.keys()[0]
			var at := [w.SEAT,(w.room.to_global(w.targets[key][0])-w.SEAT).normalized()]
			verify(w.press(Hand,at),"press before film")
			w.set_film(true)
			verify(v.keepsakes.hand=="" and not w.owners.has(Hand),"film release")
			verify(not v.keepsakes.visible and not v.encounter.visible and not v.drift.visible,"film quiet")
			verify(not w.targets.has(key) and w.target(at)!=key,"film hit")
			verify(not v.audio._enabled and v.audio._master==0.,"film audio")
			w.tick(400.,0,null)
			verify(not v.encounter.visible and v.seconds<0.,"film can never start encounter")
			w.set_film(false)
			verify(w.target(at)==key and v.drift.visible,"film exit")
			w.tick(.5,0,null)
			verify(v.audio._enabled,"room audio restored")
			w.present(false)
			verify(not v.audio._enabled,"quiet on hide")
			w.present(true)
			cfg.clear()
			await process_frame
		w.set_style("")
		verify(w.vista==null and not w.has_relief,"attic unchanged")
	w.queue_free()
	await process_frame
	if DisplayServer.get_name()!="headless": await preview_menu()
	print("LIVING ROOMS ",checks," checks, ",errors," failures")
	quit(int(errors>0))

func preview_menu() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1500,1500)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var eye := Camera3D.new()
	view.add_child(eye)
	var library := Library.new()
	library.directory = out.path_join("ui-library")
	view.add_child(library)
	var menu := Menu.new()
	menu.library = library
	menu.state_provider = func(_mode):
		return {"selected":"magic_cottage","choice":"magic_cottage","status":"","busy":false,
			"attic_style":"starship","attic_lift":0,"attic_lift_max":60,"attic_wand":Workshop.Wand.DEFAULT_STYLE,
			"cottage_screen":{"play_dim":.25},"attic_world":Conditions.options(cfg,"starship")}
	view.add_child(menu)
	menu.open("global")
	menu.view = "adjust"
	for lang in ["zh","en","ja","zh_Hant"]:
		I18n.use(lang)
		menu.refresh()
		await create_timer(.13).timeout
		await RenderingServer.frame_post_draw
		for field in ["attic_time","attic_weather","attic_volume","cottage_play_dim"]:
			var found := false
			for item in menu.choices.targets.values():
				if item.get("key","")==field: found = true
			checks += 1
			if not found:
				push_error("Missing control "+field)
				errors += 1
		var start := eye.unproject_position(menu.to_global(Vector3(-.8,menu._top+.06,0)))
		var end := eye.unproject_position(menu.to_global(Vector3(.8,menu._bottom-.09,0)))
		var rect := Rect2i(Vector2i(start),Vector2i(end-start)).intersection(Rect2i(Vector2i.ZERO,view.size))
		view.get_texture().get_image().get_region(rect).save_png(out.path_join("menu-"+lang+".png"))
	view.queue_free()
	await process_frame
