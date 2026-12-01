extends RefCounted
## Debug builds only: CPU time of named parts of the main thread's frame, summed until read. Device
## probes (perf_sample) report it next to the frame deltas, to tell which part a slow frame spends in.
## Release builds pay one boolean test per call.

static var _enabled := OS.is_debug_build()
static var _sums := {}
static var _counts := {}

static func start() -> int:
	return Time.get_ticks_usec() if _enabled else 0

static func stop(section: String, started: int) -> void:
	if not _enabled: return
	_sums[section] = int(_sums.get(section, 0)) + Time.get_ticks_usec() - started
	_counts[section] = int(_counts.get(section, 0)) + 1

## Microseconds and calls per section since the last take, then starts again.
static func take() -> Dictionary:
	var result := {}
	for section in _sums: result[section] = [_sums[section], _counts[section]]
	_sums = {}; _counts = {}
	return result
