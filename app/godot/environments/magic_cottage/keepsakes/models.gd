extends "turnery.gd"

var hits := {}
var contacts: Array[Vector4] = []

func shadow(p: Vector3, radius: float, slot := 0) -> void:
	contacts.append(Vector4(p.x,p.z,radius,slot))

# Bake soft contact weights directly into the wood. A negative focus tag
# identifies the pose which lifts off the tray, zero means stationary.
func tabletop(wood: Color, timber: bool) -> void:
	var nx := 24 if high else 16
	var nz := 14 if high else 10
	for j in nz+1:
		for i in nx+1:
			var p := Vector3(.448*(float(i)/nx-.5),0,.254*(float(j)/nz-.5))
			var shade := 0.
			var slot := 0
			for c in contacts:
				var d := Vector2(p.x-c.x,p.z-c.y).length()/c.z
				var weight := .57*(1.-smoothstep(.36,1.28,d))
				if weight>shade:
					shade = weight
					slot = int(c.w)
			var grain := .036*sin(j*2.4+.46*sin(i*.44+j)) if timber else 0.
			part(0,-slot)
			point(p,wood.darkened(grain+(.0 if slot else shade)))
			var k := points.size()-1
			if slot:
				colors[k] = Color(colors[k],shade)
			if i and j: face(k-nx-2,k-nx-1,k,k-1)
	part(0)
const STROKES := [
	[Vector3(-.081,.01,-.063),Vector3(-.082,.01,.037)],
	[Vector3(-.143,.01,-.018),Vector3(-.14,.01,.049)],
	[Vector3(-.14,.01,.049),Vector3(-.02,.01,.042)],
	[Vector3(-.018,.01,-.022),Vector3(-.02,.01,.052)]]
const NIB := Vector3(-.185,.018,.055)
const POT := Vector3(-.122,.045,.018)
const SPOUT := POT+Vector3(.096,.044,0)
const PERCH := Vector3(0,.123,.011)
const HUB := Vector3(0,.173,.029)
const PALM := Vector3(.108,.052,.012)

func target(key: String, at: Vector3, r: float) -> void:
	hits[key] = [at,r]
	part(hits.size(),hits.size())

func build(id: String, detailed: bool) -> ArrayMesh:
	high = detailed
	var wood := Color("7d4834")
	match id:
		"starship","deep_sea": wood = Color("33546a")
		"crystal_cave": wood = Color("664a81")
		"scholar_studio","tea_house": wood = Color("63281f")
		"sun_temple","desert_tent": wood = Color("a86530")
		"tree_house": wood = Color("658044")
	# A cantilever rests inside the front edge of each cushion.
	var seat := .431
	match id:
		"desert_tent": seat = .587
		"snow_cabin": seat = .468
		"tree_house","crystal_cave": seat = .407
		"starship": seat = .456
		"deep_sea","sun_temple","city_loft","tea_house": seat = .447
	var foot := Vector3(-.119,seat-.705,0)
	box(foot+UP*.007,Vector3(.178,.024,.183),wood.darkened(.36))
	box(foot+UP*.019,Vector3(.166,.003,.171),GOLD)
	for side: float in [-1.,1.]:
		var base := foot+Z*(.061*side)+UP*.019
		var top := Vector3(base.x,-.037,base.z)
		rod(base,top,.022,wood,10,.017)
		rod(base,base+UP*.018,.025,GOLD,10)
		rod(base.lerp(top,.31),top+X*.234,.011,wood,8,.015)
		box(top+X*.097,Vector3(.305,.019,.037),wood.darkened(.19))
	box(Vector3(0,-.023,0),Vector3(.445,.036,.252),wood.darkened(.4))
	box(Vector3(0,-.009,0),Vector3(.451,.006,.256),GOLD)
	# Recess the backing so the shaded top is the only surface at y=0.
	box(Vector3(0,-.0035,0),Vector3(.448,.005,.254),wood)
	box(Vector3(0,-.032,.126),Vector3(.44,.002,.001),COPPER)
	var timber := id not in ["city_loft","starship","crystal_cave","deep_sea"]
	if timber:
		for i in (26 if high else 12):
			var p := Vector3(-.155+.028*sin(2.5*i),.0001,-.105+.208*fmod(.616317*i,1.))
			var q := p+Vector3(.147+.095*sin(3.4*i),0,.002*sin(i))
			quad(p,p+Z*.0009,q+X*.08,q,wood.darkened(.24),wood.lightened(.056))
	for side: float in [-1.,1.]:
		box(X*.209*side,Vector3(.003,.002,.231),GOLD)
		box(Z*.115*side,Vector3(.42,.002,.003),GOLD)
		for sign_z: float in [-1.,1.]:
			var q := Vector3(.193*side,.001,.1*sign_z)
			box(q,Vector3(.012,.002,.012),GILT,Basis(UP,PI/4))
			rod(q-X*side*.019-Z*sign_z*.016,q-X*side*.008-Z*sign_z*.016,.0016,GOLD,5)
			if high:
				rod(q-X*side*.016-Z*sign_z*.019,q-X*side*.016+Z*sign_z*.005,.0016,GOLD,5)
	match id:
		"scholar_studio": scholar()
		"snow_cabin": lodge()
		"tea_house": tea()
		"starship": stars()
		"tree_house": bird()
		"deep_sea": port()
		"desert_tent": lantern()
		"crystal_cave": cave()
		"captains_cabin": wheel()
		"sun_temple": lyre()
		"city_loft": vinyl()
	tabletop(wood,timber)
	return mesh()

