extends RefCounted
## Requested together with the beach bundle, never during unrelated scenes.
const Warmup := preload("res://scripts/shader_warmup.gd")
var _samples: Node3D
const Handheld := preload("res://scripts/environments/private_beach_handheld.gd")
const BREAKERS := preload("breakers.gdshader")
const FIELD := preload("breaker.res")
var _sea: ShaderMaterial
var _layered_sea: Shader
var _foam: Texture2D
var surface := preload("beach_surface.gd").new()
var hills := preload("hills.gd").new()
var dressing := preload("dressing.gd").new()
var shore := preload("shore.gd").new()
var sand := preload("sand.gd").new()
var sound := preload("responses.gd").new()
var host: Node3D
var root := Node3D.new()
var active := false
var held := {}
var loose: Array[Dictionary] = []
var rays := {}
var tips := {}
var strokes := {}
var focus := {}
var markers := {}
var _last_eye := Vector3.INF
var _last_step := Vector3.INF
var _left := false
var _clock := 0.0
var _next_sound := 0.0
var _serial := 0
var _lit_sand := false

func setup(owner: Node3D) -> void:
	host = owner
	var first: int = host._surfaces.size()
	root.name = "BeachV3"
	host._content.add_child(root)
	if not host.original_for_comparison:
		dressing.install_grove(host)
		_sea = host._content.find_child("Beach_Water",true,false).material_override
		_foam = ImageTexture.create_from_image(FIELD)
		_sea.set_shader_parameter("breaker_field",_foam)
	surface.setup(host)
	hills.setup(host,root)
	sand.setup(host,root)
	shore.setup(host,root)
	sound.setup(host,root)
	dressing.setup(host,hills,sand)
	# The screen may have moved before the first switch to C. Later
	# changes are broadcast by the host to all registered materials.
	for mat in host._surfaces.slice(first):
		for key in ["screen_origin","screen_right","screen_up","screen_normal","screen_half_size","screen_shadow_enabled"]:
			var value: Variant = sand._original.get_shader_parameter(key)
			if value != null: mat.set_shader_parameter(key,value)
		mat.set_shader_parameter("fire_position",host.night_props.fire)
		mat.set_shader_parameter("fire_light",host._fire_light)

## Populate normally empty surfaces and draw the same material variants used
## by first contact. No simulated events, sounds, inventory changes or marks.
func prepare_warmup() -> void:
	sand._allocate()
	for hand in ["left_hand","right_hand"]: _marker(hand).visible = false
	if Warmup.instance == null: return
	_samples = Node3D.new()
	_samples.name = "BeachWarmSamples"
	_samples.visible = false
	root.add_child(_samples)
	# The sky itself is drawn by the viewport. In XR the video backdrop
	# sphere can be outside BeachContent until the first movie starts.
	var backdrop := MeshInstance3D.new()
	backdrop.name = "BeachVideoBackdrop"
	backdrop.mesh = SphereMesh.new()
	backdrop.material_override = host.backdrop_material
	_samples.add_child(backdrop)
	shore._middle.mesh = shore.MODELS.get_meta("conch_mid")
	shore._middle.visible = false
	for shape in shore.TYPES + ["stick","crab"]:
		var slot := shore.items.filter(func(item): return item.shape == shape)
		if not slot.is_empty():
			var prop: Node3D = shore._near_object(slot[0])
			prop.set_process(false)
			_samples.add_child(prop)
	for mat in [sound.material,sound.ring]:
		_triangle(sound.mesh,mat)
	Handheld._glow(_samples)
	var highlight := Node3D.new()
	_samples.add_child(highlight)
	Handheld.highlight({"slots":[{"node":highlight,"rest":Transform3D.IDENTITY,"available":true}],"root":_samples},[0])
	# Trail and streaks share a vertex-coloured additive material. The
	# candle ball uses the same billboard shader as Glow_Tip.
	var streaks := Handheld._streak_mesh(_samples)
	_triangle(streaks.mesh,null)
	for node in _samples.find_children("*","GeometryInstance3D",true,false):
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _triangle(mesh: ImmediateMesh,material: Material) -> void:
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES,material)
	mesh.surface_set_color(Color.WHITE)
	for p in [Vector3.ZERO,Vector3.UP*.01,Vector3.RIGHT*.01]:
		mesh.surface_add_vertex(p)
	mesh.surface_end()

