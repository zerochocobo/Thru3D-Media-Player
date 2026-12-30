extends SceneTree
## The terrace itself in both tiers, then the player's way in, a film on its screen, and the way out.
const Records := preload("res://tests/test_player_menu.gd")
const Host := preload("res://scripts/environments/aegean_terrace.gd")
const Portrait := preload("res://scripts/video_portrait_placement.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const Options := preload("res://scripts/environments/aegean_terrace_options.gd")
const ID := "aegean_terrace"
const ROOT := "res://environments/aegean_terrace/"
const HEAVY := ["assets.tres", "terrace_dusk.jpg", "terrace_lamps.webp", "town_dusk.webp", "terrace_3.res", "sky.res"]
## Of everything in the scene, not of one view.
const TRIANGLES := {false: 200000, true: 160000}

class Display extends XrDisplay:
	func supports_passthrough() -> bool: return true

class Sampler extends "res://scripts/environments/cinema_film_light.gd":
	var look: Image
	func _layer_image(_video: Node, _pair: Dictionary) -> Image: return look

class Player extends "res://scripts/main.gd":
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true

var app: Player
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error("FAIL: " + label)

func _materials(node: Node) -> Array:
	return node.get_children().map(func(child): return child.get("material_override")).filter(func(m): return m is ShaderMaterial)

func _tier(low: bool) -> void:
	var name := "low" if low else "full"
	var assets: Resource = load(ROOT + "assets.tres")
	check(assets.complete(), name + " bundle is complete")
	# A MultiMesh packed without a window has no instances; the headset then draws what its memory held.
	for thing in [assets, assets.life]:
		for p in thing.get_property_list():
			check(not thing.get(p.name) is MultiMesh, name + " instances packed in " + p.name)
	var lamps: PackedFloat32Array = assets.life.glints
	check(lamps.size() > 300 * 7 and lamps.size() % 7 == 0, name + " lamps of the town %d" % lamps.size())
	for i in range(0, lamps.size(), 7):
		var away := Vector3(lamps[i], lamps[i + 1], lamps[i + 2]).length()
		if not (away > 10. and away < 20000. and lamps[i + 6] > .02 and lamps[i + 6] < 3.):
			check(false, name + " lamp %d is %.1f m away, %.2f degrees" % [i / 7, away, lamps[i + 6]])
			break
	var venue: Node3D = assets.factory.new()
	venue.setup(low, assets)
	root.add_child(venue)
	check(venue.get_node("glints").multimesh.instance_count == lamps.size() / 7, name + " lamps of the town are placed")
	var triangles := 0
	var shapes := 0
	for child in venue.get_children():
		var mesh: Mesh = child.multimesh.mesh if child is MultiMeshInstance3D else child.mesh
		var copies: int = child.multimesh.instance_count if child is MultiMeshInstance3D else 1
		for surface in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surface)
			triangles += copies * (arrays[Mesh.ARRAY_INDEX].size() if arrays[Mesh.ARRAY_INDEX] else arrays[Mesh.ARRAY_VERTEX].size()) / 3
		shapes += 1
	print("terrace ", name, ": ", triangles, " triangles in ", shapes, " objects")
	check(triangles < TRIANGLES[low], name + " triangles " + str(triangles))
	check(shapes < 60, name + " objects " + str(shapes))
	var low_shaders := _materials(venue).filter(func(m): return m.shader.resource_path.contains("_low")).size()
	check((low_shaders == 2) if low else (low_shaders == 0), name + " shaders %d" % low_shaders)
	# Clear things in front of a menu would be drawn over it: the menus' own numbers start at zero.
	for child: GeometryInstance3D in venue.get_children():
		check(child.material_override.render_priority < 0, name + " drawn before menus: " + child.name)
	# A name the shader does not know is dropped without a word.
	venue.film(true)
	venue.light(Color.WHITE, Color.WHITE, Color.WHITE, .5)
	var ferries: Array = venue._ships.filter(func(ship): return ship[0].mesh is ArrayMesh)
	check(ferries.size() == 2, "two modelled ferries")
	for ship: Array in ferries:
		var bounds: AABB = ship[0].mesh.get_aabb()
		check(bounds.size.x > 110. and bounds.size.z > 19. and bounds.size.y > 20., "a full hull and upper decks")
		check(ship[5] != null and ship[0].basis.x.dot(-ship[5].basis.z) > .99, "the wake follows the stern")
		check(ship[6] != null and ship[6].position == ship[0].position and ship[6].mesh.get_aabb().end.y < .01, "the water under her mirrors her")
		check(ship[6].material_override.render_priority < ship[0].material_override.render_priority, "the mirror is drawn before the ship")
	for boat: Array in venue._ships.filter(func(ship): return ship[0].mesh is QuadMesh):
		check(boat[0].mesh.subdivide_depth == 1 and boat[0].material_override.shader.code.contains("mirror_place"), "a boat's own mirror lies on the sea")
	var flags := venue.get_children().filter(func(n): return n is MeshInstance3D and n.mesh is PlaneMesh and n.material_override.shader.resource_path.ends_with("/flag.gdshader"))
	check(flags.size() == 2 and flags[0].mesh.subdivide_width >= 12, "the flags have folds in world space")
	for cloth: MeshInstance3D in flags:
		var pole := venue.get_child(cloth.get_index() - 1)
		check(pole.mesh is CylinderMesh and is_equal_approx(pole.position.x, cloth.position.x) and is_equal_approx(pole.position.z, cloth.position.z), "cloth is held at its mast")
		check(pole.material_override.render_priority < venue.get_node("town_2").material_override.render_priority, "the parapet hides the foot of the pole")
	for key in ["street_left", "street_rear"]:
		check(venue.has_node(key), "street continues behind the wall: " + key)
		var row: MeshInstance3D = venue.get_node(key)
		var box := row.transform * row.mesh.get_aabb()
		check(box.size.y > 11. and box.end.y > 1.6 and box.end.y < 4.6 and Vector2(box.get_center().x, box.get_center().z).length() < Host.HALO_DEPTH - 8., "its houses stand in the lane, before the glow: " + str(box))
	venue.advance(.1)
	var unknown := {}
	for m: ShaderMaterial in _materials(venue):
		var known := m.shader.get_shader_uniform_list().map(func(u): return u.name)
		for p in m.get_property_list():
			if str(p.name).begins_with("shader_parameter/") and str(p.name).get_slice("/", 1) not in known:
				unknown[m.shader.resource_path.get_file() + ":" + p.name] = true
	check(unknown.is_empty(), name + " unknown parameters " + str(unknown.keys()))
	# Playing darkens the sky and the lamps, stopping brings them back.
	var stone: ShaderMaterial = venue.get_node("terrace_0").material_override
	var before: Vector3 = stone.get_shader_parameter("dusk")
	venue.darken = true
	venue.hushed = true
	venue.advance(1.)
	check(stone.get_shader_parameter("dusk").y > before.y * .85, name + " night falls slowly")
	for i in 30: venue.advance(1.)
	var dark: Vector3 = stone.get_shader_parameter("dusk")
	check(dark.y < before.y * .35 and dark.z > dark.x, name + " film darkens " + str(dark))
	check(stone.get_shader_parameter("lamps") < .5, name + " lamps turn down")
	var closed: float = stone.get_shader_parameter("exposure")
	venue.hushed = false
	for i in 10: venue.advance(1.)
	check(is_equal_approx(stone.get_shader_parameter("lamps"), 1.) and stone.get_shader_parameter("dusk") == dark and stone.get_shader_parameter("exposure") > closed, name + " a night without a film has its lamps lit")
	venue.darken = false
	for i in 10: venue.advance(1.)
	check(stone.get_shader_parameter("dusk").is_equal_approx(before), name + " evening returns")
	venue.at_once = true
	venue.darken = true
	for i in 6: venue.advance(1.)
	check(is_equal_approx(venue._left, venue.FILM_EVENING), name + " night comes at once when it is asked for")
	# People come home and leave.
	var lit: PackedByteArray = venue._homes.get_data()
	for i in 200: venue.advance(.1)
	check(venue._homes.get_data() != lit, name + " windows change")
	venue.free()

