extends RefCounted
## Static 3DGS assets. Both render paths share file and container validation.
## The editable CPU format is also the fallback without the native extension.
const Native := preload("res://scripts/model_viewer/gaussian_native.gd")
const WIDTH := 2048
const MAX_BYTES := 128 * 1024 * 1024
const EXTENSIONS := ["splat", "ply", "spz", "sog"]
const MAX_COUNT := 8_000_000
const MAX_ATLAS_PIXELS := 4096 * 2048
const BAD := "Could not read Gaussian splats"
const PROP_FULL := "Too many Gaussian splats in this scene. Put a Gaussian model away first."
const UNSUPPORTED := "Unsupported Gaussian splat format"
const SH_DC := 0.28209479177387814
const SPZ_MAGIC := 0x5053474e
const SPZ_MAX_INFLATED := 256 * 1024 * 1024
const SPZ_SH_DIM := [0, 3, 8, 15, 24]
const PACKED_FIELDS := ["packed_position", "packed_rotation", "packed_scale", "packed_color"]
const CHUNK_FIELDS := ["min_x", "min_y", "min_z", "max_x", "max_y", "max_z",
	"min_scale_x", "min_scale_y", "min_scale_z", "max_scale_x", "max_scale_y", "max_scale_z"]
const CHUNK_COLORS := ["min_r", "min_g", "min_b", "max_r", "max_g", "max_b"]
const PLY_FIELDS := ["x", "y", "z", "scale_0", "scale_1", "scale_2",
	"rot_0", "rot_1", "rot_2", "rot_3", "opacity", "f_dc_0", "f_dc_1", "f_dc_2"]
const SHARP_TABLES := ["element extrinsic 16", "property float extrinsic",
	"element intrinsic 9", "property float intrinsic", "element image_size 2", "property uint image_size",
	"element frame 2", "property int frame", "element disparity 2", "property float disparity"]
const PLY_WIDTHS := {"float": 4, "float32": 4, "double": 8, "float64": 8,
	"char": 1, "uchar": 1, "int8": 1, "uint8": 1, "short": 2, "ushort": 2,
	"int16": 2, "uint16": 2, "int": 4, "uint": 4, "int32": 4, "uint32": 4}

var _vertices := PackedVector3Array()
var _texels := PackedFloat32Array()
var _bounds := AABB()
var _used := 0
var _native: Native

static func budget(low_gpu: bool) -> int:
	if OS.get_name() != "Android": return 1_200_000
	return 120_000 if low_gpu else 300_000

## Two scans can differ only between the samples used by the mesh cache.
## Hash the private copy on the importing worker for both libraries.
static func identify(result: Dictionary) -> Dictionary:
	var path := str(result.get("path", ""))
	if path.get_extension().to_lower() in EXTENSIONS and FileAccess.get_size(path) <= MAX_BYTES:
		result["sha256"] = FileAccess.get_sha256(path)
	return result

static func source_id(path: String, digest: String = "") -> String:
	if FileAccess.get_size(path) > MAX_BYTES: return ""
	if digest.is_empty(): digest = FileAccess.get_sha256(path)
	return digest.to_lower().left(32) if digest.length() == 64 and digest.is_valid_hex_number() else ""

func read_for_viewer(path: String, low_gpu: bool) -> Dictionary:
	if Native.available(): return read_for_display(path, low_gpu)
	# The compatibility path decimates on import and cannot restore points later.
	var result := read(path, 1_200_000)
	if not result.has("error"): result["drawn"] = (result.points as PackedVector3Array).size()
	return result

func read_for_display(path: String, low_gpu: bool, prop_limit := 0, ground := false, remaining := -1) -> Dictionary:
	if Native.available():
		_native = Native.new()
		_native.configure(low_gpu, prop_limit, ground)
		_native.remaining = remaining
	var result := read(path, prop_limit if prop_limit > 0 else budget(low_gpu))
	if _native and _native.over_capacity: result = {"error": PROP_FULL}
	_native = null
	if not result.has("error") and not result.has("drawn"):
		result["drawn"] = (result.points as PackedVector3Array).size()
	return result

func read(path: String, budget: int) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() <= 0 or file.get_length() > MAX_BYTES:
		return {"error": BAD}
	var result: Dictionary
	match path.get_extension().to_lower():
		"ply": result = _ply(file, budget)
		"sog": result = _sog(file, path, budget)
		"splat": result = _splat(file, budget)
		"spz": result = _spz(file, budget)
		_: return {"error": UNSUPPORTED}
	return _finish_read(result)

