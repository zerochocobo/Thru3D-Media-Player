extends Node3D
signal film_library_requested
## Haptic feedback for one controller: strength 0..1 and duration in seconds.
signal pulse(hand: String, strength: float, seconds: float)
## The crystal ball was touched while a co-watch room keeps the style as it is.
signal style_refused
## The room took another style ("" is the attic itself); the player remembers it.
signal style_changed(style: String)
const MediaSurface := preload("res://scripts/media_surface.gd")
const Discovery := preload("discovery.gd")
const Specimen := preload("specimen.gd")
const Folio := preload("folio.gd")
const Wand := preload("res://scripts/book_wand.gd")
const HeadDot := preload("res://scripts/head_dot.gd")
const Sound := preload("spell_audio.gd")
const WandSpells := preload("wand_spells.gd")
const Apparitions := preload("room_apparitions.gd")
const SpellSurfaces := preload("spell_surfaces.gd")
const SkyShader := preload("observatory.gdshader")
const Skins := preload("skins/catalog.gd")
const ShaderWarmup := preload("res://scripts/shader_warmup.gd")
const WARM_PREFIX := "magic_cottage:clocktower1:"
const MOTION_WARM_PREFIX := "magic_cottage:vista3:"
const Vista = preload("vistas/vista.gd")
var vista: Vista
var scene_settings: ConfigFile
var ambient_enabled := false
var high_quality := true
var has_relief := false
const FILM_ACTIVITY := .32
const BallShader := preload("crystal_ball.gdshader")
# The crystal ball stands by the sitter's right hand, clear of the screen wherever it is moved.
const BALL := Vector3(1.66,1.0,1.15)
const HOME_BALL := Vector3(1.48,.72,1.06)
const Clock := preload("res://scripts/session_usage.gd")
const ARCH := Vector3(0,2.325,-4.97)
const SOIL := Vector3(4.05,1.523,-3.64)
const Vessels = preload("keepsakes/vessels.gd")
const BROTH := Vector3(4.24,1.09,-.94)
const Seat := preload("res://environments/magic_cottage/seat.gd")
const SEAT := Seat.SEAT
## The floating seat (scene settings): the room sinks under the sitter and the settle stays with
## them, so the eyes rise the same in every style. Up to about a standing eye height; every room
## keeps its roof clear of the raised head (tools/magic_cottage/seat_headroom.gd checks them).
const LIFT_MAX := Seat.LIFT_MAX
## Shelf book -> the book it opens. The third shelf volume carries the recipes; the old
## recipe book on the top shelf is retired, and the empty film journal with it.
const BOOKS := {"Atlas":"Atlas","Herbal":"Herbal","Journal":"Recipe"}
## Inner room bounds a carried item stays within, so it never passes behind a wall or cabinet.
const HOLD_MIN := Vector3(-3.75,.30,-4.55)
const HOLD_MAX := Vector3(3.75,3.30,2.40)
## Angle within which a ray appears to guide the wand toward something it can use.
const GUIDE_ANGLE := .11
var archive := Discovery.new()
var room := Node3D.new()
var models: Node3D
var plant := Specimen.new()
var volume := Folio.new()
var skies: Array[ShaderMaterial] = []
var sky_panes: Array[MeshInstance3D] = []
var has_landscape := false
var animated_landscape := false
var homes := {}
var targets := {}
var held := {}
var close_vessels := {}
var bench_pot: Mesh
var flying := {}
var used_tint := StandardMaterial3D.new()
var owners := {}
var wands := {}
var streams := {}
var scene_time := 0.
var age := 0.
var spell := -2
var show_fx: Apparitions
var magic: WandSpells
var spell_surfaces: SpellSurfaces
var eye := Transform3D.IDENTITY
var aligned := false
var vapour: MultiMeshInstance3D
var water: MultiMeshInstance3D
var wall_ivy := MeshInstance3D.new()
var ivy_growth := ShaderMaterial.new()
var plant_glow := Node3D.new()
var pearls := Node3D.new()
# The hall's candle and window light is baked into the room's corner colours; an apparition
# tints the whole room through its materials instead of recolouring real-time lights.
var spell_tint := Color.WHITE
var focus_lamps := {}
var beams := {}
## The attic's wand, chosen in its scene settings (book_wand.gd STYLES).
var wand_style := Wand.DEFAULT_STYLE
var open_shelf := ""
## What each hand's wand is resting on; the object glows faintly and the controller ticks once.
var hovered := {}
var hover_tint := StandardMaterial3D.new()
var pour_voice := {}
var last_flash := 0.
var journal_stale := false
var movie := false
var brightness := 1.
var film_pose := Transform3D(Basis.IDENTITY, Vector3(0,1.75,-4.725)):
	set(value):
		if value == film_pose: return
		film_pose = value
		if movie and has_landscape: place_balls()
var film_size := Vector2(4.5, 2.55):
	set(value):
		if value == film_size: return
		film_size = value
		if movie and has_landscape: place_balls()
var film_radius := 0.
var film_rotation := 0.

func set_film_curve(radius: float, rotation: float) -> void:
	if film_radius == radius and film_rotation == rotation: return
	film_radius = radius
	film_rotation = rotation
	if movie and has_landscape: place_balls()

## Packed screen limits for the active interior (film_screen.gd).
var screen_front := PackedFloat32Array()
var screen_opening := 0.
var screen_over := PackedFloat32Array()
var light_fraction := 1.
var room_materials := {}
var room_shaders := {}
var outdoor_motion: ShaderMaterial
var moving_materials: Array[ShaderMaterial] = []
var outdoor_time := 0.
var outdoor_activity := 1.
var sound := Sound.new()
var kettle_marks := Node3D.new()
var bookmark: MeshInstance3D
var bookmark_time := 0.
var pending_spell := -1
var skin := {}
var attic_targets := {}
var style := ""
var next_style := ""
var unseen_styles: Array = []
var swap := {}
var skin_fade := 1.
var ball: MeshInstance3D
var home_ball: MeshInstance3D
var ball_metal: Array = []
var pot_hand := ""
var pot_goal := Vector3.ZERO
var pot_shift := Vector3.ZERO
## How high the seat floats now, and where it is heading (see [constant LIFT_MAX]).
var seat_lift := 0.
var seat_lift_goal := 0.
## The weightless tide's own sinking of the room, on top of the floating seat.
var spell_drop := 0.

