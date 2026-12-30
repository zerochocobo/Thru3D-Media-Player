extends Node
## Coordinates modal ownership and transactional presentation using the existing renderers.
const Catalog := preload("res://scripts/background_library.gd")
const SceneLibrary := preload("res://scripts/scene_import/scene_import_library.gd")
const Background := preload("res://scripts/app_background.gd")
var app: Node
var library := Catalog.new()
var menu: Node3D
var _return: Dictionary = {}
var _return_rig := Transform3D.IDENTITY
var _return_browser := false
var _pending: Dictionary = {}
var _delete: Array = []
var _error := ""
var _picker := false
var _picker_parent: Node
var _picker_pose := Transform3D.IDENTITY
var _picker_compact := false
var _dialog: FileDialog
var _scene_dialog: FileDialog
var _prop_dialog: FileDialog
## What the open file picker is choosing for: "" (a scene or panorama) or "prop" (a thing to put in the scene).
var _picker_purpose := ""
var _migrations := {}
var _epochs := {}
var _targets := {}
var _manager_import := false
var _current_request := {}
var use_native_dialogs := not Engine.has_singleton("QuestPlayer")

## Scenes with a host of their own, loaded on selection and given up when the selection changes on the way.
const STAGED := ["galaxy_concert", "aegean_terrace"]

# The catalogue before the first scene notice. Future additions are discovered
# by ID from the actual picker, independent of app versions and card order.
const PRE_NOTICE_BUILTINS := ["magic_cottage", "cinema", "private_beach", "belfast", "morning", "night", "dark", "passthrough"]
var _new_builtins: Array = []
var _seen_builtins: Array = []

func _load_builtin_notices(first_run: bool) -> void:
	var saved: Variant = app.settings.get_value("ui", "seen_builtin_scenes", PRE_NOTICE_BUILTINS)
	_seen_builtins = saved.duplicate() if saved is Array else PRE_NOTICE_BUILTINS.duplicate()
	_new_builtins.clear()
	for item in menu.BUILTINS:
		var id: String = item[0]
		if not _seen_builtins.has(id) and library.allowed("global", id):
			_new_builtins.append(id)
	if mark_builtins_seen(_new_builtins.duplicate() if first_run else [app.background.choice]):
		app.settings.save(app.settings_path)

func mark_builtins_seen(ids: Array) -> bool:
	var changed := false
	for id in ids:
		if id in _new_builtins:
			_new_builtins.erase(id)
			_seen_builtins.append(id)
			changed = true
	if changed: app.settings.set_value("ui", "seen_builtin_scenes", _seen_builtins.duplicate())
	return changed

func _menu_mode() -> String:
	if is_instance_valid(app.get("model_viewer")) and app.model_viewer.active: return "model"
	return "global"

func show_builtin_notice(source: Node3D) -> bool:
	return not _new_builtins.is_empty() and source != menu and _menu_mode() == "global"

func setup(owner: Node, target: Node3D, first_run := false) -> void:
	app=owner; menu=target
	_targets={"global":app.background,"model":app.model_background}
	if Engine.has_singleton("QuestPlayer"): library.platform=Engine.get_singleton("QuestPlayer")
	library.directory=ProjectSettings.globalize_path(app.settings_path.get_base_dir().path_join("background_library")).simplify_path()
	add_child(library); library.load_catalog()
	menu.library=library; menu.state_provider=snapshot
	menu.decor_poll = _decor_poll
	_load_builtin_notices(first_run)
	menu.command.connect(_command); menu.close_requested.connect(close)
	library.changed.connect(func():
		if app.photo and app.photo.panorama_tiles: app.photo.panorama_tiles.scene_import_busy = library.busy
		if menu.visible: menu.refresh()
		if app.photo_menu.visible: app.photo_menu.refresh_values())
	library.imported.connect(_imported)
	library.import_failed.connect(_import_failed)
	library.import_finished.connect(func(result):
		if _manager_import:
			_manager_import=false; menu.finish_import(result))
	app.recent_menu.background_images_selected.connect(_files_selected)
	app.recent_menu.background_picker_cancelled.connect(_picker_cancelled)
	app.recent_menu.scene_file_selected.connect(_scene_file_selected)
	app.recent_menu.scene_picker_cancelled.connect(_picker_cancelled)
	for mode in library.visible_modes():
		var background: Node=_background(mode.id)
		var section: String=mode.section
		var choice:=str(app.settings.get_value(section,"background",mode.default))
		var saved_id:=str(app.settings.get_value(section,"background_asset_id",""))
		if choice=="custom" and library.assets.has(saved_id):
			select(mode.id,saved_id)
		elif choice=="custom":
			var path:=str(app.settings.get_value(section,"custom_path",""))
			if background._owns_custom(path) and FileAccess.file_exists(path):
				_migrations[mode.id]=path
				library.import_source({"path":path,"orientation":int(app.settings.get_value(section,"custom_orientation",1)),"geometry":3,"stored_panorama":true},str(app.settings.get_value(section,"custom_title","Panorama")),"activate/"+str(mode.id)+"/0",true)
			else:
				library.bind(mode.id,background.choice if library.allowed(mode.id,background.choice) else library.fallback(mode.id),background.yaw,background.brightness)
		else:
			library.bind(mode.id,choice if library.allowed(mode.id,choice) else library.fallback(mode.id),background.yaw,background.brightness)
	_import_legacy_photo()

