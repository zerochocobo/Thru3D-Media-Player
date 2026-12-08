extends RefCounted
## Turns the QIYU sharp display off after it took the player down: a crash on every start could not be
## switched off. A file marks its first seconds; one still there at the next start means the process died in them.
const MARKER := "user://qiyu_sxr_trial"
## About ten seconds on screen.
const PROVEN_FRAMES := 600
var _path := MARKER
var _frames := 0
var _marked := false

func _init(path := MARKER) -> void: _path = path

## True once, at start, when the last run died during the trial.
static func take_failure() -> bool:
	if not FileAccess.file_exists(MARKER): return false
	DirAccess.remove_absolute(MARKER)
	return true

func begin() -> void:
	if _marked or _frames >= PROVEN_FRAMES: return
	var file := FileAccess.open(_path, FileAccess.WRITE)
	_marked = file != null
	if file: file.close()

func frame() -> void:
	_frames += 1
	if _frames == PROVEN_FRAMES: end()

func end() -> void:
	if not _marked: return
	_marked = false
	DirAccess.remove_absolute(_path)
