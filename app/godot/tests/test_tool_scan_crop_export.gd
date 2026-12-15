extends SceneTree
## Deterministic scan volume. Permute the axes to distinguish model-space
## clipping from clipping the original tracking or voxel coordinates.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const Codec := preload("res://scripts/photo_portrait_splat.gd")
const Frames := preload("res://scripts/toolbox/tool_frames.gd")
const UNIT := 1.0/64
var _failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		push_error(message)

func _verify(scan: RefCounted, box: AABB, ids: PackedInt32Array, limit: int) -> void:
	var model: Dictionary = scan.finish(limit,box)
	var n := mini(ids.size(),limit)
	_check(scan.count_in_crop(box)==ids.size(),"Count all selected centres before limiting")
	_check(model.has("points") and model.points.size()==n,"Budget applies after filtering")
	if not model.has("points"): return
	var texels: PackedFloat32Array = model.image.get_data().to_float32_array()
	var data := Codec.encode(model.image,n,1.0)
	var bounds := AABB()
	var valid := true
	for i in n:
		var k := ids[int((i+.5)*ids.size()/n)]
		var expected: Vector3 = scan._object_export*scan._positions[k]
		var colour: Color = scan._colors[k]
		var t := i*16
		var b := i*32
		var sigma: float = scan._sizes[k]*sqrt(float(ids.size())/n)
		valid = valid and model.points[i]==expected and box.has_point(expected)
		valid = valid and Vector3(texels[t],texels[t+1],texels[t+2])==expected
		valid = valid and Color(texels[t+12],texels[t+13],texels[t+14])==colour
		valid = valid and Vector3(data.decode_float(b),-data.decode_float(b+4),-data.decode_float(b+8))==expected
		valid = valid and data[b+24]==colour.r8 and data[b+25]==colour.g8 and data[b+26]==colour.b8
		valid = valid and absf(data.decode_float(b+12)-sigma)<.000001
		bounds = AABB(expected,Vector3.ZERO) if i==0 else bounds.expand(expected)
	_check(valid,"Exported positions, colours and scales agree with their selected voxel indices")
	_check(bounds==model.bounds,"Bounds enclose only emitted centres")

## At 2:1 sampling, only odd indices are visible. The sparse lowest row
## lives at even indices and would be lost by an unrelated horizontal cut.
func _large_crop() -> void:
	var scan := Scan.new()
	scan._cell = .001
	scan._object_export = Basis(Vector3.UP,Vector3.BACK,Vector3.RIGHT)
	for y in 240:
		for x in 300:
			var height := -.02 if y==0 and x%2==0 else y*.002
			scan._merge(Vector3(height,(x%3)*.002,x*.002),Color.WHITE,.0015,1)
	var full := scan.finish(120000)
	var proof: Dictionary = Frames.scan_preview(scan,null,true).mini
	_check(proof.points.size()==36000 and full.points.size()==72000,"Large preview uses half the points")
	_check(proof.bounds==full.bounds,"The original crop extent includes unsampled feet")
	var box: AABB = proof.bounds.grow(.0001)
	box.end = Vector3(.299,box.end.y,box.end.z)
	var product := Frames.scan_preview(scan,box,true)
	_check(product.original.bounds==full.bounds,"Reopening after resuming restores the original extent")
	var output := scan.finish(120000,box)
	_check(output.points.size()==36000 and output.bounds.position.y==full.bounds.position.y,
		"An X cut preserves the 75 unsampled supports inside the box")
	print("Dense crop: ",full.points.size()," -> ",output.points.size()," points")

func _initialize() -> void:
	_large_crop()
	var scan := Scan.new()
	scan._cell = .004
	scan._object_export = Basis(Vector3.UP,Vector3.BACK,Vector3.RIGHT)
	scan._origin = Transform3D(Basis(Vector3.UP,.4),Vector3(1,2,3))
	var ids := PackedInt32Array()
	for z in 8:
		for y in 6:
			for x in 10:
				var i := scan._positions.size()
				if x>=2 and x<=8 and y>=1 and y<=4 and z>=2 and z<=6: ids.append(i)
				scan._merge(Vector3(y,z,x)*UNIT,Color8(17*x,23*y,29*z),.003+i*.00001,1)
	var all := scan.finish(120000)
	var preview := scan.preview()
	var box := AABB(Vector3(2,1,2)*UNIT,Vector3(6,3,4)*UNIT)
	_verify(scan,box,ids,120000)
	_verify(scan,box,ids,37)
	var tiny := AABB(Vector3.ZERO,Vector3.ONE*UNIT)
	_check(scan.count_in_crop(tiny)==8 and scan.finish(120000,tiny).is_empty(),"Too few retained centres")
	for bad in [AABB(),AABB(Vector3.ONE,-Vector3.ONE),AABB(Vector3(NAN,0,0),Vector3.ONE),
			AABB(Vector3.ZERO,Vector3(1,1,INF)),AABB(Vector3.ONE,Vector3.ONE)]:
		_check(scan.count_in_crop(bad)==0 and scan.finish(120000,bad).is_empty(),"Reject invalid or empty box")
	_check(scan.finish(120000,{}).is_empty() and scan.finish(10,box).is_empty(),"Reject invalid type and insufficient output limit")
	var full := scan.finish(120000,all.bounds)
	var restored := scan.finish(120000,null)
	_check(full.points==all.points and full.image.get_data()==all.image.get_data(),"Inclusive outer planes")
	_check(restored.points==all.points and restored.image.get_data()==all.image.get_data(),"Clearing crop restores the original asset")
	_check(preview.instances==scan.preview().instances and scan._cells.size()==all.points.size(),"Preview and voxel volume remain intact")
	print("Crop export: ",all.points.size()," -> ",ids.size()," -> 37 -> ",restored.points.size(),", ",_failures," failures")
	quit(1 if _failures else 0)
