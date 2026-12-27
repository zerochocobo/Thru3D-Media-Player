extends RefCounted
## Read bounded headers before decoding. Dimensions never imply stereo or spherical projection.
const EXTENSIONS := ["jpg", "jpeg", "png", "webp", "heic", "heif", "tif", "tiff", "hdr", "rgbe", "exr", "avif", "avifs", "apng", "gif", "dng", "cr2", "cr3", "nef", "nrw", "arw", "raf", "rw2", "orf", "pef", "srw", "insp"]
static func is_image(uri: String, title: String = "") -> bool:
	if uri.begins_with("medialib://") and uri.trim_prefix("medialib://").get_slice("/", 1) == "photo": return true
	return title.get_extension().to_lower() in EXTENSIONS or preload("res://scripts/media_uri.gd").filename(uri).get_extension().to_lower() in EXTENSIONS

static func _u16(bytes: PackedByteArray, offset: int, little: bool = false) -> int:
	if offset < 0 or offset + 2 > bytes.size(): return 0
	return bytes[offset] | (bytes[offset + 1] << 8) if little else (bytes[offset] << 8) | bytes[offset + 1]

static func _u32(bytes: PackedByteArray, offset: int, little: bool = false) -> int:
	if offset < 0 or offset + 4 > bytes.size(): return 0
	return _u16(bytes, offset, true) | (_u16(bytes, offset + 2, true) << 16) if little else (_u16(bytes, offset) << 16) | _u16(bytes, offset + 2)