## Before the shared catalogue, a photo sky could be the only copy inside the player.
## Keep it as a library item without activating it or reviving an explicitly removed item.
func _import_legacy_photo() -> void:
	const SECTION := "photo_background"
	if app.settings.has_section_key(SECTION, "background_asset_id"): return
	var path := str(app.settings.get_value(SECTION, "custom_path", ""))
	if not Background.owns_file(path, "user://photo_backgrounds") or not FileAccess.file_exists(path): return
	library.import_source({"path":path, "orientation":int(app.settings.get_value(SECTION,"custom_orientation",1)),
		"geometry":3, "stored_panorama":true}, str(app.settings.get_value(SECTION,"custom_title","Panorama")), "legacy_photo", false)

func watch_scene_library(scenes: Node) -> void:
	app.scene_import.lighting_changed.connect(func() -> void:
		if menu.visible: menu.refresh())
	if scenes.catalog_loaded: library.collection.sync_scenes(scenes.catalog_entries())
	scenes.added.connect(func(_id, _fresh): library.collection.sync_scenes(scenes.catalog_entries()))

func _environment(id: String) -> Node:
	if app.has_method("environment_for_background"): return app.environment_for_background(id)
	return app.cinema_environment if id=="cinema" else null

func _background(mode: String) -> Node:
	return _targets.get(mode)

func open(_source: Node3D = null) -> void:
	if _picker: return
	if menu.visible: menu.dismiss(); return
	_return.clear()
	_return_rig=app.xr_origin.global_transform
	_return_browser = is_instance_valid(app.recent_menu) and app.recent_menu.web_browser.active()
	if _return_browser: app.recent_menu.web_browser.set_scene_suspended(true)
	for panel in [app.recent_menu,app.video_menu,app.photo_menu,app.music_menu,app.get("model_viewer_bar")]:
		if is_instance_valid(panel):
			_return[panel]=panel.visible
			panel.clear_pointer_visuals(); panel.visible=false
	app.stick_controls.suspend(); app.interface_move.cancel(); app._grab.clear()
	app.photo_hands.cancel(); app.photo_swipe.cancel(); app.memory_swipe.cancel()
	if app.photo: app.photo.gallery.cancel_all()
	if app.cinema_environment: app.cinema_environment.suspend()
	if is_instance_valid(app.get("scene_decor")): app.scene_decor.let_go()
	app._place_menu(menu,true)
	menu.open(_menu_mode(), _new_builtins)

## A model file pressed in the file browser: the scene menu asks whether it is the scene or a thing in it.
func offer_model(uri: String,title: String,bytes: int = -1) -> void:
	if _picker or not is_instance_valid(app.get("scene_import")): return
	if not menu.visible: open()
	menu.ask_model({"uri":uri,"title":title,"bytes":bytes})

func close() -> void:
	if _picker: return
	var rig: Transform3D=app.xr_origin.global_transform
	var relocated:=not rig.is_equal_approx(_return_rig)
	for panel in _return:
		if not is_instance_valid(panel): continue
		# The viewer's own menu comes back only while the viewer is still open.
		var gone: bool = panel==app.get("model_viewer_bar") and not app.model_viewer.active
		panel.visible=bool(_return[panel]) and not gone and not app._cinema_interaction_owns() and not app._vr_passthrough_active()
		if panel.visible and relocated:
			# Hidden menus missed the hall's visible-menu placement pass. The cinema
			# transport owns its own lock conversion; other locks follow the rig frame.
			if panel!=app.video_menu and panel.get_meta("space_locked",false):
				var delta:=rig*_return_rig.affine_inverse()
				for key in ["space_pose","space_head"]:
					if panel.get_meta(key,null) is Transform3D: panel.set_meta(key,delta*panel.get_meta(key))
			app._place_menu(panel,true)
	if _return_browser: app.recent_menu.web_browser.set_scene_suspended(false)
	_return_browser = false
	_return.clear(); app.stick_controls.suspend()
	app._refresh_session_controls()
	app._menu_touched_ms=Time.get_ticks_msec()
	if app.menu_composition: app.menu_composition.invalidate()

