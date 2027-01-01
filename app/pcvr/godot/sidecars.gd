extends RefCounted
## Which files beside a film are its subtitles (SidecarSubtitles.kt), its comments (SidecarDanmaku.kt)
## and its other sound tracks (SidecarAudio.kt).
const Captions := preload("res://pcvr/captions.gd")
const MOST := 8
const COMMENTS := [".xml",".danmaku.xml",".danmu.xml",".弹幕.xml",".彈幕.xml"]

static func _subtitle(name: String) -> bool: return Captions.known(name.get_extension().to_lower())

## An IDX stands for itself and its SUB. Without one it shows nothing.
static func _whole(name: String,names: Array) -> bool:
	if name.get_extension().to_lower()!="idx": return true
	var sub := Captions.beside_index(name).to_lower()
	return names.any(func(n): return n.to_lower()==sub)

## Of the names in the film's own folder: its own name first, then with a language, text formats by preference.
static func ranked(film: String,names: Array) -> Array:
	var stem := film.get_basename().to_lower()
	if stem.is_empty(): return []
	var found := names.filter(func(n): return _subtitle(n) and n.to_lower().begins_with(stem+".") and _whole(n,names))
	var order := func(n: String) -> Array:
		return [n.get_basename().to_lower()!=stem,{"srt":0,"ass":1}.get(n.get_extension().to_lower(),2),n.to_lower()]
	found.sort_custom(func(a,b): return order.call(a)<order.call(b))
	return found.slice(0,MOST)

static func comments(film: String,names: Array) -> String:
	var stem := film.get_basename().to_lower()
	for ending: String in COMMENTS:
		for name: String in names: if name.to_lower()==stem+ending: return name
	return ""

const SOUND := 5000 # the first number of a track that is a file of its own
## The dubbed mix made for the film first, then by name.
static func sounds(film: String,names: Array) -> Array:
	var stem := film.get_basename().to_lower()
	if stem.is_empty(): return []
	var found := names.filter(func(n): return n.to_lower().begins_with(stem+".") and n.get_extension().to_lower()=="m4a")
	var order := func(n: String) -> Array: return [not n.to_lower().ends_with(".si.mix.m4a"),n.to_lower()]
	found.sort_custom(func(a,b): return order.call(a)<order.call(b))
	return found.slice(0,32)

static func sound_rows(names: Array) -> Array:
	var rows := []
	for name: String in names:
		rows.append({"type":"audio","id":SOUND+rows.size(),"title":name,"language":"","lang":"","codec":"aac","external":true,"default":false,"forced":false})
	return rows

static func _folder(parent: String,name: String) -> String:
	var same := Array(DirAccess.get_directories_at(parent)).filter(func(n): return n.to_lower()==name.to_lower())
	return name if name in same else same[0] if same.size()==1 else ""

## On a worker. Names relative to the film's folder; languages alone name the files in Subs/<film>/.
static func around(film: String) -> Dictionary:
	var folder := film.get_base_dir()
	var names := Array(DirAccess.get_files_at(folder))
	var found := ranked(film.get_file(),names)
	var result := {"files":found,"comments":comments(film.get_file(),names),"sounds":sounds(film.get_file(),names)}
	if found.size()>=MOST: return result
	var subs := _folder(folder,"Subs")
	var own := _folder(folder.path_join(subs),film.get_file().get_basename()) if not subs.is_empty() else ""
	if own.is_empty(): return result
	var taken := found.map(func(n): return n.to_lower())
	var there := Array(DirAccess.get_files_at(folder.path_join(subs).path_join(own)))
	var inside := there.filter(func(n): return _subtitle(n) and _whole(n,there))
	inside.sort_custom(func(a,b): return a.to_lower()<b.to_lower())
	for name: String in inside:
		if found.size()>=MOST: break
		if name.to_lower() not in taken: found.append(subs+"/"+own+"/"+name)
	return result