func scholar() -> void:
	var p := X*-.083
	target("ink",p+UP*.027,.113)
	part(0,1)
	box(p+UP*.004,Vector3(.163,.005,.21),BONE.darkened(.19))
	# Keep the writing area planar. Only the selvages curl into the rollers.
	for j in 12:
		var a := float(j)/6.-1.
		var b := a+1./6.
		var v := p+Z*(a*.098)+UP*(.0075+.009*pow(absf(a),12.))
		var w := p+Z*(b*.098)+UP*(.0075+.009*pow(absf(b),12.))
		quad(v-X*.081,v+X*.081,w+X*.081,w-X*.081,BONE.darkened(.19*pow(absf(a),7.)),BONE.darkened(.19*pow(absf(b),7.)))
	for j in (46 if high else 17):
		var a := p+Vector3(.068*sin(2.4*j),.0078,.072*sin(j*.71))
		quad(a,a+Z*.0006,a+X*.009+Z*.001,a+X*.012,BONE.darkened(.09),BONE)
	for side: float in [-1.,1.]:
		var end := p+Z*.102*side+UP*.011
		rod(end-X*.096,end+X*.096,.009,GOLD,10)
		rod(end-X*.082,end+X*.082,.0095,BONE,12)
	box(p+Vector3(.047,.008,.069),Vector3(.019,.002,.019),RED)
	turn(NIB-UP*.018,[[0.,.02,INK],[.015,.02,BLUE],[.017,.019,INK],[.017,0.,DARK]],10)
	for i in 3:
		box(p+Vector3(.043+i*.004,.009,.069),Vector3(.001,.001,.012-i*.002),BONE)
	part(1,1)
	rod(NIB+UP*.031,NIB+UP*.195,.0053,GOLD)
	rod(NIB,NIB+UP*.027,.001,DARK,8,.007)
	rod(NIB+UP*.027,NIB+UP*.047,.007,INK)
	rod(NIB+UP*.169,NIB+UP*.2,.006,RED)
	for i in STROKES.size():
		part(4+i,1)
		# The same timed gesture, with pressure, a dry edge and a lifted finish.
		var start: Vector3 = STROKES[i][0]
		var axis: Vector3 = STROKES[i][1]-start
		var normal := axis.cross(UP).normalized()
		for j in 9:
			var t := float(j)/9.
			var end := t+1./9.
			var a := start+axis*t+normal*(.0013*sin(4.*t+i))
			var b := start+axis*end+normal*(.0013*sin(4.*end+i))
			var ra := normal*(.0037+.0011*cos(t*5.+i))
			var rb := normal*(.0037+.0011*cos(end*5.+i))
			if j==8: rb *= .61
			quad(a-ra,a+ra,b+rb,b-rb,INK,INK.lightened(.055 if j>=6 else .006))
			if high: quad(a+ra*1.16,a+ra*1.32,b+rb*1.28,b+rb*1.18,INK.lightened(.28),INK.lightened(.49))
	# Unused nib segments collapse to a point. Handwriting never rebuilds the mesh.
	for i in 48:
		part(16+i,1)
		quad(Vector3(-1,.009,0),Vector3(1,.009,0),Vector3(.85,.009,1),Vector3(-.85,.009,1),INK,DARK)
	var bowl := Vector3(.112,0,-.014)
	part(0)
	shadow(bowl,.072)
	target("feed",bowl+UP*.053,.084)
	turn(bowl,[[0.,.04,INK],[.017,.047,BLUE],[.059,.075,ICE],[.067,.075,GOLD],[.066,.069,BONE],[.042,.055,BLUE],[.041,0.,INK]],18)
	for i in 18:
		var a := i*2.4
		var q := bowl+Vector3(cos(a),0,sin(a))*(.012+float(i%5)*.01)+UP*(.048+.003*(i%3))
		part(8+i%6 if i<6 else 0,2)
		oval(q,Vector3(.008,.006,.006),GOLD if i%3 else BONE,Basis(UP,a),6)