func _ready() -> void:
	used_tint.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	used_tint.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	used_tint.albedo_color=Color(.055,.035,.055,.72)
	hover_tint.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	hover_tint.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	hover_tint.blend_mode=BaseMaterial3D.BLEND_MODE_ADD
	hover_tint.albedo_color=Color(.20,.15,.08,1.)
	add_child(room)
	models = load("res://environments/magic_cottage/workshop.res").instantiate()
	spell_surfaces = load("res://environments/magic_cottage/spell_surfaces.res")
	room.add_child(models)
	_read_layout()
	for node in models.get_children():
		homes[str(node.name)] = node.position
		if node is MeshInstance3D: prepare_room_materials(node)
	for id in ["Atlas","Herbal","Journal","Jug","Coffer"]:
		targets[id] = [homes[id],.24 if id!="Coffer" else .31]
	models.get_node("Recipe").visible = false
	for i in 6:
		var id := "Dose%d"%i
		targets[id] = [homes[id],.195]
	targets["Plant"] = [SOIL,.31]
	targets["Kettle"] = [BROTH,.47]
	targets["MirrorSeal"] = [homes.MirrorSeal,.22]
	attic_targets = targets.duplicate()
	build_crystal_ball()
	var atlas: Texture2D = load("res://environments/magic_cottage/star-atlas.jpg")
	for pos in [ARCH,Vector3(-3.50,1.99,-5.18),Vector3(3.50,1.99,-5.18)]:
		var surface := MeshInstance3D.new()
		var plane := QuadMesh.new()
		plane.size = Vector2(5.32,4.46) if pos==ARCH else Vector2(1.26,2.60)
		surface.mesh = plane
		surface.position = pos
		var mat := ShaderMaterial.new()
		mat.shader = SkyShader
		mat.set_shader_parameter("charts",atlas)
		mat.set_shader_parameter("pane",signf(pos.x))
		surface.material_override = mat
		room.add_child(surface)
		sky_panes.append(surface)
		skies.append(mat)
	room.add_child(plant)
	var pigment := ShaderMaterial.new()
	pigment.shader = preload("botanical.gdshader")
	plant.material_override = pigment
	room.add_child(kettle_marks)
	bookmark = gem(room,.029,Color("#ffdf83"))
	bookmark.visible = false
	room.add_child(plant_glow)
	room.add_child(pearls)
	vapour = infusion(false)
	vapour.position = BROTH
	water = infusion(true)
	water.visible = false
	ivy_growth.shader = preload("ivy_growth.gdshader")
	wall_ivy.mesh = load("res://environments/magic_cottage/wall_ivy.res")
	wall_ivy.material_override = ivy_growth
	wall_ivy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	wall_ivy.visible = false
	room.add_child(wall_ivy)
	add_child(volume)
	volume.archive = archive
	volume.atlas = atlas
	for hand in ["left_hand","right_hand"]:
		var wand := Wand.new()
		wand.set_style(wand_style)
		add_child(wand)
		wands[hand] = wand
		var dot := gem(room,.021,Color("#ffe7a1"))
		dot.visible = false
		focus_lamps[hand] = dot
		beams[hand] = beam()
	volume.closed.connect(func():
		if open_shelf!="": models.get_node(open_shelf).visible = true
		open_shelf = "")
	room.add_child(sound)
	archive.load_journals()
	archive.enter(Clock.milliseconds(),wall())
	redraw_plant()
	var wanted := style
	style = ""
	set_style(wanted)
	if OS.is_debug_build(): diagnose()

## Debug builds only: [debug] cottage_* keys in the player's settings strip one cost at a time for
## headset A/B (flat skies, no room model). Release builds never read them.
func diagnose() -> void:
	var config := ConfigFile.new()
	if config.load(archive.directory.get_base_dir().path_join("player_settings.cfg")) != OK: return
	if bool(config.get_value("debug","cottage_flat_sky",false)):
		var flat := StandardMaterial3D.new()
		flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		flat.albedo_color = Color(.011,.020,.063)
		for node in room.get_children():
			if node is MeshInstance3D and node.material_override is ShaderMaterial and skies.has(node.material_override): node.material_override = flat
	if bool(config.get_value("debug","cottage_no_room",false)): models.visible = false
	print("COTTAGE_DIAGNOSE ", {"flat_sky":config.get_value("debug","cottage_flat_sky",false),"no_room":not models.visible})

## The ball that changes the room, and beside it a small one holding the attic: the way home.
func build_crystal_ball() -> void:
	const Stand := preload("crystal_stand.gd")
	var metal := StandardMaterial3D.new()
	metal.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	metal.vertex_color_use_as_albedo = true
	metal.vertex_color_is_srgb = true
	ball_metal = [metal,metal.duplicate()]
	room_materials[metal] = ball_metal[1]
	var shaft := Stand.new().shaft()
	var base := Stand.new().foot()
	var cradle := Stand.new().cradle()
	for part in [[BALL,.16],[HOME_BALL,.095]]:
		var at: Vector3 = part[0]
		var radius: float = part[1]
		var height := at.y-radius*1.68
		var stem := stand_part(room,shaft,radius)
		stem.position = Vector3(at.x,height*.5,at.z)
		stem.scale.y = height
		stem.set_meta("rest",height)
		var foot := stand_part(room,base,radius)
		foot.position = Vector3(at.x,0.,at.z)
		var glass := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = radius
		sphere.height = radius*2.
		sphere.radial_segments = 32
		sphere.rings = 15
		glass.mesh = sphere
		glass.position = at
		glass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := ShaderMaterial.new()
		mat.shader = BallShader
		glass.material_override = mat
		room.add_child(glass)
		# The cup rides with the glass. Only the fluted shaft stretches on seat lift.
		stand_part(glass,cradle,radius)
		glass.set_meta("rest",at)
		glass.set_meta("stand",[stem,foot])
		if at == BALL:
			ball = glass
		else:
			home_ball = glass
			mat.set_shader_parameter("home",true)
			mat.set_shader_parameter("scene",load("res://backgrounds/previews/magic_cottage.jpg"))

func stand_part(parent: Node3D, mesh: Mesh, radius: float) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = ball_metal[1]
	part.scale = Vector3.ONE*radius
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part

func style_room(id: String) -> String:
	if id == "": return "res://environments/magic_cottage/workshop.res"
	return "res://environments/magic_cottage/skins/%s/room.res" % id

## The next room the ball will open: every skin once, in a random order, before any repeats.
func pick_next_style() -> void:
	unseen_styles.erase(style)
	if unseen_styles.is_empty():
		unseen_styles = Skins.SKINS.keys()
		unseen_styles.erase(style)
	next_style = "" if unseen_styles.is_empty() else str(unseen_styles.pick_random())
	if next_style != "": ball.material_override.set_shader_parameter("scene",load("res://environments/magic_cottage/skins/%s/preview.jpg" % next_style))
	place_balls()

## At short distances a wide film can pass through the glass or its stand.
## Fold them away together with the hit target, without drawing a new destination.
func place_balls() -> void:
	if not ball: return
	place_ball(ball, "Ball", .19, next_style != "")
	place_ball(home_ball, "Home", .125, style != "")

func place_ball(glass: MeshInstance3D, id: String, radius: float, shown: bool) -> void:
	if shown and movie and has_landscape:
		var inverse := film_pose.affine_inverse()
		if film_radius > 0.: inverse = inverse.rotated(Vector3.FORWARD, film_rotation)
		var center := inverse * glass.position
		var feet := inverse * Vector3(glass.position.x, 0., glass.position.z)
		# Project the whole upright into film coordinates, including screen roll.
		var bounds := AABB(center, Vector3.ZERO).expand(feet).grow(radius)
		if film_radius > 0.: shown = not _arc_crosses(bounds)
		else: shown = not bounds.intersects(AABB(Vector3(-film_size.x, -film_size.y, 0.) * .5, Vector3(film_size.x, film_size.y, 0.)))
		if shown and vista and vista.ocean:
			var stand := AABB(glass.position,Vector3.ZERO).expand(Vector3(glass.position.x,0.,glass.position.z))
			shown = not vista.ocean.blocks_view(stand.grow(radius),glass.visible)
	if glass.visible != shown:
		glass.visible = shown
		for part in glass.get_meta("stand"): part.visible = shown
	if not shown:
		targets.erase(id)
	elif targets.has(id):
		targets[id][0] = glass.position
	else:
		targets[id] = [glass.position, radius]

## Check only the slice of the cylinder spanning the stand, not the empty
## space between the tangent plane and the curved screen.
func _arc_crosses(bounds: AABB) -> bool:
	var width := MediaSurface.curve_span(film_size, film_rotation)
	var height := MediaSurface.curve_span(Vector2(film_size.y, film_size.x), film_rotation)
	var side := film_radius * sin(.5 * width / film_radius)
	if bounds.position.y > height * .5 or bounds.end.y < -height * .5: return false
	if bounds.position.x > side or bounds.end.x < -side: return false
	var inner := clampf(0., bounds.position.x, bounds.end.x)
	var outer := minf(side, maxf(absf(bounds.position.x), absf(bounds.end.x)))
	var square := film_radius * film_radius
	return bounds.end.z >= film_radius - sqrt(maxf(0., square - inner * inner)) \
		and bounds.position.z <= film_radius - sqrt(maxf(0., square - outer * outer))

