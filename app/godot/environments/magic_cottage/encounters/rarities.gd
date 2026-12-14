extends "model.gd"
## One indexed surface per alternate visit. Marks 30+ drive local deformations
## in the same two shader pipelines already used by the main encounter.
const NIGHT := Color("173148")
const TEAL := Color("46b5b2")
const FROST := Color("bdebf5")
const GOLD := Color("ffb753")
const SUN := Color("fff1b6")
const CEDAR := Color("915033")
const BRONZE := Color("cd8651")
const ROSE := Color("ff97ad")
const PALE := Color("ebe3c5")

func populate(key: String) -> void:
	mark(30)
	match key:
		"manta":
			for i in (5 if high else 3):
				var p := Vector3(-i*1.84,.75*sin(2.1*i),-i*1.63)
				mark(31,p.z,i,p.x)
				loft([Vector4(-.86,.0,.03,.15),Vector4(-.14,.0,.19,.58),Vector4(.54,.0,.16,.49),Vector4(.87,.014,.05,.32)],TEAL,FROST,8,p)
				for side: float in [-1.,1.]:
					var last: Array[Vector3] = []
					for j in 9:
						var t := j/8.
						var z := (.21+1.84*t)*side
						var arc := .27*t*t
						var leading := .61-.37*t-.98*t*t
						var chord := (1.37+.43*sin(t*PI))*(1.-t)
						var edge: Array[Vector3] = [p+Vector3(leading,arc,z),
							p+Vector3(leading-.23*chord,arc+.118*(1.-t),z),
							p+Vector3(leading-chord,arc,z),
							p+Vector3(leading-.24*chord,arc-.072*(1.-t),z)]
						if j:
							for k in 4:
								var l := (k+1)%4
								var tone := Color("377898") if k<2 else Color("a2d8d9")
								strip(last[k],last[l],edge[l],edge[k],tone.darkened(.22*t),tone.darkened(.32*t))
						last = edge
					oval(p+Vector3(.55,.08,.45*side),Vector3(.074,.039,.057),NIGHT,5,3)
					rod(p+Vector3(.56,0,.32*side),p+Vector3(1.02,.09,.42*side),.093,.019,FROST)
				rod(p-X*.54,p-X*2.41,.049,.009,NIGHT)
		"boat":
			loft([Vector4(-2.24,.43,.05,.06),Vector4(-1.63,.21,.19,.43),Vector4(0,.17,.22,.56),
				Vector4(1.64,.21,.18,.45),Vector4(2.25,.49,.051,.047)],CEDAR,NIGHT,9)
			for i in 12:
				var a := Vector2.from_angle(i*PI/12.)
				var b := Vector2.from_angle((i+1)*PI/12.)
				var p := Vector3(0,.48+a.y*.72,a.x*.51)
				var q := Vector3(0,.48+b.y*.72,b.x*.51)
				quad(p-X*1.36,p+X*.65,q+X*.65,q-X*1.36,NIGHT.lightened(.018*i))
				for dx: float in [-1.32,-.67,0.,.61]:
					rod(p+X*dx,q+X*dx,.024,.024,BRONZE,4)
			rod(X*1.5,X*1.5+Y*1.49,.034,.023,CEDAR)
			rod(X*1.5+Y*1.46,X*1.94+Y*1.46,.027,.024,CEDAR)
			rod(X*1.89+Y*1.46,X*1.89+Y*1.22,.012,.012,BRONZE)
			oval(Vector3(1.89,1.09,0),Vector3(.14,.19,.14),GOLD)
			rod(Vector3(1.89,.98,0),Vector3(1.89,1.19,0),.15,.15,SUN,10)
			for i in 9:
				var p := Vector3(1.89,.035,.067*i)
				rod(p-X*.09,p+X*(.1+.06*sin(i)),.014,.009,GOLD,4)
		"rainbow":
			var bands := [Color("ac91ff"),FROST,Color("6af794"),SUN,GOLD,ROSE]
			for i in 6:
				var r := 4.6+i*.122
				ring(O,X*r,Y*r,1.-.12/r,Color(bands[i],.24),64 if high else 40)
		"aurora":
			for j in 2:
				for i in (56 if high else 31):
					var x := (i-26)*.51 if high else (i-15)*.91
					var dx := .51 if high else .91
					var a := Vector3(x,.76*sin(.64*x+1.9*j)+j*.88,-j)
					var b := Vector3(x+dx,.76*sin(.64*(x+dx)+1.9*j)+j*.88,-j)
					mark(32,j)
					strip(a,b,b+Y*1.83,a+Y*1.83,Color("61f3cc70"),Color("bd70fb00"))
					strip(a,b,b-Y*.48,a-Y*.48,Color("8affa340"),Color("99ffe400"))
		"cone":
			oval(Y*.084,Vector3(.066,.096,.066),CEDAR)
			for i in 21:
				var p := Vector3(.049*sin(i*2.4),.028+i*.006,.049*cos(i*2.4))
				oval(p,Vector3(.023,.036,.023),BRONZE.darkened(.09*(i%3)),5,3)
			rod(Y*.14,Y*.196,.014,.007,CEDAR)
		"flies","galaxy":
			var galaxy := key=="galaxy"
			var count := (360 if high else 164) if galaxy else (56 if high else 24)
			var rng := RandomNumberGenerator.new()
			rng.seed = 814
			for i in count:
				var a := i*2.39996
				var rad := .022+.021*absf(sin(i*4.92))
				var p := Vector3(sin(a)*2.14,cos(a*5.2)*.87,sin(2.*a)*.91)
				if galaxy:
					p = Vector3(rng.randf_range(-11.,11.),rng.randfn(0.,.56),rng.randf_range(-1.,1.))
					p.y += p.x*.24+.21*sin(.92*p.x)
					rad *= rng.randf_range(.38,1.25)
				mark(34 if galaxy else 33,a)
				disk(p,X*rad*2.4,Y*rad*2.4,Color(FROST if i%2 else PALE,.93) if galaxy else SUN,Color(TEAL,0.),5)
		"station":
			rod(-X*3.,X*3.,.41,.41,PALE,10)
			ring(O,X*1.45,Y*1.45,.81,FROST,28)
			for side: float in [-1.,1.]:
				for j in 2:
					var p := Vector3((1.86+1.27*j)*side,0,0)
					box(p,Vector3(1.17,4.74,.15),Color("37619c"))
					for i in 11:
						box(p+Vector3(0,(i-5)*.451,.085),Vector3(1.18,.035,.02),GOLD)
			mark(35)
			rod(-X*1.21,X*1.01,.55,.33,FROST,10)
			rod(X*.97,X*1.34,.34,.12,NIGHT)
			for side: float in [-1.,1.]:
				tri(-X*1.13,Y*side*1.17-X*1.3,X*.62,PALE)
			box(-X*1.24,Vector3(.09,.58,.7),TEAL)
		"sunrise":
			disk(O,X*2.76,Y*2.76,Color("ffc775c0"),Color("ff814500"),42)
			disk(O,X*.84,Y*.84,SUN,Color("ffbe4d96"),36)
			disk(-Y*.2,X*5.,Y*.14,Color("ffe2ae9a"),Color("ffdf6000"))
			ring(-Y*10.,X*10.,Y*10.,.987,Color("96ceff94"),64)
		"fireworks":
			for j in 5:
				var p := Vector3(4.1*sin(j*2.5),1.73*cos(j*1.8),-j)
				for i in (56 if high else 28):
					var a := i*2.4
					var v := Vector3(cos(a),sin(a),0)*(.7+.23*sin(i*7.))+.28*Z*cos(i*4.)
					var side := Vector3(-v.y,v.x,0)*.026
					var c: Color = [GOLD,ROSE,FROST][j%3]
					var k := points.size()
					mark(36,j*.166+.07,1.,a)
					_point(p+side,c)
					_point(p-side,c)
					mark(36,j*.166+.07,0.,a)
					_point(p-side,Color(c,0.))
					_point(p+side,Color(c,0.))
					_face(k,k+1,k+2)
					_face(k,k+2,k+3)
		"caravan":
			for i in (5 if high else 3):
				var p := O
				var offset := i*.189
				var fur := Color("4d2d3e")
				mark(43,offset)
				oval(p+Y*1.09,Vector3(.79,.37,.34),fur)
				oval(p+Y*1.39,Vector3(.36,.37,.27),fur)
				rod(p+X*.55+Y*1.1,p+X*.87+Y*1.88,.21,.109,fur)
				oval(p+X*1.02+Y*1.87,Vector3(.25,.123,.121),fur)
				rod(X*.78+Y*1.88,X*.72+Y*2.14,.065,.012,fur,5)
				rod(-X*.68+Y*1.19,-X*.93+Y*.63,.053,.019,fur,5)
				box(p+Y*1.33+Z*.34,Vector3(.62,.52,.09),Color("893e47"))
				box(p+Y*1.16+Z*.39,Vector3(.62,.057,.02),BRONZE)
				for j in 4:
					var leg := p+Vector3(.47 if j<2 else -.47,0.,.165 if j%2 else -.165)
					mark(43,offset,i+PI*float(j%2)+.53*floorf(j*.5),1.)
					rod(leg+Y*.91,leg,.078,.036,fur,5)
		"sail":
			loft([Vector4(-2.43,.51,.05,.12),Vector4(-1.42,.23,.37,.64),Vector4(.92,.24,.37,.52),Vector4(2.48,.57,.04,.09)],CEDAR,NIGHT,8)
			for j in 2:
				var a := Vector3(-.82+1.46*j,.45,0)
				var h := 3.69-j*.92
				rod(a,a+Y*h,.051,.028,CEDAR)
				for i in 8:
					var u := i*.125
					var v := u+.125
					var b := a+Y*h*u
					var d := a+Y*h*v
					strip(b,d,d+(X*1.33+Z*.24*sin(PI*v))*(1.-v),b+(X*1.33+Z*.24*sin(PI*u))*(1.-u),PALE,SUN)
				tri(a+Y*h,a+Y*(h-.29),a+Y*(h-.1)-X*.76,ROSE)
		"spout":
			oval(O,Vector3(2.62,.59,.72),NIGHT,14)
			tri(X*.76,Y*1.03-X*.46,-X*1.23,NIGHT)
			for j in (124 if high else 48):
				mark(39,j*2.4,j*.079)
				tri(O,X*.087,Y*.16,FROST)
		"petal":
			for i in 5:
				var a := Basis(Y,i*TAU/5.)
				oval(a.z*.005,Vector3(.004,.0009,.008),ROSE.lightened(.08*i),6,3,a)
			oval(O,Vector3(.003,.002,.003),GOLD,5,3)
		"robin":
			oval(Y*.196,Vector3(.18,.17,.126),CEDAR)
			oval(Vector3(.087,.181,.036),Vector3(.117,.137,.115),Color("ed803a"))
			oval(X*.093+Y*.353,Vector3(.129,.12,.119),NIGHT)
			rod(X*.193+Y*.363,X*.318+Y*.337,.043,.003,GOLD)
			for side: float in [-1.,1.]:
				oval(Vector3(.149,.374,side*.101),Vector3.ONE*.021,SUN)
				rod(Z*side*.058+Y*.097,Z*side*.06,.014,.009,BRONZE)
				mark(40,side)
				oval(Z*side*.123+Y*.23,Vector3(.16,.073,.051),Color("577782"))
				mark(30)
			rod(-X*.105+Y*.18,-X*.392+Y*.225,.069,.029,NIGHT)
		"shafts":
			for i in 6:
				var p := Vector3(-.83+i*.35,0,-1.62+.38*sin(i))
				var q := p+Vector3(-2.,6.,-2.)
				strip(p-X*.44,p+X*.44,q+X*.14,q-X*.14,Color("ffca6b00"),Color("ffe18529"))
				disk(p+Y*.04,X*1.64,Z*2.35,Color("ffcf6316"),Color("ffbb5500"),16)
		"halo":
			for j in 3:
				var r := 1.24+j*.25
				ring(O,X*r,Y*r,.976,GOLD,52)
			for i in 36:
				var f := Basis(Z,TAU*i/36.)
				tri(f.x*1.81-f.y*.083,f.x*1.81+f.y*.083,f.x*(2.11+.39*(i%3)),SUN)
			disk(O,X*1.29,Y*1.29,Color("ff963c14"),Color("ffd55290"),32)
		"resonance":
			for j in 4:
				mark(41,float(j)*.25)
				ring(O,X*1.12,Y*1.12,.959,Color("a3edff94"),36)
				ring(O,X*1.15,Y*1.15,.84,Color("d891ff45"),36)
		"moths":
			for i in (23 if high else 10):
				var p := Vector3(2.21*sin(i*1.4),.86*cos(i*2.4),sin(i))
				mark(42,p.x,i)
				for side: float in [-1.,1.]:
					var d := X*side
					quad(p,p+d*.28+Y*.19,p+d*.176-Y*.07,p-Y*.09,Color("92effbdf") if i%2 else Color("e6b1f7ce"))
