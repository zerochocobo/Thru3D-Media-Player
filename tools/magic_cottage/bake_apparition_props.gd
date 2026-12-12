extends SceneTree
## Low-cost actors for the room and both lancets. One surface per figure. UV.x is luminosity,
## UV.y is wing mobility, UV2 coordinates pick up the painted silk or enamel in the shader.
const Artist := preload("res://environments/magic_cottage/botanical_mesh.gd")
const HONEY := Color("#ffb34d")
const BRASS := Color("#ba7333")
const NIGHT := Color("#442339")
const IVORY := Color("#fff6cb")
const SHINE := Color("#ffd079")
const COPPER := Color("#73332d")
const JADE := Color("#34d7cb")
var art:=Artist.new()

func ellipsoid(p: Vector3,scale_xyz: Vector3,tint: Color,axes:=Basis.IDENTITY,n:=10) -> void:
	var rows: Array=[]
	var dyes: Array=[]
	for k in n/2+2:
		var lat:=PI*(float(k)/(n/2+1)-.5)
		var row:=PackedVector3Array()
		var colors:=PackedColorArray()
		for j in n+1:
			var angle:=TAU*j/n
			row.append(p+axes*(scale_xyz*Vector3(maxf(.005,cos(lat))*cos(angle),sin(lat),maxf(.005,cos(lat))*sin(angle))))
			colors.append(tint.darkened(.18*(1.-sin(lat))))
		rows.append(row)
		dyes.append(colors)
	art.row_mesh(rows,dyes,true)

func wire(pts: Array,r: float,color: Color,tip: float = -1.,sides:=5) -> void:
	var radii: Array=[]
	var inks: Array=[]
	for i in pts.size():
		radii.append(lerpf(r,tip if tip>0 else r,float(i)/(pts.size()-1)))
		inks.append(color)
	art.tube(pts,radii,inks,sides)

func silk(side: float,upper: bool) -> void:
	var rows: Array=[]
	var dyes: Array=[]
	for i in 15:
		var t:=i/14.
		var span:=(.185 if upper else .128)*t
		var chord:=(.065 if upper else .058)*pow(maxf(.005,sin(PI*t)),.57)
		var z:=(-.098*t+.031*sin(PI*t)) if upper else .034+.090*t
		var row:=PackedVector3Array()
		var colors:=PackedColorArray()
		for k in 9:
			var u:=k/8.
			var fringe:=.009*sin(t*PI*9.)*t*pow(u,3.)
			row.append(Vector3(side*(.009+span),.025*t+.024*sin(PI*t)*sin(PI*u)+(.008 if upper else 0.),z+(2.*u-1.)*chord+fringe))
			colors.append(HONEY.lerp(IVORY,u*.48+.27*t) if upper else Color("#ec6c30").lerp(HONEY,t))
		rows.append(row)
		dyes.append(colors)
	art.hover=1. if upper else .86
	art.glow=.55
	art.row_mesh(rows,dyes,false,true)
	art.hover=0.; art.glow=0.

func moth() -> void:
	ellipsoid(Vector3.ZERO,Vector3(.016,.019,.076),COPPER)
	ellipsoid(Vector3(0,.01,-.042),Vector3(.022,.021,.038),SHINE)
	ellipsoid(Vector3(0,.01,-.075),Vector3(.017,.015,.015),BRASS)
	for i in 4:
		ellipsoid(Vector3(0,0,i*.013+.012),Vector3(.016-i*.001,.019-i*.001,.004),SHINE,Basis.IDENTITY,6)
	for side: float in [-1.,1.]:
		silk(side,true)
		silk(side,false)
		ellipsoid(Vector3(side*.013,.015,-.081),Vector3.ONE*.007,NIGHT,Basis.IDENTITY,6)
		wire([Vector3(0,.014,-.079),Vector3(.026*side,.045,-.097),Vector3(.039*side,.052,-.127)],.002,SHINE,.001)

