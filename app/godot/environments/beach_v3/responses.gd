extends RefCounted
## Brief sounds and local grains at the point of contact. Nothing is drawn
## between impacts. Reuse the existing beach recording inside a conch.
const RATE := 22050
const N := 12
var parent: Node3D
var host: Node3D
var listening: AudioStreamPlayer3D
var grains: MeshInstance3D
var mesh := ImmediateMesh.new()
var wakes: Array[Dictionary] = []
var sounds := {}
var voices: Array[AudioStreamPlayer3D] = []
var next_voice := 0
var material := StandardMaterial3D.new()
var ring := StandardMaterial3D.new()
var random := RandomNumberGenerator.new()
var heard := false

func setup(owner: Node3D, root: Node3D) -> void:
	parent = root
	host = owner
	random.seed = 1523
	for kind in ["shell","sand","splash","scratch"]:
		sounds[kind] = _foley(kind)
	for i in 4:
		var voice := AudioStreamPlayer3D.new()
		parent.add_child(voice)
		voice.unit_size = .85
		voice.max_distance = 8.0
		voices.append(voice)
	listening = AudioStreamPlayer3D.new()
	parent.add_child(listening)
	listening.stream = host._optional_stream(host.SURF_PATH)
	listening.unit_size = .25
	listening.max_distance = .9
	listening.max_db = -10
	listening.attenuation_filter_cutoff_hz = 1600
	grains = MeshInstance3D.new()
	grains.name = "TideImpact"
	grains.mesh = mesh
	grains.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grains.visible = false
	parent.add_child(grains)
	for mat in [material,ring]:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

func _foley(kind: String) -> AudioStreamWAV:
	# Enveloped noise and a pair of short resonances, built once per study.
	var length: float = {"shell":.12,"sand":.16,"splash":.48,"scratch":.11}[kind]
	var bytes := PackedByteArray()
	var count := int(length*RATE)
	bytes.resize(count*2)
	var low := 0.0
	var slow := 0.0
	for i in count:
		var t := float(i) / RATE
		var white := random.randf_range(-1.0,1.0)
		low += .45*(white-low)
		slow += .15*(low-slow)
		var v := low
		match kind:
			"shell": v = (.6*sin(8563*t)+.32*sin(11309*t)+.32*white)*exp(-60*t)
			"sand": v = (slow*1.6+low*.38)*exp(-27*t)
			"scratch": v = (low-slow)*(.4+absf(sin(t*142)))*sin(PI*t/length)
			"splash":
				v = (1.6*slow + .67*low)*exp(-7*t)
				for k in 3:
					var age := t - float([.01,.067,.125][k])
					if age>0: v += .28*sin(age*(2500+1700*k+14500*age))*exp(-35*age)
		v *= minf(1.0, t*1300)*minf(1.0,(length-t)*100)
		bytes.encode_s16(i*2,clampi(int(v*30000),-32767,32767))
	var result := AudioStreamWAV.new()
	result.format = AudioStreamWAV.FORMAT_16_BITS
	result.mix_rate = RATE
	result.data = bytes
	return result

func play(kind: String, at: Vector3, volume := -15.0) -> void:
	var voice := voices[next_voice]
	next_voice = (next_voice+1)%voices.size()
	voice.stream = sounds[kind]
	voice.position = at
	voice.volume_db = volume
	voice.pitch_scale = random.randf_range(.86,1.14)
	voice.play()

func ear(p: Vector3) -> void:
	if not listening.stream: return
	heard = true
	listening.position = p
	listening.volume_db = -17
	if not listening.playing: listening.play()

func impact(at: Vector3, speed: float, wet: bool) -> void:
	play("splash" if wet else "sand",at,-14.0 if wet else -10.0)
	if wakes.size() >= 4: wakes.pop_front()
	var size := clampf(speed*.11,.25,1.0)
	var velocities := PackedVector3Array()
	for i in N:
		var angle := random.randf_range(0.0,TAU)
		var v := Vector3(cos(angle),0,sin(angle))*random.randf_range(.32,1.12)
		v.y = random.randf_range(1.1,2.4) if wet else random.randf_range(.48,1.25)
		velocities.append(v*sqrt(size))
	wakes.append({"p":at+Vector3.UP*.006,"water":wet,"age":.0,"vel":velocities,"size":size})

func advance(delta: float, eye: Vector3, daylight: float) -> void:
	if not heard and listening.playing: listening.stop()
	heard = false
	if wakes.is_empty():
		if grains.visible:
			grains.visible = false
			mesh.clear_surfaces()
		return
	mesh.clear_surfaces()
	grains.visible = true
	var solid := false
	var light := Color(.16,.21,.32).lerp(Color.WHITE,daylight)
	for event in wakes.duplicate():
		event.age += delta
		var age: float = event.age
		if age > (.67 if event.water else .32):
			wakes.erase(event)
			continue
		var p: Vector3 = event.p
		for v: Vector3 in event.vel:
			var offset := age*(v+Vector3.DOWN*(4.9*age))
			if offset.y <= .0: continue
			var b := p+offset
			var size: float = (.009 if event.water else .012)*event.size
			var side := (eye-b).cross(Vector3.UP).normalized()*size
			if not solid:
				mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES,material)
				solid = true
			mesh.surface_set_color((Color(.79,.96,1) if event.water else Color(.86,.72,.50))*light)
			mesh.surface_add_vertex(b-side)
			mesh.surface_add_vertex(b+side)
			mesh.surface_add_vertex(b+Vector3.UP*size*(2.2 if event.water else 1.1))
	if solid: mesh.surface_end()
	for event in wakes:
		if not event.water: continue
		var t: float = event.age/.67
		var radius: float = .06 + sqrt(t)*.75*event.size
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP,ring)
		for j in 33:
			var a := TAU*j/32.0
			var d := Vector3(cos(a),.0,sin(a))
			mesh.surface_set_color(Color(.81,.96,1,.62*(1-t))*light)
			mesh.surface_add_vertex(event.p+d*radius)
			mesh.surface_set_color(Color(1,1,1,0))
			mesh.surface_add_vertex(event.p+d*(radius+.035))
		mesh.surface_end()

func stop() -> void:
	# Without a splash the mesh is empty or holds the warm-up's sample (prepare_warmup): putting the beach
	# away before it is first shown used to throw that out, and the first splash compiled on show.
	if not wakes.is_empty(): mesh.clear_surfaces()
	wakes.clear()
	grains.visible = false
	for voice in voices: voice.stop()
	listening.stop()
