extends RefCounted
## One local leader, no input capture. Baton supplies horizontal travel in metres.
## A head turn without a moving hand cannot initiate a gesture.
const TRAVEL := .084
const MIN_HALF := .165
const MAX_HALF := 1.17
const RELEASE := .94
const UNLOCK := 1.38
const COOLDOWN := 5.
const SETTLE := 3.3 # The crowd takes .3 s to fall back into its own sway.

class Stroke:
	var valid := false
	var x := 0.
	var last_raw := 0.
	var bottom := 0.
	var top := 0.
	var extreme := 0.
	var start := 0.
	var centre := 0.
	var radius := .125
	var direction := 0.
	var last_move := 0.
	var turn := 0.
	var peak_time := 0.
	var half_period := .55
	var beats := 0
	var amount := 0.

	func clear() -> void:
		valid = false
		beats = 0
		direction = 0.
		turn = 0.
		amount = 0.

	func sample(raw: float, now: float, dt: float) -> bool:
		if not is_finite(raw):
			clear()
			return false
		# A lost pose returning on the other side of the body is not a beat.
		if not valid or dt > .14 or absf(raw-last_raw) > .072+dt*5.8:
			clear()
			valid = true
			last_raw = raw
			x = raw
			bottom = raw
			top = raw
			centre = x
			extreme = x
			start = x
			last_move = now
			return false
		last_raw = raw
		var before := x
		x = lerpf(x, raw, 1.-exp(-dt*39.))
		if absf(x-before)>dt*.137: last_move = now
		if direction == 0.:
			# Measure the span, even when the first sample was at the centre of a small
			# oscillation. Let older extremes decay so a slow drift does not accumulate.
			bottom = minf(bottom+dt*.055,x)
			top = maxf(top-dt*.055,x)
			if top-bottom<TRAVEL: return false
			start = bottom if x-bottom > top-x else top
			direction = signf(x-start)
			centre = start
			extreme = x
			peak_time = now
			radius = .129
			last_move = now
		if now-last_move>RELEASE:
			clear()
			return false
		if direction*(x-extreme)>0.:
			extreme = x
			peak_time = now
		var flip := false
		var travel := absf(extreme-start)
		# The hysteresis must also admit a wrist-only stroke. Fit amplitude from the
		# completed half-cycle, not from speed, so even a slow change follows the wrist.
		if direction*(extreme-x) > clampf(travel*.12,.019,.047) and travel>=TRAVEL*.85:
			var elapsed := peak_time-turn
			if turn == 0. or elapsed > MAX_HALF or elapsed < MIN_HALF:
				beats = 1
			else:
				var steady := elapsed>=half_period*.51 and elapsed<=half_period*1.88
				if beats<=1 or steady:
					half_period = elapsed if beats<=1 else lerpf(half_period,elapsed,.4)
					beats += 1
				else:
					beats = 1
			turn = peak_time
			centre = (start+extreme)*.5
			radius = clampf(travel*.455,.037,.52)
			start = extreme
			direction *= -1.
			extreme = x
			peak_time = now
			flip = true
		amount = clampf((x-centre)/radius,-1.,1.)
		return flip

var hands: Array[Stroke] = [Stroke.new(), Stroke.new()]
var leader := -1
var wave := 0.
var follow := 0.
var chase := -1.
var response := 0.
var rounds := 0
var _now := 0.
var _show_start := -100.
var _last_lead := -100.
var _length := 2.6
var _armed := true

func reset() -> void:
	for hand in hands: hand.clear()
	wave = 0.
	follow = 0.
	leader = -1
	_show_start = -100.
	_last_lead = -100.
	_armed = true
	chase = -1.
	response = 0.

func advance(delta: float, left: float = INF, right: float = INF) -> void:
	if delta<=0. or not is_finite(delta): return
	_now += delta
	var a := hands[0].sample(left,_now,delta)
	var b := hands[1].sample(right,_now,delta)
	if leader>=0 and hands[leader].direction==0.: leader = -1
	if leader<0:
		if hands[1].direction!=0.: leader = 1
		if hands[0].direction!=0. and (leader<0 or absf(hands[0].amount)>absf(hands[1].amount)):
			leader = 0
	if leader>=0:
		var hand := hands[leader]
		_last_lead = _now
		follow = move_toward(follow,1.,delta*8.)
		wave = lerpf(wave,hand.amount,1.-exp(-delta*59.))
		var edge := a if leader==0 else b
		if edge and hand.beats>=5 and _armed and _now-_show_start>COOLDOWN:
			_armed = false
			_length = clampf(hand.half_period*4.,2.04,4.5)
			_show_start = _now
			rounds += 1
	else:
		follow = move_toward(follow,0.,delta*SETTLE)
		if follow==0.: wave = 0.
		if _now-_last_lead>UNLOCK: _armed = true
	var t := (_now-_show_start)/_length
	chase = t*1.14 if t<1. else -1.
	response = smoothstep(.56,.86,t)*(1.-smoothstep(.86,1.26,t))