func lantern() -> void:
	# Repoussé brass caps with matching scallops, above six individual glazed panels.
	var profile: Array=[Vector3(.164,.119,0),Vector3(.168,.131,.008),Vector3(.177,.145,.010),
		Vector3(.167,.154,.010),Vector3(.122,.175,.014),Vector3(.102,.202,.007),
		Vector3(.079,.219,.003),Vector3(.048,.223,0),Vector3(.035,.235,0),
		Vector3(.045,.242,0),Vector3(.034,.251,0),Vector3(.002,.254,0)]
	var dyes: Array=[COPPER,BRASS,SHINE,BRASS,Color("#235962"),Color("#174157"),BRASS,SHINE,COPPER,SHINE,BRASS,NIGHT]
	art.vessel(Vector3.ZERO,profile,dyes,6,36)
	var bottom: Array=[]
	for p: Vector3 in profile: bottom.append(p*Vector3(1.,-.88,-1.))
	art.vessel(Vector3.ZERO,bottom,dyes,6,36)
	for i in 6:
		var d:=art.radial(TAU*i/6.)
		var next:=art.radial(TAU*(i+1)/6.)
		var rows: Array=[]
		var colors: Array=[]
		for y in 2:
			var h:=Vector3.UP*(-.124+.266*y)
			rows.append([h+d*.15,h+next*.15])
			colors.append([HONEY,HONEY])
		art.glow=1.
		art.row_mesh(rows,colors,false,true)
		art.glow=0.
		wire([d*.15+Vector3.DOWN*.125,d*.155,d*.15+Vector3.UP*.145],.009,BRASS)
		wire([d*.159+Vector3.DOWN*.12,d*.165,d*.159+Vector3.UP*.14],.0035,SHINE)
		for s: float in [-1.,1.]:
			wire([d*.16+Vector3.UP*(.117*s),d*.162+Vector3.UP*(.147*s),
				d*.098+Vector3.UP*(.186*s),d*.04+Vector3.UP*(.217*s)],.005,SHINE,.002)
			ellipsoid(d*.164+Vector3.UP*(.11*s),Vector3.ONE*.014,BRASS,Basis.IDENTITY,6)
	var loop: Array=[]
	for i in 25:
		var a:=TAU*i/24.
		loop.append(Vector3(cos(a)*.046,.291+.048*sin(a),0))
	wire(loop,.006,BRASS)
	wire([Vector3.DOWN*.22,Vector3.DOWN*.301],.004,SHINE)
	ellipsoid(Vector3.DOWN*.245,Vector3(.016,.017,.016),SHINE)
	art.glow=.50
	ellipsoid(Vector3.DOWN*.28,Vector3(.019,.025,.019),JADE)
	art.glow=0.
	for j in 9:
		var d:=art.radial(j*TAU/9.)
		wire([Vector3.DOWN*.297+d*.005,Vector3.DOWN*.334+d*.009,
			Vector3.DOWN*(.368+.012*sin(j*13.))+d*.022],.0045,SHINE if j%3==0 else Color("#bd4833"),.002)

func giant_hand() -> void:
	var skin:=Color("#94716a")
	ellipsoid(Vector3(.54,.25,-.20),Vector3(.25,.43,.29),skin.darkened(.15))
	for i in 4:
		var root:=Vector3(.43,.61-i*.20,-.17)
		var angle:=i*.44
		var lengths: Array=[.37,.51,.46,.32]
		var end:=Vector3(.46-float(lengths[i]),.55-i*.22,.37-.025*i)
		var joint:=Vector3(.25,.65-i*.21,.18)
		var points: Array=[]
		var widths: Array=[]
		var inks: Array=[]
		for j in 17:
			var t:=j/16.
			points.append(root.bezier_interpolate(joint+Vector3(.10,.09,0),end+Vector3(-.07,.13+.03*sin(angle),.05),end,t))
			widths.append(.091*(1.-.49*t)+.014*pow(sin(t*TAU),2.))
			inks.append(skin.lerp(Color("#c59e82"),t*.66))
		art.tube(points,widths,inks,9)
		ellipsoid(end,Vector3(.053,.080,.035),Color("#d9bd99"))
	art.stem(Vector3(.47,-.01,-.13),Vector3(.28,-.30,.12),Vector3(.16,-.28,.25),.115,.070,skin)

