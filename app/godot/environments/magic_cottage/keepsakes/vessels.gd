extends "turnery.gd"
## Reuse each imported grab pivot, bench and soil height. One opaque surface
## per movable object, including handles, decoration and underplanting.
const LIP := Vector3(0,.16,.20)
const SOIL := Vector3(0,.1925,0)
const SILVER := Color("b6cdd7")
const IRON := Color("393c45")
const MOSS := Color("82a14a")
const JADE := Color("4b9782")
const PORCELAIN := Color("eff5ec")
# Glaze, trim, planter, enamel highlight.
const SCHEMES := {
	"scholar_studio":[PORCELAIN,Color("244c94"),Color("934536"),BLUE],
	"snow_cabin":[Color("bd3924"),IRON,Color("885031"),PORCELAIN],
	"starship":[SILVER,INK,BLUE,ICE],
	"deep_sea":[Color("26647a"),SILVER,INK,Color("f6aa50")],
	"tree_house":[Color("c18448"),Color("754020"),WOOD,MOSS],
	"sun_temple":[GOLD,COPPER,Color("d2b181"),GILT],
	"crystal_cave":[Color("815db3"),ICE,Color("424589"),Color("ceaeff")],
	"captains_cabin":[Color("bf663a"),GOLD,WOOD,Color("ffe5ac")],
	"city_loft":[Color("82c6cb"),IRON,PORCELAIN,ICE],
	"tea_house":[IRON,Color("825537"),Color("877260"),Color("abb297")],
	"desert_tent":[Color("97472b"),GOLD,TEAL,Color("ffe29b")]
}

func make(id: String, jug: bool, detailed: bool, on_bench := false) -> ArrayMesh:
	distant = on_bench
	high = detailed and not distant
	var colorset: Array = SCHEMES[id]
	if jug: _jug(id,colorset[0],colorset[1],colorset[3])
	else: _pot(id,colorset[2],colorset[1],colorset[3])
	var model := mesh()
	var coat := ShaderMaterial.new()
	coat.shader = preload("vessels.gdshader")
	coat.resource_name = "vessel"
	model.surface_set_material(0,coat)
	return model

