extends RefCounted
## Local lighting choices do not move the shared room or the screen.
const SECTION := "magic_cottage"
const TIMES := {"auto":"Auto","dawn":"Dawn","day":"Day","dusk":"Dusk","night":"Night"}
const WEATHER := ["auto","clear","mist","storm"]
const SIGNATURE := {"starship":"day","snow_cabin":"dawn","city_loft":"night",
	"tea_house":"day","deep_sea":"day","captains_cabin":"dusk","desert_tent":"night",
	"sun_temple":"dusk","tree_house":"dusk","crystal_cave":"day","scholar_studio":"day"}
const PHASES := {"dawn":Vector4(1,0,0,0),"day":Vector4(0,1,0,0),
	"dusk":Vector4(0,0,1,0),"night":Vector4(0,0,0,1)}

static func options(config: ConfigFile, id: String) -> Dictionary:
	var time: String = SIGNATURE.get(id, "day")
	var weather := "auto"
	var volume := 60.
	if config:
		var choice := str(config.get_value(SECTION,id+"_time",time))
		if TIMES.has(choice): time = choice
		choice = str(config.get_value(SECTION,id+"_weather",weather))
		if WEATHER.has(choice): weather = choice
		volume = clampf(float(config.get_value(SECTION,"ambient_volume",volume)),0.,100.)
	var heavy: String = {"snow_cabin":"Snowfall","starship":"Ion storm","deep_sea":"Current",
		"crystal_cave":"Spray","desert_tent":"Sandstorm","sun_temple":"Sandstorm"}.get(id,"Rain")
	var screen_light := bool(config.get_value(SECTION,"screen_light",true)) if config else true
	return {"time":time,"weather":weather,"volume":volume,"heavy":heavy,"screen_light":screen_light}

static func save(config: ConfigFile, id: String, key: String, value: Variant) -> bool:
	if not SIGNATURE.has(id): return false
	if key == "attic_screen_light":
		config.set_value(SECTION,"screen_light",bool(value))
	elif key == "attic_volume":
		config.set_value(SECTION,"ambient_volume",clampf(float(value),0.,100.))
	elif key == "attic_time" and TIMES.has(str(value)):
		config.set_value(SECTION,id+"_time",str(value))
	elif key == "attic_weather" and WEATHER.has(str(value)):
		config.set_value(SECTION,id+"_weather",str(value))
	else: return false
	return true

static func phase(mode: String, hour := -1.) -> Vector4:
	if mode != "auto": return PHASES[mode]
	if hour < 0.:
		var local := Time.get_time_dict_from_system()
		hour = float(local.hour) + float(local.minute)/60.
	if hour < 6.: return PHASES.night.lerp(PHASES.dawn,smoothstep(4.75,6.,hour))
	if hour < 12.: return PHASES.dawn.lerp(PHASES.day,smoothstep(6.,8.,hour))
	if hour < 18.: return PHASES.day.lerp(PHASES.dusk,smoothstep(16.,18.,hour))
	return PHASES.dusk.lerp(PHASES.night,smoothstep(18.,19.75,hour))