func lodge() -> void:
	shadow(X*-.102,.099)
	gloss = .055
	var p := Vector3(-.102,.063,0)
	target("log",p,.105)
	for i in 3:
		part(1 if i==2 else 0,1)
		var q := p+Vector3(0,.039 if i==2 else -.027,(i-.5)*.068 if i<2 else 0.)
		var u := Vector3(.082,.006*i,.012*(i-1))
		rod(q-u,q+u,.034,WOOD if i else COPPER,12)
		for s: float in [-1.,1.]:
			rod(q+u*s,q+u*s*1.03,.029,GILT,10)
			var cut := q+u*s*1.034
			hoop(cut,.017,.0013,COPPER,along(u),12)
			if high:
				hoop(cut+UP*.002,.008,.001,WOOD,along(u),10)
				rod(cut+UP*.026,cut+UP*.012+Z*.005,.0016,DARK,5,.0003)
		for j in 4:
			var bark := q+Vector3(0,sin(.91*j),cos(.91*j))*.034
			rod(bark-u*(.89-.14*sin(j+i)),bark+u*(.56+.28*sin(2*j+i)),.002,Color("603220"),5,.0008)
	part(0)
	gloss = .64
	shadow(PALM-UP*PALM.y,.071,2)
	target("coffee",PALM,.085)
	var mug := PALM-UP*PALM.y
	turn(mug,[[.001,.049,DARK],[.01,.056,RED],[.095,.059,RED],[.098,.061,BONE],[.106,.061,BONE],[.106,.055,BONE],[.093,.054,WOOD],[.093,0.,DARK]],22)
	hoop(PALM+X*.057,.032,.008,BONE,FACE,18)
	hoop(PALM+UP*.009,.058,.004,BONE)
	for i in 3:
		hoop(mug+UP*.094-X*(i*.008),.03-i*.009,.0017,GILT,Basis.IDENTITY,16,.2,5.7)
		part(4+i,2)
		var steam := PALM+Vector3((i-1)*.021,.047,0)
		for k in 7:
			var a := steam+Vector3(sin(k*.9+i)*.008,k*.013,0)
			var b := steam+Vector3(sin((k+1)*.9+i)*.008,(k+1)*.013,0)
			rod(a,b,.0018,BONE,4,.0013)
		part(2,2)

