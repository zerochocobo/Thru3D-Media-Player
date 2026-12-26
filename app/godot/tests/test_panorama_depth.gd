extends SceneTree
## 360 panorama 2D->3D (2026-12-05): which pictures take the panorama route, its payload, and that a
## panorama pair and a flat pair never stand in for each other.
const Photo := preload("res://scripts/photo_display.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const DepthPosition := preload("res://scripts/depth_position.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

class FakePlatform extends Object:
	var panorama: Array = []
	var flat: Array = []
	var gpu := true
	var cold := false
	func panorama_3d_supported() -> bool: return gpu
	func panorama_3d_cold() -> bool: return cold
	func prepare_panorama_3d(id: int, strength: float) -> bool:
		panorama.append([id, strength]); return true
	func prepare_photo_3d(id: int, strength: float, convergence: float, rotation: int) -> bool:
		flat.append([id, strength, convergence, rotation]); return true
	func cancel_photo(_id: int) -> void: pass
	func release_photo(_id: int) -> void: pass

class Bare extends FakePlatform:
	var backend := ""
	func panorama_3d_backend() -> String: return backend

## Where the model is a download: asked for once, fetched, then the picture that asked is converted.
func downloaded() -> void:
	const Model := preload("res://scripts/panorama_model.gd")
	const Packs := preload("res://tests/test_listening_packs.gd")
	check(Model.catalog.keys() == ["opencl", "vulkan"] and Model.catalog.values().all(func(file): return str(file.file).contains(str(file.sha256).left(12))), "One file for each GPU runtime")
	var folder := OS.get_user_data_dir().path_join("panorama-test-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(folder)
	var body := "model".to_utf8_buffer(); var name := "pano-test.mnn"
	var original := Model.catalog
	Model.catalog = {"vulkan": {"file": name, "bytes": body.size(), "sha256": body_hash(body)}}
	var photo := Photo.new(); root.add_child(photo); photo.set_process(false)
	var platform := Bare.new(); photo.platform = platform
	photo.panorama_model.directory = folder
	photo.queue = [{"uri":"file:///pano.jpg"}]; photo.index = 0
	photo._display_request = 7; photo._request = 7; photo._size = Vector2(8192, 4096); photo._metadata = {}; photo.geometry = 3
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	menu.state_provider = func(): return photo.snapshot().merged({"has_image": true, "loading": false}, true)
	var asked := []
	menu.action_requested.connect(func(action): asked.append(action))
	menu.toggle()
	menu._activate(Menu.PHOTO_DEPTH)
	check(not menu._confirm_detail and not photo.set_depth(true) and photo.panorama_depth(), "Nothing to ask before the GPU is known")
	platform.backend = "vulkan"; menu.refresh()
	check(photo.panorama_download() == {"state": "", "size": 1, "percent": 0}, "It is missing")
	menu._activate(Menu.PHOTO_DEPTH)
	check(menu._confirm_detail and menu._photo_status().contains("1 MB") and asked.is_empty() and platform.panorama.is_empty(), "The 3D button asks first")
	menu._activate(Menu.PHOTO_SPLAT_CANCEL)
	check(not menu._confirm_detail and asked.is_empty(), "No is no")
	menu._activate(Menu.PHOTO_DEPTH); menu._activate(Menu.PHOTO_SPLAT_CONFIRM)
	check(asked == ["photo_panorama_download"] and not menu._confirm_detail, "The checkmark asks for it")
	# Lying complete in the folder's partial file: the downloader only has to check it.
	FileAccess.open(folder.path_join(name + ".partial"), FileAccess.WRITE).store_buffer(body)
	photo.panorama_model.sites = [["127.0.0.1", 9, false, "/"]]
	check(photo.fetch_panorama_model() and photo.panorama_model.waiting == 7, "Fetching for this picture")
	menu.refresh()
	check(menu._depth_preparing() and menu._photo_status().contains("%") and menu._buttons.any(func(button): return button.target == Menu.PHOTO_SPLAT_CANCEL), "Progress and a way to stop")
	menu._activate(Menu.PHOTO_SPLAT_CANCEL)
	check(asked.back() == "photo_panorama_cancel", "Stopping is passed on")
	for i in 600:
		if photo.panorama_model.state() != "loading": break
		await process_frame
	check(photo.panorama_model.state() == "ready", "It arrived")
	photo._tick_panorama_model()
	check(platform.panorama.size() == 1 and platform.panorama[0][0] == 7 and photo.depth_requested, "The picture that asked is converted by itself")
	menu.refresh()
	check(not menu._panorama_missing(menu._state), "The menu goes back to the 3D strength")
	photo.set_depth(false); platform.panorama.clear()
	photo.panorama_model.waiting = 5; photo._tick_panorama_model()
	check(platform.panorama.is_empty() and photo.panorama_model.waiting == 0, "Another picture is not converted")
	DirAccess.remove_absolute(folder.path_join(name))
	photo.panorama_model.waiting = 7; photo.panorama_model.states[Model.ID] = {"state": "failed", "error": "Not enough storage"}
	photo._tick_panorama_model()
	check(photo.depth_error == "Not enough storage" and not photo.depth_requested, "A failure is said")
	menu.queue_free(); photo.free(); platform.free()
	Model.catalog = original
	Packs.erase(folder)

func body_hash(body: PackedByteArray) -> String:
	var hash := HashingContext.new(); hash.start(HashingContext.HASH_SHA256); hash.update(body)
	return hash.finish().hex_encode()

func map_stub() -> Image: return Image.create(4, 4, false, Image.FORMAT_RF)
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var photo := Photo.new(); root.add_child(photo); photo.set_process(false)
	var platform := FakePlatform.new()
	photo.platform = platform
	photo.queue = [{"uri":"file:///pano.jpg"}]; photo.index = 0
	photo._display_request = 7; photo._request = 7
	photo._size = Vector2(8192, 4096); photo._metadata = {}
	photo.geometry = 3

	check(photo.panorama_depth() and photo._depth_geometry(), "A 2:1 picture shown as 360 takes the panorama route")
	check(photo.snapshot().get("depth_panorama", false) and photo.snapshot().get("depth_available", false), "The menu sees 3D available on a 360 picture")
	check(not photo.snapshot().get("depth_cold", true), "A prepared model is not cold")
	platform.cold = true
	check(photo.snapshot().get("depth_cold", false), "The menu learns that the first conversion compiles the model")
	platform.cold = false
	photo._size = Vector2(6000, 2000)
	check(not photo.panorama_depth() and not photo._depth_geometry(), "A partial panorama (3:1) has no 3D")
	photo._size = Vector2(8192, 4096)
	photo._metadata = {"FullPanoWidthPixels": 8192, "FullPanoHeightPixels": 8192, "CroppedAreaImageWidthPixels": 8192, "CroppedAreaImageHeightPixels": 4096, "CroppedAreaTopPixels": 2048}
	check(not photo.panorama_depth(), "A cropped sphere (not the whole picture) has no 3D")
	photo._metadata = {"native_stereo": true}
	check(not photo.panorama_depth(), "A picture with its own eyes is not converted")
	photo._metadata = {}
	photo.stereo_sbs = true
	check(not photo.panorama_depth(), "A side-by-side 360 picture is not converted")
	photo.stereo_sbs = false
	for value in [1, 2]:
		photo.geometry = value
		check(not photo.panorama_depth() and not photo._depth_geometry(), "No panorama 3D in VR180 / fisheye: %d" % value)
	photo.geometry = 0
	check(not photo.panorama_depth() and photo._depth_geometry(), "Flat pictures keep the photo model")
	photo.geometry = 3
	var bare := Photo.new(); bare._size = Vector2(8192, 4096); bare.geometry = 3
	check(not bare.panorama_depth(), "No panorama route without the plugin method")
	platform.gpu = false
	check(not photo.panorama_depth() and not photo.snapshot().get("depth_available", true), "No 3D button on a headset without the panorama GPU path")
	platform.gpu = true
	bare.free()

	# Turning it on asks for the panorama model; automatic 3D for flat pictures stays as it was.
	photo.auto_depth = false
	check(photo.set_depth(true), "3D turns on for a whole-sphere picture")
	check(is_equal_approx(platform.panorama[0][1],0.25) and photo.snapshot().depth_strength==0.25, "First panorama conversion and slider use 25 percent")
	var settings := ConfigFile.new()
	settings.set_value("photo","depth_strength",2.0)
	check(photo.DepthStrength.load_panorama(settings)==0.25, "An existing boosted flat preference never seeds the panorama")
	settings.set_value("photo","panorama_depth_strength",0.42)
	check(is_equal_approx(photo.DepthStrength.load_panorama(settings),0.42) and photo.DepthStrength.load_preference(settings,true)==2.0,"Both strengths reload independently")
	check(platform.panorama.size() == 1 and platform.panorama[0][0] == 7 and platform.flat.is_empty(), "The panorama model is asked, not the photo model")
	check(not photo.auto_depth, "Panorama 3D does not switch on automatic flat 3D")
	check(not photo.current_lock().depth, "The mode lock does not carry panorama 3D to other pictures")
	check(not photo._prepare_depth(7, true), "No background panorama work")
	var flat_strength := photo.depth_strength
	check(photo.set_depth_strength(0.42) and is_equal_approx(photo.shown_depth_strength(), 0.42), "Adjusting the 360 slider updates the panorama preference")
	check(photo.depth_strength == flat_strength and photo._prepare_depth(7) and is_equal_approx(platform.panorama.back()[1], 0.42), "Rebuilding uses the adjusted panorama strength and preserves the flat strength")

	# Pairs: a panorama pair matches on strength only, and only while the picture is shown as 360.
	var pano := {"strength": photo.panorama_strength, "convergence": 0.9, "fill": "stretch", "panorama": true}
	check(photo._pair_matches(pano), "Panorama pairs ignore the flat screen plane and fill")
	pano.strength = photo.panorama_strength + 0.5
	check(not photo._pair_matches(pano), "A panorama pair of another strength is rebuilt")
	pano.strength = photo.panorama_strength
	photo.geometry = 0
	check(not photo._pair_matches(pano), "A panorama pair is never shown flat")
	photo.geometry = 3
	var flat := {"strength": photo.depth_strength, "convergence": DepthPosition.convergence(photo.depth_position), "fill": photo.fill_mode,
		"steady": photo.edge_steady and photo.fill_mode == "stretch"}
	check(not photo._pair_matches(flat), "A flat pair is never wrapped round the sphere")
	# The next picture loads while the panorama is still on screen: its own (flat) pair is its own business.
	check(photo._pair_matches(flat, 1) and not photo._pair_matches(pano, 1), "A loading picture is not judged by the projection it replaces")
	check(photo._valid_cached_depth(flat.merged({"image": map_stub(), "stereo_image": map_stub(), "rotation": 0}), 1), "Its flat pair can present it")

	# Payload: 1036x518 map, its own strategy, carried "panorama" flag.
	var path := "user://panorama_depth_%d.bin" % Time.get_ticks_usec()
	var map := Image.create(1036, 518, false, Image.FORMAT_RF); map.fill(Color(.5, 0, 0))
	FileAccess.open(path, FileAccess.WRITE).store_buffer(map.get_data())
	var pair_path := path + ".rgba"
	var pair := Image.create(64, 16, false, Image.FORMAT_RGBA8); pair.fill(Color.BLUE)
	FileAccess.open(pair_path, FileAccess.WRITE).store_buffer(pair.get_data())
	var payload := {"state":"ready", "panorama":true, "width":1036, "height":518, "path":path, "rect":[0,0,1,1], "depth_model":"panorama",
		"stereo_path":pair_path, "stereo_width":64, "stereo_height":16, "stereo_strength":1.0, "stereo_strategy":"panorama_ods", "stereo_rotation":0}
	var decoded := Photo._read_depth(JSON.stringify(payload))
	check(not decoded.is_empty() and decoded.get("panorama", false) and decoded.image.get_size() == Vector2i(1036, 518), "Read the panorama map")
	check(decoded.has("stereo_image") and decoded.stereo_image.get_size() == Vector2i(64, 16), "Read the panorama pair")
	var wrong := payload.duplicate(true); wrong.stereo_strategy = "video_soft_shift_gpu"
	check(Photo._read_depth(JSON.stringify(wrong)).is_empty(), "A panorama payload needs its own pair strategy")
	wrong = payload.duplicate(true); wrong.erase("panorama")
	check(Photo._read_depth(JSON.stringify(wrong)).is_empty(), "A 1036x518 map is only a panorama map")
	wrong = payload.duplicate(true); wrong.width = 518
	check(Photo._read_depth(JSON.stringify(wrong)).is_empty(), "A panorama map has the panorama model's size")
	DirAccess.remove_absolute(path); DirAccess.remove_absolute(pair_path)

	# The bottom bar offers the 3D button on a whole-sphere picture only.
	var menu := Menu.new(); root.add_child(menu)
	var shown := {"has_image": true, "loading": false, "geometry": 3, "depth_panorama": true, "depth_available": true}
	menu.state_provider = func(): return shown
	menu.toggle()
	var depth_buttons := func(): return menu._buttons.filter(func(b): return b.target == Menu.PHOTO_DEPTH)
	check(depth_buttons.call().size() == 1 and depth_buttons.call()[0].enabled, "3D button on a whole-sphere picture")
	check(menu._depth_busy != null and not menu._depth_busy.visible, "No busy ring before 3D is asked for")
	shown.depth_requested = true; shown.depth_cold = true; menu.refresh()
	check(menu._depth_busy.visible, "A busy ring turns round the 3D icon while the pair is made")
	check(menu._photo_status() == I18n.t("First use: preparing the model"), "The first conversion says it prepares the model")
	shown.depth_cold = false; menu.refresh()
	check(menu._photo_status() == I18n.t("Preparing 3D"), "Later conversions say Preparing 3D")
	shown.depth_enabled = true; menu.refresh()
	check(not menu._depth_busy.visible and menu._photo_status() == I18n.t("3D on"), "The ring stops once the pair is shown")
	shown.depth_enabled = false; shown.depth_error = "3D unavailable"; menu.refresh()
	check(not menu._depth_busy.visible and menu._photo_status() == I18n.t("3D unavailable"), "A failed panorama conversion says so")
	shown.erase("depth_requested"); shown.erase("depth_error"); shown.erase("depth_enabled"); shown.erase("depth_cold")
	shown.depth_panorama = false; shown.depth_available = false; menu.refresh()
	check(depth_buttons.call().is_empty(), "No 3D button on other 360 pictures")
	menu.queue_free()
	photo.free(); platform.free()
	await downloaded()
	for failure in failures: push_error(failure)
	print("Panorama depth: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
