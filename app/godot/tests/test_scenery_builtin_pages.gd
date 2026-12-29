extends "res://tests/render_scenery_menu.gd"
## Run headless for the navigation checks, or with a renderer for seat-view PNGs as well.

class FilteredLibrary extends "res://scripts/background_library.gd":
	var allowed_override: Array = []
	func allowed(mode: String,id: String) -> bool:
		return super.allowed(mode,id) and (allowed_override.is_empty() or id in allowed_override)

var menu := Menu.new()
var library := FilteredLibrary.new()
var viewport := SubViewport.new()
var camera := Camera3D.new()
var active := {"global":"aegean_terrace","model":"wireframe"}
var events: Array = []
var seen: Array = []
var failures: Array = []
var checks := 0
var output := ProjectSettings.globalize_path("res://../../build/output/scenery-builtin-pages")

func check(value: bool,message: String) -> void:
	checks += 1
	if not value:
		failures.append(message)
		printerr(message)

func button(target: int) -> Dictionary:
	for item: Dictionary in menu._buttons:
		if item.target == target: return item
	return {}

func visible_ids(builtins: bool) -> Array:
	var result := []
	for item: Dictionary in menu._buttons:
		var index := int(item.target)-menu.CARD
		if index >= 0 and index < menu._cards.size() and menu._in_builtin_row(item.rect.get_center().y)==builtins:
			result.append(menu._cards[index].id)
	return result

func tap(target: int) -> void:
	var item := button(target)
	check(not item.is_empty(),"Target is available: %d" % target)
	if item.is_empty(): return
	var point: Vector3 = menu.to_global(Vector3(item.rect.get_center().x,item.rect.get_center().y,.6))
	var direction := -menu.global_basis.z
	check(menu.ray_hit(point,direction).get("target",-1)==target,"Ray reaches target %d" % target)
	menu.press_pointer("left_hand",point,direction,true)
	menu.release_pointer("left_hand",point,direction,true)

func shot(filename: String) -> void:
	if DisplayServer.get_name()=="headless": return
	await process_frame
	await RenderingServer.frame_post_draw
	save_frame(viewport,camera,menu,output.path_join(filename+".png"))

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	I18n.use("zh")
	viewport.size=Vector2i(1500,1500)
	viewport.own_world_3d=true
	viewport.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(camera)
	camera.current=true
	library.directory=output.path_join("library")
	viewport.add_child(library)
	menu.library=library
	menu.state_provider=func(mode): return {"selected":active.get(mode,""),"choice":active.get(mode,""),"status":"","busy":false,"import_progress":{}}
	menu.command.connect(func(op,value):
		if op=="builtins_seen": seen.append_array(value)
		if op=="select": events.append(value.id))
	viewport.add_child(menu)
	menu.open("global")
	var rooms := ["aegean_terrace","galaxy_concert","magic_cottage","cinema"]
	check(visible_ids(true)==rooms,"The first row includes the concert alongside the terrace")
	check(not button(menu.BUILTIN_PREVIOUS).enabled,"Previous is disabled on the first page")
	var first: Rect2=button(menu.CARD).rect
	var top: float=menu._top
	await shot("global-1")
	tap(menu.BUILTIN_NEXT)
	check(visible_ids(true)==["christmas_cabin","private_beach","belfast","morning"],"The cabin, the beach and panoramas occupy page two")
	await shot("global-2")
	tap(menu.BUILTIN_NEXT)
	check(visible_ids(true)==["night","dark","passthrough"] and not button(menu.BUILTIN_NEXT).enabled,"The two plain backgrounds remain on the last page")
	check(button(menu.CARD+8).rect==first and menu._top==top,"The last page keeps the same first slot and panel height")
	check(events.is_empty(),"Paging leaves the current scene alone")
	await shot("global-3")
	tap(menu.CARD+10)
	check(events==["passthrough"],"A ray selects the actual card on the last page")
	active.global="dark"; menu.open("global")
	check(menu.builtin_page==2 and visible_ids(true).has("dark"),"Reopening reveals the current built-in")
	menu.open("global", ["aegean_terrace", "passthrough"])
	await process_frame
	await process_frame
	check(menu.builtin_page == 0 and seen == ["aegean_terrace"], "Only the displayed new card is acknowledged")
	await shot("global-new")
	tap(menu.BUILTIN_NEXT)
	await process_frame
	check(seen == ["aegean_terrace"], "Passing an old page does not mark unseen cards")
	tap(menu.BUILTIN_NEXT)
	await process_frame
	await process_frame
	check(seen == ["aegean_terrace","passthrough"], "Another page acknowledges its own new scene")
	menu.open("image", ["aegean_terrace"])
	check(menu.mode=="global" and visible_ids(true)==rooms,"An old image entry opens all shared rooms")
	menu.open("model")
	check(visible_ids(true)==["wireframe","belfast","morning","night"],"The model viewer retains its own first card")
	library.allowed_override=["night"]; active.global="night"; menu.open("global")
	check(visible_ids(true)==["night"] and button(menu.BUILTIN_NEXT).is_empty() and button(menu.CARD).rect==first,"One available background needs no pager or larger card")
	library.allowed_override=[]
	for i in 5: library.assets["personal%d"%i]={"title":"Personal %d"%i,"created":i}
	active.global="personal0"; menu.open("global")
	check(menu.page==1 and visible_ids(false).has("personal0") and menu.builtin_page==0,"A personal scene opens on its own page")
	tap(menu.BUILTIN_NEXT)
	check(menu.page==1 and visible_ids(false).has("personal0"),"Turning built-ins keeps the personal page")
	tap(menu.PREVIOUS)
	check(menu.builtin_page==1 and menu.page==0,"Turning personal scenes keeps the built-in page")
	library.collection.favorites=["builtin:aegean_terrace"]
	library.collection.filters={"global":"favorites"}; menu.refresh()
	check(not visible_ids(true).has("aegean_terrace") and visible_ids(false)==["aegean_terrace"],"An off-page built-in remains in personal favourites")
	var index: int=menu._cards.find_custom(func(item): return item.id=="belfast")
	var target: int=menu.CARD+index
	var rect: Rect2=button(target).rect
	var origin: Vector3=menu.to_global(Vector3(rect.get_center().x,rect.get_center().y,.6))
	menu.press_pointer("left_hand",origin,-menu.global_basis.z,true)
	menu.update_pointer("left_hand",origin+Vector3.UP*.19,-menu.global_basis.z,true)
	menu.release_pointer("left_hand",origin+Vector3.UP*.19,-menu.global_basis.z,true)
	check(menu.builtin_page==2 and events==["passthrough"],"Dragging the upper row turns that row without choosing a card")
	active.global="aegean_terrace"; library.collection.filters={}; menu.open("global")
	menu.update_pointer("left_hand",menu.to_global(Vector3(first.get_center().x,first.get_center().y,.6)),-menu.global_basis.z,true)
	menu.stick_scroll(-1, .4)
	check(menu.builtin_page==1 and menu.page==0,"The stick turns the pointed-at built-in row")
	I18n.use("en"); menu.refresh()
	await shot("global-en")
	viewport.free()
	print("SCENE_BUILTIN_PAGES checks=%d failures=%d" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)
