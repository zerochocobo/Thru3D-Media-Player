extends SceneTree
## The generated-model viewer has two output routes. Check both using the
## actual importer and the same camera-axis correction used by scene_props.
const Codec := preload("res://scripts/photo_portrait_splat.gd")
const Reader := preload("res://scripts/model_viewer/gaussian_file.gd")
const Viewer := preload("res://scripts/model_viewer/model_viewer.gd")
const FLIP := Basis(Vector3.RIGHT,Vector3.DOWN,Vector3.FORWARD)
var failures := 0
var checks := 0

class Download:
	var bytes := PackedByteArray()
	func save_photo_splat(data: PackedByteArray) -> bool:
		bytes = data
		return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		push_error(message)
		failures += 1

func _sample(data: PackedFloat32Array, axis: Vector3, radius: float, height: float, marker: float) -> void:
	var t := radius*radius
	var d := height*height-t
	data.append_array(PackedFloat32Array([.042,-.012,-.95,0,
		t+d*axis.x*axis.x,d*axis.x*axis.y,d*axis.x*axis.z,t+d*axis.y*axis.y,
		d*axis.y*axis.z,t+d*axis.z*axis.z,.84,0,.5,.25,.8,marker*t]))

func _cov(data: PackedFloat32Array, k: int) -> Basis:
	return Basis(Vector3(data[k+4],data[k+5],data[k+6]),
		Vector3(data[k+5],data[k+7],data[k+8]),Vector3(data[k+6],data[k+8],data[k+9]))

func _projection(c: Basis, orientation: Basis) -> Vector3:
	# Two rows of the off-axis perspective Jacobian, omitting the common
	# focal/depth factor. Test the ellipse, including the mixed XY term.
	var u := orientation*Vector3(1,0,.24)
	var v := orientation*Vector3(0,1,-.18)
	return Vector3(u.dot(c*u),u.dot(c*v),v.dot(c*v))

func _scanner_export(path: String) -> void:
	# Feed a known plane through the scanner's real object-space rotation.
	var scan := preload("res://scripts/toolbox/tool_scan.gd").new()
	scan._cell = .002
	scan._object_export = Basis.from_euler(Vector3(.27,.59,-.81))
	for x in 8:
		for y in 8:
			scan._merge(Vector3(x*.012,y*.012,-.91),Color.SALMON,.007,2,Vector3.BACK)
	var model := scan.finish(64)
	var digest := Viewer._write_private_copy(model.image,64,path)
	check(digest.length()==64,"Scanner output saved to a model library")
	var loaded := Reader.new().read(path,64)
	check(loaded.has("points") and loaded.points.size()==64,"Scanner plane fully restored")
	if not loaded.has("image"): return
	var data: PackedFloat32Array = loaded.image.get_data().to_float32_array()
	var normal := scan._object_export.z
	var tangent := scan._object_export.x
	for i in 64:
		var c := FLIP*_cov(data,i*16)*FLIP
		check(normal.dot(c*normal)<.5*tangent.dot(c*tangent),"Short axis still follows the exported surface")

func _roundtrip(data: PackedFloat32Array, core: Image, path: String, strength: float) -> void:
	var n := data.size() >> 4
	var bytes := Codec.encode(core,n,strength)
	check(bytes.size()==32*n,"Headerless 32-byte records")
	if bytes.size()!=32*n: return
	if strength==1.0:
		var download := Download.new()
		check(Viewer._write_photo(core,n,download) and download.bytes==bytes,"Download uses the original CPU data")
		var digest := Viewer._write_private_copy(core,n,path)
		check(digest.length()==64 and FileAccess.get_file_as_bytes(path)==bytes,"Scene and decoration copy matches Download")
		check(bytes.decode_u32(28)==0x808080ff and bytes.decode_u32(60)==0x808080ff,"Legacy sphere and flat photo retain identity rotations")
	else:
		var file := FileAccess.open(path,FileAccess.WRITE)
		file.store_buffer(bytes)
		file.close()
	var model := Reader.new().read(path,n)
	check(model.has("image") and model.points.size()==n,"All exported samples can be reopened")
	if not model.has("image"): return
	var reopened: PackedFloat32Array = model.image.get_data().to_float32_array()
	var views := [Basis.IDENTITY,Basis(Vector3.UP,PI*.5),Basis(Vector3.RIGHT,PI*.5),Basis.from_euler(Vector3(.33,.59,1.22))]
	var stretch := Basis.from_scale(Vector3(1,1,strength))
	var maximum := 0.0
	for i in n:
		var k := i*16
		var point: Vector3 = FLIP*model.points[i]
		check(point.is_equal_approx(stretch*Vector3(data[k],data[k+1],data[k+2])),"World position %d" % i)
		for channel in [10,12,13,14]:
			check(absf(reopened[k+channel]-data[k+channel])<=.5/255+.000001,"Colour and opacity quantize once")
		if strength!=1.0 and i<3: continue # Legacy photo strength has its own depth convention.
		var original := stretch*_cov(data,k)*stretch
		var restored := FLIP*_cov(reopened,k)*FLIP
		for basis in views:
			var a := _projection(original,basis)
			var b := _projection(restored,basis)
			var delta := (a-b).abs()
			maximum = maxf(maximum,maxf(delta.x,maxf(delta.y,delta.z))/maxf(a.x,a.z))
	print("Reopened ",n," splats at depth ",strength,", peak projected covariance error ",maximum)
	check(maximum < .03,"Oblique and edge-on projections stay within 8-bit quaternion precision")

func _initialize() -> void:
	var data := PackedFloat32Array()
	_sample(data,Vector3.BACK,.003,.003,0)
	_sample(data,Vector3.BACK,.008,.003,0)
	_sample(data,Vector3(1,-2,4).normalized(),.002,.009,1)
	for axis in [Vector3.RIGHT,Vector3.LEFT,Vector3.UP,Vector3.DOWN,Vector3.BACK,Vector3.FORWARD,Vector3(1,-1,0).normalized()]:
		_sample(data,axis,.003,.0004,-1)
	_sample(data,Vector3.BACK,.003,.003,-1)
	for i in 512:
		var z := (i+.5)/256.0-1.0
		var r := sqrt(1-z*z)
		var theta := i*2.399963
		var sigma := .0004+.00006*(i%101)
		_sample(data,Vector3(r*cos(theta),r*sin(theta),z),sigma,sigma*(.09+(i%7)*.045),-1)
	var core := Image.create_from_data(data.size()>>2,1,false,Image.FORMAT_RGBAF,data.to_byte_array())
	var folder := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(folder)
	for strength in [1.0,.7,1.7]:
		_roundtrip(data,core,folder.path_join("surface-%.1f.splat"%strength),strength)
	_scanner_export(folder.path_join("surface-scanner.splat"))
	print("Surface export: ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