func _pose() -> Transform3D:
	app._sync_scene_film()
	return app.video.global_transform * app.video.flat_pose

func _foot() -> float:
	return _pose().origin.y - app.video._flat.size.y * .5

func _faces_seat(label: String) -> void:
	var pose := _pose()
	check(pose.basis.y.is_equal_approx(Vector3.UP), label + ": upright " + str(pose.basis.y))
	var towards := Vector3(Host.EYE.x - pose.origin.x, 0., Host.EYE.z - pose.origin.z).normalized()
	check(pose.basis.z.dot(towards) > .9999, label + ": faces the seat " + str(pose.basis.z))

## Moved, enlarged and turned as the viewer likes, but never leaning.
func _place_freely(host: Node3D) -> void:
	check(app._free_picture_active(), "the picture may be taken anywhere")
	app._on_player_setting("screen_scale", 65.)
	var start := _pose()
	var foot := _foot()
	var share: float = host.film_share()
	check(absf(share - Host.USUAL_SIZE * Host.USUAL_SIZE) < .01, "at its first place the walls get what was baked for them " + str(share))
	app._turn_picture(.9, .1)
	_faces_seat("dragged")
	check(_pose().origin.distance_to(start.origin) > 3. and absf(_pose().origin.distance_to(Host.EYE) - start.origin.distance_to(Host.EYE)) < .3, "dragged round the seat, no nearer and no farther")
	check(host._picture_at.is_equal_approx(_pose()), "the pool knows where it went")
	check(host.film_share() < share, "aside, less of its light meets the walls " + str(host.film_share()))
	app._turn_picture(0., 5.)
	_faces_seat("overhead")
	app._turn_picture(0., -9.)
	_faces_seat("underfoot")
	app._turn_picture(2.6, .5)
	_faces_seat("behind")
	check(host.film_share() < share * .4, "behind, hardly any light on the walls ahead " + str(host.film_share()))
	var far: float = app._menu_state().screen_distance
	app._on_playback_adjustment("screen_distance", far * .5)
	check(absf(app._menu_state().screen_distance - far * .5) < .02, "nearer " + str(app._menu_state().screen_distance))
	_faces_seat("nearer")
	var line := _foot()
	app._on_playback_adjustment("screen_scale", 160.)
	check(absf(app.video._flat.size.x - Host.SIZE.x * 1.6) < .02 and absf(_foot() - line) < .01, "larger, on the same foot")
	# The film's own turn: a portrait film shot sideways, still upright on the same line.
	app._on_playback_adjustment("screen_rotation", 90.)
	app._sync_cinema_screen()
	check(is_equal_approx(app.video.screen_rotation, 90.), "turned within its own plane " + str(app.video.screen_rotation))
	_faces_seat("turned")
	check(absf(_pose().origin.y - app.video._flat.size.x * .5 - line) < .02, "a turned film stands on the same line")
	app._on_playback_adjustment("screen_rotation", 0.)
	app._on_player_setting("screen_curve", 60.)
	check(is_equal_approx(app.video.screen_curve, 60.), "curved")
	app.screen_edit_lock.set_locked(true)
	var kept := _pose()
	app._turn_picture(.5, 0.)
	app._on_playback_adjustment("screen_scale", 90.)
	check(_pose().is_equal_approx(kept), "the screen lock holds it")
	check(app.scenery_menu._screen_lock_target(app.scenery_menu.FREE_RESET) == bool(app.scenery_menu._state.get("free_screen_locked", false)), "and its reset")
	app.screen_edit_lock.set_locked(false)
	app._recenter()
	check(_pose().is_equal_approx(kept), "recentring leaves it where it was put")
	# A page thrown on the screen goes where the picture was put.
	var web := preload("res://scripts/web_browser_window.gd").new()
	web.configure(app.recent_menu.web_browser, 0)
	web.mode = "cinema"
	var page: Dictionary = web.full_page_layout()
	check(page.pose.basis.is_equal_approx(kept.basis) and absf(page.pose.origin.distance_to(Host.EYE) - kept.origin.distance_to(Host.EYE)) < .4, "a page takes the picture's place " + str(page.pose.origin) + str(kept.origin))
	web.free()
	# As after a restart: what was saved puts it back.
	var saved: Vector4 = app.settings.get_value(ID, "free_screen_placement")
	app._free_screen.scene = ""
	app._sync_cinema_screen()
	check(_pose().is_equal_approx(kept), "remembered " + str(saved))
	app._on_setting_changed("cinema_free_reset", true)
	app._sync_cinema_screen()
	check(_pose().is_equal_approx(start) and app.video.screen_curve == 0. and absf(_foot() - foot) < .01, "put back " + str(_pose().origin) + str(start.origin))

