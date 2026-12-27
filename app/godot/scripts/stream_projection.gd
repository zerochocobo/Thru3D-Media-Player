extends RefCounted
## Stream-authored SV3D mesh. Positions use OpenGL axes; source UV origin is lower-left.
## Eye colors select a mesh in the existing multiview shader, without assuming shared topology.
const Geometry := preload("res://scripts/video_geometry.gd")

static func read(platform: Object, uri: String) -> Dictionary:
	if not preload("res://scripts/platform_methods.gd").supports(platform, "web_video_projection"): return {}
	var value: Variant = JSON.parse_string(str(platform.web_video_projection(uri)))
	# JSON numbers arrive as floats. Array membership is type-sensitive in Godot.
	return value if value is Dictionary and value.get("version") == 1 and int(value.get("geometry", -1)) in [1, 3] else {}

static func stereo(data: Dictionary) -> bool:
	return int(data.get("stereo_mode", 0)) != 0 or data.get("meshes", []).size() == 2

static func youtube_vr180(uri: String, data: Dictionary) -> bool:
	return uri.begins_with("https://www.youtube.com/watch?v=") and data.get("source") == "selected_stream_container" \
		and data.get("kind") == "mesh" and int(data.get("geometry", -1)) == Geometry.Geometry.HALF_EQUIRECT

## The same watch URL can alternate between a single eye and a binocular file.
## Remember the source separately so a later manual layout on that source still wins.
static func changed_eyes(uri: String, data: Dictionary, saved: Dictionary) -> bool:
	if not youtube_vr180(uri, data) or saved.get("geometry") != Geometry.Geometry.HALF_EQUIRECT:
		return false
	var previous: Variant = saved.get("web_mesh_stereo")
	if previous is bool: return previous != stereo(data)
	# Legacy records also held the automatically selected mono layout.
	return saved.get("stereo_sbs") == false and stereo(data)

static func mesh(data: Dictionary) -> ArrayMesh:
	if data.is_empty(): return null
	var pose: Array = data.get("pose", [0, 0, 0])
	# RFC: yaw, then pitch, then clockwise roll around forward (-Z).
	var rotation := Basis(Vector3.BACK, deg_to_rad(float(pose[2]))) * Basis(Vector3.RIGHT, deg_to_rad(float(pose[1]))) * Basis(Vector3.UP, deg_to_rad(float(pose[0])))
	var meshes: Array = data.get("meshes", [])
	if data.kind == "equirectangular":
		var bounds: Array = data.get("bounds", [0, 0, 0, 0]) # top, bottom, left, right
		if bounds.all(func(v): return is_zero_approx(float(v))) and pose.all(func(v): return is_zero_approx(float(v))):
			return null # Exact existing equirectangular compositor/eye-buffer path.
		var v: Array = []; var indices: Array = []
		for row in 73:
			var t := float(row) / 72
			var latitude := (0.5 - float(bounds[0]) - t * (1.0 - float(bounds[0]) - float(bounds[1]))) * PI
			for col in 145:
				var u := float(col) / 144
				var longitude := (float(bounds[2]) + u * (1.0 - float(bounds[2]) - float(bounds[3])) - 0.5) * TAU
				v.append_array([sin(longitude)*cos(latitude), sin(latitude), -cos(longitude)*cos(latitude), u, 1.0-t])
		for row in 72:
			for col in 144:
				var a := row*145+col; var b := a+145
				indices.append_array([a,b,a+1,a+1,b,b+1])
		meshes = [{"vertices": v, "indices": indices}]
	if meshes.is_empty() or meshes.size() > 2: return null
	var points := PackedVector3Array(); var uv := PackedVector2Array()
	var colors := PackedColorArray(); var triangles := PackedInt32Array()
	for eye in (2 if stereo(data) else 1):
		var entry: Dictionary = meshes[mini(eye, meshes.size()-1)]
		var values: Array = entry.vertices
		var offset := points.size()
		for i in range(0, values.size(), 5):
			var direction := Vector3(float(values[i]), float(values[i+1]), float(values[i+2])).normalized()
			points.append(rotation * direction * 50.0)
			uv.append(Vector2(float(values[i+3]), 1.0-float(values[i+4])))
			colors.append(Color(float(eye),0,0,1))
		for index in entry.indices: triangles.append(offset+int(index))
	var arrays := []; arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=points; arrays[Mesh.ARRAY_TEX_UV]=uv
	arrays[Mesh.ARRAY_COLOR]=colors; arrays[Mesh.ARRAY_INDEX]=triangles
	var result := ArrayMesh.new(); result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result

## YouTube's fixed EAC atlas when there is no authored SV3D mesh. Axes follow
## the youtube-eac-vp9.webm fixture. Adjacent columns touch, but the two rows
## and outer edges each have a two-pixel guard. Keep the face boundaries split.
const EAC_FACES := [
	[Vector3.LEFT, Vector3.FORWARD, Vector3.DOWN],
	[Vector3.FORWARD, Vector3.RIGHT, Vector3.DOWN],
	[Vector3.RIGHT, Vector3.BACK, Vector3.DOWN],
	[Vector3.DOWN, Vector3.BACK, Vector3.LEFT],
	[Vector3.BACK, Vector3.UP, Vector3.LEFT],
	[Vector3.UP, Vector3.FORWARD, Vector3.LEFT],
]
const EAC_STEPS := 32

static func youtube_eac(size: Vector2i, stereo: bool, stacked: bool) -> ArrayMesh:
	var eye := Vector2(size) if size.x > 16 and size.y > 16 else Vector2(3840, 2160)
	if stereo: eye *= Vector2(1, 0.5) if stacked else Vector2(0.5, 1)
	# YouTube packs two counterclockwise-rotated eyes side by side. Also
	# accept repacks with two landscape atlases, either beside or above.
	var rotated := stereo and not stacked and eye.x <= eye.y
	if rotated: eye = Vector2(eye.y, eye.x)
	var pad := Vector2(2, 2) / eye
	var points := PackedVector3Array()
	var uv := PackedVector2Array()
	var triangles := PackedInt32Array()
	var slope := PackedFloat32Array()
	for i in EAC_STEPS + 1: slope.append(tan((float(i) / EAC_STEPS - 0.5) * PI / 2.0))
	for face in EAC_FACES.size():
		var axes: Array = EAC_FACES[face]
		var offset := points.size()
		for row in EAC_STEPS + 1:
			for col in EAC_STEPS + 1:
				var t := Vector2(col, row) / EAC_STEPS
				var ray: Vector3 = axes[0] + axes[1] * slope[col] + axes[2] * slope[row]
				points.append(ray.normalized() * 50.0)
				var u := pad.x + (face % 3 + t.x) * (1.0 - 2.0 * pad.x) / 3.0
				var v := (0.5 if face >= 3 else 0.0) + pad.y + t.y * (0.5 - 2.0 * pad.y)
				uv.append(Vector2(v, 1.0 - u) if rotated else Vector2(u, v))
				if col == EAC_STEPS or row == EAC_STEPS: continue
				var a := offset + row * (EAC_STEPS + 1) + col
				var b := a + EAC_STEPS + 1
				triangles.append_array(PackedInt32Array([a,b,a+1,a+1,b,b+1]))
	var colors := PackedColorArray()
	colors.resize(points.size())
	colors.fill(Color(0,0,0,1))
	if stereo:
		var count := points.size()
		points.append_array(points.duplicate())
		uv.append_array(uv.duplicate())
		for i in count: colors.append(Color(1,0,0,1))
		for i in triangles.size(): triangles.append(count + triangles[i])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = triangles
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result
