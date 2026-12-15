extends Node3D
## Measure the tracked tip itself, never a ray at an assumed depth.
const MAX_HISTORY := 5
const ACTIVE := Color("21ebc8")
const STORED := Color("88bbd5")
const TIP := Color("ffce58")
const HANDS := ["left_hand","right_hand"]

class Segment:
	var points: PackedVector3Array
	var first_hand: String
	var last_hand: String
	var a: MeshInstance3D
	var b: MeshInstance3D
	var bar: MeshInstance3D
	var label: Label3D
	var unit := 0.0

	func hide() -> void:
		a.hide()
		b.hide()
		bar.hide()
		label.hide()

var marks := PackedVector3Array()
var tips := {}
var active_hand := ""
var pins: Array[MeshInstance3D] = []
var line: MeshInstance3D
var readout: Label3D

var _first_hand := ""
var _unit := 1.0
var _drawn_unit := 0.0
var _drawn_start := Vector3.ZERO
var _drawn_end := Vector3.ZERO
var _history: Array[Segment] = []
var _spare: Array[Segment] = []
var _stored_pin: Mesh
var _stored_bar: Mesh
var _view := Transform3D.IDENTITY
var _has_camera := false
var _occupied: Array[Rect2] = []

func _shape(shape: Mesh) -> MeshInstance3D:
	var item := MeshInstance3D.new()
	item.mesh = shape
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	item.visible = false
	add_child(item)
	return item

func _bar(color: Color, diameter: float) -> BoxMesh:
	var bar := BoxMesh.new()
	bar.size = Vector3(diameter,diameter,1)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	bar.material = mat
	return bar

## One opaque billboard per marker. The contrasting rim remains visible
## against both a sunlit tabletop and dark objects in passthrough.
func _pin(color: Color, radius: float) -> ArrayMesh:
	var draw := SurfaceTool.new()
	draw.begin(Mesh.PRIMITIVE_TRIANGLES)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	draw.set_material(mat)
	var radii := [0.0,.37,.81,1.0]
	var colors := [Color.WHITE,color,Color("08232e")]
	for ring in 3:
		draw.set_color(colors[ring])
		var inner: float = radii[ring]*radius
		var outer: float = radii[ring+1]*radius
		for i in 20:
			var a := Vector3.RIGHT.rotated(Vector3.BACK,i*TAU/20)
			var b := Vector3.RIGHT.rotated(Vector3.BACK,(i+1)*TAU/20)
			draw.add_vertex(a*inner+Vector3.BACK*.0016)
			draw.add_vertex(a*outer+Vector3.BACK*.0016)
			draw.add_vertex(b*outer+Vector3.BACK*.0016)
			if ring:
				draw.add_vertex(a*inner+Vector3.BACK*.0016)
				draw.add_vertex(b*outer+Vector3.BACK*.0016)
				draw.add_vertex(b*inner+Vector3.BACK*.0016)
	return draw.commit()

func _number(stored: bool) -> Label3D:
	var label := Label3D.new()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 48
	label.pixel_size = .00056
	label.modulate = Color("c9e4f6") if stored else Color("ecfff9")
	label.outline_modulate = Color("0c1d29") if stored else Color("003731")
	label.outline_size = 14
	label.visible = false
	add_child(label)
	return label

func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	var point := _pin(ACTIVE,.0075)
	var tip := _pin(TIP,.0055)
	pins = [_shape(point),_shape(point),_shape(tip),_shape(tip)]
	line = _shape(_bar(ACTIVE,.0028))
	readout = _number(false)

func history_count() -> int:
	return _history.size()

func can_undo() -> bool:
	return not marks.is_empty() or not _history.is_empty()

func reset() -> void:
	marks.clear()
	tips = {}
	active_hand = ""
	_first_hand = ""
	for segment in _history:
		segment.hide()
		_spare.append(segment)
	_history.clear()
	_occupied.clear()
	for pin in pins: pin.hide()
	if line: line.hide()
	if readout: readout.hide()

func _slot() -> Segment:
	if _history.size() == MAX_HISTORY: return _history.pop_front()
	if not _spare.is_empty(): return _spare.pop_back()
	if not _stored_pin:
		_stored_pin = _pin(STORED,.0053)
		_stored_bar = _bar(STORED,.0018)
	var segment := Segment.new()
	segment.a = _shape(_stored_pin)
	segment.b = _shape(_stored_pin)
	segment.bar = _shape(_stored_bar)
	segment.label = _number(true)
	return segment

func begin_next() -> bool:
	if marks.size() != 2: return false
	var segment := _slot()
	segment.points = marks.duplicate()
	segment.first_hand = _first_hand
	segment.last_hand = active_hand
	segment.unit = 0
	_history.append(segment)
	marks.clear()
	active_hand = ""
	_first_hand = ""
	_refresh()
	return true

func undo() -> bool:
	if not marks.is_empty():
		marks.resize(marks.size()-1)
		if marks.is_empty(): _first_hand = ""
		active_hand = _first_hand
	elif not _history.is_empty():
		# An empty segment represents the "measure another" action itself.
		var previous: Segment = _history.pop_back()
		marks = previous.points.duplicate()
		_first_hand = previous.first_hand
		active_hand = previous.last_hand
		previous.hide()
		_spare.append(previous)
	else: return false
	_refresh()
	return true

func place(hand: String) -> bool:
	if marks.size() == 2 or not _tracked(hand): return false
	if marks.is_empty(): _first_hand = hand
	active_hand = hand
	marks.append(tips[hand])
	_refresh()
	return true

func _tracked(hand: String) -> bool:
	return tips.get(hand) is Vector3 and tips[hand].is_finite()

