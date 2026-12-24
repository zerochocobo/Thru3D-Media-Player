extends SceneTree
const Main := preload("res://scripts/main.gd")
const TestHost := preload("res://tests/test_player_menu.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func aligned(viewer: Node3D) -> bool:
	return (-viewer.panel.global_basis.z).distance_to(-viewer.view_camera.global_basis.z) < 0.00001

func check_panorama(photo: Node3D, heading: Basis, source: String) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while photo.loading and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	check(not photo.loading and photo.error.is_empty() and photo.geometry == 3, source + " opens in 360")
	check(photo.panel.global_basis.is_equal_approx(heading), source + " keeps heading and a level horizon")

func _run() -> void:
	var main := Main.new()
	var directory := ProjectSettings.globalize_path("res://../../build/output/vr-alignment-20261010/lifecycle")
	DirAccess.make_dir_recursive_absolute(directory)
	main.settings_path = directory.path_join("settings.cfg"); main.settings.save(main.settings_path)
	root.add_child(main); main.set_process(false); main.video.set_process(false); main.photo.set_process(false)
	main.video.platform = TestHost.Host.new()
	main.video.mode_memory = Memory.new(directory.path_join("modes")); main.video.recent_files = Catalog.new(directory.path_join("recent"))
	var head: Camera3D = main.video.view_camera
	for name in ["first_180_SBS.mp4","next_360_TB.mp4","lens_fisheye200_SBS.mp4"]:
		head.basis = Basis(Vector3.UP,-0.65) * Basis(Vector3.RIGHT,0.13) * Basis(Vector3.FORWARD,0.18)
		check(main.video.open_local("file:///alignment/"+name,name),"Open "+name)
		main.video._apply_geometry()
		check(aligned(main.video),"File open aligns current gaze "+name)
		var orientation: Basis = main.video.panel.global_basis
		head.rotate_y(0.3); main.video._apply_geometry()
		check(main.video.panel.global_basis.is_equal_approx(orientation),"Presented frame keeps orientation "+name)
		main.video.turn_view(0.2,-0.1); main.video.zoom_view(0.3)
		await main._recenter()
		check(aligned(main.video) and main.video.view_yaw == 0 and main.video.view_pitch == 0 and main.video.view_zoom == 0,"Application recenter removes old offsets "+name)
	# Simulate a positive detection on the first decoded pair.
	main.video.open_local("file:///alignment/unnamed.mp4","unnamed.mp4")
	main.video.media.format = {"width":8192,"height":4096,"pixel_aspect":1.0}
	head.rotation = Vector3(-0.17,0.9,0)
	main.video._complete_layout()
	check(main.video.geometry == 0 and main.video._layout_match != null, "2:1 starts flat while detection is pending")
	main.video._finish_layout_match(main.video._layout_match, main.video.LayoutMatch.Result.VR180_SBS)
	check(main.video.geometry == 1 and main.video.stereo_sbs,"Confirmed VR180 SBS takes effect")
	check(aligned(main.video),"Automatic VR180 transition aligns current gaze")
	main.video.set_projection(0); head.rotate_y(0.2); main.video.set_projection(1)
	check(aligned(main.video),"Explicit VR180 transition aligns current gaze")
	# Looking down at Open must not tip the horizon on either side of the viewer.
	var entries := []
	var image := Image.create(320, 160, false, Image.FORMAT_RGB8)
	image.fill(Color.GRAY)
	for title in ["room_360_Mono.jpg", "garden_360_Mono.jpg"]:
		var path := directory.path_join(title)
		check(image.save_jpg(path) == OK, "Write panorama fixture")
		entries.append({"uri":"file://"+path, "title":title, "kind":"image"})
	main.photo.set_process(true)
	main.photo.mode_memory = Memory.new(directory.path_join("photo_modes"))
	main.photo.catalog = Catalog.new(directory.path_join("photo_recent"))
	var heading := Basis(Vector3.UP, 0.9)
	head.basis = heading * Basis(Vector3.RIGHT, -0.26) * Basis(Vector3.FORWARD, 0.1)
	main._toolbox_completed({"photo":{"path":entries[0].uri, "name":entries[0].title, "layout":0}, "panorama":true})
	await check_panorama(main.photo, heading, "Camera review")
	head.basis = Basis(Vector3.UP, -0.7) * Basis(Vector3.RIGHT, 0.17)
	main.photo._apply_geometry()
	check(main.photo.panel.global_basis.is_equal_approx(heading), "Looking around leaves the panorama fixed")
	main.photo.open_image(entries[0].uri, entries[0].title, entries)
	await check_panorama(main.photo, Basis(Vector3.UP, -0.7), "Album")
	# The next photo reuses the 360 mesh and must drop any previous manual tilt.
	main.photo.turn_view(0.1, 0.2)
	head.basis = heading * Basis(Vector3.RIGHT, PI * 0.5)
	main.photo.navigate(1)
	await check_panorama(main.photo, heading, "Next photo while looking straight up")
	check(main.photo.index == 1, "Album advanced to the next panorama")
	head.basis = Basis(Vector3.UP, -0.7) * Basis(Vector3.RIGHT, 0.17)
	for projection in [1, 2]:
		main.photo.set_projection(projection)
		check(aligned(main.photo), "180 and fisheye photos still align to gaze")
	main.photo.set_projection(3)
	check(main.photo.panel.global_basis.is_equal_approx(Basis(Vector3.UP, -0.7)), "Switching to 360 levels a photo")
	main.photo.turn_view(-0.4,0.1); head.rotate_y(-0.5)
	var manual: Basis = main.photo.panel.global_basis
	main.photo._apply_geometry()
	check(is_equal_approx(main.photo.view_pitch, 0.1) and main.photo.panel.global_basis.is_equal_approx(manual), "Manual panorama tilt persists")
	await main._recenter()
	check(aligned(main.photo),"Photo recenter aligns current gaze")
	# Mode persistence must survive a new application instance after manual switching.
	main.video.set_projection(1); main.video.toggle_mode_lock(); main.video.set_projection(3)
	main.photo.toggle_mode_lock(); main.photo.set_stereo_layout(1)
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(saved.get_value("video","mode_lock").is_empty() and saved.get_value("photo","mode_lock").is_empty(),"Both manual unlocks saved")
	var restored := Main.new(); restored.settings_path = main.settings_path; root.add_child(restored)
	check(restored.video.mode_lock.is_empty() and restored.photo.mode_lock.is_empty(),"Restart keeps both media types unlocked")
	restored.queue_free(); main.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Immersive lifecycle: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)
