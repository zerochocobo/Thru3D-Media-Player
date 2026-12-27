extends SceneTree
const Core := preload("res://tests/test_video_pip.gd")
const Surface := preload("res://tests/test_video_pip_compositor.gd").Surface
const Library := preload("res://scripts/puzzle/puzzle_library_menu.gd")
var checks := 0
var failures: Array[String] = []
class Host extends RefCounted:
	signal pip_image_ready(id: int, payload: String)
	var serial := 0
	var released: Array = []
	var cancelled: Array = []
	var uris: Array = []
	func open_pip_image(uri: String) -> int: serial += 1; uris.append(uri); return serial
	func cancel_pip_image(id: int) -> void: cancelled.append(id)
	func release_pip_image(id: int) -> void: released.append(id)
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)
func ray_to(window: Node3D, point: Vector2) -> Array:
	return [window.to_global(Vector3(point.x,point.y,0.8)), -window.global_basis.z]
func trim(pip: RefCounted, window: Node3D, edge: int, fraction: float) -> void:
	var point: Vector2 = window.edge_point(edge)
	var anchor: Vector3 = window.to_global(Vector3(-point.x, -point.y, 0))
	var before: Vector2 = window.size
	var rect: Rect2 = window.image_rect
	var axis := 1 if edge < 2 else 0
	var head := Transform3D.IDENTITY
	var travel := -point * 2 * fraction / rect.size[axis]
	travel[1 - axis] = 0.06 # Sliding along the edge must have no effect.
	var ray := ray_to(window, point + travel)
	check(pip.press("left_hand", "trigger_click", ray_to(window,point), head, head, true) and pip.resize.get("edge") == edge and pip.movement.capture.is_empty(), "Edge pinch takes priority over moving the window")
	pip.update_input({"left_hand":ray},{},head,1000)
	pip.update_input({"left_hand":ray},{},head,1010)
	check(window._resize_active == 4 + edge and window._resize_handles[4 + edge].halo.visible, "The grabbed edge stays highlighted")
	check(pip.release("left_hand","trigger_click"), "The same hand releases the crop")
	var opposite: Vector2 = -window.edge_point(edge)
	check(window.to_global(Vector3(opposite.x,opposite.y,0)).distance_to(anchor) < 0.0001, "Trimming keeps the opposite edge fixed")
	check(is_equal_approx(window.size[1-axis], before[1-axis]) and (window.size / window.image_rect.size).is_equal_approx(before / rect.size), "Content scale and the other dimension stay fixed")
	check(window.image_material.get_shader_parameter("image_rect").is_equal_approx(window.Edges.vector(window.image_rect)), "Displayed texture uses the visible rectangle")

