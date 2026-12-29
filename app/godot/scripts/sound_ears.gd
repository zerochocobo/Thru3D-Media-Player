extends RefCounted
## Whose ears surround sound is made for. Everyone's outer ears have a shape of their own, and it decides whether a
## sound seems to come from in front, from behind or from above. The ordinary ones are a dummy head's; whoever
## cannot place sounds with them may do better with one of four real people's (native/mpv/room_sound.h, EarMap).
## They are compared and chosen on a page of their own, sound_ears_page.gd.
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const METHOD := "take_sound_ears"
const KEY := "sound_ears"
const STANDARD := "standard"
const EARS := [STANDARD, "h11", "h12", "h13", "h14"] # As the native player numbers them, by whose they are.
const TITLE := "Fit surround sound to your ears"
const HINT := "Does sound from the front seem to come from behind? Try other ears here."
var ears := STANDARD
var _sent := STANDARD

static func supported(platform: Object) -> bool: return PlatformMethods.supports(platform, METHOD)
static func normalize(value: Variant) -> String: return value if value is String and value in EARS else STANDARD
static func preference(settings: ConfigFile) -> String: return normalize(settings.get_value("audio", KEY, STANDARD))

## What to try someone's ears with: a knock from every direction, one after the other from straight ahead on to the
## right. Asked for by the number in EARS, it is ready a moment later and handed out once.
static func prepare(platform: Object, whose: int) -> void: platform.prepare_sound_ears(whose)
static func take(platform: Object, whose: int) -> PackedByteArray: return platform.take_sound_ears(whose)

## Told when surround sound is about to be heard, so that nobody else pays for working the ears out.
func send(platform: Object) -> void:
	if ears == _sent or not supported(platform): return
	platform.set_sound_ears(EARS.find(ears))
	_sent = ears

func choose(platform: Object, value: Variant) -> void:
	ears = normalize(value)
	send(platform)
