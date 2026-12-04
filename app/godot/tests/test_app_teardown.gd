extends SceneTree
## app_teardown.gd: the sentinel stays the root's last child (so it exits first), and begin()
## turns freed objects in script variables into null, through nodes, nodes outside the tree and
## RefCounted helpers, while leaving live objects and plain nulls alone.
const AppTeardown := preload("res://scripts/app_teardown.gd")
var failures: Array[String] = []

class Holder extends Node:
	var platform: Object
	var live: Object
	var nothing: Object = null
	var helper: RefCounted
	var orphan: Node
	var helpers: Array = []

class Helper extends RefCounted:
	var platform: Object
	var nested: RefCounted

func _check(condition: bool, label: String) -> void:
	if not condition: failures.append(label)

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	AppTeardown.install(self)
	await process_frame
	var holder := Holder.new()
	root.add_child(holder)
	await process_frame; await process_frame
	_check(root.get_child(root.get_child_count() - 1).name == "AppTeardownSentinel", "sentinel stays last after a later child")

	var plugin := Object.new()
	var keep := Object.new()
	holder.platform = plugin; holder.live = keep
	holder.helper = Helper.new(); holder.helper.platform = plugin
	holder.helper.nested = Helper.new(); holder.helper.nested.platform = plugin
	holder.orphan = Holder.new(); holder.orphan.platform = plugin
	var listed := Helper.new(); listed.platform = plugin
	holder.helpers = [listed]
	plugin.free()
	_check(not AppTeardown.active, "inactive before teardown")
	AppTeardown.begin(root)
	_check(AppTeardown.active, "active after teardown")
	_check(str(holder.platform) == "<null>", "node variable cleared")
	_check(str(holder.helper.platform) == "<null>", "helper variable cleared")
	_check(str(holder.helper.nested.platform) == "<null>", "nested helper variable cleared")
	_check(str(holder.orphan.platform) == "<null>", "node outside the tree cleared")
	_check(str(listed.platform) == "<null>", "helper held in an array cleared")
	_check(holder.live == keep and is_instance_valid(holder.live), "live object kept")
	_check(holder.nothing == null, "null left alone")
	holder.orphan.free(); keep.free()
	if failures.is_empty(): print("APP TEARDOWN OK")
	else:
		for failure in failures: printerr("FAIL: " + failure)
	quit(0 if failures.is_empty() else 1)
