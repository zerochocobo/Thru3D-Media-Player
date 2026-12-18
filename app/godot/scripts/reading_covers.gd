extends RefCounted
## Reading cards can come from several accounts at once. Never switch the active shelf to fetch one.
const Thumbnails := preload("res://scripts/thumbnail_cache.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var pending := {}
var queue := {}
var attempted := {}
var jobs: Array[Dictionary] = []

static func wanted(uri: String) -> bool:
	return not uri.is_empty() and Privacy.cache_allowed(uri) and not Thumbnails.clearing() and not Thumbnails.has(uri)

static func local_cover(uri: String, jpg: String, generation: int) -> void:
	if jpg.is_empty() or generation != Thumbnails.generation or not wanted(uri): return
	var image := Image.new()
	if image.load_jpg_from_buffer(Marshalls.base64_to_raw(jpg)) == OK:
		Thumbnails.store_encoded(uri,Thumbnails.fit(image,true).save_jpg_to_buffer(0.86))

func request(row: Dictionary) -> void:
	var uri := str(row.uri)
	if not uri.begins_with("medialib://") or uri.get_slice("/",3) != "book": return
	if attempted.has(uri) or not wanted(uri): return
	attempted[uri] = true
	queue[uri] = {"uri":uri,"server_id":uri.get_slice("/",2),"scene_id":"b-"+uri.get_file().get_basename(),"generation":Thumbnails.generation}

func receive(id: int, payload: String) -> bool:
	if not pending.has(id): return false
	var item: Dictionary = pending[id]
	pending.erase(id)
	var data: Variant = JSON.parse_string(payload)
	if data is Dictionary and data.get("state") == "ready" and data.get("server_id") == item.server_id and int(data.get("generation",-1)) == item.generation:
		_start(item,str(data.get("path","")))
	return true

static func _decode(job: Dictionary, path: String) -> void:
	var image := Image.new()
	if image.load(path) == OK and not image.is_empty():
		job.jpg = Thumbnails.fit(image,true).save_jpg_to_buffer(0.86)

func _start(item: Dictionary, path: String) -> void:
	if path.is_empty() or item.generation != Thumbnails.generation: return
	var output := {}
	jobs.append({"item":item,"output":output,"task":WorkerThreadPool.add_task(_decode.bind(output,path),false,"Reading cover")})

func tick(menu: Node) -> void:
	if jobs.is_empty() and queue.is_empty(): return
	for i in range(jobs.size()-1,-1,-1):
		var job := jobs[i]
		if not WorkerThreadPool.is_task_completed(job.task): continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		jobs.remove_at(i)
		var item: Dictionary = job.item
		if not job.has("cancelled") and not _visible(menu,item.uri): attempted.erase(item.uri)
		elif not job.has("cancelled") and job.output.has("jpg") and item.generation == Thumbnails.generation and wanted(item.uri):
			Thumbnails.store_encoded(item.uri,job.output.jpg)
			menu._update_thumbnail_buttons(str(item.uri).sha1_text())
	while not queue.is_empty() and pending.size()+jobs.size() < 3:
		var uri: String = queue.keys()[0]
		var item: Dictionary = queue[uri]
		queue.erase(uri)
		if not _visible(menu,uri) or not wanted(uri) or item.generation != Thumbnails.generation:
			attempted.erase(uri); continue
		var path := str(menu.server_browser.covers.get(item.server_id+"/"+item.scene_id,""))
		if not path.is_empty() and FileAccess.file_exists(path):
			_start(item,path)
		elif menu.PlatformMethods.supports(menu.platform,"media_server_request"):
			var body := {"action":"cover","server_id":item.server_id,"scene_id":item.scene_id,"generation":item.generation}
			var id := int(menu.platform.media_server_request(JSON.stringify(body)))
			if id > 0: pending[id] = item

func _visible(menu: Node, uri: String) -> bool:
	return menu.visible and menu._buttons.any(func(b): return b.get("thumbnail_row",{}).get("uri") == uri)

func cancel(platform: Object, exiting := false) -> void:
	for id in pending:
		if is_instance_valid(platform) and platform.has_method("media_server_cancel"): platform.media_server_cancel(id)
	pending.clear(); queue.clear(); attempted.clear()
	for job in jobs:
		job.cancelled = true
		if exiting: WorkerThreadPool.wait_for_task_completion(job.task)
	if exiting: jobs.clear()
