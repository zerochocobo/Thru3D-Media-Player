extends RefCounted
## Roji in the rain. The pines, stepping stones, lanterns and rain chain are
## separate foreground silhouettes. Mist and the grove wrap around the veranda.
var k
var rng := RandomNumberGenerator.new()

func build(kit) -> void:
	build_landscape(kit)

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 50823
	k.layer = 1
	_distance()
	k.layer = 0
	_pool()
	# Islets of moss surround the pool, with an opening to the stone walk.
	for item in [Vector4(-4.8,-9.3,3.4,1.13),Vector4(-.75,-13.8,4.,.92),Vector4(4.77,-13.,4.5,1.25),
			Vector4(7.1,-8.6,3.1,.84),Vector4(9.8,-2.1,3.35,1.37),Vector4(7.8,2.,3.,1.15)]:
		_mound(Vector3(item.x,-.44,item.y),Vector3(item.z,item.w,item.z*.75),Color("345246"),Color("829263"),14)
	for i in 8:
		var p := Vector3(-1.84+i*.60,-.25,-6.93-i*.75+sin(i*1.39)*.28)
		_mound(p,Vector3(.54,.27,.41),Color("30433e"),Color("899895"),8)
	for i in 32:
		var a := TAU*i/32.
		var pos := Vector3(cos(a)*5.4+1.,-.27,-9.1+sin(a)*3.38)
		if pos.z > -6.74: continue
		var s := rng.randf_range(.20,.77)
		_mound(pos,Vector3(s,s*rng.randf_range(.4,1.2),s*.85),Color("213337"),Color("647674"),8)
	_lantern(Vector3(-2.58,.05,-8.12),1.03)
	_lantern(Vector3(7.61,-.32,-3.68),1.32)
	_pine(Vector3(-4.86,.24,-10.15),1.12,1.)
	_pine(Vector3(6.33,.14,-10.31),1.23,-1.)
	_pine(Vector3(10.79,.04,-.16),1.16,-1.)
	_pine(Vector3(1.47,.27,-14.37),.78,-1.)
	_chain()
	_azaleas()

func _far(a: float, r: float, y: float) -> Vector3:
	return Vector3(sin(a)*r,y,-cos(a)*r)

func _fade(p: Vector3, q: Vector3, v: Vector3, low: Color, high: Color) -> void:
	k.tri_colors(p,q,q+v,low,low,high)
	k.tri_colors(p,q+v,p+v,low,high,high)

func _distance() -> void:
	for i in 48:
		var a := TAU*i/48.
		var b := TAU*(i+1)/48.
		k.layer = 1
		_fade(_far(a,38.,-8.),_far(b,38.,-8.),Vector3.UP*49.,Color("e8ead6"),Color("638191"))
		k.layer = 0
		_fade(_far(a,16.8,-.43),_far(b,16.8,-.43),Vector3.UP*2.66,Color("5f796c"),Color("bebeb0"))
		k.quad(_far(a,16.46,2.21),_far(b,16.46,2.21),_far(b,16.8,2.54),_far(a,16.8,2.54),Color("324852"))
		k.quad(_far(a,16.43,2.09),_far(b,16.43,2.09),_far(b,16.43,2.24),_far(a,16.43,2.24),Color("253839"))
	k.layer = 3
	for i in 93:
		var a := rng.randf_range(-1.27,2.21)
		var r := rng.randf_range(17.4,31.)
		var base := _far(a,r,1.56)
		var h := rng.randf_range(3.25,8.09)+2.6*sin(4.2*a)
		var tip := base+Vector3(rng.randf_range(-.77,.77),h,rng.randf_range(-.52,.52))
		var u := Vector3(cos(a),0,sin(a))
		var width := u*(.052+.03*sin(i*2.31))
		var mist := clampf((r-16.)/15.,0.,1.)
		var hue := Color("274848").lerp(Color("beccc3"),mist)
		var crown := hue.lerp(Color("b2c1a1"),.21+.11*sin(i*3.1))
		var wood := hue.lerp(Color("544f46"),.18*(1.-mist))
		k.quad(base-width,base+width,tip+width*.46,tip-width*.46,wood)
		# Five uneven masses alternate along each trunk. Lower fans lean into
		# their own patch of sky instead of mirroring the opposite branch.
		for j in 5:
			var span := rng.randf_range(.42,1.7)
			var lift := rng.randf_range(.18,.72)
			var t := .97-j*.128+.056*sin(i*2.4+j*3.21)
			var root := base.lerp(tip,t-.117)
			var side := 1. if (j+i)%2 else -1.
			var axis := u*(span*side)
			var reach := (.18 if not j else .52+.21*sin(i*1.51+j))
			var mid := base.lerp(tip,t)+axis*reach
			var up := Vector3.UP*(lift+.18)
			var left := mid-axis*(.43+.23*lift)-up*.14
			var right := mid+axis*(.61+.18*cos(j*2.1+i))-up*.29
			var high := mid+up*(1.25 if not j else .73)-axis*(.16*sin(i+j*1.6))
			var blend := hue.lerp(crown,.32+.23*cos(.95*i+j))
			k.tri_colors(root,left,high,hue,blend,crown)
			k.tri_colors(root,high,right,hue,crown,blend)
			k.tri_colors(root,right,mid-up*.52,wood,blend,hue)
			if j==0 or j==2:
				var end := high.lerp(right,.68)+axis*.25+up*.17
				k.tri_colors(mid,high.lerp(right,.16),end,hue,crown,blend)
	for i in 17:
		var a := -.95+.18*i
		_mound(_far(a,15.,-.23),Vector3(2.6,rng.randf_range(1.,2.64),1.76),Color("294445"),Color("608070"),8)

