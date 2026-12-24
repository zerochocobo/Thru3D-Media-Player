extends RefCounted
## Windows files and explicit SMB shares. Other mounts use the 115 driver.
const Sources := preload("res://pcvr/sources.gd")
const CHANGED := {"state":"error","error":"File changed; refresh the folder"}
const COLLISION := {"state":"error","error":"A file with that name already exists"}
const UNKNOWN := {"state":"uncertain","error":"Delete result needs checking"}

## A film that was just closed is let go of a moment later. "failed" means that nothing was touched.
static func _settled(attempt: Callable) -> String:
	var until := Time.get_ticks_msec()+2000
	while true:
		var result := str(attempt.call())
		if result!="failed" or Time.get_ticks_msec()>=until: return result
		OS.delay_msec(150)
	return "failed"

static func remove(client: Object, path: String, stamp: String, smb: bool, writable: Callable) -> Dictionary:
	if not writable.call(): return CHANGED
	if smb:
		if not client.delete_share_file(path,stamp): return UNKNOWN
	else:
		# Restore from the Recycle Bin brings the file back under its own name.
		match _settled(func(): return client.recycle_file(path,stamp)):
			"": pass
			"changed": return CHANGED
			"uncertain": return UNKNOWN
			"unavailable": return {"state":"error","error":"The Recycle Bin cannot hold this. Delete it in Windows"}
			_: return {"state":"error","error":"File deletion failed"}
	return {"state":"ready","deleted":true}

## Everything in a folder, or nothing. What it holds is counted for the question, and again before it goes.
static func folder(client: Object, path: String, q: Dictionary, writable: Callable) -> Dictionary:
	var stamp: String = client.folder_stamp(path)
	if q.action=="delete_status":
		var above := DirAccess.open(path.get_base_dir())
		if stamp.is_empty() and above and not above.dir_exists(path): return {"state":"ready","exists":false}
		return {"state":"ready","exists":true,"changed":stamp!=q.file.stamp} if not stamp.is_empty() else UNKNOWN
	if not writable.call() or stamp!=q.file.stamp: return CHANGED
	if q.action=="delete_prepare":
		var plan: Dictionary = client.folder_plan(path,stamp,preload("res://scripts/library_move.gd").BIN)
		return {"state":"error","error":plan.error} if plan.has("error") else plan.merged({"state":"ready","preview":true})
	match _settled(func(): return client.delete_folder(path,stamp,q.plan)):
		"": return {"state":"ready","deleted":true}
		"changed": return {"state":"error","error":"Folder changed; check its contents again"}
		"uncertain": return UNKNOWN
		"partial": return {"state":"uncertain","partial":true,"error":"Some contents were deleted; check the folder"}
		"unavailable": return {"state":"error","error":"The Recycle Bin cannot hold this. Delete it in Windows"}
	return {"state":"error","error":"File deletion failed"}

static func valid_stem(name: String) -> bool:
	if not Sources.valid_part(name) or name.begins_with(".") or name.length()>160 or name.to_utf8_buffer().size()>200: return false
	var part := name.get_slice(".",0).strip_edges().to_upper()
	if part in ["CON","PRN","AUX","NUL"]: return false
	return not (part.length()==4 and part.left(3) in ["COM","LPT"] and part.right(1).is_valid_int())

static func rename(client: Object, path: String, q: Dictionary, writable: Callable) -> Dictionary:
	var old := path.get_file()
	var name := str(q.new_name)
	if not valid_stem(name) or name.to_lower()==old.get_basename().to_lower(): return {"state":"error","error":"Invalid file name"}
	var parent := path.get_base_dir()
	var dir := DirAccess.open(parent)
	if not dir: return CHANGED
	var companions := PackedStringArray()
	if q.include_same_name:
		for file in dir.get_files():
			if file == old or file.to_upper()=="VIDEO_TS.IFO" or file.get_extension().is_empty(): continue
			if file.get_basename().to_lower() == old.get_basename().to_lower(): companions.append(file)
	if companions.size()>64: return {"state":"error","error":"Too many companion files"}
	companions.sort()
	companions.insert(0,old)
	var moves := []
	var destinations := {}
	var stamps := []
	for file in companions:
		var to := name + "." + file.get_extension()
		if destinations.has(to.to_lower()) or dir.file_exists(to) or dir.dir_exists(to): return COLLISION
		destinations[to.to_lower()] = true
		var original := parent.path_join(file)
		var stamp: String = client.file_stamp(original)
		if stamp.is_empty() or (file==old and stamp!=q.file.stamp) or not Sources.valid_part(to): return CHANGED
		stamps.append(stamp)
		var move := {"from":file,"to":to,"size":FileAccess.get_size(original)}
		for side in ["old_uri","new_uri"]:
			var title := file if side=="old_uri" else to
			move[side] = ("file://" + parent.path_join(title).uri_encode()) if q.uri.begins_with("file://") else (q.uri.get_base_dir()+"/"+title)
		moves.append(move)
	var plan := JSON.stringify([q.uri,stamps,moves]).sha256_text()
	if q.action == "rename_prepare": return {"state":"ready","preview":true,"plan":plan,"moves":moves}
	if plan != q.plan: return CHANGED
	for i in moves.size():
		var move: Dictionary = moves[i]
		if writable.call() and client.rename_file(parent.path_join(move.from),stamps[i],move.to): continue
		var remaining := []
		var unknown := []
		for j in range(i,-1,-1):
			var before := parent.path_join(moves[j].from)
			var after := parent.path_join(moves[j].to)
			if client.file_stamp(after)==stamps[j] and writable.call(): client.rename_file(after,stamps[j],moves[j].from)
			if client.file_stamp(after)==stamps[j]: remaining.append(moves[j])
			elif client.file_stamp(before)!=stamps[j]: unknown.append(moves[j])
		return {"state":"error","error":"Rename result needs checking","remaining":remaining,"unknown_moves":unknown,"partial":not remaining.is_empty()}
	return {"state":"ready","moves":moves,"renamed":true,"new_title":moves[0].to,"new_uri":moves[0].new_uri,"_stamps":stamps}
