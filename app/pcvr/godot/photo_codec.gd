extends RefCounted
## Client of Thru3D-Photo.exe, one private process per open picture. Every call blocks: worker threads only.
## It is given bytes, never a name or an address, and ends by itself if a picture takes over a minute.
const RAW := ["dng","cr2","cr3","nef","nrw","arw","raf","rw2","orf","pef","srw"]
const MOTION_EDGE := 2048 # like the headset: moving pictures are uploaded frame by frame
const MAX_BYTES := 512*1024*1024
const MAX_AREA := 8192*8192
const MAX_EDGE := 16384
const PACK_AREA := 16384*16384
## Where a moving picture is read again when it plays.
class Source extends RefCounted:
	var path := ""
	var bytes := PackedByteArray() # empty for a file on this computer
	func _init(from: String, data: PackedByteArray) -> void:
		path = from
		bytes = data

const HEIF_BRANDS := ["heic","heix","hevc","hevx","heim","heis"]

enum { OPEN = 1, NEXT, RESET, FIT, HEIF, PACK, INSV }
const LENSES := "8db42d694ccc418790edff439fe026bf" # how an Insta360 file ends
var info := {}
var failure := ""
var duration := 0
var _child := {}
var _life := Mutex.new()
var _closed := false

static func program() -> String:
	return preload("res://pcvr/inference.gd").program().get_base_dir().path_join("Thru3D-Photo.exe")

static func available() -> bool:
	return FileAccess.file_exists(program())

## Any thread. A blocked call returns at once.
func close() -> void:
	_life.lock()
	_closed = true
	if not _child.is_empty() and OS.is_process_running(int(_child.pid)): preload("res://pcvr/children.gd").end(int(_child.pid))
	_child = {}
	_life.unlock()

## A pipe gives what has arrived so far, not what was asked for.
static func _take(pipe: FileAccess, size: int) -> PackedByteArray:
	var all := PackedByteArray()
	while all.size()<size:
		var part := pipe.get_buffer(mini(size-all.size(),1<<20))
		if part.is_empty(): break
		all.append_array(part)
	return all

func _call(op: int, params: Array, data: PackedByteArray) -> PackedByteArray:
	failure = "PHOTO_DECODE_FAILED"
	_life.lock()
	if not _closed and _child.is_empty(): _child = preload("res://pcvr/children.gd").start(program(),PackedStringArray())
	var pipe: FileAccess = _child.get("stdio")
	_life.unlock()
	if not pipe: return PackedByteArray()
	var head := PackedByteArray()
	head.resize(8+params.size()*4)
	head.encode_u32(0,params.size()*4+data.size())
	head.encode_u32(4,op)
	for i in params.size(): head.encode_u32(8+i*4,int(params[i]))
	if not pipe.store_buffer(head) or (not data.is_empty() and not pipe.store_buffer(data)): return PackedByteArray()
	var reply := _take(pipe,8)
	if reply.size()!=8 or reply.decode_u32(0)>16+(PACK_AREA/2*3 if op==PACK else MAX_AREA*4): return PackedByteArray()
	if reply.decode_u32(4)!=1:
		if reply.decode_u32(4)==2: failure = "PHOTO_OUT_OF_MEMORY"
		return PackedByteArray()
	var size := reply.decode_u32(0)
	var body := _take(pipe,size) if size else PackedByteArray()
	if body.size()==size: failure = ""
	return body

func open(data: PackedByteArray, edge: int) -> bool:
	if data.is_empty() or data.size()>MAX_BYTES: return false
	var reply := _call(OPEN,[edge,0],data)
	if reply.size()!=40: return false
	info = {"kind":reply.decode_s64(0),"width":reply.decode_s64(8),"height":reply.decode_s64(16),
		"frames":reply.decode_s64(24),"plays":reply.decode_s64(32)}
	return true

