extends "res://scripts/model_viewer/gaussian_raster.gd"
## A scan enters on the reconstructed floor, with the capture eye as fallback.
## The worker reads CPU data only. GPU resources and the live camera belong
## to the main thread, and are recreated from the source on each visit.
const GaussianFile := preload("res://scripts/model_viewer/gaussian_file.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Ground := preload("res://scripts/scene_import/scene_import_gaussian_floor.gd")
const ENTRY_CLEARANCE := .35
var ground: RefCounted
var _pending := {}

static func read(path: String, tier: String, scene_size: float = 1.0) -> Dictionary:
	if not preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES: return {"error": "Unsupported scene format"}
	if FileAccess.get_size(path) > GaussianFile.MAX_BYTES: return {"error": "Model file too large"}
	var model := GaussianFile.new().read_for_display(path, tier == Budget.LOW, 0, true)
	if model.has("error"): return model
	return build(model, path, tier, scene_size)

## Only the static import sample is used for entry and support. Never depend
## on the first eye pose or a changing per-frame draw budget.
static func build(model: Dictionary, path: String, tier: String, scene_size: float) -> Dictionary:
	var scene := Node3D.new()
	scene.name = "GaussianScene"
	var visual := new()
	visual.name = "Splats"
	# Match scene_props.show_gaussian: PLY and SPLAT use right/down/forward.
	if model.get("camera_frame", true):
		visual.basis = Basis(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD)
	visual._pending = model
	scene.add_child(visual)
	var bounds: AABB = visual.transform * (model.bounds as AABB)
	var points: PackedVector3Array = model.points
	var eye := _entry(points, visual.basis, bounds)
	# Centre the search over an off-axis scan but never use the invented
	# exterior viewpoint as evidence of a floor at a particular height.
	var reference := Vector3.ZERO
	if eye != Vector3.ZERO:
		reference = bounds.get_center()
		reference.y = 0.0
	visual.ground = Ground.build(points, visual.basis, reference, 1.0 / scene_size)
	var compact := model.has("cloud")
	var stats := {"bounds": bounds, "splats": model.count, "drawn": model.drawn,
		"resident": model.get("resident", points.size()), "meshes": 1, "triangles": 0, "batches": 1,
		"textures": 3 if compact else 2,
		"largest_texture": maxi(1536, model.shape_image.get_height()) if compact else GaussianFile.WIDTH,
		"texture_bytes": int(model.texture_bytes) if compact else (model.image as Image).get_data_size() + 4 * points.size()}
	if visual.ground: stats["ground"] = visual.ground.summary()
	var layout := {"spawn": Transform3D(Basis.IDENTITY, eye), "floor": [], "source": "eye" if eye == Vector3.ZERO else "outside"}
	if visual.ground:
		layout.spawn = visual.ground.spawn
		layout.source = "floor"
	var info := {"version": Cache.VERSION, "source": "gaussian", "tier": tier, "name": path.get_file(),
		"stats": stats, "layout": layout, "actions": {}, "over_budget": [], "warnings": []}
	scene.set_meta(Cache.META, info)
	return {"root": scene, "info": info, "cached": false}

## A third-party scan may be far from the origin or entirely behind the eye.
## Sample actual points so a large empty box cannot pass as a useful view.
static func _entry(points: PackedVector3Array, axes: Basis, bounds: AABB) -> Vector3:
	var centre := bounds.get_center()
	var span := maxf(bounds.size.x, bounds.size.y)
	var samples := mini(2048, points.size())
	var visible := 0
	# A small object scan can be centred on the origin, with a few points
	# directly ahead even when the eye is inside it. Keep the origin for
	# camera-facing scans and full rooms. A saved entry still overrides this.
	var inside_object := bounds.has_point(Vector3.ZERO) and maxf(span, bounds.size.z) <= ENTRY_CLEARANCE * 2.0
	if not inside_object and centre.length() <= maxf(18.0, bounds.size.length() * 2.0):
		for i in samples:
			var p := axes * points[i * points.size() / samples]
			if p.z < -.05 and absf(p.x) <= -p.z and absf(p.y) <= -p.z:
				visible += 1
				if visible * 100 >= samples: return Vector3.ZERO
	return Vector3(centre.x, centre.y, bounds.end.z + maxf(ENTRY_CLEARANCE, span * .85))

func _ready() -> void:
	if _pending.is_empty(): return
	prepare(_pending, _camera)
	_pending = {}
	if material_override is ShaderMaterial:
		material_override.set_shader_parameter("splat_transform", global_transform)

func _camera() -> Transform3D:
	var camera := get_viewport().get_camera_3d()
	return camera.global_transform if camera else Transform3D.IDENTITY