## The pool shows the film itself, upside down by its own geometry, and shows it wherever the picture hangs over it.
func _mirrored_film(host: Node3D, water: ShaderMaterial) -> void:
	var at: Transform3D = host._picture_at
	var size: Vector2 = host._picture_size
	var stand := Node3D.new()
	host.sync_movie(null, true)
	for i in 4: host._process(.1)
	check(water.get_shader_parameter("film_shown") in [null, 0.], "no film, nothing in the pool")
	var film := Image.create(32, 18, false, Image.FORMAT_RGBA8)
	film.fill(Color.RED)
	film.fill_rect(Rect2i(0, 9, 32, 9), Color.BLUE)
	host.reflect(film)
	host._process(.1)
	check(host._model._film == null, "a page on the screen does not leave the last film in the pool")
	host.sync_movie(stand, true)
	host.reflect(film)
	check(water.get_shader_parameter("film_was").get_image().get_pixel(3, 2).is_equal_approx(Color.RED), "the first one does not come out of another")
	host._process(.1)
	check(water.get_shader_parameter("film_shown") > 0. and water.get_shader_parameter("film_shown") < 1., "it comes up gently")
	for i in 4: host._process(.1)
	var next := film.duplicate()
	next.fill(Color.GREEN)
	host.reflect(next)
	check(water.get_shader_parameter("film_shown") == 1. and water.get_shader_parameter("film_turn") == 0. and water.get_shader_parameter("film_was").get_image().get_pixel(3, 15).is_equal_approx(Color.BLUE)
		and water.get_shader_parameter("film_now").get_image().get_pixel(3, 15).is_equal_approx(Color.GREEN), "one look turns into the next")
	host._process(.1)
	host.reflect(next)
	host._process(.3)
	check(water.get_shader_parameter("film_turn") == 1., "and stays when there is no newer one")
	# Which part of the film, and which way round.
	host.place_picture(at, size, 0., Rect2(.1, .2, .7, .6), Vector2i(1, 0))
	var part: Vector4 = water.get_shader_parameter("film_part")
	check(part.is_equal_approx(Vector4(.8, .2, -.7, .6)), "mirrored, without its black bars " + str(part))
	host.place_picture(at, size, 0., Rect2(.1, .2, .7, .6), Vector2i(0, 1))
	part = water.get_shader_parameter("film_part")
	check(part.is_equal_approx(Vector4(.1, .8, .7, -.6)), "upside down " + str(part))
	# What the seat sees in the pool: a ray off its water has to meet the picture.
	for place in [[-48., 9.5, 2., .65], [-46., 5., 2.5, .4], [-50., 4., 3.4, .3], [-60., 3.4, 1.4, .25], [-45., 2.4, 1.8, .15], [-30., 9.5, 5., .65]]:
		var bearing := deg_to_rad(place[0])
		var centre := Vector3(sin(bearing) * place[1], place[2], -cos(bearing) * place[1])
		var pose := Transform3D(Basis(Vector3.UP, atan2(-centre.x, -centre.z)), centre)
		var wide: Vector2 = Host.SIZE * place[3]
		host.place_picture(pose, wide)
		var there: Vector3 = water.get_shader_parameter("screen_at")
		var seen: Vector2 = water.get_shader_parameter("screen_size")
		var further: float = Vector2(there.x, there.z).length() / place[1]
		check(there.y - Host.EYE.y <= (centre.y - Host.EYE.y) * further + .001 and further >= .999 and seen.is_equal_approx(wide * further)
			and Vector2(there.x, there.z).normalized().is_equal_approx(Vector2(centre.x, centre.z).normalized()), "as wide and in the same place to the eye, never higher " + str(place))
		var met := 0
		var tried := 0
		for x in 12:
			for z in 8:
				var spot := Vector3(lerpf(-4.0, -1.3, x / 11.), .372, -lerpf(1.9, 3.3, z / 7.))
				var ray := (spot - Host.EYE).normalized().bounce(Vector3.UP)
				var towards := ray.dot(pose.basis.z)
				var before := (there - spot).dot(pose.basis.z)
				tried += 1
				if towards > -.05 or before >= 0.: continue
				var hit := spot + ray * (before / towards) - there
				met += int(absf(hit.dot(pose.basis.x)) < seen.x * .5 and absf(hit.y) < seen.y * .5)
		check(met > tried / 3, "found in the pool from the seat " + str([place, met, tried]))
	host.place_picture(Transform3D(Basis(), Vector3(0., 1.5, -9.5)), Vector2(6.4, 3.6))
	check(water.get_shader_parameter("screen_at").is_equal_approx(Vector3(0., 1.5, -9.5)), "a low one is mirrored where it hangs")
	host.place_picture(at, size)
	stand.free()