func finish_warmup() -> void:
	if not _samples: return
	_samples.free()
	_samples = null
	sound.mesh.clear_surfaces()
	shore._middle.mesh = null
	shore._middle_dirty = true

func _water(enabled: bool) -> void:
	# Use B's existing receiver, cloud and time bindings. Do not add a
	# second water node or leave a hidden animated material on return to B.
	if enabled and not _sea:
		var layer: Node = host._content.get_node("LayeredBeach")
		if not layer.has_meta("water_material"): return
		_sea = layer.get_meta("water_material")
		_layered_sea = _sea.shader
		_foam = ImageTexture.create_from_image(FIELD)
	if not _sea: return
	var next := BREAKERS if enabled else _layered_sea
	if next == _sea.shader: return
	var uniforms := {}
	for entry in _layered_sea.get_shader_uniform_list():
		var value: Variant = _sea.get_shader_parameter(entry.name)
		if value != null: uniforms[entry.name] = value
	if not enabled: _sea.set_shader_parameter("breaker_field",null)
	_sea.shader = next
	for key in uniforms: _sea.set_shader_parameter(key,uniforms[key])
	if enabled: _sea.set_shader_parameter("breaker_field",_foam)

func set_enabled(value: bool) -> void:
	if active and not value: suspend()
	active = value
	root.visible = active
	if host.original_for_comparison: _water(active)
	dressing.set_enabled(active)
	hills.set_enabled(active)
	sand.set_enabled(active)
	shore.set_enabled(active)

func suspend() -> void:
	for hand in held.keys(): release_hand(hand,true)
	for body in loose: _restore(body)
	loose.clear()
	for marker in markers.values(): marker.visible = false
	strokes.clear()
	focus.clear()
	begin_frame()
	_last_eye = Vector3.INF
	_last_step = Vector3.INF
	sound.stop()
	if _lit_sand: sand.embers(Vector4.ZERO,Vector4.ZERO)
	_lit_sand = false

func dispose() -> void:
	set_enabled(false)
	dressing.dispose()
	shore.dispose()
	sand.dispose()
	hills.dispose()
	if is_instance_valid(root): root.queue_free()

func begin_frame() -> void:
	rays.clear()
	tips.clear()

func fingertip(hand: String,p: Vector3) -> void:
	tips[hand] = p

func carrying(hand: String) -> bool:
	return held.has(hand)

func _candidate(item: Dictionary,point: Variant,ray: Variant,best: float) -> float:
	var p: Vector3 = item.position
	var radius: float = item.radius
	var stick: bool = item.kind == "stick"
	var a := p
	var b := p
	if stick:
		a -= item.basis.z*.22
		b += item.basis.z*.22
		radius = .016
	elif item.has("stock"):
		a = item.node.global_position
		b = a + item.node.global_basis.y*.32
		radius = .023
	if point is Vector3:
		var contact := Geometry3D.get_closest_point_to_segment(point,a,b) if a != b else a
		var reach: float = point.distance_to(contact)-radius
		var limit := Handheld.REACH-radius if item.has("stock") else .10
		if reach < limit and reach-1.0 < best and not surface.blocked(point,contact): return reach-1.0
	if best < 0 or not ray is Array: return INF
	var origin: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	var target := p
	if a != b: target = Geometry3D.get_closest_points_between_segments(origin,origin+dir*24,a,b)[1]
	var t := (target-origin).dot(dir)
	if t <= 0 or t >= 24: return INF
	var miss := (origin+dir*t).distance_to(target)
	if miss > radius+.012+minf(t*.011,.10): return INF
	var rank := t+miss*2.0
	if rank >= best or surface.blocked(origin,target): return INF
	return rank

