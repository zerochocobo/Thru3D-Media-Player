extends Node3D
## The chairs a viewer can touch. Every chair of a hall is the same model, so one finely built chair
## (cinema_seat_near.glb, tools/cinema/near_chair.py) is drawn at the seats around the head, lit by
## each seat's own share of light, and the ordinary chairs there step aside.

const SHADER := preload("res://shaders/cinema_near_seat.gdshader")
const Quality := preload("res://scripts/display_quality.gd")
const MODEL := "cinema_seat_near.glb"
const LIGHT := "seat_light.json"
const SURROUNDINGS := "cinema_surroundings.png"
const GRAIN := "res://environments/cinema_materials/near_grain.png"
## Own chair, both neighbours, three ahead, three behind.
const COUNT := 9
## Undoes METAL_SHARE of tools/cinema/lounge_seat.py.
const METAL_GAIN := 2.5
const REACH := 2.35
## Chairs are chosen again only after the head has moved this far.
const STEP := .2
## The head around the eyes: how far behind them its middle lies, and the room it takes.
const HEAD_BACK := .085
const HEAD_ROOM := .155

var materials: Array[ShaderMaterial] = []
var _ordinary: ShaderMaterial
var _camera: Node3D
var _seats: Array[Dictionary] = []
var _chairs: Array[MeshInstance3D] = []
var _ends: Array[MeshInstance3D] = []
var _held := Vector3.INF
var _own := -1

## Picture tests stand in for another headset's GPU here.
static var assumed_adapter := ""

## XR2 Gen 1 and older keep the ordinary chairs: the fine ones cost several texture reads a pixel.
static func suits(adapter: String = "") -> bool:
	if adapter.is_empty(): adapter = assumed_adapter if not assumed_adapter.is_empty() else RenderingServer.get_video_adapter_name()
	var gpu := Quality.adreno_number(adapter)
	return gpu < 0 or gpu >= 700

static func share(material: ShaderMaterial, colour: Texture2D, detail: Texture2D, surroundings: Texture2D, grain: Texture2D, screen: Dictionary) -> void:
	material.set_shader_parameter("surface_texture", colour)
	material.set_shader_parameter("detail_texture", detail)
	material.set_shader_parameter("surroundings", surroundings)
	material.set_shader_parameter("grain_texture", grain)
	var place: Array = screen.position
	material.set_shader_parameter("screen_center", Vector3(place[0], place[1], place[2]))
	material.set_shader_parameter("screen_half", Vector2(screen.width, screen.height) * .5)

func setup(manifest: Dictionary, model: PackedScene, light: Dictionary, ordinary: ShaderMaterial, surroundings: Texture2D, grain: Texture2D, camera: Node3D) -> bool:
	var source := model.instantiate()
	var chair := source.find_child("SeatNear", true, false) as MeshInstance3D
	var end := source.find_child("SeatNearEnd", true, false) as MeshInstance3D
	if not chair or not end or not ordinary:
		source.free()
		return false
	name = "NearSeats"
	_ordinary = ordinary
	_camera = camera
	var design: Dictionary = manifest.design
	var last := {}
	for seat in manifest.seats: last[int(seat.row)] = maxi(last.get(int(seat.row), 0), int(seat.column))
	for seat in manifest.seats:
		var eye: Array = seat.eye_position
		var gain: Array = light.get(seat.id, [1, 1, 1, 1, 1, 1, 1, 1, 1])
		_seats.append({"at": Vector3(eye[0], float(eye[1]) - float(design.seated_eye_height), float(eye[2]) + float(design.seat_line_from_eye)),
			"end": int(seat.column) == last[int(seat.row)], "rear": int(seat.row) == int(design.row_count), "house": Vector3(gain[0], gain[1], gain[2]),
			"safety": Vector3(gain[3], gain[4], gain[5]), "screen": Vector3(gain[6], gain[7], gain[8])})
	var pitch := float(design.seat_pitch)
	for index in COUNT:
		var material := ShaderMaterial.new()
		material.shader = SHADER
		share(material, ordinary.get_shader_parameter("surface_texture"), ordinary.get_shader_parameter("detail_texture"), surroundings, grain, manifest.screen)
		material.set_shader_parameter("open_light", float(light.get("open", .6)))
		material.set_shader_parameter("veneer", float(light.get("veneer", 0.)))
		material.set_shader_parameter("plain_boards", 1.)
		material.set_shader_parameter("metal_gain", METAL_GAIN)
		var rear: Array = light.get("rear", [])
		for part in rear.size():
			var pair := PackedVector3Array([Vector3(rear[part][0], rear[part][1], rear[part][2]), Vector3(rear[part][3], rear[part][4], rear[part][5])])
			material.set_shader_parameter(["rear_house", "rear_safety", "rear_screen"][part], pair)
		materials.append(material)
		var item := MeshInstance3D.new()
		item.mesh = chair.mesh
		item.material_override = material
		item.visible = false
		add_child(item)
		_chairs.append(item)
		var side := MeshInstance3D.new()
		side.mesh = end.mesh
		side.material_override = material
		side.position.x = pitch * .5
		side.visible = false
		item.add_child(side)
		_ends.append(side)
	source.free()
	return true

func _process(_delta: float) -> void:
	if not is_instance_valid(_camera) or not is_visible_in_tree(): return
	follow(_camera.global_transform)

func follow(view: Transform3D) -> void:
	if view.origin.distance_squared_to(_held) > STEP * STEP: _choose(view.origin)
	if _own < 0: return
	var middle := view.origin + view.basis.z.normalized() * HEAD_BACK
	materials[_own].set_shader_parameter("head", Vector4(middle.x, middle.y, middle.z, HEAD_ROOM))

func _choose(eye: Vector3) -> void:
	_held = eye
	var found: Array[Array] = []
	for index in _seats.size():
		var at: Vector3 = _seats[index].at
		if absf(at.y - eye.y) > 2.6: continue
		var away := Vector2(at.x - eye.x, at.z - eye.z).length()
		if away < REACH: found.append([away, index])
	found.sort()
	var places := PackedVector3Array()
	_own = -1
	for slot in COUNT:
		_chairs[slot].visible = slot < found.size()
		if slot >= found.size(): continue
		var seat: Dictionary = _seats[found[slot][1]]
		_chairs[slot].position = seat.at
		_ends[slot].visible = seat.end
		materials[slot].set_shader_parameter("house_gain", seat.house)
		materials[slot].set_shader_parameter("safety_gain", seat.safety)
		materials[slot].set_shader_parameter("screen_gain", seat.screen)
		materials[slot].set_shader_parameter("rear_open", float(seat.rear))
		materials[slot].set_shader_parameter("head", Vector4.ZERO)
		places.append(seat.at)
	if not found.is_empty() and found[0][0] < .75: _own = 0
	_ordinary.set_shader_parameter("replaced", places)
	_ordinary.set_shader_parameter("replaced_count", places.size())
