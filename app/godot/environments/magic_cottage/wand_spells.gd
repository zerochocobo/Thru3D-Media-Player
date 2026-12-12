extends "spell_brush.gd"
## A potion enchants both wands. All geometry and hit positions are in the room's frame.
enum { FIRE = 10, FROST, LIGHTNING, BELLS, ROSES, STARS, VORTEX, GATES, FISH, MOON }
const DURATION := 30.
const TINT := [Color("#ff813b"),Color("#99eaff"),Color("#baa4ff"),Color("#e8b96c"),Color("#f788a5"),
	Color("#b0dfff"),Color("#ecd6a0"),Color("#72dfba"),Color("#ffb168"),Color("#efe8ab")]
const IVORY := Color("#fff1c3")
const EMBER := Color("#fb6136")
const JADE := Color("#46aa83")
const GOLD := Color("#e4a54a")
const ICE := Color("#a3e6ff")
const Sound := preload("spell_audio.gd")
const SpellSurfaces := preload("spell_surfaces.gd")
const Raid := preload("window_raid.gd")

class Mark:
	var origin: Vector3
	var point: Vector3
	var frame: Basis
	var time := 0.
	var flight := 0.
	var lifespan := 3.
	var hand: String
	var held := false
	var arrived := false
	var guide: Vector3
	var forks := PackedVector3Array()
	var previous: Vector3
	var flight_voice := 0

var kind := -1
var elapsed := 0.
var ready_at := 0.
var expires_at := DURATION
var raid: Raid
var marks: Array[Mark] = []
var tips := {}
## Hands whose wand is not drawn (a ray from the head): the enchantment has no tip to play on.
var bare := {}
var surfaces: SpellSurfaces
var sound: Sound
## Brightest fireball burst this frame, 0..1. The baked room has no real-time lights, so the
## workshop warms its materials by this instead of a point light.
var flash := 0.

func _ready() -> void:
	super()

func activate(id: int) -> void:
	clear_magic()
	kind = id

func clear_magic() -> void:
	kind = -1
	elapsed = 0.
	ready_at = 0.
	expires_at = DURATION
	if raid: raid.clear_draw()
	raid = null
	marks.clear()
	tips.clear(); bare.clear()
	flash = 0.
	begin()
	finish()

func track(hand: String, origin: Vector3, dir: Vector3, shown := true) -> void:
	tips[hand] = origin
	if shown: bare.erase(hand)
	else: bare[hand] = true
	if kind == FISH:
		for mark in marks:
			if mark.held and mark.hand == hand: mark.guide = origin+dir*1.35

func untrack(hand: String) -> void:
	tips.erase(hand); bare.erase(hand)
	for i in range(marks.size()-1,-1,-1):
		if marks[i].held and marks[i].hand == hand: marks.remove_at(i)

## Pick baked furnishing triangles only on casts. The glazed openings end at the night sky.
func contact(origin: Vector3, dir: Vector3, models: Node3D) -> Dictionary:
	var distance := 12.
	var normal := -dir
	if dir.z < -.001:
		var glass := (-5.14-origin.z)/dir.z
		var arch := (-4.97-origin.z)/dir.z
		var on_arch := origin+dir*arch
		if absf(on_arch.x) <= 2.66 and absf(on_arch.y-2.325)<=2.23: glass = arch
		if glass > 0. and glass < distance:
			distance = glass
			normal = Vector3.BACK
	for item: MeshInstance3D in models.get_children():
		if not item.visible: continue
		var inv := item.transform.affine_inverse()
		var start := inv*origin
		var direction := inv.basis*dir
		if item.get_aabb().grow(.001).intersects_segment(start,start+direction*distance)==null: continue
		var hit := surfaces.nearest(item.name,start,direction.normalized(),direction.length()*distance)
		if hit.is_empty(): continue
		var depth := ((item.transform*Vector3(hit.position))-origin).dot(dir)
		if depth < .02 or depth >= distance: continue
		distance = depth
		normal = (inv.basis.transposed()*Vector3(hit.normal)).normalized()
		if normal.dot(dir) > 0.: normal = -normal
	var x := Vector3.RIGHT if absf(normal.y) > .995 else Vector3.UP.cross(normal).normalized()
	x = (x-normal*x.dot(normal)).normalized()
	return {"point":origin+dir*distance+normal*.035,"frame":Basis(x,normal.cross(x),normal)}