func eye(p: Vector3, s: float, color: Color) -> void:
	var axes:=Basis(Vector3.UP,-s*.64)
	ellipsoid(p,Vector3(.024,.026,.014),NIGHT,axes)
	art.glow=1.
	ellipsoid(p-axes.z*.008,Vector3(.018,.018,.011),color,axes)
	ellipsoid(p-axes.z*.016,Vector3(.008,.012,.005),Color("#23162b"),axes)
	ellipsoid(p-axes.z*.021+Vector3(-.005,.007,0.),Vector3.ONE*.004,IVORY,axes,6)
	art.glow=0.

# A cambered flight feather, ear or wing case. Shading follows the central ridge.
func vane(a: Vector3,b: Vector3,right: Vector3,curve: Vector3,base: Color,tip: Color,detail:=8) -> void:
	var rows: Array=[]
	var colors: Array=[]
	var normal:=right.cross(b-a).normalized()
	if normal.y<0: normal=-normal
	for i in detail+1:
		var t:=float(i)/detail
		var arc:=sin(t*PI)
		var mid:=a.lerp(b,t)+curve*arc
		var pts:=PackedVector3Array()
		var paint:=PackedColorArray()
		for u: float in [-1.,-.5,0.,.5,1.]:
			var width:=maxf(.018,arc)*(.92+.16*t)
			pts.append(mid+right*width*u+normal*((1.-absf(u))*right.length()*.33*width))
			var c:=base.lerp(tip,t*t)
			paint.append(c.lightened(.18) if u==0 else c.darkened(absf(u)*.19))
		rows.append(pts)
		colors.append(paint)
	art.row_mesh(rows,colors,false,true)

func bat() -> void:
	var fur:=Color("#583769")
	var velvet:=Color("#301b41")
	var lining:=Color("#de5471")
	ellipsoid(Vector3.ZERO,Vector3(.067,.079,.157),fur,Basis.IDENTITY,16)
	ellipsoid(Vector3(0,-.029,-.054),Vector3(.061,.064,.087),Color("#a56c78"))
	ellipsoid(Vector3(0,.036,-.114),Vector3(.090,.079,.078),fur,Basis.IDENTITY,14)
	ellipsoid(Vector3(0,.013,-.178),Vector3(.040,.023,.018),Color("#b27076"))
	ellipsoid(Vector3(0,.024,-.196),Vector3(.015,.010,.012),velvet)
	for s: float in [-1.,1.]:
		eye(Vector3(.055*s,.051,-.171),s,Color("#ff9a4d"))
		vane(Vector3(.029*s,.061,-.111),Vector3(.107*s,.216,-.096),
			Vector3(.043,0.,0.),Vector3(.013*s,.014,0.),velvet,fur)
		vane(Vector3(.034*s,.087,-.124),Vector3(.098*s,.195,-.107),
			Vector3(.026,0.,0.),Vector3(.015*s,.011,-.005),lining,Color("#963761"))
		wire([Vector3(.014*s,.009,-.19),Vector3(.018*s,-.012,-.192)],.0045,IVORY,.0003)
		var root:=Vector3(s*.05,.022,-.043)
		var wrist:=Vector3(s*.223,.088,-.128)
		var elbow:=Vector3(s*.116,.029,-.094)
		var knuckle:=Vector3(s*.33,.083,-.082)
		var ends: Array=[Vector3(s*.459,.034,.021),Vector3(s*.348,-.02,.135),
			Vector3(s*.236,-.039,.185),Vector3(s*.115,-.047,.166),Vector3(s*.038,-.014,.117)]
		art.hover=1.
		for k in 4:
			var a: Vector3=ends[k]
			var b: Vector3=ends[k+1]
			var rows: Array=[]
			var dyes: Array=[]
			for j in 10:
				var t:=.006+.994*j/9.
				var row:=PackedVector3Array()
				var paint:=PackedColorArray()
				for h in 9:
					var u:=h/8.
					var arch:=sin(u*PI)
					var edge:=a.lerp(b,u).lerp(wrist,.19*arch)
					var start:=wrist
					if k==3: start=wrist.lerp(elbow,u*2.) if u<.5 else elbow.lerp(root,u*2.-1.)
					var pt:=start.lerp(edge,t)+Vector3.UP*(.025*arch*sin(t*PI))
					if k==0: pt+=(knuckle-wrist.lerp(a,.5))*(1.-u)*minf(2.*t,2.-2.*t)
					row.append(pt)
					paint.append(velvet.lerp(Color("#99445e"),.85*arch*t+.13*sin(t*PI)))
				rows.append(row)
				dyes.append(paint)
			art.row_mesh(rows,dyes)
		for tip: Vector3 in ends:
			wire([wrist,wrist.lerp(tip,.57),tip],.006,fur,.0025)
		wire([root,elbow,wrist,knuckle,ends[0]],.012,Color("#97558a"),.003)
		wire([wrist,wrist+Vector3(.023*s,.013,-.039)],.006,SHINE,.001)
		art.hover=0.