func _find(point: Variant,ray: Variant) -> Dictionary:
	if point == null and ray == null: return {}
	var best := INF
	var choice := {}
	for item in shore.items:
		if item.taken or not item.visible: continue
		var cost := _candidate(item,point,ray,best)
		if cost < best:
			best = cost
			choice = item
	for body in loose:
		if not body.stock or not host.handheld.held.has(body.key): continue
		body.position = body.node.global_position
		var cost := _candidate(body,point,ray,best)
		if cost < best:
			best = cost
			choice = body
	if choice.is_empty(): return {}
	if point is Vector3:
		var stock := Handheld.near(host.handheld,point)
		if stock >= 0:
			var slot: Dictionary = host.handheld.slots[stock]
			var node: Node3D = slot.node
			var length: float = {"sparkler":.36,"candle":.32,"skewer":.27,"fruit":.05}.get(slot.kind,.205)
			var closest := Geometry3D.get_closest_point_to_segment(point,node.global_position,node.global_transform*(Vector3.UP*length))
			var offset: float = point.distance_to(closest)
			if best >= 0 or offset < best+1.0 or (offset < .015 and offset < point.distance_to(choice.position)): return {}
	if best < 0: return choice
	if host.firework_hit(ray[0],ray[1]): return {}
	var slot := Handheld.ray_hit(host.handheld,ray[0],ray[1])
	if slot >= 0 and host.handheld.slots[slot].node.global_position.distance_to(ray[0]) < best: return {}
	return choice

func ray_hit(origin: Vector3,direction: Vector3) -> bool:
	return not _find(null,[origin,direction]).is_empty()

func _marker(hand: String) -> MeshInstance3D:
	if not markers.has(hand):
		var dot := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = .006
		mesh.height = .012
		mesh.radial_segments = 8
		mesh.rings = 4
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(1,.87,.47)
		mesh.material = material
		dot.mesh = mesh
		dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(dot)
		markers[hand] = dot
	return markers[hand]

func aim(hand: String,point: Variant,ray: Variant) -> bool:
	if ray is Array: rays[hand] = ray
	if markers.has(hand): markers[hand].visible = false
	var busy: bool = held.has(hand) or host.handheld.held.has(hand)
	var target := {} if busy else _find(point,ray)
	if target.is_empty():
		focus.erase(hand)
		return busy
	var id: int = target.id
	if focus.get(hand) != id: host.handheld_pulse.emit(hand,.24)
	focus[hand] = id
	var dot := _marker(hand)
	dot.visible = true
	dot.global_position = target.position+Vector3.UP*(target.lift+.024)
	dot.scale = Vector3.ONE * clampf(dot.global_position.distance_to(host._viewer_eye())*.43,1,5)
	return true

func _track(hand: String,body: Dictionary) -> void:
	held[hand] = body
	body.history = []
	body.lost = 0.0
	body.key = hand
	body.resting = false
	body.start = _clock
	end_stroke(hand)
	if markers.has(hand): markers[hand].visible = false

func grab(hand: String,point: Variant,ray: Variant) -> bool:
	var item := _find(point,ray)
	if item.is_empty(): return false
	if item.has("stock"):
		var fire: Dictionary = host.handheld.held[item.key]
		fire.trail.clear()
		host.handheld.held.erase(item.key)
		host.handheld.held[hand] = fire
		loose.erase(item)
		_track(hand,item)
	else:
		var node := shore.grab(item)
		if not node: return false
		root.add_child(node)
		node.global_transform = Transform3D(item.basis,item.position)
		if item.kind == "shell": sound.play("shell",item.position)
		_track(hand,{"item":item,"stock":false,"node":node,"kind":item.kind,"lift":item.lift})
	host.handheld_pulse.emit(hand,.35)
	return true

