extends SceneTree

const TV := preload("res://scripts/screen_style_tv.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void:
	var model := TV.new()
	var body: MeshInstance3D = model.get_node("Cabinet")
	for kind in ["plain","round","feather","line","neon"] + TV.TYPES:
		var preview := load("res://assets/screen_styles/%s.png" % kind) as Texture2D
		var image := preview.get_image() if preview else null
		check(image != null and image.get_size() == Vector2i(384,192) and image.get_pixel(0,0).a == 0.0 and image.get_pixel(192,96).a == 1.0, "%s preview is imported with transparency" % kind)
	model.transform = Transform3D(Basis.from_euler(Vector3(.32,.48,-.55)).scaled(Vector3.ONE * 1.8),Vector3(2,1,-3))
	var pose := model.transform
	for kind in TV.TYPES:
		for aspect in [9.0/16.0, 4.0/3.0, 16.0/9.0, 2.39]:
			model.configure(kind, aspect, "none")
			var bottom := body.mesh.get_aabb().position.y
			var material := body.material_override as ShaderMaterial
			if kind == "wood":
				check(material.shader == TV.WOOD_FINISH and material.get_shader_parameter("veneer") is Texture2D and material.get_shader_parameter("markings") is Texture2D, "Walnut and dial textures are bound")
				check(is_equal_approx(material.get_shader_parameter("half_width"),aspect*.5), "Tuner follows the picture width")
				_check_walnut(body.mesh,aspect)
			else:
				check(material.shader == TV.FINISH, "Other cabinets use the lightweight finish after switching")
			for stand in ["none", "feet", "base"]:
				var id := "%s / %s / %s" % [kind, aspect, stand]
				model.configure(kind, aspect, stand)
				var mesh := body.mesh
				check(body.visible and mesh.get_surface_count() == 1, id + " draws in one surface")
				check(mesh.get_aabb().position.z < -.04 and mesh.get_aabb().size.x > aspect, id + " has a full body")
				check(model.rear_z() == mesh.get_aabb().position.z and mesh.get_aabb().end.z <= .00001, id + " sits completely behind the picture")
				check((mesh.get_aabb().position.y < bottom) == (stand != "none"), id + " has the selected stand")
				check(model.transform == pose and body.transform == Transform3D.IDENTITY, id + " stays on its caller's transform")
				check(_open_face(mesh,aspect), id + " leaves its whole picture open and has a back")
				model.configure(kind, aspect, stand)
				check(mesh == body.mesh, id + " reuses geometry")
	model.configure("",1.0,"none")
	check(not body.visible, "Plain style hides the body")
	model.configure("modern",NAN,"none")
	check(not body.visible, "Invalid size never builds geometry")
	model.free()
	for message in failures: push_error(message)
	print("TV shells: %d checks, %d failures" % [checks, failures.size()])
	quit(int(not failures.is_empty()))

func _check_walnut(mesh: Mesh, aspect: float) -> void:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var dial_mask := 0
	var rear_faces_away := true
	for i in vertices.size():
		# A reversed shoulder or a hidden forward-facing cap can fill in the
		# compositor's transparent aperture even if the centre test passes.
		var p := vertices[i]
		if p.z < -TV.Walnut.DEPTH and normals[i].z > .001: rear_faces_away = false
		if roundi(colours[i].a*15) == TV.DIAL and p.z > -.025 and p.x > aspect*.5:
			dial_mask |= 1 if p.y > .25 else 2
	check(rear_faces_away,"The entire tube enclosure faces away from the movie")
	check(dial_mask == 3, "Both dials project from the recessed tuner beside the picture")

## The opaque, one-sided back must face away from the screen. No face on the near
## side may project inside the aperture, including along the four extreme corners.
func _open_face(mesh: Mesh, aspect: float) -> bool:
	var arrays := mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var rear := false
	for i in range(0,indices.size(),3):
		var a := points[indices[i]]
		var b := points[indices[i+1]]
		var c := points[indices[i+2]]
		if not a.is_finite() or not b.is_finite() or not c.is_finite(): return false
		var normal := (c-a).cross(b-a)
		if normal.z < 0.0 and Geometry3D.ray_intersects_triangle(Vector3(0,0,-2),Vector3.BACK,a,b,c):
			rear = true
		if normal.z <= 0.0: continue
		for x in [-.49999,0,.49999]:
			for y in [-.49999,0,.49999]:
				if Geometry3D.ray_intersects_triangle(Vector3(x*aspect,y,2),Vector3.FORWARD,a,b,c):
					return false
	return rear