func _jug(id: String, c: Color, band: Color, accent: Color) -> void:
	var foot := -.21591
	var sides := 28
	var r := .159
	var neck := .086
	var top := .105
	var belly := -.055
	var base := .102
	var frame := Basis.IDENTITY
	gloss = .60
	match id:
		"starship","deep_sea":
			r = .127 if id=="starship" else .148
			base = r
			neck = r*.79
			top = .135
			belly = .048
			gloss = .88
		"snow_cabin":
			base = .152
			neck = .104
			belly = -.133
		"sun_temple":
			base = .067
			belly = .019
			neck = .144
			turn(Vector3.ZERO,[[foot,0.,band],[foot,.132,c],[foot+.016,.129,accent],[-.16,.053,c]],24)
		"crystal_cave":
			sides = 8
			neck = .072
			gloss = .94
		"city_loft":
			r = .124
			neck = .051
			top = .156
			gloss = 1.
		"captains_cabin","desert_tent":
			frame = Basis.from_scale(Vector3(1.,1.,.72))
			neck = .054
			top = .136
			gloss = .13 if id=="desert_tent" else .85
		"tea_house":
			top = .049
			neck = .095
			gloss = .18
		"tree_house": gloss = .12
	if id=="city_loft":
		# An open carafe with a separate waterline and fine glass edge strips.
		turn(Vector3.ZERO,[[foot,0.,band],[foot,base,accent],[foot+.023,r,c],
			[belly,r,c.darkened(.14)],[belly+.006,r,accent],[belly+.005,0.,c]],sides)
		turn(Vector3.ZERO,[[top-.081,.079,c],[top-.02,neck,accent],[top,neck+.005,c],
			[top,.041,accent],[top-.028,.04,band]],sides)
		for i in 6:
			var d := Basis(UP,i*PI/3.).z
			rod(d*r+UP*belly,d*.079+UP*(top-.081),.004,accent,5,.003)
	else:
		turn(Vector3.ZERO,[[foot,0.,DARK],[foot,base,band],[foot+.016,base+.009,c],
			[lerpf(foot,belly,.58),r*.92,c.darkened(.18)],[belly,r,c],[lerpf(belly,top,.52),r*.93,c],
			[top-.026,neck,c],[top-.013,neck+.009,band],[top,neck+.008,accent],[top,.0,band]],sides,frame)
	if id in ["scholar_studio","snow_cabin","tea_house","tree_house","sun_temple"]:
		turn(UP*top,[[0.,neck,c],[.013,neck*.83,c],[.032,.02,c],[.045,.026,band],[.058,.018,accent],[.058,0.,band]],sides)
	elif id!="city_loft":
		turn(UP*top,[[0.,neck*.62,band],[.031,neck*.62,band],[.037,neck*.57,accent],[.038,0.,c]],sides)
	# Taper and overlap the two cast sections, terminating exactly at LIP.
	var elbow := Vector3(0,.077,.159)
	rod(Vector3(0,-.062 if id=="city_loft" else -.04,.064),elbow,.048,c,12,.029)
	var axis := along(LIP-elbow)
	turn(elbow,[[0.,.03,c],[.078,.022,c],[.088,.027,band],[.092,.019,accent],[.092,0.,INK]],12,axis)
	if id in ["tea_house","tree_house"]:
		hoop(UP*-.007,.152,.012,band,FACE,22,PI,TAU)
		if not distant: hoop(UP*-.007,.152,.017,WOOD,FACE,10,4.24,5.18)
	elif id in ["starship","deep_sea","city_loft"]:
		box(Vector3(0,-.016,-.202),Vector3(.035,.224,.032),band)
		box(Vector3(-.019,-.016,-.202),Vector3(.005,.19,.016),accent)
		for h: float in [-.117,.082]:
			box(Vector3(0,h,-.14),Vector3(.035,.031,.153),c)
		if not distant:
			for j in 5:
				box(Vector3(-r*.972,belly-.009*j,.003),Vector3(.011,.004,.024 if j%2 else .046),accent)
	else:
		hoop(Vector3(0,-.024,-.087),.122,.017,band,Basis(Z,X,UP),21,PI*.47,PI*1.46)
	if distant:
		hoop(UP*belly,r,.007,band if id=="scholar_studio" else accent,frame,sides)
		return
	if id=="scholar_studio":
		# Cobalt lotus petals taper towards the shoulder.
		for i in 14:
			var f := Basis(UP,TAU*i/14.)
			var p := f.z*(r+.002)+UP*belly
			var v := f.x*.024
			quad(p-v,p-f.z*.007+UP*.047,p+v,p-f.z*.008-UP*.052,accent,band)
			quad(p-v*.46,p-f.z*.003+UP*.031,p+v*.46,p-f.z*.003-UP*.023,PORCELAIN,ICE)
			oval(p+UP*.061-f.z*.006,Vector3.ONE*.007,band,f,5)
		hoop(UP*.021,.148,.004,band)
		hoop(UP*.034,.141,.002,band)
	elif id in ["tree_house","tea_house","desert_tent"]:
		for i in (22 if high else 14):
			var u := frame*Basis(UP,TAU*i/(22 if high else 14))
			var p := u.z*r+UP*belly
			if id=="tree_house": rod(p-u.z*.014-UP*.092,p-u.z*.01+UP*.085,.009,band,5)
			elif id=="desert_tent":
				rod(p-u.x*.009,p+u.x*.009,.003,accent,5)
				rod(p-UP*.073-u.z*.012,p+UP*.081-u.z*.011,.005,c.darkened(.31),5)
			else: oval(p,Vector3(.009,.009,.008),band,u,5)
		if id=="tree_house":
			for i in 4: hoop(UP*(belly+.025*(i-1)),r-.003,.006,GOLD,frame,20)
	else:
		hoop(UP*belly,r,.006,accent,frame,sides)
		if id=="snow_cabin": hoop(UP*(belly+.019),r-.003,.004,accent)
		if id=="captains_cabin":
			hoop(UP*belly+Z*.114,.064,.006,GOLD,FACE,16)
			for j in 4:
				var d := Basis(Z,j*PI*.5).x
				rod(UP*belly+Z*.12,UP*belly+Z*.12+d*.055,.012,GILT,5,.001)