## Preserve the trained axes. The generated viewer uses Godot coordinates,
## whereas saved .splat files use right/down/forward coordinates.
func from_scan(data: PackedByteArray) -> Dictionary:
	if data.size() < 20*32 or data.size() > 140000*32 or data.size()%32: return {}
	var count := int(data.size()/32.0)
	_reserve(count)
	var flip := Quaternion(1,0,0,0)
	for at in range(0,data.size(),32):
		var size := Vector3(data.decode_float(at+12),data.decode_float(at+16),data.decode_float(at+20))
		if not size.is_finite() or minf(size.x,minf(size.y,size.z))<=0: return {}
		var rotation := Quaternion(data[at+29]-128,data[at+30]-128,data[at+31]-128,data[at+28]-128)
		_add(Vector3(data.decode_float(at),-data.decode_float(at+4),-data.decode_float(at+8)),
			Vector3(log(size.x),log(size.y),log(size.z)),flip*rotation,float(data[at+27])/255.0,
			Vector3(data[at+24],data[at+25],data[at+26])/255.0)
	if _used != count: return {}
	var model := _finish_read({"count":count,"sampled":false})
	model.image.set_meta("scan_splat",data)
	return model

func _finish_read(result: Dictionary) -> Dictionary:
	if result.has("error"):
		return result
	if _native:
		return _native.finish(result)
	if _used == 0:
		return {"error": "Model has nothing to show"}
	# Give a single splat or a planar asset a usable grab box.
	_bounds.size = _bounds.size.max(Vector3.ONE * 0.001)
	var height := ceili(float(_used * 4) / WIDTH)
	_texels.resize(WIDTH * height * 4)
	_vertices.resize(_used)
	result.merge({"bounds": _bounds, "points": _vertices, "image":
		Image.create_from_data(WIDTH, height, false, Image.FORMAT_RGBAF, _texels.to_byte_array())})
	return result

func _reserve(count: int) -> void:
	_vertices.resize(count)
	_texels.resize(ceili(float(count * 4) / WIDTH) * WIDTH * 4)

func _add(position: Vector3, log_scale: Vector3, rotation: Quaternion, opacity: float, rgb: Vector3,
		image_variance: float = 0.0) -> void:
	if not position.is_finite() or not log_scale.is_finite() or not rotation.is_finite() or not rgb.is_finite() or not is_finite(opacity):
		return
	if opacity <= 0.00392 or position.abs().length_squared() > 1.0e12 or rotation.length_squared() < 1e-8:
		return
	var scale := Vector3(exp(clampf(log_scale.x, -18, 8)), exp(clampf(log_scale.y, -18, 8)), exp(clampf(log_scale.z, -18, 8)))
	var axes := Basis(rotation.normalized()).scaled_local(scale)
	var covariance := axes * axes.transposed()
	if image_variance > 0.0:
		var extra := image_variance * position.z * position.z
		covariance.x.x += extra
		covariance.y.y += extra
	if _used == 0:
		_bounds = AABB(position, Vector3.ZERO)
	else:
		_bounds = _bounds.expand(position)
	_vertices[_used] = position
	var offset := _used * 16
	_texels[offset] = position.x
	_texels[offset + 1] = position.y
	_texels[offset + 2] = position.z
	_texels[offset + 4] = covariance.x.x
	_texels[offset + 5] = covariance.x.y
	_texels[offset + 6] = covariance.x.z
	_texels[offset + 7] = covariance.y.y
	_texels[offset + 8] = covariance.y.z
	_texels[offset + 9] = covariance.z.z
	_texels[offset + 10] = opacity
	_texels[offset + 12] = clampf(rgb.x, 0.0, 1.0)
	_texels[offset + 13] = clampf(rgb.y, 0.0, 1.0)
	_texels[offset + 14] = clampf(rgb.z, 0.0, 1.0)
	_used += 1

