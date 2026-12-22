extends "res://scripts/ray_menu.gd"
## Base for independent floating windows. Attach child UI to the window itself.
## A root outside the player tree (e.g. browser) registers with its owning session.
var window_follow: RefCounted

func _enter_tree() -> void:
	preload("res://scripts/view_follow.gd").attach(self)

func window_follow_allowed() -> bool:
	return not space_locked()

func following_head() -> bool:
	return window_follow != null and window_follow.enabled and window_follow.windows_allowed and window_follow_allowed()

func window_follow_applied() -> void:
	pass
