extends RefCounted
## Frame interpolation on Windows: the shared timeline says which two frames, and how far between
## them, this refresh shows. The shared shaders draw it into a texture the picture passes read.
const Timeline := preload("res://scripts/pair_interpolation.gd")

var timeline: RefCounted = Timeline.new()
var output: ImageTexture
var failed := false
var total := 0 # distinct pictures drawn while interpolating
var made := 0 # of those, pictures drawn between two frames
var _source: Texture2D
var _size := Vector2i.ZERO
var _eyes := 1
var _pts := -1
var _serial := -1
var _shown := []
# Godot's frames start a little early or late. The picture's motion follows an even clock.
var _clock := 0
var _period := 11_111_111.0
var _ticks := 0

func clear(driver: Object = null) -> void:
	if driver: driver.interpolate_release()
	timeline = Timeline.new()
	output = null
	_source = null
	_shown = []
	_pts = -1
	_clock = 0

func delay_ms() -> float: return timeline.delay_ns/1e6 if output else 0.0

static func refresh_rate() -> float:
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	return xr.display_refresh_rate if xr and xr.is_initialized() else 0.0

## An even time for this refresh, in nanoseconds: whole refreshes on from the last one.
func advance(now_ns: int, rate: float) -> int:
	var gap := now_ns-_ticks
	_ticks = now_ns
	if _clock==0 or gap<=0 or gap>250_000_000:
		_clock = now_ns
		return _clock
	if rate>1.0: _period = 1e9/rate
	else: _period = lerpf(_period,clampf(gap,2e6,5e7),0.05)
	var step := maxi(1,roundi((now_ns-_clock)/_period))
	_clock += roundi(step*_period)
	_clock += roundi((now_ns-_clock)*0.05)
	return _clock

## Returns whether the picture in [output] changed.
func tick(driver: Object, frame: Texture2D, size: Vector2i, eyes: int, pts: int, serial: int, speed: float, playing: bool, limited: bool) -> bool:
	var now := advance(Time.get_ticks_usec()*1000,refresh_rate())
	if frame!=_source or size!=_size or eyes!=_eyes:
		clear(driver)
		_clock = now
		_source = frame
		_size = size
		_eyes = eyes
	if not output: output = ImageTexture.create_from_image(Image.create_empty(size.x,size.y,false,Image.FORMAT_RGBA8))
	# A depth map that arrives late redraws a paused pair. While playing the next frame carries it.
	if pts!=_pts or (serial!=_serial and not playing):
		_pts = pts
		_serial = serial
		var next: Vector2i = timeline.push(pts*1000,now,roundi(_period),speed)
		if not driver.interpolate_push(RenderingServer.texture_get_native_handle(frame.get_rid()),size,next.x,next.y,eyes):
			failed = true
			return false
	var pick: Dictionary = timeline.pick(now,speed)
	if pick.is_empty(): return false
	var between: bool = pick.after>=0 and pick.phase>0.0 and pick.phase<1.0
	if playing: timeline.paced(now,roundi(_period))
	if not timeline.output_due(now,playing and limited): return false
	var shown := [pick.before,pick.after if between or pick.phase>=1.0 else -1,pick.phase]
	if shown==_shown: return false
	var phase: float = driver.interpolate_draw(RenderingServer.texture_get_native_handle(output.get_rid()),pick.before,pick.after,pick.phase)
	if phase<0.0:
		failed = true
		return false
	_shown = shown
	if playing:
		total += 1
		if phase>0.0 and phase<1.0: made += 1
	return true
