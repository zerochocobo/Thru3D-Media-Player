extends RefCounted
## Runtime GLB path used by the prototype, independent from editor-imported scene caches.
const MAX_BYTES := 32 * 1024 * 1024
const MAX_NODES := 4096
const MAX_VERTICES := 1000000
const MAX_SEATS := 1024
const MAX_AREAS := 4096
const MAX_COORDINATE := 256.0
const MIN_SCREEN_SIZE := 0.1
const MAX_SCREEN_SIZE := 100.0

func load_environment(model_path: String, manifest_path: String) -> Dictionary:
	var json_file := FileAccess.open(manifest_path, FileAccess.READ)
	if not json_file or json_file.get_length() > 1024 * 1024: return {"error": "Scene description unavailable"}
	var manifest: Variant = JSON.parse_string(json_file.get_as_text())
	var manifest_error := _validate_manifest(manifest)
	if not manifest_error.is_empty(): return {"error": manifest_error}
	var input := FileAccess.open(model_path, FileAccess.READ)
	if not input or input.get_length() < 20 or input.get_length() > MAX_BYTES:
		return {"error": "Model unavailable or too large"}
	var bytes := input.get_buffer(input.get_length())
	if bytes.decode_u32(0) != 0x46546c67 or bytes.decode_u32(4) != 2 or bytes.decode_u32(8) != bytes.size():
		return {"error": "Invalid GLB header"}
	var length := int(bytes.decode_u32(12))
	if length <= 0 or length > bytes.size() - 20 or bytes.decode_u32(16) != 0x4e4f534a:
		return {"error": "Invalid GLB scene data"}
	var gltf: Variant = JSON.parse_string(bytes.slice(20, 20 + length).get_string_from_utf8())
	if not gltf is Dictionary: return {"error": "Invalid GLB scene data"}
	var validation := _validate_document(gltf)
	if not validation.is_empty(): return {"error": validation}
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var result := document.append_from_file(model_path, state)
	if result != OK: return {"error": "Model could not be loaded (%s)" % error_string(result)}
	var scene := document.generate_scene(state) as Node3D
	if scene == null: return {"error": "Model contains no 3D scene"}
	var nodes := [scene]
	var mesh_count := 0
	var triangle_count := 0
	while not nodes.is_empty():
		var node: Node = nodes.pop_back()
		if node is Camera3D or node is Light3D or node is AnimationPlayer:
			scene.free()
			return {"error": "Prototype accepts static geometry only"}
		if node is MeshInstance3D and node.mesh:
			mesh_count += 1
			for surface in node.mesh.get_surface_count():
				var arrays: Array = node.mesh.surface_get_arrays(surface)
				var source_material := node.mesh.surface_get_material(surface) as StandardMaterial3D
				# 4.7.2 can omit the COLOR_0 switch on the first imported primitive.
				if arrays[Mesh.ARRAY_COLOR] != null and not arrays[Mesh.ARRAY_COLOR].is_empty() and source_material and not source_material.vertex_color_use_as_albedo:
					var normalized := source_material.duplicate() as StandardMaterial3D
					normalized.vertex_color_use_as_albedo = true
					node.set_surface_override_material(surface, normalized)
				triangle_count += (arrays[Mesh.ARRAY_INDEX].size() if arrays[Mesh.ARRAY_INDEX] != null and not arrays[Mesh.ARRAY_INDEX].is_empty() else arrays[Mesh.ARRAY_VERTEX].size()) / 3
		for child in node.get_children(): nodes.append(child)
	follow_seat_detail(scene)
	apply_baked_surfaces(scene, load(LIGHT_PATH) as Texture2D, load(LIGHT_OFF_PATH) as Texture2D,
		load(SCREEN_LIGHT_PATH) as Texture2D if ResourceLoader.exists(SCREEN_LIGHT_PATH) else null)
	var detail := Halls.path(Halls.GRAND, SEAT_DETAIL_NAME)
	apply_seat_lighting(scene, Halls.GRAND, manifest.screen, load(detail) as Texture2D if ResourceLoader.exists(detail) else null)
	return {"root": scene, "manifest": manifest, "stats": {"bytes": bytes.size(), "meshes": mesh_count,
		"triangles": triangle_count, "seats": manifest.seats.size(), "runtime_glb": true}}