func _ply(file: FileAccess, budget: int) -> Dictionary:
	var prefix := file.get_buffer(mini(file.get_length(), 65536))
	var line_end := 0
	var data_start := 0
	for i in prefix.size():
		if prefix[i] != 10:
			continue
		if prefix.slice(line_end, i).get_string_from_ascii().strip_edges() == "end_header":
			data_start = i + 1
			break
		line_end = i + 1
	if data_start == 0:
		return {"error": BAD}
	var header := prefix.slice(0, data_start).get_string_from_ascii().replace("\r", "").split("\n")
	if header[0] != "ply" or not "format binary_little_endian 1.0" in header:
		return {"error": UNSUPPORTED}
	var layout := _ply_layout(header)
	if layout.is_empty():
		return {"error": UNSUPPORTED}
	var vertex: Dictionary = layout.back()
	var count := int(vertex.count)
	var stride := int(vertex.stride)
	if count <= 0 or count > MAX_COUNT or count * stride > file.get_length() - data_start:
		return {"error": BAD}
	if layout.size() == 2:
		return _compressed_ply(file, data_start, layout[0], vertex, budget)
	var offsets := _ply_offsets(vertex.properties, PLY_FIELDS, ["float", "float32"])
	if offsets.is_empty():
		return {"error": UNSUPPORTED}
	var take := mini(count, budget)
	var grid := Vector2i.ZERO
	var side := roundi(sqrt(count * 0.5))
	var camera := Vector2.ZERO
	if 2 * side * side == count:
		camera = _sharp_span(header, file, data_start + count * stride, count)
	if _native:
		if not _native.records(file, data_start, count, stride, offsets, PackedByteArray(), 0, camera):
			return {"error": BAD}
		return {"count": count}
	var log_growth := Vector3.ZERO
	var variance := 0.0
	if take < count and take >= 2 and camera != Vector2.ZERO:
		# Equal area per sample in the source camera. Never repeat a row or column.
		var per_layer := take / 2
		var columns := clampi(roundi(sqrt(per_layer * camera.x / camera.y)),
			ceili(float(per_layer) / side), mini(side, per_layer))
		grid = Vector2i(columns, per_layer / columns)
		take = 2 * grid.x * grid.y
		# Grow the trained ellipsoid by the cube root of the reduction.
		# Cover fine detail with an additional image-plane footprint at its
		# own depth. Scaling every axis by the full grid pitch blurs edges.
		log_growth = Vector3.ONE * (log(float(count) / take) / 3.0)
		variance = 0.4 * camera.x * camera.y * (1.0 / take - 1.0 / count)
	_reserve(take)
	var chunk := PackedByteArray()
	var chunk_start := 0
	for i in take:
		var index := _sharp_pick(i, grid, side) if grid.x > 0 else _pick(i, take, count)
		var offset := index * stride
		if offset + stride > chunk_start + chunk.size():
			chunk_start = offset
			file.seek(data_start + offset)
			chunk = file.get_buffer(mini(count * stride - offset, maxi(stride, 1024 * 1024)))
		var at := offset - chunk_start
		if at + stride > chunk.size():
			return {"error": BAD}
		_add(Vector3(chunk.decode_float(at + offsets[0]), chunk.decode_float(at + offsets[1]), chunk.decode_float(at + offsets[2])),
			Vector3(chunk.decode_float(at + offsets[3]), chunk.decode_float(at + offsets[4]), chunk.decode_float(at + offsets[5])) + log_growth,
			Quaternion(chunk.decode_float(at + offsets[7]), chunk.decode_float(at + offsets[8]), chunk.decode_float(at + offsets[9]), chunk.decode_float(at + offsets[6])),
			1.0 / (1.0 + exp(-chunk.decode_float(at + offsets[10]))),
			Vector3.ONE * 0.5 + Vector3(chunk.decode_float(at + offsets[11]), chunk.decode_float(at + offsets[12]), chunk.decode_float(at + offsets[13])) * SH_DC,
			variance)
	return {"count": count, "sampled": take < count, "sharp_sampled": grid.x > 0, "sharp_camera": camera != Vector2.ZERO}

## SHARP writes two consecutive square grids. Offset the second by half
## a cell along each axis to keep both depth layers without repeating a stripe.
static func _sharp_pick(i: int, grid: Vector2i, side: int) -> int:
	var layer := int(i >= grid.x * grid.y)
	var phase := 0.25 + layer * 0.5
	var x := int((i % grid.x + phase) * side / grid.x)
	var y := int(((i / grid.x) % grid.y + phase) * side / grid.y)
	return (layer * side + y) * side + x

## Angular width and height at unit depth, only for a single camera-space frame.
## Optional or damaged metadata must not prevent ordinary PLY loading.
static func _sharp_span(header: PackedStringArray, file: FileAccess, start: int, count: int) -> Vector2:
	const BYTES := (16 + 9 + 2 + 2 + 2) * 4
	if file.get_length() - start < BYTES:
		return Vector2.ZERO
	var matched := 0
	for line in header:
		var words := line.replace("\t", " ").split(" ", false)
		if words.is_empty() or words[0] not in ["element", "property"]: continue
		if words.size() != 3: return Vector2.ZERO
		if matched == 0 and (words[0] == "property" or words[1] == "vertex"): continue
		if " ".join(words) != SHARP_TABLES[matched]: return Vector2.ZERO
		matched += 1
		if matched == SHARP_TABLES.size(): break
	if matched != SHARP_TABLES.size(): return Vector2.ZERO
	file.seek(start)
	var meta := file.get_buffer(BYTES)
	if meta.size() != BYTES or meta.decode_u32(108) != 1 or meta.decode_u32(112) != count:
		return Vector2.ZERO
	for i in 16:
		if meta.decode_float(4 * i) != float(i % 5 == 0): return Vector2.ZERO
	var focal := Vector2(meta.decode_float(64), meta.decode_float(80))
	if not focal.is_finite() or focal.x <= 0 or focal.y <= 0: return Vector2.ZERO
	var span := Vector2(meta.decode_u32(100), meta.decode_u32(104)) / focal
	if not span.is_finite() or span.x <= 0 or span.y <= 0 or maxf(span.x, span.y) > 8.0:
		return Vector2.ZERO
	return span