## Set while a co-watch room fixes the scene: the crystal balls do nothing.
var style_locked := false

## Dims the room, changes it and lights it again. "" is the attic.
func choose_style(id: String) -> void:
	if not swap.is_empty() or id == style or (id != "" and not Skins.SKINS.has(id)): return
	swap = {"to":id}
	ResourceLoader.load_threaded_request(style_room(id))
	sound.cue("attune",ball.position,-8.,1.,2)

## Changes the room at once.
func set_style(id: String) -> void:
	if id != "" and not Skins.SKINS.has(id): id = ""
	if id == "":
		if not skin.is_empty(): apply_skin({})
	else:
		apply_skin({"scene":_loaded_room(id),"view":Skins.SKINS[id].view,"targets":Skins.SKINS[id].targets})
	var changed := id != style
	style = id
	place_seat()
	pick_next_style()
	# A style's own hall and window view compile the first time it is shown.
	if changed and is_node_ready(): warm_entry()
	if changed: style_changed.emit(style)

func _loaded_room(id: String) -> PackedScene:
	var path := style_room(id)
	if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_LOADED:
		return ResourceLoader.load_threaded_get(path)
	return load(path)

func _read_layout() -> void:
	screen_front = models.get_meta("screen_front", PackedFloat32Array())
	screen_opening = models.get_meta("screen_opening", 0.)
	has_landscape = models.has_node("Landscape")
	animated_landscape = has_landscape and models.get_node("Landscape").mesh.get_surface_count() > 1
	has_relief = animated_landscape and models.get_node("Landscape").mesh.surface_get_material(0).resource_name == "vista"
	screen_over = models.get_meta("screen_over", PackedFloat32Array())

## Restyles the same hall in place: another packed room with the same nodes, another view through
## the windows, and only the listed things left to play with. An empty skin is the attic itself.
## The plant, its clock and the film screen carry over.
func apply_skin(next: Dictionary) -> void:
	for hand in ["left_hand","right_hand"]: cancel(hand)
	if vista:
		vista.quiet()
		room.remove_child(vista)
		vista.queue_free()
		vista = null
	pot_shift = Vector3.ZERO
	if volume.visible: volume.close(true)
	reset_spell()
	open_shelf = ""
	skin = next
	# Avoid loading the observatory as an eager fallback on every skin change.
	var scene: PackedScene = skin.scene if skin.has("scene") else _loaded_room("")
	room.remove_child(models)
	models.queue_free()
	models = scene.instantiate()
	room.add_child(models)
	room.move_child(models, 0)
	_read_layout()
	room_materials.clear()
	room_materials[ball_metal[0]] = ball_metal[1]
	room_shaders.clear()
	outdoor_motion = null
	moving_materials.clear()
	outdoor_activity = FILM_ACTIVITY if movie else 1.
	close_vessels.clear()
	bench_pot = null
	var incoming: String = skin.get("view","")
	if has_relief and Vessels.SCHEMES.has(incoming):
		for key in ["Jug","Planter"]:
			var vessel := models.get_node(key) as MeshInstance3D
			# The bench is over six metres away. Prepare both meshes once, so
			# picking one up changes no material and allocates no geometry.
			vessel.mesh = Vessels.new().make(incoming,key=="Jug",high_quality,true)
			close_vessels[key] = Vessels.new().make(incoming,key=="Jug",high_quality)
			vessel.set_surface_override_material(0,null)
	var hidden: Array = skin.get("hidden", [])
	# A skin with a hall of its own has no bookshelf or hearth: stand-ins keep their names
	# answering, and what the skin did keep is taken from where it now stands.
	for id in homes:
		if models.has_node(id): continue
		var absent := MeshInstance3D.new()
		absent.name = id
		absent.position = homes[id]
		models.add_child(absent)
	for node in models.get_children(): homes[str(node.name)] = node.position
	for node in models.get_children():
		if node is MeshInstance3D: prepare_room_materials(node)
		node.visible = str(node.name) != "Recipe" and not hidden.has(str(node.name))
	targets = attic_targets.duplicate()
	if skin.has("targets"):
		for id in attic_targets:
			if not skin.targets.has(id): targets.erase(id)
	var view := str(skin.get("view", ""))
	if has_relief and outdoor_motion and not view.is_empty():
		vista = Vista.new()
		room.add_child(vista)
		for receiver: ShaderMaterial in room_shaders.values():
			if receiver.shader in [preload("motion/bounce.gdshader"),preload("vistas/deep_sea/deck.gdshader")]:
				vista.receivers.append(receiver)
		vista.setup(view,high_quality,scene_settings,models.get_node("Landscape").get_active_material(0),moving_materials)
		if vista.ocean: vista.ocean.furnish(models)
		vista.film(movie)
	for pane in sky_panes: pane.visible = skin.is_empty() or not has_landscape
	if skin.is_empty() or not has_landscape:
		var outdoors: Shader = SkyShader if view == "" else load("res://environments/magic_cottage/views/%s.gdshader" % view)
		for mat in skies: mat.shader = outdoors
	kettle_marks.visible = skin.is_empty()
	vapour.visible = skin.is_empty()
	place_seat()
	pick_next_style()
	apply_room_light()

func wall() -> int:
	return int(Time.get_unix_time_from_system())

func set_wand_style(style: String) -> void:
	wand_style = Wand.valid_style(style)
	for wand in wands.values(): wand.set_style(wand_style)

## Floats the seat (metres above the floor it stands on). It glides there, so the sitter watches the
## room sink while the setting is dragged; at_once is for opening the room.
func set_seat_lift(meters: float, at_once := false) -> void:
	seat_lift_goal = clampf(meters,0.,LIFT_MAX)
	if at_once:
		seat_lift = seat_lift_goal
		place_seat()

## The room sinks by the floating seat and the tide; the settle and the crystal balls by the
## sitter's hand rise as far within it, so they stay where they were around the sitter.
func place_seat() -> void:
	room.position.y = -(seat_lift+spell_drop)
	_place_keepsakes()
	if spell != 0 and homes.has("Settle") and models.has_node("Settle"):
		models.get_node("Settle").position = Vector3(homes.Settle)+Vector3.UP*seat_lift
	# The ball rises on a longer stem; its foot stays on the floor.
	for glass in [ball,home_ball]:
		if glass == null: continue
		var rest: Vector3 = glass.get_meta("rest")
		glass.position = rest+Vector3.UP*seat_lift
		var stem: MeshInstance3D = glass.get_meta("stand")[0]
		var height: float = stem.get_meta("rest")+seat_lift
		stem.scale.y = height
		stem.position.y = height*.5
	place_balls()

func refresh_environment() -> void:
	if vista: vista.configure(scene_settings)

func _place_keepsakes() -> void:
	if not vista: return
	vista.keepsakes.position.y = seat_lift
	for key in vista.keepsakes.targets:
		if movie:
			targets.erase(key)
		else:
			var hit: Array = vista.keepsakes.targets[key]
			targets[key] = [hit[0]+vista.keepsakes.position, hit[1]]

func _table_ray(ray: Variant) -> Array:
	if ray == null or ray.is_empty(): return []
	var r := local_ray(ray)
	r[0] -= vista.keepsakes.position
	return r

## A thin guide ray from the wand tip; aim() stretches it to what the wand is about to use.
func beam() -> MeshInstance3D:
	var item := MeshInstance3D.new()
	var rod := CylinderMesh.new()
	rod.top_radius = .0026
	rod.bottom_radius = .0026
	rod.height = 1.
	rod.radial_segments = 6
	rod.rings = 0
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(1.,.90,.62,.5)
	rod.material = mat
	item.mesh = rod
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	item.visible = false
	add_child(item)
	return item

