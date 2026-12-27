extends Resource
## One worker request owns the large models and textures. A cached GDScript may
## outlive the auditorium, so keep the expensive references on this instance.
const PATH := "res://environments/galaxy_concert/assets.tres"

@export var factory: GDScript
@export var stage: PackedScene
@export var garden: PackedScene
@export var eclipse: Texture2D
@export var stand: Texture2D
@export var ensemble: PackedScene
@export var costumes: Texture2D
@export var rows: PackedScene
@export var bodies: Texture2D
@export var arms: Texture2D
@export var galaxy: Texture2D
@export var firmament: PackedScene
@export var stands: AudioStreamOggVorbis
@export var cues: Array[AudioStreamOggVorbis]

func complete() -> bool:
	if not stands or cues.size() != 4 or cues.has(null): return false
	return factory != null and factory.can_instantiate() and stage != null and garden != null \
		and eclipse != null and stand != null and ensemble != null and costumes != null \
		and rows != null and bodies != null and arms != null and galaxy != null and firmament != null