## Only the fixed-width tables leading up to the vertex data are needed.
## Ordinary Gaussian PLY files may have additional elements after vertices.
static func _ply_layout(header: PackedStringArray) -> Array[Dictionary]:
	var layout: Array[Dictionary] = []
	for line in header:
		var words := line.replace("\t", " ").split(" ", false)
		if words.size() == 3 and words[0] == "element":
			if not layout.is_empty() and layout.back().name == "vertex":
				break
			if words[1] != "vertex" and (words[1] != "chunk" or not layout.is_empty()):
				return []
			layout.append({"name": words[1], "count": int(words[2]) if words[2].is_valid_int() else 0, "stride": 0, "properties": {}})
		elif not layout.is_empty() and not words.is_empty() and words[0] == "property":
			var element: Dictionary = layout.back()
			var properties: Dictionary = element.properties
			if words.size() != 3 or not PLY_WIDTHS.has(words[1]) or properties.has(words[2]):
				return []
			properties[words[2]] = [element.stride, words[1]]
			element.stride += int(PLY_WIDTHS[words[1]])
	return layout if not layout.is_empty() and layout.back().name == "vertex" else []

static func _ply_offsets(properties: Dictionary, required: Array, types: Array) -> PackedInt32Array:
	var offsets := PackedInt32Array()
	for name in required:
		if not properties.has(name) or properties[name][1] not in types:
			return PackedInt32Array()
		offsets.append(properties[name][0])
	return offsets

func _compressed_ply(file: FileAccess, start: int, chunks: Dictionary, vertices: Dictionary, budget: int) -> Dictionary:
	# PlayCanvas compressed PLY stores 256 splats per block of quantization ranges.
	var count := int(vertices.count)
	var stride := int(vertices.stride)
	var mapping := _ply_offsets(vertices.properties, PACKED_FIELDS, ["uint", "uint32"])
	var ranges := _ply_offsets(chunks.properties, CHUNK_FIELDS, ["float", "float32"])
	var colors := _ply_offsets(chunks.properties, CHUNK_COLORS, ["float", "float32"])
	var has_colors := CHUNK_COLORS.any(func(name: String) -> bool: return chunks.properties.has(name))
	if mapping.is_empty() or ranges.is_empty() or (has_colors and colors.is_empty()):
		return {"error": UNSUPPORTED}
	if int(chunks.count) != ceili(float(count) / 256.0):
		return {"error": BAD}
	var table_bytes := int(chunks.count) * int(chunks.stride)
	if table_bytes > 8 * 1024 * 1024 or start + table_bytes + count * stride > file.get_length():
		return {"error": BAD}
	file.seek(start)
	var table := file.get_buffer(table_bytes)
	if table.size() != table_bytes:
		return {"error": BAD}
	start += table_bytes
	if _native:
		mapping.append_array(ranges)
		mapping.append_array(colors)
		if not _native.records(file, start, count, stride, mapping, table, int(chunks.stride)):
			return {"error": BAD}
		return {"count": count}
	var take := mini(count, budget)
	_reserve(take)
	var chunk := PackedByteArray()
	var chunk_start := 0
	var current_group := -1
	var min_pos := Vector3.ZERO
	var max_pos := Vector3.ZERO
	var min_scale := Vector3.ZERO
	var max_scale := Vector3.ZERO
	var min_rgb := Vector3.ZERO
	var max_rgb := Vector3.ONE
	for i in take:
		var index := _pick(i, take, count)
		var group := index >> 8
		if group != current_group:
			current_group = group
			var base := group * int(chunks.stride)
			min_pos = _ply_vec3(table, base, ranges, 0)
			max_pos = _ply_vec3(table, base, ranges, 3)
			min_scale = _ply_vec3(table, base, ranges, 6)
			max_scale = _ply_vec3(table, base, ranges, 9)
			if has_colors:
				min_rgb = _ply_vec3(table, base, colors, 0)
				max_rgb = _ply_vec3(table, base, colors, 3)
		var offset := index * stride
		if offset + stride > chunk_start + chunk.size():
			chunk_start = offset
			file.seek(start + offset)
			chunk = file.get_buffer(mini(count * stride - offset, maxi(stride, 1024 * 1024)))
		var at := offset - chunk_start
		if at + stride > chunk.size():
			return {"error": BAD}
		var packed := chunk.decode_u32(at + mapping[1])
		var a := (float((packed >> 20) & 1023) / 1023.0 - 0.5) * sqrt(2.0)
		var b := (float((packed >> 10) & 1023) / 1023.0 - 0.5) * sqrt(2.0)
		var c := (float(packed & 1023) / 1023.0 - 0.5) * sqrt(2.0)
		var rgba := chunk.decode_u32(at + mapping[3])
		var rgb := Vector3(rgba >> 24, (rgba >> 16) & 255, (rgba >> 8) & 255) / 255.0
		_add(min_pos + (max_pos - min_pos) * _unpack_111011(chunk.decode_u32(at + mapping[0])),
			min_scale + (max_scale - min_scale) * _unpack_111011(chunk.decode_u32(at + mapping[2])),
			_quaternion_wxyz(a, b, c, packed >> 30), float(rgba & 255) / 255.0, min_rgb + (max_rgb - min_rgb) * rgb)
	return {"count": count, "sampled": take < count}