func cast(hand: String, origin: Vector3, dir: Vector3, models: Node3D) -> void:
	if elapsed < ready_at: return
	ready_at = elapsed+.28
	# Press can arrive between two aim updates. Keep the tip hidden for head rays.
	track(hand,origin,dir,not bare.has(hand))
	var hit := contact(origin,dir,models)
	var m := Mark.new()
	m.hand = hand
	m.origin = origin
	m.previous = origin
	m.point = hit.point
	m.frame = hit.frame
	if kind==BELLS:
		for existing in marks:
			if existing.point.distance_to(m.point)<.17:
				marks.erase(existing)
				break
	m.flight = clampf(origin.distance_to(m.point)/7.8,.13,1.25)
	if kind in [FIRE,LIGHTNING,MOON]:
		if not raid:
			var breed := Raid.Foe.BAT if kind==FIRE else Raid.Foe.SCARAB if kind==LIGHTNING else Raid.Foe.RAVEN
			raid = Raid.new(breed,sound)
			expires_at = maxf(DURATION,elapsed+22.)
		var foe := raid.first_hit(origin,m.point,.07)
		if foe and kind==LIGHTNING:
			m.forks=raid.chain(foe)
			m.point=m.forks[0]
		elif foe and kind==MOON:
			m.point=foe.position
			m.flight=clampf(origin.distance_to(m.point)/7.8,.13,1.25)
	if kind == GATES and marks.size() == 2: marks.clear()
	var max_marks := 8 if kind == STARS else 6
	if marks.size() >= max_marks:
		for i in marks.size():
			if not marks[i].held:
				marks.remove_at(i)
				break
	marks.append(m)
	match kind:
		FIRE:
			m.lifespan = m.flight+.8
			sound.cue("fire_cast",origin,-6.)
			m.flight_voice=sound.cue("fire_air",origin,-12.,1.,0)
		FROST, ROSES: m.lifespan = 5.
		LIGHTNING: m.lifespan = .45
		BELLS:
			var key := clampi(roundi(m.point.y*1.5),0,7)
			var steps := [0,2,4,7,9,12,14,16]
			sound.cue("bronze_bell",m.point,-5.,pow(2.,float(steps[key])/12.))
		STARS, GATES: m.lifespan = DURATION+1.
		VORTEX: m.lifespan = 4.
		FISH:
			m.held = true
			m.guide = origin+dir*1.35
			m.lifespan = DURATION+1.
		MOON: m.lifespan = m.flight*2.
	if kind not in [FIRE,BELLS]:
		var key: String = Sound.CASTS[kind-FIRE]
		if kind==GATES and marks.size()==2: key="gate_link"
		var pitch := 1.+.045*(marks.size()-1) if kind==STARS else 1.
		sound.cue(key,origin if kind in [MOON,FISH] else m.point,-5.,pitch)

func release_fish(hand: String, origin: Vector3, dir: Vector3, models: Node3D) -> void:
	for m in marks:
		if not m.held or m.hand != hand: continue
		var hit := contact(origin,dir,models)
		m.held = false
		m.origin = m.guide
		m.point = hit.point
		m.frame = hit.frame
		m.time = 0.
		m.flight = maxf(.38,m.origin.distance_to(m.point)/3.8)
		m.lifespan = m.flight+1.6
		sound.cue("koi_swim",m.guide,-8.)