static func _image(body: PackedByteArray) -> Image:
	if body.size()<20: return null
	var size := Vector2i(body.decode_s32(0),body.decode_s32(4))
	if size.x<1 or size.y<1 or body.size()!=16+size.x*size.y*4: return null
	return Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBA8,body.slice(16))

## Null with no failure: the last frame has been given.
func next() -> Image:
	var body := _call(NEXT,[],PackedByteArray())
	if body.is_empty(): return null
	duration = body.decode_s32(8)
	return _image(body)

func reset() -> bool:
	_call(RESET,[],PackedByteArray())
	return failure.is_empty()

static func read(path: String, data: PackedByteArray) -> PackedByteArray:
	if not data.is_empty(): return data
	var file := FileAccess.open(path,FileAccess.READ)
	return file.get_buffer(file.get_length()) if file and file.get_length()<=MAX_BYTES else PackedByteArray()

## Moving pictures and formats only this process opens. Ordinary stills are not touched.
static func _kind(path: String, data: PackedByteArray) -> String:
	var file: FileAccess = null
	var length := data.size()
	if data.is_empty():
		file = FileAccess.open(path,FileAccess.READ)
		if not file: return ""
		length = file.get_length()
	var at := func(offset: int, count: int) -> PackedByteArray:
		if not file: return data.slice(offset,offset+count)
		file.seek(offset)
		return file.get_buffer(count)
	var head: PackedByteArray = at.call(0,64)
	if head.size()<32: return ""
	if head[0]==0xff and head[1]==0xd8: return "insp" if length>1024 and at.call(length-32,32)==LENSES.to_ascii_buffer() else ""
	if head.slice(0,4)=="GIF8".to_ascii_buffer(): return "gif"
	if head.slice(0,4)=="RIFF".to_ascii_buffer() and head.slice(8,16)=="WEBPVP8X".to_ascii_buffer():
		return "webp" if head[20]&2 else ""
	if head.slice(4,8)=="ftyp".to_ascii_buffer():
		var brands := []
		for i in range(8,mini(64,int(head[3])),4):
			if i!=12: brands.append(head.slice(i,i+4).get_string_from_ascii())
		if "avif" in brands or "avis" in brands: return "avif"
		if brands.any(func(brand): return brand in HEIF_BRANDS): return "heif"
	if head.slice(0,4)==PackedByteArray([137,80,78,71]):
		var pos := 8
		for step in 4096:
			var chunk: PackedByteArray = at.call(pos,8)
			if chunk.size()<8: return ""
			var name := chunk.slice(4,8).get_string_from_ascii()
			if name=="acTL": return "apng"
			if name in ["IDAT","IEND"]: return ""
			pos += (chunk[0]<<24|chunk[1]<<16|chunk[2]<<8|chunk[3])+12
			if pos>=length: return ""
		return ""
	return "raw" if path.get_file().get_extension().to_lower() in RAW else ""

## The first frame and what the photo page needs to know about it, or nothing: then the usual loaders go on.
static func still(path: String, data: PackedByteArray, thumbnail := false, ahead := false) -> Dictionary:
	if not available(): return {}
	var kind := _kind(path,data)
	# Too large to be kept once decoded, and slow: the picture asked for next would wait for one nobody has turned to.
	if ahead and kind in ["raw","heif","avif"]: return {"later":true}
	# Windows reads the first frame of these without another process.
	if kind.is_empty() or (thumbnail and kind in ["gif","apng"]): return {}
	var bytes := read(path,data)
	if kind=="heif": return _heif(bytes,thumbnail)
	if kind=="insp": return _lenses(bytes,thumbnail)
	var codec := new()
	var edge := 1024 if thumbnail else (8192 if kind in ["avif","raw"] else MOTION_EDGE)
	var result := {}
	if codec.open(bytes,edge):
		var moving := int(codec.info.frames)>1 and kind!="raw"
		var wanted := edge if thumbnail else (MOTION_EDGE if moving else 8192)
		var side := maxi(codec.info.width,codec.info.height)
		if wanted==edge or side<=mini(edge,wanted) or codec.open(bytes,wanted):
			var image := codec.next()
			if image:
				var real := Vector2i(codec.info.width,codec.info.height)
				if (real.x<real.y)!=(image.get_width()<image.get_height()): real = Vector2i(real.y,real.x)
				result = {"image":image,"header":{"width":image.get_width(),"height":image.get_height(),"codec":"rgba","orientation":1,"panorama":false,
					"pc_width":real.x,"pc_height":real.y}}
				if moving and not thumbnail:
					result.header.merge({"animated":true,"animation_plays":codec.info.plays,"pc_motion":Source.new(path,data)})
	codec.close()
	return result

