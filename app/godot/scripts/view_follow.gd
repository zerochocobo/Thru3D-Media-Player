extends RefCounted
## Session-only placement. Head movement changes H, never the saved local transform L.
## Explicit placement/dragging updates L; no settings file stores this mode or these poses.
var enabled := false
var _poses: Dictionary = {}
const SESSION := &"window_follow_session"

## Each player owns its floating roots. Children (buttons, frames, etc.) inherit
## the root transform. Never use a global group across two player instances.
class WindowPose:
	var offset: Transform3D
	var applied: Transform3D

var _windows := {}
var windows_allowed := true

static func attach(window: Node3D) -> void:
	var host := window.get_parent()
	while host:
		if host.has_meta(SESSION):
			host.get_meta(SESSION).register_window(window)
			return
		host = host.get_parent()

func register_window(window: Node3D) -> void:
	if _windows.has(window): return
	_windows[window] = null
	window.window_follow = self
	window.tree_exiting.connect(_remove_window.bind(window), CONNECT_ONE_SHOT)
	window.visibility_changed.connect(_reset_window.bind(window))

func _remove_window(window: Node3D) -> void:
	window.visibility_changed.disconnect(_reset_window.bind(window))
	window.window_follow = null
	_windows.erase(window)

func _reset_window(window: Node3D) -> void:
	_windows[window] = null

## Commit a drag with the head pose that produced it. The viewer can already
## be turning on the frame after release.
func capture_window(window: Node3D, head: Transform3D) -> void:
	if not enabled or not windows_allowed or not window.window_follow_allowed(): return
	var saved: WindowPose = _windows[window]
	if saved == null:
		saved = WindowPose.new()
		_windows[window] = saved
	saved.applied = window.global_transform
	saved.offset = head.affine_inverse() * saved.applied

func sync_windows(head: Transform3D, allowed: bool) -> void:
	windows_allowed = allowed
	if not enabled: return
	for window: Node3D in _windows:
		if not allowed or not window.is_visible_in_tree() or not window.window_follow_allowed():
			_windows[window] = null
			continue
		var saved: WindowPose = _windows[window]
		if saved == null or not window.global_transform.is_equal_approx(saved.applied):
			# New windows, recentering, resizing and other layout edits.
			capture_window(window, head)
		else:
			saved.applied = head * saved.offset
			window.global_transform = saved.applied
			window.window_follow_applied()

## The scene carried the viewer elsewhere (view_relocated): the windows around them keep their places.
## Web pages have places of their own to bring along and are moved by their panel; a window shown on the
## scene's screen stays on it.
func carry_windows(motion: Transform3D) -> void:
	for window: Node3D in _windows:
		if window.has_method("relocate_view") or not window.is_inside_tree() or not window.window_follow_allowed(): continue
		window.global_transform = motion * window.global_transform

func set_enabled(value: bool) -> void:
	if enabled == value: return
	enabled = value
	_poses.clear()
	for window in _windows: _windows[window] = null

func capture(key: StringName, head: Transform3D, world: Transform3D) -> void:
	if enabled: _poses[key] = head.affine_inverse() * world

func forget(key: StringName) -> void: _poses.erase(key)

func pose(key: StringName, head: Transform3D) -> Variant:
	return head * _poses[key] if enabled and _poses.has(key) else null