static func _ply_vec3(data: PackedByteArray, base: int, offsets: PackedInt32Array, start: int) -> Vector3:
	return Vector3(data.decode_float(base + offsets[start]), data.decode_float(base + offsets[start + 1]),
		data.decode_float(base + offsets[start + 2]))

static func _unpack_111011(value: int) -> Vector3:
	return Vector3(float(value >> 21) / 2047.0, float((value >> 11) & 1023) / 1023.0, float(value & 2047) / 2047.0)

func _splat(file: FileAccess, budget: int) -> Dictionary:
	# Antimatter15/SuperSplat: headerless 32-byte records, linear scales, RGBA, WXYZ.
	const STRIDE := 32
	const BLOCK := 1024 * 1024
	var length := file.get_length()
	if length % STRIDE != 0:
		return {"error": BAD}
	var count := int(float(length) / STRIDE)
	if _native:
		if not _native.records(file, 0, count, STRIDE): return {"error": BAD}
		return {"count": count}
	var take := mini(count, budget)
	_reserve(take)
	var block := PackedByteArray()
	var block_start := -BLOCK
	for i in take:
		var offset := _pick(i, take, count) * STRIDE
		if offset >= block_start + block.size():
			block_start = offset
			file.seek(offset)
			block = file.get_buffer(mini(BLOCK, length - offset))
		var at := offset - block_start
		if at + STRIDE > block.size():
			return {"error": BAD}
		var size := Vector3(block.decode_float(at + 12), block.decode_float(at + 16), block.decode_float(at + 20))
		if not size.is_finite() or size.x <= 0.0 or size.y <= 0.0 or size.z <= 0.0:
			continue
		_add(Vector3(block.decode_float(at), block.decode_float(at + 4), block.decode_float(at + 8)),
			Vector3(log(size.x), log(size.y), log(size.z)),
			Quaternion(block[at + 29] - 128, block[at + 30] - 128, block[at + 31] - 128, block[at + 28] - 128),
			float(block[at + 27]) / 255.0, Vector3(block[at + 24], block[at + 25], block[at + 26]) / 255.0)
	return {"count": count, "sampled": take < count}

