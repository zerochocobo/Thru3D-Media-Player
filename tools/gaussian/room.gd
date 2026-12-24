extends SceneTree
## Fixture for tools/gaussian/mixed.py. Reuse the imported scene tests'
## floor convention, with enough opaque geometry to exercise the eye buffer.

var holder := Node3D.new()

func _mesh(mesh: Mesh, at: Vector3, color: Color, label: String) -> void:
	var node := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	mesh.material = mat
	node.mesh = mesh
	node.position = at
	node.name = label
	holder.add_child(node)
	node.owner = holder

func _wall(at: Vector3, size: Vector3, color: Color, label: String) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_mesh(mesh, at, color, label)

func _initialize() -> void:
	holder.name = "Synthetic"
	_wall(Vector3(0, -.5, 0), Vector3(12, 1, 12), Color(.21, .25, .3), "Floor")
	_wall(Vector3(0, 5, 0), Vector3(12, .1, 12), Color(.22, .25, .34), "Ceiling")
	for i in [-1, 1]:
		_wall(Vector3(0, 2.5, 6 * i), Vector3(12, 5, .15), Color(.52, .42, .37), "WallZ" + str(i))
		_wall(Vector3(6 * i, 2.5, 0), Vector3(.15, 5, 12), Color(.31, .48, .47), "WallX" + str(i))
	for i in 16:
		var spin := Basis(Vector3.UP, i * TAU / 16)
		var base := spin * Vector3(0, 0, -4.8)
		var pillar := CylinderMesh.new()
		pillar.height = 3
		pillar.bottom_radius = .22
		pillar.top_radius = .16
		_mesh(pillar, base + Vector3(0, 1.5, 0), Color(.75, .62, .4), "Column" + str(i))
		var ball := SphereMesh.new()
		ball.radius = .3
		ball.height = .6
		_mesh(ball, base + Vector3(0, 3.3, 0), Color(.46, .68, .83), "Ball" + str(i))
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var err := document.append_from_scene(holder, state)
	if err == OK:
		err = document.write_to_filesystem(state, OS.get_cmdline_user_args()[0])
	holder.free()
	quit(0 if err == OK else 1)