func show_beam(hand: String, from: Vector3, to: Vector3, strength: float) -> void:
	var item: MeshInstance3D = beams[hand]
	var length := from.distance_to(to)
	item.visible = length > .05
	if not item.visible: return
	item.global_transform = Transform3D(Basis(Quaternion(Vector3.UP,(to-from)/length)).scaled_local(Vector3(1.,length,1.)),(from+to)*.5)
	(item.mesh.material as StandardMaterial3D).albedo_color.a = strength

## The usable thing closest to the ray within GUIDE_ANGLE, as [id, distance along the ray], or [].
func near_target(ray: Array) -> Array:
	var r := local_ray(ray)
	var best := GUIDE_ANGLE
	var found := []
	for id in targets:
		if id=="Kettle": continue
		var center: Vector3 = targets[id][0]+node_offset(id)
		var v := center-Vector3(r[0])
		var depth := v.dot(r[1])
		if depth<=.2: continue
		var miss := maxf(0.,(v-Vector3(r[1])*depth).length()-float(targets[id][1]))
		var angle := atan2(miss,depth)
		if angle<best:
			best = angle
			found = [id,depth]
	return found

## Furthest an item carried along this room ray can sit while staying inside HOLD_MIN..HOLD_MAX.
func hold_reach(origin: Vector3, dir: Vector3) -> float:
	var reach := INF
	for axis in 3:
		if absf(dir[axis])<.0001: continue
		var wall: float = HOLD_MAX[axis] if dir[axis]>0. else HOLD_MIN[axis]
		reach = minf(reach,(wall-origin[axis])/dir[axis])
	return maxf(.35,reach)

## B: close an open book, otherwise end a wand ability early. False when there is nothing to end.
func back() -> bool:
	if ShaderWarmup.covering(self): return false
	if volume.visible:
		volume.close(true)
		return true
	if spell >= WandSpells.FIRE:
		reset_spell()
		sound.cue("attune",BROTH,-9.,.72,2)
		return true
	return false

## Books whose pages the shader warm-up still has to draw once (see shader_warm_step).
var _book_warm: Array = []

## Each style pays for its actual materials once. Entering the attic from a
## different room must also warm the books, spell batches and apparitions.
func warm_entry() -> void:
	# Include a new material revision even on a debug upgrade with the same display version.
	var key := (MOTION_WARM_PREFIX if outdoor_motion else WARM_PREFIX) + style
	if not ShaderWarmup.instance or ShaderWarmup.instance.warmed(key) or ShaderWarmup.covering(self): return
	if skin.is_empty():
		prepare_books()
		_prepare_magic()
		_prepare_apparitions()
	# Draw the real overlay materials under the veil, without a fake hover or
	# spending an ingredient. The wider culling during warm-up shows both.
	if not has_node("WarmOverlays"):
		var holder := Node3D.new()
		holder.name = "WarmOverlays"
		holder.visible = false
		add_child(holder)
		for material in [hover_tint, used_tint]:
			var sample := MeshInstance3D.new()
			sample.mesh = QuadMesh.new()
			sample.material_override = material
			sample.position = SEAT + Vector3.FORWARD
			sample.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(sample)
	ShaderWarmup.cover(self, key)

func _prepare_magic() -> void:
	if magic: return
	magic = WandSpells.new()
	magic.surfaces = spell_surfaces
	magic.sound = sound
	room.add_child(magic)
	magic.set_room_light(brightness*light_fraction)

func _prepare_apparitions() -> void:
	if show_fx: return
	show_fx = Apparitions.new()
	room.add_child(show_fx)
	show_fx.set_room_light(brightness*light_fraction)

## Build the open book parked, then draw its pages behind the veil.
func prepare_books() -> void:
	volume.prepare()
	volume.model.process_mode = Node.PROCESS_MODE_DISABLED
	_book_warm = BOOKS.values()

## Called by the shader warm-up once per step: paints the next book's first spread into the page
## targets, drawn that frame. True while it did something, so the warm-up waits for the last one.
func shader_warm_step() -> bool:
	# A book the viewer opened meanwhile is left alone (the warm-up itself shows the parked book for single frames).
	if _book_warm.is_empty() or open_shelf != "": return false
	volume.warm_page(str(_book_warm.pop_front()), wall())
	return true

func open_book(id: String) -> void:
	if open_shelf!="": models.get_node(open_shelf).visible = true
	var shelf: Node3D = models.get_node(id)
	open_shelf = id
	volume.open(BOOKS[id],eye,wall(),shelf.global_transform)
	shelf.visible = false
	journal_stale = wall()-archive.unlocked_at>3600

func gem(parent: Node, radius: float, color: Color) -> MeshInstance3D:
	var item := MeshInstance3D.new()
	var orb := SphereMesh.new()
	orb.radius = radius
	orb.height = radius*2.
	orb.radial_segments = 8
	orb.rings = 4
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	orb.material = mat
	item.mesh = orb
	parent.add_child(item)
	return item

## Reuse one draw for each continuous effect, including both states of the brew.
func infusion(pour: bool) -> MultiMeshInstance3D:
	var item := MultiMeshInstance3D.new()
	item.name = "Pour" if pour else "Steam"
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = QuadMesh.new()
	batch.instance_count = 42 if pour else 24
	for i in batch.instance_count: batch.set_instance_transform(i,Transform3D.IDENTITY)
	batch.custom_aabb = AABB(Vector3(-5,-1,-6),Vector3(10,6,10)) if pour else AABB(Vector3(-.65,-.2,-.65),Vector3(1.3,2.2,1.3))
	item.multimesh = batch
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shader := ShaderMaterial.new()
	shader.shader = preload("infusion.gdshader")
	shader.set_shader_parameter("pouring",pour)
	item.material_override = shader
	room.add_child(item)
	return item

func clear(parent: Node) -> void:
	for node in parent.get_children():
		parent.remove_child(node)
		node.queue_free()

func redraw_plant() -> void:
	plant.build(archive.species,archive.stage)
	plant.position = SOIL
	clear(plant_glow)
	clear(pearls)
	if archive.wet:
		for i in 9:
			gem(pearls,.006+(i%3)*.002,Color("#a7eaff"))
	if archive.stage == 2:
		for i in 7:
			var star := gem(plant_glow,.0045+(i%3)*.001,Specimen.PALETTE[archive.species])
			star.scale = Vector3(.7,1.7,.7)

func align_to(pose: Transform3D, yaw := 0., offset := Vector3.ZERO) -> void:
	var basis_y := Basis(Vector3.UP,yaw)*preload("res://scripts/seat_placement.gd").upright(pose.basis)
	global_transform = Transform3D(basis_y,pose.origin-basis_y*(SEAT+offset))
	eye = pose
	aligned = true

func present(shown: bool) -> void:
	if visible and not shown:
		for hand in wands: cancel(hand)
		volume.close()
		if open_shelf!="": models.get_node(open_shelf).visible = true
		open_shelf = ""
		sound.quiet()
		if vista: vista.quiet()
		if spell >= WandSpells.FIRE: reset_spell()
	visible = shown
	if shown and pending_spell >= 0:
		var id := pending_spell
		pending_spell = -1
		display_spell(id)

func local_ray(ray: Array) -> Array:
	return [room.to_local(ray[0]),(room.global_transform.basis.inverse()*Vector3(ray[1])).normalized()]

func node_offset(id: String) -> Vector3:
	var group := "Dresser" if id=="Plant" else "Kettle" if id=="Kettle" else id
	if not homes.has(group): return Vector3.ZERO
	return Vector3(models.get_node(group).position)-Vector3(homes[group])

