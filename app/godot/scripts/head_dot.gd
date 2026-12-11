extends RefCounted
## The quiet dot of a ray from the head (eyes, mouse, head pointing). It sits where the viewer looks,
## so it is smaller than a controller's dot, white and see-through for either hand; a faint dark edge
## keeps it findable on a white page or a light theme.
const SCALE := 0.7
const ALPHA := 0.6
const PRESSED_ALPHA := 0.85
const RIM_SCALE := 1.35
const RIM_ALPHA := 0.35
## Hand -> its dot is not drawn: the eyes point with it and the viewer keeps the dot off (main.gd).
## The eyes' own jitter shows in a dot that follows them; what they are on lights up without one.
static var unseen := {}

static func shown(hand: String) -> bool: return not unseen.get(hand, false)

static func color(opacity: float = 1.0, pressed: bool = false) -> Color:
	return Color(1, 1, 1, opacity * (PRESSED_ALPHA if pressed else ALPHA))

static func rim_color(opacity: float = 1.0) -> Color:
	return Color(0, 0, 0, opacity * RIM_ALPHA)

## The dark edge, shown only while [param dot] is a head's; follows the dot's place, size and visibility.
static func add_rim(dot: MeshInstance3D) -> MeshInstance3D:
	var rim := MeshInstance3D.new()
	rim.mesh = dot.mesh
	rim.scale = Vector3.ONE * RIM_SCALE
	var material := dot.material_override.duplicate() as StandardMaterial3D
	material.albedo_color = rim_color()
	material.render_priority -= 1
	rim.material_override = material
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rim.visible = false
	dot.add_child(rim)
	return rim
