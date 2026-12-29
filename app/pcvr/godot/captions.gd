extends RefCounted
## Text cues and local SUP/IDX sidecars. Never execute ASS drawing commands or WebVTT markup.
const CODECS := {"srt": "subrip", "vtt": "webvtt", "ass": "ass", "ssa": "ssa"}
const BITMAP := {"sup":"hdmv_pgs_subtitle","idx":"dvd_subtitle"}
const MAX_BITMAP := 256*1024*1024
var _pictures := {}
var _cached := {}
const MAX_BYTES := 4 * 1024 * 1024
const MAX_CUES := 40000
var tracks: Array[Dictionary] = []
var _events := {}
var originals := {}
var language := ""
var _markup := RegEx.create_from_string("\\{\\\\[^}]*\\}|</?[a-zA-Z][^>]*>")
var _time := RegEx.create_from_string("^(?:(\\d{1,3}):)?([0-5]?\\d):([0-5]\\d)[.,](\\d{1,3})$")

func reset() -> void:
	tracks.clear()
	_pictures.clear()
	_cached.clear()
	_events.clear()
	originals.clear()

func register(path: String) -> int:
	var ext := path.get_extension().to_lower()
	if (not CODECS.has(ext) and not BITMAP.has(ext)) or (not path.is_absolute_path() and path.get_slice("://",0) not in ["smb","cloud","substore","sidecar"]):
		return 0
	for item in tracks:
		if item.get("path", "") == path: return item.id
	var id := 1000000 + tracks.size()
	tracks.append({"id": id, "title": path.get_file(), "external": true, "path": path,
		"source_file": path.get_file(), "source_uri": source_uri(path), "codec": CODECS.get(ext,BITMAP.get(ext))})
	return id

static func source_uri(path: String) -> String:
	if path.contains("://"): return path
	var parts := path.replace("\\","/").split("/")
	for i in parts.size(): parts[i] = parts[i].uri_encode()
	return "file:///"+"/".join(parts).trim_prefix("/")

static func decode(bytes: PackedByteArray,charset := "auto",language := "") -> String:
	if bytes.is_empty() or bytes.size()>MAX_BYTES: return ""
	var worker := preload("res://pcvr/services.gd").new()
	var packet := {"op":"decode","sample":true,"charset":charset,"language":language,"bytes":Marshalls.raw_to_base64(bytes)}
	var reply := worker.send(packet)
	if reply.has("sample"):
		var storage = ClassDB.instantiate("PcvrStorage")
		packet.sample = false
		packet.detected = storage.detect_encoding(Marshalls.base64_to_raw(reply.sample))
		reply = worker.send(packet)
	return reply.get("text","")

# Run in an isolated worker, never traverse a mapped network folder in the render loop.
var order: Callable ## which of the files beside a film to read, the best first
func read_files(path: String, discover: bool, auto_select: bool) -> Dictionary:
	var paths := PackedStringArray()
	var sounds := []
	if discover:
		var near := preload("res://pcvr/sidecars.gd").around(path)
		sounds = near.sounds
		for name in near.files: paths.append(path.get_base_dir().path_join(name))
	else:
		paths.append(path)
	var result := {"files": paths, "path": "", "rows": [], "sounds": sounds}
	if auto_select:
		for name: String in order.call(paths) if discover and order.is_valid() else Array(paths):
			var file := FileAccess.open(name, FileAccess.READ)
			if not file: continue
			var ext := name.get_extension().to_lower()
			if BITMAP.has(ext):
				if file.get_length()>MAX_BITMAP or name.begins_with("//"): continue
				if ext=="idx":
					var sub := FileAccess.open(name.get_basename()+".sub",FileAccess.READ)
					if not sub or sub.get_length()>MAX_BITMAP or file.get_length()>MAX_BYTES: continue
				var native = ClassDB.instantiate("PcvrStorage")
				if not native or not native.has_method("bitmap_file"): continue
				var pictures: Array = native.bitmap_file(name.replace("\\","/"))
				if pictures.is_empty(): continue
				result.path = name
				result.pictures = pictures
				break
			if file.get_length()>MAX_BYTES: continue
			var bytes := file.get_buffer(file.get_length())
			var rows := parse(decode(bytes,"auto",language), name.get_extension().to_lower() in ["ass", "ssa"])
			if rows.is_empty(): continue
			result.bytes = bytes
			result.rows = rows
			result.path = name
			break
	return result

func accept(result: Dictionary, retain := 0) -> int:
	if result.path.is_empty(): return 0
	var id := register(result.path)
	if id > 0:
		for old in _events.keys():
			if old!=retain:
				_events.erase(old)
				_pictures.erase(old)
				originals.erase(old)
				for item in tracks:
					if item.id==old: item.erase("encoding")
		for item in tracks:
			if item.id==id and result.has("title"): item.merge({"title":result.title,"language":result.language},true)
		if result.has("bytes"):
			originals[id] = result.bytes
			for item in tracks:
				if item.id==id: item.encoding = "auto"
		_cached.clear()
		if result.has("pictures"): _pictures[id] = result.pictures
		else: _pictures.erase(id)
		_events[id] = result.rows
	return id

