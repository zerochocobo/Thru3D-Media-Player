extends RefCounted
## The bus every film plays on: only the front pair of loudspeakers, however many Windows has (pcvr_ears.h).
const BUS := "Thru3D-Film"

static func bus() -> StringName:
	if AudioServer.get_bus_index(BUS)<0:
		if not ClassDB.class_exists("PcvrEars"): return &"Master"
		var index := AudioServer.bus_count
		AudioServer.add_bus()
		AudioServer.set_bus_name(index,BUS)
		AudioServer.add_bus_effect(index,ClassDB.instantiate("PcvrEars"))
	return BUS

## Something that remembers the last seconds of a bus, to be read as with the engine's AudioEffectCapture.
static func recorder(seconds: float) -> AudioEffect:
	if ClassDB.class_exists("PcvrEars"):
		var held: AudioEffect = ClassDB.instantiate("PcvrEars")
		held.hold(int(AudioServer.get_mix_rate()*seconds))
		return held
	var capture := AudioEffectCapture.new()
	capture.buffer_length = seconds
	return capture