## An Insta360 photo of both lens circles as the panorama it stands for. Nothing when its lenses cannot be read: it is
## then shown as the picture it is.
static func _lenses(bytes: PackedByteArray, thumbnail: bool) -> Dictionary:
	if bytes.is_empty(): return {}
	var codec := new()
	var made := codec._call(INSV,[1024 if thumbnail else 8192,0],bytes)
	codec.close()
	var image := Image.new()
	if made.is_empty() or image.load_jpg_from_buffer(made)!=OK: return {}
	# A list names the photo's own size. The page must not: photo_full.gd would go and read that from the lens circles.
	var real: Dictionary = preload("res://scripts/image_info.gd").inspect_header(bytes.slice(0,1048576)) if thumbnail else {}
	return {"image":image,"header":{"width":image.get_width(),"height":image.get_height(),"codec":"rgba","orientation":1,"panorama":true,
		"pc_width":int(real.get("width",image.get_width())),"pc_height":int(real.get("height",image.get_height()))}}

## A spatial photo comes with both eyes side by side; its thumbnail is the left one. Nothing for a file it
## does not know: Windows may have a codec that does.
static func _heif(bytes: PackedByteArray, thumbnail: bool) -> Dictionary:
	if bytes.is_empty(): return {}
	var codec := new()
	var body := codec._call(HEIF,[1024 if thumbnail else MAX_EDGE,int(not thumbnail)],bytes)
	codec.close()
	var image := _image(body)
	if not image: return {}
	var header := {"width":image.get_width(),"height":image.get_height(),"codec":"rgba","orientation":1,"panorama":false,"heif":true,
		"pc_width":body.decode_u16(8)>>1,"pc_height":body.decode_u16(10)}
	if body[8]&1:
		header.native_stereo = true
		header.spatial_disparity = body.decode_s16(12)/10000.0
		var view := body.decode_u16(14)/100.0
		if view>0.0: header.spatial_metadata = {"horizontal_fov_degrees":view}
	return {"image":image,"header":header}

static func oversize(header: Dictionary) -> bool:
	var size := Vector2i(int(header.width),int(header.height))
	if available(): return maxi(size.x,size.y)>MAX_EDGE or size.x*size.y>MAX_AREA
	return maxi(size.x,size.y)>8192 or size.x*size.y>32*1024*1024

## The size a still gets within an edge and an area (fit() in photo/main.cpp).
static func fitted(size: Vector2i, edge: int, area: int) -> Vector2i:
	if size.x<1 or size.y<1: return Vector2i.ZERO
	return Vector2i(Vector2(size)*minf(1.0,minf(float(edge)/maxi(size.x,size.y),sqrt(float(area)/size.x/size.y))))

## A still as BC7 with all smaller levels: width, height, levels and one more number, then the blocks.
func pack(data: PackedByteArray, area: int) -> PackedByteArray:
	return _call(PACK,[MAX_EDGE,area],data)

## A still beyond what one texture should hold, shrunk while it is decoded.
static func fit(path: String, data: PackedByteArray, edge := MAX_EDGE) -> Image:
	if not available(): return null
	var bytes := read(path,data)
	if bytes.is_empty(): return null
	var codec := new()
	var image := _image(codec._call(FIT,[edge,MAX_AREA],bytes))
	codec.close()
	return image
