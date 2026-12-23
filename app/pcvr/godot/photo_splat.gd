extends RefCounted
## What photo_portrait_splat.gd and the model viewer ask the headset's plugin for: the finest depth of
## the picture on screen, and a copy of the finished model in Downloads. photo_display.gd asks for the
## same depth to give a spatial photo its relief.
const Vision := preload("res://pcvr/vision.gd")
const SIDE := 518
var photo: WeakRef
var runner := Vision.new()
var id := 0 # the picture asked about
var token := 0
var folder := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)

func _init(owner: Node) -> void:
	photo = weakref(owner)
	runner.active = "photo-quality"
	runner.depth_flags = 4

func prepare_photo_scene_depth(picture: int,scene: int) -> bool:
	var owner = photo.get_ref()
	if not Vision.Inference.available() or picture<=0 or picture!=owner._display_request: return false
	stop()
	id = picture
	token = scene
	if not _have(owner): _sample(owner)
	return true

func cancel_photo_scene_depth(_picture: int,scene: int) -> void:
	if scene==token: stop()

func stop() -> void:
	id = 0
	token = 0
	runner.cancel_sample()
	runner.worker.invalidate()
	# One use per picture, and it holds several hundred megabytes.
	runner.worker.stop()

func _have(owner: Node) -> bool:
	return owner._pc_raw_id==id and owner._pc_model_size.x==SIDE and owner._pc_depth.raw.size()==2*SIDE*SIDE

func _sample(owner: Node) -> void:
	runner.failed = false
	runner.worker.force_cpu = owner._pc_depth.worker.force_cpu
	var texture: Texture2D = owner._texture
	if owner._metadata.get("native_stereo",false):
		var pair: Image = owner._display_result.get("image",owner._full_image)
		if not pair: pair = owner._texture.get_image()
		texture = ImageTexture.create_from_image(pair.get_region(Rect2i(0,0,pair.get_width()/2,pair.get_height())))
	runner.sample_texture(owner,texture,Vector2i.ONE*SIDE,0,id)

func tick() -> void:
	if not id: return
	var owner = photo.get_ref()
	if _have(owner):
		_give(owner,owner._pc_depth.raw,owner._pc_content)
		return
	var reply: Dictionary = runner.worker.poll()
	if reply.has("retry"):
		_sample(owner)
		return
	if runner.failed or reply.has("error") or (reply.has("data") and reply.data.size()!=2*SIDE*SIDE):
		_give(owner,PackedByteArray(),Vector4())
	elif reply.has("data") and reply.pts==id:
		_give(owner,reply.data,runner.content)

func _give(owner: Node,raw: PackedByteArray,rect: Vector4) -> void:
	var mine: bool = owner.portrait_splat.accepts(id,token)
	var relief: bool = owner.spatial_requested and owner._spatial_waiting and token==owner._spatial_token
	stop()
	if not mine and not relief: return
	if raw.is_empty():
		if mine: owner.portrait_splat.receive(owner,{})
		else:
			owner.set_spatial(false,true)
			owner.spatial_error = "Spatial view unavailable"
			owner.changed.emit()
		return
	# The untouched near map is the left half. Its strength-limited twin belongs to the flat pair.
	var near := Image.create_from_data(2*SIDE,SIDE,false,Image.FORMAT_R8,raw).get_region(Rect2i(0,0,SIDE,SIDE))
	near.convert(Image.FORMAT_RF)
	if relief:
		owner._spatial_waiting = false
		owner._start_spatial({"image":near,"rect":rect})
		return
	if owner.portrait_enabled and owner._portrait_texture:
		var mask: Image = owner._portrait_texture.get_image()
		mask.clear_mipmaps()
		near.set_meta("mask",mask)
	owner.portrait_splat.receive(owner,{"image":near,"rect":rect,"model":"quality"})

## Never named after the picture, as on the headset. Called from the viewer's thread.
func save_photo_splat(data: PackedByteArray) -> bool:
	if data.size()<32 or data.size()>300000*32 or data.size()%32 or folder.is_empty(): return false
	var target := folder.path_join("Thru3D/Portraits")
	if DirAccess.make_dir_recursive_absolute(target)!=OK: return false
	var path := target.path_join("Portrait-%s.splat"%Crypto.new().generate_random_bytes(16).hex_encode())
	if FileAccess.file_exists(path): return false
	var file := FileAccess.open(path+".part",FileAccess.WRITE)
	if not file: return false
	file.store_buffer(data)
	file.flush()
	var ok := file.get_error()==OK and file.get_length()==data.size()
	file.close()
	if ok: ok = DirAccess.rename_absolute(path+".part",path)==OK
	if not ok: DirAccess.remove_absolute(path+".part")
	return ok
