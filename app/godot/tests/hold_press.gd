extends RefCounted
## Presses a menu button with a real ray, keeps it down for [seconds] and lets go, the way a hand does.
static func on(menu: Node3D, target: int, seconds: float = 2.2, hand: String = "right_hand") -> bool:
	for item in menu._buttons:
		if item.target != target or not item.node.visible: continue
		var origin: Vector3 = item.node.to_global(Vector3(0, 0, 0.3))
		var direction: Vector3 = -item.node.global_basis.z
		# In the real player nobody is pressing a trigger.
		var asked: Callable = menu.press_held
		menu.press_held = func(_hand): return true
		menu.update_pointer(hand, origin, direction, true)
		menu.press_pointer(hand, origin, direction, true)
		while seconds > 0.0:
			menu.update_pointer(hand, origin, direction, true)
			if menu._hold: menu._hold.tick(0.1)
			seconds -= 0.1
		menu.release_pointer(hand, origin, direction, true)
		menu.press_held = asked
		return true
	return false