## What a co-watch room keeps as the host set it: everyone in the room sees one scene.
const ROOM_LOCKED: Array[String] = ["decor_mode", "scene_size", "scene_size_coarse", "scene_size_fine", "scene_backdrop", "scene_lighting", "scene_light_percent", "scene_light_direction",
	"background_yaw", "attic_style", "attic_lift", "beach_hours", "beach_time_mode", "cinema_lights"]

## In a room the scene cannot change: says so on the scene page and refuses.
## Room updates may set the shared scene while the local picker and photo shortcut are locked.
func _scene_locked() -> bool:
	return app.get("room_scene_changing") == true or (app.has_method("room_scene_allows") and not app.room_scene_allows())

func _room_denied() -> bool:
	if not app.has_method("room_scene_allows") or app.room_scene_allows(): return false
	_error="Scene locked while in a room"
	menu.refresh()
	return true

## A custom background is selected by its library ID, never by the generic
## "custom" choice on the renderer. Remember only the committed environment.
func global_background_id() -> String:
	if app.background.choice != "custom": return str(app.background.choice)
	return str(library.bindings.get("global", {}).get("id", ""))

func _importing_current() -> bool:
	return library.busy and not _current_request.is_empty() and _current_request.id.is_empty() \
		and _current_request.error.is_empty() and _current_request.token == "activate/global/" + str(_epochs.global)

func global_background_pending() -> bool:
	# Selecting a 3D scene over an already dark sky must also supersede an in-flight photo.
	return _pending.has("global") or _importing_current()

func select(mode: String,id: String,advance: bool = true) -> void:
	if mode=="global" and _room_denied(): return
	if not library.allowed(mode,id) or not _targets.has(mode) or _delete.has(id): return
	# Entering a 3D scene selects its dark base synchronously under the importer's guard.
	# Keep that scene until a replacement panorama has actually loaded and bound.
	if advance and mode=="global" and id=="dark" and is_instance_valid(app.get("scene_import")): app.scene_import.background_selected()
	if advance: _epochs[mode]=int(_epochs.get(mode,0))+1
	_error=""
	if library.assets.has(id) and not FileAccess.file_exists(library.image_path(id)):
		_error="Background unavailable"; _delete.clear(); menu.refresh(); return
	if _pending.has(mode): _pending[mode].next=id; return
	var current: Node=_background(mode)
	var candidate:=Background.new()
	candidate.choice="custom" if library.assets.has(id) else id
	var binding: Dictionary=library.bindings.get(mode,{})
	candidate.brightness=float(binding.get("brightness",current.brightness))
	if library.assets.has(id):
		var asset: Dictionary=library.assets[id]
		candidate.set_library_asset(library.image_path(id),str(asset.title),int(asset.orientation))
	add_child(candidate)
	_pending[mode]={"id":id,"next":id,"candidate":candidate,"started":Time.get_ticks_msec()}
	var environment := _environment(id)
	if environment:
		# Preload without presenting or relocating the rig before commit.
		environment.prepare()
	menu.refresh()

func _process(_delta: float) -> void:
	for mode in _pending.keys():
		var job: Dictionary=_pending[mode]
		var candidate: Node=job.candidate
		var timed_out: bool=Time.get_ticks_msec()-int(job.started)>60000
		if candidate.loading and not timed_out: continue
		var environment := _environment(str(job.id))
		if str(job.id)!=str(job.next):
			if job.id in STAGED and environment: environment.cancel_prepare()
			candidate.queue_free(); _pending.erase(mode); select(mode,str(job.next),false); continue
		var wanted: String="custom" if library.assets.has(str(job.id)) else str(job.id)
		var failed: bool=not candidate.error.is_empty() or timed_out or candidate.choice!=wanted
		if environment:
			if environment.loading and not timed_out: continue
			failed=failed or not environment.is_ready
		elif job.id in STAGED:
			failed = true
		if Time.get_ticks_msec()-int(job.started)>60000: failed=true
		var committed:=false
		# Direction belongs to the mode, including changes made while the image loaded.
		var section: String = library.mode_definition(mode).section
		var saved_yaw: float = library.bindings.get(mode, {}).get("yaw", _background(mode).yaw)
		candidate.yaw = fposmod(float(app.settings.get_value(section, "background_yaw", saved_yaw)), 360.0)
		if failed: _error=candidate.error if not candidate.error.is_empty() else "Background unavailable"; _delete.clear()
		elif library.bind(mode,str(job.id),candidate.yaw,candidate.brightness):
			if mode == "global" and job.id != "dark" and is_instance_valid(app.get("scene_import")):
				app.scene_import.background_selected()
			_background(mode).adopt(candidate); _persist(mode)
			app._update_background(); committed=true
		else: _error="Could not save background"; _delete.clear()
		if not committed and job.id in STAGED and environment: environment.cancel_prepare()
		if mode == "global" and _current_request.get("id","") == job.id: _current_request.error = "" if committed else _error
		candidate.queue_free(); _pending.erase(mode)
		if menu.visible: menu.refresh()
		if app.photo_menu.visible: app.photo_menu.refresh_values()
	if not _delete.is_empty() and _pending.is_empty():
		if not library.remove_assets(_delete): _error="Could not save background"
		_delete.clear()

