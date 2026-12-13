extends "model.gd"
## Marine animals. The throat grooves, tubercles, eyes and flippers share
## the skin's bending coordinates so they cannot detach as the whale dives.

func build(id: String, glow) -> void:
	match id:
		"deep_sea": _whale()
		"captains_cabin": _dolphin(glow)
		"crystal_cave": _medusae(glow)

func _blade(rows: Array, side: float, tone: Color, belly: Color) -> void:
	# Each section is a span, height, trailing and leading edge.
	var old := PackedVector3Array()
	for row: Vector4 in rows:
		var h := (row.w-row.z)*.115
		var p := Vector3(lerpf(row.z,row.w,.62),row.y,row.x*side)
		var v := PackedVector3Array([Vector3(row.z,row.y,row.x*side),p+Y*h,
				Vector3(row.w,row.y,row.x*side),p-Y*h])
		if not old.is_empty():
			for i in 4:
				var j := (i+1)%4
				quad(old[i],v[i],v[j],old[j],lit(tone if i<2 else belly,.79+.19*(i%2)))
		old = v

func _whale() -> void:
	mark(1)
	var dorsal := Color("245477")
	var ivory := Color("abdbdf")
	var jaw := Color("10304f")
	var sections := [
		Vector4(-6.16,.13,.02,.015),Vector4(-5.55,.14,.16,.32),
		Vector4(-5.13,.14,.27,.21),Vector4(-4.43,.14,.43,.27),
		Vector4(-3.49,.11,.69,.41),Vector4(-2.7,.03,.88,.61),
		Vector4(-1.73,-.03,1.06,.86),Vector4(-.64,-.04,1.23,1.13),
		Vector4(.39,0.,1.28,1.27),Vector4(1.35,.02,1.25,1.33),
		Vector4(2.12,.026,1.19,1.28),Vector4(2.76,-.01,1.04,1.2),
		Vector4(3.39,-.065,.83,1.07),Vector4(4.,-.092,.65,.92),
		Vector4(4.51,-.1,.47,.73),Vector4(4.84,-.12,.31,.43),
		Vector4(5.02,-.10,.13,.21),Vector4(5.065,-.10,0.,0.)]
	loft(sections,dorsal,ivory,32 if high else 20)
	for side: float in [-1.,1.]:
		_blade([Vector4(.06,.125,-6.14,-5.02),Vector4(.48,.18,-6.41,-5.31),
			Vector4(1.,.21,-6.52,-5.61),Vector4(1.57,.29,-6.77,-6.09),
			Vector4(1.91,.41,-6.98,-6.59),Vector4(2.14,.47,-7.15,-7.13)],side,dorsal,ivory)
		_blade([Vector4(.78,-.31,.6,2.02),Vector4(1.53,-.64,.26,1.69),
			Vector4(2.23,-.98,-.43,.94),Vector4(2.79,-1.15,-.94,.12),
			Vector4(3.42,-1.15,-1.53,-.88),Vector4(3.79,-1.06,-2.07,-2.05)],side,Color("72baca"),ivory)
		tri(Vector3(-3.47,.76,side*.06),Vector3(-3.53,1.17,0.),Vector3(-2.45,.87,side*.06),dorsal)
		# Downturned mouth line following the actual sections.
		var last := O
		for i in range(10,17):
			var row: Vector4 = sections[i]
			var h := lerpf(-.31,.17,(i-10)/6.)
			var v := Vector3(row.x,row.y+row.z*h,(row.w*sqrt(1.-h*h)+.01)*side)
			if i>10:
				rod(last,v,.035,.027,jaw,4)
				if high:
					oval(v+Y*.065,Vector3(.052,.056,.049),Color("5390a9"),5,3)
			last = v
		var eye := Vector3(2.48,-.205,1.234*side)
		oval(eye,Vector3(.203,.112,.048),Color("184158"))
		oval(eye+Z*.036*side,Vector3(.082,.074,.041),Color("091f37"))
		oval(eye+Vector3(.028,.024,.076*side),Vector3.ONE*.021,ivory,5,3)
		# Pale scallops on leading edge of long pectoral fins.
		for i in 8:
			var a := i/8.
			var p := Vector3(1.67-1.54*a,-.64-.5*a,(1.55+1.24*a)*side)
			oval(p,Vector3(.106,.071,.091),ivory,5,3)
	for j in range(-7,8,1 if high else 2):
		var last := O
		var old_width := 0.
		var old_color := ivory
		for i in range(5,17):
			var row: Vector4 = sections[i]
			var a := Vector2.from_angle(.138*j*minf(1.,(i-4.)*.28))
			var v := Vector3(row.x,row.y-row.z*a.x,row.w*a.y)
			var width := .014*smoothstep(5.,8.,i)*(1.-.67*smoothstep(14.,16.,i))
			var tone := ivory.lerp(Color("497e91"),smoothstep(5.,9.,i))
			if i>5:
				var edge := Vector3(0.,-a.x,a.y)*.012
				strip(last+edge-Z*old_width,last+edge+Z*old_width,v+edge+Z*width,v+edge-Z*width,old_color,tone)
			last = v
			old_width = width
			old_color = tone
	if high:
		for i in 39:
			var row: Vector4 = sections[6+i%9]
			var a := Vector2.from_angle(i*2.399)
			var v := Vector3(row.x,row.y-row.z*a.x,row.w*a.y)
			oval(v,Vector3(.028+.022*(i%3),.028,.043),Color("7cb8c8"),4,3)