func tea() -> void:
	gloss = .56
	shadow(POT-UP*.045,.076,1)
	target("tea",POT,.096)
	turn(POT,[[-.044,.036,DARK],[-.031,.062,TEAL],[.008,.071,ICE],[.027,.061,TEAL],[.035,.042,GOLD],[.041,.045,TEAL],[.05,.016,ICE],[.05,0.,TEAL]],20)
	oval(POT+UP*.055,Vector3.ONE*.011,GOLD)
	rod(POT+X*.041,SPOUT,.023,TEAL,11,.011)
	rod(SPOUT,SPOUT+X*.002+UP*.002,.007,DARK)
	hoop(POT+UP*.014,.072,.005,GOLD,FACE,20,PI,TAU)
	for side: float in [-1.,1.]:
		rod(POT+X*.061*side,POT+X*.073*side+UP*.016,.008,GOLD,7)
	hoop(POT-UP*.019,.067,.0025,GOLD)
	hoop(POT-UP*.023,.065,.0016,BONE)
	var cup := Vector3(.025,0,.018)
	part(0)
	shadow(cup,.048)
	turn(cup,[[0.,.026,TEAL],[.021,.035,ICE],[.063,.037,BONE],[.066,.038,GOLD],[.066,.033,BONE],[.026,.027,TEAL],[.026,0.,INK]])
	part(4)
	rod(cup+UP*.031,cup+UP*.033,.032,Color("c18729"),14)
	part(5)
	rod(Vector3.ZERO,UP,.0032,GOLD,7,.0022)
	var hook := Vector3(.154,.284,.017)
	part(0)
	rod(hook-Z*.108,hook,.005,GOLD)
	rod(hook-Z*.108,hook-Z*.108-UP*.283,.006,COPPER)
	target("chime",hook-UP*.084,.081)
	rod(hook,hook-UP*.055,.002,GOLD)
	turn(hook,[[-.119,.045,GOLD],[-.104,.041,BLUE],[-.066,.034,TEAL],[-.052,.01,ICE],[-.05,0.,GOLD]])
	rod(hook-UP*.105,hook-UP*.167,.002,GOLD)
	oval(hook-UP*.13,Vector3.ONE*.009,GOLD)
	box(hook-UP*.203,Vector3(.028,.075,.003),BONE)
	box(hook-UP*.221+Z*.002,Vector3(.014,.014,.002),RED,Basis(Z,PI/4))
const ORRERY := Vector3(-.069,.156,0)
const LEVER := Vector3(.153,.03,.013)
const MAP := [Vector3(-.162,.091,0),Vector3(-.123,.023,0),Vector3(-.062,.035,.006),
	Vector3(-.009,-.005,0),Vector3(.014,-.027,0),Vector3(.034,-.04,0),
	Vector3(.064,-.115,.004),Vector3(.123,-.074,.005),Vector3(.081,.056,0),
	Vector3(.02,.076,0),Vector3(-.062,.035,.006)]
func stars() -> void:
	shadow(ORRERY-UP*.156,.102)
	turn(ORRERY,[[-.155,.084,INK],[-.139,.091,BLUE],[-.135,.088,ICE],[-.13,.068,INK],
		[-.122,.071,BLUE],[-.118,.047,ICE],[-.118,0.,ICE]],20)
	target("chart",ORRERY,.133)
	oval(ORRERY,Vector3.ONE*.036,Color("ffbe61"),Basis.IDENTITY,18)
	for i in 3:
		part(4+i,1)
		var ring := Basis(UP,i*.94)*Basis(X,.28+i*.41)
		var r := .062+i*.028
		hoop(ORRERY,r,.0026,ICE if i==0 else BLUE,ring,28)
		var planet := ORRERY+ring.x*r
		oval(planet,Vector3.ONE*(.008+.005*i),[TEAL,RED,ICE][i],Basis.IDENTITY,12)
		if i==2: hoop(planet,.028,.0027,BONE,ring,16)
	part(7,1)
	var base := ORRERY+UP*.301
	for i in MAP.size():
		var v: Vector3 = MAP[i]
		oval(base+v,Vector3.ONE*(.012 if i%4==0 else .006),GILT if i%4==0 else ICE,Basis.IDENTITY,8)
		if i: rod(base+v,base+MAP[i-1],.0015,BLUE,5)
	for i in (19 if high else 8):
		var v := Vector3(cos(i*2.4),sin(i*2.4),sin(i)*.3)*(.092+.007*i)
		oval(base+v,Vector3.ONE*.0024,ICE,Basis.IDENTITY,5)
	part(0)
	box(LEVER-UP*.011,Vector3(.102,.038,.151),INK)
	for s: float in [-1.,1.]:
		box(LEVER+X*.038*s+UP*.012,Vector3(.014,.034,.108),BLUE)
	target("shade",LEVER+UP*.046,.068)
	rod(LEVER,LEVER+UP*.078,.008,ICE)
	rod(LEVER+UP*.073-X*.04,LEVER+UP*.073+X*.04,.016,TEAL)
	rod(LEVER+UP*.073-X*.021,LEVER+UP*.073+X*.021,.0168,ICE)
	for i in 4:
		part(8+i,2)
		box(LEVER+Vector3(.015*i-.023,.010,.055),Vector3(.009,.002,.014),GOLD)

