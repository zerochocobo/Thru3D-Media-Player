extends RefCounted
## Surround sound stays where it is when the viewer turns: a voice goes on coming from the screen, not from
## wherever the face points. The player is told in every frame how the head is turned against the picture, or
## against the room that music plays in, and places the speakers by it in the last moment before the headset
## plays them (native/mpv/room_sound.h).
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const METHOD := "set_sound_turn"
const KEY := "sound_stays"
const TITLE := "Sound stays put when you turn"
const HINT := "Voices keep coming from the screen when you turn your head. Turn it off to have the sound turn with you."
var enabled := true
var _sent := {}

static func supported(platform: Object) -> bool: return PlatformMethods.supports(platform, METHOD)
static func preference(settings: ConfigFile) -> bool: return bool(settings.get_value("audio", KEY, true))

## Straight ahead for someone at [from] who faces a flat picture. The speakers of a room stand on its floor
## however high its screen hangs; without a room they tilt with the picture, for watching while lying down.
static func facing(from: Vector3, picture: Transform3D, in_room: bool) -> Basis:
	var way := picture.origin - from
	if in_room: way.y = 0.0
	var up := Vector3.UP if in_room else picture.basis.y.normalized()
	if way.cross(up).length() < 0.05: return picture.basis.orthonormalized() # Right at the screen, or under it.
	return Basis.looking_at(way, up)

func turn(platform: Object, music: bool, ahead: Basis, head: Basis) -> void:
	var now := (head.inverse() * ahead).orthonormalized().get_rotation_quaternion() if enabled else Quaternion.IDENTITY
	if _sent.get(music) == now or not supported(platform): return
	_sent[music] = now
	platform.set_sound_turn(music, now.x, now.y, now.z, now.w)