func _mound(center: Vector3, scale: Vector3, base: Color, top: Color, sides: int) -> void:
	var rim: Array[Vector3] = []
	var cap: Array[Vector3] = []
	for j in sides:
		var a := TAU*j/sides
		var v := Vector3(cos(a),0,sin(a))*rng.randf_range(.83,1.16)
		rim.append(center+v*scale)
		cap.append(center+(v*.65+Vector3.UP*rng.randf_range(.65,.93))*scale)
	for j in sides:
		var c := base.lerp(top,rng.randf_range(.39,.84))
		k.tri_colors(rim[j-1],rim[j],cap[j],base,base,c)
		k.tri_colors(rim[j-1],cap[j],cap[j-1],base,c,c)
		k.tri_colors(cap[j-1],cap[j],center+Vector3.UP*scale.y,c,c,top)

func _pool() -> void:
	k.disc(Vector3(0,-.41,0),Vector3.RIGHT*18.,Vector3.BACK*18.,Color("485f54"),32)
	k.disc(Vector3(1,-.247,-9.45),Vector3.RIGHT*5.48,Vector3.BACK*3.33,Color("537977"),36)
	for i in 29:
		var p := Vector3(rng.randf_range(-2.4,4.67),-.243,-rng.randf_range(6.96,11.62))
		var r := rng.randf_range(.05,.39)
		k.motion(2,fmod(i*.618034,1.),p.x,p.z)
		k.band(p,Vector3.RIGHT*r,Vector3.BACK*r,.935,Color("91a69c"),10,.13,5.45)
	k.motion(0)
	for i in 45:
		var pos := Vector3(rng.randf_range(-2.8,4.85),-.24,rng.randf_range(-11.8,-7.))
		var c := Color("4b6865") if i%2 else Color("708c82")
		k.tri(pos,pos+Vector3.RIGHT*rng.randf_range(.18,1.34),pos+Vector3.BACK*.055,c)

func _lantern(p: Vector3, s: float) -> void:
	# Granite toro. Upswept hexagonal cap, an amber core and narrow stone bars.
	var gray := Color("495760")
	for piece in [Vector3(.09,.62,.18),Vector3(.50,.235,.64),Vector3(.88,.59,.13),
			Vector3(1.36,.68,.10),Vector3(1.68,.16,.18)]:
		k.box(p+Vector3.UP*piece.x*s,Vector3(piece.y,piece.z,piece.y)*s,gray)
	k.motion(3,p.x)
	k.box(p+Vector3.UP*1.13*s,Vector3(.362,.43,.362)*s,Color("ffcf7a"))
	k.motion(0)
	for i in 4:
		var dir := Vector3(.20,0,.20).rotated(Vector3.UP,i*PI/2.)
		k.box(p+(dir+Vector3.UP*1.13)*s,Vector3(.068,.442,.068)*s,gray)
	for i in 6:
		var a := Vector3.RIGHT.rotated(Vector3.UP,i*TAU/6.)
		var b := Vector3.RIGHT.rotated(Vector3.UP,(i+1)*TAU/6.)
		var x := p+(a*.636+Vector3.UP*1.402)*s
		var y := p+(b*.636+Vector3.UP*1.402)*s
		k.tri_colors(x,y,p+Vector3.UP*1.658*s,Color("587064"),Color("768777"),Color("879682"))
		k.quad(x,y,y-Vector3.UP*.067*s,x-Vector3.UP*.067*s,Color("293834"))