## Architecture surfaces carry a tiling scan; the light bake ships beside the GLB
## and is multiplied in by an unlit shader (UV = scan, UV2 = light).
const SURFACE_SHADER := preload("res://shaders/cinema_baked_surface.gdshader")
const METAL_SHADER := preload("res://shaders/cinema_metal.gdshader")
const LIGHT_PATH := "res://environments/grand_cinema/cinema_light.jpg"
const LIGHT_OFF_PATH := "res://environments/grand_cinema/cinema_light_off.jpg"
## Screen light per strip (R/G/B = left/centre/right), scaled by film colour at runtime.
const SCREEN_LIGHT_PATH := "res://environments/grand_cinema/cinema_screen_light.jpg"
const SEAT_SHADER := preload("res://shaders/cinema_baked_seat.gdshader")
## Chairs within reach also answer to the viewer's angle: sheen, screen and lamp reflections.
const NEAR_SEAT_SHADER := preload("res://shaders/cinema_lounge_seat.gdshader")
const SEAT_DETAIL_NAME := "cinema_seat_detail.png"
## Aisle markers dim with the house instead of going out.
const AISLE_FILM_LEVEL := {"StepLed": 0.5, "RowLetter": 0.5}
## The giant hall's are whiter to match the lines beside them, and no brighter in a film for it.
const WHITE_AISLE_FILM_LEVEL := {"StepLed": 0.21, "RowLetter": 0.44}
## The line of light between those lamps keeps this much (y) when the giant hall goes dark, or the middle of its
## broad steps is black. It is the finish of the lamps overhead, which start well above x (metres) and go out.
const STEP_LINE := Vector2(18.0, 0.05)
const VHS_SHADE_SPAN := Vector2(1.016, 1.30)
const VHS_SHADE_PLEATS := Vector3(1.254, -.279, 96.) # build_vhs_room.py lamps()
const VHS_BOWL_SPAN := Vector2(2.105, 2.202) # the opal bowl is brightest underneath
const VHS_PROP_SHADER := preload("res://shaders/cinema_vhs_props.gdshader")
## Same surfaces lit by their own relief and mirroring the room, for headsets that can afford it.
const NearSeats := preload("res://scripts/environments/cinema_near_seats.gd")
const NEAR_PROP_SHADER := preload("res://shaders/cinema_near_props.gdshader")
## Detail maps of the lounge's two prop atlases.
const VHS_PROP_DETAIL := {"SeatDualProps": "cinema_props_detail.png", "SeatDualFurniture": "cinema_furniture_detail.png"}
## Inner faces of the lounge's walls, floor and ceiling, for reflections that stay put.
const VHS_ROOM := [Vector3(-1.86, 0, -.74), Vector3(1.86, 2.405, 3.28)]
const VHS_COUNTER_SHADER := preload("res://shaders/cinema_vhs_counter.gdshader")
const FIXTURE_SHADER := preload("res://shaders/cinema_house_fixture.gdshader")
const PICTURE_TUBE_SHADER := preload("res://shaders/cinema_picture_tube.gdshader")
const PROJECTOR_SHADER := preload("res://shaders/cinema_projector.gdshader")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const VIEWING_LIGHT_LEVELS := {"low": 0.0, "dim": 0.08, "soft": 0.20}

