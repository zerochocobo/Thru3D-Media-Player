extends RefCounted
## One output request at a time. The worker never touches the live scene or catalog.
const Canvas := preload("res://scripts/toolbox/doodle_canvas.gd")
const Store := preload("res://scripts/toolbox/doodle_store.gd")
const I18n := preload("res://scripts/i18n.gd")
signal finished(message: String, placed: bool)
var app: Node
var store: RefCounted
var busy := false
var _worker: Thread
var _job := {}
var _saved := {}

func _init(owner: Node, drafts: RefCounted) -> void:
	app = owner
	store = drafts
	if app.scene_decor: app.scene_decor.placement_finished.connect(_placed)

func changed() -> void:
	_saved.clear()

func start(command: String, simplify: bool, canvas: Node3D, space: RefCounted) -> void:
	if busy or canvas.is_empty(): return
	busy = true
	_job = {"command":command, "simple":simplify, "place":space.key, "local":space.local}
	var folder: String = store.directory
	if command != "export":
		if not app.scene_decor or app.scene_decor.library.busy:
			_finish("Could not save drawing")
			return
		var library: Variant = app.scene_decor.library
		# Saving, then placing, or retrying a failed placement, must not double the item.
		if _saved.has(simplify) and library.items.has(_saved[simplify].id):
			_adopted(_saved[simplify])
			return
		folder = library._sources()
	_job.path = Store.staging(folder)
	if _job.path.is_empty():
		_failed()
		return
	_worker = Thread.new()
	var work := _generate.bind(canvas.snapshot(), _job.path, simplify, command == "export", store, app.platform_plugin)
	if _worker.start(work, Thread.PRIORITY_LOW) != OK:
		_worker = null
		_failed()

static func _generate(data: Dictionary, path: String, simple: bool, public_copy: bool, drafts: RefCounted, plugin: Object) -> Dictionary:
	var result := Canvas.export_snapshot(data, path, simple)
	if public_copy and result.has("center") and not drafts.publish(path, plugin):
		result = {"error":"Could not export drawing"}
	if public_copy or not result.has("center"):
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	return result

func poll(shutdown: bool = false) -> void:
	if not _worker or (not shutdown and _worker.is_alive()): return
	var result: Variant = _worker.wait_to_finish()
	_worker = null
	if not result is Dictionary or not result.get("center") is Vector3:
		_failed()
		return
	if _job.command == "export":
		_finish("Saved to Download/Thru3D/Drawings")
		return
	var library: Variant = app.scene_decor.library
	var title := I18n.t("Drawing") + " " + Time.get_datetime_string_from_system(false, true).replace(":", "-")
	var id: String = library.adopt_generated_glb(_job.path, title)
	if id.is_empty():
		if FileAccess.file_exists(_job.path): DirAccess.remove_absolute(_job.path)
		_failed()
		return
	_saved[_job.simple] = {"id":id, "center":result.center}
	if shutdown: _job.command = "save"
	_adopted(_saved[_job.simple])

func _adopted(item: Dictionary) -> void:
	if _job.command != "place":
		_finish("Drawing saved")
		return
	_job.id = item.id
	var at: Transform3D = _job.local.translated_local(item.center)
	if _job.get("cancel",false) or not app.scene_decor.put_at(_job.place, item.id, at):
		_finish("Saved to My items. Could not place here.")

func invalidate_place() -> void:
	if _job.get("command") == "place": _job.cancel = true

func _placed(id: String, success: bool, _message: String) -> void:
	if busy and _job.get("id") == id:
		_finish("Drawing saved" if success else "Saved to My items. Could not place here.", success)

func _failed() -> void:
	_finish("Could not export drawing" if _job.command == "export" else "Could not save drawing")

func _finish(message: String, placed: bool = false) -> void:
	_job = {}
	busy = false
	finished.emit(message, placed)