func step(delta: float, broth: Vector3) -> void:
	elapsed += delta
	begin()
	flash = 0.
	if raid:
		var previously_done := raid.finished_at>=0.
		raid.advance(delta)
		if not previously_done and raid.finished_at>=0.:
			sound.cue("ward_win" if raid.hits>=Raid.GOAL else "ward_lost",Vector3(0,2.65,-4.65),-4.,1.,3)
	var tint: Color = TINT[kind-FIRE]
	for hand in tips:
		# Without a wand the tip is the point between the eyes: the beads would swarm in front of them.
		if bare.has(hand): continue
		var tip: Vector3 = tips[hand]
		if elapsed < .85:
			var u := elapsed/.85
			var arc := broth.lerp(tip,u)+Vector3.UP*sin(PI*u)*.65
			glint(arc,.20,tint)
			for j in 9:
				var t := maxf(0.,u-(j+1)*.021)
				var last := broth.lerp(tip,t)+Vector3.UP*sin(PI*t)*.65
				streak(arc,last,.094*(1.-j/9.),Color(tint,1.-j/10.),.094*(1.-(j+1)/9.))
				arc = last
		var fade := clampf((expires_at-elapsed)/2.,0.,1.)
		halo(tip,.108*fade,Color(tint,.63))
		for i in 3:
			var a := elapsed*3.4+TAU*i/3.
			var at := tip+Vector3(cos(a),sin(a*1.6)*.5,sin(a))*.029
			glint(at,(.022+.009*sin(a*2.))*fade,tint)
	for m in marks: m.time = minf(m.time+delta,m.lifespan)
	for i in marks.size():
		var m := marks[i]
		match kind:
			FIRE: fire(m)
			FROST: frost(m)
			LIGHTNING: lightning(m)
			BELLS: bell(m)
			ROSES: rose(m)
			STARS: star(m,i)
			VORTEX: vortex(m)
			GATES: gate(m,i)
			FISH: fish(m)
			MOON: moon(m)
	for i in range(marks.size()-1,-1,-1):
		if marks[i].time>=marks[i].lifespan: marks.remove_at(i)
	if raid: raid.draw(self)
	finish()

func fire(m: Mark) -> void:
	var dir := m.origin.direction_to(m.point)
	if not m.arrived:
		var next := m.origin.lerp(m.point,minf(1.,m.time/m.flight))
		var foe := raid.first_hit(m.previous,next,.13)
		if foe:
			m.point=foe.position
			m.flight=m.time
			m.lifespan=m.flight+.8
		m.previous=next
	if m.time < m.flight:
		var p := m.origin.lerp(m.point,m.time/m.flight)
		sound.follow(m.flight_voice,p)
		var axes := Basis(Quaternion(Vector3.UP,dir))
		# The hot wake rolls around its flight path. Shorter flames peel off and cool.
		halo(p,.68,EMBER)
		streak(p+dir*.09,p-dir*.23,.22,Color(GOLD,.82),.03)
		glint(p,.23,Color(IVORY,.67))
		for i in 6:
			var a := m.time*9.+i*2.4
			var length := .42+.32*sin(i*3.74+m.time*6.)
			var previous := p+dir*.048+axes*Vector3(cos(a),0,sin(a))*.052
			for j in 6:
				var u := (j+1)/6.
				var turn := a-u*2.2
				var radial := axes*Vector3(cos(turn),0,sin(turn))
				var radius := .055+.034*sin(PI*u)
				var next := p-dir*(u*length-.066)+radial*radius+Vector3.UP*.12*u*u
				var hue := GOLD.lerp(Color("ff3b0b"),sqrt(u))
				streak(previous,next,.153*(1.-u+.16),Color(hue,.78-u*.34),.153*(1.-u))
				previous = next
			var ember := p-dir*length+(previous-p)*.33
			streak(ember,ember-dir*.062,.027,Color(GOLD,.78),.001)
		return
	if not m.arrived:
		m.arrived = true
		raid.splash(m.point,.76)
		sound.stop_voice(m.flight_voice)
		sound.cue("fire_impact",m.point,-4.,1.,2)
	var t := clampf((m.time-m.flight)/.8,0.,1.)
	var center := m.point+m.frame.z*.07
	halo(center,1.36,Color(EMBER,(1.-t)*(1.-t)))
	wave(center,m.frame,.10+.65*sqrt(t),Color(EMBER,.62*(1.-t)))
	for i in 28:
		var a := i*2.39996
		var ray := m.frame*Vector3(cos(a),sin(a),.28+.43*absf(sin(i*3.)))
		var speed := 1.02+.69*sin(i*8.15)
		var p := center+ray*(.058+t*speed)-Vector3.UP*.63*t*t
		var velocity := ray*speed-Vector3.UP*1.26*t
		var shine := (1.-t)*(.78+.22*cos(i*3.2+14.*t))
		streak(p,p-velocity*.13,.081*shine,Color(GOLD.lerp(EMBER,t),shine),0.)
		glint(p,.095*shine,Color(IVORY,shine))
	flash = maxf(flash,1.-t)