static func apply_baked_surfaces(root: Node, light: Texture2D, light_off: Texture2D = null,
		screen: Texture2D = null, hall_id: String = Halls.GRAND) -> int:
	if light == null:
		return 0
	var count := 0
	var lifts: Dictionary = Halls.HOUSE_LIFT.get(hall_id, {})
	var stored: float = Halls.HOUSE_STORED.get(hall_id, 1.0)
	for node in root.find_children("Hall", "MeshInstance3D", true, false):
		var instance := node as MeshInstance3D
		for surface in instance.mesh.get_surface_count():
			var source := instance.get_active_material(surface) as StandardMaterial3D
			if source == null or source.albedo_texture == null:
				continue
			var material := ShaderMaterial.new()
			material.shader = SURFACE_SHADER
			var finish := source.resource_name.get_slice(".", 0).trim_prefix("Hall")
			if finish == "Rail":
				material.shader = METAL_SHADER
				material.set_shader_parameter("surroundings", load(Halls.path(hall_id, NearSeats.SURROUNDINGS)))
			if lifts.has(finish) or stored < 1.0:
				var lift: Vector3 = lifts.get(finish, Vector3.ZERO)
				material.set_shader_parameter("house_lift", lift if stored == 1.0 else (Vector3.ONE + lift) / stored - Vector3.ONE)
				material.set_shader_parameter("house_lift_start", VIEWING_LIGHT_LEVELS.soft)
			material.set_shader_parameter("surface_texture", source.albedo_texture)
			material.set_shader_parameter("light_texture", light)
			material.set_shader_parameter("light_off_texture", light_off if light_off else light)
			if screen: material.set_shader_parameter("screen_texture", screen)
			material.set_shader_parameter("tint", Color(source.albedo_color, 1.0))
			var linear := Color(source.albedo_color, 1.0).srgb_to_linear()
			material.set_shader_parameter("linear_tint", Vector3(linear.r, linear.g, linear.b))
			instance.set_surface_override_material(surface, material)
			count += 1
	return count