func _spz(file: FileAccess, budget: int) -> Dictionary:
	# Niantic SPZ v1–3 use one gzip member. V4 uses independent Zstd streams.
	var header := file.get_buffer(32)
	if header.size() < 18:
		return {"error": BAD}
	var gzip := header[0] == 0x1f and header[1] == 0x8b
	var inflated := PackedByteArray()
	if gzip:
		var file_size := file.get_length()
		file.seek(file_size - 4)
		var bytes := file.get_32()
		if bytes < 16 or bytes > SPZ_MAX_INFLATED:
			return {"error": BAD}
		file.seek(0)
		inflated = file.get_buffer(file_size).decompress_dynamic(bytes, FileAccess.COMPRESSION_GZIP)
		if inflated.size() != bytes:
			return {"error": BAD}
		header = inflated
	if header.decode_u32(0) != SPZ_MAGIC:
		return {"error": BAD}
	var version := header.decode_u32(4)
	if (gzip and (version < 1 or version > 3)) or (not gzip and version != 4):
		return {"error": UNSUPPORTED}
	var count := header.decode_u32(8)
	var degree := int(header[12])
	var fractional := int(header[13])
	if count < 1 or count > MAX_COUNT or degree >= SPZ_SH_DIM.size() or fractional > 30:
		return {"error": BAD}
	if _native and not _native.fits_pool(count): return {"error": PROP_FULL}
	var point_bytes := 6 if version == 1 else 9
	var rotation_bytes := 3 if version < 3 else 4
	var widths := [point_bytes, 1, 3, 3, rotation_bytes]
	if degree > 0:
		widths.append(int(SPZ_SH_DIM[degree]) * 3)
	var streams: Array[PackedByteArray] = []
	var offsets := PackedInt64Array()
	if gzip:
		var offset := 16
		for width: int in widths:
			streams.append(inflated)
			offsets.append(offset)
			offset += count * width
		if offset > inflated.size():
			return {"error": BAD}
	else:
		streams = _spz_zstd(file, header, widths, count)
		if streams.is_empty():
			return {"error": BAD}
		offsets.resize(5)
	if _native:
		if not _native.begin(count) or not _native.cloud.call(&"add_spz", version, fractional,
				streams[0], streams[1], streams[2], streams[3], streams[4], offsets.to_byte_array()):
			return {"error": BAD}
		return {"count": count, "spz": true}
	var coordinates: PackedByteArray = streams[0]
	var alphas: PackedByteArray = streams[1]
	var colors: PackedByteArray = streams[2]
	var sizes: PackedByteArray = streams[3]
	var rotations: PackedByteArray = streams[4]
	var units := 1.0 / float(1 << fractional)
	var take := mini(count, budget)
	_reserve(take)
	for i in take:
		var index := _pick(i, take, count)
		var p := offsets[0] + index * point_bytes
		var rgb := offsets[2] + index * 3
		var scale := offsets[3] + index * 3
		var q := offsets[4] + index * rotation_bytes
		var point: Vector3
		if version == 1:
			point = Vector3(coordinates.decode_half(p), coordinates.decode_half(p + 2), coordinates.decode_half(p + 4))
		else:
			point = Vector3(_spz_i24(coordinates, p), _spz_i24(coordinates, p + 3), _spz_i24(coordinates, p + 6)) * units
		var rotation := _spz_rotation(rotations, q, rotation_bytes)
		_add(point,
			Vector3(sizes[scale], sizes[scale + 1], sizes[scale + 2]) / 16.0 - Vector3.ONE * 10.0,
			rotation, float(alphas[offsets[1] + index]) / 255.0,
			Vector3.ONE * 0.5 + (Vector3(colors[rgb], colors[rgb + 1], colors[rgb + 2]) / 255.0 - Vector3.ONE * 0.5) * (SH_DC / 0.15))
	# SPZ normally uses Right-Up-Back. Some exporters preserve an untagged PLY
	# camera frame. A volume including the camera's +Z sight line and entirely
	# in front of that camera is treated as a forward-facing PLY-style scan.
	var camera_frame := (_bounds.position.z > 0.0 and _bounds.position.x <= 0.0 and _bounds.end.x >= 0.0
		and _bounds.position.y <= 0.0 and _bounds.end.y >= 0.0)
	return {"count": count, "sampled": take < count, "camera_frame": camera_frame}

static func _spz_zstd(file: FileAccess, header: PackedByteArray, widths: Array, count: int) -> Array[PackedByteArray]:
	if header.size() < 32 or int(header[15]) != widths.size():
		return []
	var toc_at := header.decode_u32(16)
	var payload_at := toc_at + widths.size() * 16
	var length := file.get_length()
	if toc_at < 32 or payload_at >= length:
		return []
	file.seek(toc_at)
	var toc := file.get_buffer(widths.size() * 16)
	var streams: Array[PackedByteArray] = []
	for i in widths.size():
		var stored := toc.decode_u64(i * 16)
		var expected := int(widths[i]) * count
		if stored <= 0 or stored > length - payload_at or toc.decode_u64(i * 16 + 8) != expected:
			return []
		# The viewer uses only the base colour, so higher-order SH need not inflate.
		if i < 5:
			file.seek(payload_at)
			var decoded := file.get_buffer(stored).decompress(expected, FileAccess.COMPRESSION_ZSTD)
			if decoded.size() != expected:
				return []
			streams.append(decoded)
		payload_at += stored
	return streams if payload_at == length else []

static func _spz_i24(data: PackedByteArray, offset: int) -> int:
	var value := int(data[offset]) | (int(data[offset + 1]) << 8) | (int(data[offset + 2]) << 16)
	return value - 0x1000000 if value & 0x800000 else value