func target(ray: Array, only := "") -> String:
	var r := local_ray(ray)
	var best := film_distance(r)
	var found := ""
	for id in targets:
		if only!="" and only!=id: continue
		# The cauldron only answers an ingredient carried to it; pressing it alone does nothing.
		if id=="Kettle" and only!="Kettle": continue
		var center: Vector3 = targets[id][0]+node_offset(id)
		var v := center-Vector3(r[0])
		var depth := v.dot(r[1])
		if depth<=0.: continue
		var d := (v-Vector3(r[1])*depth).length()
		var radius: float = targets[id][1]
		if d>radius: continue
		var hit := depth-sqrt(maxf(0.,radius*radius-d*d))
		if hit<best:
			found = id
			best = hit
	return found

func dose_busy(id: int) -> bool:
	if id in archive.batch or flying.has(id): return true
	for h in held.values():
		if h.id=="Dose%d"%id: return true
	return false

func refresh_shelf() -> void:
	for id in Discovery.MATERIALS.size():
		models.get_node("Dose%d"%id).material_overlay = used_tint if dose_busy(id) else hover_tint if hovered.values().has("Dose%d"%id) else null

## The scene object that glows for a target, or null (the movie surface and empty space have none).
func hover_node(id: String) -> GeometryInstance3D:
	if id=="Plant": return plant
	if id=="Ball": return ball
	if id=="Home": return home_ball
	if id=="" or not homes.has(id): return null
	return models.get_node(id) as GeometryInstance3D

func set_hover(hand: String, id: String) -> void:
	var was: String = hovered.get(hand,"")
	if was==id: return
	if id=="": hovered.erase(hand)
	else:
		hovered[hand] = id
		pulse.emit(hand,.10,.018)
	for each in [was,id]:
		if each=="" or each.begins_with("Dose"): continue
		if vista and each.begins_with("Keep"):
			vista.keepsakes.hover(each,hovered.values().has(each))
			continue
		var node := hover_node(each)
		if each=="Ball" or each=="Home":
			node.material_override.set_shader_parameter("focused",hovered.values().has(each))
		elif node: node.material_overlay = hover_tint if hovered.values().has(each) else null
	refresh_shelf()

func film_distance(r: Array) -> float:
	if not movie: return INF
	if film_radius > 0.:
		var inverse := film_pose.affine_inverse()
		var ray := inverse.basis * Vector3(r[1])
		return MediaSurface.hit_cylinder(film_size, film_radius, film_rotation, inverse * Vector3(r[0]), ray.normalized())
	return screen_distance_in_ray(r,film_pose,film_size)

func screen_distance_in_ray(r: Array, pose: Transform3D, size: Vector2) -> float:
	var inverse := pose.affine_inverse()
	var start: Vector3 = inverse * Vector3(r[0])
	var point: Variant = Plane(Vector3.BACK, 0.).intersects_ray(start, inverse.basis * Vector3(r[1]))
	if point == null or absf(point.x) > size.x * .5 or absf(point.y) > size.y * .5: return INF
	return start.distance_to(point)

func film_in_ray(r: Array) -> bool:
	return is_finite(film_distance(r))

func idle_mirror(ray: Array) -> float:
	if movie or volume.visible or spell >= WandSpells.FIRE: return INF
	return screen_distance_in_ray(local_ray(ray),preload("film_screen.gd").HOME,Vector2(4.5,2.55))

func press(hand: String,ray: Variant) -> bool:
	if not visible or ray==null or owners.has(hand) or ShaderWarmup.covering(self): return false
	if volume.visible:
		# An open book takes every press: on a page it turns, anywhere else it goes back to the shelf.
		var action := volume.hit(ray)
		if action!="":
			volume.press(hand,action)
			pulse.emit(hand,.15,.025)
		else:
			volume.close(true)
			pulse.emit(hand,.20,.03)
		owners[hand] = true
		return true
	var id := target(ray)
	if vista and id.begins_with("Keep"):
		if not vista.keepsakes.press(hand,id,_table_ray(ray)): return false
		owners[hand] = true
		pulse.emit(hand,.23,.035)
		return true
	if spell >= WandSpells.FIRE and not volume.visible:
		var r := local_ray(ray)
		var tip: Vector3 = r[0]+r[1]*Wand.LENGTH
		var can_cast := id in ["","Plant","Kettle"]
		if not can_cast and magic.raid:
			var center: Vector3=targets[id][0]+node_offset(id)
			var reach:=maxf(0.,tip.distance_to(center)-float(targets[id][1]))
			can_cast=magic.raid.first_hit(tip,tip+Vector3(r[1])*reach,.07)!=null
		if can_cast:
			if film_in_ray(r): return false
			magic.cast(hand,tip,r[1],models)
			pulse.emit(hand,.40,.05)
			owners[hand] = true
			return true
	if id=="":
		if not is_finite(idle_mirror(ray)): return false
		owners[hand] = "film_library"
		return true
	if id=="Ball" or id=="Home":
		if not style_locked: choose_style(next_style if id=="Ball" else "")
		else: style_refused.emit()
		pulse.emit(hand,.35,.05)
		owners[hand] = true
		return true
	if id=="Jug" or id.begins_with("Dose"):
		if id.begins_with("Dose") and (dose_busy(int(id.right(1))) or flying.size()+archive.batch.size()>=3):
			owners[hand] = true
			return true
		if id=="Jug":
			for h in held:
				if held[h].id=="Jug": return false
		var source: MeshInstance3D = models.get_node(id)
		var item := MeshInstance3D.new()
		item.mesh = close_vessels.get(id,source.mesh)
		for surface in source.mesh.get_surface_count():
			item.set_surface_override_material(surface,source.get_surface_override_material(surface))
		room.add_child(item)
		item.position = source.position
		if id=="Jug": source.visible=false
		held[hand]={"id":id,"node":item,"depth":item.global_position.distance_to(ray[0]),"pour":0.}
		set_hover(hand,"")
		refresh_shelf()
		pulse.emit(hand,.30,.04)
	elif BOOKS.has(id):
		open_book(id)
		pulse.emit(hand,.25,.04)
	elif id=="Plant":
		if not grab_pot(hand,ray): return false
	elif id=="Coffer": sound.cue("coffer",homes.Coffer)
	elif id=="MirrorSeal": scene_time = (floorf(scene_time/8.)+1.)*8.
	else: return false
	owners[hand] = true
	return true

## The trigger on the plant brings pot and plant to that hand for a close look, like everything else
## picked up here; letting go sends them back to the bench. The other hand can still water it there.
func grab_pot(hand: String, ray: Variant) -> bool:
	if not visible or ray == null or pot_hand != "" or volume.visible or owners.has(hand) or held.has(hand): return false
	if target(ray,"Plant") != "Plant": return false
	pot_hand = hand
	if close_vessels.has("Planter") and not bench_pot:
		var pot := models.get_node("Planter") as MeshInstance3D
		bench_pot = pot.mesh
		pot.mesh = close_vessels.Planter
	set_hover(hand,"")
	pulse.emit(hand,.30,.04)
	return true

func release_pot(hand: String) -> bool:
	if hand != pot_hand: return false
	pot_hand = ""
	pot_goal = Vector3.ZERO
	pulse.emit(hand,.15,.02)
	return true