static func apply_seat_lighting(root: Node, id := Halls.GRAND, screen: Dictionary = {}, detail: Texture2D = null, near: Dictionary = {}) -> int:
	var shared := {}
	var count := 0
	var place: Array = screen.get("position", [0, CinemaBlueprint.SCREEN_BOTTOM + CinemaBlueprint.SCREEN_HEIGHT * .5, CinemaBlueprint.SCREEN_Z])
	var centre := Vector3(place[0], place[1], place[2])
	for node in root.find_children("*", "MeshInstance3D", true, false):
		for index in node.mesh.get_surface_count():
			var source := node.get_active_material(index) as StandardMaterial3D
			if not source: continue
			var seat := str(node.name).begins_with("Seats_") and source.resource_name.begins_with("SeatDual")
			# House fixtures dim with the lights; the stage strip would otherwise
			# shimmer as a thin bright line under the picture during playback.
			# Blender exports the swapped fixture materials as "Sconce.001" etc.
			var base_name := source.resource_name.get_slice(".", 0)
			if id == Halls.VHS and base_name == "Vfd":
				var counter := ShaderMaterial.new()
				counter.shader = VHS_COUNTER_SHADER
				counter.set_shader_parameter("tint", Color(source.albedo_color, 1.0))
				node.set_surface_override_material(index, counter)
				count += 1
				continue
			if base_name == "Booth" and Halls.LENSES.has(id):
				var glass := ShaderMaterial.new()
				glass.shader = PROJECTOR_SHADER
				glass.render_priority = -120 # After layer holes, before controls and subtitles.
				glass.set_shader_parameter("lens_center", Halls.LENSES[id])
				glass.set_shader_parameter("screen_center", centre)
				node.set_surface_override_material(index, glass)
				count += 1
				continue
			# Both colours on the pleated shade belong to the same table lamp; the masking is the tube's glass.
			var fixture := base_name in ["Sconce", "Star", "StageGlow"] or base_name in AISLE_FILM_LEVEL \
				or (id == Halls.VHS and base_name in ["Paper", "PaperDark", "Masking"])
			if not seat and not fixture: continue
			var within_reach: bool = detail != null and base_name == "SeatDual" and not str(node.name).ends_with("_far")
			var key: String = ("seat_near" if within_reach else base_name) if seat else base_name
			# In the lounge everything is within reach, so the room itself gets the close-up surfaces.
			var close: Texture2D = near.get(base_name) if id == Halls.VHS else null
			# Older headsets get the same things without the mirrored room.
			var plain: bool = close != null and not near.has("surroundings")
			if not shared.has(key):
				var material := ShaderMaterial.new()
				if seat and close and not plain:
					material.shader = NearSeats.SHADER if base_name == "SeatDual" else NEAR_PROP_SHADER
					NearSeats.share(material, source.albedo_texture, close, near.surroundings, near.grain, screen)
					material.set_shader_parameter("room_low", VHS_ROOM[0])
					material.set_shader_parameter("room_high", VHS_ROOM[1])
					material.set_shader_parameter("room_eye", near.eye)
					material.set_shader_parameter("open_light", near.open)
					if VHS_PROP_DETAIL.has(base_name):
						material.set_shader_parameter("grain_depth", 0.0)
						material.set_shader_parameter("haze", 0.4)
						material.set_shader_parameter("metal_gain", NearSeats.METAL_GAIN)
					else:
						material.set_shader_parameter("metal_gain", NearSeats.METAL_GAIN)
						material.set_shader_parameter("worn", 1.0)
				elif seat:
					material.shader = NEAR_SEAT_SHADER if within_reach else (VHS_PROP_SHADER if id == Halls.VHS else SEAT_SHADER)
					material.set_shader_parameter("surface_texture", source.albedo_texture)
					if within_reach or plain:
						material.set_shader_parameter("detail_texture", close if plain else detail)
						material.set_shader_parameter("screen_center", centre)
						material.set_shader_parameter("screen_half", Vector2(screen.get("width", 26.), screen.get("height", 18.)) * .5)
				elif id == Halls.VHS and base_name == "Masking":
					material.shader = PICTURE_TUBE_SHADER
					material.set_shader_parameter("screen_center", centre)
					if near.has("surroundings"):
						material.set_shader_parameter("surroundings", near.surroundings)
						material.set_shader_parameter("room_low", VHS_ROOM[0])
						material.set_shader_parameter("room_high", VHS_ROOM[1])
						material.set_shader_parameter("room_eye", near.eye)
				else:
					material.shader = FIXTURE_SHADER
					material.set_shader_parameter("tint", Color(source.albedo_color, 1.0))
					if base_name.begins_with("Paper"):
						material.set_shader_parameter("shade_span", VHS_SHADE_SPAN)
						material.set_shader_parameter("shade_pleats", VHS_SHADE_PLEATS)
					if base_name == "Sconce" and id == Halls.VHS: material.set_shader_parameter("shade_span", VHS_BOWL_SPAN)
					if base_name == "Star" and id == Halls.GRAND: material.set_shader_parameter("step_line", STEP_LINE)
					if base_name in AISLE_FILM_LEVEL:
						material.set_shader_parameter("lights_off_level", (WHITE_AISLE_FILM_LEVEL if id == Halls.GRAND else AISLE_FILM_LEVEL)[base_name])
				shared[key] = material
			node.set_surface_override_material(index, shared[key]); count += 1
	return count

## How far from the viewer a run of chairs keeps its round corners (cinema_seat_runs.gd).
const SEAT_DETAIL_RANGE := 4.3
## Where the GPU allows, two rows more do.
const SEAT_DETAIL_FAR := 6.4
const SeatRuns := preload("res://scripts/environments/cinema_seat_runs.gd")

## Shows every run of chairs once, near or far. Returns how many runs there are.
static func follow_seat_detail(root: Node, reach := SEAT_DETAIL_RANGE, camera: Node3D = null) -> int:
	var runs := SeatRuns.new()
	var count := runs.setup(root, reach, camera)
	if count: root.add_child(runs)
	else: runs.free()
	return count

