extends "model.gd"

func build(id: String,glow) -> void:
	match id:
		"city_loft": _rescue(glow)
		"starship": _liner(glow)
		"scholar_studio": _bird(O,1.07,0.,true)
		"sun_temple":
			for i in (11 if high else 7):
				var row := ceili(i*.5)
				var side := 1. if i%2 else -1.
				_bird(Vector3(-1.56*row,.38*sin(i*1.42),row*1.26*side),
					.79+.09*cos(i),i*1.67,false)

func _bird(o: Vector3, size: float, phase: float, egret: bool) -> void:
	var bone := Color("f8fbf0") if egret else Color("423446")
	var tip := Color("aec1c0") if egret else Color("1e2330")
	var amber := Color("eda446")
	var dark := Color("263443")
	mark(12,phase,o.z,size)
	loft([Vector4(-.47,.021,0.,0.),Vector4(-.32,.018,.077,.108),
		Vector4(-.13,0.,.13,.13),Vector4(.09,-.01,.134,.12),Vector4(.23,.01,.101,.104),
		Vector4(.275,.04,0.,0.)],bone,tip,10 if egret else 6,o,size)
	var head := o+Vector3(.427,.248,0.)*size
	var prev := o+Vector3(.104,.016,0.)*size
	for p: Vector3 in [Vector3(.326,.027,0.),Vector3(.258,.181,0.),Vector3(.314,.255,0.),Vector3(.427,.248,0.)]:
		var q := o+p*size
		rod(prev,q,.052*size,.044*size,bone,8 if egret else 4)
		if egret: oval(q,Vector3.ONE*.054*size,bone,7,4)
		prev = q
	oval(head,Vector3(.102,.072,.067)*size,bone,10 if egret else 5,5 if egret else 3)
	rod(head+X*.072*size,head+Vector3(.336,-.058,0.)*size,.034*size,.002,amber,5)
	for side: float in [-1.,1.]:
		if egret:
			oval(head+Vector3(.043,.006,side*.058)*size,Vector3.ONE*.017,dark,6,4)
			tri(head,head+Y*.033,head-X*.3+Z*.042*side,bone)
		rod(o+Z*.043*side*size,o+Vector3(-.72,-.062,.04*side)*size,.016*size,.009,dark,4)
		var n := (15 if high else 9) if egret else 8
		for i in n:
			var a := float(i)/n
			var b := float(i+1)/n
			var lead := o+Vector3(.16-.153*a*a,.14*sin(a*PI),side*.91*a)*size
			var next := o+Vector3(.16-.153*b*b,.14*sin(b*PI),side*.91*b)*size
			var root := lead-X*.18*size
			var end := next-X*.18*size
			var feather := root+Vector3(-.35+.22*a,-.074,.21*side*a)*size
			var width := Z*side*size*.69/n
			strip(lead,next,end,root,bone,bone.lerp(tip,.34))
			strip(root+X*.04,end+X*.04,feather+width*1.63,feather-width*.14,
				bone.lerp(tip,.14*(i%2)),tip)
			tri(feather+width*1.63,feather-width*.14,feather-X*.061+width,tip)

func _canopy(row: Vector4, arc: int, side: float) -> Vector3:
	var v := Vector2.from_angle(arc*PI/8.)
	return Vector3(row.x,row.y+(row.z+.014)*v.y,side*(row.w+.014)*v.x)

func _window(left: Vector4,right: Vector4,side: float,frame: Color,limit: int) -> void:
	# Re-use the loft's curved sections, keeping the glazing above the paint
	# all the way around the nose, including from the second eye.
	for j in range(-1,limit):
		var a := _canopy(left,j,side)
		var b := _canopy(right,j,side)
		var c := _canopy(right,j+1,side)
		var d := _canopy(left,j+1,side)
		var dark := Color("203854")
		var sky := Color("92b6c9")
		strip(a,b,c,d,dark.lerp(sky,(j+1.)/5.),dark.lerp(sky,(j+2.)/5.))
		rod(a,d,.019,.019,frame,4)
		if j==-1: rod(a,b,.015,.015,frame,4)
		if j==limit-1: rod(d,c,.016,.016,frame,4)