func exercise_trim(pip: RefCounted, window: Node3D, texture: Texture2D, pose: Transform3D) -> void:
	window.global_transform = pose
	window.show_image(texture)
	var before: Vector2 = window.size
	check(window._resize_handles.size() == 5, "Image has four edge strips and a scale corner")
	for edge in 4:
		trim(pip,window,edge,0.125)
	check(window.image_rect.is_equal_approx(Rect2(0.125,0.125,0.75,0.75)) and window.size.is_equal_approx(before * 0.75), "Four margins are independent")
	trim(pip,window,3,1.0)
	trim(pip,window,1,1.0)
	check(window.image_rect.is_equal_approx(Rect2(0.125,0.125,0.2,0.2)), "Opposite margins together leave one fifth per axis")
	var corner: Vector2 = window.corner_point(3)
	var head := Transform3D.IDENTITY
	check(pip.press("right_hand","trigger_click",ray_to(window,corner),null,head) and pip.resize.get("corner") == 3, "Small crops retain the scale corner")
	pip.update_input({"right_hand":ray_to(window,corner)},{},head,1100)
	check(window.size.is_equal_approx(before * 0.2), "Small crops do not jump when grabbing a corner")
	pip.update_input({"right_hand":ray_to(window,3 * corner)},{},head,1200)
	pip.release("right_hand","trigger_click")
	check(window.size.is_equal_approx(before * 0.4) and window.image_rect.is_equal_approx(Rect2(0.125,0.125,0.2,0.2)), "Scaling a cropped image keeps the selected pixels")
	trim(pip,window,0,0.1)
	trim(pip,window,2,0.2)
	check(window.image_rect.is_equal_approx(Rect2(0.125,0.125,0.2,0.2)), "Scaling does not restart the minimum span")
	for edge in 4: trim(pip,window,edge,-1.5)
	check(window.image_rect.is_equal_approx(window.FULL_IMAGE) and window.size.is_equal_approx(2 * before), "Each edge can be pulled back to the original image bounds")
	window.show_image(texture); window.global_transform = pose
	trim(pip,window,0,0.9)
	trim(pip,window,2,0.9)
	check(window.image_rect.is_equal_approx(Rect2(0.8,0.8,0.2,0.2)), "Top and left cuts preserve the bottom-right pixels")
	trim(pip,window,3,-0.25)
	trim(pip,window,1,-0.25)
	check(window.image_rect.size == Vector2(0.2,0.2), "A margin blocked by the opposite edge never falls below the capture minimum")
	var reset: Dictionary = window._buttons.filter(func(b):return b.target == window.RESTORE_IMAGE)[0]
	pip.press("right_hand","trigger_click",ray_to(window,reset.rect.get_center()),null,head)
	pip.release("right_hand","trigger_click")
	check(window.image_rect == window.FULL_IMAGE and window.size.is_equal_approx(before) and window.global_transform.is_equal_approx(pose), "Toolbar restores the full picture at its prior placement")
	check(not window._buttons.any(func(b):return b.target == window.RESTORE_IMAGE), "Restore is absent on full images")
	trim(pip,window,2,0.15)
	window.show_image(texture)
	check(window.image_rect == window.FULL_IMAGE, "Replacement images start whole")
	window.live_source = true; window.refresh()
	check(window._resize_handles.size() == 1 and window.window_hit.callv(ray_to(window,window.edge_point(3))).edge == -1, "AirPlay keeps its single scale corner")
	window.live_source = false; window.refresh()
