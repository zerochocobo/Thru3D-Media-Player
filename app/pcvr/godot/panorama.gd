extends RefCounted
## A region reader for the original PanoramaTiles planner. No intermediate
## RGBA files. A queued job carries its own path, dimensions and stamp.
const Info := preload("res://scripts/image_info.gd")
const Tiles := preload("res://scripts/panorama_tiles.gd")
var token := 0
var job := {}
var serial := 0
var report := {}

# Floating-point loaders allocate before returning Image. Validate both EXR
# windows and limit channel count, even for low-byte-count directory previews.
static func _bounded(size: Vector2i) -> bool:
	return size.x>0 and size.y>0 and size.x<=8192 and size.y<=8192 and size.x*size.y<=32000000

static func _float_size(data: PackedByteArray,exr: bool) -> Vector2i:
	var end := mini(data.size(),65536)
	if end<16: return Vector2i.ZERO
	if not exr:
		var header := data.slice(0,mini(end,8192)).get_string_from_ascii().replace("\r","")
		if not (header.begins_with("#?RADIANCE\n") or header.begins_with("#?RGBE\n")): return Vector2i.ZERO
		var match_size := RegEx.create_from_string("\\n\\n-Y ([0-9]{1,5}) \\+X ([0-9]{1,5})\\n").search(header)
		if not match_size: return Vector2i.ZERO
		var dimensions := Vector2i(int(match_size.get_string(2)),int(match_size.get_string(1)))
		return dimensions if _bounded(dimensions) else Vector2i.ZERO
	if data.decode_u32(0)!=20000630 or data.decode_u32(4)!=2: return Vector2i.ZERO
	var pos := 8
	var windows := {}
	var channels := 0
	while pos<end and data[pos]:
		var name_end := data.find(0,pos)
		if name_end<=pos or name_end>pos+31 or name_end>=end-1: return Vector2i.ZERO
		var name := data.slice(pos,name_end).get_string_from_ascii()
		var type_end := data.find(0,name_end+1)
		if type_end<=name_end+1 or type_end>name_end+32 or type_end+5>end: return Vector2i.ZERO
		var kind := data.slice(name_end+1,type_end).get_string_from_ascii()
		var count := data.decode_u32(type_end+1)
		pos = type_end+5
		if count>end-pos: return Vector2i.ZERO
		if name in ["dataWindow","displayWindow"]:
			if kind!="box2i" or count!=16 or windows.has(name): return Vector2i.ZERO
			var w := data.decode_s32(pos+8)-data.decode_s32(pos)+1
			var h := data.decode_s32(pos+12)-data.decode_s32(pos+4)+1
			if w<=0 or h<=0 or w>8192 or h>8192 or not _bounded(Vector2i(w,h)): return Vector2i.ZERO
			windows[name] = Vector2i(w,h)
		elif name=="channels":
			if kind!="chlist" or channels>0: return Vector2i.ZERO
			var c := pos
			while c<pos+count and data[c]:
				var split := data.find(0,c)
				if split<=c or split>c+31 or split+17>=pos+count: return Vector2i.ZERO
				c = split+17
				channels += 1
				if channels>4: return Vector2i.ZERO
			if c!=pos+count-1 or channels==0: return Vector2i.ZERO
		pos += count
	if pos>=end or channels==0 or windows.size()!=2: return Vector2i.ZERO
	return windows.dataWindow

static func extended(path: String,bytes: PackedByteArray) -> Image:
	if bytes.is_empty():
		var file := FileAccess.open(path,FileAccess.READ)
		if not file or file.get_length()>128*1024*1024: return null
		bytes = file.get_buffer(file.get_length())
	if bytes.is_empty(): return null
	var image := Image.new()
	if path.get_extension().to_lower() in ["exr","hdr","rgbe"] and not path.contains("://"):
		var size := _float_size(bytes,path.get_extension().to_lower()=="exr")
		if size==Vector2i.ZERO or image.load(path)!=OK or image.get_size()!=size: return null
		image.convert(Image.FORMAT_RGBA8)
		return image
	if not ClassDB.class_exists("PcvrStorage"): return null
	var result: Dictionary = ClassDB.instantiate("PcvrStorage").decode_photo(bytes)
	if result.is_empty(): return null
	return Image.create_from_data(result.width,result.height,false,Image.FORMAT_RGBA8,result.pixels)

static func eligible(path: String,header: Dictionary) -> bool:
	var size := Vector2i(header.width,header.height)
	return header.codec=="jpg" and path.is_absolute_path() and not path.contains("://") and size.x>=8192 and size.x<=32768 and size.x==2*size.y and int(header.get("orientation",1))==1 and Info.panorama_rect(header)==Vector4(0,0,1,1)

static func overview(path: String,size: Vector2i) -> Image:
	var pixels: PackedByteArray = ClassDB.instantiate("PcvrStorage").panorama(path,size,Rect2i(),4096)
	if pixels.size()!=4096*2048*4: return null
	return Image.create_from_data(4096,2048,false,Image.FORMAT_RGBA8,pixels)

func panorama_regions_open(path: String) -> int:
	if token>0: panorama_regions_close(token)
	var header := Info.read_header(path)
	if header.is_empty() or not eligible(path,header): return 0
	var stamp := str(ClassDB.instantiate("PcvrStorage").file_stamp(path))
	if stamp.is_empty(): return 0
	job = {"path":path,"size":Vector2i(header.width,header.height),"stamp":stamp}
	serial += 1
	token = serial
	report = {"state":"ready"}
	return token

func panorama_regions_request(session: int,column: int,row: int) -> bool:
	if session<=0 or session!=token or column<0 or row<0: return false
	var size: Vector2i = job.size
	if column>=ceili(size.x/float(Tiles.TILE)) or row>=ceili(size.y/float(Tiles.TILE)): return false
	var region := Tiles.core_rect(size,Vector2i(column,row)).grow(2).intersection(Rect2i(Vector2i.ZERO,size))
	report = {"state":"tile","column":column,"row":row,"x":region.position.x,"y":region.position.y,
		"width":region.size.x,"height":region.size.y,"path":str(token)}
	return true

func panorama_regions_status(session: int) -> String:
	return JSON.stringify(report if token>0 and session==token else {"state":"error"})

func panorama_regions_close(session: int) -> void:
	if token==session:
		job = {}
		report = {}
		token = 0

func decode_job(tile: Dictionary) -> Callable:
	var rect := Rect2i(int(tile.x),int(tile.y),int(tile.width),int(tile.height))
	return _decode.bind(job.duplicate(),rect)

static func _decode(source: Dictionary,area: Rect2i) -> Image:
	var storage = ClassDB.instantiate("PcvrStorage")
	if source.is_empty() or source.stamp!=storage.file_stamp(source.path): return null
	var data: PackedByteArray = storage.panorama(source.path,source.size,area,0)
	if data.size()!=area.get_area()*4 or source.stamp!=storage.file_stamp(source.path): return null
	var image := Image.create_from_data(area.size.x,area.size.y,false,Image.FORMAT_RGBA8,data)
	image.generate_mipmaps()
	return image
