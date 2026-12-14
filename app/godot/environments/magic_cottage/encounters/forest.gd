extends "model.gd"

func build(id: String,_glow) -> void:
	if id == "snow_cabin": _stag()
	else: _squirrel()

func _stag(juvenile := false) -> void:
	var fur := Color("ad6a49")
	var chest := Color("784236")
	var cream := Color("f2d7ab")
	var black := Color("352327")
	var horn := Color("ebc191")
	mark(6)
	loft([Vector4(-.78,1.,0,0),Vector4(-.69,1.02,.23,.21),
		Vector4(-.5,.987,.332,.266),Vector4(-.18,.964,.32,.276),
		Vector4(.3,.955,.362,.274),Vector4(.564,.975,.303,.221),
		Vector4(.67,1.093,.18,.16),Vector4(.698,1.093,0.,0.)],fur,cream,18 if high else 10)
	oval(Vector3(-.717,1.11,0.),Vector3(.149,.106,.092),cream,8,4,Basis(Z,-.97))
	for side: float in [-1.,1.]:
		for front: float in [-1.,1.]:
			var hip := Vector3(.444*front+.081*side,.89,side*.16)
			var knee := hip+Vector3(-.089*front,-.351,.019*side)
			var heel := knee+Vector3(.078*front,-.431-side*.059,0.)
			mark(7,side*front,hip.x)
			oval(hip,Vector3(.173,.272,.108),fur)
			rod(hip,knee,.119,.057,lit(fur,.89))
			oval(knee,Vector3(.071,.074,.056),chest,6,3)
			rod(knee,heel,.049,.034,chest)
			rod(heel,heel+Vector3(.054,-.108,0.),.038,.064,black)
		if high:
			mark(6)
			for j in 11:
				var y := 1.082+.085*(j%2)+.021*cos(j*.92)
				var z := sqrt(1.-((y-.967)/.331)*((y-.967)/.331))*.27
				var p := Vector3(-.479+j*.078+.011*sin(j*1.62),y,side*z)
				oval(p,Vector3(.026+.006*sin(j*1.35),.017,.015),cream,5,3)
	mark(8)
	rod(Vector3(.45,1.062,0.),Vector3(.755,1.686,0.),.235,.115,chest,12)
	rod(Vector3(.61,1.07,0.),Vector3(.81,1.636,0.),.098,.079,cream)
	oval(Vector3(.787,1.693,0.),Vector3(.214,.167,.137),fur,12,6)
	rod(Vector3(.853,1.645,0.),Vector3(1.105,1.527,0.),.136,.084,fur,10)
	oval(Vector3(1.105,1.527,0.),Vector3(.068,.057,.081),black)
	for side: float in [-1.,1.]:
		var eye := Vector3(.883,1.708,.12*side)
		oval(eye,Vector3(.038,.037,.019),black)
		oval(eye+Vector3(.007,.012,.017*side),Vector3.ONE*.008,cream,4,3)
		var ear := Vector3(.644,1.79,.194*side)
		oval(ear,Vector3(.051,.078,.164),fur,8,4,Basis(X,-side*.52))
		oval(ear+X*.032,Vector3(.025,.054,.135),cream,6,4,Basis(X,-side*.52))
		if juvenile: continue
		var a := Vector3(.747,1.794,side*.081)
		for i in 5:
			var b := a+Vector3(.035-.116*sin(i*.78),.157-.06*sin(i*.92),(.065+.025*sin(i))*side)
			rod(a,b,.034-i*.006,.028-i*.006,horn)
			if i in [0,2,3]:
				var c := b+Vector3(.075,.086,-side*.017)
				rod(b,c,.019,.012,horn)
				rod(c,c+Vector3(.051,.091,side*.024),.014,.002,cream)
			a = b

