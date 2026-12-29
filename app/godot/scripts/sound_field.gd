extends RefCounted
## How films and songs reach two ears. One choice of the three, so turning on plain stereo always turns the
## others off. The same words and the same control in the sound panel of a film, in the music settings and in
## the app settings. In a headset the speakers beside the ears do as well as headphones, so no text asks for them.
const SceneSound := preload("res://scripts/scene_sound.gd")
const STEREO := "stereo"
const SURROUND := "surround" # A ring of speakers around the head, for tracks with surround channels.
const SCENE := "scene" # The speakers of the scene around the viewer, for every track; the ring where there is none.
const DEFAULT := SURROUND
const KEY := "sound_field"
const MUSIC_KEY := "audio_sound_field"
const TITLE := "Surround sound"
const INFO := "Changing it in a video's audio panel applies to that video only."
const NEEDS_SURROUND := "This audio track has no surround channels"
const FAILED := "Surround sound could not start. Playing in stereo."

static func normalize(value: Variant) -> String:
	return value if value is String and value in [STEREO, SURROUND, SCENE] else DEFAULT

static func choices() -> Array:
	return [{"value": STEREO, "label": "Stereo only", "hint": "All channels are mixed into left and right."},
		{"value": SURROUND, "label": "Virtual surround", "hint": "5.1 and 7.1 sound comes from around you."},
		{"value": SCENE, "label": "Match the scene", "hint": "Sound comes from the screen and speakers of the scene you are in, plain stereo too. For scenes you imported, the size of the room is estimated. Elsewhere it plays as virtual surround."}]

static func preference(settings: ConfigFile) -> String:
	return normalize(settings.get_value("audio", KEY, DEFAULT))

## What the player is to do in this scene: nothing for plain stereo, the ring, or a scene.
static func wanted(choice: String, scene: String) -> String:
	if choice == STEREO: return ""
	return scene if choice == SCENE and not scene.is_empty() else SURROUND

## The words the native player takes for it.
static func order(wish: String) -> String:
	return wish if wish in ["", SURROUND] else SceneSound.describe(wish)