func scarab() -> void:
	var shell:=Color("#15556b")
	var abdomen:=Color("#124253")
	ellipsoid(Vector3.ZERO,Vector3(.084,.065,.16),abdomen,Basis.IDENTITY,14)
	ellipsoid(Vector3(0,.013,-.106),Vector3(.089,.069,.069),shell,Basis.IDENTITY,18)
	ellipsoid(Vector3(0,.013,-.097),Vector3(.092,.072,.024),BRASS,Basis.IDENTITY,22)
	ellipsoid(Vector3(0,.013,-.097),Vector3(.093,.074,.008),SHINE,Basis.IDENTITY,22)
	ellipsoid(Vector3(0,0,-.165),Vector3(.054,.042,.043),abdomen)
	wire([Vector3(0,.065,-.143),Vector3(0,.081,-.09),Vector3(0,.081,-.014),Vector3(0,.058,.115)],.008,SHINE,.005)
	for s: float in [-1.,1.]:
		eye(Vector3(.042*s,.013,-.186),s,JADE)
		wire([Vector3(.02*s,-.011,-.192),Vector3(.037*s,.015,-.237),Vector3(.022*s,.04,-.253)],.012,SHINE,.002)
		for j in 3:
			var foot:=Vector3(s*(.115+.017*j),-.074,-.152+.106*j)
			wire([Vector3(s*.052,-.024,-.089+j*.074),foot+Vector3(0,.066,0),foot,foot+Vector3(s*.023,0,-.021)],.009,BRASS,.002)
		# The rigid lapis shell is lifted above a separate beating flight wing.
		var base:=Vector3(.035*s,.053,-.09)
		var tip:=Vector3(.145*s,.153,.137)
		var across:=Vector3(.073*s,0.,-.037)
		vane(base,tip,across,Vector3(0,.029,0),shell,JADE,13)
		for stripe: float in [-1.,0.,1.]:
			var points:= []
			for k in 12:
				var t:=k/11.
				var normal:=across.cross(tip-base).normalized()
				if normal.y<0.: normal=-normal
				points.append(base.lerp(tip,t)+sin(t*PI)*(Vector3.UP*.029+normal*(.029 if stripe==0 else .0)+across*stripe*(.92+.16*t)))
			wire(points,.005,SHINE,.0025)
		art.hover=1.
		var wing_tip:=Vector3(s*.372,.025,.098)
		var root:=Vector3(s*.042,.035,-.05)
		vane(root,wing_tip,Vector3(s*.024,0,-.084),Vector3(0,.012,-.026),Color("#428da8"),Color("#fff3ad"),16)
		for k in 4:
			var d:=Vector3(.024*s,0,-.084)*(k/1.5-1.)
			wire([root,root.lerp(wing_tip,.5)+d+Vector3(0,.011,-.026),wing_tip],.003,SHINE,.001)
		art.hover=0.