func took_stock(hand: String) -> void:
	var fire: Dictionary = host.handheld.held[hand]
	if fire.kind not in ["sparkler","candle"]: return
	# Match the original two-hand effect budget. Retire the oldest loose
	# effect before starting a third one, never take one from the other hand.
	var lit := 0
	for entry in host.handheld.held.values():
		if entry.kind in ["sparkler","candle"]: lit += 1
	if lit > 2:
		for i in loose.size():
			if loose[i].stock:
				_restore(loose[i])
				loose.remove_at(i)
				break
	_serial += 1
	_track(hand,{"stock":true,"node":fire.node,"kind":fire.kind,"lift":.008,"radius":.02,"id":-_serial})

func _restore(body: Dictionary) -> void:
	if body.stock:
		Handheld.put_back(host.handheld,body.key)
	else:
		shore.land(body.item,body.item.home,body.item.yaw)
		body.node.queue_free()

func release_hand(hand: String,cancelled := false) -> bool:
	if not held.has(hand): return false
	var body: Dictionary = held[hand]
	held.erase(hand)
	end_stroke(hand)
	if body.stock and not host.handheld.held.has(hand): return true
	if cancelled or body.lost > .10 or body.history.is_empty():
		_restore(body)
		return true
	if body.stock:
		body.key = "~sand%d" % -body.id
		host.handheld.held[body.key] = host.handheld.held[hand]
		host.handheld.held.erase(hand)
	var speed := Vector3.ZERO
	var first: Dictionary = body.history[0]
	var dt: float = _clock-first.time
	if dt > .014 and dt < .16:
		speed = ((body.node.global_position-first.point)/dt).limit_length(9.0)
	body.velocity = speed if speed.length() > .48 else Vector3.ZERO
	body.spin = clampf(speed.length()*1.65,.1,12.0)
	loose.append(body)
	return true

func _land(body: Dictionary,hit: Dictionary) -> void:
	if hit.has("reset"):
		_restore(body)
		return
	var p: Vector3 = hit.point
	if not hit.table:
		sound.impact(p,hit.speed,hit.water)
		if not hit.water: sand.impact(p,clampf(.026+hit.speed*.009,.035,.11))
	else:
		sound.play("shell",p)
	if hit.water:
		_restore(body)
		return
	if body.stock:
		var lean := 1.33 if body.kind == "sparkler" else .12
		body.node.global_transform = Transform3D(Basis(Vector3.RIGHT,lean),p+Vector3.UP*.004)
		body.resting = true
		return
	if hit.table and body.kind == "crab":
		p.z += .65
		p.y = surface.ground(p)
	var yaw: float = body.node.global_basis.get_euler().y
	shore.land(body.item,p,yaw)
	body.node.queue_free()

func draw(hand: String,p: Vector3,width := .042) -> void:
	if not surface.on_beach(p):
		end_stroke(hand)
		return
	var prev: Vector3 = strokes.get(hand,p)
	var distance := prev.distance_to(p)
	if strokes.has(hand) and distance < .004: return
	if distance > .32: prev = p
	sand.stroke(prev,p,width)
	if _next_sound <= _clock:
		sound.play("scratch",p,-18)
		_next_sound = _clock+.105
	strokes[hand] = p

func end_stroke(hand: String) -> void:
	strokes.erase(hand)

func _writing(hand: String,pose: Transform3D) -> void:
	var p: Vector3 = tips.get(hand,pose*Vector3(0,0,-.08))
	var width := .034
	if held.has(hand):
		var body: Dictionary = held[hand]
		if body.kind == "stick":
			p = body.node.global_transform*Vector3(0,0,-.24)
			if p.y-surface.ground(p) > .035 and _clock-body.start > .14:
				p = surface.aim_sand(rays[hand])
				width = .05
		elif body.kind == "shell":
			p = body.node.global_position-Vector3.UP*body.item.lift
		else: p = Vector3.INF
	elif host.handheld.held.has(hand): p = Vector3.INF
	if not p.is_finite() or absf(p.y-surface.ground(p)) > .04:
		end_stroke(hand)
		return
	draw(hand,p,width)