## `wandless`: the ray starts at the head (eyes on Space Pro, a mouse, head pointing), so a wand on
## it would hang in front of the eyes; it works the room without the wand or its guide beam, the
## focus dot marking what it is on.
func aim(hand: String,ray: Variant,delta: float,wandless := false) -> void:
	if not wands.has(hand) or ShaderWarmup.covering(self): return
	if hand == pot_hand:
		if ray == null or not visible: release_pot(hand)
		else:
			# Held a forearm's length out, a little below the line of sight.
			var reach := local_ray(ray)
			pot_goal = Vector3(reach[0])+Vector3(reach[1])*.38+Vector3(0,-.10,0)-SOIL-node_offset("Plant")
			wands[hand].visible = false
			focus_lamps[hand].visible = false
			beams[hand].visible = false
			return
	if ray==null or not visible:
		cancel(hand)
		return
	wands[hand].aim(ray[0],ray[1])
	if vista and vista.keepsakes.hand == hand: vista.keepsakes.aim(hand,_table_ray(ray),delta)
	if wandless: wands[hand].visible = false
	if spell >= WandSpells.FIRE:
		var wand_ray := local_ray(ray)
		magic.track(hand,room.to_local(wands[hand].tip.global_position),wand_ray[1],not wandless)
	var dest := ""
	var pointed := ""
	if held.has(hand): dest = "Plant" if held[hand].id=="Jug" else "Kettle"
	var paper: Dictionary = volume.aim(hand,[wands[hand].tip.global_position,ray[1]],delta,not held.has(hand) and not owners.has(hand)) if volume.visible else {}
	if paper.is_empty():
		pointed = target(ray,dest)
	set_hover(hand,"" if held.has(hand) else pointed)
	var dot: Node3D = focus_lamps[hand]
	var mirror_depth := idle_mirror(ray) if pointed=="" and paper.is_empty() and not held.has(hand) else INF
	dot.visible = pointed!="" or not paper.is_empty() or is_finite(mirror_depth)
	if not paper.is_empty():
		dot.global_position=paper.point+volume.global_basis.z*.005
		dot.scale=Vector3.ONE*.24
	elif pointed!="":
		dot.scale=Vector3.ONE
		var center: Vector3 = targets[pointed][0]+node_offset(pointed)
		dot.position = center + (room.to_local(ray[0])-center).normalized()*float(targets[pointed][1])
	elif is_finite(mirror_depth):
		dot.scale=Vector3.ONE
		dot.global_position=ray[0]+ray[1]*(mirror_depth-.028)
	wands[hand].cast(pointed!="" or is_finite(mirror_depth) or held.has(hand) or volume.turn_hand==hand)
	if vista and pointed.begins_with("Keep"): dot.scale = Vector3.ONE*.31
	var tip: Vector3 = wands[hand].tip.global_position
	if held.has(hand) or volume.closing: beams[hand].visible = false
	elif dot.visible: show_beam(hand,tip,dot.global_position,.65)
	else:
		var near := near_target(ray) if not volume.visible else []
		if near.is_empty(): beams[hand].visible = false
		else: show_beam(hand,tip,ray[0]+Vector3(ray[1])*float(near[1]),.38)
	if wandless:
		beams[hand].visible = false
		# Aimed from the head, the dot would cover the page being read or the film.
		if movie or not paper.is_empty() or not HeadDot.shown(hand): dot.visible = false
	if vista and vista.keepsakes.hand == hand:
		dot.visible = false
		beams[hand].visible = false
	if not held.has(hand): return
	var h: Dictionary = held[hand]
	var r := local_ray(ray)
	var pos: Vector3 = r[0]+Vector3(r[1])*minf(float(h.depth),hold_reach(r[0],r[1]))
	if pointed=="Plant": pos = plant.position+Vector3(-.03,.31,-.23)
	if pointed=="Kettle": pos = BROTH+node_offset("Kettle")+Vector3(-.20,.50,.22)
	var item: MeshInstance3D = h.node
	item.position = item.position.lerp(pos,1.-exp(-delta*14.))
	var pouring: bool = h.id=="Jug" and item.position.distance_to(plant.position+Vector3.UP*.21)<.34
	item.rotation.x = lerp_angle(item.rotation.x,1.03 if pouring else 0.,minf(delta*9.,1.))
	if pouring:
		h.pour += delta
		if not streams.has(hand):
			streams[hand] = water
			water.visible = true
		var lip := item.position+item.basis*(Vector3(0,.171,.271) if skin.is_empty() else Vessels.LIP)
		var earth := plant.position+Vector3(.015,.02,.018)
		water.material_override.set_shader_parameter("spout",lip)
		water.material_override.set_shader_parameter("soil",earth)
		var voice: Dictionary = pour_voice.get(hand,{})
		if voice.is_empty() or scene_time-float(voice.at)>1.35:
			pour_voice[hand] = {"token":sound.cue("pour",earth,-10.,1.,1),"at":scene_time}
		if h.pour>.38 and not archive.wet:
			archive.water(Clock.milliseconds())
			redraw_plant()
			pulse.emit(hand,.50,.12)
	else:
		h.pour = 0.
		stop_stream(hand)

func stop_stream(hand: String) -> void:
	if streams.has(hand):
		water.visible = false
		streams.erase(hand)
	if pour_voice.has(hand):
		sound.stop_voice(int(pour_voice[hand].token))
		pour_voice.erase(hand)

func release(hand: String,ray: Variant) -> bool:
	if vista and vista.keepsakes.hand == hand:
		vista.keepsakes.release(hand,_table_ray(ray))
		owners.erase(hand)
		return true
	var open_films: bool = owners.get(hand) is String
	if not owners.erase(hand): return false
	if open_films:
		if ray!=null and is_finite(idle_mirror(ray)) and target(ray)=="": film_library_requested.emit()
		return true
	if release_pot(hand): return true
	volume.release_hand(hand,ray==null)
	if spell == WandSpells.FISH:
		if ray == null: magic.untrack(hand)
		else:
			var r := local_ray(ray)
			magic.release_fish(hand,r[0]+r[1]*Wand.LENGTH,r[1],models)
	if not held.has(hand): return true
	var h: Dictionary = held[hand]
	held.erase(hand)
	stop_stream(hand)
	var item: MeshInstance3D = h.node
	if h.id=="Jug": models.get_node("Jug").visible=true
	if h.id=="Jug" or ray==null or target(ray,"Kettle")!="Kettle" or flying.size()+archive.batch.size()>=3:
		item.queue_free()
		refresh_shelf()
		return true
	var id := int(str(h.id).right(1))
	flying[id] = hand
	var finish := BROTH+node_offset("Kettle")
	var tween := create_tween()
	var start := item.position
	tween.tween_method(func(t: float):
		item.position = start.lerp(finish,t)+Vector3.UP*(.54*sin(PI*t))
		item.rotation.z=t*2.8
		item.scale=Vector3.ONE*(1.-.82*t)
	,0.,1.,.53)
	tween.tween_callback(func():
		item.queue_free()
		var thrower: String = flying.get(id,"")
		flying.erase(id)
		deposit(id)
		if thrower!="": pulse.emit(thrower,.35,.06)
	)
	return true

func deposit(id: int) -> void:
	var result := archive.add_dose(id,wall())
	refresh_shelf()
	clear(kettle_marks)
	for index in archive.batch.size():
		var bead := gem(kettle_marks,.042,Color.from_hsv(float(archive.batch[index])/6.,.7,1.))
		bead.position = BROTH+Vector3(-.23,.09,.09-index*.17)
	if result.is_empty(): sound.cue("ingredient",BROTH,-5.,.88+.10*archive.batch.size())
	else:
		display_spell(result.effect)
		if result.new: bookmark_time=6.
		if volume.visible and volume.kind=="Recipe": volume.rebuild(wall(),result.new)

func cancel(hand: String) -> void:
	if vista and vista.keepsakes.hand == hand: vista.keepsakes.release(hand,[])
	release_pot(hand)
	volume.release_hand(hand,true)
	if magic: magic.untrack(hand)
	owners.erase(hand)
	stop_stream(hand)
	if wands.has(hand):
		wands[hand].visible = false
		focus_lamps[hand].visible = false
		beams[hand].visible = false
	set_hover(hand,"")
	if held.has(hand):
		if held[hand].id=="Jug": models.get_node("Jug").visible=true
		held[hand].node.queue_free()
		held.erase(hand)
		refresh_shelf()