func port() -> void:
	for i in 3: shadow(X*((i-1)*.097),.089)
	# A miniature repeater of the salon window, with a moving reef fish.
	var p := HUB-Z*.027
	var axis := Basis(X,-.24)*FACE
	box(Vector3(0,.015,0),Vector3(.33,.03,.123),INK)
	turn(p,[[-.037,0.,INK],[-.036,.157,INK],[.004,.167,COPPER],
		[.009,.166,GOLD],[.009,.141,WOOD],[.003,.136,BLUE]],30,axis)
	target("tap",p,.175)
	turn(p,[[.003,.139,INK],[.014,.115,BLUE],[.022,.066,TEAL],[.027,0.,ICE]],28,axis)
	hoop(p+axis.y*.009,.135,.005,GOLD,axis,28)
	for i in 12:
		var stone := p+(axis.x*sin(i*TAU/12.)+axis.z*cos(i*TAU/12.))*.154
		rod(stone+axis.y*.009,stone+axis.y*.019,.007,GILT,6)
	part(4,1)
	var fish := p+axis.y*.044
	oval(fish,Vector3(.048,.029,.012),Color("f69953"),Basis.IDENTITY,14)
	for i in 2:
		oval(fish-X*(i*.023-.013),Vector3(.006,.027-i*.002,.0126),BONE)
	oval(fish+X*.026+UP*.009+Z*.010,Vector3.ONE*.004,DARK)
	part(5,1)
	quad(fish-X*.036+UP*.004,fish-X*.036-UP*.004,fish-X*.07-UP*.023,fish-X*.068+UP*.026,RED,GILT)
	for i in 2:
		part(6+i,1)
		hoop(p+axis.y*.064,.127,.0023,ICE,axis,32,.4*i,5.7+.4*i)
	for i in 4:
		part(8+i,1)
		hoop(p+axis.y*.046+X*(.051+.006*i),.006,.0016,BONE,axis,12)

