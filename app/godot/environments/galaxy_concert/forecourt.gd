extends RefCounted
## A split bank one step below the mixing platform. The central break leaves a view
## down the access lane. Inside each bank, the first two guests use the hand
## facing the aisle. Otherwise their torsos hide their entire swing from our seat.
const People := preload("res://environments/galaxy_concert/people/people.gd")
const Layout := preload("res://environments/galaxy_concert/layout.gd")
const OUTFIT := [11,13,10,14,8,12,15,9]
const HEIGHT := [1.,.935,1.02,.918,.973,1.016,.931,.97]

static func add_to(people: People) -> void:
	var prototype := people.ensemble.instantiate()
	var lamps := []
	var rng := RandomNumberGenerator.new()
	rng.seed = 145
	for i in Layout.STEP_GUESTS.size():
		var p: Vector3 = Layout.STEP_GUESTS[i]
		var facing := atan2(p.x,p.z)+rng.randf_range(-.24,.24)
		# Let the two aisle swings pass in front of the neighbouring ears.
		if i==1: facing = deg_to_rad(16.)
		if i==6: facing = deg_to_rad(14.)
		var pose := Transform3D(Basis(Vector3.UP,facing).scaled_local(Vector3(.973,HEIGHT[i],.934)),p)
		var lift_right := (p.x<0.) == (i%4<2)
		var seed := Color(rng.randf(),rng.randf(),rng.randf(),.75 if lift_right else .25)
		var mesh: Mesh = prototype.get_child(OUTFIT[i]).mesh
		people._batch("Step%02d" % i,[[pose,seed]],mesh,people.material)
		lamps.append([pose,seed,mesh.get_meta("tube")])
	people.count += lamps.size()
	prototype.free()
	var quads := people._batch("StepGlow",lamps,QuadMesh.new(),people.glow)
	quads.custom_aabb = AABB(Vector3(-4.,Layout.STEP_Y+.64,35.36),Vector3(8.,1.78,1.88))