func _persist(mode: String) -> void:
	var background: Node=_background(mode)
	var section: String=str(library.mode_definition(mode).section)
	for property in ["choice","custom_path","custom_title","custom_orientation","yaw","brightness"]:
		var key: String={"choice":"background","yaw":"background_yaw","brightness":"background_brightness"}.get(property,property)
		app.settings.set_value(section,key,background.get(property))
	if mode == "global": mark_builtins_seen([background.choice])
	app.settings.set_value(section,"background_asset_id",str(library.bindings.get(mode,{}).get("id","")))
	app.settings.save(app.settings_path)

func _imported(id: String,mode: String,activate: bool) -> void:
	if mode == "legacy_photo":
		app.settings.set_value("photo_background", "background_asset_id", id)
		app.settings.save(app.settings_path)
		return
	var token:=mode
	if mode.begins_with("activate/"):
		var parts:=mode.split("/")
		if parts.size()!=3 or int(parts[2])!=int(_epochs.get(parts[1],0)): return
		mode=parts[1]
	if _current_request.get("token","") == token and not token.is_empty():
		if _scene_locked():
			_current_request.error = "Scene locked while in a room"
			return
		_current_request.id = id
	if _migrations.has(mode):
		var expected:=str(_migrations[mode]); _migrations.erase(mode)
		if _pending.has(mode) or (_background(mode).custom_path!=expected and _background(mode).choice=="custom"): return
	if activate and library.valid_mode(mode): select(mode,id)

func import_current(source: Dictionary, title: String) -> void:
	if source.is_empty() or _scene_locked(): return
	_epochs.global = int(_epochs.get("global", 0)) + 1
	var token := "activate/global/" + str(_epochs.global)
	_current_request = {"source":source.duplicate(true), "serial":app.photo._serial, "token":token, "id":"", "error":""}
	library.import_source(source, title, token, true)

func _import_failed(token: String, message: String) -> void:
	if not token.is_empty() and _current_request.get("token","") == token: _current_request.error = message

func current_image_state(source: Dictionary) -> Dictionary:
	var result := {"background_notice":"", "photo_background_applied":false, "photo_background_saving":false, "scene_locked":_scene_locked()}
	var request := _current_request
	if source.is_empty() or source != request.get("source",{}) or request.serial != app.photo._serial: return result
	if not str(request.error).is_empty():
		result.background_notice = request.error
	elif _importing_current() \
			or (not request.id.is_empty() and _pending.get("global",{}).get("next","") == request.id):
		result.photo_background_saving = true
		result.background_notice = "Saving…"
	elif not request.id.is_empty() and global_background_id() == request.id:
		result.photo_background_applied = true
		result.background_notice = "Background set"
	return result

func _decor_poll() -> Dictionary:
	if not is_instance_valid(app.get("scene_decor")): return {}
	return {"scene_locked": _scene_locked(), "photo_active": app.photo_active,
		"scene_decor": app.scene_decor.snapshot(false)}