func frost(m: Mark) -> void:
	var age := minf(1.,m.time*1.8)
	var fade := clampf(m.lifespan-m.time,0.,1.)
	var size := .49*age*fade
	halo(m.point,.95*fade,Color(ICE,.56))
	for i in 6:
		var a := i*TAU/6.+.16
		var ray := m.frame*Vector3(cos(a),sin(a),0)
		var side := m.frame.z.cross(ray)
		var tip := m.point+ray*size
		streak(m.point,tip,.074*fade,Color(ICE,.75),.028*fade)
		glint(tip,.09*(.85+.35*sin(3.*m.time+i))*fade,ICE)
		for sign_x: float in [-1.,1.]:
			var elbow := m.point+(ray*.34+side*.092*sign_x)*size
			wing(m.point,elbow,m.point+ray*.62*size,Color("699ec3") if sign_x<0 else Color("b4d9ee"))
			for j in range(1,4):
				var along := j*.244
				var fork := m.point+ray*.49*fade*along
				var growth := clampf((age-along)*5.,0.,1.)
				var end := fork+(ray*.76+side*sign_x)*growth*.49*(.31-.042*j)*fade
				streak(fork,end,.061*fade,ICE,.004)
				if j==1 and growth>0.:
					streak(end.lerp(fork,.47),end+ray*.044*growth*fade,.032*fade,ICE,.001)
	glint(m.point,.34*fade,Color("e7feff"))

func bolt(a: Vector3,b: Vector3,side: Vector3,seed_value: int,width: float) -> void:
	var prev := a
	var segments := 17 if a.distance_to(b)>1.5 else 9
	var scale := minf(.21,a.distance_to(b)*.16)
	var across := a.direction_to(b).cross(side)
	for i in range(1,segments+1):
		var t := float(i)/segments
		var pulse := seed_value*3.29+i*2.43
		var jag := (.63*sin(pulse)+.37*cos(i*7.29+seed_value))*scale
		var next := a.lerp(b,t)+(side*jag+across*(cos(pulse*.48)*scale*.69))*sin(t*PI)
		var thickness := width*(1.1-.52*t)
		streak(prev,next,thickness,Color("a189ff"),thickness*.91)
		streak(prev,next,thickness*.27,Color("e6f6ff"))
		if i%4 == 2:
			var twig := next+(next-prev)*.33-side*signf(jag)*scale
			streak(next,twig,thickness*.45,Color("c3adff"),thickness*.16)
			streak(twig,twig+(b-next)*.12+across*(.065*sin(pulse)),thickness*.19,ICE,.001)
		prev = next

