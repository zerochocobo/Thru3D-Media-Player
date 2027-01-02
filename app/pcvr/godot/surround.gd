extends RefCounted
## How a film and the songs are heard: plain stereo, a ring of loudspeakers or those of the scene. The choice and its
## memory are the shared ones (sound_field.gd, film_sound.gd); the decoder does the work (pcvr_surround.h).
## Where Windows has 5.1 or 7.1 loudspeakers, the channels can go to them instead (pcvr_speakers.h).
## So are the switch for sound that stays when the head turns (sound_stage.gd) and the choice of ears (sound_ears.gd).
const SoundField := preload("res://scripts/sound_field.gd")
const META := "pcvr_surround"
const PLACE := "pcvr_surround_place"
const SONGS := "Thru3D Background" # background_audio.gd
enum {AVAILABLE=1,ACTIVE=2,FAILED=4}
## For the film about to open: its decoder works ahead, so it has to know from the first packet.
static var next := ""
const SPEAKERS := "pc_speakers" # the setting
const SPEAKERS_TITLE := "Play through 5.1/7.1 speakers"
const SPEAKERS_INFO := "Each channel goes to its own speaker. Leave it off when you listen in the headset or with headphones."
const SPEAKERS_MISSING := "Windows is set to stereo. Choose 5.1 or 7.1 in the Windows sound settings first."
static var speakers := false

## 6 or 8 loudspeakers, or none when that is off, or Windows has no more than two.
static func loud() -> int: return around() if speakers else 0
static func around() -> int:
	var pairs := AudioServer.get_bus_channels(0)
	return 8 if pairs>=4 else 6 if pairs==3 else 0

static func order(wish: String) -> String:
	return "speakers:%d"%loud() if loud() and not wish.is_empty() else SoundField.order(wish)

static func expect(uri: String,video: Node) -> void:
	var sound: RefCounted = video.film_sound
	var choice: String = sound.choice if uri==video.local_uri else sound.memory.choice(uri,sound.preference)
	next = order(SoundField.wanted(choice,sound.scene))

static func mark(stream: Object) -> void: stream.set_meta(META,next)

## Every frame. True when what the menu says about it has changed.
static func tell(sound: RefCounted,texture: Texture2D,session: int) -> bool:
	sound.send(null,session)
	var place: String = SoundField.wanted(sound.choice,sound.scene)
	var known := "%d %s"%[loud(),place]
	if str(texture.get_meta(PLACE,"-"))!=known:
		texture.set_meta(PLACE,known)
		texture.set_meta(META,order(place))
	var state := int(texture.get_meta("pcvr_surround_state",0))
	return sound.observe({"surround_available":state&AVAILABLE!=0,"surround_active":state&ACTIVE!=0,"surround_serial":1,
		"surround_error":"surround_filter_unavailable" if state&FAILED else ""})

static func turn(music: bool,head: Quaternion) -> void: ClassDB.class_call_static("PcvrRoom","turn",music,head)
static func ears(whose: int) -> void: ClassDB.class_call_static("PcvrRoom","ears",whose)
static func prepare_ears(whose: int) -> void: ClassDB.class_call_static("PcvrRoom","prepare",whose)
static func take_ears(whose: int) -> PackedByteArray: return ClassDB.class_call_static("PcvrRoom","take",whose)

## Songs reach the loudspeakers as two channels, so only a scene changes them.
static func songs(order: String) -> void:
	var bus := AudioServer.get_bus_index(SONGS)
	if bus<0 or not ClassDB.class_exists("PcvrRoom"): return
	if order==SoundField.SURROUND: order = ""
	for i in AudioServer.get_bus_effect_count(bus):
		var effect := AudioServer.get_bus_effect(bus,i)
		if effect.is_class("PcvrRoom"):
			effect.set_place(order)
			return
	if order.is_empty(): return
	var room: AudioEffect = ClassDB.instantiate("PcvrRoom")
	AudioServer.add_bus_effect(bus,room,0) # before the limiter
	room.set_place(order)
