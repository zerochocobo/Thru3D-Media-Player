extends RefCounted
## Turned brass and night-blue enamel. All three parts use the same baked material
## in every room. A unit is one crystal radius, except for the extensible shaft.
const OXIDE := Color("241821")
const COPPER := Color("783819")
const BRASS := Color("cf8740")
const GILT := Color("ffdf92")
const INK := Color("162338")
const BLUE := Color("396483")

var points := PackedVector3Array()
var shades := PackedColorArray()
var indices := PackedInt32Array()

func _mesh() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = shades
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	return mesh

func _strip(first: int, count: int) -> void:
	for i in count:
		var a := first+i
		var b := first+(i+1)%count
		indices.append_array(PackedInt32Array([a,a+count,b,b,a+count,b+count]))

## Sweep an upward profile (height, radius, colour, optional flute depth).
## Two narrow reflections over a diffuse warm bounce break up the cylindrical faces.
func _turn(profile: Array, sides: int) -> void:
	var axes: Array[Vector3] = []
	var lighting := PackedFloat32Array()
	for i in sides:
		var angle := TAU*i/sides
		var axis := Vector3(sin(angle),0.,cos(angle))
		axes.append(axis)
		lighting.append(.61+.20*axis.z+.48*pow(maxf(axis.dot(Vector3(-.56,0,.828)),0.),28.)
				+.42*pow(maxf(axis.dot(Vector3(-.68,0,-.733)),0.),36.))
	for j in profile.size():
		var row: Array = profile[j]
		var color: Color = row[2]
		for i in sides:
			var groove: float = row[3] if row.size() == 4 and i%2 else 0.
			points.append(axes[i]*(float(row[1])-groove)+Vector3.UP*float(row[0]))
			shades.append(color.darkened(1.-lighting[i]) if groove == 0. else color.darkened(.64))
		if j > 0: _strip(points.size()-2*sides,sides)

func shaft() -> ArrayMesh:
	_turn([[-.5,.162,INK,.014],[-.24,.157,BLUE,.014],[.24,.136,BLUE,.014],[.5,.136,INK,.014]],16)
	return _mesh()

func foot() -> ArrayMesh:
	# The two feet stand just 20 cm apart, including when the smaller glass is hidden.
	_turn([[.004,.73,OXIDE],[.046,.75,COPPER],[.065,.733,GILT],[.08,.69,BRASS],
		[.10,.68,OXIDE],[.18,.53,BLUE],[.185,.49,INK],[.205,.48,GILT],
		[.235,.45,COPPER],[.25,.35,OXIDE],[.44,.24,BRASS,.03],[.47,.25,GILT],
		[.52,.25,COPPER],[.55,.204,OXIDE],[.86,.19,BLUE,.015],[.87,.21,GILT],
		[.93,.21,BRASS],[.95,.139,OXIDE]],16)
	return _mesh()

func cradle() -> ArrayMesh:
	_turn([[-1.82,.128,OXIDE],[-1.805,.193,GILT],[-1.77,.2,BRASS],[-1.75,.173,OXIDE],
		[-1.6,.175,BLUE],[-1.56,.255,BRASS],[-1.53,.268,GILT],[-1.5,.26,COPPER],
		[-1.44,.21,OXIDE],[-1.34,.31,BLUE,.036],[-1.26,.3,INK],[-1.23,.265,GILT],
		[-1.20,.26,COPPER],[-1.14,.25,OXIDE],[-1.02,.42,BRASS,.04],[-.998,.46,GILT],
		[-.97,.48,COPPER],[-.965,.49,OXIDE],[-.865,.645,BLUE],[-.75,.77,INK],
		[-.735,.82,BRASS],[-.70,.842,GILT],[-.68,.84,OXIDE],[-.665,.845,INK],
		[-.65,.87,BRASS],[-.625,.865,GILT],[-.60,.78,OXIDE]],24)
	for i in 6: _leaf(i*TAU/6.-1.18)
	return _mesh()

## Each spring leaf has a raised gilt rib and an enamel inset, tapering to a point
## where it clasps the globe. Its back face meets the glass, including at a side view.
func _leaf(angle: float) -> void:
	var axis := Vector3(sin(angle),0.,cos(angle))
	var tangent := Vector3(axis.z,0.,-axis.x)
	const LEAF := [[-.985,.477,.045,.023],[-.84,.715,.06,.042],[-.69,.867,.094,.048],
		[-.63,.886,.129,.062],[-.56,.894,.092,.057],[-.45,.927,.053,.041],[-.31,.952,.001,.001]]
	for i in LEAF.size():
		var section: Array = LEAF[i]
		var center := axis*float(section[1])+Vector3.UP*float(section[0])
		var width := tangent*float(section[2])
		var ridge := axis*float(section[3])
		points.append_array(PackedVector3Array([center-width,center-width*.60+ridge*.62,center+ridge,
			center+width*.60+ridge*.62,center+width,center-axis*.095]))
		shades.append_array(PackedColorArray([COPPER,GILT,BRASS,GILT,COPPER,OXIDE]))
		if i > 0: _strip(points.size()-12,6)
	# A lozenge cut into four facets. Duplicate the edge colours across each cut.
	var corners := PackedVector3Array([axis*.972-Vector3.UP*.475,axis*.939-Vector3.UP*.63+tangent*.085,
		axis*.837-Vector3.UP*.789,axis*.939-Vector3.UP*.63-tangent*.085])
	# Set the stone into the curved leaf, closing its sides when seen in profile.
	points.append_array(corners)
	shades.append_array(PackedColorArray([INK,INK,INK,INK]))
	for corner in corners:
		points.append(corner-axis*.088)
		shades.append(COPPER)
	_strip(points.size()-8,4)
	const FACETS := [Color("4199bf"),Color("0c335c"),Color("14598b"),Color("a1ffff")]
	var peak := axis*.975-Vector3.UP*.629
	for i in 4:
		var start := points.size()
		var color: Color = FACETS[i]
		points.append_array(PackedVector3Array([peak,corners[i],corners[(i+1)%4]]))
		shades.append_array(PackedColorArray([color.lightened(.22),color,color.darkened(.43)]))
		indices.append_array(PackedInt32Array([start,start+1,start+2]))