static func _spz_rotation(data: PackedByteArray, offset: int, width: int) -> Quaternion:
	if width == 3:
		var xyz := Vector3(data[offset], data[offset + 1], data[offset + 2]) / 127.5 - Vector3.ONE
		return Quaternion(xyz.x, xyz.y, xyz.z, sqrt(maxf(0.0, 1.0 - xyz.length_squared())))
	var bits := data.decode_u32(offset)
	var omitted := bits >> 30
	var q := Vector4.ZERO
	var length_squared := 0.0
	for axis in range(3, -1, -1):
		if axis == omitted:
			continue
		var magnitude := float(bits & 511) * (sqrt(0.5) / 511.0)
		q[axis] = -magnitude if bits & 512 else magnitude
		length_squared += magnitude * magnitude
		bits >>= 10
	q[omitted] = sqrt(maxf(0.0, 1.0 - length_squared))
	return Quaternion(q.x, q.y, q.z, q.w)

func _sog(file: FileAccess, path: String, budget: int) -> Dictionary:
	var members := _zip_sizes(file)
	var meta_size := int(members.get("meta.json", 0))
	if meta_size <= 0 or meta_size > 262144:
		return {"error": BAD}
	var zip := ZIPReader.new()
	if zip.open(path) != OK:
		return {"error": BAD}
	var metadata: Variant = JSON.parse_string(zip.read_file("meta.json").get_string_from_utf8())
	if not metadata is Dictionary:
		return {"error": BAD}
	var version: Variant = metadata.get("version")
	if not _numbers([version], 1) or (float(version) != 2.0 and float(version) != 3.0):
		return {"error": UNSUPPORTED}
	var count_value: Variant = metadata.get("count")
	if not _numbers([count_value], 1) or count_value < 1 or count_value > MAX_COUNT or count_value != floorf(count_value):
		return {"error": BAD}
	var count := int(count_value)
	if _native and not _native.fits_pool(count):
		zip.close()
		return {"error": PROP_FULL}
	var images: Array[PackedByteArray] = []
	var dims := Vector2i.ZERO
	for key in ["means", "scales", "quats", "sh0"]:
		var block: Variant = metadata.get(key)
		if not block is Dictionary:
			return {"error": BAD}
		var files: Variant = block.get("files")
		if not files is Array or files.size() != (2 if key == "means" else 1):
			return {"error": BAD}
		for name in files:
			if not name is String or int(members.get(name, 0)) <= 0:
				return {"error": BAD}
			var bytes := zip.read_file(name)
			var size := _webp_size(bytes)
			if size.x <= 0 or size.y <= 0 or size.x > 4096 or size.y > 4096 or size.x * size.y > MAX_ATLAS_PIXELS:
				return {"error": BAD}
			if dims == Vector2i.ZERO:
				dims = size
			if size != dims:
				return {"error": BAD}
			var image := Image.new()
			if image.load_webp_from_buffer(bytes) != OK or image.get_size() != dims:
				return {"error": BAD}
			image.convert(Image.FORMAT_RGBA8)
			images.append(image.get_data())
	zip.close()
	var lo: Variant = metadata.means.get("mins")
	var hi: Variant = metadata.means.get("maxs")
	var scale_book: Variant = metadata.scales.get("codebook")
	var color_book: Variant = metadata.sh0.get("codebook")
	if count > dims.x * dims.y or not _numbers(lo, 3) or not _numbers(hi, 3) or not _numbers(scale_book, 256) or not _numbers(color_book, 256):
		return {"error": BAD}
	if _native:
		var info := PackedFloat32Array(lo + hi + scale_book + color_book)
		if not _native.begin(count) or not _native.cloud.call(&"add_sog", int(version), info.to_byte_array(),
				images[0], images[1], images[2], images[3], images[4]):
			return {"error": BAD}
		return {"count": count, "sog3": int(version) == 3}
	var take := mini(count, budget)
	_reserve(take)
	var lower: PackedByteArray = images[0]
	var upper: PackedByteArray = images[1]
	var sizes: PackedByteArray = images[2]
	var quats: PackedByteArray = images[3]
	var colors: PackedByteArray = images[4]
	for i in take:
		var at := _pick(i, take, count) * 4
		var point := Vector3(_unlog(lo[0], hi[0], lower[at], upper[at]),
			_unlog(lo[1], hi[1], lower[at + 1], upper[at + 1]), _unlog(lo[2], hi[2], lower[at + 2], upper[at + 2]))
		var rotation: Quaternion
		var opacity: float
		if int(version) == 2:
			var mode := int(quats[at + 3]) - 252
			if mode < 0 or mode > 3:
				return {"error": BAD}
			rotation = _smallest_three(quats, at, mode)
			opacity = float(colors[at + 3]) / 255.0
		else:
			var axis := (Vector3(quats[at], quats[at + 1], quats[at + 2]) - Vector3.ONE * 128.0) / 127.0
			var radius := axis.length()
			rotation = Quaternion(axis / radius, PI * radius) if radius > 0.0 else Quaternion.IDENTITY
			opacity = pow(float(colors[at + 3]) / 204.0, 2.0)
		_add(point, Vector3(scale_book[sizes[at]], scale_book[sizes[at + 1]], scale_book[sizes[at + 2]]),
			rotation, opacity, Vector3.ONE * 0.5 + Vector3(color_book[colors[at]], color_book[colors[at + 1]], color_book[colors[at + 2]]) * SH_DC)
	return {"count": count, "sampled": take < count}

