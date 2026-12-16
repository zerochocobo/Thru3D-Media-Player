extends RefCounted
## The room fixes the orientation. Centre, size and horizontal arc are independent.
## Cinema and beach coordinates are stable across reseating and recentering.
const Surface := preload("res://scripts/media_surface.gd")
const VHS := "vhs_cinema"
const BEACH := "private_beach"
const MIN_SIZE := .10
const MAX_SIZE := 3.0
const OFFSET := .035
var scene := ""
var pose := Transform3D.IDENTITY
var factor := 1.
var envelope := Vector2.ONE
var arc := 0.
var home := Vector3.ZERO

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
	pose = Transform3D(basis, home - basis.y * base.y * fit(base) * (1. - initial) * drop)
	var saved: Variant = cfg.get_value(scene, "free_screen_placement", Vector4.ZERO)
	if saved is Vector4 and saved.is_finite() and saved.w >= MIN_SIZE and saved.w <= MAX_SIZE:
		pose.origin = Vector3(saved.x,saved.y,saved.z)
		factor = saved.w

func fit(base: Vector2) -> float:
	return minf(envelope.x / maxf(base.x,.001), envelope.y / maxf(base.y,.001))

func distance(eye: Vector3) -> float:
	return (eye - pose.origin).dot(pose.basis.z)

func range_at(eye: Vector3) -> Vector2:
	return Vector2(.3, maxf(.4, eye.z - OFFSET) if scene == VHS else 50.)

func change(cfg: ConfigFile, center: Vector3, size: float) -> void:
	if not center.is_finite() or not is_finite(size): return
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
	var base: Vector2 = video._screen_base
	var scale := fit(base) * factor
	var radius := base.x * scale / deg_to_rad(arc) if arc > 0. else 0.
	video.cinema.enabled = false
	video.screen_preset = ""
	if not is_equal_approx(video.screen_scale, scale) or not is_equal_approx(video.screen_curve, arc) \
			or not is_equal_approx(video.curve_radius, radius) or video.screen_rotation != 0:
		video.screen_scale = scale
		video.screen_curve = arc
		video.curve_radius = radius
		video.screen_rotation = 0.
		video._apply_geometry()
	if not (video.global_transform * video.flat_pose).is_equal_approx(pose):
		video.set_flat_world_pose(pose)

func page_screen(source: Dictionary) -> Dictionary:
	var screen := source.duplicate()
	var p := pose.origin - pose.basis.z * OFFSET
	screen.position = [p.x,p.y,p.z]
	screen.width = envelope.x * factor
	screen.height = envelope.y * factor
	return screen
