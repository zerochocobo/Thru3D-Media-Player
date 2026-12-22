extends RefCounted
## Playing, unpaused and not buffering while MPV's playback clock stands still: a decoder or
## audio-clock stall (sound may play on while the picture freezes). Reports it once; recovery is
## bounded to one attempt per minute, so a source that keeps stalling is never reopened in a loop.
## A stall that returns at the position a reopen already restarted from is reported as stuck:
## another reopen cannot help (e.g. the system stopped consuming the app's audio).
const TIMEOUT_MS := 4000
const RETRY_MS := 60000
## The clock must move this far past the recovered position before a later stall counts as new.
const SAME_POSITION_S := 1.0
const NONE := ""
const RECOVER := "recover"
const STUCK := "stuck"
var position := -1.0
var since_ms := 0
var retry_after_ms := 0
var recovered_at := -1.0
## A changed audio delay makes MPV hold the picture until the sound has covered the change
## (a drag to -10 s froze the clock for 10 s and was reopened, then reported stuck).
## The allowance starts with the next sample taken while playing, so a reopen that restores
## the delay before its first frame gets the whole of it.
const ALLOWANCE_LIMIT_MS := 30000
var _allowance_ms := 0
var _allowed_until_ms := 0

func reset() -> void:
	position = -1.0
	since_ms = 0

## A different file was opened: earlier recoveries say nothing about it.
func forget() -> void:
	reset()
	retry_after_ms = 0
	recovered_at = -1.0
	_allowance_ms = 0
	_allowed_until_ms = 0

## A reopen of another kind starts at this position: freezing there again is stuck at once.
func restarted(seconds: float) -> void:
	reset()
	recovered_at = seconds

## The app itself did not run for this long (a sleeping headset): the clock had no chance to move,
## so it is watched afresh from now, and a running allowance keeps what was left of it.
func slept(ms: int) -> void:
	reset()
	if _allowed_until_ms > 0: _allowed_until_ms += ms

## The clock may stand still this much longer; calls add up (a slider drag arrives in steps).
func allow(ms: int) -> void:
	if ms > 0: _allowance_ms = mini(_allowance_ms + ms, ALLOWANCE_LIMIT_MS)

## active: the user wants playback and MPV reports it unpaused, not buffering, not at EOF,
## with no seek or decoder revision pending. Returns RECOVER when a reopen should start,
## STUCK when the stall repeats where the last reopen restarted.
func observe(active: bool, seconds: float, now_ms: int) -> String:
	if not active or not is_finite(seconds) or seconds < 0.0:
		reset()
		return NONE
	if _allowance_ms > 0:
		_allowed_until_ms = mini(maxi(_allowed_until_ms, now_ms) + _allowance_ms, now_ms + ALLOWANCE_LIMIT_MS)
		_allowance_ms = 0
	if now_ms < _allowed_until_ms:
		reset()
		return NONE
	if recovered_at >= 0.0 and absf(seconds - recovered_at) > SAME_POSITION_S:
		recovered_at = -1.0
	if since_ms == 0 or seconds != position:
		position = seconds
		since_ms = now_ms
		return NONE
	if now_ms - since_ms < TIMEOUT_MS:
		return NONE
	if recovered_at >= 0.0:
		forget()
		return STUCK
	if now_ms < retry_after_ms:
		return NONE
	reset()
	recovered_at = seconds
	retry_after_ms = now_ms + RETRY_MS
	return RECOVER