func raven() -> void:
	var onyx:=Color("#172040")
	var plum:=Color("#433c67")
	var blue:=Color("#4280a3")
	ellipsoid(Vector3.ZERO,Vector3(.080,.079,.174),onyx,Basis.IDENTITY,16)
	ellipsoid(Vector3(0,.052,-.126),Vector3(.071,.074,.084),onyx,Basis.IDENTITY,18)
	wire([Vector3(0,.045,-.172),Vector3(0,.053,-.224),Vector3(0,.033,-.272),Vector3(0,.013,-.281)],.036,SHINE,.001,14)
	wire([Vector3(0,.026,-.189),Vector3(0,.023,-.227),Vector3(0,.021,-.269)],.022,BRASS,.002,10)
	for k in 7:
		var r:=(k-3.)/3.
		vane(Vector3(0,0,.074),Vector3(r*.102,-.02+absf(r)*.018,.290-.024*absf(r)),Vector3(.039,0,0),Vector3(0,.009,0),onyx,plum)
	for s: float in [-1.,1.]:
		eye(Vector3(.05*s,.072,-.178),s,Color("#90f8ff"))
		vane(Vector3(.025*s,.084,-.18),Vector3(.073*s,.13,-.079),Vector3(0,.019,0),Vector3(.024*s,.009,0),onyx,blue)
		for j in 4:
			vane(Vector3(.036*s,.058,-.104+j*.035),Vector3(.07*s,-.019,.003+j*.045),
				Vector3(.022*s,.01,.012),Vector3(.027*s,0,0),plum,blue)
		art.hover=1.
		for j in 11:
			var t:=j*.1
			var elbow:=Vector3(s*(.203-.15*t),.058,-.089+.108*t)
			var end:=Vector3(s*(.493-.381*t),.042-.095*t,-.043+.236*sqrt(t))
			var mid:=Vector3(.025*s,.029,.024)
			vane(elbow,end,Vector3(.021*s,0.,-.045),mid,onyx,blue if j%3==0 else Color("#4f5c91"))
			if j<8:
				vane(Vector3(.031*s,.055,-.084+j*.011),elbow.lerp(end,.64),Vector3(.028*s,0.,-.044),
					Vector3(.02*s,.052,0.),onyx,Color("#5082a0"))
		vane(Vector3(.025*s,.03,-.081),Vector3(s*.365,.063,-.082),Vector3(.034*s,0.,-.087),Vector3(0,.076,-.003),plum,blue)
		art.hover=0.

func parchment() -> void:
	var rows: Array=[]
	var colors: Array=[]
	for j in 8:
		var row:=PackedVector3Array()
		var ink:=PackedColorArray()
		for k in 9:
			var u:=k/8.
			var v:=j/7.
			row.append(Vector3(u-.5,v-.5,.12*sin(u*PI*1.75+v*1.4)+.11*(v-.5)*(v-.5)))
			ink.append(IVORY.lerp(HONEY,.27+.2*sin(u*4.)))
		rows.append(row)
		colors.append(ink)
	art.row_mesh(rows,colors,false,true)

func icicle() -> void:
	# Flat facets with a colder core and a sharp, illuminated chipped tip.
	for i in 7:
		var rows: Array=[]
		var colors: Array=[]
		var left:=art.radial(i*TAU/7.)
		var right:=art.radial((i+1)*TAU/7.)
		var c:=Color("#2779a7").lerp(Color("#dcfcff"),.46+.42*sin(i*4.4))
		for point: Vector2 in [Vector2(.88,0),Vector2(1.,.16),Vector2(.61,.42),Vector2(.27,.79),Vector2(.01,1.)]:
			var shift:=Vector3(.15*point.y,-point.y,.06*point.y)
			rows.append([shift+left*point.x,shift+right*point.x])
			colors.append([c.lerp(Color("#edffff"),point.y),c.darkened(.16)])
		art.row_mesh(rows,colors)

func _initialize() -> void:
	var library:=MeshLibrary.new()
	var names:=["Silk moth","Processional lantern","Window visitor","Velvet bat","Jade scarab","Midnight raven","Parchment","Icicle"]
	for i in names.size():
		art.begin_specimen()
		match i:
			0: moth()
			1: lantern()
			2: giant_hand()
			3: bat()
			4: scarab()
			5: raven()
			6: parchment()
			7: icicle()
		art.finish_specimen()
		library.create_item(i)
		library.set_item_name(i,names[i])
		library.set_item_mesh(i,art.mesh)
		print(names[i]," ",art.mesh.surface_get_array_index_len(0)/3," triangles")
	var err:=ResourceSaver.save(library,"res://environments/magic_cottage/apparition_props.res",ResourceSaver.FLAG_COMPRESS)
	art.free()
	quit(err)