func bird() -> void:
	# Blue tit. The layered primaries fold against the back when it alights.
	var foot := Vector3(0,.003,-.012)
	shadow(Vector3.ZERO,.085)
	turn(foot,[[0.,.083,DARK],[.018,.079,WOOD],[.025,.061,GOLD],[.026,0.,WOOD]],16)
	rod(foot,PERCH-.014*UP,.021,WOOD,10,.012)
	hoop(foot+UP*.021,.066,.003,GOLD,Basis.IDENTITY,16)
	for i in 8:
		var seed := Vector3(sin(i*2.4),0,cos(i*2.4))*(.031+i*.004)
		oval(foot+seed+UP*.028,Vector3(.004,.003,.005),GILT,Basis(UP,i),6)
	rod(PERCH-.013*UP-.125*X,PERCH-.013*UP+.125*X,.014,WOOD)
	for s: float in [-1.,1.]:
		var twig := PERCH-.095*UP
		var tip := twig+X*.125*s+UP*.042
		rod(twig,tip,.007,WOOD,7,.003)
		for i in 3:
			var angle := i*1.2
			oval(tip+X*(.017*i*s),Vector3(.028,.008,.015),Color("82a73c"),Basis(Z,s*angle)*Basis(X,angle),7)
	var p := PERCH
	target("bird",p+UP*.074,.113)
	for s: float in [-1.,1.]:
		rod(p+X*.016*s,p+X*.016*s+UP*.038-Z*.007,.003,GOLD)
		for j in 3: rod(p+X*.016*s,p+X*(.016*s+.008*(j-1))+Z*.017,.0019,COPPER,5)
	oval(p+UP*.064,Vector3(.049,.054,.075),Color("eec23e"),Basis(X,-.38),14)
	oval(p+UP*.077-Z*.026,Vector3(.047,.042,.063),Color("8da24c"),Basis(X,-.32),12)
	part(4,1)
	var h := p+UP*.108+Z*.036
	oval(h,Vector3(.045,.044,.046),BONE,Basis.IDENTITY,16)
	oval(h+UP*.022,Vector3(.043,.028,.043),BLUE,Basis.IDENTITY,16)
	oval(h+Z*.003,Vector3(.046,.012,.045),INK,Basis.IDENTITY,14)
	for s: float in [-1.,1.]:
		var eye := h+Vector3(.030*s,.008,.033)
		oval(eye,Vector3.ONE*.007,DARK)
		oval(eye+Vector3(-.001,.002,.005),Vector3.ONE*.0025,BONE,Basis.IDENTITY,6)
	rod(h+Z*.04,h+Z*.066-UP*.005,.009,DARK,8,.001)
	rod(h+Z*.039-UP*.008,h+Z*.063-UP*.006,.006,GOLD,8,.001)
	for i in 2:
		var s := i*2.-1.
		part(5+i,1)
		var hinge := p+Vector3(.034*s,.086,.008)
		oval(hinge-Z*.045,Vector3(.018,.034,.056),BLUE,Basis(X,-.45))
		for j in 5:
			var root := hinge+Vector3(.011*s,.01-j*.008,-.016)
			var tip := root+Vector3(.012*s,-.035,-.089+.008*j)
			rod(root,tip,.011,BLUE if j%2 else INK,7,.003)
			rod(root.lerp(tip,.49),root.lerp(tip,.57),.008,BONE,7)
	part(7,1)
	for i in 3:
		rod(p+Vector3(0,.065,-.042),p+Vector3((i-1)*.02,.037,-.158),.012,BLUE if i==1 else INK,7,.006)

func cave() -> void:
	for i in 3: shadow(X*((i-1)*.138),.076,1+i)
	for i in 3:
		var p := Vector3((i-1)*.138,.004,0)
		var h := [ .16,.258,.196 ][i] as float
		var hue: Color = [Color("4ac7d9"),Color("ad74de"),Color("ef778a")][i]
		part(0)
		turn(p,[[0.,.062,INK],[.022,.065,BLUE],[.025,.064,GILT],[.031,.055,DARK],[.031,0.,INK]],12)
		target(["crystal","crystal2","crystal3"][i],p+UP*h*.59,.075)
		for j in 3:
			var height := h if not j else .09-j*.009
			var base := p+UP*.028+X*(.03*(j*2-3) if j else 0.)+Z*(.024 if j else 0.)
			var v := Basis(Z,.48*(3-j*2) if j else 0.)
			var radius := .045 if not j else .017
			for k in 6:
				var a := TAU*k/6.+.34
				var u := v*Vector3(cos(a),0,sin(a))*radius
				var w := v*Vector3(cos(a+TAU/6.),0,sin(a+TAU/6.))*radius
				var edge := base+v.y*height*.72
				var tint := hue.darkened(.29-(k%3)*.283)
				quad(base+u,base+w,edge+w,edge+u,hue.darkened(.53-(k%3)*.105),tint)
				if not j and k<3:
					rod(base+u,edge+u,.00074,hue.lightened(.31),4)
					rod(edge+u,base+v.y*height,.0009,BONE,4)
				var n := points.size()
				point(edge+w,tint)
				point(edge+u,tint.lightened(.1))
				point(base+v.y*height,BONE)
				indices.append_array(PackedInt32Array([n,n+1,n+2]))
		part(i+4,i+1)
		hoop(p,.064,.002,hue.lightened(.63),Basis.IDENTITY,22)
