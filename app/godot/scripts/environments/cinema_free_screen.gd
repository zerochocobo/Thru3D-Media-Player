extends RefCounted
## Centre, size and horizontal arc are independent. In the television room and on the beach the room
## fixes the orientation; on the terrace the picture is carried around the seat and turns to face it.
## Coordinates are the scene's, stable across reseating and recentering.
const Surface := preload("res://scripts/media_surface.gd")
const VHS := "vhs_cinema"
const BEACH := "private_beach"
const TERRACE := "aegean_terrace"
const MIN_SIZE := .10
const MAX_SIZE := 3.0
const OFFSET := .035
## How near and far from the seat, how low and high a picture may be carried around it.
const REACH := Vector2(1., 40.)
const LOWEST := deg_to_rad(-35.)
const HIGHEST := deg_to_rad(60.)
var scene := ""
var pose := Transform3D.IDENTITY
var factor := 1.
var envelope := Vector2.ONE
var arc := 0.
var home := Vector3.ZERO
## Carried around the seat: always upright, and standing on its foot, so that another film or another
## size keeps the line the viewer put it on.
var orbit := false
var seat := Vector3.ZERO
var foot := Vector3.ZERO
var rise := 0.
var _bounds := Vector2.ONE
var _turned := 0.

func attach(id: String, screen: Dictionary, cfg: ConfigFile, base: Vector2, initial: float, drop: float, radius: float) -> void:
	if scene == id: return
	scene = id
	var p: Array = screen.position
	var basis := Basis(Vector3.UP, float(screen.get("yaw", 0.))) * Basis(Vector3.RIGHT, float(screen.get("pitch", 0.)))
	home = Vector3(p[0],p[1],p[2]) + basis.z * OFFSET
	envelope = Vector2(screen.width,screen.height)
	arc = rad_to_deg(envelope.x / radius) if radius > 0. else 0.
	var degrees: Variant = cfg.get_value(scene, "free_screen_curve_degrees", arc)
	if (degrees is float or degrees is int) and is_finite(degrees):
		arc = clampf(degrees, 0., Surface.MAX_CURVE)
	factor = initial
	orbit = screen.has("faces")
	var saved: Variant = cfg.get_value(scene, "free_screen_placement", Vector4.ZERO)
	var usable: bool = saved is Vector4 and saved.is_finite() and saved.w >= MIN_SIZE and saved.w <= MAX_SIZE
	if orbit:
		seat = screen.faces
		_turned = NAN
		foot = home - Vector3.UP * envelope.y * .5
		if usable: factor = saved.w
		_stand(base)
		if usable: _carry(Vector3(saved.x, saved.y, saved.z) + Vector3.UP * rise)
		return
	pose = Transform3D(basis, home - basis.y * base.y * fit(base) * (1. - initial) * drop)
	if usable:
		pose.origin = Vector3(saved.x,saved.y,saved.z)
		factor = saved.w

func fit(base: Vector2) -> float:
	return minf(envelope.x / maxf(base.x,.001), envelope.y / maxf(base.y,.001))

func distance(eye: Vector3) -> float:
	return eye.distance_to(pose.origin) if orbit else (eye - pose.origin).dot(pose.basis.z)

func range_at(eye: Vector3) -> Vector2:
	if orbit: return REACH
	return Vector2(.3, maxf(.4, eye.z - OFFSET) if scene == VHS else 50.)

## Upright on its foot, turned to the seat.
func _stand(bounds: Vector2) -> void:
	_bounds = bounds
	rise = bounds.y * fit(bounds) * factor * .5
	pose = Transform3D(Basis(Vector3.UP, atan2(seat.x - foot.x, seat.z - foot.z)), foot + Vector3.UP * rise)

func _carry(centre: Vector3) -> void:
	var away := centre - seat
	var flat := Vector2(away.x, away.z)
	# Straight overhead there is no direction to face; keep the one it had.
	var heading := flat.normalized() if flat.length() > .01 else -Vector2(pose.basis.z.x, pose.basis.z.z).normalized()
	var height := clampf(atan2(away.y, flat.length()), LOWEST, HIGHEST)
	var reach := clampf(away.length(), REACH.x, REACH.y)
	foot = seat + Vector3(heading.x * cos(height), sin(height), heading.y * cos(height)) * reach - Vector3.UP * rise
	_stand(_bounds)

func change(cfg: ConfigFile, center: Vector3, size: float) -> void:
	if not center.is_finite() or not is_finite(size): return
	if orbit:
		if not center.is_equal_approx(pose.origin): _carry(center)
		factor = clampf(size, MIN_SIZE, MAX_SIZE)
		_stand(_bounds)
		cfg.set_value(scene, "free_screen_placement", Vector4(foot.x, foot.y, foot.z, factor))
		return
	factor = clampf(size, MIN_SIZE, MAX_SIZE)
	if scene == VHS:
		# Keep the picture in front of the TV and inside the small room.
		center = center.clamp(Vector3(-1.8,.08,OFFSET), Vector3(1.8,2.38,3.0))
	pose.origin = center
	cfg.set_value(scene, "free_screen_placement", Vector4(center.x,center.y,center.z,factor))

func set_curve(cfg: ConfigFile, degrees: float) -> void:
	arc = clampf(degrees, 0., Surface.MAX_CURVE)
	cfg.set_value(scene, "free_screen_curve_degrees", arc)

func sync(video: Node3D) -> void:
	var base: Vector2 = video.screen_base_at(video.base_screen_rotation if orbit else 0.)
	if orbit:
		# The film's own rotation stays with the film. What it covers then has to fit.
		var rotation := deg_to_rad(video.base_screen_rotation)
		base = Vector2(Surface.curve_span(base, rotation), Surface.curve_span(Vector2(base.y, base.x), rotation))
		_stand(base)
	var scale := fit(base) * factor
	var radius := base.x * scale / deg_to_rad(arc) if arc > 0. else 0.
	video.cinema.enabled = false
	video.screen_preset = ""
	if not is_equal_approx(video.screen_scale, scale) or not is_equal_approx(video.screen_curve, arc) \
			or not is_equal_approx(video.curve_radius, radius) or (video.base_screen_rotation != _turned if orbit else video.screen_rotation != 0):
		video.screen_scale = scale
		video.screen_curve = arc
		video.curve_radius = radius
		if orbit: _turned = video.base_screen_rotation
		else: video.screen_rotation = 0.
		video._apply_geometry()
	if not (video.global_transform * video.flat_pose).is_equal_approx(pose):
		video.set_flat_world_pose(pose)

func page_screen(source: Dictionary) -> Dictionary:
	var screen := source.duplicate()
	# A page has the shape of the whole screen, whatever film the picture was last cut for.
	var centre := foot + Vector3.UP * envelope.y * factor * .5 if orbit else pose.origin
	var p := centre - pose.basis.z * OFFSET
	screen.position = [p.x,p.y,p.z]
	screen.width = envelope.x * factor
	screen.height = envelope.y * factor
	if orbit: screen.yaw = pose.basis.get_euler().y
	return screen
