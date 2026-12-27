extends RefCounted
## Insta360 and DJI originals: which files belong to one recording, and the order they are tried in. The
## name rules are InsvPreflight.kt's. The decoder stitches both lenses (native/pcvr_insv.h).
const Naming := preload("res://scripts/media_naming.gd")
enum { NONE, NAMED, PERHAPS } # PERHAPS: only named like a recording renamed to .mp4
static var _film := _pattern("^VID_(\\d{8}_\\d{6})_(\\d\\d)_(\\d+)\\.(insv|mp4|mov)$")
static var _dji := _pattern("^CAM_\\d{14}_\\d{4}_D(_\\d+)?\\.(mp4|mov)$")
static var _small := _pattern("^LRV_(\\d{8}_\\d{6})_\\d\\d_(\\d+)\\.(lrv|insv)$")

static func _pattern(text: String) -> RegEx: return RegEx.create_from_string("(?i)"+text)

static func kind(name: String) -> int:
	if Naming.insta360(name): return NAMED
	return PERHAPS if _film.search(name) or _dji.search(name) else NONE

## ONE X2, X3 and ONE RS write each lens to its own file, alike but for 00 and 10 in the name.
static func other_lens(name: String) -> String:
	var parts := _film.search(name)
	if not parts or parts.get_string(2) not in ["00","10"]: return ""
	return name.substr(0,parts.get_start(2))+("10" if parts.get_string(2)=="00" else "00")+name.substr(parts.get_end(2))

## It has no calibration: the film is the other file, with this one beside it.
static func second_lens(name: String) -> bool:
	var parts := _film.search(name)
	return parts!=null and parts.get_string(2)=="10"

static func preview_of(name: String, names: Array) -> String:
	var film := _film.search(name)
	if not film: return ""
	for row in names:
		var small := _small.search(row)
		if small and small.get_string(1)==film.get_string(1) and small.get_string(2)==film.get_string(3): return row
	return ""

## What a folder leaves out: the second lens's file and the camera's preview, beside the original they belong to.
static func hidden(names: Array) -> Dictionary:
	var films := names.filter(func(n): return str(n).to_lower().begins_with("vid_") and str(n).to_lower().ends_with(".insv"))
	if films.is_empty(): return {}
	var listed := {}
	var recorded := {}
	var whole := {}
	var out := {}
	for name in films: listed[name.to_lower()] = true
	for name in films:
		var parts := _film.search(name)
		if not parts: continue
		var key := parts.get_string(1)+"/"+parts.get_string(3)
		recorded[key] = true
		if second_lens(name) and listed.has(other_lens(name).to_lower()):
			out[name] = true
			whole[key] = true
	for name in names:
		var small := _small.search(name)
		# A preview named .insv belongs to a camera with a file per lens: without both files it is what plays.
		if small and (whole if small.get_string(3).to_lower()=="insv" else recorded).has(small.get_string(1)+"/"+small.get_string(2)): out[name] = true
	return out

## macOS keeps what a share cannot store about "Film.mkv" in a "._Film.mkv" beside it, which opens as
## nothing. Without "Film.mkv" in the list it stays in sight.
static func companions(names: Array) -> Dictionary:
	var listed := {}
	var out := {}
	for name in names: listed[name] = true
	for name in names: if str(name).begins_with("._") and listed.has(str(name).substr(2)): out[name] = true
	return out

static func leave_out(rows: Array) -> Array:
	var names := rows.filter(func(r): return not r.get("container",false)).map(func(r): return r.title)
	var gone := hidden(names)
	gone.merge(companions(names))
	return rows if gone.is_empty() else rows.filter(func(r): return r.get("container",false) or not gone.has(r.title))