func _validate_manifest(data: Variant) -> String:
	# This is the desktop prototype's authoring contract, before GLTF scene
	# generation. Invalid anchors must never replace an already loaded scene.
	if not data is Dictionary or not _number_in_range(data.get("schema_version"), 1, 1):
		return "Unsupported scene description"
	if data.get("units", "metres") != "metres": return "Scene description must use metres"
	var screen: Variant = data.get("screen")
	if not screen is Dictionary or not _position_valid(screen.get("position")):
		return "Invalid screen position"
	for dimension in ["width", "height"]:
		if not _number_in_range(screen.get(dimension), MIN_SCREEN_SIZE, MAX_SCREEN_SIZE):
			return "Invalid screen " + dimension
	if not _number_in_range(screen.get("yaw", 0.0), -TAU, TAU): return "Invalid screen yaw"
	var seats: Variant = data.get("seats")
	if not seats is Array or seats.is_empty() or seats.size() > MAX_SEATS:
		return "Scene must contain between 1 and %d seats" % MAX_SEATS
	var ids := {}
	for seat in seats:
		if not seat is Dictionary: return "Invalid seat description"
		var id: Variant = seat.get("id")
		if not id is String or id.strip_edges().is_empty() or id != id.strip_edges() or id.length() > 64 or ids.has(id):
			return "Seat identifiers must be unique nonempty strings"
		if not _position_valid(seat.get("eye_position")) or not _position_valid(seat.get("exit_position")):
			return "Invalid eye or aisle exit position for seat " + id
		if not _number_in_range(seat.get("yaw", 0.0), -TAU, TAU): return "Invalid seat yaw: " + id
		ids[id] = true
	var default_id: Variant = data.get("default_seat")
	if not default_id is String or not ids.has(default_id): return "Default seat does not exist"
	for category in ["walkable", "colliders"]:
		var areas: Variant = data.get(category)
		if not areas is Array or areas.size() > MAX_AREAS or (category == "walkable" and areas.is_empty()):
			return "Invalid " + category + " areas"
		for area in areas:
			if not area is Dictionary or not _position_valid(area.get("min")) or not _position_valid(area.get("max")):
				return "Invalid " + category + " bounds"
			var minimum := Vector3(area.min[0], area.min[1], area.min[2])
			var maximum := Vector3(area.max[0], area.max[1], area.max[2])
			if maximum.x <= minimum.x or maximum.z <= minimum.z or maximum.y < minimum.y:
				return "Reversed or empty " + category + " bounds"
			if category == "colliders" and maximum.y <= minimum.y:
				return "Collider must have positive height"
			if category == "walkable":
				if not _number_in_range(area.get("height"), -MAX_COORDINATE, MAX_COORDINATE):
					return "Invalid walkable floor height"
				var height := float(area.height)
				if absf(minimum.y - height) > 0.001 or absf(maximum.y - height) > 0.001:
					return "Walkable bounds must describe one horizontal floor"
	return ""

func _number_in_range(value: Variant, minimum: float, maximum: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= minimum and float(value) <= maximum

func _position_valid(value: Variant) -> bool:
	if not value is Array or value.size() != 3: return false
	for component in value:
		if not _number_in_range(component, -MAX_COORDINATE, MAX_COORDINATE): return false
	return true

func _validate_document(data: Dictionary) -> String:
	if data.get("nodes", []).size() > MAX_NODES: return "Model has too many nodes"
	if not data.get("animations", []).is_empty() or not data.get("skins", []).is_empty(): return "Prototype accepts static geometry only"
	for material in data.get("materials", []):
		if material.get("alphaMode", "OPAQUE") == "BLEND": return "Prototype does not support blended scene materials"
	for extension in data.get("extensionsRequired", []):
		if extension != "KHR_materials_unlit": return "Unsupported required model extension: " + str(extension)
	for category in ["buffers", "images"]:
		for item in data.get(category, []):
			if item.has("uri"): return "Prototype requires embedded GLB resources"
	var vertices := 0
	for mesh in data.get("meshes", []):
		for primitive in mesh.get("primitives", []):
			if int(primitive.get("mode", 4)) != 4: return "Prototype requires triangle meshes"
			var index := int(primitive.get("attributes", {}).get("POSITION", -1))
			if index < 0 or index >= data.get("accessors", []).size(): return "Invalid model vertices"
			vertices += int(data.accessors[index].get("count", 0))
			if vertices > MAX_VERTICES: return "Model has too many vertices"
	return ""