func snapshot(mode: String) -> Dictionary:
	var background: Node=_background(mode)
	var state: Dictionary = app._scenery_settings()
	state["screen_edit_locked"] = app.screen_edit_lock.beach_locked()
	state["photo_active"] = app.photo_active
	var concert: bool = mode == "global" and background.choice == "galaxy_concert"
	if mode == "global" and not concert and not app.photo_active and app.has_method("_free_screen_scene"):
		var scene: String = app._free_screen_scene()
		if scene == app.FreeScreen.TERRACE: state["free_screen_locked"] = app.screen_edit_lock.locked()
		elif not scene.is_empty():
			state["cinema_free_screen"] = app._free_screen_enabled(scene)
			state["free_screen_locked"] = app.screen_edit_lock.locked()
	if mode == "global" and background.choice == "cinema" and app.has_method("_can_choose_cinema_seat"):
		state["cinema_seats"] = app._can_choose_cinema_seat()
	if background.choice == "christmas_cabin" and mode == "global":
		state["cabin"] = app.ChristmasCabin.options(app.settings)
		state["cottage_screen"] = {"play_dim": state.cabin.play_dim}
		state["cabin_screen_distance"] = app._cabin_screen_distance()
		state["cabin_distance_range"] = app._cabin_distance_range()
		state["cinema_picture_size"] = app._cinema_picture_size() * 100.0
		state["screen_edit_locked"] = app.screen_edit_lock.locked()
	if background.choice == "magic_cottage" and mode == "global":
		var options := {}
		for key in app._cottage_screen.DEFAULTS: options[key] = app._cottage_screen.option(app.settings, key)
		state["cottage_screen"] = options
		state["attic_wand"] = app._attic_wand()
		state["attic_style"] = app.cottage.style if app.cottage else app._attic_style()
		if state.attic_style != "":
			state["attic_world"] = preload("res://environments/magic_cottage/vistas/conditions.gd").options(app.settings,state.attic_style)
		state["attic_lift"] = roundi(app._attic_lift()*100.)
		state["attic_lift_max"] = roundi(preload("res://environments/magic_cottage/seat.gd").LIFT_MAX*100.)
		state["screen_edit_locked"] = app.screen_edit_lock.locked()
	if state.has("cabin") or state.has("attic_lift"):
		state["seat_forward"] = app._seat_forward_cm
	var selected: String=str(library.bindings.get(mode,{}).get("id",background.choice))
	var status:=_error if not _error.is_empty() else library.error
	var host := _environment(background.choice) if mode == "global" and background.choice in STAGED else null
	if library.busy or _pending.has(mode): status="Loading…"
	elif host and host.loading: status="Loading…"
	elif host and not host.error.is_empty(): status="Background unavailable"
	elif background.choice in ["cinema","private_beach"] and app.cinema_environment and not app.cinema_environment.is_ready:
		status="Loading cinema…" if app.cinema_environment.loading else str(app.cinema_environment.error)
	elif status.is_empty():
		if background.choice=="private_beach" and state.get("beach_screen_loading",false): status="Applying…"
		elif background.choice=="private_beach" and state.get("cinema_free_screen",false) and not str(state.get("beach_screen_error","")).is_empty():
			status="Move away from the screen to restore it" if "viewer" in str(state.beach_screen_error) or "reachable" in str(state.beach_screen_error) else "Could not move screen"
		elif background.choice=="private_beach" and app.beach_environment.screen_restore_failed: status="Saved screen placement unavailable"
		elif background.choice=="private_beach" and app.beach_environment.view_restore_failed: status="Saved viewing position unavailable"
		elif app.temporary_passthrough: status="Temporary passthrough active"
		elif mode!="model" and ((app.photo_active and app.photo.immersive_viewing()) \
				or (not app.photo_active and app.video.geometry!=0 and app.video.has_active_presentation())):
			status="Saved; visible after immersive viewing"
	# The card the viewer just chose shows its progress until the scene is actually on screen.
	var pending: String=str(_pending[mode].next) if _pending.has(mode) else ""
	if pending.is_empty() and host and host.loading: pending = selected
	if pending.is_empty() and background.choice in ["cinema","private_beach"] and app.cinema_environment and not app.cinema_environment.is_ready and app.cinema_environment.error.is_empty():
		pending=selected
	state.merge({"selected":selected,"pending":pending,"choice":background.choice,"yaw":background.yaw,"brightness":background.brightness,
		"busy":library.busy or not _pending.is_empty(),"status":status,"can_import":app.photo_active and app.photo.can_background(),"catalog":library.assets,"reviews":library.reviews,"import_progress":library.import_progress},true)
	state["scene_locked"] = _scene_locked()
	if is_instance_valid(app.get("scene_import")): state["scene_import"]=app.scene_import.snapshot()
	if is_instance_valid(app.get("scene_decor")) and mode=="global": state["scene_decor"]=app.scene_decor.snapshot()
	# The model viewer's scene page is backgrounds only: no weather, no decorating.
	if is_instance_valid(app.get("atmosphere")) and mode!="model": state["atmosphere"]=app.atmosphere.snapshot("image" if app.photo_active else "global")
	# One light for videos and browser pages; pictures have none.
	if mode=="global" and not concert and not app.photo_active and app.has_method("mood_light_state"): state["mood_light"]=app.mood_light_state()
	if mode=="global" and is_instance_valid(app.get("co_watch")): state["co_watch"]=app.co_watch.snapshot()
	return state