## On a worker. Opens [source] ({"file"} or {"url","headers","proxy"}) called [name]. beside(file name) says where
## another file of the folder is, or {}; names() lists the folder, or what is known of it. Both may block.
static func open(stream: Object, source: Dictionary, name: String, audio: int, gpu: bool, beside := Callable(), names := Callable()) -> bool:
	var what := kind(name) if not stream.has_meta("pcvr_web") else NONE
	if what==NONE: return _open(stream,source,audio,gpu)
	var find := func(file: String) -> Dictionary:
		if file.is_empty() or not beside.is_valid(): return {}
		var there: Variant = beside.call(file)
		return there if there is Dictionary else {}
	# The player waits 25 s. What is only a second try is left out when the first took long.
	var begun := Time.get_ticks_msec()
	var time_left := func() -> bool: return Time.get_ticks_msec()-begun<12000
	var listing := []
	var folder := func() -> Array:
		if listing.is_empty(): listing.append(names.call())
		return listing[0]
	var film := source
	var other := {}
	if second_lens(name):
		var first: Dictionary = find.call(other_lens(name))
		if not first.is_empty():
			film = first
			other = source
	elif names.is_valid():
		# Known to be there, or a film that would play as one lens's bare circle without it.
		var near: Array = folder.call()
		var at := near.map(func(n): return str(n).to_lower()).find(other_lens(name).to_lower())
		if at>=0: other = find.call(near[at])
		elif what==PERHAPS and near.is_empty(): other = find.call(other_lens(name))
	stream.set_meta("pcvr_insv",what)
	var opened := _lenses(stream,film,other,audio,gpu)
	# A camera with both lenses in one file names it 00 as well: ask for the other only when it is missed.
	if not opened and str(stream.get_open_failure().get("insv",""))=="one_lens" and other.is_empty() and time_left.call():
		other = find.call(other_lens(name))
		if not other.is_empty(): opened = _lenses(stream,film,other,audio,gpu)
	if not opened and str(stream.get_open_failure().get("insv",""))=="other_unreadable" and time_left.call(): opened = _lenses(stream,film,other,audio,gpu)
	if opened: return true
	var failure: Dictionary = stream.get_open_failure()
	if str(failure.get("insv","")) in ["one_lens","second_decoder","other_unreadable"] and names.is_valid() and time_left.call():
		var small: Dictionary = find.call(preview_of(name,folder.call()))
		if not small.is_empty():
			stream.set_meta("pcvr_insv",NAMED)
			if _lenses(stream,small,{},audio,gpu):
				stream.set_meta("pcvr_insv_preview","lens" if failure.insv=="one_lens" else "decoder")
				return true
	if name.get_extension().to_lower()=="osv": failure.dji = true
	stream.set_meta("pcvr_insv_failure",failure)
	return false

static func _lenses(stream: Object, film: Dictionary, other: Dictionary, audio: int, gpu: bool) -> bool:
	stream.remove_meta("pcvr_insv_other")
	if not other.is_empty():
		stream.set_meta("pcvr_insv_other",{"path":other.get("file",""),"url":other.get("url",""),
			"headers":other.get("headers",""),"proxy":other.get("proxy","")})
	return _open(stream,film,audio,gpu)

static func _open(stream: Object, source: Dictionary, audio: int, gpu: bool) -> bool:
	return stream.prepare_source(source.get("file",""),source.get("url",""),source.get("headers",""),audio,gpu,source.get("proxy",""))

## The panorama a recording shows, for the player: {} for any other film.
static func shown(texture: Texture2D, stream: Object) -> Dictionary:
	var film: Dictionary = texture.get_meta("pcvr_insv",{})
	if film.is_empty(): return {}
	return {"insv":true,"insv_steady":film.steady,"source_width":film.source.x,"source_height":film.source.y,
		"insv_preview":str(stream.get_meta("pcvr_insv_preview",""))}

## Why it did not open: the original's reason, not the preview's.
static func failure(stream: Object) -> Dictionary:
	return stream.get_meta("pcvr_insv_failure") if stream.has_meta("pcvr_insv_failure") else stream.get_open_failure()

## The files beside a local or shared one.
static func beside_file(path: String, name: String) -> Dictionary:
	var there := path.get_base_dir().path_join(name)
	return {"file":there} if FileAccess.file_exists(there) else {}

static func names_beside(path: String) -> Array:
	var folder := DirAccess.open(path.get_base_dir())
	return Array(folder.get_files()) if folder else []

## A web server's folder cannot be listed. The other file has a known name.
static func beside_url(source: Dictionary, name: String, file: String) -> Dictionary:
	var url: String = source.url
	var address := url.get_slice("?",0)
	if address.get_file().uri_decode()!=name: return {}
	return source.merged({"url":address.get_base_dir()+"/"+file.uri_encode()+url.substr(address.length())},true)

static func open_file(stream: Object, path: String, audio: int, gpu: bool) -> bool:
	return open(stream,{"file":path},path.get_file(),audio,gpu,func(n): return beside_file(path,n),func(): return names_beside(path))
