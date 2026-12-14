extends "res://tests/render_cinema_halls.gd"
## Offline photography for the hall picker. Run after importing the hall models:
## godot --path app/godot --xr-mode off --rendering-method gl_compatibility --script res://tests/render_cinema_covers.gd
const COVERS := "res://backgrounds/previews/halls"
const FILM_ATLAS := "res://../../media-source/cinema/film-atlas.png"
const FilmLight := preload("res://scripts/environments/cinema_film_light.gd")
# The full-size atlas is a development asset. Only the five rendered JPEGs
# (scene card + four halls) go in the player.
const FRAMES := {
	Halls.GRAND: Vector2i(0,0),  # Ringed planet
	Halls.SCOPE: Vector2i(1,0),  # Canyon express
	Halls.STUDIO: Vector2i(0,1), # Whale
	Halls.VHS: Vector2i(1,1),    # Night drive
}
const SIZE := Vector2i(512, 240)

static func film_frame(id: String, aspect: float) -> Image:
	var atlas := Image.load_from_file(ProjectSettings.globalize_path(FILM_ATLAS))
	if not atlas or atlas.is_empty(): return null
	var cell := atlas.get_size() / 2
	# Keep a small guard around every exposed frame, including the centre seam.
	var size := cell - Vector2i(8,8)
	var crop := Vector2i(mini(size.x, roundi(size.y * aspect)), mini(size.y, roundi(size.x / aspect)))
	var index: Vector2i = FRAMES[id]
	var origin := index * cell + (cell - crop) / 2
	# Keep the sun above the train when framing at 2.39:1.
	if id == Halls.SCOPE: origin.y -= mini(32, (size.y - crop.y) / 2)
	return atlas.get_region(Rect2i(origin, crop))

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/cinema-covers")
	if not await _start_player(): await _finish(); return
	await _prepare_cinema_capture()
	_close_menus()
	main.scene_decor.library.directory = output.path_join("empty-decor")
	main.scene_decor.library.load_catalog()
	viewport.size = SIZE * 4
	viewport.msaa_3d = Viewport.MSAA_4X
	main._on_setting_changed("cinema_lights", "on")
	check(DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(COVERS)) == OK, "Create hall preview directory")
	if failures.is_empty(): await _photograph()
	_close_menus()
	main.video.close_video()
	await _finish()

func _photograph() -> void:
	# The lower third sits behind the picker caption. Aim below the screen
	# centre to keep the room silhouette and the first rows above the caption.
	await _cover(Halls.GRAND, Vector3(0, 13.61, 31.65), Vector3(0, 8.0, -3), 54.)
	if not await _enter(1, "E08"): return
	await _cover(Halls.SCOPE, Vector3(7.8, 6.2, 19.4), Vector3(1.08, 3.33, .6), 36.5)
	if not await _enter(2, "C04"): return
	await _cover(Halls.STUDIO, Vector3(-4.75, 4.27, 10.85), Vector3(-.32, 2.30, .6), 34.)
	if not await _enter(3, "A01"): return
	await _cover(Halls.VHS, Vector3(.47, 1.32, 2.38), Vector3(0, .995, .2), 34.)

func _cover(id: String, eye: Vector3, aim: Vector3, fov: float) -> void:
	var room: Node3D = main.cinema_environment
	check(room.hall_id == id, "Correct set for " + id)
	if not failures.is_empty(): return
	var film := film_frame(id, room._manifest.screen.aspect_ratio)
	check(film != null and not film.is_empty(), "Load original film frame for " + id)
	if not failures.is_empty(): return
	var crop := film.get_size()
	var light := film.duplicate() as Image
	light.resize(FilmLight.SAMPLE_SIZE.x, FilmLight.SAMPLE_SIZE.y, Image.INTERPOLATE_LANCZOS)
	room.set_film_light(FilmLight.zone_colors(light, 1.0))
	main.video.media.format.width = crop.x
	main.video.media.format.height = crop.y
	main.video._apply_geometry()
	main._sync_cinema_screen()
	main.video.material.set_shader_parameter("color_texture", ImageTexture.create_from_image(film))
	main.video.material.set_shader_parameter("source_size", Vector2(crop))
	room.set_lighting("on", true)
	room._process(1.)
	var camera: Camera3D = main.xr_camera
	var pose := camera.global_transform
	var original_fov := camera.fov
	camera.global_position = eye
	camera.look_at(aim)
	camera.fov = fov
	main.rays.clear()
	main._update_controller_feedback(.01)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var frame := viewport.get_texture().get_image()
	camera.global_transform = pose
	camera.fov = original_fov
	frame.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
	var path := COVERS.path_join(id + ".jpg")
	check(frame.save_jpg(path, .95) == OK, "Write " + path)
