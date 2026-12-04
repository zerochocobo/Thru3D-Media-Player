extends RefCounted
## Engine shutdown guard.
##
## Godot 4.7's Android `_terminate` unregisters the plugin singletons (QuestPlayer) and deletes
## JavaClassWrapper *before* `SceneTree::finalize` runs every `_exit_tree`. A Release build does not
## check freed instances, so any exit-time call on those objects jumps through freed memory: Meta
## store crashes 9b8080b6 (pc 0 under Variant::callp) and 9dc9e83d (heap abort), 2026-12-03. A Debug
## build on a Quest 3 logged the plugin as "previously freed" in photo, comic, cast and video close.
##
## A sentinel kept as the scene root's last child exits first (children exit in reverse order). It
## sets `active` and turns every freed object held in a script variable into null: a call on null
## is an ordinary script error, never a crash. Code that calls JavaClassWrapper or JavaClass bridges
## while closing checks `active` itself, since those references stay valid but their engine side is gone.
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")

static var active := false
static var _sentinel: Node

class Sentinel extends Node:
	var on_exit: Callable
	func _exit_tree() -> void:
		var parent := get_parent()
		if parent and on_exit.is_valid(): on_exit.call(parent)

## Called once the scene tree exists. Further calls only keep the sentinel last.
static func install(tree: SceneTree) -> void:
	if tree == null or is_instance_valid(_sentinel): return
	_sentinel = Sentinel.new()
	_sentinel.name = "AppTeardownSentinel"
	_sentinel.on_exit = begin
	tree.root.add_child.call_deferred(_sentinel)
	tree.root.child_entered_tree.connect(_keep_last)

static func _keep_last(node: Node) -> void:
	if node == _sentinel or not is_instance_valid(_sentinel) or not _sentinel.is_inside_tree(): return
	_sentinel.get_parent().move_child.call_deferred(_sentinel, -1)

static func begin(root: Node) -> void:
	active = true
	var seen := {}
	_scrub_tree(root, seen)
	if not is_instance_valid(DiagnosticLog.trail_sink): DiagnosticLog.trail_sink = null

static func _scrub_tree(node: Node, seen: Dictionary) -> void:
	_scrub(node, seen)
	for child in node.get_children(true): _scrub_tree(child, seen)

## Nulls freed objects in `object`'s script variables, then does the same for the script objects
## (RefCounted helpers, nodes outside the tree) those variables reach.
static func _scrub(object: Object, seen: Dictionary) -> void:
	var id := object.get_instance_id()
	if seen.has(id): return
	seen[id] = true
	if object.get_script() == null: return
	var reached: Array[Object] = []
	for property in object.get_property_list():
		if not (int(property.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE): continue
		var value: Variant = object.get(property.name)
		match typeof(value):
			TYPE_OBJECT:
				if is_instance_valid(value): reached.append(value)
				# Freed and null both fail is_instance_valid; only the freed one needs clearing.
				elif str(value) == "<Freed Object>": object.set(property.name, null)
			TYPE_ARRAY:
				for item in value:
					if typeof(item) == TYPE_OBJECT and is_instance_valid(item): reached.append(item)
			TYPE_DICTIONARY:
				for item in value.values():
					if typeof(item) == TYPE_OBJECT and is_instance_valid(item): reached.append(item)
	for item in reached:
		if item is Node and item.is_inside_tree(): continue # reached by the tree walk
		_scrub(item, seen)
