extends SceneTree
## Paging immersive pictures keeps the direction they face. Opening, changing the projection
## and recentering face the viewer.
const Photo := preload("res://scripts/photo_display.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
var checks := 0
var failures: Array[String] = []
var folder := "user://photo-heading-test-%d" % Time.get_ticks_usec()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func settle(photo: Node3D) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while (photo.loading or photo.pending_index >= 0) and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	photo.finish_transition(); photo._process_presentation()
	check(not photo.loading and photo.error.is_empty(), "Picture loads: " + photo.error)

func front(photo: Node3D) -> Vector3: return -photo.panel.global_basis.z.normalized()
func look(yaw: float, pitch: float) -> Basis: return Basis(Vector3.UP, deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(pitch))

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var names := ["a_180_LR.png", "b_180_LR.png", "c_360.png", "d_360.png", "e.png", "f_180_LR.png"]
	var entries: Array[Dictionary] = []
	for i in names.size():
		var image := Image.create(400, 200, false, Image.FORMAT_RGBA8); image.fill(Color.from_hsv(i / 6.0, 0.7, 0.9))
		var path := ProjectSettings.globalize_path(folder.path_join(names[i])); image.save_png(path)
		entries.append({"uri": "file://" + path, "title": names[i], "kind": "image"})
	var photo := Photo.new(); photo.history_enabled = false
	photo.mode_memory = Memory.new(folder.path_join("modes")); root.add_child(photo)
	var camera := Camera3D.new(); camera.position.y = 1.6; root.add_child(camera); photo.view_camera = camera
	photo.flat_pose.origin = Vector3(0, 1.6, -3)
	camera.basis = look(20, 10)
	photo.open_image(str(entries[0].uri), names[0], entries); await settle(photo)
	check(photo.geometry == 1, "The first fixture is a half dome")
	var first := front(photo)
	check(first.angle_to(-camera.global_basis.z) < 0.001, "The first picture faces the viewer")
	camera.basis = look(-35, -40); camera.position = Vector3(0.2, 1.5, 0.1)
	photo.navigate(1); await settle(photo)
	check(photo.index == 1 and photo.geometry == 1 and front(photo).angle_to(first) < 0.001, "The next one stays put while the head looks down at the button")
	check(photo.panel.global_position.distance_to(camera.global_position) < 0.001, "It still surrounds the viewer's eyes")
	photo.view_yaw = 0.3; photo._center_on_view(); var dragged := front(photo)
	photo.navigate(-1); await settle(photo)
	check(front(photo).angle_to(dragged) < 0.001, "A direction the viewer dragged to is kept as well")
	photo.reset_view()
	check(front(photo).angle_to(-camera.global_basis.z) < 0.001, "Recentering still faces the viewer")
	photo.select_image(2, 1); await settle(photo)
	var level := front(photo)
	check(photo.geometry == 3 and absf(level.y) < 0.001 and Vector2(level.x, level.z).angle_to(Vector2(front_of(look(-35, 0)).x, front_of(look(-35, 0)).z)) < 0.001, "A full panorama keeps the heading on its own level horizon")
	camera.basis = look(80, 5)
	photo.navigate(1); await settle(photo)
	check(photo.index == 3 and front(photo).angle_to(level) < 0.001, "Panoramas keep their heading too")
	photo.navigate(1); await settle(photo)
	check(photo.geometry == 0, "A flat picture follows")
	photo.navigate(1); await settle(photo)
	check(photo.geometry == 1 and front(photo).angle_to(-camera.global_basis.z) < 0.001, "After a flat picture the next dome faces the viewer")
	camera.basis = look(0, 0)
	photo.set_projection(2)
	check(front(photo).angle_to(-camera.global_basis.z) < 0.001, "Changing the projection faces the viewer")
	camera.basis = look(-60, 0)
	photo.open_image(str(entries[1].uri), names[1], entries); await settle(photo)
	check(front(photo).angle_to(-camera.global_basis.z) < 0.001, "Opening from the library faces the viewer")
	photo.queue_free(); camera.queue_free(); await process_frame
	for sub in [folder.path_join("modes"), folder]:
		for file in DirAccess.get_files_at(sub): DirAccess.remove_absolute(ProjectSettings.globalize_path(sub.path_join(file)))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(sub))
	for failure in failures: push_error(failure)
	print("Photo heading: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func front_of(basis: Basis) -> Vector3: return -basis.z
