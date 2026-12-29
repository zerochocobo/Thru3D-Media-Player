extends Resource
## One worker request owns the shapes and pictures of the terrace. A cached GDScript may
## outlive the scene, so keep the expensive references on this instance.
const PATH := "res://environments/aegean_terrace/assets.tres"

@export var factory: GDScript
## Meshes by name: terrace_0.., corner_0.., town_0.., far_0.., plants_0.., plants_low_0.., wires, glass, sea, dome, stars.
@export var shapes: Dictionary[StringName, ArrayMesh]
@export var pictures: Dictionary[StringName, Texture2D]
@export var life: Resource
## Heard from the terrace, by name: sea, music.
@export var sounds: Dictionary[StringName, AudioStream]

const SHAPES := [&"terrace_0", &"terrace_1", &"terrace_2", &"terrace_3", &"corner_0", &"town_0", &"far_0", &"plants_0", &"plants_low_0", &"wires", &"glass", &"sea", &"dome", &"stars"]
const PICTURES := [&"terrace_dusk", &"terrace_lamps", &"terrace_film", &"corner_dusk", &"corner_lamps", &"town_dusk", &"town_lamps", &"far_dusk", &"far_lamps", &"dome", &"water_sky", &"water_glow", &"waves", &"pool_net", &"grain"]
const SOUNDS := [&"sea", &"music"]

func complete() -> bool:
	if factory == null or not factory.can_instantiate() or life == null: return false
	for key: StringName in SHAPES:
		if shapes.get(key) == null: return false
	for key: StringName in PICTURES:
		if pictures.get(key) == null: return false
	for key: StringName in SOUNDS:
		if sounds.get(key) == null: return false
	return true
