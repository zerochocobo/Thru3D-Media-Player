extends RefCounted
## Far screens only. The owner tests the actual image and foreground UI first.
const Media := preload("res://scripts/media_surface.gd")
const Resize := preload("res://scripts/environments/cinema_picture_resize.gd")
const Bend := preload("res://scripts/web_browser_bend.gd")
const Beam := preload("res://scripts/pointer_ray.gd")
const MIN_SCALE := 0.1

var bracket: MeshInstance3D
var beam: MeshInstance3D

static func frame(size: Vector2, corner: int, shape: Dictionary) -> Transform3D:
	var xy := size * Vector2(.5 if corner % 2 else -.5, .5 if corner < 2 else -.5)
	if not shape.is_empty(): return Bend.frame(xy, shape.radius, shape.mode)
	return Transform3D(Basis.IDENTITY, Vector3(xy.x, xy.y, 0))

static func pick(pose: Transform3D, size: Vector2, shape: Dictionary, origin: Vector3, direction: Vector3) -> Dictionary:
	if not origin.is_finite() or not direction.is_finite() or direction.length_squared() < .000001: return {}
	if direction.dot(pose.basis.z) >= 0.0 or (origin - pose.origin).dot(pose.basis.z) <= 0.0: return {}
	var closest := Media.CORNER_ANGLE
	var hit := {}
	for corner in 4:
		var offset: Vector3 = pose * frame(size, corner, shape).origin - origin
		var angle := direction.angle_to(offset)
		if angle < closest:
			closest = angle
			var distance := offset.length()
			hit = {"corner": corner, "distance": distance, "point": origin + direction.normalized() * distance}
	return hit

static func begin(pose: Transform3D, size: Vector2, corner: int, ray: Array, factor: float,
		shape: Dictionary = {}, panel: Dictionary = {}) -> Dictionary:
	# Beach/free screens keep their arc. In the hall the minimum radius can limit it.
	var fixed_arc: bool = panel.is_empty() or panel.free or panel.beach
	return Resize.begin_panel(pose, size, corner, ray, factor, 0.0, panel.get("degrees", 0.0),
		frame(size, corner, shape).origin if fixed_arc else null)

static func scale_at(capture: Dictionary, ray: Array) -> float:
	var factor := Resize.size_at(capture, ray, MIN_SCALE)
	return float(capture.size) if absf(factor - capture.size) < .00001 else factor

func hide() -> void:
	if is_instance_valid(bracket): bracket.hide()
	if is_instance_valid(beam): beam.hide()

func show_corner(parent: Node3D, pose: Transform3D, size: Vector2, shape: Dictionary, corner: int,
		eye: Vector3, ray: Variant = null) -> Vector3:
	if not is_instance_valid(bracket):
		bracket = MeshInstance3D.new()
		bracket.mesh = Media._bracket()
		bracket.material_override = Media.bracket_material()
		bracket.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(bracket)
	var world := pose * frame(size, corner, shape)
	bracket.global_transform = Media.bracket_pose(corner, world, eye.distance_to(world.origin))
	bracket.show()
	# Browser windows already draw their own pointer.
	if ray != null:
		if not is_instance_valid(beam):
			beam = Beam.create(Color.WHITE, 6)
			parent.add_child(beam)
		Beam.draw(beam, ray[0], ray[0] + ray[1].normalized() * ray[0].distance_to(world.origin))
		beam.show()
	return world.origin
