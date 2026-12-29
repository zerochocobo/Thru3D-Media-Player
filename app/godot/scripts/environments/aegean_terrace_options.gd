extends RefCounted
## What the viewer chose for the terrace. The scene menu reads it before the terrace itself is loaded.
const SECTION := "aegean_terrace"
const TIMES: Array[String] = ["auto", "dusk", "night"]
const VOLUME := 45.

static func read(cfg: ConfigFile) -> Dictionary:
	var time := str(cfg.get_value(SECTION, "time_mode", "auto"))
	var pool: Variant = cfg.get_value(SECTION, "pool_reflection", true)
	var volume: Variant = cfg.get_value(SECTION, "ambient_volume", VOLUME)
	return {"time": time if time in TIMES else "auto", "pool": pool if pool is bool else true,
		"volume": clampf(float(volume), 0., 100.) if (volume is float or volume is int) and is_finite(float(volume)) else VOLUME}

## Whether that was a choice there is.
static func write(cfg: ConfigFile, key: String, value: Variant) -> bool:
	match key:
		"terrace_time":
			if not value is String or value not in TIMES: return false
			cfg.set_value(SECTION, "time_mode", value)
		"terrace_pool":
			if not value is bool: return false
			cfg.set_value(SECTION, "pool_reflection", value)
		"terrace_volume":
			if not (value is float or value is int) or not is_finite(float(value)): return false
			cfg.set_value(SECTION, "ambient_volume", clampf(float(value), 0., 100.))
		_: return false
	return true