func _dolphin(glow) -> void:
	mark(2)
	var grey := Color("477b96")
	var cream := Color("d6ddd7")
	loft([Vector4(-1.54,-.06,0,0),Vector4(-1.32,.02,.085,.076),
		Vector4(-1.05,.11,.14,.11),Vector4(-.65,.2,.202,.18),
		Vector4(-.09,.24,.305,.28),Vector4(.38,.23,.318,.298),
		Vector4(.8,.175,.26,.28),Vector4(1.04,.165,.203,.21),
		Vector4(1.196,.099,.11,.11),Vector4(1.49,.05,.042,.068),
		Vector4(1.54,.05,0.,0.)],grey,cream,22 if high else 14)
	for side: float in [-1.,1.]:
		_blade([Vector4(.01,.04,-1.51,-1.1),Vector4(.21,.02,-1.58,-1.26),
			Vector4(.45,.01,-1.73,-1.71)],side,grey,cream)
		_blade([Vector4(.19,.04,.19,.55),Vector4(.39,-.06,.09,.34),
			Vector4(.6,-.17,-.21,-.18)],side,grey,cream)
		quad(Vector3(-.48,.388,.11*side),Vector3(-.4,.633,side*.023),
			Vector3(-.57,.885,0.), Vector3(.016,.517,.026*side),grey)
		oval(Vector3(.976,.134,.238*side),Vector3(.041,.033,.018),Color("1d3041"))
		rod(Vector3(1.,.083,side*.2),Vector3(1.49,.049,side*.068),.012,.008,Color("294254"))
	# Follow the jump in world space, with a separately phased crown on entry and exit.
	for side: float in [-1.,1.]:
		for i in (44 if high else 21):
			var angle := i*2.399
			glow.mark(3,side,angle,.5+.46*cos(i*1.48))
			glow.oval(O,Vector3(.035,.077,.035),Color("c6edf0ca"),4,2)
		glow.mark(4,side)
		glow.ring(O,X,Z,.935,Color("c2d9dee5"),28)

func _medusae(glow) -> void:
	for j in (5 if high else 3):
		var scale_v := 1. if j==0 else .43+.16*sin(j*3.7)
		var root := O if j==0 else Vector3((1.55+.33*j)*(-1. if j%2 else 1.),.84-j*.64,-.38*j)
		mark(5,j*1.3,root.y,scale_v)
		glow.mark(5,j*1.3,root.y,scale_v)
		var rim := Color("8af4fb") if j%2==0 else Color("e7a6fd")
		var skin := Color("3283ac") if j%2==0 else Color("74529f")
		var sides := 20 if j==0 else 12
		var n := 5 if j==0 else 3
		for i in sides:
			var arc := Vector2.from_angle(i*TAU/sides)
			var nxt := Vector2.from_angle((i+1)*TAU/sides)
			var v := X*arc.x+Z*arc.y
			var w := X*nxt.x+Z*nxt.y
			var a := root+v*.59*scale_v
			var b := root+w*.59*scale_v
			for step in range(1,n+1):
				var m := Vector2.from_angle(PI*.5*step/n)
				var c := root+(w*.59*m.x+Y*.48*m.y)*scale_v
				var d := root+(v*.59*m.x+Y*.48*m.y)*scale_v
				var color := skin.lerp(rim,(step*.7/n)+.21*(i%2))
				strip(a,b,c,d,rim if step==1 else lit(color,.78),color)
				a = d
				b = c
			var tip := root+v*.59*scale_v
			tri(tip,tip-(Y*.105+v*.052)*scale_v,root+w*.59*scale_v,rim)
			if i%2==0:
				var p := root+v*.47*scale_v
				for k in 8:
					var q := root+(v*(.47-.026*k)+X*.066*sin(i+k)-
						Y*(k+1)*(.144+.048*cos(i*4.)))*scale_v
					var e := X*scale_v*.016*(1.-.09*k)
					strip(p-e,p+e,q+e,q-e,rim,skin)
					p = q
		oval(root,Vector3(.48,.136,.48)*scale_v,skin)
		glow.disk(root+Y*.19*scale_v,X*1.15*scale_v,Y*.93*scale_v,
			Color(rim,.58),Color(rim,0.))
