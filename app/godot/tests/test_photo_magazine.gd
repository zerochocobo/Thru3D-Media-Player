extends SceneTree
const Photo := preload("res://scripts/photo_display.gd")
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
var folder := "res://../../build/output/photo-magazine/fixtures"
var entries: Array[Dictionary] = []

class InputApp extends Main:
	var test_rays := {}
	func _ray(hand: String) -> Variant: return test_rays.get(hand)

class Host extends RefCounted:
	signal photo_ready(id: int, payload: String)
	var requests: Array[String] = []
	var paths: Array[String] = []
	var released: Array[int] = []
	var held := false
	var reject := false
	var pending := {}
	func open_photo(uri: String) -> int:
		requests.append(uri)
		var id := requests.size()
		pending[id] = uri
		if not held: deliver.call_deferred(id)
		return id
	func deliver(id: int) -> void:
		var at := int(str(pending[id]).get_file())
		photo_ready.emit(id, JSON.stringify({"state":"error"} if reject else {"state":"ready", "path":paths[at]}))
	func cancel_photo(id: int) -> void: released.append(id)
	func release_photo(id: int) -> void: released.append(id)
	func archive_close(_key: String) -> void: pass
	func pdf_retain(_key: String) -> bool: return true
	func pdf_close(_key: String) -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func scenery_ready(app: Node3D) -> void:
	var deadline:=Time.get_ticks_msec()+15000
	while (app.scenery.library.busy or not app.scenery._pending.is_empty()) and Time.get_ticks_msec()<deadline: await create_timer(.01).timeout
	check(not app.scenery.library.busy and app.scenery._pending.is_empty(),"Scene processing completes")

func scene_card(app: Node3D,id: String) -> void:
	var menu: Node3D = app.scenery_menu
	for i in menu._cards.size():
		if menu._cards[i].id != id: continue
		if menu._cards[i].get("builtin", false):
			var pages: int = i / menu.SCENE_COLUMNS - menu.builtin_page
			for step in absi(pages): tap(menu, menu.BUILTIN_NEXT if pages > 0 else menu.BUILTIN_PREVIOUS)
		tap(menu,menu.CARD+i)
		return
	check(false, "Scene offered: "+id)

func settle(photo: Node3D) -> void:
	var until := Time.get_ticks_msec() + 5000
	while photo.loading and Time.get_ticks_msec() < until: await create_timer(.01).timeout
	check(not photo.loading and photo.error.is_empty(), "Production load completes: " + photo.error)
	photo.finish_transition()
	photo._reveal_seconds = 0
	photo._placeholder.visible = false
	photo.material.set_shader_parameter("reveal_progress", 1.0)

func button(menu: Node3D, target: int) -> Dictionary:
	for b in menu._buttons:
		if b.target == target: return b
	return {}

func tap(menu: Node3D, target: int) -> void:
	if menu.get_script() == preload("res://scripts/photo_magazine_controls.gd"): wake_controls(menu)
	var b := button(menu, target)
	check(not b.is_empty() and b.enabled, "Ray control available: %d" % target)
	if b.is_empty() or not b.enabled: return
	var origin: Vector3 = b.node.to_global(Vector3(0,0,1))
	menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)

func wake_controls(controls: Node3D) -> void:
	var origin: Vector3 = controls.app.xr_camera.global_position
	controls.app.test_rays = {"right_hand": [origin, (controls.app.photo.panel.global_position - origin).normalized()]}
	# Begin a fresh dwell; automatic processing may already have entered with a later timestamp.
	controls._entered_ms = -1
	var now := Time.get_ticks_msec()
	controls.sync(now - controls.ENTER_MS); controls.sync(now)