func _pine(p: Vector3, s: float, face: float) -> void:
	var root := p
	for i in 5:
		var end := p+Vector3((sin(i*2.13)*.63+.24)*face,(i+1)*.67,.34*cos(i*1.65))*s
		k.beam(root,end,(.22-i*.027)*s,(.21-i*.031)*s,Color("3f3a34"))
		for j in 2:
			var branch := end+Vector3((1.-2.*j)*(1.69-i*.263)*face,.32,(j-.4)*1.45)*s
			var elbow := end.lerp(branch,.73)-Vector3.UP*.17*s
			k.beam(end,elbow,.108*s,.095*s,Color("3f3a34"))
			k.beam(elbow,branch,.069*s,.054*s,Color("3f3a34"))
			var spread := (1.08-.08*i)*s*rng.randf_range(.70,1.08)
			_mound(branch,Vector3(spread,.36*s,.95*spread),Color("173737"),Color("688659"),9)
			_mound(branch+Vector3(.42*face,.05,-.23)*s,Vector3(.68,.29,.56)*spread,Color("23463f"),Color("759462"),7)
			# Irregular, overlapping sprays under the cloud-pruned crown.
			k.motion(7,branch.x,branch.y,branch.z)
			for l in 12:
				var offset := Vector3.RIGHT.rotated(Vector3.UP,l*TAU/12.)*spread
				var tip := branch+offset*rng.randf_range(.82,1.26)-Vector3.UP*.065
				var side := offset.cross(Vector3.UP)*.29
				k.tri_colors(branch+offset*.19+Vector3.UP*.24,tip-side,tip+side,Color("638062"),Color("23473c"),Color("284538"))
			k.motion(0)
		root = end
	_mound(root+Vector3.UP*.28*s,Vector3(.86,.61,.82)*s,Color("2e5140"),Color("82995f"),11)

func _azaleas() -> void:
	# Small wet leaves hide the join between the stones and the moss banks.
	for p in [Vector3(-2.23,-.19,-8.23),Vector3(-3.08,.06,-7.77),Vector3(3.72,.02,-10.13),
			Vector3(4.72,-.16,-8.46),Vector3(6.98,-.28,-3.01),Vector3(7.82,-.16,-4.52)]:
		var center: Vector3 = p
		_mound(center,Vector3(.73,.41,.56),Color("213e31"),Color("678341"),9)
		for i in 73:
			var a := rng.randf()*TAU
			var r := rng.randf()
			var outward := Vector3(sin(a),0,cos(a))
			var leaf := center+outward*r*.59+Vector3.UP*(.45-.26*r*r)
			var tip := leaf+outward*.12+Vector3.UP*rng.randf_range(.065,.175)
			var side := outward.cross(Vector3.UP)*.064
			var hue := Color("c0b05b") if i%7 else Color("de8868")
			k.tri_colors(leaf-side,leaf+side,tip,Color("355338"),Color("576938"),hue)
			if i%7 == 0:
				k.disc(tip,Vector3.RIGHT*.049,Vector3.UP*.038,Color("ef9081"),5)

func _chain() -> void:
	# Kusari-doi down the open side. Copper cups end at a stone basin.
	var p := Vector3(6.11,-.28,-1.77)
	_mound(p,Vector3(.63,.70,.59),Color("344345"),Color("71817b"),10)
	k.disc(p+Vector3.UP*.70,Vector3.RIGHT*.37,Vector3.BACK*.37,Color("adcbca"),16)
	k.beam(p+Vector3.UP*.82,p+Vector3.UP*3.41,.021,.021,Color("4d3f37"))
	for i in 13:
		var center := p+Vector3.UP*(.82+i*.195)
		k.motion(4,i/12.)
		for j in 5:
			var a := Vector3.RIGHT.rotated(Vector3.UP,j*TAU/5.)
			var b := Vector3.RIGHT.rotated(Vector3.UP,(j+1)*TAU/5.)
			k.quad(center+a*.021,center+b*.021,center+b*.081+Vector3.UP*.123,center+a*.081+Vector3.UP*.123,Color("6d6554"))
	# The last copper cup stops just above the water. Drop and rings share a clock.
	var lip := p+Vector3.UP*.82
	k.motion(5,lip.y,lip.x,lip.z)
	for i in 5:
		var a := lip + Vector3.RIGHT.rotated(Vector3.UP,i*TAU/5.)*.019
		var b := lip + Vector3.RIGHT.rotated(Vector3.UP,(i+1)*TAU/5.)*.019
		k.tri_colors(a,b,lip+Vector3.UP*.038,Color("d5e6dd"),Color("8da6a2"),Color("729495"))
		k.tri(a,b,lip-Vector3.UP*.017,Color("c0d4cf"))
	for i in 2:
		var water := p+Vector3.UP*(.705+i*.002)
		k.motion(6,i,water.x,water.z)
		k.band(water,Vector3.RIGHT*.35,Vector3.BACK*.35,.906,Color("e3ede3"),16)
	for i in 114:
		var pos := Vector3(rng.randf_range(-4.,5.86),rng.randf_range(-.18,3.24),rng.randf_range(-9.,-7.))
		if i%3 == 1: pos = Vector3(rng.randf_range(6.5,8.),pos.y,rng.randf_range(-6.6,1.18))
		k.motion(1,pos.y,fmod(i*.618034,1.),pos.x)
		k.tri(pos,pos+Vector3(.013,0,.011),pos+Vector3(.024,rng.randf_range(.052,.23),0),Color("adc9c4"))
	k.motion(0)
