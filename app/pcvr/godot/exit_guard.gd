extends Node
## The player closes even when a drive or share no longer answers. Everything is saved by then.
const LIMIT_MS := 20000

func _notification(what: int) -> void:
	if what==NOTIFICATION_WM_CLOSE_REQUEST: arm()

static func arm(ms := LIMIT_MS) -> void:
	if ClassDB.class_exists("PcvrStorage"): ClassDB.instantiate("PcvrStorage").end_within(ms)