func _walk(eye: Vector3) -> void:
	var p := Vector3(eye.x,0,eye.z)
	var jump := p-_last_eye
	_last_eye = p
	if not jump.is_finite() or jump.length() > .42 or not surface.on_beach(p):
		_last_step = p
		return
	# A seated viewer looking around must not walk in place from tracker noise.
	var step := p-_last_step
	if step.length() < .49: return
	_last_step = p
	_left = not _left
	var yaw := atan2(-step.x,-step.z)
	var boot := p + Basis(Vector3.UP,yaw)*Vector3(-.095 if _left else .095,0,.04)
	boot.y = surface.ground(boot)
	if not surface.wet(boot) and surface.table_top(boot) == -INF:
		sand.footprint(boot,yaw,_left)
		sound.play("sand",boot,-22)

func _reflected_light() -> void:
	if loose.is_empty() and not _lit_sand: return
	var first := Vector4.ZERO
	var second := Vector4.ZERO
	for body in loose:
		if not body.stock or not body.resting: continue
		var fire: Dictionary = host.handheld.held[body.key]
		var spark: bool = body.kind == "sparkler"
		var progress := clampf(fire.age/Handheld.SPARKLER_SECONDS,0,1)
		var height := Handheld.SPARKLER_LENGTH-Handheld.SPARKLER_COATED*progress if spark else Handheld.CANDLE_LENGTH
		var p: Vector3 = body.node.global_transform*(Vector3.UP*height)
		var power := .021+.004*sin(_clock*43.0) if spark else .19*maxf(0.0,1.0-(Handheld.CANDLE_INTERVAL-fire.next_shot)*5.5)
		if power <= 0: continue
		var source := Vector4(p.x,p.y,p.z,power)
		if first.w == 0.0: first = source
		else: second = source
	if first.w > 0 or _lit_sand: sand.embers(first,second)
	_lit_sand = first.w > 0

func advance(delta: float,eye: Vector3,hands: Dictionary) -> void:
	if not _last_eye.is_finite(): dressing.resume()
	_clock += delta
	_walk(eye)
	for i in range(loose.size()-1,-1,-1):
		var body: Dictionary = loose[i]
		if body.stock and not host.handheld.held.has(body.key):
			loose.remove_at(i)
			continue
		if body.resting: continue
		var hit := surface.step(body,delta)
		if not hit.is_empty():
			_land(body,hit)
			if not body.resting: loose.remove_at(i)
	for hand in held.keys():
		var body: Dictionary = held[hand]
		if body.stock and not host.handheld.held.has(hand):
			held.erase(hand)
			continue
		if not hands.has(hand):
			body.lost += delta
			body.history.clear()
			if body.lost > .25: release_hand(hand,true)
			continue
		var pose: Transform3D = hands[hand]
		body.lost = 0.0
		if not body.stock:
			body.node.global_transform = Transform3D(pose.basis,pose*Vector3(0,0,-.065))
			if body.item.shape in ["conch","turret","nautilus"] and eye.distance_to(body.node.global_position) < .22:
				sound.ear(body.node.global_position)
		var history: Array = body.history
		while history.size() > 0 and _clock-history[0].time > .095: history.pop_front()
		if delta > 0: history.append({"point":body.node.global_position,"time":_clock})
	for hand in strokes.keys():
		if hand != "mouse" and (not rays.has(hand) or not hands.has(hand)): end_stroke(hand)
	for hand in hands:
		if rays.has(hand): _writing(hand,hands[hand])
	shore.advance(delta,eye,hands)
	_reflected_light()
	sand.advance(delta,eye)
	sound.advance(delta,eye,1.0-host._night_mix)