## By the player's own way: from the decoder's small copy to the water.
func _film_reaches_pool(host: Node3D) -> void:
	var water: ShaderMaterial = host._model._water
	var video: Node3D = app.video
	var kept := [app.cinema_film_light, video.media.state, video.media.last_pair, video._binding.layer]
	var sampler := Sampler.new()
	sampler.look = Image.create(32, 18, false, Image.FORMAT_RGBA8)
	sampler.look.fill(Color.MAGENTA)
	app.add_child(sampler)
	app.cinema_film_light = sampler
	video.media.state = "playing"
	video.media.last_pair = {"session_id": 1, "source_epoch": 1, "pts_us": 5, "width": 1920, "height": 1080}
	video._binding.layer = true
	var turn := func() -> void:
		app._sync_scene_film()
		app._update_cinema_film_light(.016)
		host._process(.4)
	for i in 3: turn.call()
	var shown: ImageTexture = water.get_shader_parameter("film_now")
	check(sampler.detail and sampler.samples > 0 and water.get_shader_parameter("film_shown") == 1. and shown.get_image().get_pixel(9, 9).is_equal_approx(Color.MAGENTA), "a playing film gets to the pool " + str([sampler.snapshot(), water.get_shader_parameter("film_shown")]))
	check((water.get_shader_parameter("screen_size") as Vector2).is_equal_approx(video._flat.size) and water.get_shader_parameter("film_part") == Vector4(0., 0., 1., 1.), "with the size it has")
	video.browser_screen_owned = true
	turn.call()
	check(water.get_shader_parameter("film_shown") == 0., "a page in front of it does not")
	video.browser_screen_owned = false
	for i in 2: turn.call()
	check(water.get_shader_parameter("film_shown") == 1., "until the page is gone")
	host.pool_reflection = false
	host.set_screen_light(0.)
	turn.call()
	check(not sampler.enabled and not sampler.detail or water.get_shader_parameter("mirror") == false, "nothing is copied for a pool that shows nothing")
	host.pool_reflection = true
	host.set_screen_light(1.)
	app.cinema_film_light = kept[0]
	video.media.state = kept[1]
	video.media.last_pair = kept[2]
	video._binding.layer = kept[3]
	sampler.free()
	app._sync_scene_film()
	# The viewer has a glow here, which the player has just told the terrace.
	host.glowing = false
	host._process(1.)