func display_spell(id: int) -> void:
	reset_spell()
	# A dose still in flight can land while the camera view is up; show it on return.
	if not visible:
		pending_spell = id
		return
	spell = id
	age = 0.
	if id >= WandSpells.FIRE:
		_prepare_magic()
		magic.activate(id)
		for wand: Wand in wands.values(): wand.tint(WandSpells.TINT[id-WandSpells.FIRE])
		sound.cue("attune",BROTH,-5.,1.,2)
		return
	var source := BROTH
	if id in [1,3,5,6]: source = Vector3(3.5,1.99,-4.94)
	elif id in [2,7]: source = ARCH
	elif id in [0,8,9]: source = Vector3(0,2.75,-2.)
	sound.cue("brew_fail" if id<0 else Sound.SCENES[id],source,-5.,1.,2)
	wall_ivy.visible = id==8
	if wall_ivy.visible: ivy_growth.set_shader_parameter("height",0.)
	if id>=0:
		_prepare_apparitions()
		show_fx.open(id)
	for mat in skies: mat.set_shader_parameter("spell",id)

func reset_spell() -> void:
	if spell >= WandSpells.FIRE:
		magic.clear_magic()
		for wand: Wand in wands.values(): wand.tint(Wand.DEFAULT_GLOW)
	sound.quiet()
	spell = -2
	age = 0.
	wall_ivy.visible = false
	if show_fx: show_fx.stop()
	if spell_tint != Color.WHITE or last_flash > 0.:
		spell_tint = Color.WHITE
		last_flash = 0.
		apply_room_light()
	spell_drop = 0.
	for id in homes: models.get_node(id).position=homes[id]
	place_seat()
	vapour.material_override.set_shader_parameter("failure",0.)
	for mat in skies: mat.set_shader_parameter("spell",-2)

func tick(delta: float, now: int, pose: Variant) -> void:
	if archive.advance(now):
		redraw_plant()
		if volume.visible and volume.kind=="Herbal": volume.rebuild(wall())
	if not visible: return
	if pose!=null: eye = pose
	scene_time += delta
	if outdoor_motion:
		# Integrate speed, so starting a film never sends a flock backwards.
		var strength := move_toward(outdoor_activity, FILM_ACTIVITY if movie else 1., delta * .48)
		outdoor_time += delta * (.35 + .65 * strength)
		for material in moving_materials:
			if strength != outdoor_activity: material.set_shader_parameter("activity", strength)
			material.set_shader_parameter("scene_time", outdoor_time)
		outdoor_activity = strength
		if vista and not ShaderWarmup.covering(self):
			if vista.tick(delta,outdoor_time,strength,ambient_enabled): apply_room_light()
	if seat_lift != seat_lift_goal:
		# About half a second to arrive: the sitter sees the room sink as the setting is dragged.
		seat_lift = seat_lift_goal if absf(seat_lift-seat_lift_goal) < .002 else lerpf(seat_lift,seat_lift_goal,1.-exp(-delta*7.))
		place_seat()
	bookmark_time = maxf(0.,bookmark_time-delta)
	bookmark.visible = bookmark_time>0. and skin.is_empty()
	# A warm-up belongs to the current hall until its last frame is restored.
	# Keep a pending menu or co-watch change, then give the next hall its own session.
	if not swap.is_empty() and not ShaderWarmup.covering(self):
		skin_fade = move_toward(skin_fade,0.,delta*3.)
		if skin_fade <= 0. and ResourceLoader.load_threaded_get_status(style_room(swap.to)) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			var to: String = swap.to
			swap = {}
			set_style(to)
		apply_room_light()
	elif skin_fade < 1.:
		skin_fade = move_toward(skin_fade,1.,delta*2.)
		apply_room_light()
	if bookmark.visible:
		bookmark.position = Vector3(homes.Journal)+node_offset("Journal")+Vector3(.14,.32+.038*sin(scene_time*3.),0)
	if spell!=-2 and not (spell >= WandSpells.FIRE and volume.visible):
		age += delta
		if age >= (magic.expires_at if spell >= WandSpells.FIRE else 8.): reset_spell()
		elif spell >= WandSpells.FIRE:
			magic.step(delta,BROTH)
			if not is_equal_approx(magic.flash,last_flash):
				last_flash = magic.flash
				apply_room_light()
			# The wand's colour drains back toward plain gold as the ability runs out.
			var left := clampf((magic.expires_at-magic.elapsed)/magic.expires_at,0.,1.)
			for wand: Wand in wands.values(): wand.tint(Wand.DEFAULT_GLOW.lerp(WandSpells.TINT[spell-WandSpells.FIRE],.25+.75*left))
	if spell==0:
		var lift := pow(sin(PI*age/8.),2.)
		# The viewer rises with the settle: the floor and walls fall away while the furniture
		# drifts around eye height. A playing film keeps the shallow drop so it barely moves.
		var drop := .24 if movie else .80
		spell_drop = drop*lift
		room.position.y = -(seat_lift+spell_drop)
		for id in homes:
			# The hearth and its fire stay on the floor; a floating stone plinth read as a mistake.
			if id in ["Shell","Lead","MirrorSeal","Kettle","Fire","Landscape","PortDesk","StarboardDesk"]: continue
			var rise := seat_lift+drop*lift if id=="Settle" else (.79+.12*sin(age*1.2+float(str(id).length())))*lift
			models.get_node(id).position=Vector3(homes[id])+Vector3.UP*rise
	# Use this frame's lift and spell displacement for both eye rays.
	if vista and vista.ocean:
		var observer := room.to_local(eye.origin) if movie and pose!=null else SEAT+Vector3.UP*(seat_lift+spell_drop)
		if vista.ocean.sync(room.global_transform,film_pose,film_size,film_radius,film_rotation,movie,observer) and movie:
			place_balls()
	pot_shift = pot_shift.lerp(pot_goal,1.-exp(-delta*9.))
	if pot_hand == "" and pot_shift.length_squared() < .000004:
		pot_shift = Vector3.ZERO
		if bench_pot:
			models.get_node("Planter").mesh = bench_pot
			bench_pot = null
	plant.position=SOIL+node_offset("Plant")+pot_shift
	if models.has_node("Planter"): models.get_node("Planter").position = Vector3(homes["Planter"])+node_offset("Plant")+pot_shift
	if targets.has("Plant"): targets["Plant"][0] = SOIL+pot_shift
	kettle_marks.position=node_offset("Kettle")
	if wall_ivy.visible:
		ivy_growth.set_shader_parameter("height",4.50*smoothstep(0.,3.65,age)*(1.-smoothstep(6.2,8.,age)))
	if spell>=0 and spell<10:
		show_fx.step(spell,age,movie,sound)
		var strength:=smoothstep(0.,1.30,age)*(1.-smoothstep(6.4,8.,age))
		spell_tint=Color.WHITE.lerp(Apparitions.TONES[spell],strength*.45)
		apply_room_light()
	if spell == -1:
		vapour.material_override.set_shader_parameter("failure",smoothstep(0.,.23,age)*(1.-smoothstep(6.9,8.,age)))
	for i in pearls.get_child_count():
		var bead: Node3D=pearls.get_child(i)
		var s := (.038+archive.stage*.052)
		bead.position=plant.position+Vector3(cos(i*2.4)*s,.08+(i%4)*(.012+archive.stage*.024),sin(i*2.4)*s)
		bead.scale=Vector3.ONE*(.60+.45*pow(.5+.5*sin(scene_time*3.1+i),4.))
	for i in plant_glow.get_child_count():
		var p: Node3D=plant_glow.get_child(i)
		var a:=scene_time*(.4+.04*(archive.species%5))+i*TAU/7.
		p.position=plant.position+Vector3(cos(a)*.22,.15+fposmod(scene_time*.09+i*.047,.47),sin(a)*.22)
	if skin.is_empty() or not has_landscape:
		for mat in skies:
			mat.set_shader_parameter("clock",scene_time)
			mat.set_shader_parameter("age",age)
	if volume.visible and volume.kind=="Recipe" and journal_stale!=(wall()-archive.unlocked_at>3600):
		journal_stale = not journal_stale
		volume.rebuild(wall())