func exercise_stereo(pip: RefCounted, window: Node3D, images: GDScript, pose: Transform3D) -> void:
	var packing := func(title: String, document := {}) -> Dictionary: return images._packing({"uri": "cloud://a/1", "title": title, "document": document})
	for named in ["trip_SBS.jpg", "trip_LR.png", "trip half-sbs.jpg", "dome_180_LR.png", "trip_TB.jpg", "trip_RL.jpg"]:
		check(packing.call(named).get("stereo", false), "The name states a pair: " + named)
	check(packing.call("trip_TB.jpg").top_bottom and packing.call("trip_RL.jpg").swap and packing.call("trip_HSBS.jpg").stereo_half, "Packing, eye order and squeezed halves come from the name")
	for plain in ["my 3D render.png", "wide panorama.jpg", "IMG_2031.jpg", "trip_2D.jpg"]:
		check(packing.call(plain).is_empty(), "Nothing splits an ordinary picture: " + plain)
	check(packing.call("comic_LR.pdf", {"session": "1"}).is_empty(), "Document pages stay whole")
	var texture := ImageTexture.create_from_image(Image.create(640, 180, false, Image.FORMAT_RGBA8))
	var parameter := func(name: String) -> Variant: return window.image_material.get_shader_parameter(name)
	window.controls = true
	window.show_image(texture); window.global_transform = pose
	check(window.image_stereo == 0 and parameter.call("stereo_layout") == 0 and is_equal_approx(window.size.x / window.size.y, 640.0 / 180.0), "An unnamed pair opens as it is")
	var button: Dictionary = window._buttons.filter(func(b): return b.target == window.STEREO_IMAGE)[0]
	pip.press("right_hand", "trigger_click", ray_to(window, button.rect.get_center()), null, Transform3D.IDENTITY)
	pip.release("right_hand", "trigger_click")
	check(window.image_stereo == 1 and parameter.call("stereo_layout") == 1 and is_equal_approx(window.size.x / window.size.y, 320.0 / 180.0), "The 3D button gives each eye its half in one eye's shape")
	check(window.capture_rect() == Rect2(0, 0, 0.5, 1), "A screenshot takes one eye's half")
	trim(pip, window, 3, 0.25)
	check(window.image_rect.is_equal_approx(Rect2(0, 0, 0.75, 1)) and window.capture_rect().is_equal_approx(Rect2(0, 0, 0.375, 1)), "Cutting an edge cuts both halves alike")
	var targets: Array = window._buttons.map(func(b): return b.target)
	check(targets.has(window.STEREO_IMAGE) and targets.has(window.RESTORE_IMAGE), "3D and restore have room side by side")
	window._activate(window.STEREO_IMAGE)
	check(window.image_stereo == 0 and window.image_rect == window.FULL_IMAGE and is_equal_approx(window.size.x / window.size.y, 640.0 / 180.0), "Off again shows the whole file")
	window.show_image(texture, packing.call("a_HSBS.jpg"))
	check(window.image_stereo == 1 and is_equal_approx(window.size.x / window.size.y, 640.0 / 180.0), "Squeezed halves fill the whole shape")
	window.show_image(texture, packing.call("a_BT.jpg"))
	check(window.image_stereo == 2 and parameter.call("swap_eyes") and window.capture_rect() == Rect2(0, 0.5, 1, 0.5), "Bottom-top packing takes the left eye from below")
	window.show_image(texture)
	check(window.image_stereo == 0 and not parameter.call("swap_eyes"), "The next picture does not inherit it")