func _hours(host: Node3D) -> void:
	check(app._terrace_options() == {"time": "auto", "pool": true, "volume": Options.VOLUME}, "first choices " + str(app._terrace_options()))
	host.set_lighting("off", true)
	host._process(.01)
	check(host._model.darken and host._model.hushed and not host._model.at_once, "auto: a film darkens the evening")
	host.set_lighting("off", false)
	host._process(.01)
	check(not host._model.darken and not host._model.hushed, "auto: and gives it back")
	var told := []
	for wanted in ["dusk", "night", "auto"]:
		app._on_session_control("cinema_lights_cycle")
		var state: Dictionary = app._session_controls_state()
		told.append(state.cinema_lights + state.cinema_light_tip)
		check(host.time_mode == wanted and app._terrace_options().time == wanted, "the button goes on to " + wanted)
		for playing in [false, true]:
			host.set_lighting("auto", playing)
			host._process(.01)
			check(host._model.darken == (wanted == "night" or wanted == "auto" and playing), wanted + " sky, film " + str(playing))
			check(host._model.hushed == (playing and wanted != "dusk"), wanted + " lamps, film " + str(playing))
	check(told[0] != told[1] and told[1] != told[2] and not app.settings.has_section_key("appearance", "cinema_lights"), "each hour has its own icon and words, and the halls keep their lamps " + str(told))
	host.set_lighting("auto", false)
	var water: ShaderMaterial = host._model._water
	check(water.get_shader_parameter("mirror") == true, "the pool mirrors the film")
	var stone: ShaderMaterial = host._model.get_node("terrace_0").material_override
	host.set_screen_light(1.)
	host.film_light = [Color.RED, Color.GREEN, Color.BLUE]
	host._apply_film_light()
	var walls := func() -> Array: return [snappedf(stone.get_shader_parameter("film_left").x, .001), stone.get_shader_parameter("film_on")]
	var was_playing: bool = host._model._playing
	host._model.film(true)
	check(walls.call() == [2.2, true], "the film lights the walls " + str(walls.call()))
	_mirrored_film(host, water)
	host.set_screen_light(.5)
	check(walls.call() == [1.1, true] and water.get_shader_parameter("film_shown") == 1., "as strongly as the viewer wants, the pool as ever")
	# A glow round the picture instead: the one goes as the other comes.
	host.glowing = true
	host._process(.1)
	check(walls.call()[0] > .5 and walls.call()[0] < 1.1 and walls.call()[1], "the walls let go of it gently " + str(walls.call()))
	for i in 8: host._process(.1)
	check(walls.call() == [0., false] and water.get_shader_parameter("film_shown") == 1. and host.wants_film(), "under a glow nothing of the film on the walls, and the pool still mirrors")
	host.pool_reflection = false
	check(not host.wants_film(), "a glow and a still pool need no colours of the film")
	host.pool_reflection = true
	host.glowing = false
	for i in 8: host._process(.1)
	check(walls.call() == [1.1, true] and host.screen_light == .5, "and back at the strength it had")
	host.set_screen_light(0.)
	check(walls.call() == [0., false] and host.wants_film(), "off is off, but for the pool")
	host._model.film(was_playing)
	check(host.halo_depth(Host.SCREEN) == Host.HALO_DEPTH and host.halo_depth(Vector3(-2., 1.5, 3.)) == 0. and host.halo_depth(Vector3(3.2, 1.5, .5)) == 0., "a glow over the bay stands behind the houses, before a wall it is on the wall")
	app.scenery._command("adjust", {"mode": "global", "key": "terrace_pool", "value": false})
	check(not host.wants_film() and water.get_shader_parameter("mirror") == false and not app._terrace_options().pool, "until it is told not to")
	app.scenery._command("adjust", {"mode": "global", "key": "terrace_pool", "value": true})
	app.scenery._command("preview_terrace_volume", 80.)
	check(host.volume == 80. and app._terrace_options().volume == Options.VOLUME, "heard while it is being set")
	app.scenery._command("adjust", {"mode": "global", "key": "terrace_volume", "value": 70.})
	var disk := ConfigFile.new()
	disk.load(app.settings_path)
	check(host.volume == 70. and Options.read(disk).volume == 70. and Options.read(disk).pool, "and kept")
	for bad in [["terrace_time", "noon"], ["terrace_pool", 1], ["terrace_volume", NAN], ["terrace_volume", "loud"]]:
		check(not Options.write(disk, bad[0], bad[1]), "refused " + str(bad))
	host.sound_available = true
	host._process(.01)
	await create_timer(.6).timeout
	for i in 30: host._process(.1)
	var music: AudioStreamPlayer3D = host._sounds.get_node("Music")
	var heard := music.get_playback_position()
	check(heard > .2, "it plays " + str(heard))
	check(absf(host._sounds.level - .7) < .001 and absf(music.volume_linear - .7) < .01 and not music.stream_paused, "music from beyond the church")
	host.sound_available = false
	for i in 10: host._process(.1)
	await create_timer(.2).timeout
	check(host._sounds.level == 0. and not music.playing and not host._sounds.get_node("Sea").playing, "silent under a film")
	host.sound_available = true
	host._process(.1)
	await create_timer(.2).timeout
	check(music.playing and music.get_playback_position() >= heard and music.get_playback_position() < heard + 2., "and goes on from there " + str(music.get_playback_position()))
	host.sound_available = false