func lightning(m: Mark) -> void:
	var strength := clampf(1.-m.time/m.lifespan,0.,1.)
	var width := .123*strength
	var phase := mini(2,int(m.time*8.))
	halo(m.point,.63*strength,Color("8667ff"))
	glint(m.point,.35*strength,IVORY)
	bolt(m.origin,m.point,m.frame.y,phase,width)
	for i in range(1,m.forks.size()):
		bolt(m.forks[i-1],m.forks[i],m.frame.y,phase+i,width*.86)
		halo(m.forks[i],.32,ICE)
	for i in 3:
		var a := TAU*i/3.+.52
		var end := m.point+m.frame*Vector3(cos(a)*.74,sin(a)*.74,.11)
		bolt(m.point,end,m.frame.x,phase+i+2,width*.65)
		glint(end,width,ICE)

func bell(m: Mark) -> void:
	var hook := m.point+m.frame.z*.16
	line(m.point,hook,.008,GOLD)
	var pivot := Basis(Vector3.FORWARD,.30*sin(m.time*12.)*exp(-2.*m.time))
	var scale_factor := minf(1.,(m.lifespan-m.time)*3.)
	line(hook,hook+pivot*Vector3.DOWN*.12,.006,IVORY)
	var shell := hook+pivot*Vector3.DOWN*.24
	form(BELL,shell,pivot,Vector3.ONE*.16*scale_factor,GOLD)
	hoop(shell+pivot*Vector3.UP*.143,pivot.z,.026*scale_factor,GOLD)
	var hammer := shell+pivot*Vector3.DOWN*.095+Vector3.RIGHT*.028*sin(m.time*15.)*exp(-m.time)
	bead(hammer,.032*scale_factor,IVORY)
	halo(hammer,.29*scale_factor,Color(GOLD,.65))
	for i in 3:
		var t := (m.time-i*.27)/1.45
		if t <= 0. or t >= 1.: continue
		wave(hammer,Basis(Vector3.RIGHT,-1.24),.13+.33*t,Color(GOLD,.74*(1.-t)))
		for side: float in [-1.,1.]:
			glint(hammer+Vector3(side*(.13+t*.31),t*.22,0),.1*(1.-t),IVORY)

func rose(m: Mark) -> void:
	var fade := clampf(m.lifespan-m.time,0.,1.)
	var growth := clampf(m.time*1.22,0.,1.)*fade
	for branch: float in [-1.,1.]:
		var prev := m.point
		for j in range(1,17):
			var t := minf(j/16.,growth)
			var reach := .24*t + .086*sin(t*8.) + .016*t*sin(2.*m.time+t*8.)
			var p := m.point+m.frame*Vector3(branch*reach,(.79+branch*.052)*t,.081*sin(t*PI))
			line(prev,p,.009-.005*t,JADE.darkened(.27*t))
			if j/16.>growth: break
			if j%2 == 0:
				var leaf := m.frame.rotated(m.frame.z,branch*(.86 if j%4 else -.84))
				jewel(p+leaf.y*.046,Vector3(.028,.067,.008)*fade,JADE,leaf)
				streak(p,p+leaf.y*.105,.012*fade,Color("b9e078"),0.)
			if j in [5,11,16]:
				var bloom := smoothstep(t-.06,t+.27,m.time*1.22)*fade
				var size := (.084+.032*t)*bloom
				var petals := m.frame.rotated(m.frame.z,t*2.+branch*.27+.15*sin(m.time*2.))
				form(BLOOM,p,petals,Vector3.ONE*size,Color.WHITE if j != 11 else Color("ffb2b6"))
				glint(p+m.frame.z*size,.093*bloom,GOLD)
				halo(p,.29*bloom,Color(Color("ff538c"),.43))
			prev = p
		for i in 4:
			var drift := fposmod(m.time*.37+i*.25,1.)
			var pos := m.point+m.frame*Vector3(branch*(.19+.15*sin(drift*5.+i)),growth*drift,.15)
			glint(pos,.072*fade*sin(PI*drift),Color("ffb59d"))