func _pot(id: String, c: Color, band: Color, trim: Color) -> void:
	var foot := -.2005
	var sides := 24
	var base := .128
	var waist := .163
	gloss = .19
	match id:
		"starship","deep_sea":
			base = .181
			waist = .158
			gloss = .78
		"sun_temple","crystal_cave":
			sides = 10 if id=="sun_temple" else 7
			waist = .202
		"tree_house","snow_cabin":
			base = .174
			sides = 16
			waist = .18
			gloss = .05
		"desert_tent":
			waist = .212
			gloss = .65
		"city_loft":
			sides = 12
			base = .088
			waist = .195
		"tea_house": waist = .196
	if id=="captains_cabin":
		for i in 5:
			box(UP*(foot+.039+i*.079),Vector3(.36,.076,.36),c.darkened(.08*(i%2)))
		for x: float in [-1.,1.]:
			for z: float in [-1.,1.]:
				box(Vector3(x*.17,0,z*.17),Vector3(.039,.399,.039),band)
		box(UP*.042+Z*.185,Vector3(.093,.117,.013),GOLD)
		rod(UP*.043+Z*.19,UP*.043+Z*.197,.016,DARK)
	else:
		var glass := id in ["starship","deep_sea"]
		if glass: waist = .114
		# Open vertical windows and paired catchlights suggest glass without
		# a blended second pass. The shorter inner cylinder is the reservoir.
		turn(Vector3.ZERO,[[foot,0.,DARK],[foot,base,band],[foot+.026,base+.009,c],
			[-.143,base,c],[-.128,waist,c],[.006,waist,trim if glass else c],[.117,waist if glass else .176,c],
			[.133,.176,c],[.147,.19,band],[.174,.19,c],
			[.187,.181,trim],[.2005,.184,c],[.2005,.166,c],[.169,.154,DARK]],sides)
		if distant:
			if glass:
				for i in 4:
					var strut := Basis(UP,i*PI*.5).z*.184
					rod(strut-UP*.15,strut+UP*.153,.012,band,5)
		elif glass:
			for i in 8:
				var p := Basis(UP,i*PI*.25).z*.184
				rod(p-UP*.15,p+UP*.153,.012,band,6)
				var edge := p*1.067
				rod(edge-UP*.127,edge+UP*.12,.004,ICE if i%2 else trim,5)
			hoop(-UP*.153,.183,.014,band)
			hoop(UP*.117,.179,.006,ICE)
		elif id in ["snow_cabin","tree_house","sun_temple"]:
			for i in sides:
				var p := Basis(UP,TAU*i/sides).z*(waist-.003)
				rod(p*.94-UP*.143,p*.96+UP*(.114+.024*cos(i*2.1)),.013,band if i%3 else c.lightened(.12),6,.008)
			hoop(-UP*.138,base+.004,.009,band)
			if id!="sun_temple":
				for i in sides:
					var a := Basis(UP,TAU*i/sides)
					var b := Basis(UP,TAU*(i+.97)/sides)
					var shade := c.darkened(.11+.16*sin(i*4.))
					strip_wood(a,b,shade)
				hoop(UP*.109,.187,.007,band)
		elif id in ["scholar_studio","desert_tent","tea_house"]:
			hoop(UP*.122,.18,.004,band)
			hoop(-UP*.137,base+.005,.005,band)
			for j in 14:
				var f := Basis(UP,TAU*j/14)*Basis(Z,.785)
				box(f.z*waist,Vector3(.037,.037,.011),trim if j%2 else band,f)
	turn(SOIL,[[0.,.166,DARK],[0.,.128,Color("533021")],[0.,0.,Color("402527")]],sides)
	if distant:
		if id in ["tree_house","crystal_cave","scholar_studio","deep_sea","starship"]:
			for j in 6:
				var f := Basis(UP,j*2.4)
				var p := SOIL+f.z*.119
				var h := .04 if id=="tree_house" else .12+.035*sin(j)
				rod(p,p+f.z*.04+UP*h,.025,MOSS if id in ["tree_house","scholar_studio"] else ICE,5,.001)
		return
	# Leave the centre clear for the user's living plant.
	for j in (9 if high else 6):
		var f := Basis(UP,j*2.4)
		var p := SOIL+f.z*(.118+.015*sin(j))
		if id=="tree_house":
			oval(p,Vector3(.061,.027,.042),MOSS.darkened(.09*(j%4)),f,7)
		elif id=="crystal_cave":
			rod(p,p+f.z*.042+UP*(.094+.049*sin(j)),.032,ICE if j%2 else trim,5,.002)
		elif id in ["scholar_studio","deep_sea","starship"]:
			var end := p+UP*(.087+.051*sin(j))+f.z*.049
			rod(p,end,.004,JADE,5,.001)
			for k in (4 if id=="scholar_studio" else 2):
				var branch := p.lerp(end,.32+k*.19)
				var tip := branch+f.x*(.065 if k%2 else -.065)+UP*(.018 if id=="scholar_studio" else .077)
				var v := f.z*(.009 if id=="scholar_studio" else .021)
				quad(branch,branch.lerp(tip,.5)-v,tip,branch.lerp(tip,.5)+v,JADE,MOSS if id=="scholar_studio" else ICE)
		else: oval(p,Vector3(.022,.009,.015),c.darkened(.52),f,5)

func strip_wood(a: Basis, b: Basis, c: Color) -> void:
	var lo := -UP*.136
	var hi := UP*.131
	quad(a.z*.184+lo,b.z*.184+lo,b.z*.187+hi,a.z*.187+hi,c.darkened(.31),c)
	var mid := a.z.lerp(b.z,.34)
	quad(mid*.186+lo,mid*.186+lo+a.x*.006,mid*.189+hi+a.x*.013,mid*.189+hi+a.x*.01,c.darkened(.42),c.lightened(.14))