## Which strengths of the film's light on the walls the scene's page refuses just now.
func _wall_light() -> Array:
	var menu: Node3D = app.scenery_menu
	menu.open("global")
	menu.view = "adjust"
	menu.refresh()
	var refused := []
	for button: Dictionary in menu._buttons:
		var item: Dictionary = menu.choices.targets.get(button.target, {})
		if item.get("key", "") == "cinema_screen_light": refused.append(not button.enabled)
	menu.dismiss()
	return refused

func _settle(id: String) -> void:
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if not app.scenery.global_background_pending() and (not app.cinema_environment.loading): break
		await process_frame
	app._update_background()
	await process_frame
	check(app.background.choice == id, "settled in " + id + " " + str(app.scenery._error))

func _run() -> void:
	for key in HEAVY: check(not ResourceLoader.has_cached(ROOT + key), key + " is not loaded with the scripts")
	for low in [false, true]: _tier(low)
	await process_frame
	var directory := OS.get_user_data_dir().path_join("terrace_test_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	app = Player.new()
	app.settings_path = directory.path_join("settings.cfg")
	app.display = Display.new()
	root.add_child(app)
	app.set_process(false)
	app.video.set_process(false)
	app.photo.set_process(false)
	app.report_timer.stop()
	app.video.history_enabled = false
	app.photo.history_enabled = false
	app.video.mode_memory = Records.Memory.new(directory.path_join("modes.cfg"))
	app.video.recent_files = Records.Catalog.new(directory.path_join("recent.cfg"))
	app.video.platform = Records.Host.new()
	app._late.need("scenery")
	app.scenery_menu.dismiss()
	check(app.terrace_environment._model == null, "nothing is prepared before it is wanted")
	var rig: Transform3D = app.xr_origin.global_transform
	check(not app.screen_style.active(app.screen_style.video) and not app.screen_style.lit("video"), "no preferences means a plain screen with the light off")
	app.scenery.select("global", "dark")
	await _settle("dark")
	app.scenery._command("screen_style", {"scope":"video", "key":"frame", "value":"feather"})
	app.scenery._command("screen_style", {"scope":"video", "key":"light_style", "value":"glow"})
	app._sync_screen_styles()
	app._update_passthrough_relight(.016)
	check(app.video.screen_feather_active() and app.mood_light_state().on, "the viewer chose both effects before entering the terrace")
	app.scenery.select("global", ID)
	await _settle(ID)
	var host: Node3D = app.terrace_environment
	check(host and host.active and app._terrace_active() and app.cinema_environment == host, "the terrace is on show")
	check(app.xr_camera.global_position.is_equal_approx(Host.EYE), "seated " + str(app.xr_camera.global_position))
	check(not host.set_interaction("move"), "nobody walks off the terrace")
	app.video.local_uri = "file:///terrace.mp4"
	app.video.geometry = Geometry.Geometry.FLAT
	app.video.media.format.width = 1920
	app.video.media.format.height = 1080
	app.video._apply_geometry()
	app._sync_cinema_screen()
	var wide: float = app.video._flat.size.x
	check(absf(wide - Host.SIZE.x * Host.USUAL_SIZE) < .02, "usual picture " + str(wide))
	var foot: float = (app.video.global_transform * app.video.flat_pose).origin.y - app.video._flat.size.y * .5
	check(absf(foot - .2) < .03, "its foot above the gate " + str(foot))
	app._set_cinema_picture_size(1.)
	check(absf(app.video._flat.size.x - Host.SIZE.x) < .02, "largest picture " + str(app.video._flat.size.x))
	check(app.settings.has_section_key(ID, "free_screen_placement") and not app.settings.has_section_key("appearance", "cinema_picture_size"), "kept apart from the halls")
	_place_freely(host)
	_film_reaches_pool(host)
	await _hours(host)
	var state: Dictionary = app._session_controls_state()
	check(not state.cinema_visible and state.attic_settings and state.terrace_visible, "the hour and the scene settings in the bar")
	check(Portrait.context(app) == ID, "a cutout keeps its own distance here")
	app.player_menu._state = app._menu_state()
	check(is_equal_approx(app.player_menu._adjustment_default("screen_scale"), Host.USUAL_SIZE * 100.), "reset returns to the usual size")
	var menu: Dictionary = app.scenery.snapshot("global")
	check(menu.selected == ID and menu.cinema_ready, "chosen in the menu " + str(menu.status))
	app._on_setting_changed("cinema_screen_light", 0.5)
	check(not app._scene_uses_reflected_light(), "hall setting leaves the walls alone")
	app._sync_screen_styles()
	app._update_passthrough_relight(.016)
	check(app.video.screen_feather_active() and app.passthrough_relight.enabled, "the terrace keeps the floating screen's feather and light")
	# One or the other, by the viewer's own way through the menu.
	app._update_cinema_film_light(.016)
	check(app.passthrough_relight.scene == host and host.glowing, "with the glow on, the film stays off the walls")
	check(_wall_light() == [true, true, true, true], "and the scene's own row waits, with its value on show " + str(_wall_light()))
	app.scenery._command("screen_style", {"scope":"video", "key":"frame", "value":"plain"})
	app.scenery._command("screen_style", {"scope":"video", "key":"light_style", "value":"off"})
	app._sync_screen_styles()
	app._update_passthrough_relight(.016)
	check(not app.video.screen_feather_active() and not app.passthrough_relight.enabled, "turning both off restores the plain picture")
	app._update_cinema_film_light(.016)
	check(not host.glowing and _wall_light() == [false, false, false, false], "without the glow the row can be used " + str(_wall_light()))
	app.scenery._command("adjust", {"mode": "global", "key": "cinema_screen_light", "value": 1.6})
	check(host.screen_light == 1.6 and app.settings.get_value("appearance", "cinema_screen_light") == 1.6, "the light on the walls follows it")
	app.scenery._command("adjust", {"mode": "global", "key": "cinema_screen_light", "value": 1.})
	var disk := ConfigFile.new()
	check(disk.load(app.settings_path) == OK, "saved the screen profile")
	check(disk.get_value("screen_style", "video", {}).get("frame") == "plain" and disk.get_value("screen_style", "video_light", {}).get("light_style") == "off",
		"turning off effects on the terrace updates the shared video profile")
	# From one scene straight into another, and back out before either has loaded.
	for other in ["magic_cottage", "private_beach", "galaxy_concert", "cinema"]:
		app.scenery.select("global", other)
		await _settle(other)
		check(not host.active and host._model == null, "released for " + other)
		app.scenery.select("global", ID)
		await _settle(ID)
		check(not app.screen_style.active(app.screen_style.video) and not app.screen_style.lit("video"), "returning to the terrace does not enable effects")
		check(host.active and app.xr_camera.global_position.is_equal_approx(Host.EYE), "seated again after " + other + " " + str(app.xr_camera.global_position))
	app.scenery.select("global", "dark")
	await _settle("dark")
	app._sync_screen_styles()
	app._update_passthrough_relight(.016)
	check(not app.video.screen_feather_active() and not app.passthrough_relight.enabled, "the plain screen follows the viewer back out")
	for i in 3:
		app.scenery.select("global", ID)
		if i: await process_frame
		app.scenery.select("global", "dark")
		if i > 1: await process_frame
	await _settle("dark")
	while host.loading: await process_frame
	check(not host.active and host._model == null, "released")
	check(app.xr_origin.global_transform.is_equal_approx(rig), "the viewer is back where they were")
	for i in 3: await process_frame
	for key in HEAVY: check(not ResourceLoader.has_cached(ROOT + key), key + " is given back")
	print("test_aegean_terrace: %d checks, %d failed %s" % [checks, failures.size(), failures])
	# The other scenes' workers have to come home before the process may end.
	app.queue_free()
	for i in 20: await process_frame
	quit(1 if failures.size() else 0)