func star(m: Mark,index: int) -> void:
	var pulse := .34+.058*sin(elapsed*3.+index)
	glint(m.point,pulse,IVORY)
	halo(m.point,pulse*1.3,Color("639bff"))
	for i in 4:
		var a := i*PI*.5+PI*.25
		streak(m.point,m.point+m.frame*Vector3(cos(a),sin(a),0)*pulse*.21,.023,Color(ICE,.7),0.)
	if index>0:
		var prev := marks[index-1].point
		var end := prev.lerp(m.point,minf(1.,m.time*4.))
		streak(prev,end,.038,Color(Color("72bcff"),.79))
		glint(prev.lerp(end,fposmod(m.time*.54,1.)),.066,IVORY)

func vortex(m: Mark) -> void:
	var size := clampf(m.time*3.,0.,1.)*clampf(m.lifespan-m.time,0.,1.)
	var base := m.point+m.frame.z*.43
	for i in 11:
		var a := m.time*(2.4+i*.055)+i*2.40
		var level := fposmod(m.time*.36+i/11.,1.)
		var radius := (.08+level*.34)*size
		var p := base+Vector3(cos(a)*radius,(level-.35)*.81*size,sin(a)*radius)
		var axes := Basis(Vector3.UP,-a)*Basis(Vector3.RIGHT,.4+sin(a)*.55)*Basis(Vector3.FORWARD,.3)
		var scale_factor := size*smoothstep(0.,.12,level)*(1.-smoothstep(.85,1.,level))
		form(PAPER,p,axes,Vector3(.15,.215,.16)*scale_factor,IVORY if i%3 else GOLD)
		glint(p+axes.x*.072,.083*scale_factor,IVORY)
	for k in 2:
		var prev := base
		for j in 19:
			var u := j/18.
			var a := m.time*2.88+k*PI+u*7.8
			var p := base+Vector3(cos(a)*(.08+u*.34),(u-.35)*.81,sin(a)*(.08+u*.34))*size
			if j: streak(prev,p,.039*size,Color(GOLD,.48*sin(PI*u)))
			prev = p

func gate(m: Mark,index: int) -> void:
	var p := m.point+m.frame.z*.05
	var opening := clampf(m.time*3.,.02,1.)
	var color := Color("44efc2") if index==0 else Color("ffb963")
	wave(p,m.frame,.32*opening,color,elapsed*.74*(1. if not index else -1.),true)
	for i in 6:
		var a := elapsed*.7+i*TAU/6.
		var rim := p+m.frame*Vector3(cos(a),sin(a),0)*.315*opening
		glint(rim,(.09+.047*sin(i+elapsed*3.))*opening,color)
	if marks.size()!=2: return
	# The same moth dives into the first mouth and emerges from the second.
	for i in 3:
		var phase := fposmod(marks[1].time*.53+i/3.,1.)
		if (index==0) != (phase<.5): continue
		var t := 1.-2.*phase if index==0 else (phase-.5)*2.
		var a := t*4.+i*2.
		var pos := p+m.frame*Vector3(cos(a)*t*.36,sin(a*1.4)*t*.23,.67*t)
		halo(pos,.17,Color(GOLD,.78))
		jewel(pos,Vector3(.009,.041,.012),GOLD,m.frame)
		for sign_x in [-1.,1.]:
			var axes := m.frame.rotated(m.frame.y,sign_x*.65*sin(elapsed*20.+i))
			jewel(pos+axes*Vector3(sign_x*.048,.024,0),Vector3(.057,.034,.006),IVORY,axes.rotated(axes.z,sign_x*.56))
			jewel(pos+axes*Vector3(sign_x*.032,-.033,0),Vector3(.036,.024,.005),GOLD,axes.rotated(axes.z,-sign_x*.69))