static func read_header(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 256 * 1024 * 1024: return {}
	var raw := preload("res://scripts/raw_image.gd").header(file.get_buffer(16), file.get_length())
	if not raw.is_empty(): return raw
	file.seek(0)
	return inspect_header(file.get_buffer(mini(file.get_length(), 1024 * 1024)))

static func inspect_header(b: PackedByteArray) -> Dictionary:
	if b.size() < 30: return {}
	var info := {"width": 0, "height": 0, "orientation": 1, "panorama": false}
	if b[0] == 0x89 and b.slice(1, 4).get_string_from_ascii() == "PNG":
		info["codec"] = "png"
		info.width = _u32(b, 16); info.height = _u32(b, 20)
	elif b.slice(0, 4).get_string_from_ascii() == "RIFF" and b.slice(8, 12).get_string_from_ascii() == "WEBP":
		info["codec"] = "webp"
		var format := b.slice(12, 16).get_string_from_ascii()
		if format == "VP8X":
			info.width = 1 + b[24] + (b[25] << 8) + (b[26] << 16)
			info.height = 1 + b[27] + (b[28] << 8) + (b[29] << 16)
		elif format == "VP8L" and b[20] == 0x2f:
			info.width = 1 + b[21] + ((b[22] & 63) << 8)
			info.height = 1 + (b[22] >> 6) + (b[23] << 2) + ((b[24] & 15) << 10)
		elif format == "VP8 " and b[23] == 0x9d and b[24] == 1 and b[25] == 0x2a:
			info.width = _u16(b, 26, true) & 0x3fff; info.height = _u16(b, 28, true) & 0x3fff
	elif b[0] == 0xff and b[1] == 0xd8:
		info["codec"] = "jpg"
		var at := 2
		while at + 4 < b.size():
			if b[at] != 0xff: break
			while at < b.size() and b[at] == 0xff: at += 1
			if at >= b.size(): break
			var marker := int(b[at]); at += 1
			if marker in [0xda, 0xd9]: break
			var length := _u16(b, at)
			if length < 2 or at + length > b.size(): break
			if marker in [0xc0, 0xc1, 0xc2] and length >= 8:
				info.height = _u16(b, at + 3); info.width = _u16(b, at + 5)
				# Even a small region of a progressive JPEG can require the decoder to
				# retain the DCT coefficients of every component across the whole image.
				if marker == 0xc2:
					var components := int(b[at + 7])
					var blocks := 0; var max_h := 1; var max_v := 1
					if components in range(1, 5) and length >= 8 + 3 * components:
						for i in components:
							var sampling := int(b[at + 9 + i * 3])
							var h := sampling >> 4; var v := sampling & 15
							blocks += h * v; max_h = maxi(max_h, h); max_v = maxi(max_v, v)
					info["jpeg_coefficient_bytes"] = ceili(float(info.width) / (8 * max_h)) * ceili(float(info.height) / (8 * max_v)) * blocks * 128
			if marker == 0xe1 and length >= 16 and b.slice(at + 2, at + 6).get_string_from_ascii() == "Exif":
				var tiff := at + 8
				var little := b[tiff] == 0x49
				var table := tiff + _u32(b, tiff + 4, little)
				if table >= tiff and table + 2 < at + length:
					for index in mini(_u16(b, table, little), 256):
						var entry := table + 2 + index * 12
						if entry + 12 > at + length: break
						if _u16(b, entry, little) == 0x112 and _u16(b, entry + 2, little) == 3 and _u32(b, entry + 4, little) == 1:
							info.orientation = _u16(b, entry + 8, little)
			if marker == 0xe1 and length > 7 and _u32(b, at + 2) == 0x68747470 and b[at + 6] == 58:
				var segment := b.slice(at + 2, at + length)
				var separator := segment.find(0)
				var xml := segment.slice(separator + 1).get_string_from_utf8() if separator >= 0 else ""
				if xml.contains('GPano:ProjectionType="equirectangular"') or xml.contains('<GPano:ProjectionType>equirectangular</GPano:ProjectionType>'):
					info.panorama = true
				for key in ["FullPanoWidthPixels", "FullPanoHeightPixels", "CroppedAreaImageWidthPixels", "CroppedAreaImageHeightPixels", "CroppedAreaLeftPixels", "CroppedAreaTopPixels"]:
					var match := RegEx.create_from_string('GPano:' + key + '(?:="|>)([0-9]+)').search(xml)
					if match: info[key] = int(match.get_string(1))
			at += length
	return info if info.width > 0 and info.height > 0 else {}

static func orient(image: Image, orientation: int) -> void:
	match orientation:
		2: image.flip_x()
		3: image.rotate_180()
		4: image.flip_y()
		5: image.rotate_90(CLOCKWISE); image.flip_x()
		6: image.rotate_90(CLOCKWISE)
		7: image.rotate_90(CLOCKWISE); image.flip_y()
		8: image.rotate_90(COUNTERCLOCKWISE)

static func panorama_rect(info: Dictionary) -> Vector4:
	var full := Vector2(float(info.get("FullPanoWidthPixels", 0)), float(info.get("FullPanoHeightPixels", 0)))
	var size := Vector2(float(info.get("CroppedAreaImageWidthPixels", 0)), float(info.get("CroppedAreaImageHeightPixels", 0)))
	var offset := Vector2(float(info.get("CroppedAreaLeftPixels", 0)), float(info.get("CroppedAreaTopPixels", 0)))
	if full.x > 0 and full.y > 0 and size.x > 0 and size.y > 0 and offset.x >= 0 and offset.y >= 0 and offset.x + size.x <= full.x and offset.y + size.y <= full.y:
		return Vector4(offset.x / full.x, offset.y / full.y, size.x / full.x, size.y / full.y)
	return Vector4(0, 0, 1, 1)

## Shooting details for the info page (2026-12-04): camera, lens, exposure, the time it was taken and
## whether the file carries a location (never the coordinates). JPEG and TIFF-based files only;
## anything it cannot read is simply left out. Every offset is checked against the bytes held.
const DETAIL_BYTES := 256 * 1024
static func read_details(path: String) -> Dictionary:
	if path.is_empty() or path.contains("://"): return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if not file: return {}
	return inspect_details(file.get_buffer(mini(file.get_length(), DETAIL_BYTES)))

static func inspect_details(b: PackedByteArray) -> Dictionary:
	if b.size() < 16: return {}
	if (b[0] == 0x49 and b[1] == 0x49) or (b[0] == 0x4d and b[1] == 0x4d): return _tiff_details(b, 0, b.size())
	if b[0] != 0xff or b[1] != 0xd8: return {}
	var at := 2
	while at + 4 < b.size():
		if b[at] != 0xff: break
		while at < b.size() and b[at] == 0xff: at += 1
		if at >= b.size(): break
		var marker := int(b[at]); at += 1
		if marker in [0xda, 0xd9]: break
		var length := _u16(b, at)
		if length < 2: break
		if marker == 0xe1 and length >= 16 and at + 8 < b.size() and b.slice(at + 2, at + 6).get_string_from_ascii() == "Exif":
			return _tiff_details(b, at + 8, mini(at + length, b.size()))
		at += length
	return {}

static func _tiff_details(b: PackedByteArray, tiff: int, end: int) -> Dictionary:
	var little := b[tiff] == 0x49
	var result := {}
	var tables := {}
	_tiff_table(b, tiff, end, tiff + _u32(b, tiff + 4, little), little, tables)
	if tables.has(0x8769): _tiff_table(b, tiff, end, tiff + int(tables[0x8769]), little, tables)
	var make := str(tables.get(0x10f, "")); var model := str(tables.get(0x110, ""))
	# Many cameras repeat the maker in the model ("Canon" / "Canon EOS R5").
	var camera := model if model.to_lower().begins_with(make.to_lower().split(" ")[0]) and not make.is_empty() else (make + " " + model).strip_edges()
	if not camera.is_empty(): result["camera"] = camera
	if not str(tables.get(0xa434, "")).is_empty(): result["lens"] = str(tables[0xa434])
	var taken := str(tables.get(0x9003, tables.get(0x132, "")))
	# EXIF writes "2026:11:28 16:41:57".
	if taken.length() >= 19 and taken[4] == ":" and taken[7] == ":": result["taken"] = taken.substr(0, 4) + "-" + taken.substr(5, 2) + "-" + taken.substr(8, 11)
	for pair in [[0x829a, "exposure"], [0x829d, "aperture"], [0x920a, "focal"]]:
		var value: Variant = tables.get(pair[0])
		if value is Vector2i and value.x > 0 and value.y > 0: result[pair[1]] = value
	if int(tables.get(0x8827, 0)) > 0: result["iso"] = int(tables[0x8827])
	if int(tables.get(0xa405, 0)) > 0: result["focal_35mm"] = int(tables[0xa405])
	if tables.has(0xa001): result["color_space"] = "sRGB" if int(tables[0xa001]) == 1 else "Uncalibrated"
	if tables.has(0x8825): result["location"] = true
	return result

## One IFD's entries of the types the page uses: ASCII text, SHORT/LONG numbers, RATIONALs as
## Vector2i(numerator, denominator). Later tables (the EXIF one) add to the same map.
static func _tiff_table(b: PackedByteArray, tiff: int, end: int, table: int, little: bool, into: Dictionary) -> void:
	if table <= tiff or table + 2 > end: return
	for index in mini(_u16(b, table, little), 512):
		var entry := table + 2 + index * 12
		if entry + 12 > end: break
		var tag := _u16(b, entry, little); var kind := _u16(b, entry + 2, little); var count := _u32(b, entry + 4, little)
		if tag not in [0x10f, 0x110, 0x132, 0x8769, 0x8825, 0x829a, 0x829d, 0x8827, 0x9003, 0x920a, 0xa001, 0xa405, 0xa434]: continue
		match kind:
			2:
				if count <= 0 or count > 128: continue
				var start := entry + 8 if count <= 4 else tiff + _u32(b, entry + 8, little)
				if start < tiff or start + count > end: continue
				var text := b.slice(start, start + count)
				var zero := text.find(0)
				if zero >= 0: text = text.slice(0, zero)
				var clean := text.get_string_from_utf8().strip_edges()
				if not clean.is_empty(): into[tag] = clean
			3: into[tag] = _u16(b, entry + 8, little)
			4: into[tag] = _u32(b, entry + 8, little)
			5, 10:
				var at := tiff + _u32(b, entry + 8, little)
				if at < tiff or at + 8 > end: continue
				into[tag] = Vector2i(_u32(b, at, little), _u32(b, at + 4, little))