func _rescue(glow) -> void:
	var vermilion := Color("e55b35")
	var cream := Color("f6dda8")
	var steel := Color("455266")
	var gunmetal := Color("182337")
	var profile := [Vector4(-2.,.215,0.,0.),Vector4(-1.4,.142,.39,.44),
		Vector4(-.8,.0,.65,.575),Vector4(.66,0.,.74,.632),
		Vector4(1.36,-.054,.575,.563),Vector4(1.88,-.175,.365,.401),
		Vector4(2.06,-.2,0.,0.)]
	loft(profile,vermilion,cream,16)
	rod(Vector3(-1.46,.16,0.),Vector3(-5.38,.488,0.),.292,.094,vermilion,10)
	box(Vector3(-5.164,.769,0.),Vector3(.33,1.64,.094),vermilion,Basis(Z,.39))
	box(Vector3(-4.49,.38,0.),Vector3(.33,.064,1.63),cream)
	rod(Y*.58,Y*1.122,.105,.066,steel)
	oval(Y*1.093,Vector3(.187,.091,.187),gunmetal)
	for side: float in [-1.,1.]:
		oval(Vector3(-.45,.589,side*.292),Vector3(.765,.28,.245),cream)
		rod(Vector3(-.846,.693,side*.312),Vector3(-1.423,.777,side*.359),.142,.119,steel)
		var mid: Vector4 = profile[2].lerp(profile[3],.49)
		_window(profile[2],mid,side,cream,2)
		_window(mid,profile[3],side,cream,2)
		_window(profile[3],profile[4],side,cream,2)
		_window(profile[4],profile[5],side,cream,4)
		for j in range(-1,4):
			rod(_canopy(profile[5],j,side),_canopy(profile[5],j+1,side),.019,.019,cream,4)
		for x:float in [-.68,.05]:
			rod(Vector3(x,-.307,.554*side),Vector3(x+.158,-.307,.581*side),.016,.016,steel,4)
		# Slanted white livery stripes down the tail boom.
		for j in 3:
			var u := .54+j*.061
			var r := lerpf(.292,.094,u)
			var v := Vector3(-1.46,.16,0.).lerp(Vector3(-5.38,.488,0.),u)
			rod(v,v+Vector3(-.086,.007,0.),r+.022,r+.019,cream,10)
		var foot := Vector3(0.,-1.064,.758*side)
		for x: float in [-.83,.87]:
			rod(Vector3(x,-.418,.356*side),foot+X*x,.048,.042,steel)
		rod(foot-X*1.31,foot+X*1.496,.053,.05,steel)
		rod(foot+X*1.49,foot+Vector3(1.756,.172,0.),.051,.042,steel)
		var beacon := Vector3(-4.49,.415,side*.8)
		oval(beacon,Vector3.ONE*.049,cream,6,3)
		glow.mark(15,side)
		glow.disk(beacon,X*.354,Y*.354,Color("ff5e2e") if side>0 else Color("49eef5"),Color("00000000"))
	# Mast-centred blades, tip paint, rotating tail disc.
	mark(13)
	for i in 4:
		var frame := Basis(Y,PI*.5*i)
		box(Y*1.116+frame.x*2.,Vector3(3.76,.029,.15),gunmetal,frame)
		box(Y*1.116+frame.x*3.95,Vector3(.143,.031,.15),cream,frame)
	mark(14)
	var axis := Vector3(-5.217,1.016,.127)
	for i in 3:
		var frame := Basis(Z,TAU*i/3.)
		box(axis+frame.x*.38,Vector3(.714,.089,.021),gunmetal,frame)
	mark()
	oval(axis,Vector3.ONE*.094,cream)
	var lamp := Vector3(1.33,-.607,0.)
	oval(lamp,Vector3.ONE*.17,steel)
	oval(lamp-Y*.102,Vector3.ONE*.121,cream)
	glow.mark(16)
	glow.disk(Y*1.109,X*4.,Z*4.,Color("8298ac22"),Color("b1bec325"),40)
	glow.disk(axis,X*.726,Y*.726,Color("ccd9f235"),Color("dccbc72a"),28)
	glow.mark(17)
	glow.disk(lamp-Y*.15,X*.654,Y*.654,Color("ffefd9fa"),Color("ffd29700"))
	var beam := lamp-Y*8.6
	for i in 16:
		var a := Vector2.from_angle(i*PI/8.)
		var b := Vector2.from_angle((i+1)*PI/8.)
		var v := X*a.x+Z*a.y
		var w := X*b.x+Z*b.y
		glow.strip(lamp+v*.094,lamp+w*.094,beam+w*1.72,beam+v*1.72,
			Color("ffdfab4c"),Color("f5cc8000"))