func set_film(active: bool) -> void:
	if active==movie: return
	movie=active
	if vista:
		if active:
			for hand in wands:
				if vista.keepsakes.hand == hand or str(hovered.get(hand,"")).begins_with("Keep"): cancel(hand)
		vista.film(active)
		_place_keepsakes()
	if has_landscape: place_balls()
	sound.set_movie(active)
	skies[0].set_shader_parameter("playing",movie)

func set_brightness(value: float) -> void:
	if is_equal_approx(brightness,value): return
	brightness=value
	apply_room_light()

func bind_motion(material: ShaderMaterial) -> void:
	material.set_shader_parameter("scene_time", outdoor_time)
	material.set_shader_parameter("activity", outdoor_activity)
	moving_materials.append(material)

## Reuse the baked room's own draw surfaces. Names are Blender material slots,
## not surface indices. The incoming style is set before the public style id.
func moving_interior(item: MeshInstance3D, base: BaseMaterial3D) -> ShaderMaterial:
	var incoming: String = skin.get("view","")
	var slot := base.resource_name
	if slot == "ember":
		var height := Vector2.ZERO
		if incoming == "sun_temple":
			if item.name == &"Shell": height = Vector2(-1.3335, .53)
			if item.name in [&"Library", &"Dresser"]: height = Vector2(-.40125, .12)
		elif incoming == "desert_tent" and item.name == &"Kettle":
			height = Vector2(.22, .26)
		if height.y <= 0.: return null
		var flame := ShaderMaterial.new()
		flame.shader = preload("motion/brazier.gdshader")
		flame.set_shader_parameter("flame_profile", height)
		return flame
	if not base.albedo_texture: return null
	if item.name != &"Shell":
		if not has_relief or item.name not in [&"Library",&"Dresser"]: return null
		return _receiver(item,base,12)
	var kind := 0
	if incoming == "deep_sea" and slot == "floor": kind = 1
	if incoming == "crystal_cave" and slot == "floor": kind = 2
	if incoming == "snow_cabin" and slot == "rock": kind = 3
	if incoming == "tree_house" and slot == "floor": kind = 4
	if has_relief:
		if incoming == "scholar_studio" and slot == "oak": kind = 5
		if incoming == "tea_house" and slot == "floor": kind = 6
		if incoming == "sun_temple" and slot == "rock": kind = 7
		if incoming == "city_loft" and slot == "floor": kind = 8
		if incoming == "captains_cabin" and slot == "floor": kind = 9
		if incoming == "starship" and slot == "rock": kind = 10
		if incoming == "desert_tent" and slot == "floor": kind = 11
	if has_relief and kind == 0:
		if incoming=="snow_cabin" and slot in ["wall","oak","fabric"]: kind = 3
		elif slot in ["wall","oak","fabric","rock"]: kind = 12
	if kind == 0: return null
	return _receiver(item,base,kind)

func _receiver(item: MeshInstance3D, base: BaseMaterial3D, kind: int) -> ShaderMaterial:
	var lit := ShaderMaterial.new()
	lit.shader = preload("vistas/deep_sea/deck.gdshader") if kind==1 else preload("motion/bounce.gdshader")
	lit.set_shader_parameter("detail",base.albedo_texture)
	lit.set_shader_parameter("gain",Vector3(base.albedo_color.r,base.albedo_color.g,base.albedo_color.b))
	if kind!=1:
		lit.set_shader_parameter("origin",item.position)
		lit.set_shader_parameter("kind",kind)
	if kind==12: lit.resource_name = "indirect"
	return lit

func prepare_room_materials(item: MeshInstance3D) -> void:
	if item.mesh == null: return
	for surface in item.mesh.get_surface_count():
		var sheen := item.get_active_material(surface) as ShaderMaterial
		if sheen:
			# Packed held and fixed brass have the same lift. One shared
			# material can follow either model matrix without an extra clock.
			var brass: bool = sheen.resource_name=="sheen" and skin.get("view","")=="deep_sea"
			var key: Variant = &"ocean_brass" if brass else sheen
			if not room_shaders.has(key):
				var local := sheen.duplicate() as ShaderMaterial
				room_shaders[key] = local
				if brass:
					local.shader = preload("vistas/deep_sea/brass.gdshader")
					local.set_shader_parameter("lift",sheen.get_shader_parameter("lift"))
					bind_motion(local)
			item.set_surface_override_material(surface, room_shaders[key])
			if sheen.resource_name == "landscape_motion":
				outdoor_motion = room_shaders[key]
				bind_motion(outdoor_motion)
			continue
		var base := item.get_active_material(surface) as BaseMaterial3D
		if base == null: continue
		if animated_landscape and not skin.is_empty():
			var moving := moving_interior(item,base)
			if moving:
				room_shaders[moving] = moving
				item.set_surface_override_material(surface, moving)
				if moving.resource_name != "indirect": bind_motion(moving)
				continue
		if base.resource_name == "brew" and item.name in [&"Kettle",&"Fire"]:
			var hearth := ShaderMaterial.new()
			hearth.shader = preload("hearth.gdshader")
			hearth.set_shader_parameter("flame", item.name == &"Fire")
			room_shaders[item.name] = hearth
			item.set_surface_override_material(surface, hearth)
			continue
		if not room_materials.has(base): room_materials[base] = base.duplicate()
		item.set_surface_override_material(surface, room_materials[base])

func fade_lights(target_fraction: float, delta: float) -> void:
	var next := move_toward(light_fraction, target_fraction, delta * .85)
	if is_equal_approx(next, light_fraction): return
	light_fraction = next
	apply_room_light()

func apply_room_light() -> void:
	# A change of style passes through the dark.
	var level := brightness * light_fraction * skin_fade
	# Matches the dimming the room had when its colour and its real-time lights both followed the level.
	var baked := pow(level, 1.23)
	# A fireball burst warms nearby stone the way its old point light did, now through the materials.
	var tint := Color(spell_tint.r*(1.+.55*last_flash),spell_tint.g*(1.+.36*last_flash),spell_tint.b*(1.+.16*last_flash))
	for base: BaseMaterial3D in room_materials:
		var material: BaseMaterial3D = room_materials[base]
		var color := base.albedo_color
		if vista and base.resource_name not in ["brew","ember"]:
			color *= Color(vista.fill.x,vista.fill.y,vista.fill.z)
		material.albedo_color = Color(color.r * baked * tint.r, color.g * baked * tint.g, color.b * baked * tint.b, color.a)
		material.emission_energy_multiplier = base.emission_energy_multiplier * level
	for mat: ShaderMaterial in room_shaders.values():
		mat.set_shader_parameter("room_light", Vector3(baked*tint.r, baked*tint.g, baked*tint.b))
		if vista and mat.resource_name == "vessel": mat.set_shader_parameter("fill",vista.fill)
	if vista: vista.light(Vector3(baked*tint.r,baked*tint.g,baked*tint.b))
	for mat in skies: mat.set_shader_parameter("brightness", level)
	for glass in [ball,home_ball]:
		if glass: glass.material_override.set_shader_parameter("room_light", brightness * light_fraction)
	ivy_growth.set_shader_parameter("room_light",level)
	vapour.material_override.set_shader_parameter("room_light",level)
	water.material_override.set_shader_parameter("room_light",level)
	plant.material_override.set_shader_parameter("room_light",level)
	if show_fx: show_fx.set_room_light(level)
	if magic: magic.set_room_light(level)