func _command(operation: String,value: Variant) -> void:
	if operation == "screen_lock_notice":
		if app.screen_edit_lock.locked(): app.screen_edit_lock.deny(str(value), "beach_menu")
		return
	if operation in ["edit_beach_screen", "apply_beach_screen"] and app.screen_edit_lock.beach_locked() and app.screen_edit_lock.deny("", "beach_menu"): return
	match operation:
		"builtins_seen":
			if mark_builtins_seen(value): app.settings.save(app.settings_path)
		"select": select(str(value.mode),str(value.id))
		"preview_yaw":
			if str(value.mode)!="global" or not _room_denied(): _background(str(value.mode)).set_yaw(float(value.value))
		"preview_beach_volume":
			if app.beach_environment: app.beach_environment.beach.surf_volume = float(value)
		"preview_terrace_volume":
			if app.terrace_environment: app.terrace_environment.volume = float(value)
		"preview_concert_color", "preview_concert_volume":
			if app.background.choice == "galaxy_concert":
				var host := _environment("galaxy_concert")
				if host:
					if operation == "preview_concert_volume": host.preview_volume(float(value))
					else: host.preview_color(str(value))
		"atmosphere": app.atmosphere.command("image" if app.photo_active else "global",str(value.key),value.value)
		"screen_style":
			if app.screen_style.change(app.settings, value.scope, value.key, value.value):
				app.settings.save(app.settings_path)
		"co_watch":
			if is_instance_valid(app.get("co_watch")): app.co_watch.command(value)
		"use_current": import_current(app.photo.background_source(), app.photo.display_name)
		"add": _begin_import()
		"scene_add": _begin_scene_import()
		"scene_select":
			if not _room_denied(): app.scene_import.activate(str(value))
		"scene_exit":
			if _room_denied() or app.get("room_scene_changing") == true: return
			if is_instance_valid(app.get("scene_import")) and app.scene_import.exit_scene():
				_error = ""
				menu.show_added_scene(false)
		"scene_remove":
			if value is Array and value.has(app.scene_import.active_id) and _room_denied(): return
			app.scene_import.remove(value)
			if not library.collection.sync_scenes(app.scene_import.library.catalog_entries()): _error="Could not save background"
		"scene_rename": app.scene_import.library.rename(str(value.id),str(value.title))
		"scene_home": app.scene_import.home()
		"scene_set_entry":
			if not _room_denied(): app.scene_import.set_entry()
		"gallery_get": app.scene_import.gallery_get(str(value))
		"gallery_cancel": app.scene_import.gallery_cancel(str(value))
		"gallery_anchor": app.scene_import.gallery_anchor(str(value))
		"spatial_drawing":
			if menu.mode == "global" and not app.photo_active and not _scene_locked():
				app._open_toolbox("doodle")
		"drawing_move", "drawing_put_away":
			if _room_denied(): return
			if app.scene_decor.change_drawing(int(value), operation == "drawing_put_away") and operation == "drawing_move":
				menu.dismiss()
		"decor_put":
			# The thing arrives in front of the viewer: the menu gets out of its way.
			var id := str(value.id) if value is Dictionary else str(value)
			var pose := str(value.get("pose", "")) if value is Dictionary else ""
			if app.scene_decor.put(id, pose): menu.dismiss()
		"decor_add": _begin_prop_import(str(value))
		"decor_take_back": app.scene_decor.take_back(str(value))
		"decor_animation": app.scene_decor.set_animation(int(value.instance), value.animation)
		"decor_remove": app.scene_decor.remove(value)
		"decor_notice_seen": app.scene_decor.seen_notice()
		"decor_enter":
			if _room_denied(): return
			if app.scene_decor.enter(str(value)): menu.show_added_scene(false)
		"model_as_scene":
			if not SceneLibrary.supported(str(value.title), str(value.uri)) or _room_denied(): return
			app.scene_import.add(str(value.uri),str(value.title),int(value.get("bytes",-1))); menu.show_added_scene()
		"model_as_prop":
			if _room_denied(): return
			_place_files([value])
		"model_view":
			# Previous and next walk the folder it was picked in.
			app._open_model_viewer({"uri":str(value.uri),"title":str(value.title),"bytes":int(value.get("bytes",-1))},app._model_folder_rows(),"library")
		"decor_view":
			app._open_model_viewer({"id":str(value)},app._model_item_rows(),"decor")
		"home": app._on_setting_changed("cinema_home",true)
		"take_cinema_seat":
			if menu.view == "seats" and menu.mode == "global" and app._can_choose_cinema_seat() and app.cinema_environment.take_seat(str(value)):
				app._after_cinema_seating()
				menu.dismiss()
		"switch_cinema_hall":
			if menu.view == "seats" and menu.mode == "global" and app._can_choose_cinema_seat() and value is Dictionary \
					and app._switch_cinema_hall(str(value.hall), str(value.seat)):
				menu.dismiss()
		"cinema_decor":
			if menu.view == "seats" and menu.mode == "global" and app._can_choose_cinema_seat() \
					and menu.seat_map.hall == menu.SeatMap.VHS:
				app._set_cinema_decor(int(value))
		"edit_beach_screen":
			if app.background.choice=="private_beach" and app.beach_environment.is_ready and not app.beach_environment.beach.screen_hidden:
				menu.begin_beach_screen(app._beach_edit_pose())
		"apply_beach_screen":
			if app.background.choice=="private_beach" and value is Dictionary:
				app.beach_environment.request_screen(value)
		"remove":
			_delete=value.duplicate()
			for mode in library.bindings:
				if value.has(library.bindings[mode].get("id","")) and library.valid_mode(mode): select(mode,library.fallback(mode))
		"adjust":
			var mode:=str(value.mode); var key:=str(value.key)
			# Leaving decorating always goes through: only taking up a change is refused.
			if mode=="global" and key in ROOM_LOCKED and not (key=="decor_mode" and not bool(value.value)) and _room_denied(): return
			if key=="decor_mode":
				app.scene_decor.set_decorating(bool(value.value))
				if app.scene_decor.decorating: menu.dismiss()
			elif key=="ambient_soft_edge": app._on_setting_changed(key,bool(value.value))
			elif key=="scene_screen_light": app.scene_import.set_screen_light(float(value.value))
			elif key=="scene_bake": app.scene_import.set_bake(float(value.value))
			elif key=="scene_play_dim": app.scene_import.set_play_dim(float(value.value))
			elif key=="scene_size": app.scene_import.set_size(float(value.value)/100.0)
			elif key=="scene_size_coarse": app.scene_import.set_size_parts(int(value.value), app.scene_import.library.size_fine(app.scene_import.active_id))
			elif key=="scene_size_fine": app.scene_import.set_size_parts(app.scene_import.library.size_stop(app.scene_import.active_id), float(value.value)/100.0)
			elif key=="scene_light_direction": app.scene_import.set_direction(str(value.value))
			elif key=="scene_lighting": app.scene_import.set_lighting(str(value.value), app.scene_import.library.light_percent(app.scene_import.active_id))
			elif key=="scene_light_percent": app.scene_import.set_lighting(app.scene_import.library.lighting(app.scene_import.active_id), int(value.value))
			elif key=="scene_backdrop": app.scene_import.set_backdrop(str(value.value))
			elif key=="scene_screen_pin": app.scene_import.set_screen_pinned(bool(value.value))
			elif key=="seat_forward" and mode=="global": app._on_setting_changed(key,value.value)
			elif key in ["concert_wave", "concert_lights", "concert_color", "concert_volume"]:
				if mode == "global" and app.background.choice == "galaxy_concert": app._on_setting_changed(key, value.value)
			elif key in ["attic_wand","attic_style","attic_lift","attic_time","attic_weather","attic_volume","attic_screen_light"]: app._on_setting_changed(key,value.value)
			elif key.begins_with("terrace_"):
				if mode=="global" and _background(mode).choice=="aegean_terrace": app._on_setting_changed(key,value.value)
			elif key.begins_with("cabin_") and mode=="global" and _background(mode).choice=="christmas_cabin": app._on_setting_changed(key,value.value)
			elif key.begins_with("cottage_") and mode=="global" and _background(mode).choice=="magic_cottage": app._on_setting_changed(key,value.value)
			elif key=="cinema_picture_size" and mode=="global" and _background(mode).choice=="christmas_cabin":
				if not app.screen_edit_lock.deny("", "resize"):
					app._set_cinema_picture_size(float(value.value) / 100.0)
					app.settings.save(app.settings_path)
			elif key.begins_with("cinema_") or key.begins_with("beach_"): app._on_setting_changed(key,value.value)
			else:
				var background: Node=_background(mode)
				var binding: Dictionary = library.bindings.get(mode, {})
				if key=="background_yaw": background.set_yaw(float(value.value))
				elif key=="background_brightness": background.set_brightness(float(value.value))
				if library.bind(mode, str(binding.get("id", background.choice)), background.yaw, background.brightness):
					_persist(mode)
				elif key == "background_yaw":
					background.set_yaw(float(binding.get("yaw", 0.0)))
				elif key == "background_brightness":
					background.set_brightness(float(binding.get("brightness", 1.0)))

