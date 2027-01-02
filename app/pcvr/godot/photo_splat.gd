extends RefCounted
## What photo_portrait_splat.gd and the model viewer ask the headset's plugin for: the finest depth of
## the picture on screen, and a copy of the finished model in Downloads. photo_display.gd asks for the
## same depth to give a spatial photo its relief.
const Vision := preload("res://pcvr/vision.gd")
const Children := preload("res://pcvr/children.gd")
const SIDE := 518
const DETAIL := 512 # photo_portrait_splat.gd
const DETAIL_MS := 55000 # the picture is given up after a minute
var photo: WeakRef
var runner := Vision.new()
var id := 0 # the picture asked about
var token := 0
var _turn := Mutex.new()
var _running := 0 # the helper that works on the fine model, and since when
var _since := 0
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
	if _running and (Time.get_ticks_msec()-_since>DETAIL_MS or _stale()): give_up()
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

## The fine relief of the person in the picture, with the model the headset downloads: 512 by 512 floats and then as many
## bytes that say where the person is. [rgb] is the picture stretched to a square, [wide] and [high] its real shape in
## one. Called from a thread of its own; empty when it cannot be had.
func photo_splat_detail(path: String,rgb: PackedByteArray,wide: int,high: int) -> PackedByteArray:
	const COUNT := DETAIL*DETAIL
	if rgb.size()!=COUNT*3: return PackedByteArray()
	var person := _person(rgb)
	if person.is_empty(): return person
	var request := PackedByteArray()
	request.resize(8)
	request.encode_u32(0,wide)
	request.encode_u32(4,high)
	request.append_array(rgb)
	var result := _helper("Thru3D-Portrait.exe",PackedStringArray([path]),request,COUNT*4)
	result.append_array(person)
	return result if result.size()==COUNT*5 else PackedByteArray()

func _person(rgb: PackedByteArray) -> PackedByteArray:
	var picture := Image.create_from_data(DETAIL,DETAIL,false,Image.FORMAT_RGB8,rgb)
	picture.convert(Image.FORMAT_RGBA8)
	var body := picture.get_data()
	var request := PackedByteArray()
	request.resize(8)
	request.encode_u32(0,body.size())
	request.encode_u32(4,1)
	request.append_array(body)
	for where: String in ["cpu"] if Vision.Inference.new()._policy() else ["auto","cpu"]:
		# The worker answers with two squares side by side, for two eyes. Both are this one here.
		var found := _helper("Thru3D-Inference.exe",PackedStringArray(["photo-matte",where]),request,DETAIL*DETAIL*2)
		if not found.is_empty():
			return Image.create_from_data(DETAIL*2,DETAIL,false,Image.FORMAT_R8,found).get_region(Rect2i(0,0,DETAIL,DETAIL)).get_data()
	return PackedByteArray()

func _helper(program: String,args: PackedStringArray,request: PackedByteArray,wanted: int) -> PackedByteArray:
	_turn.lock()
	if _stale():
		_turn.unlock()
		return PackedByteArray()
	var child := Children.start(Vision.Inference.program().get_base_dir().path_join(program),args)
	_running = int(child.get("pid",0))
	_since = Time.get_ticks_msec()
	_turn.unlock()
	if child.is_empty(): return PackedByteArray()
	var result := PackedByteArray()
	if child.stdio.store_buffer(request):
		var header: PackedByteArray = child.stdio.get_buffer(8)
		if header.size()==8 and header.decode_u32(0)==wanted: result = child.stdio.get_buffer(wanted)
	_turn.lock()
	_end()
	_turn.unlock()
	return result if result.size()==wanted else PackedByteArray()

## Nobody waits for the model any more (photo_portrait_splat.gd counts on when it is cancelled).
func _stale() -> bool:
	var owner = photo.get_ref()
	return owner==null or owner.portrait_splat._job_epoch!=owner.portrait_splat._epoch

## Ends the helper at work. Whoever cancels first also keeps the next one from starting.
func give_up() -> void:
	_turn.lock()
	_end()
	_turn.unlock()

func _end() -> void:
	if _running: Children.end(_running)
	_running = 0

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
