extends MeshInstance3D
## Only instantiated for the deep sea skin. The textures follow the room's
## lifetime. Reuse its existing mesh passes, visit clock and light controls.
const Surface = preload("res://scripts/media_surface.gd")
const DIR := "res://environments/magic_cottage/vistas/deep_sea/"
var _outside: Array[ShaderMaterial] = []
var _local: Array[ShaderMaterial] = []
var _body: ShaderMaterial
var _frame := Transform3D()
var _panel := Transform3D()
var _bounds := Vector3.ZERO
var _synced := false
var _eye := Vector3.ZERO
var _desks: Array[MeshInstance3D] = []
var _deck: ShaderMaterial

func setup(water: ShaderMaterial, moving: Array[ShaderMaterial], visitor: MeshInstance3D) -> void:
	# The film swim and the idle visit are mutually exclusive. Share both
	# the mesh and its material so there is only one copy of the whale.
	visible = false
	mesh = visitor.mesh
	custom_aabb = visitor.custom_aabb
	cast_shadow = SHADOW_CASTING_SETTING_OFF
	gi_mode = GI_MODE_DISABLED
	_body = visitor.material_override
	material_override = _body
	_body.shader = preload("whale.gdshader")
	_local.append(_body)
	var relief: Texture2D = water.get_shader_parameter("fields")
	water.shader = preload("water.gdshader")
	water.set_shader_parameter("fields",relief)
	water.set_shader_parameter("canyon",load(DIR+"canyon.png"))
	water.set_shader_parameter("surface",load(DIR+"surface.png"))
	_outside.assign([water,_body])
	var room := load(DIR+"room.png")
	var focus := load(DIR+"focus.png")
	for mat in moving:
		if mat.resource_name=="landscape_motion": _outside.append(mat)
		if mat.shader==preload("brass.gdshader"): mat.set_shader_parameter("grain",relief)
		if mat.shader==preload("deck.gdshader"): _deck = mat
		if mat.shader in [preload("brass.gdshader"),preload("deck.gdshader")]:
			_local.append(mat)
			mat.set_shader_parameter("saloon",room)
			mat.set_shader_parameter("focus_map",focus)
	for mat in _outside: mat.set_shader_parameter("focus_map",focus)

func furnish(models: Node3D) -> void:
	for id in ["PortDesk","StarboardDesk"]:
		if models.has_node(id): _desks.append(models.get_node(id))

## Test a room-space box against the cone from the seat to the frame, including
## the near lip of a curved film. Leave room for both eyes and a small lean.
func blocks_view(box: AABB, shown: bool) -> bool:
	if _bounds.x<=0.: return false
	var to_panel := _panel.affine_inverse()
	var eye := to_panel*_eye
	var outside := 63 # Six separating planes, one bit each.
	var margin := .24 if shown else .32
	for i in 8:
		var p := to_panel*box.get_endpoint(i)
		var t := clampf((eye.z-p.z)/maxf(.01,eye.z-_bounds.z),0.,1.)
		var center := Vector2(eye.x,eye.y)*(1.-t)
		var half := Vector2(_bounds.x,_bounds.y)*t + Vector2.ONE*(margin*(1.-t)+.02)
		var edges := 0
		if p.z<0.: edges |= 1
		if p.z>eye.z+.24: edges |= 2
		if p.x<center.x-half.x: edges |= 4
		if p.x>center.x+half.x: edges |= 8
		if p.y<center.y-half.y: edges |= 16
		if p.y>center.y+half.y: edges |= 32
		outside &= edges
	return outside==0

func sync(frame: Transform3D, panel: Transform3D, size: Vector2, radius: float, rotation: float, filming: bool, eye: Vector3) -> bool:
	var sag := 0.
	if filming and radius>0.:
		sag = radius*(1.-cos(.5*Surface.curve_span(size,rotation)/radius))
	var bounds := Vector3(size.x*.5,size.y*.5,sag) if filming else Vector3.ZERO
	var moved := not _synced or not _frame.is_equal_approx(frame)
	# A small movement is covered by the margin. Avoid a new projection and
	# material upload on every tracked head movement.
	if not moved and _panel.is_equal_approx(panel) and _bounds.is_equal_approx(bounds) and _eye.distance_squared_to(eye)<.01: return false
	_eye = eye
	_synced = true
	_frame = frame
	_panel = panel
	_bounds = bounds
	var tables := Vector2.ONE
	for i in _desks.size():
		var desk := _desks[i]
		desk.visible = not blocks_view(desk.transform*desk.get_aabb(),desk.visible)
		tables[i] = 1. if desk.visible else 0.
	if _deck: _deck.set_shader_parameter("tables",tables)
	if moved:
		var inverse := frame.affine_inverse()
		for mat in _local: mat.set_shader_parameter("world_to_sea",inverse)
	var to_panel := (frame*panel).affine_inverse()
	for mat in _outside:
		mat.set_shader_parameter("world_to_panel",to_panel)
		mat.set_shader_parameter("panel_bounds",bounds)
	return true

func light(clock: float, activity: float) -> void:
	_body.set_shader_parameter("scene_time",clock)
	_body.set_shader_parameter("activity",activity)

## No event timer, passing shadow, sound or flock response during a film.
func patrol(clock: float) -> void:
	var a := clock*.101-.58
	var p := Vector3(16.8*sin(a),8.55+.54*cos(2.*a),1.82-16.4*cos(a))
	var along := Vector3(16.8*cos(a),-1.08*sin(2.*a),16.4*sin(a)).normalized()
	var side := along.cross(Vector3.UP).normalized()
	var facing := Basis(along,side.cross(along),side)
	transform = Transform3D(facing*Basis(Vector3.RIGHT,.13*sin(a*3.)),p)
	_body.set_shader_parameter(&"pose",Vector4(clock,.5,0.,0.))
