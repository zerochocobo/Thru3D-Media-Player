extends RefCounted
## Navigation, screen and furniture come from the player, including the moved screen.
var host: Node3D
var boxes: Array[AABB] = []
var tables: Array[AABB] = []
var shore: Array
var runup: float
var sea: float

func setup(owner: Node3D) -> void:
	host = owner
	shore = host.bundle.config.shore.points
	runup = host.bundle.config.shore.uprush_offset
	sea = host.bundle.config.get("sea_level", -.35)
	for entry in host._collider_snapshot(true):
		var a: Array = entry.min
		var b: Array = entry.max
		var low := Vector3(a[0],a[1],a[2])
		var box := AABB(low, Vector3(b[0],b[1],b[2])-low)
		boxes.append(box)
		if entry.id.begins_with("Study_Table"): tables.append(box)

func ground(p: Vector3) -> float:
	return host.navigation.ground(p.x,p.z)

func on_beach(p: Vector3) -> bool:
	return p.is_finite() and absf(p.x) <= 35 and p.z >= -24 and p.z <= 21

func shoreline(x: float) -> float:
	for i in range(1,shore.size()):
		if x <= shore[i][0]:
			var a: Array = shore[i-1]
			var b: Array = shore[i]
			return lerpf(a[1],b[1],(x-a[0])/(b[0]-a[0]))
	return float(shore.back()[1])

static func wash_profile(x: float) -> Vector2:
	var bank := sin(1.78*x+.54*sin(.61*x))
	var fingers := sin(4.3*x)+.5*sin(8.74*x)
	return Vector2(.17*bank+.073*fingers,.91+.058*bank+.021*fingers)

static func wash_height(x: float,seconds: float,run: float,profile: Vector2) -> float:
	var phase := seconds*.52+x*.10+sin(x*.21)*.55+sin(seconds*.13+x*.07)*.18
	return (.5+.5*sin(phase+profile.x))*run*profile.y

func wet(p: Vector3) -> bool:
	var x := p.x
	return p.z < shoreline(x)+wash_height(x,host.elapsed,runup,wash_profile(x))

func blocked(a: Vector3, b: Vector3) -> bool:
	if b.is_equal_approx(a): return false
	var hit: Dictionary = host.screen_hit(a,a.direction_to(b))
	if hit.get("distance",INF) < a.distance_to(b)-.015: return true
	for box in boxes:
		if box.intersects_segment(a,b) != null and not box.has_point(a): return true
	return false

func aim_sand(ray: Array, reach := 4.5) -> Vector3:
	var a: Vector3 = ray[0]
	var d: Vector3 = ray[1]
	if d.y >= -.06: return Vector3.INF
	var p := a
	for i in 5:
		var distance := (ground(p)-a.y)/d.y
		if distance <= 0 or distance > reach: return Vector3.INF
		p = a + d*distance
	if not on_beach(p) or absf(ground(p)-p.y) > .035 or blocked(a,p): return Vector3.INF
	return p

func table_top(p: Vector3) -> float:
	for table in tables:
		if table.has_point(Vector3(p.x,table.get_center().y,p.z)): return table.end.y
	return -INF

## Bounded substeps keep a fast flick from crossing the screen or thin tables.
## The result is the point of contact. The live hand node stays owned by the caller.
func step(body: Dictionary, delta: float) -> Dictionary:
	var node: Node3D = body.node
	var n := clampi(ceili(delta*100.0),1,10)
	var dt := minf(delta,.1)/n
	for i in n:
		var start := node.global_position
		var velocity: Vector3 = body.velocity
		velocity.y -= 9.81*dt
		var p := start + velocity*dt
		if not on_beach(p): return {"reset":true}
		var top := table_top(p)
		var table := top > -INF and start.y >= top-.045
		if not table and blocked(start,p):
			p = Vector3(start.x,p.y,start.z)
			velocity.x *= -.22
			velocity.z *= -.22
		body.velocity = velocity
		node.global_position = p
		if body.stock:
			# Keep the floor effect facing the sky when it lands.
			node.global_basis = node.global_basis.slerp(Basis.IDENTITY,1.0-exp(-12.0*dt))
		else:
			node.rotate_object_local(Vector3.RIGHT,body.spin*dt)
		var height := top if table else maxf(ground(p),sea)
		if p.y > height + body.lift or velocity.y > 0: continue
		var contact := Vector3(p.x,height,p.z)
		return {"point": contact, "table":table, "water":not table and wet(contact), "speed":velocity.length()}
	return {}