func _begin_import() -> void:
	if library.busy or _picker: return
	if use_native_dialogs:
		if not _dialog:
			_dialog=FileDialog.new(); _dialog.use_native_dialog=true; _dialog.access=FileDialog.ACCESS_FILESYSTEM
			_dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILES; _dialog.filters=PackedStringArray(["*.jpg,*.jpeg,*.png,*.webp;Panorama"])
			_dialog.files_selected.connect(func(paths):
				var files: Array=[]
				for path in paths: files.append({"uri":path,"title":str(path).get_file()})
				_import_files(files))
			add_child(_dialog)
		_dialog.popup_centered_ratio(.75); return
	_picker=true; menu.visible=false
	var picker: Node3D=app.recent_menu
	_picker_parent=picker.get_parent(); _picker_pose=picker.transform; _picker_compact=picker.compact
	picker.begin_background_picker()
	if picker.get_parent()!=app: picker.reparent(app,true)
	picker.set_compact(false); app._place_menu(picker,true); picker.visible=true; picker.refresh()

func _begin_scene_import() -> void:
	if _picker or not is_instance_valid(app.get("scene_import")) or app.scene_import.library.busy: return
	if use_native_dialogs:
		if not _scene_dialog:
			_scene_dialog=FileDialog.new(); _scene_dialog.use_native_dialog=true; _scene_dialog.access=FileDialog.ACCESS_FILESYSTEM
			_scene_dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILE
			_scene_dialog.filters=PackedStringArray(["*." + ",*.".join(SceneLibrary.EXTENSIONS) + ";Scene"])
			_scene_dialog.file_selected.connect(func(path): app.scene_import.add(str(path),str(path).get_file(),FileAccess.get_size(str(path))); menu.show_added_scene())
			add_child(_scene_dialog)
		_scene_dialog.popup_centered_ratio(.75); return
	_picker=true; menu.visible=false
	var picker: Node3D=app.recent_menu
	_picker_parent=picker.get_parent(); _picker_pose=picker.transform; _picker_compact=picker.compact
	picker.begin_scene_picker()
	if picker.get_parent()!=app: picker.reparent(app,true)
	picker.set_compact(false); app._place_menu(picker,true); picker.visible=true; picker.refresh()