func _squirrel() -> void:
	var fur := Color("c15a27")
	var flax := Color("fff0bf")
	var dark := Color("652e1c")
	var black := Color("1e1418")
	mark(9)
	oval(Vector3(-.021,.221,0.),Vector3(.117,.179,.093),fur,12,8,Basis(Z,-.33))
	oval(Vector3(.049,.23,0.),Vector3(.065,.14,.082),flax,9,5,Basis(Z,-.29))
	for side: float in [-1.,1.]:
		oval(Vector3(-.068,.132,.066*side),Vector3(.102,.118,.061),fur)
		oval(Vector3(.012,.026,.077*side),Vector3(.117,.028,.038),dark)
	_tail(fur)
	mark(11)
	oval(Vector3(.075,.38,0.),Vector3(.126,.112,.104),fur,14,7)
	oval(Vector3(.158,.338,0.),Vector3(.075,.048,.079),flax)
	oval(Vector3(.224,.357,0.),Vector3(.019,.014,.018),black)
	for side: float in [-1.,1.]:
		var eye := Vector3(.154,.407,.076*side)
		oval(eye,Vector3.ONE*.029,black)
		oval(eye+Vector3(.014,.009,.022*side),Vector3.ONE*.008,flax,4,3)
		var ear := Vector3(.028,.443,.063*side)
		rod(ear,ear+Vector3(-.024,.142,.023*side),.049,.003,dark)
		oval(ear+Vector3(.013,.042,.012*side),Vector3(.015,.041,.02),Color("e19b64"))
		rod(Vector3(.057,.277,.068*side),Vector3(.191,.25,.045*side),.028,.022,fur)
		oval(Vector3(.191,.25,.045*side),Vector3(.033,.029,.017),dark)
	oval(Vector3(.198,.267,0.),Vector3(.044,.059,.044),Color("e89735"))
	oval(Vector3(.198,.297,0.),Vector3(.049,.029,.049),dark)

# Outer and inner silhouette (x,y) at successive elliptical sections.
# Keep the root inside the haunch and curl the broad plume back over the ears.
const PLUME := [
	Vector4(-.139,.098, -.129,.174), Vector4(-.215,.076, -.192,.184),
	Vector4(-.308,.081, -.239,.208), Vector4(-.402,.119, -.261,.243),
	Vector4(-.476,.189, -.259,.286), Vector4(-.522,.279, -.235,.336),
	Vector4(-.538,.375, -.204,.394), Vector4(-.528,.468, -.187,.456),
	Vector4(-.494,.557, -.186,.513), Vector4(-.436,.634, -.178,.559),
	Vector4(-.360,.686, -.159,.586), Vector4(-.276,.716, -.138,.600),
	Vector4(-.201,.722, -.109,.605), Vector4(-.140,.715, -.080,.608),
	Vector4(-.094,.701, -.059,.617), Vector4(-.063,.681, -.048,.636),
]

func _tail(fur: Color) -> void:
	var sides := 28 if high else 12
	var root := points.size()
	mark(10)
	_point(Vector3(-.089,.142,0.),fur)
	var tip := Color("ffd9a0")
	for j in PLUME.size():
		var section: Vector4 = PLUME[j]
		var outside := Vector3(section.x,section.y,0.)
		var inside := Vector3(section.z,section.w,0.)
		var center := (outside+inside)*.5
		var radius := outside-center
		var t := float(j+1)/(PLUME.size()+1)
		mark(10,t)
		for i in sides:
			var v := Vector2.from_angle(TAU*i/sides)
			var p := center+radius*v.x+Z*(radius.length()*.78*v.y)
			# Fur follows the bend. Lighter guard hairs stay on the surface.
			var strand := .5+.5*sin(13.*v.x-4.*t+1.5*sin(6.*v.x+3.*t))
			var color := fur.darkened(.08).lerp(Color("eb8e45"),.31*t+.32*strand)
			color = color.lerp(tip,.77*smoothstep(.66,1.,t+.079*strand)+.17*smoothstep(.68,1.,v.x))
			_point(p,lit(color,.73+.22*absf(v.y)+.15*v.x+.13*t))
			var a := root+1+j*sides+i
			var b := root+1+j*sides+(i+1)%sides
			if j==0:
				_face(root,b,a)
			else:
				_face(a-sides,b-sides,a)
				_face(a,b-sides,b)
	mark(10,1.)
	var end := points.size()
	_point(Vector3(-.043,.656,0.),tip)
	for i in sides:
		_face(end-sides+i,end-sides+(i+1)%sides,end)
