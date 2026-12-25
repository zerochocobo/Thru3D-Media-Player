extends SceneTree
## Adding the viewer's own scenes, panoramas, things to place, music and pictures. Each must be picked in the
## headset: a window of Windows opens on the desk, where the viewer only sees that nothing happened.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Files := preload("res://pcvr/files.gd")
var checks := 0
var failures := 0
var app: Node
var menu: Node
var folder := ""

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_PICK "+label)

func _initialize() -> void: run.call_deferred()

func until(rule: Callable,limit := 10000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func windows() -> int: return app.find_children("*","FileDialog",true,false).size()

## The picker is open in front of the viewer, with these places to pick from.
func opened(label: String,places: Array) -> bool:
	check(windows()==0,label+": no window on the desk")
	check(menu.visible and menu.is_visible_in_tree(),label+": picker shown")
	check(menu._picker_sections()==places,label+": places "+str(menu._picker_sections()))
	return menu.visible

## Goes into the folder of fixtures and picks one file by its name.
func pick(name: String,label: String) -> void:
	menu._local_stack.assign([{"id":folder,"title":"fixtures"}])
	menu._local_entries = []
	menu._load_section()
	menu.refresh()
	var found := func(): return menu.rows.any(func(row): return row.get("title","")==name)
	check(await until(found),label+": lists "+name)
	for row in menu.rows:
		if row.get("title","")==name:
			check(bool(row.get("enabled",true)),label+": can be picked")
			menu._choose(row)
			return

func model(path: String) -> void:
	var source := Node3D.new()
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	source.add_child(box)
	box.owner = source
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	check(document.append_from_scene(source,state)==OK and document.write_to_filesystem(state,path)==OK,"Fixture model")
	source.free()

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-pick-test.cfg"
	root.add_child(app)
	current_scene = app
	menu = app.recent_menu
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	folder = samples.get_base_dir().path_join("pick-%d"%OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	model(folder.path_join("My room.glb"))
	var wide := Image.create(1024,512,false,Image.FORMAT_RGB8)
	wide.fill(Color.CORAL)
	wide.save_png(folder.path_join("My view.png"))
	DirAccess.copy_absolute(samples.path_join("synthetic-audio-only.wav"),folder.path_join("My song.wav"))
	var S: Dictionary = menu.Section
	var near := [S.LOCAL,S.SMB,S.DLNA,S.CLOUD]
	var anywhere := near

	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		app.scenery.open()
		check(app.scenery_menu.visible,layout+" scenes open")
		app.scenery_menu.command.emit("scene_add",null)
		if opened(layout+" scene",anywhere):
			menu.dismiss()
			await process_frame
			check(app.scenery_menu.visible and not app.scenery._picker,layout+" back to the scenes when cancelled")
		app.scenery_menu.command.emit("add",null)
		if opened(layout+" panorama",near):
			menu.dismiss()
			await process_frame
			check(app.scenery_menu.visible and not app.scenery._picker,layout+" back from the panoramas")
		if app.scenery_menu.visible: app.scenery_menu.dismiss()
		await process_frame

	app.scenery.open()
	var before: int = app.scene_import.library.entries.size()
	app.scenery_menu.command.emit("scene_add",null)
	if opened("Scene",anywhere):
		await pick("My room.glb","Scene")
		check(app.scenery_menu.visible and not app.scenery._picker,"Scene: back to the scenes")
		check(await until(func(): return app.scene_import.library.entries.size()>before and not app.scene_import.library.busy),
			"Scene added. "+str(app.scene_import.library.error))
	var pictures: int = app.scenery.library.assets.size()+app.scenery.library.reviews.size()
	app.scenery_menu.command.emit("add",null)
	if opened("Panorama",near):
		await pick("My view.png","Panorama")
		check(menu.audio_selection.size()==1,"Panorama ticked")
		menu._activate(menu.BACKGROUND_PICKER_DONE)
		check(await until(func(): return not app.scenery._manager_import),"Panorama: import ended")
		check(app.scenery.library.assets.size()+app.scenery.library.reviews.size()>pictures,"Panorama added. "+str(app.scenery._error))
	if app.scenery_menu.visible: app.scenery_menu.dismiss()
	await process_frame
	if is_instance_valid(app.scene_decor):
		app.scenery.open()
		var things: int = app.scene_decor.library.items.size()
		app.scenery._begin_prop_import("model")
		if opened("Thing",anywhere):
			await pick("My room.glb","Thing")
			check(await until(func(): return app.scene_decor.library.items.size()>things),"Thing added. "+str(app.scene_decor.library.error))
		app.scenery._begin_prop_import("picture")
		if opened("Picture to place",near): menu.dismiss()
		await process_frame
		if app.scenery_menu.visible: app.scenery_menu.dismiss()
	var songs: int = app.background_audio.library.imports.size()
	app._begin_audio_import("")
	if opened("Music",anywhere):
		await pick("My song.wav","Music")
		check(menu.audio_selection.size()==1,"Song ticked")
		menu._activate(menu.AUDIO_IMPORT_DONE)
		check(await until(func(): return app.background_audio.library.imports.size()>songs),"Song added")
	app._begin_pip_image(null)
	if opened("Picture in a small window",near): menu.dismiss()
	await process_frame
	check(windows()==0,"No window on the desk at the end")
	print("PCVR_TEST checks=%d failed=%s" % [checks,failures>0])
	app.queue_free()
	for i in 5: await process_frame
	quit(1 if failures else 0)
