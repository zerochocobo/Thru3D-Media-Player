extends RefCounted
## Guidance only. The scanner and its early preview never depend on ready.
## The first well-measured side anchors the ring. Looking toward -Z,
## walking to the right takes the observer from +Z to +X around the target.
const STEP := TAU/8
const TOP_Y := sin(deg_to_rad(48.0))

var mask := 0
var current := -1
var top := false
var bottom := false
var count := 0 # Distinct sides, excluding top and lower-edge evidence.
var ready: bool:
	get: return count==8 and top and bottom
var weak := false
var overhead := false
var lower_camera: bool:
	get: return overhead and count<8 and (top or _overhead_attempts>=2)
var _overhead_attempts := 0
var _zero := 0.0

## The dial follows the live camera even while a depth job is pending or
## rejected. Only accept() may change the anchor or mark an observed area.
func observe(direction: Vector3) -> void:
	current = -1
	overhead = false
	if not direction.is_finite() or direction.is_zero_approx(): return
	var view := direction.normalized()
	overhead = view.y>=TOP_Y-.000001
	if overhead or view.x*view.x+view.z*view.z<.000001: return
	current = 0 if mask==0 else posmod(floori((atan2(view.x,view.z)-_zero)/STEP+.5),8)

func accept(direction: Vector3, evidence: Dictionary) -> void:
	observe(direction)
	_overhead_attempts = _overhead_attempts+1 if overhead else 0
	weak = int(evidence.get("measured",0))<40 or int(evidence.get("area",0))<6
	if overhead:
		if not weak: top = true
		return
	if current<0:
		weak = true
		return
	if weak: return
	if mask==0: _zero = atan2(direction.x,direction.z)
	# A second pass lower down can supply bottom evidence even in a
	# sector that was already covered from chest height.
	if evidence.get("bottom",false): bottom = true
	var bit := 1<<current
	if (mask & bit)==0:
		mask |= bit
		count += 1