func fish(m: Mark) -> void:
	var pos := m.guide
	var forward := (m.guide-Vector3(tips.get(m.hand,m.origin))).normalized()
	if not m.held:
		var t := minf(1.,m.time/m.flight)
		pos = m.origin.lerp(m.point,t)+Vector3.UP*.20*sin(PI*t)
		forward = m.origin.direction_to(m.point)
		if t>=1.:
			var a := (m.time-m.flight)*3.
			pos += m.frame*Vector3(sin(a)*.20,(1.-cos(a))*.09,.08)
			forward = (m.frame.x*cos(a)+m.frame.y*.45*sin(a)).normalized()
	if forward.length_squared()<.5: forward=Vector3.FORWARD
	var up := Vector3.RIGHT if absf(forward.y)>.98 else Vector3.UP
	koi(pos,Basis.looking_at(forward,up),m.time*1.7+float(m.hand.length()))

## One continuous skin and a travelling wave. No per-frame mesh rebuild.
func koi(pos: Vector3, axes: Basis, phase: float) -> void:
	var cycle := elapsed*9.+phase
	var index := counts[FISH_BODY]
	if index >= LIMITS[FISH_BODY]: return
	form(FISH_BODY,pos,axes,Vector3.ONE,Color.WHITE)
	batches[FISH_BODY].set_instance_custom_data(index,Color(fposmod(cycle/TAU,1.),0.,0.))
	for side: float in [-1.,1.]:
		var eye := pos+axes*Vector3(.043*side,.012,-.161)
		bead(eye,.009,Color("23172b"))
		bead(eye+axes*Vector3(.006*side,.003,-.003),.003,IVORY)
		var nose := pos+axes*Vector3(.017*side,-.008,-.19)
		line(nose,nose+axes*Vector3(.029*side,-.022,.027),.002,IVORY)
	halo(pos,.41,Color(GOLD,.45))
	var tail := pos+axes*Vector3(.067*sin(cycle-5.8),0,.25)
	for i in 8:
		var u := fposmod(elapsed*.84+i*.125+phase,1.)
		var p := tail+axes*Vector3(.037*sin(i*3.2),.017*cos(i*2.),.04+.32*u)+Vector3.UP*.19*u
		glint(p,.048*(1.-u),Color(ICE,1.-u))

func moon(m: Mark) -> void:
	var t := clampf(m.time/m.lifespan,0.,1.)
	var outbound := t < .5
	var u := 2.*t if outbound else (t-.5)*2.
	var returning_to: Vector3 = tips.get(m.hand,m.origin)
	var side := m.frame.x*(.52*sin(PI*u))
	var p := m.origin.lerp(m.point,u)+side if outbound else m.point.lerp(returning_to,u)-side
	if not outbound and not m.arrived: sweep_moon(m,m.point)
	sweep_moon(m,p)
	var axes := m.frame.rotated(m.frame.z,elapsed*5.)
	form(CRESCENT,p,axes,Vector3.ONE,Color.WHITE)
	halo(p+axes.x*.117,.39,Color(GOLD,.63))
	for s: float in [-1.,1.]:
		var prev := p+axes*Vector3(-.088,.114*s,0)
		glint(prev,.116,IVORY)
		for i in range(1,10):
			var age := maxf(0.,t-i*.012)
			var along := 2.*age if age<.5 else (age-.5)*2.
			var offset := m.frame.x*(.52*sin(PI*along))
			var center := m.origin.lerp(m.point,along)+offset if age<.5 else m.point.lerp(returning_to,along)-offset
			var frame := m.frame.rotated(m.frame.z,(elapsed-(t-age)*m.lifespan)*5.)
			var at := center+frame*Vector3(-.088,.114*s,0)
			streak(prev,at,.044,Color(IVORY,1.-i*.1),.034)
			prev = at
	if not outbound and not m.arrived:
		m.arrived=true
		sound.cue("moon_return",m.point,-7.)

func sweep_moon(m: Mark, end: Vector3) -> void:
	var foe := raid.first_hit(m.previous,end,.17)
	while foe:
		raid.repel(foe)
		foe=raid.first_hit(m.previous,end,.17)
	m.previous=end