static func _pick(index: int, take: int, count: int) -> int:
	if take == count:
		return index
	var start := int(float(index) * count / take)
	var end := int(float(index + 1) * count / take)
	# Jitter within each bucket so an ordered camera grid cannot produce stripes.
	return start + ((index * 1664525 + 1013904223) >> 16) % (end - start)

static func _numbers(values: Variant, length: int) -> bool:
	return values is Array and values.size() == length and values.all(func(v: Variant) -> bool:
		return (v is float or v is int) and is_finite(v))

static func _unlog(low: float, high: float, lsb: int, msb: int) -> float:
	var value := lerpf(low, high, float((msb << 8) | lsb) / 65535.0)
	return signf(value) * (exp(absf(value)) - 1.0)

static func _smallest_three(bytes: PackedByteArray, at: int, mode: int) -> Quaternion:
	# GDGS's MIT-licensed SOG v2 decoder and the PlayCanvas format use WXYZ.
	var a := (float(bytes[at]) / 255.0 - 0.5) * sqrt(2.0)
	var b := (float(bytes[at + 1]) / 255.0 - 0.5) * sqrt(2.0)
	var c := (float(bytes[at + 2]) / 255.0 - 0.5) * sqrt(2.0)
	return _quaternion_wxyz(a, b, c, mode)

static func _quaternion_wxyz(a: float, b: float, c: float, mode: int) -> Quaternion:
	var omitted := sqrt(maxf(0.0, 1.0 - a * a - b * b - c * c))
	match mode:
		0: return Quaternion(a, b, c, omitted)
		1: return Quaternion(omitted, b, c, a)
		2: return Quaternion(b, omitted, c, a)
		_: return Quaternion(b, c, omitted, a)

## Check inflated sizes before handing a member to ZIPReader. Accept ordinary
## single-disk ZIP containers, with no external member paths or ZIP64 required.
static func _zip_sizes(file: FileAccess) -> Dictionary:
	var length := file.get_length()
	var tail_size := mini(65557, length)
	file.seek(length - tail_size)
	var tail := file.get_buffer(tail_size)
	for end in range(tail.size() - 22, -1, -1):
		if tail.decode_u32(end) != 0x06054b50 or end + 22 + tail.decode_u16(end + 20) != tail.size():
			continue
		var entries := tail.decode_u16(end + 10)
		var size := tail.decode_u32(end + 12)
		var start := tail.decode_u32(end + 16)
		if tail.decode_u32(end + 4) != 0 or entries != tail.decode_u16(end + 8) or entries > 128 or size > 65536 or start + size > length - tail_size + end:
			return {}
		file.seek(start)
		var directory := file.get_buffer(size)
		var result := {}
		var offset := 0
		var total := 0
		for i in entries:
			if offset + 46 > directory.size() or directory.decode_u32(offset) != 0x02014b50:
				return {}
			var inflated := directory.decode_u32(offset + 24)
			var name_length := directory.decode_u16(offset + 28)
			var entry_end := offset + 46 + name_length + directory.decode_u16(offset + 30) + directory.decode_u16(offset + 32)
			total += inflated
			if entry_end > directory.size() or total > MAX_BYTES or inflated > 32 * 1024 * 1024:
				return {}
			var name := directory.slice(offset + 46, offset + 46 + name_length).get_string_from_utf8()
			if name.is_empty() or name != name.get_file() or result.has(name):
				return {}
			result[name] = inflated
			offset = entry_end
		return result
	return {}

static func _webp_size(bytes: PackedByteArray) -> Vector2i:
	if bytes.size() < 25 or bytes.decode_u32(0) != 0x46464952 or bytes.decode_u32(8) != 0x50424557:
		return Vector2i.ZERO
	match bytes.decode_u32(12):
		0x4c385056: # VP8L
			if bytes[20] != 0x2f:
				return Vector2i.ZERO
			var bits := bytes.decode_u32(21)
			return Vector2i((bits & 16383) + 1, ((bits >> 14) & 16383) + 1)
		0x58385056: # VP8X
			if bytes.size() >= 30:
				return Vector2i(1 + bytes[24] + (bytes[25] << 8) + (bytes[26] << 16), 1 + bytes[27] + (bytes[28] << 8) + (bytes[29] << 16))
	return Vector2i.ZERO