func _liner(glow) -> void:
	var hull := Color("738491")
	var ivory := Color("dcc6aa")
	var slate := Color("26344b")
	var lamp := Color("aef8ff")
	var amber := Color("ffbd57")
	loft([Vector4(-10.,0.,.82,1.12),Vector4(-8.3,.1,1.28,1.73),
		Vector4(-5.3,.16,1.475,2.),Vector4(2.,.14,1.43,1.84),
		Vector4(6.,.06,.86,1.06),Vector4(9.,.07,.41,.52),
		Vector4(10.,.1,0.,0.)],hull,slate,16 if high else 10)
	box(Vector3(-2.,1.4,0.),Vector3(7.,.72,1.41),slate)
	box(Vector3(-3.,1.98,0.),Vector3(3.82,.55,1.25),ivory)
	box(Vector3(-3.8,2.44,0.),Vector3(1.41,.41,1.34),hull)
	for i in 3:
		rod(Vector3(-4.27+i*.55,2.,0.),Vector3(-4.59+i*.55,3.64-i*.31,0.),.079,.021,ivory)
	for side: float in [-1.,1.]:
		var v := Z*side
		box(v*1.55-X*1.91,Vector3(10.5,.83,.88),slate)
		box(v*1.09+X*4.51,Vector3(6.53,.49,.57),hull,Basis(Y,side*.17))
		var count := 13 if high else 6
		for i in count:
			var p := v*1.84-X*(6.84-i*9.35/(count-1.))
			var s := 10./count
			box(p+Y*.64,Vector3(.87*s,.43,.47),ivory if i%4 else hull,Basis(X,-side*.29))
			box(p-Y*.6,Vector3(.81*s,.51,.42),hull,Basis(X,side*.32))
			if high:
				for j in 2:
					box(p+v*.166+Y*.147-X*s*.201+X*j*s*.322,Vector3(.199*s,.063,.036),lamp)
			else:
				var pane := p+v*.181+Y*.147
				strip(pane-X*.51,pane+X*.51,pane+X*.51-Y*.08,pane-X*.51-Y*.08,lamp,lamp)
			if i%3==0:
				box(p+v*.166-Y*.138,Vector3(.312,.082,.051),amber)
		for i in 3:
			var x := -7.+i*3.7
			box(Vector3(x,.583,side*2.33),Vector3(1.222,.62,3.35),hull,Basis(Y,-.41*side)*Basis(X,-side*.28))
		var root := Vector3(-4.,.98,side*3.61)
		rod(root-X*5.4,root+X*4.7,.636,.441,hull,10)
		# Inset navigation channels and access panels in the outboard sponsons.
		var rail := root+v*.531-X*.23
		var rail_frame := Basis(Y,.019*side)
		box(rail,Vector3(9.86,.302,.053),slate,rail_frame)
		box(rail+v*.034,Vector3(9.832,.069,.022),lamp,rail_frame)
		for i in (10 if high else 5):
			var p := rail+X*(-4.65+i*(.996 if high else 2.))
			box(p-v*(p.x+4.)*.019,Vector3(.105,.53,.113),ivory)
		box(Vector3(-2.99,2.016,side*.626),Vector3(3.76,.15,.042),slate)
		if high:
			for i in 7:
				box(Vector3(-4.45+.48*i,2.015,side*.653),Vector3(.25,.085,.028),lamp)
		else:
			box(Vector3(-3.01,2.015,side*.653),Vector3(3.19,.084,.028),lamp)
		var bridge := Vector3(5.302,.044,side*1.254)
		box(bridge,Vector3(5.14,.254,.192),slate,Basis(Y,.181*side))
		box(bridge+v*.108,Vector3(5.129,.053,.044),amber,Basis(Y,.181*side))
		for i in 6:
			var p := Vector3(-6.78+i*1.41,-1.126,side*.839)
			box(p,Vector3(1.284,.316,.64),slate)
			box(p+v*.32,Vector3(.845,.047,.054),lamp if i%2 else amber)
		# Raised bow armour.
		for i in 4:
			var x := 4.36+i*.843
			var z := 1.111-.149*i
			var base_y := .937-.127*i
			box(Vector3(x,base_y*.672,side*z),Vector3(.704,.246,.312),
				ivory if i%2 else hull,Basis(Y,.179*side)*Basis(X,-.51*side))
			box(Vector3(x,-base_y*.54,side*z),Vector3(.712,.124,.253),
				slate,Basis(Y,.179*side)*Basis(X,.51*side))
		# Swept dorsal vanes braced into the stern.
		var base := Vector3(-7.61,.967,side*1.22)
		var high_tip := base+Vector3(-1.582,1.88,side*1.46)
		strip(base,base+X*2.67,high_tip+X*.562,high_tip,hull,slate)
		rod(base,high_tip,.102,.063,ivory)
		rod(high_tip,high_tip+X*.574,.069,.046,lamp)
		rod(root+X*4.7,root+X*5.71,.448,.041,slate,10)
		for i in range(0,7,1 if high else 3):
			var p := root+X*(-5.4+i*.66)
			rod(p,p+X*.15,.714-i*.018,.714-i*.018,slate,10 if high else 7)
		for i in 2:
			var engine := root-X*5.84 if i==0 else Vector3(-10.41,.05,side*.61)
			rod(engine,engine+X*.58,.446,.737,slate,10)
			ring(engine-X*.012,Y*.463,Z*.463,.69,lamp)
			glow.mark(18,side+i)
			glow.disk(engine-X*.04,Y*.913,Z*.913,Color("d8ffff"),Color("1fc9ff00"))
			for radial in [Y,Z]:
				glow.strip(engine-radial*.39,engine+radial*.39,engine-X*4.+radial*.18,
					engine-X*4.-radial*.18,Color("62c5ffe6"),Color("2785ff00"))