## Opens the file picker for a thing to put in the scene: a model, or pictures.
func _begin_prop_import(kind: String) -> void:
	if _picker or not is_instance_valid(app.get("scene_decor")) or app.scene_decor.library.busy: return
	if use_native_dialogs:
		if not _prop_dialog:
			_prop_dialog=FileDialog.new(); _prop_dialog.use_native_dialog=true; _prop_dialog.access=FileDialog.ACCESS_FILESYSTEM
			_prop_dialog.file_mode=FileDialog.FILE_MODE_OPEN_FILES
			_prop_dialog.files_selected.connect(func(paths):
				var files: Array=[]
				for path in paths: files.append({"uri":str(path),"title":str(path).get_file(),"bytes":FileAccess.get_size(str(path))})
				_place_files(files))
			add_child(_prop_dialog)
		_prop_dialog.filters=PackedStringArray(["*.glb,*.fbx,*.ply,*.splat,*.sog,*.spz;3D model"] if kind=="model" else ["*.jpg,*.jpeg,*.png,*.webp;Picture"])
		_prop_dialog.popup_centered_ratio(.75); return
	_picker=true; _picker_purpose="prop"; menu.visible=false
	var picker: Node3D=app.recent_menu
	_picker_parent=picker.get_parent(); _picker_pose=picker.transform; _picker_compact=picker.compact
	if kind=="model": picker.begin_scene_picker(true)
	else: picker.begin_background_picker()
	if picker.get_parent()!=app: picker.reparent(app,true)
	picker.set_compact(false); app._place_menu(picker,true); picker.visible=true; picker.refresh()

func _scene_file_selected(uri: String,title: String,bytes: int = -1) -> void:
	if not _picker: return
	var purpose:=_picker_purpose
	_return_from_picker()
	if purpose=="prop":
		_place_files([{"uri":uri,"title":title,"bytes":bytes}]); return
	if is_instance_valid(app.get("scene_import")): app.scene_import.add(uri,title,bytes)
	menu.show_added_scene()

func _return_from_picker() -> void:
	var picker: Node3D=app.recent_menu
	picker.visible=false
	if is_instance_valid(_picker_parent) and picker.get_parent()!=_picker_parent: picker.reparent(_picker_parent,false)
	picker.set_compact(_picker_compact); picker.transform=_picker_pose
	_picker=false; _picker_purpose=""; menu.visible=true; menu.refresh(); app.stick_controls.suspend()

func _files_selected(files: Array) -> void:
	if not _picker: return
	var purpose:=_picker_purpose
	_return_from_picker()
	if purpose=="prop":
		_place_files(files); return
	_import_files(files)

func _place_files(files: Array) -> void:
	if files.size() == 1:
		var row: Dictionary = files[0]
		var library: Node = app.scene_decor.library
		var id: String = library.find(str(row.get("title", "")), int(row.get("bytes", -1)))
		if not library.items.get(id, {}).get("poses", {}).is_empty():
			menu.show_decor(id)
			return
	app.scene_decor.add_files(files)
	menu.show_decor()

func _import_files(files: Array) -> void:
	if files.is_empty(): return
	_manager_import=true; _error=""
	library.import_files(files); menu.begin_import()
	app._place_menu(menu,true)

func _picker_cancelled() -> void:
	if _picker: _return_from_picker()
