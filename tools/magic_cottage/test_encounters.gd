extends SceneTree
## Standalone, deterministic checks, without advancing the player or its clock.
## Give an absolute output directory after "--" to also render each packed skin.
const Visitor = preload("res://environments/magic_cottage/encounters/encounter.gd")
const Details := {
	"deep_sea": [.38,.5,.68, 53.], "starship":[.36,.5,.65,48.],
	"city_loft":[.37,.5,.62,26.], "snow_cabin":[.3,.48,.71,18.],
	"tree_house":[.31,.52,.72,11.], "scholar_studio":[.38,.53,.63,17.],
	"sun_temple":[.45,.54,.63,31.], "captains_cabin":[.44,.5,.56,22.],
	"desert_tent":[.27,.5,.69,43.], "tea_house":[.3,.5,.72,33.],
	"crystal_cave":[.28,.46,.61,27.]
}
var view := SubViewport.new()
var eye := Camera3D.new()
var out := ""
var failed := false

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, info: String) -> void:
	if not ok:
		push_error(info)
		failed = true

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		out = args[0]
		if not out.is_absolute_path() or DisplayServer.get_name() == "headless":
			quit(2)
			return
		DirAccess.make_dir_recursive_absolute(out)
	view.size = Vector2i(1024,576)
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(eye)
	eye.position = Vector3(0,1.15,1.82)
	var sheet := Image.create_empty(1536,288*Details.size(),false,Image.FORMAT_RGB8)
	var row := 0
	for id: String in Details:
		var room: Node3D
		if not out.is_empty() or id == "tree_house":
			room = load("res://environments/magic_cottage/skins/%s/room.res"%id).instantiate()
			view.add_child(room)
			if id == "tree_house": _post_heights(room)
		for high in [false,true]:
			var visitor := Visitor.new()
			view.add_child(visitor)
			var begin := Time.get_ticks_usec()
			visitor.setup(id,high)
			var usec := Time.get_ticks_usec()-begin
			_check(not visitor.visible and visitor.duration>0.,id+" startup")
			_check(visitor.get_child_count() in [1,2],id+" batches")
			var faces := 0
			for mesh: MeshInstance3D in visitor.get_children():
				_check(mesh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,id+" shadow")
				faces += mesh.mesh.surface_get_array_index_len(0)/3
			_check(faces > 0 and faces <= 5000,id+" triangle budget")
			if id == "tree_house":
				_check(faces <= (2400 if high else 1200),"squirrel triangle budget")
				_check_tail(visitor.get_child(0).mesh.surface_get_arrays(0))
			var hull: PackedVector3Array = visitor.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			visitor.light(Vector3.ONE)
			visitor.visible = true
			for i in 121:
				visitor.sample(visitor.duration*i/120.)
				if id == "deep_sea" and i>=49 and i<=100:
					_whale_clearance(visitor,hull,visitor.duration*i/120.)
				if id == "sun_temple" and i%6 == 0:
					var front := -INF
					for point:Vector3 in hull:
						front = maxf(front,(visitor.transform*point).z)
					_check(front< -5.62,"flock near the lintel")
				_check(visitor.strength>=0. and visitor.strength<=1.,id+" strength")
				_check(visitor.focus.is_finite() and visitor.transform.is_finite(),id+" trajectory")
				_check(visitor.focus.z < -4.91 or visitor.focus.y>7. or absf(visitor.focus.x)>7.,id+" clearance")
			_check(is_zero_approx(visitor.strength),id+" ending")
			visitor.sample(0.)
			_check(is_zero_approx(visitor.strength),id+" start")
			print(id, " high=",high," batches=",visitor.get_child_count()," triangles=",faces," build_us=",usec)
			if not out.is_empty() and high:
				await _inspect(id,visitor,sheet,row)
			visitor.free()
		if room: room.free()
		row += 1
	if not out.is_empty():
		_check(sheet.save_jpg(out.path_join("sheet.jpg"),.96)==OK,"sheet")
	view.queue_free()
	await process_frame
	print("ENCOUNTERS ", "failed" if failed else "ok")
	quit(1 if failed else 0)

func _frame() -> Image:
	await RenderingServer.frame_post_draw
	var frame := view.get_texture().get_image()
	frame.convert(Image.FORMAT_RGB8)
	return frame

func _inspect(id: String,visitor: Visitor,sheet: Image,row: int) -> void:
	eye.fov = 67.
	eye.look_at(Vector3(0.,1.6,-4.))
	visitor.visible = false
	var empty := await _frame()
	visitor.visible = true
	var changed := 0
	for i in 3:
		visitor.sample(visitor.duration*Details[id][i])
		eye.fov = 67.
		eye.look_at(Vector3(0.,1.6,-4.))
		var img := await _frame()
		for y in range(0,img.get_height(),3):
			for x in range(0,img.get_width(),3):
				var d := img.get_pixel(x,y)-empty.get_pixel(x,y)
				if maxf(absf(d.r),maxf(absf(d.g),absf(d.b)))>.024: changed += 1
		img.resize(512,288,Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(img,Rect2i(0,0,512,288),Vector2i(i*512,row*288))
		eye.look_at(visitor.focus)
		eye.fov = Details[id][3]
		var detail := await _frame()
		_check(detail.save_jpg(out.path_join("%s_%d.jpg"%[id,i]),.97)==OK,id+" save frame")
	_check(changed>12,id+" no motion visible from seat")
	print(id, " changed samples=",changed)

func _check_tail(arrays: Array) -> void:
	# The old fringe was a set of open triangles. Every edge of the
	# animated plume must now belong to two faces, including the tips.
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var faces: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var edges := {}
	for i in range(0,faces.size(),3):
		if roundi(uv[faces[i]].x)!=10: continue
		for j in 3:
			var a := faces[i+j]
			var b := faces[i+(j+1)%3]
			var edge := Vector2i(mini(a,b),maxi(a,b))
			edges[edge] = edges.get(edge,0)+1
	_check(not edges.is_empty() and edges.values().all(func(n): return n==2),"closed squirrel tail")

func _post_heights(room:Node3D) -> void:
	var xs := Visitor.POSTS
	var ys := [0.,0.,0.,0.,0.,0.]
	for node:MeshInstance3D in room.find_children("*","MeshInstance3D",true,false):
		if not node.mesh: continue
		for i in node.mesh.get_surface_count():
			for v:Vector3 in node.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]:
				var p:Vector3 = node.global_transform*v
				if absf(p.z+5.19)>.091 or p.y>1.: continue
				for j in 6:
					if absf(p.x-xs[j])<.1: ys[j]=maxf(ys[j],p.y)
	for i in 6:
		_check(absf(ys[i]-Visitor.HEIGHTS[i])<.005,"squirrel landing on post %d"%i)

func _whale_clearance(visitor:Visitor,hull:PackedVector3Array,sec:float) -> void:
	# Reconstruct shader displacement before comparing to the outer profile
	# of the elliptical pressure ribs in skins/deep_sea.py.
	var pose := visitor.transform
	for v: Vector3 in hull:
		var tail := smoothstep(1.15,6.9,-v.x)
		v.y += tail*1.04*sin(sec*1.61+.47*v.x)
		v.y += smoothstep(1.3,3.9,absf(v.z))*.49*sin(sec*1.39+.4*v.z)
		v.z += tail*.35*cos(sec*1.18)
		var p := pose*v
		if p.z< -6.14 or absf(p.x)>=6.04: continue
		var roof := 2.36+4.46*sqrt(1.-p.x*p.x/(6.04*6.04))
		if p.y<roof+.15:
			_check(false,"whale near roof at %.2f s"%sec)
			return