const LAMP := Vector3(-.102,0,0)
const COAL := Vector3(.115,0,.011)
func lantern() -> void:
	shadow(LAMP,.09,1)
	target("lantern",LAMP+UP*.116,.108)
	turn(LAMP,[[.001,.068,DARK],[.012,.081,GOLD],[.019,.07,COPPER],[.031,.052,GOLD],
		[.053,.062,WOOD],[.18,.062,GOLD],[.194,.081,COPPER],[.202,.079,GILT],
		[.205,.066,INK],[.229,.041,TEAL],[.236,.029,GOLD],[.25,.012,COPPER],[.254,0.,GILT]],12)
	hoop(LAMP+UP*.284,.035,.005,GOLD,FACE,16)
	for i in 8:
		var a := i*TAU/8.
		var frame := Basis(UP,a)
		var p := LAMP+UP*.118+frame.z*.064
		var u := frame.x*.024
		part(4,1)
		quad(p-u-UP*.04,p+u-UP*.04,p+u+UP*.024,p-u+UP*.024,Color("ff8123"),GILT)
		quad(p-u+UP*.024,p+u+UP*.024,p+u*.07+UP*.052,p-u*.07+UP*.052,GILT,RED)
		box(p+frame.z*.002,Vector3(.022,.022,.003),RED if i%2 else BONE,frame*Basis(Z,.7854))
		part(1,1)
		rod(p-u-UP*.065,p-u+UP*.067,.004,GOLD,6)
		rod(p-u-UP*.035,p+u+UP*.017,.0022,COPPER,5)
		rod(p+u-UP*.035,p-u+UP*.017,.0022,COPPER,5)
	part(0)
	shadow(COAL,.081)
	turn(COAL,[[.002,.063,COPPER],[.012,.043,GOLD],[.029,.069,WOOD],[.047,.078,GOLD],[.049,.078,INK],[.048,0.,DARK]],16)
	target("coal",COAL+UP*.064,.084)
	for i in 10:
		var p := COAL+Vector3(sin(i*2.4),0,cos(i*2.4))*.045+UP*.054
		oval(p,Vector3(.023,.018,.017),RED if i%3 else WOOD,Basis(UP,i))
		rod(p+UP*.018,p+X*.015+UP*.014,.002,GILT,5)
	oval(COAL+UP*.06,Vector3(.027,.024,.031),Color("ff7817"))
	for i in 8:
		part(5+i,2)
		oval(COAL+UP*.079,Vector3(.002,.005,.002),GILT,Basis.IDENTITY,6)

func wheel() -> void:
	shadow(Vector3.ZERO,.128)
	box(Vector3(0,.017,0),Vector3(.205,.034,.147),COPPER)
	turn(Vector3(0,.033,-.041),[[0.,.06,WOOD],[.021,.066,GOLD],[.034,.049,WOOD],
		[.043,.038,DARK],[.121,.024,COPPER],[.169,.037,GOLD],[.169,0.,GOLD]],14)
	rod(HUB-Z*.081,HUB,.026,COPPER)
	target("wheel",HUB,.18)
	hoop(HUB,.123,.014,WOOD,FACE,32)
	hoop(HUB+Z*.012,.123,.0037,GOLD,FACE,32)
	for i in 8:
		var a := TAU*i/8.
		var frame := Basis(Z,a)
		turn(HUB,[[.02,.012,COPPER],[.036,.012,GOLD],[.056,.007,WOOD],[.082,.01,COPPER],
			[.096,.009,WOOD],[.113,.012,GOLD],[.132,.012,GOLD],[.141,.008,DARK],
			[.159,.012,GILT if i==0 else WOOD],[.174,.011,RED if i==0 else WOOD],[.177,0.,GOLD]],8,frame)
		rod(HUB+frame.y*.123+Z*.013,HUB+frame.y*.123+Z*.02,.006,GILT,6)
	turn(HUB,[[-.013,.028,COPPER],[.012,.034,GOLD],[.021,.033,WOOD],[.023,.028,GILT],
		[.024,.022,INK],[.024,0.,INK]],16,FACE)
	for i in 4:
		var a := Basis(Z,i*PI*.5)
		quad(HUB+Z*.025-a.x*.004,HUB+Z*.025+a.x*.004,HUB+Z*.025+a.x*.001+a.y*.021,
			HUB+Z*.025-a.x*.001+a.y*.021,RED if not i else BONE,GILT)