func reinterpret(bytes: PackedByteArray, track: Dictionary, encoding: String) -> Dictionary:
	return {"rows":parse(decode(bytes,encoding,str(track.get("language",""))),track.codec in ["ssa","ass"])}

func replace_events(id: int, encoding: String, rows: Array) -> bool:
	if not originals.has(id) or rows.is_empty(): return false
	for item in tracks:
		if item.id!=id: continue
		_events[id] = rows
		item.encoding = encoding
		return true
	return false

func _ms(value: String) -> int:
	var m := _time.search(value.strip_edges())
	if not m: return -1
	return ((int(m.get_string(1)) * 60 + int(m.get_string(2))) * 60 + int(m.get_string(3))) * 1000 + int((m.get_string(4) + "00").left(3))

func _plain(value: String) -> String:
	return _markup.sub(value.left(4096), "", true).replace("\\N", "\n").replace("\\n", "\n").replace("\\h", " ").strip_edges()

func _append(rows: Array, start: int, end: int, value: String) -> void:
	if start < 0 or end <= start: return
	var label := _plain(value)
	if not label.is_empty(): rows.append([start, end, label, 0])

func parse(data: String, ass: bool) -> Array:
	var rows: Array = []
	var lines := data.trim_prefix("\ufeff").replace("\r\n", "\n").replace("\r", "\n").split("\n")
	var i := 0
	while i < lines.size():
		var line := lines[i].strip_edges()
		i += 1
		if rows.size() >= MAX_CUES: return []
		if ass:
			if not line.begins_with("Dialogue:"): continue
			var fields := line.split(",", true, 9)
			if fields.size() == 10: _append(rows, _ms(fields[1]), _ms(fields[2]), fields[9])
		elif line.contains("-->"):
			var times := line.split("-->", true, 1)
			var body := PackedStringArray()
			while i < lines.size() and not lines[i].strip_edges().is_empty():
				if body.size() < 12: body.append(lines[i])
				i += 1
			_append(rows, _ms(times[0]), _ms(times[1].strip_edges().get_slice(" ", 0)), "\n".join(body))
	rows.sort_custom(func(a, b): return a[0] < b[0])
	var latest := 0
	for row in rows:
		latest = maxi(latest, row[1])
		row[3] = latest
	return rows

func bitmap(id: int, ms: int, tint: int, opacity: int) -> Dictionary:
	var rows: Array = _pictures.get(id,[])
	var lo := 0
	var hi := rows.size()
	while lo<hi:
		var mid := (lo+hi)>>1
		if rows[mid].start<=ms: lo=mid+1
		else: hi=mid
	if not lo or rows[lo-1].end<=ms: return {}
	if _cached.get("id")==id and _cached.get("version")==lo and _cached.tint==tint and _cached.opacity==opacity: return _cached
	var row: Dictionary = rows[lo-1].duplicate()
	var driver = ClassDB.instantiate("PcvrStorage")
	var pixels: PackedByteArray = driver.style_bitmap(row.packed,row.width*row.height*4,tint,opacity)
	if pixels.is_empty(): return {}
	row.erase("packed")
	row.merge({"id":id,"version":lo,"tint":tint,"opacity":opacity,"pixels":pixels})
	_cached = row
	return row

func loaded(id: int) -> bool:
	return _events.has(id)

func window(id: int, start: int, end: int, embedded: Array) -> Array:
	var found := []
	if loaded(id):
		var rows: Array = _events[id]
		var lo := 0
		var hi := rows.size()
		while lo<hi:
			var mid := (hi+lo)>>1
			if rows[mid][3]<=start: lo = mid+1
			else: hi = mid
		for i in range(lo,rows.size()):
			if rows[i][0]>=end or found.size()>=128: break
			if rows[i][1]>start: found.append(rows[i])
	else:
		for cue in embedded:
			if cue[0]==id and cue[1]<end and cue[2]>start:
				found.append([cue[1],cue[2],_plain(cue[3])])
				if found.size()>=128: break
	return found

func text_at(id: int, ms: int, embedded: Array) -> String:
	if id <= 0: return ""
	var labels := PackedStringArray()
	if loaded(id):
		var rows: Array = _events[id]
		var lo := 0
		var hi := rows.size()
		while lo < hi:
			var mid := (lo + hi) >> 1
			if rows[mid][0] <= ms: lo = mid + 1
			else: hi = mid
		for i in range(lo - 1, -1, -1):
			var row: Array = rows[i]
			if row[3] <= ms or labels.size() >= 4: break
			if row[1] > ms: labels.insert(0, row[2])
	else:
		for cue in embedded:
			if cue[0] == id and cue[1] <= ms and ms < cue[2]:
				labels.append(_plain(cue[3]))
				if labels.size() >= 4: break
	return "\n".join(labels)