func update_tips(locations: Dictionary, metres: float) -> void:
	tips = locations
	if metres > 0 and is_finite(metres): _unit = metres
	_refresh()

## Test the rays from the eye through the actual measurement, including
## points closer than the menu. The menu moves aside, never the measurement.
func overlaps_panel(panel: Transform3D, eye: Vector3, size: Vector2) -> bool:
	var local := panel.affine_inverse()
	var start := local * eye
	if start.z <= 0: return true
	var area := AABB(Vector3(-size.x*.5,-size.y*.5,0), Vector3(size.x,size.y,0)).grow(.045)
	for pin in pins:
		if pin.visible and area.has_point(_project(start,local * pin.global_position)): return true
	if _crosses(area,start,local,line,readout): return true
	for segment in _history:
		if _crosses(area,start,local,segment.bar,segment.label): return true
	return false

static func _project(start: Vector3, point: Vector3) -> Vector3:
	var ray := point - start
	if ray.z >= -.001: return Vector3.INF
	return start - ray * (start.z / ray.z)

static func _crosses(area: AABB, start: Vector3, local: Transform3D, bar: MeshInstance3D, label: Label3D) -> bool:
	if label.visible and area.grow(.04).has_point(_project(start,local * label.global_position)): return true
	if not bar.visible: return false
	var axis := bar.global_basis.z * .5
	var a := _project(start,local * (bar.global_position - axis))
	var b := _project(start,local * (bar.global_position + axis))
	return a.is_finite() and b.is_finite() and area.intersects_segment(a,b) != null

func _refresh() -> void:
	if not line: return
	_occupied.clear()
	for i in 2:
		pins[i].visible = marks.size() > i
		if pins[i].visible: pins[i].position = marks[i]
		pins[i+2].visible = marks.size() < 2 and _tracked(HANDS[i])
		if pins[i+2].visible: pins[i+2].position = tips[HANDS[i]]
		pins[i].scale = Vector3.ONE*_unit
		pins[i+2].scale = Vector3.ONE*_unit
	var end: Variant = null
	if marks.size() == 2: end = marks[1]
	elif marks.size() == 1:
		if _tracked(active_hand): end = tips[active_hand]
		else:
			for hand in HANDS:
				if _tracked(hand):
					end = tips[hand]
					break
	if end == null:
		line.hide()
		readout.hide()
		if _history.is_empty(): return
	var camera := get_viewport().get_camera_3d()
	_has_camera = camera != null
	_view = camera.global_transform.orthonormalized() if camera else Transform3D.IDENTITY
	if end != null:
		# A locked segment only needs view-dependent label placement.
		if not readout.visible or _drawn_unit != _unit or _drawn_start != marks[0] or _drawn_end != end:
			_measure(marks[0],end,line,readout)
			_drawn_unit = _unit
			_drawn_start = marks[0]
			_drawn_end = end
		_position_label(readout,marks[0],end,false)
	# Prefer the current readout, then the newest retained distances.
	for index in range(_history.size()-1,-1,-1):
		var segment := _history[index]
		var a := segment.points[0]
		var b := segment.points[1]
		if segment.unit != _unit:
			segment.unit = _unit
			segment.a.position = a
			segment.b.position = b
			segment.a.scale = Vector3.ONE*_unit
			segment.b.scale = Vector3.ONE*_unit
			segment.a.show()
			segment.b.show()
			_measure(a,b,segment.bar,segment.label)
		_position_label(segment.label,a,b,true)

func _measure(a: Vector3, b: Vector3, bar: MeshInstance3D, label: Label3D) -> void:
	var length := a.distance_to(b)
	var text := "%.1f cm" % (100*length/_unit) if length < _unit else "%.3f m" % (length/_unit)
	if text != label.text: label.text = text
	label.show()
	bar.visible = length >= .0001*_unit
	if not bar.visible: return
	var along := Basis(Quaternion(Vector3.BACK,(b-a).normalized()))
	bar.transform = Transform3D(along.scaled_local(Vector3(_unit,_unit,length)),(a+b)*.5)

func _free(box: Rect2) -> bool:
	for other in _occupied:
		if box.intersects(other): return false
	return true

## Work on the camera plane so the label stays beside the segment when
## looking down at a table. Compare normalized extents across different depths.
func _position_label(label: Label3D, a: Vector3, b: Vector3, stored: bool) -> void:
	var centre := (a+b)*.5
	var local := _view.basis.transposed()*(centre-_view.origin)
	var depth := maxf(-local.z,.08*_unit) if _has_camera else _unit
	var scale_factor := clampf(depth,.48*_unit,4.0*_unit)*(.86 if stored else 1.0)
	label.scale = Vector3.ONE*scale_factor
	var size := Vector2(.015*label.text.length()+.017,.037)*scale_factor
	var horizontal := absf((b-a).dot(_view.basis.x))
	var vertical := absf((b-a).dot(_view.basis.y))
	var upright := vertical > horizontal
	var lift := size.y*.5+.011*scale_factor
	var shift := Vector2.ZERO
	var box: Rect2
	for i in 2*(MAX_HISTORY+1):
		var side := 1.0 if i%2 == 0 else -1.0
		var row := floorf(i*.5)
		if upright:
			shift = Vector2((size.x*.5+.014*scale_factor)*side,row*size.y)
		else:
			var slope := vertical/maxf(horizontal,.0001*_unit)
			shift = Vector2(0,(lift+size.x*.5*slope+row*size.y)*side)
		box = Rect2((Vector2(local.x,local.y)+shift-size*.5)/depth,size/depth)
		if _free(box): break
	_occupied.append(box)
	label.position = centre+_view.basis.x*shift.x+_view.basis.y*shift.y