func _initialize() -> void: call_deferred("run")
func run() -> void:
	var video := Surface.new(); var host := Host.new(); video.platform = host; root.add_child(video)
	var pip: RefCounted = video.pip
	var head := Transform3D(Basis.IDENTITY, Vector3(0,1.5,0))
	pip.set_count(3, head)
	var window: Node3D = pip.windows[1]
	window.set_aspect(2); window.zoom = 4; window.crop_center = Vector2(0.3,0.7)
	window.controls = true; window.refresh()
	var size: Vector2 = window.size; var pose: Transform3D = window.global_transform
	var mode_position: Vector2 = window._buttons.filter(func(b): return b.target == 5)[0].rect.get_center()
	var image := Image.create(320, 640, false, Image.FORMAT_RGBA8); image.fill(Color(0.9,0.2,0.1))
	var path := ProjectSettings.globalize_path("res://../../build/output/video-pip/image-fixture.png")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	image.save_png(path)
	pip.load_image(window, "cloud://account/reference.png"); await create_timer(0.05).timeout
	check(window.image_loading and not window.image_mode and host.uris.size() == 1, "Loading retains the original video until the picture is ready")
	host.pip_image_ready.emit(host.serial, JSON.stringify({"state":"ready", "path":path, "orientation":6}))
	for i in 100:
		await create_timer(0.01).timeout
		if not window.image_loading: break
	check(window.image_mode and window.size == Vector2(0.48,0.24), "EXIF orientation and full-image aspect are honored")
	check(window.global_transform == pose and window.zoom == 4, "Image replacement preserves position and video zoom")
	check(not host.released.has(1) and window.capture_image == {"id":1,"orientation":6}, "Displayed image retains its local preview for asynchronous screenshots")
	window.controls = true; window.refresh()
	check(window._buttons.all(func(b): return b.target in [1,5,6,window.STEREO_IMAGE]), "Image controls contain only close, choose image, 3D, and return to video")
	check(is_equal_approx(window._buttons.filter(func(b): return b.target == 6)[0].rect.get_center().x, mode_position.x), "The mode switch retains its horizontal position after selecting an image")
	check(window._tips[6] == window.I18n.t("Switch to video mode") and window._tips[5] == window.I18n.t("Replace image"), "Mode switching and replacing an image have distinct labels")
	var still_size: Vector2 = window.size
	window.set_aspect(4); pip._action(1,"zoom",8); pip._action(1,"select",0)
	check(window.size == still_size and window.zoom == 4 and pip.selecting == 0, "Image mode rejects aspect presets, content zoom, and crop actions")
	for dimensions in [Vector2i(640,320),Vector2i(320,640)]:
		var texture := ImageTexture.create_from_image(Image.create(dimensions.x,dimensions.y,false,Image.FORMAT_RGBA8))
		for corner in [3]:
			for requested_scale in [0.05,1.6,10.0]:
				window.show_image(texture); window.global_transform = pose
				var before: Vector2 = window.size
				var point: Vector2 = window.corner_point(corner)
				var anchor: Vector3 = window.to_global(Vector3(-point.x,-point.y,0))
				check(pip.press("right_hand","trigger_click",ray_to(window,point),null,head) and not pip.resize.is_empty(), "The bottom-right image corner captures the trigger")
				var drag := ray_to(window,point + 2 * point * (requested_scale - 1))
				pip.update_input({"right_hand":drag},{},head,1000)
				check(is_equal_approx(window.size.x / window.size.y, before.x / before.y) and maxf(window.size.x,window.size.y) >= 0.2199 and maxf(window.size.x,window.size.y) <= 2.4001, "Portrait and landscape corner resizing preserve aspect and bound the long edge")
				var opposite: Vector2 = -window.corner_point(corner)
				check(window.to_global(Vector3(opposite.x,opposite.y,0)).distance_to(anchor) < 0.0001, "The opposite corner stays fixed during image resizing")
				pip.release("right_hand","trigger_click")
		exercise_trim(pip, window, texture, pose)
		for corner in [0, 1, 2]:
			check(window.window_hit.callv(ray_to(window,window.corner_point(corner))).get("corner",-1) == -1, "Removed image corners have no resize target")
	exercise_stereo(pip, window, preload("res://scripts/video_pip_images.gd"), pose)
	var ray := ray_to(window,Vector2.ZERO)
	check(pip.press("right_hand","grip_click",ray,head,head), "Image frames can still be moved")
	pip.release("right_hand","grip_click")
	pip.sync(); pip.compositor.commit(true)
	check(not window.on_compositor and window.frame.material_override == window.image_material and pip.video_windows().size() == 2, "Static images remain visible and are excluded from video sampling")
	window._activate(6)
	check(host.released.count(1) == 1 and window.capture_image.is_empty(), "Switching back to video releases the displayed image lease once")
	check(not window.image_mode and window.size == size and window.zoom == 4 and window.crop_center == Vector2(0.3,0.7), "The explicit video button restores the exact previous crop, zoom, and size")
	pip.load_image(window,"smb://saved/reference.png"); await create_timer(0.05).timeout
	var stale := host.serial
	pip.close(1); pip.toggle_slot(1,head); await create_timer(0.05).timeout
	host.pip_image_ready.emit(stale,JSON.stringify({"state":"ready","path":path}))
	await process_frame
	check(host.cancelled.has(stale) and not pip.windows[1].image_mode, "A late load cannot replace a newly reused slot")
	window = pip.windows[1]
	pip.load_image(window,"file:///missing.png"); await create_timer(0.05).timeout
	host.pip_image_ready.emit(host.serial,'{"state":"error"}')
	check(window.image_error and not window.image_mode and not window.image_loading, "A failed load keeps the video usable with retry feedback")
	window.show_image(ImageTexture.create_from_image(image)); window._activate(1)
	check(not pip.windows.has(1), "X closes the entire window in image mode, exactly as in video mode")
	var library := Library.new(); root.add_child(library); library.set_process(false)
	var puzzles: Array = []
	library.puzzle_requested.connect(func(): puzzles.append(true))
	library.puzzle_progress_provider = func(): return true
	library.media_filter = 2; library.refresh()
	check(not library._buttons.any(func(b):return b.target==Library.PUZZLE_OPEN), "Normal image browsing hides the floating puzzle shortcut")
	library._activate(Library.PUZZLE_OPEN)
	check(puzzles.size()==1, "Normal image browsing can still open puzzle mode")
	library.section = Library.Section.LOCAL; library._local_stack = [{"id":"/original","title":"Original"}]
	var selected: Array = []; var opened: Array = []; var cancellations: Array = []
	library.image_selected.connect(func(uri,title):selected.append([uri,title]))
	library.chosen.connect(func(uri,title):opened.append([uri,title]))
	library.image_picker_cancelled.connect(func():cancellations.append(true))
	for source in [Library.Section.LOCAL,Library.Section.SMB,Library.Section.DLNA,Library.Section.CLOUD]:
		library.visible = true; library.begin_image_picker(); library.section = source
		library._smb_server = "saved"; library._dlna_server = "saved"; library._cloud_stack = [{"id":"/saved","title":"Saved"}]
		var entries: Array = [{"title":"folder","id":"child","container":true}, {"title":"reference.png","uri":"https://fixture/image","kind":"image"}, {"title":"movie.mp4","uri":"https://fixture/video","kind":"video"}]
		library._local_entries = entries; library._smb_entries = entries; library._dlna_entries = entries; library._cloud_entries = entries
		library.refresh()
		check(not library._buttons.any(func(b):return b.target==Library.PUZZLE_OPEN), "Image picker hides puzzle even with unfinished progress for source %d" % source)
		library._activate(Library.PUZZLE_OPEN)
		check(puzzles.size()==1 and library.image_picker_mode, "A stale puzzle action cannot leave the image picker")
		check(library.media_filter == 2 and library.rows.any(func(row):return row.get("kind","")=="image") and not library.rows.any(func(row):return row.get("kind","")=="video"), "Picker retains only images and folders for source %d" % source)
		check(library._buttons.any(func(b):return b.target==Library.NAV_BASE+Library.Section.DLNA), "DLNA remains available in the image picker")
		library._choose(library.rows.filter(func(row):return row.get("kind","")=="image")[0])
		check(not library.image_picker_mode and library.section == Library.Section.LOCAL and library._local_stack[0].id == "/original", "Selection restores the original browser context")
	check(selected.size()==4 and opened.is_empty(), "Every source selects into the frame without opening the main photo player")
	for source in [Library.Section.LOCAL,Library.Section.SMB,Library.Section.DLNA,Library.Section.CLOUD]:
		library.visible=true; library.begin_image_picker(); library.section=source; library.refresh()
		var close: Dictionary = library._buttons.filter(func(b):return b.target==Library.CLOSE)[0]
		check(close.rect.get_center().y < -0.6 and close.rect.size.x >= 0.30, "Every image source has an accessible bottom close button")
		var origin: Vector3 = close.node.to_global(Vector3(0,0,0.5))
		var direction: Vector3 = -close.node.global_basis.z
		library.press_pointer("right_hand",origin,direction,true); library.release_pointer("right_hand",origin,direction,true)
		check(not library.image_picker_mode and not library.visible and library._local_stack[0].id == "/original", "Triggering footer Close cancels the picker and restores browser context")
	check(cancellations.size()==4 and selected.size()==4, "Closing never selects a replacement image")
	pip.clear(); video.queue_free(); library.queue_free(); await create_timer(0.05).timeout
	for failure in failures: push_error(failure)
	print("Video PiP images: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)
