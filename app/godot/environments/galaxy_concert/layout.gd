extends RefCounted
## The whole arena uses metres in one coordinate system. +Z points from the main LED wall
## towards the fan. The slot generator is used at bake time and in tests, never per frame.
const EYE := Vector3(0, 1.6, 38)
const MAIN := Vector3(0, EYE.y, 0)
# The flown rig is authored in stage-local metres. Lower the whole assembly,
# keeping its light fixtures and performers in that coordinate system.
const STAGE_OFFSET := MAIN - Vector3(0, 15.75, 0)
const SIZE := Vector2(40, 22.5)
const WING_SIZE := Vector2(16, 9)
const CENTER := Vector3(0, 0, -20)
const PIT_HALF := 45.5
const PIT_EDGE := 85.
const STEP_Y := -1.41
const STEP_GUESTS := [
	Vector3(-.87,STEP_Y,36.21),Vector3(-1.52,STEP_Y,36.43),Vector3(-2.17,STEP_Y,36.34),Vector3(-2.83,STEP_Y,36.48),
	Vector3(.89,STEP_Y,36.39),Vector3(1.56,STEP_Y,36.24),Vector3(2.22,STEP_Y,36.46),Vector3(2.88,STEP_Y,36.28)]
const ROWS := 12
const BLOCKS := 48
const RISE := [.42, .50, .58]
const BASE := [1.6, 9.8, 19.2]

static func wing(side: int) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(-24. * side)), Vector3(34.55 * side, MAIN.y, -2.6))

# Each occupied tread is level. Descend towards the stage beyond the mixing
# desk, leaving the neighbouring seats and the outer stadium at their old height.
static func pit_y(row_z: float) -> float:
	var depth := EYE.z - row_z
	if depth < .46: return -1.
	if depth < 1.38: return -1.51
	if depth < 2.30: return -2.16
	return -1.72 - .39 * depth

static func floor_y(x: float, row_z: float) -> float:
	# Side pens rake back up to the lowest gallery instead of leaving a
	# sheer wall between the wing towers and the outer stands.
	var rise := clampf((absf(x) - PIT_HALF)/(PIT_EDGE - PIT_HALF),0.,1.)
	var lateral := -1. + STAGE_OFFSET.y*(1.-rise)
	var front := pit_y(row_z) if row_z >= 14. else -1. + STAGE_OFFSET.y
	var rear := -1. + STAGE_OFFSET.y*clampf((row_z+100.)/46.,0.,1.)
	return maxf(lateral,maxf(front,rear))

static func floor_spots(low: float = 0., high: float = INF) -> PackedVector3Array:
	var spots := PackedVector3Array()
	for k in range(-7, 8):
		for h in range(-11, 4):
			for i in range(-9, 10):
				# Extend the central pen towards the mix platform. Keep the front cross-aisle
				# clear, with side exits where the viewing pen meets the surrounding floor.
				var limit := 9 if k == 0 and h == -1 else 6
				for j in range(-5, limit):
					var x := k * 13. + .56 * i
					var z := EYE.z + h * 13. + .92 * j
					var v := z - CENTER.z
					if (x / 86.) ** 2 + (v / 81.) ** 2 > 1.: continue
					if absf(x) < 46. and absf(v) < 34.: continue
					var distance := sqrt(x*x + (z-EYE.z)*(z-EYE.z))
					if distance < maxf(1.05,low) or distance >= high: continue
					if absf(x) <= 6. and v > 54. and v < 58.: continue
					# The viewer and the closest rows stand on a platform next to the mix position.
					var on_platform := k == 0 and h == 0 and j >= 0
					var level := floor_y(x,z)
					spots.append(Vector3(x, 0. if on_platform else level, z))
	for p: Vector3 in STEP_GUESTS:
		var r := Vector2(p.x,p.z-EYE.z).length()
		if low <= r and r < high: spots.append(p)
	return spots
