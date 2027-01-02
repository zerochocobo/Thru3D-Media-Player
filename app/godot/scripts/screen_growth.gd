extends RefCounted
## "Gets larger" when pushed away: the screen takes its size from its distance, and comes back to
## the size it had when it is pulled back.
##  - Up to STEADY_REACH it looks the same size. Both eyes still tell that it moved, so it reads as
##    a larger screen farther off.
##  - Beyond, both eyes see nearly the same and nothing would seem to move, so the picture itself
##    widens: slowly at first, at its full rate from FULL_REACH on. An ordinary 16:9 screen becomes
##    22 m wide at 18 m and 32 m at 24 m, the two giant screens of screen_presets.gd.
const STEADY_REACH := 5.0
const FULL_REACH := 8.0
const RATE := 0.3
## An ordinary screen needs 46 times its size at the far limit; this leaves room for a larger one.
const SCALE_LIMIT := 90.0

## What a size limit cut off, so that the way back does not start from the cut size: [shown, meant].
var _cut := Vector2.ZERO

## The size a screen has at a distance, next to its sizes at other distances.
static func size_at(distance: float) -> float:
	var beyond := log(maxf(distance, 0.001) / STEADY_REACH)
	if beyond <= 0.0: return distance
	var ramp := log(FULL_REACH / STEADY_REACH)
	return distance * exp(RATE * (beyond * beyond / (2.0 * ramp) if beyond < ramp else beyond - ramp * 0.5))

func resize(surface: Node3D, before: float, after: float) -> void:
	if not is_finite(before) or not is_finite(after) or before <= 0.0 or after <= 0.0: return
	var meant: float = _cut.y if _cut != Vector2.ZERO and is_equal_approx(_cut.x, surface.screen_scale) else surface.screen_scale
	meant *= size_at(after) / size_at(before)
	surface.set_screen_scale(meant)
	_cut = Vector2.ZERO if is_equal_approx(surface.screen_scale, meant) else Vector2(surface.screen_scale, meant)