const STRINGS := 7
func lyre() -> void:
	for i in 3: shadow(X*((i-1)*.096),.086)
	box(Vector3(0,.012,0),Vector3(.311,.024,.126),BLUE)
	box(Vector3(0,.026,0),Vector3(.302,.007,.132),GOLD)
	oval(Vector3(0,.057,0),Vector3(.15,.048,.046),COPPER,Basis.IDENTITY,18)
	for s: float in [-1.,1.]:
		var p := Vector3(.117*s,.066,0)
		var q := Vector3(.131*s,.203,0)
		var top := Vector3(.161*s,.291,0)
		rod(p,q,.024,GOLD,10,.014)
		rod(q,top,.014,GOLD,10,.021)
		oval(top+UP*.013,Vector3(.021,.027,.022),BLUE)
		hoop(top+UP*.013,.023,.004,GOLD,FACE,12)
		rod(p+Z*.026,q+Z*.017,.004,BLUE)
	rod(Vector3(-.15,.272,0),Vector3(.15,.272,0),.012,GOLD,10)
	target("harp",Vector3(0,.169,.027),.17)
	rod(Vector3(-.104,.092,.033),Vector3(.104,.092,.033),.009,INK)
	for i in STRINGS:
		var x := (i-3)*.031
		rod(Vector3(x,.251,0),Vector3(x,.29,0),.006,TEAL if i%2 else BLUE,6)
		oval(Vector3(x,.292,0),Vector3.ONE*.009,GOLD,Basis.IDENTITY,6)
		part(4+i,1)
		rod(Vector3(x,.093,.033),Vector3(x,.267,.009),.0024,GILT,5)
		part(1,1)
		box(Vector3(x,.055,.047),Vector3(.016,.016,.002),TEAL if i%2 else BLUE,Basis(Z,.7854))

const DISC := Vector3(-.044,.057,0)
const ARM := Vector3(.149,.081,-.065)
func vinyl() -> void:
	box(Vector3(0,.02,0),Vector3(.398,.04,.237),WOOD)
	box(Vector3(0,.04,0),Vector3(.389,.006,.231),COPPER)
	box(Vector3(0,.045,0),Vector3(.378,.006,.223),Color("403946"))
	shadow(Vector3.ZERO,.204)
	rod(DISC-UP*.008,DISC,.105,Color("82909e"),32)
	target("record",UP*.067,.184)
	turn(DISC,[[0.,.103,DARK],[.005,.104,INK],[.005,.09,Color("374053")],[.005,.064,DARK],
		[.005,.036,INK],[.005,.034,RED],[.005,.023,RED],[.005,0.,GOLD]],40)
	for i in (9 if high else 4):
		hoop(DISC+UP*.005,.039+i*(.007 if high else .015),.00068,Color("465062"),Basis.IDENTITY,32)
	rod(DISC,DISC+UP*.019,.004,GILT)
	box(DISC+UP*.006+Z*.026,Vector3(.02,.002,.004),GILT)
	for side: float in [-1.,1.]:
		for i in 3:
			var u := Basis(UP,.24+i*.04).x*side
			rod(DISC+u*.045+UP*.006,DISC+u*.096+UP*.006,.001,Color("72798d"),5)
	part(0,1)
	rod(ARM-UP*.034,ARM,.022,COPPER)
	rod(ARM,ARM+UP*.011,.015,GOLD)
	part(2,1)
	var tip := ARM+Vector3(-.026,0,.144)
	rod(ARM-Z*.029,ARM+Z*.115,.006,BONE)
	rod(ARM+Z*.115,tip,.005,BONE)
	box(tip,Vector3(.017,.014,.03),GOLD,Basis(UP,-.5))
	rod(tip,tip-UP*.018,.002,INK)
	part(3,1)
	box(Vector3(.097,.052,.083),Vector3(.023,.008,.013),RED)
	part(0)
	for i in 12:
		box(Vector3(-.162+i*.018,.021,.119),Vector3(.011,.019,.002),DARK)
	for x: float in [.109,.158]:
		rod(Vector3(x,.021,.118),Vector3(x,.021,.134),.014,GOLD,12)
