extends SceneTree
## The pair climbs the brass piers and follows the semicircular rail in skins/attic.py.
## Local Y is up, +Z faces the seat. UV.x records attachment progress for each leaf or bud.
const Artist := preload("res://environments/magic_cottage/botanical_mesh.gd")
const STEM := Color("#33694b")
const VEIN := Color("#bce789")
const LEAF := Color("#148068")
const PIER := 2.736
const SPRING := 2.13
const RADIUS := 2.63
const ARC := PI*.5*RADIUS
const RUN := SPRING+ARC
const FRONT := -4.815
var artist := Artist.new()

func angle(t: float) -> float:
	return clampf((t*RUN-SPRING)/RADIUS,0.,PI*.5)

func normal(side: float,t: float) -> Vector3:
	return Vector3(side*cos(angle(t)),sin(angle(t)),0.)

func joint(side: float,t: float,phase: float) -> Vector3:
	var a:=angle(t)
	var step:=smoothstep(SPRING-.20,SPRING+.11,t*RUN)
	var z:=lerpf(-4.888+.021,-4.985+.071,step)+.006*cos(t*27.+phase)
	var x:=lerpf(PIER,RADIUS,step)*cos(a)
	var y:=minf(SPRING,t*RUN)+RADIUS*sin(a)
	var twist:=.069*sin(t*27.+phase)*(1.-smoothstep(.93,1.,t))
	# Shift the left runner around the movable brass dial.
	if side<0.: x+=.25*(1.-smoothstep(.09,.37,absf(y-1.19)))
	return Vector3(side*x,y,z)+normal(side,t)*twist

# Facing the seat, only the front cap of each tiny anther needs geometry.
func pollen(center: Vector3,radius: float,depth: float,sides: int) -> void:
	var rows:=[]; var dyes:=[]
	for i in 3:
		var points:=PackedVector3Array()
		var inks:=PackedColorArray()
		var a:=i*.78
		for k in sides+1:
			var d:=Vector3(cos(k*TAU/sides),sin(k*TAU/sides),0.)
			points.append(center+radius*cos(a)*d+Vector3.BACK*depth*sin(a))
			inks.append(Color("#c15f1b").lerp(Color("#fff6a4"),i*.47))
		rows.append(points)
		dyes.append(inks)
	artist.row_mesh(rows,dyes,true)

func flower(center: Vector3,t: float,size: float) -> void:
	artist.glow=t
	artist.hover=1.
	for layer in 2:
		for petal in 6:
			var a:=(petal+.5*layer)*TAU/6.+t
			var d:=Vector3(cos(a),sin(a),0.)
			var across:=Vector3(-d.y,d.x,0.)
			var rows:=[]; var dyes:=[]
			for j in 10:
				var u:=j/9.
				var ridge:=sin(PI*u)
				var p:=center+d*(size*(1.-.29*layer)*u)
				var width:=size*(.247-.028*layer)*pow(maxf(.001,ridge),.61)
				var mid:=Color("#e9ffda").lerp(Color("#61dfc8"),u*(1.-.47*layer))
				var points:=PackedVector3Array()
				var inks:=PackedColorArray()
				for s: float in [-1.,-.5,0.,.5,1.]:
					var edge:=absf(s)
					var curve:=.006*layer+.007*ridge+.006*u*u+.006*edge*edge*ridge
					points.append(p+across*width*s+Vector3.BACK*curve)
					inks.append(mid.lerp(Color("#268f82"),.43*edge+.18*(1.-ridge)))
				rows.append(points)
				dyes.append(inks)
			artist.row_mesh(rows,dyes,false,true)
	artist.hover=.82
	for n in 8:
		var a:=n*TAU/8.
		var bud:=center+Vector3(cos(a),sin(a),0.)*size*.164+Vector3.BACK*.012
		pollen(bud,.012,.009,7)
	pollen(center+Vector3.BACK*.011,.026,.014,12)

func leaf(base: Vector3,dir: Vector3,span: float) -> void:
	var across:=Vector3(-dir.y,dir.x,0.)
	var rows: Array=[]
	var dyes: Array=[]
	var widths:=[.004,.22,.35,.225,.37,.25,.15,.19,.081,.036,.005]
	for i in widths.size():
		var t:=i/10.
		var mid:=base+dir*span*t+across*(.043*sin(PI*t))
		var row:=PackedVector3Array()
		var colors:=PackedColorArray()
		for s: float in [-1.,-.53,0.,.53,1.]:
			var fold:=.024*(1.-absf(s))*sin(t*PI)+.008*s*t
			row.append(mid+across*span*float(widths[i])*s+Vector3.BACK*fold)
			var shade:=LEAF.lerp(Color("#76b95f"),t*.61-.19*s)
			colors.append(shade.lerp(VEIN,.42 if s==0. else .0))
		rows.append(row)
		dyes.append(colors)
	artist.hover=.46
	artist.row_mesh(rows,dyes,false,true)

func runner(side: float,phase: float,extent: float) -> void:
	var path:=[]; var radii:=[]; var tints:=[]
	for i in 94:
		var t:=extent*i/93.
		path.append(joint(side,t,phase))
		radii.append(lerpf(.022,.005,i/93.))
		tints.append(STEM.lerp(VEIN,t*.61))
	artist.glow=-1.
	artist.hover=0.
	artist.tube(path,radii,tints,7)
	var total:=roundi(28.*extent)
	for i in range(1,total):
		var t:=extent*i/total
		var at:=joint(side,t,phase)
		var outward:=normal(side,t)
		var flank:=outward if i%2 else -outward
		var along:=Vector3(-side*sin(angle(t)),cos(angle(t)),0.)
		var bud:=at+flank*.063+along*.028
		artist.glow=t
		artist.hover=0.
		artist.tube([at,at+along*.035+flank*.027,bud],[.008,.006,.004],[STEM,STEM,STEM],5)
		leaf(bud,(flank+along*(.45+.36*cos(6.8*i))).normalized(),.216+.059*sin(i*2.4+phase))
		if i%4!=0: continue
		artist.hover=0.
		path.clear(); radii.clear(); tints.clear()
		for k in 19:
			var u:=k/18.
			var theta:=TAU*1.54*u
			var length:=.084*(1.-.92*u)
			path.append(at+flank*(.084-cos(theta)*length)+along*(sin(theta)*length+.09*u))
			radii.append(.005-.0035*u)
			tints.append(STEM.lerp(VEIN,u))
		artist.tube(path,radii,tints,5)

func _initialize() -> void:
	artist.begin_specimen()
	for side: float in [-1.,1.]:
		runner(side,.53*side,1.)
		runner(side,PI+.37*side,.83)
		for t: float in [.272,.48,.671,.87]:
			var anchor:=joint(side,t,.53*side)
			anchor.z=minf(anchor.z+.035,FRONT-.030)
			flower(anchor,t,.20+.038*sin(t*18.))
	artist.finish_specimen()
	var bounds:=artist.mesh.get_aabb()
	print("Ivy bounds ",bounds," front ",bounds.end.z," triangles ",artist.mesh.surface_get_array_index_len(0)/3)
	if bounds.end.z>FRONT or bounds.end.y<SPRING+RADIUS-.005:
		push_error("Ivy exceeds the screen's clearance or misses the apex")
		artist.free()
		quit(1)
		return
	var result:=ResourceSaver.save(artist.mesh,"res://environments/magic_cottage/wall_ivy.res",ResourceSaver.FLAG_COMPRESS)
	artist.free()
	quit(result)