func single_to_magazine_checks(app: Node3D, source: String) -> void:
	var menu: Node3D = app.photo_menu
	menu.visible = true; menu.section = 0
	for remembered in [false, true]:
		for selected in [false, true]:
			app._on_photo_action("photo_layout_0"); await settle(app.photo)
			app.photo.magazine.right_to_left = remembered
			menu.refresh()
			tap(menu, Menu.PHOTO_LAYOUT); tap(menu, Menu.PHOTO_LAYOUT_BASE + 4)
			await settle(app.photo)
			check(app.photo.gallery.mode == 4 and menu._magazine_order_open, source + ": magazine choice applies before the optional direction selection")
			var default_pixel: Color = app.photo._texture.get_image().get_pixel(30, 100)
			check(app.photo.magazine.right_to_left == remembered and (default_pixel.b > .9 if remembered else default_pixel.r > .9), source + ": immediate spread uses the remembered direction")
			tap(menu, Menu.PHOTO_MAGAZINE_ORDER + int(selected)); await settle(app.photo)
			var context := "%s: remembered RTL=%s, selected RTL=%s" % [source, remembered, selected]
			check(app.photo.magazine.active() and app.photo._size == Vector2(220, 200), context + " enters a full two-page spread on the first click")
			var pixel: Color = app.photo._texture.get_image().get_pixel(30, 100)
			check(app.photo.magazine.right_to_left == selected and (pixel.b > .9 if selected else pixel.r > .9), context + " composes the selected page order")
			check(not menu._layout_open and not menu._magazine_order_open, context + " closes the picker")
			var saved := ConfigFile.new(); saved.load(app.settings_path)
			check(saved.get_value("photo_screen", "magazine_rtl") == selected and saved.get_value("photo_screen", "reading_layout" if app.photo.archive_mode else "layout") == 4, context + " persists both direction and layout")

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	await worker_ownership_checks()
	for i in 7:
		var image := Image.create(100 + 20 * i, 200, false, Image.FORMAT_RGBA8)
		image.fill(Color.RED if i % 2 == 0 else Color.BLUE)
		var path := ProjectSettings.globalize_path(folder.path_join("%d.png" % i))
		image.save_png(path)
		entries.append({"uri":"file://" + path, "title":"%d.png" % i, "kind":"image"})
	var photo := Photo.new(); photo.history_enabled = false
	photo.mode_memory = preload("res://scripts/file_mode_memory.gd").new(folder.path_join("memory.json"))
	root.add_child(photo)
	var source_job := {"image":Image.create(4,4,false,Image.FORMAT_RGBA8)}
	photo.magazine.first = source_job
	var worker_job := {}; photo.magazine.decorate(worker_job); photo.magazine.cancel()
	check(worker_job.magazine_first.get("image") is Image, "Cancelling a spread cannot erase a running decoder's source snapshot")
	photo.open_image(entries[0].uri, entries[0].title, entries); await settle(photo)
	check(photo.material.get_shader_parameter("edge_feather") != Vector2.ZERO, "Ordinary photographs retain their soft edge")
	photo.set_layout_mode(4); await settle(photo)
	check_page_edges(photo)
	check(photo.index == 0 and photo._size == Vector2(220,200), "Two full sources join at equal height without stretching")
	var pixels: Image = photo._texture.get_image()
	check(pixels.get_pixel(30,100).r > .9 and pixels.get_pixel(190,100).b > .9, "Left and right source pixels survive composition")
	check(photo.gallery.cards.is_empty() and photo.panel.visible and photo.geometry == 0, "Magazine uses the full photo surface, not preview cards")
	check(not photo.set_depth(true) and not photo.can_portrait() and not photo.can_spatial(), "Desktop-only spread cannot request native conversion before registration")
	check(photo.snapshot().magazine_pages == 2 and not photo.snapshot().can_previous, "Spread count and first boundary")
	photo.navigate(1); await settle(photo); check(photo.index == 2, "Next advances two images")
	photo.navigate(-1); await settle(photo); check(photo.index == 0, "Previous reverses a full spread")
	photo.magazine.toggle_single(); await settle(photo)
	check(photo._size == Vector2(100,200) and photo.snapshot().magazine_single, "Cover can be shown alone")
	check_page_edges(photo)
	photo.navigate(1); await settle(photo); check(photo.index == 1, "Turn after a single cover starts a new pair")
	photo.navigate(1); await settle(photo); check(photo.index == 3, "Following turns continue by pairs")
	photo.navigate(-1); await settle(photo); check(photo.index == 1, "Back navigation preserves cover pairing")
	photo.navigate(-1); await settle(photo); check(photo.index == 0 and photo.magazine.count(0) == 1, "Returning to the cover retains its standalone setting")
	photo.magazine.toggle_single(); await settle(photo)
	photo.magazine.shift(1); await settle(photo); check(photo.index == 1, "One-image correction changes the pair origin")
	photo.magazine.shift(-1); await settle(photo); check(photo.index == 0, "One-image correction works in both directions")
	photo.magazine.right_to_left = true; photo.magazine.reload(); await settle(photo)
	pixels = photo._texture.get_image()
	check(pixels.get_pixel(30,100).b > .9 and pixels.get_pixel(190,100).r > .9, "Right-to-left swaps pages without changing reading progress")
	photo.select_image(6); await settle(photo)
	check(photo.snapshot().magazine_pages == 1 and not photo.navigate(1) and not photo.snapshot().can_next, "Odd last image stands alone and does not wrap to the cover")
	photo.set_layout_mode(0); await settle(photo)
	check(photo._size == Vector2(220,200) and photo.gallery.mode == 0, "Leaving magazine reloads the original source")
	check(photo.material.get_shader_parameter("edge_feather") != Vector2.ZERO, "Leaving ordinary magazine mode restores the photographic edge")
	photo.select_image(0); await settle(photo); check(photo._size == Vector2(100,200), "Single view never retains composed pixels")
	photo.close_image()
	await archive_checks(photo)
	photo.free()
	await app_checks()
	await reading_preference_checks()
	await process_frame
	if DisplayServer.get_name()!="headless": await RenderingServer.frame_post_draw
	print("Photo magazine: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func check_page_edges(photo: Node3D, full_page: bool = true) -> void:
	var feather: Vector2 = photo.material.get_shader_parameter("edge_feather")
	check(feather == Vector2.ZERO if full_page else feather.x > 0 and feather.y > 0, "Only Magazine / Comics disables edge feathering")
	check(photo.material.get_shader_parameter("content_zoom") == 1.0 and photo.material.get_shader_parameter("crop_center") == Vector2(.5,.5), "Reading shows the complete original at 100% content zoom")
	var layer := Photo.VideoLayer.new(null)
	var values := layer.layer_values(photo, photo, Photo.VideoLayer.PICTURE, photo._size, 0, photo._edge_feather())
	var rect := Rect2(values[9],values[10],values[11],values[12])
	if full_page:
		check(rect.position == Vector2.ZERO and rect.size.is_equal_approx(photo._size), "Magazine compositor source rectangle includes the entire page")
	else:
		check(rect.position.x > 0 and rect.position.y > 0 and rect.end.x < photo._size.x and rect.end.y < photo._size.y, "Single-page compositor leaves the feathered edge in the eye buffers")

func archive_checks(photo: Node3D) -> void:
	photo.auto_depth = false # The archive fixture implements 2D decoding, not the native depth service.
	var host := Host.new()
	for entry in entries: host.paths.append(str(entry.uri).trim_prefix("file://"))
	var pages: Array[Dictionary] = []
	for i in entries.size(): pages.append({"uri":"comic://test/%d" % i, "title":"%d.png" % i, "kind":"image"})
	photo.platform = host; host.photo_ready.connect(photo._on_ready)
	photo.open_image(pages[0].uri, pages[0].title, pages); await settle(photo)
	photo.set_layout_mode(0); await settle(photo)
	check_page_edges(photo, false)
	photo.set_layout_mode(4); await settle(photo)
	check_page_edges(photo)
	check(photo.archive_mode and photo.gallery.mode == 4 and photo._size == Vector2(220,200), "Archive pages use the same full-resolution composition")
	check(not photo.snapshot().depth_available, "A spread without native registration never exposes conversion of an individual page")
	check(host.requests.slice(-2) == ["comic://test/0", "comic://test/1"], "Only the selected two pages are requested in order")
	photo.set_layout_mode(2); check(photo.gallery.mode == 4, "Archive still rejects unrelated wall layouts")
	photo.navigate(1); await settle(photo)
	check(photo.index == 2 and host.requests.slice(-2) == ["comic://test/2", "comic://test/3"], "Archive turn reads exactly the next spread")
	host.held = true
	photo.navigate(1)
	var old := host.requests.size()
	photo.navigate(-1)
	var latest := host.requests.size()
	host.deliver(old); host.deliver(latest)
	host.held = false
	await settle(photo)
	check(photo.index == 2 and photo._size == Vector2(300,200), "Late archive result cannot replace the latest requested spread")
	host.held = true; photo.navigate(1)
	host.deliver(host.requests.size())
	var until := Time.get_ticks_msec() + 5000
	while photo.magazine.first.is_empty() and Time.get_ticks_msec() < until: await create_timer(.01).timeout
	host.reject = true; host.deliver(host.requests.size())
	check(not photo.loading and photo.error == "Image unavailable" and photo.index == 2, "Failed second page does not accept a mismatched or partial spread")
	check(photo.magazine.first.is_empty(), "Failure releases the waiting first page")
	host.held = false; host.reject = false
	photo.set_layout_mode(0); await settle(photo)
	check(photo._size == Vector2(180,200), "Switching layout after failure loads the requested original")
	photo.close_image()
	check(photo.magazine.first.is_empty() and photo.magazine.single_pages.is_empty(), "Closing an archive clears page buffers and session corrections")

func app_checks() -> void:
	I18n.use("en")
	var app := InputApp.new(); app.settings_path = folder.path_join("app.cfg")
	var config := ConfigFile.new(); config.set_value("appearance","background","dark"); config.save(app.settings_path)
	root.add_child(app); app.set_process(false); I18n.use("en"); await process_frame
	app.photo_active = true; app.player_menu = app.photo_menu
	app.scenery.select("global","morning"); await scenery_ready(app)
	check(app.background.choice == "morning" and app._active_background() == app.background, "Photos use the shared scene")
	var yaw := 180.0
	var brightness := 0.75
	app.scenery._command("adjust",{"mode":"global","key":"background_yaw","value":yaw})
	app.scenery._command("adjust",{"mode":"global","key":"background_brightness","value":brightness})
	app.photo_active = false
	check(app._active_background().choice == "morning" and app.background.yaw == yaw, "The same scene and direction carry over to video")
	config.load(app.settings_path)
	check(config.get_value("appearance","background") == "morning" and not config.has_section("photo_background"), "Photo selection persists only once")
	app.photo_active = true
	app.background.directory = ProjectSettings.globalize_path(folder.path_join("global-backgrounds"))
	var sky := Image.create(512,256,false,Image.FORMAT_RGB8); sky.fill(Color(.2,.4,.7))
	var sky_path := ProjectSettings.globalize_path(folder.path_join("sky_360_2D.png")); sky.save_png(sky_path)
	app.photo.open_image("file://"+sky_path,"sky_360_2D.png"); await settle(app.photo)
	app.photo_menu.visible = true; app.photo_menu.section = 1; app.photo_menu.refresh()
	tap(app.photo_menu,app.photo_menu.SCENERY)
	check(app.scenery_menu.visible and app.scenery_menu.mode=="global","Image settings open the unified scene manager")
	tap(app.scenery_menu,app.scenery_menu.CURRENT); await scenery_ready(app)
	var photo_copy: String=app.background.custom_path
	check(app.background.choice=="custom" and FileAccess.file_exists(photo_copy) and photo_copy!=sky_path,"Image mode uses a persistent private background")
	check(app.background.choice=="custom" and app.photo_active and app.photo.panel.visible,"Import preserves the open image")
	var asset: String=app.scenery.library.bindings.global.id
	app.scenery.import_current(app.photo.background_source(),app.photo.display_name); await scenery_ready(app)
	check(app.scenery.library.assets.size()==1,"Repeated import does not create duplicate backgrounds")
	app.scenery.select("global",asset); await scenery_ready(app)
	check(app.background.custom_path==photo_copy,"The panorama keeps one immutable file")
	app.scenery.select("global","belfast"); await scenery_ready(app)
	check(app.background.choice=="belfast" and FileAccess.file_exists(photo_copy),"Changing scene preserves the imported photo")
	app.scenery_menu.dismiss()
	app.photo_active = true; app.player_menu = app.photo_menu
	app.photo.open_image(entries[0].uri,entries[0].title,entries); await settle(app.photo)
	var menu: Node3D = app.photo_menu; menu.visible = true; menu.section = 0; menu.refresh()
	tap(menu, Menu.PHOTO_LAYOUT)
	check(button(menu, Menu.PHOTO_LAYOUT_BASE + 4).rect.position.x > button(menu, Menu.PHOTO_LAYOUT_BASE).rect.position.x and button(menu, Menu.PHOTO_LAYOUT_BASE + 4).rect.position.x < button(menu, Menu.PHOTO_LAYOUT_BASE + 1).rect.position.x, "Magazine follows Single image in the picker")
	tap(menu, Menu.PHOTO_LAYOUT_BASE + 4)
	check(menu._magazine_order_open and app.photo.gallery.mode == 4, "Magazine switches layouts immediately and offers reading-order adjustment")
	check(button(menu, Menu.PHOTO_MAGAZINE_ORDER).base_color == menu.SELECTED, "Default left-to-right preference is selected")
	tap(menu, Menu.PHOTO_MAGAZINE_ORDER + 1); await settle(app.photo)
	check(app.photo.magazine.active(), "Real ray activation enters magazine mode")
	check(app.photo.magazine.right_to_left and app.photo._texture.get_image().get_pixel(30,100).b > .9, "Reading-order selection controls the actual composed pages")
	await magazine_mode_checks(app)
	config.load(app.settings_path)
	check(config.get_value("photo_screen", "magazine_rtl", false), "Reading order is saved as a global photo preference")
	menu.refresh()
	check(menu.find_children("*","Label3D",true,false).any(func(label):return label.text == "Magazine / Comics · Right to left"), "Magazine caption always shows the selected reading order")
	tap(menu, Menu.PHOTO_LAYOUT); tap(menu, Menu.PHOTO_LAYOUT_BASE)
	await settle(app.photo)
	tap(menu, Menu.PHOTO_LAYOUT); tap(menu, Menu.PHOTO_LAYOUT_BASE + 4)
	check(button(menu, Menu.PHOTO_MAGAZINE_ORDER + 1).base_color == menu.SELECTED, "Reopening the second-stage picker inherits the saved reading habit")
	check(menu.navigate_back() and not menu._magazine_order_open and menu._layout_open, "Back from reading order returns to layouts without changing the preference")
	check(menu.navigate_back(), "Close layouts before repeated single-to-magazine transitions")
	await single_to_magazine_checks(app, "Photo album")
	tap(menu, Menu.PHOTO_LAYOUT)
	tap(menu, Menu.PHOTO_LAYOUT_BASE + 4); tap(menu, Menu.PHOTO_MAGAZINE_ORDER); await settle(app.photo)
	check(not app.photo.magazine.right_to_left and app.photo._texture.get_image().get_pixel(30,100).r > .9, "Explicit left-to-right selection replaces the saved preference")
	app._on_photo_action("photo_magazine_rtl"); await settle(app.photo)
	app.favorites.protected = true
	app.favorites.entries[app.favorites.key_for(entries[1].uri)] = {"uri":entries[1].uri}
	var open_page := int(app.photo.index)
	app.photo.pending_index = 4
	app.favorites.lock()
	app._on_favorites_lock_changed()
	check(app.favorites.list_favorites().is_empty() and app.photo.index == open_page and app.photo.pending_index == 4 and app.photo.magazine.active(), "Locking the list leaves an open magazine and pending turn intact")
	app.photo.pending_index = -1
	app.favorites.protected = false; app.favorites.locked = false
	menu.dismiss(); app.recent_menu.dismiss(); app.photo_magazine_controls.sync(); tap(app.photo_magazine_controls, 2); await settle(app.photo)
	check(app.photo.magazine.single(0), "Real ray activation toggles standalone page")
	await inline_checks(app)
	menu.visible=true; menu.refresh(); tap(menu,menu.SCENERY)
	check(app.scenery_menu.visible and not menu.visible,"Shared footer opens a standalone scene surface")
	scene_card(app,"night"); await scenery_ready(app)
	check(app.background.choice=="night" and app.background._builtin.get_size()==Vector2(6000,3000),"Shared picker selects the original night panorama")
	check(app.scenery_menu.find_children("*","Label3D",true,false).any(func(label): return label.text.contains("ESO/S. Brunier")),"Night picker visibly credits its source")
	tap(app.scenery_menu,app.scenery_menu.ADJUST)
	check(app.scenery_menu.choices.targets.values().any(func(item): return item.get("key","")=="background_yaw"),"Image panorama retains direction controls")
	app.scenery._command("adjust",{"mode":"global","key":"background_yaw","value":45})
	app.scenery._command("adjust",{"mode":"global","key":"background_brightness","value":.75})
	var night_saved:=ConfigFile.new(); night_saved.load(app.settings_path)
	check(night_saved.get_value("appearance","background")=="night" and night_saved.get_value("appearance","background_yaw")==45,"Mode choice and direction persist")
	app.scenery._command("adjust",{"mode":"global","key":"background_yaw","value":yaw})
	app.scenery._command("adjust",{"mode":"global","key":"background_brightness","value":brightness})
	app.scenery_menu.navigate_back(); scene_card(app,"dark"); await scenery_ready(app)
	check(app.background.choice=="dark","Ray selects shared dark background")
	app.scenery_menu.dismiss()
	app.photo.archive_mode = true; menu._layout_open = true; menu.refresh()
	check(not button(menu, Menu.PHOTO_LAYOUT_BASE + 4).is_empty() and button(menu, Menu.PHOTO_LAYOUT_BASE + 2).is_empty(), "Archive picker contains Single and Magazine")
	app.photo.archive_mode = false
	app.photo.set_layout_mode(2); app.photo.gallery.set_wall_rows(3); menu._layout_open = false; menu.refresh()
	check(menu.find_children("*","Label3D",true,false).any(func(label):return label.text == "Photo wall · 3 rows"), "Current wall rows are visible without opening the picker")
	var top := [107,100,108,Menu.FAVORITE,Menu.PHOTO_SHUFFLE]
	for i in range(1,top.size()):
		check(is_equal_approx(button(menu,top[i]).node.position.x-button(menu,top[i-1]).node.position.x,.14), "Top actions and conditional batch button use equal spacing")
	app.photo.close_image(); app.free(); await process_frame
	var restored := Main.new(); restored.settings_path = folder.path_join("app.cfg"); root.add_child(restored); restored.set_process(false)
	check(restored.background.choice == "dark" and restored.background.yaw == yaw, "Photo scenery survives a fresh application instance")
	check(restored.photo.magazine.right_to_left, "Global reading habit survives a fresh application instance")
	await archive_checks(restored.photo)
	check(restored.photo.magazine.right_to_left, "Archive changes and session cleanup preserve the global reading habit")
	restored.free(); await process_frame
	config.load(app_settings_path())
	config.set_value("photo_background","background","cinema"); config.save(app_settings_path())
	var invalid := Main.new(); invalid.settings_path = app_settings_path(); root.add_child(invalid); invalid.set_process(false)
	await process_frame # Let deferred child attachments finish before freeing the app.
	check(invalid.background.choice == "dark", "An old image choice cannot override the shared scene after restart")
	invalid.free(); await process_frame

func magazine_mode_checks(app: Node3D) -> void:
	var menu: Node3D = app.photo_menu
	var original: String = menu.ui_prefs.layout
	var last: Dictionary = app.photo.last_mode.duplicate()
	var saved: Dictionary = app.photo.mode_memory.lookup(entries[0].uri)
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		menu.refresh(); tap(menu, Menu.MODE)
		check(button(menu, Menu.MODE_PROJECTION).is_empty() and button(menu, Menu.MODE_REUSE).is_empty(), "Magazine omits global photo controls")
		tap(menu, Menu.MODE_STEREO + 1); await settle(app.photo)
		check(app.photo.stereo_sbs and not app.photo.top_bottom and app.photo.magazine.count(0) == 2, layout + " SBS reopens both pages")
		menu.refresh(); tap(menu, Menu.MODE_STEREO + 2)
		check(app.photo.swap_eyes and app.photo.material.get_shader_parameter("swap_eyes"), layout + " swaps eyes without swapping page order")
		tap(menu, Menu.MODE_STEREO + 2)
		tap(menu, Menu.MODE_STEREO + 4); await settle(app.photo)
		check(app.photo.stereo_sbs and app.photo.top_bottom and not app.photo.swap_eyes, layout + " TB uses the existing photo projection")
		menu.refresh(); tap(menu, Menu.MODE_STEREO); await settle(app.photo)
		check(not app.photo.stereo_sbs and app.photo._size == Vector2(220,200), layout + " returns to the 2D spread")
		menu.refresh(); tap(menu, Menu.MODE)
	menu.ui_prefs.layout = original
	check(app.photo.last_mode == last and app.photo.mode_memory.lookup(entries[0].uri) == saved, "Spread controls leave per-photo and last mode memory untouched")

func app_settings_path() -> String:
	return folder.path_join("app.cfg")

func check_row_placement(app: Node3D) -> void:
	var controls: Node3D = app.photo_magazine_controls
	var eye: Vector3 = app.xr_camera.global_position
	var edge: Vector3 = Vector3.UP * controls.DIAMETER * 0.5
	var span := rad_to_deg((controls.to_global(edge) - eye).angle_to(controls.to_global(-edge) - eye))
	check(absf(span - controls.ANGLE_DEGREES) < 0.06, "Magazine buttons keep their angular size at any zoom and distance")
	var bottom := INF
	for corner in 4:
		var point: Vector3 = app.photo.panel.to_global(app.photo.screen_corner(corner))
		bottom = minf(bottom, controls.to_local(point).y)
	check(absf(bottom + controls.ROW_OFFSET.y) < 0.005, "The controls stay one row gap below the lower image edge")

func inline_checks(app: Node3D) -> void:
	var controls: Node3D = app.photo_magazine_controls
	controls.set_process(false); wake_controls(controls)
	check(controls.visible and not app.photo_menu.visible, "Magazine controls are available without summoning the main menu")
	check(app.menu_composition.menus.has(controls) and controls.get_meta("menu_companion",false), "Inline controls share the native high-resolution menu pool")
	check(not button(controls,0).enabled, "First image cannot shift to a previous pairing")
	check_row_placement(app)
	app.photo.set_screen_scale(2.0); controls.sync()
	check_row_placement(app)
	var far_pose := Transform3D(Basis.from_euler(Vector3(.12,.3,.15)),Vector3(1,.4,-12))
	app.photo.set_flat_world_pose(far_pose); controls.sync()
	check_row_placement(app)
	var target: Vector3 = button(controls,1).node.global_position
	var ray := [app.xr_camera.global_position,(target-app.xr_camera.global_position).normalized()]
	app.test_rays = {"right_hand":ray}
	check(app._active_menu() == controls, "The actual main input router reserves distant inline button hits")
	app.photo_hands.owners = {"right_hand":{}}; controls.sync()
	check(controls.input_menu() == null and controls.visible, "Moving the photo keeps the row visible without stealing gesture input")
	app.photo_hands.owners.clear(); controls.sync()
	app.photo_menu.visible = true; app.photo_menu.online.hand = "left_hand"
	check(app._active_menu() == app.photo_menu, "An existing menu pointer capture takes priority over floating actions")
	app.photo_menu.online.hand = ""; app.photo_menu.dismiss(); wake_controls(controls)
	app.test_rays = {"right_hand":ray}
	check(not controls.press_pointer("left_hand",Vector3.ZERO,Vector3.UP,true), "The other hand cannot activate stale hover")
	check(app._update_menu_pointer("right_hand",true), "Main trigger routing activates the distant next-pair button")
	await settle(app.photo); wake_controls(controls)
	check(app.photo.index == 1, "Next pairing shifts by one original image")
	tap(controls,0); await settle(app.photo); wake_controls(controls)
	check(app.photo.index == 0, "Previous pairing shifts back by one original image")
	var single_button := button(controls,2)
	controls.update_pointer("right_hand",single_button.node.to_global(Vector3(0,0,1)),-controls.global_basis.z,true)
	check(controls._tooltip != null and controls._tooltip.visible, "Hover exposes the action tooltip without opening the menu")
	var label: Label3D = controls._tooltip.get_child(0)
	check(label.font_size == controls.TEXT_BODY*2 and is_equal_approx(label.pixel_size, controls.TEXT_PIXEL_SIZE), "Tooltip retains the shared 2x text rasterization")
	var icons: Array = single_button.node.find_children("*","MeshInstance3D",true,false)
	check(icons.any(func(icon):return icon.material_override is StandardMaterial3D and icon.material_override.albedo_texture.get_width()==256), "Action icons use a 256px vector raster")
	app.puzzle_game._sync_mode()
	var puzzle_enabled: bool = app.puzzle_game.mode_enabled
	app.puzzle_game.mode_enabled = true; app.puzzle_game._update_photo_entry()
	var entry: Node3D = app.puzzle_game.photo_entry
	check(entry.visible and controls.to_local(entry.global_position).y < controls._tooltip.position.y - controls._tooltip.mesh.size.y*.5, "Optional puzzle entry remains below the magazine row and tooltip")
	check(not entry.ray_hit(app.xr_camera.global_position,(entry.global_position-app.xr_camera.global_position).normalized()).is_empty(), "Moving the optional puzzle entry with the distant image retains its ray reach")
	app.puzzle_game.mode_enabled = puzzle_enabled; app.puzzle_game._update_photo_entry()
	app.photo.loading = true; controls.sync()
	check(controls._buttons.all(func(b):return not b.enabled), "All adjustments disable during an in-flight decode")
	app.photo.loading = false
	app.test_rays.clear(); controls.sync()
	check(controls.input_menu() == null, "Unrelated rays leave photo gestures available")
	app.recent_menu.visible = true; controls.sync()
	check(not controls.visible, "Library modal hides attached controls")
	app.recent_menu.dismiss(); app.photo_active = false; controls.sync()
	check(not controls.visible, "Inline controls cannot leak into video mode")
	app.photo_active = true; app.photo.set_screen_scale(1.0)
	app.photo.set_flat_world_pose(Transform3D(Basis.IDENTITY,Vector3(0,0,-2)))
	controls.sync(); controls.set_process(true)

func reading_preference_checks() -> void:
	var path := folder.path_join("reading-settings.cfg")
	var config := ConfigFile.new()
	config.set_value("photo_screen", "layout", 2); config.save(path)
	var app := Main.new(); app.settings_path = path; root.add_child(app); app.set_process(false)
	app.photo_active = true; app.player_menu = app.photo_menu; app.photo.auto_depth = false
	var host := Host.new()
	for entry in entries: host.paths.append(str(entry.uri).trim_prefix("file://"))
	app.photo.platform = host; host.photo_ready.connect(app.photo._on_ready)
	var pages: Array[Dictionary] = []
	for i in entries.size(): pages.append({"uri":"comic://first/%d" % i,"title":"%d.png" % i,"kind":"image"})
	app.photo.open_image(pages[0].uri,pages[0].title,pages); await settle(app.photo)
	check(app.photo.gallery.mode == 0, "First container read migrates unsupported photo-wall preference to single page")
	await single_to_magazine_checks(app, "Comic archive")
	app._on_photo_action("photo_magazine_rtl"); await settle(app.photo)
	config.load(path)
	check(config.get_value("photo_screen","reading_layout",-1) == 4 and config.get_value("photo_screen","layout",-1) == 2, "Magazine selection immediately saves reading mode without overwriting the ordinary wall")
	app.photo.open_image(pages[2].uri,pages[2].title,pages); await settle(app.photo)
	check(app.photo.gallery.mode == 4 and app.photo.snapshot().magazine_pages == 2, "Selecting another page from the archive browser retains magazine mode")
	app.photo.close_image(); app._save_photo_adjustments()
	check(app.photo.gallery.mode == 2 and app.photo.reading_layout == 4, "Closing restores ordinary photos but keeps the reading preference")
	app.free(); await process_frame
	app = Main.new(); app.settings_path = path; root.add_child(app); app.set_process(false)
	app.photo_active = true; app.player_menu = app.photo_menu; app.photo.auto_depth = false
	app.photo.platform = host; host.photo_ready.connect(app.photo._on_ready)
	check(app.photo.gallery.mode == 2 and app.photo.reading_layout == 4 and app.photo.magazine.right_to_left, "Fresh application restores ordinary layout, reading mode and reading direction independently")
	for page in pages: page.uri = str(page.uri).replace("comic://first/", "pdfpage://second/")
	app.photo.open_image(pages[0].uri,pages[0].title,pages); await settle(app.photo)
	check(app.photo.gallery.mode == 4 and app.photo._size == Vector2(220,200), "A different PDF inherits the saved archive mode and actually composes two pages")
	check_page_edges(app.photo)
	await single_to_magazine_checks(app, "PDF magazine")
	app._on_photo_action("photo_layout_0"); await settle(app.photo)
	check_page_edges(app.photo, false)
	config.load(path)
	check(config.get_value("photo_screen","reading_layout",-1) == 0 and config.get_value("photo_screen","layout",-1) == 2, "Selecting single-page PDF mode persists immediately without changing ordinary photos")
	app.photo.close_image(); app._on_photo_action("photo_magazine_ltr")
	config.load(path)
	check(config.get_value("photo_screen","reading_layout",-1) == 0 and config.get_value("photo_screen","layout",-1) == 4, "Changing ordinary photos to magazine cannot overwrite the saved single-page reading mode")
	app.free(); await process_frame
	app = Main.new(); app.settings_path = path; root.add_child(app); app.set_process(false)
	app.photo_active = true; app.photo.auto_depth = false
	app.photo.platform = host; host.photo_ready.connect(app.photo._on_ready)
	for page in pages: page.uri = str(page.uri).replace("pdfpage://second/", "comic://third/")
	app.photo.open_image(pages[0].uri,pages[0].title,pages); await settle(app.photo)
	check(app.photo.gallery.mode == 0 and app.photo._size == Vector2(100,200), "After restart, a new archive inherits the PDF's single-page choice instead of the ordinary magazine layout")
	app.photo.close_image()
	check(app.photo.gallery.mode == 4, "Leaving the reader still restores ordinary magazine mode")
	app.photo.open_image(pages[0].uri,pages[0].title,pages); await settle(app.photo)
	app._on_photo_action("photo_magazine_ltr"); await settle(app.photo)
	app.photo.platform = null
	app._on_library_chosen(entries[0].uri, entries[0].title, {"projection":"flat", "layout":0})
	await settle(app.photo); app._save_photo_adjustments()
	check(not app.photo.archive_mode and app.photo.gallery.mode == 0 and app.photo.reading_layout == 4, "Opening a retained ordinary image does not mistake its forced single layout for a reading preference")
	app.photo.platform = host
	app.photo.open_image(pages[0].uri,pages[0].title,pages); await settle(app.photo)
	app.photo.platform = null
	app._open_online_panorama({"uri":entries[0].uri,"title":entries[0].title},false)
	await settle(app.photo); app._save_photo_adjustments()
	check(not app.photo.archive_mode and app.photo.reading_layout == 4, "Online photo single-view initialization preserves the container reading mode")
	app.free(); await process_frame
	var legacy := Photo.new(); root.add_child(legacy)
	config = ConfigFile.new(); config.set_value("photo_screen","layout",4)
	legacy.restore_view_settings(config); legacy.platform = host
	legacy.open_image(pages[0].uri,pages[0].title,pages)
	check(legacy.gallery.mode == 4, "Older settings without a reading key inherit an existing magazine preference")
	legacy.close_image(); config.set_value("photo_screen","reading_layout",2); config.set_value("photo_screen","layout",3)
	legacy.restore_view_settings(config); legacy.open_image(pages[0].uri,pages[0].title,pages)
	check(legacy.gallery.mode == 0, "Invalid saved reading layouts cannot enter wall or memories inside a container")
	legacy.close_image(); legacy.free(); await process_frame

func worker_ownership_checks() -> void:
	# A scaled page can have an odd width, even with two equally wide input eyes.
	var a := Image.create(100, 120, false, Image.FORMAT_RGB8)
	var b := Image.create(144, 160, false, Image.FORMAT_RGB8)
	a.fill(Color.RED); b.fill(Color.BLUE)
	var spread := Photo.Magazine.compose(a, b, false, 1)
	var seam := a.get_width() / 2
	check(a.get_width() % 2 == 0 and spread.get_width() == 276, "Resized SBS pages have equal eye widths")
	for eye in 2:
		var x := eye * spread.get_width() / 2 + seam
		check(spread.get_pixel(x - 1, 80) == Color.RED and spread.get_pixel(x, 80) == Color.BLUE, "No gap or drift at either eye's page seam")
	var upper := Image.create(80, 240, false, Image.FORMAT_RGB8)
	upper.fill(Color.RED); upper.fill_rect(Rect2i(0, 120, 80, 120), Color.GREEN)
	var lower := Image.create(100, 240, false, Image.FORMAT_RGB8)
	lower.fill(Color.BLUE); lower.fill_rect(Rect2i(0, 120, 100, 120), Color.YELLOW)
	var stacked := Photo.Magazine.compose(upper, lower, true, 2)
	check(stacked.get_pixel(20, 60) == Color.BLUE and stacked.get_pixel(150, 60) == Color.RED
		and stacked.get_pixel(20, 180) == Color.YELLOW and stacked.get_pixel(150, 180) == Color.GREEN,
		"Top-bottom pages reverse reading order in both eyes")
	var first := Image.create(320,600,false,Image.FORMAT_RGBA8)
	first.fill(Color(.2,.3,.6)); first.generate_mipmaps()
	var second := Image.create(800,1000,false,Image.FORMAT_RGBA8); second.fill(Color(.7,.3,.2))
	var path := ProjectSettings.globalize_path(folder).path_join("ownership-second.jpg"); second.save_jpg(path)
	var before := first.get_data()
	var job := {"id":1,"serial":1,"index":0,"info":{"path":path},"magazine_first":{"image":first,"info":{}}}
	var thread := Thread.new(); thread.start(Photo._decode.bind(job))
	while thread.is_alive(): await process_frame
	var result: Dictionary = thread.wait_to_finish()
	check(result.has("image") and result.image.get_width()>1000,"The production worker creates the joined spread")
	check(first.get_size()==Vector2i(320,600) and first.has_mipmaps() and first.get_data()==before,
		"A cached first page remains immutable while its worker composes another spread")
	check(is_equal_approx(result.comic_rects[0].size.x,533.0/1333.0),"Comic hit rectangles use the worker's resized first page")
