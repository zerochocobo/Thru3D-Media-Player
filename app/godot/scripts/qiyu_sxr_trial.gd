extends RefCounted
## Turns the QIYU sharp display off after it took the player down: a crash on every start could not be
## switched off. A file marks its first seconds; one still there at the next start means the process died in them.
## One such death may have been the headset's: only a second in a row turns it off, and a run that lives through
## its trial forgets the first.
const MARKER := "user://qiyu_sxr_trial"
const STRIKE := "user://qiyu_sxr_strike"
## About ten seconds on screen.
const PROVEN_FRAMES := 600
var _path := MARKER
var _frames := 0
var _marked := false

func _init(path := MARKER) -> void: _path = path

## At start: 0 when the last run did not die during its trial, 1 for a first such death, 2 for the second in a
## row (reported once; the count starts again after it).
static func take_failure() -> int:
	if not FileAccess.file_exists(MARKER): return 0
	DirAccess.remove_absolute(MARKER)
	if FileAccess.file_exists(STRIKE):
		DirAccess.remove_absolute(STRIKE)
		return 2
	var file := FileAccess.open(STRIKE, FileAccess.WRITE)
	if file: file.close()
	return 1

func begin() -> void:
	if _marked or _frames >= PROVEN_FRAMES: return
	var file := FileAccess.open(_path, FileAccess.WRITE)
	_marked = file != null
	if file: file.close()

func frame() -> void:
	_frames += 1
	if _frames != PROVEN_FRAMES: return
	end()
	if _path == MARKER: DirAccess.remove_absolute(STRIKE)

func end() -> void:
	if not _marked: return
	_marked = false
	DirAccess.remove_absolute(_path)
