extends RefCounted
## The viewer's own translation service: settings, key, recent batches and
## running totals, shared by live subtitles, film jobs and reading.
## The key lives in memory and in the Android plugin's protected store only:
## never in the settings file, a log line or a report.
const Protocol := preload("res://scripts/translation_llm_protocol.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const I18n := preload("res://scripts/i18n.gd")
const SECTION := "translation_service"
const FIELDS := ["mode", "provider", "base_url", "model", "film_model", "style", "style_custom", "proxy"]
const LOG_LIMIT := 50
const STATS_PATH := "user://translation_stats.json"
const REASONS := ["timeout", "limit", "refused", "thinking", "format", "key", "network", "other"]
## Lines about to be shown go to the model only while it answers this fast.
const URGENT_MEDIAN_MS := 1200
const SAMPLE_LIMIT := 200

static var config := defaults()
## The key of the service in `config`; `keys` holds every service's.
static var key := ""
## Each service the viewer has set up, as it was last used: its address, model and whole-film
## model, so going back to it needs nothing typed again. Written to the settings file.
static var profiles := {}
## Each service's key, by service. Only in memory and in the plugin's protected store.
static var keys := {}
const PROFILE_FIELDS := ["base_url", "model", "film_model"]
## One encrypted store holds every key; a single key for the service in use is kept as it always
## was, so an older version still reads it.
const KEY_STORE_LIMIT := 4096
static var key_invalid := false
static var _save_rejection := Callable()
## Bumped by every change; clients drop work and cached lines from the old setup.
static var revision := 0
static var platform: Object
static var log: Array = []
static var stats := {"since": 0, "engines": {}}
static var stats_path := STATS_PATH
static var _recent_ms: Array = []
static var _stats_dirty_at := 0
## Debug A/B (debug.vrpp.translation.llm 0): leave the service configured but unused.
static var disabled := false
## The current model answered HTTP 400 to a preset's tuned request; it gets the bare one from then on.
static var plain := false
## The current model thinks however it is asked: its requests get room and time for that.
## Found by the test or by an answer that was only thinking; forgotten with any change.
static var thinks := false
## Whether the log keeps what was said and its translation. The lines can be private and
## anyone handed the headset can open the log, so the viewer can turn it off or wipe them.
static var keep_text := true

## The service a viewer starts on: DeepSeek in Chinese, Gemini in every other language.
static func default_provider() -> String:
	return "deepseek" if I18n.language in ["zh", "zh_Hant"] else "gemini"

static func defaults() -> Dictionary:
	var provider := default_provider()
	return {"mode": "microsoft", "provider": provider, "base_url": Protocol.PRESETS[provider].base, "model": Protocol.PRESETS[provider].model, "film_model": "",
		"style": "general", "style_custom": "", "proxy": "direct"}

static func load_settings(settings: ConfigFile, owner: Object = null, save_rejection := Callable()) -> void:
	platform = owner
	_save_rejection = save_rejection
	var stored := {}
	for field in FIELDS:
		if settings.has_section_key(SECTION, field) and settings.get_value(SECTION, field) is String: stored[field] = settings.get_value(SECTION, field)
	config = Protocol.merge_config(defaults(), stored)
	config.mode = "llm" if stored.get("mode") == "llm" else "microsoft"
	profiles = {}
	var kept: Variant = settings.get_value(SECTION, "profiles", {}) if settings.has_section_key(SECTION, "profiles") else {}
	if kept is Dictionary:
		for id: Variant in kept:
			if not str(id) in Protocol.PROVIDERS or not kept[id] is Dictionary: continue
			var fields := {"provider": str(id)}
			for field: String in PROFILE_FIELDS:
				if kept[id].get(field) is String: fields[field] = kept[id][field]
			var merged := Protocol.merge_config(defaults(), fields)
			var tested: bool = kept[id].get("tested") == true and fields.get("base_url") == merged.base_url and fields.get("model") == merged.model
			profiles[str(id)] = {"base_url": merged.base_url, "model": merged.model, "film_model": merged.film_model, "tested": tested}
	keys = read_keys(str(platform.translation_key_load()), str(config.provider)) if Methods.supports(platform, "translation_key_load") else {}
	key = str(keys.get(config.provider, ""))
	# A stored Gemini preset that never had a key was the old starting point, not a choice.
	var fresh := defaults()
	if key.is_empty() and not keys.has(fresh.provider) and fresh.provider != "gemini" and config.provider == "gemini" and config.base_url == Protocol.PRESETS.gemini.base and config.model == Protocol.PRESETS.gemini.model and str(config.film_model).is_empty():
		for field in ["provider", "base_url", "model"]: config[field] = fresh[field]
		if profiles.has(config.provider):
			for field: String in PROFILE_FIELDS: config[field] = profiles[config.provider][field]
		key = str(keys.get(config.provider, ""))
	# The address Ollama used to start from was an example, not anybody's computer.
	if config.provider == "ollama" and config.base_url == "http://192.168.1.2:11434/v1" and str(config.model).is_empty(): config.base_url = ""
	# Old settings can be filled in by a preset or file. Keep the fields for a test,
	# without treating them as proof that the service translated anything.
	key_invalid = false
	_remember(_matches_profile(config))
	keep_text = settings.get_value(SECTION, "log_text", true) != false
	plain = false; thinks = false; revision += 1
	_load_stats()

static func save(settings: ConfigFile) -> void:
	for field in FIELDS: settings.set_value(SECTION, field, str(config[field]))
	settings.set_value(SECTION, "profiles", profiles.duplicate(true))
	settings.set_value(SECTION, "log_text", keep_text)

## Called only after a successful sample translation. Commit exactly the key used by the request.
static func accept_test(incoming: Dictionary, tested_key: String) -> bool:
	return _apply(incoming, Protocol.clean_key(tested_key))

static func apply(incoming: Dictionary) -> bool:
	return _apply(incoming, null)

static func _apply(incoming: Dictionary, tested_key: Variant) -> bool:
	var start := config
	var id := str(incoming.get("provider", config.provider)).to_lower()
	if id != str(config.provider) and profiles.has(id):
		start = config.duplicate(); start.provider = id
		for field: String in PROFILE_FIELDS: start[field] = profiles[id][field]
	var next := Protocol.merge_config(start, incoming)
	next.mode = str(incoming.get("mode", config.mode))
	if next.mode not in ["microsoft", "llm"]: next.mode = "microsoft"
	var tested := _matches_profile(next)
	if tested_key is String:
		if Protocol.endpoint(str(next.base_url)).is_empty() or str(next.model).is_empty(): return false
		if Protocol.PRESETS[next.provider].key and tested_key.is_empty(): return false
		var before := keys.duplicate()
		if tested_key.is_empty(): keys.erase(next.provider)
		else: keys[next.provider] = tested_key
		# A single key must be tagged with its provider when switching to a keyless one.
		if (keys != before or config.provider != next.provider) and not _store_keys(str(next.provider)):
			keys = before
			return false
		tested = true
		next.mode = "llm"
	elif next.mode == "llm" and not tested:
		return false
	var next_key := str(keys.get(next.provider, ""))
	if next != config or next_key != key or tested_key is String:
		config = next; key = next_key; key_invalid = false; plain = false; thinks = false; revision += 1; _recent_ms.clear()
	_remember(tested)
	return true

## The keys as they were stored: a map by service, or one key from before there was a map,
## which belongs to the service that was in use.
static func read_keys(text: String, current: String) -> Dictionary:
	var result := {}
	var raw := text.strip_edges()
	if raw.begins_with("{"):
		var data: Variant = JSON.parse_string(raw)
		var map: Variant = data.get("keys") if data is Dictionary else null
		if map is Dictionary:
			for id: Variant in map:
				var cleaned := Protocol.clean_key(str(map[id])) if map[id] is String else ""
				if str(id) in Protocol.PROVIDERS and not cleaned.is_empty(): result[str(id)] = cleaned
		return result
	var single := Protocol.clean_key(raw)
	if not single.is_empty(): result[current] = single
	return result

static func _store_keys(current: String) -> bool:
	if not Methods.supports(platform, "translation_key_save"): return true
	var text := ""
	if keys.size() == 1 and keys.has(current): text = str(keys[current])
	elif not keys.is_empty(): text = JSON.stringify({"keys": keys})
	if text.to_utf8_buffer().size() > KEY_STORE_LIMIT: return false
	return bool(platform.translation_key_save(text))

static func _matches_profile(candidate: Dictionary) -> bool:
	var id := str(candidate.provider)
	return saved(id) and profiles[id].base_url == candidate.base_url and profiles[id].model == candidate.model

static func _remember(tested: bool) -> void:
	var entry := {"tested": tested}
	for field: String in PROFILE_FIELDS: entry[field] = str(config.get(field, ""))
	profiles[str(config.provider)] = entry

## A rejected replacement in the editor must not disable a different, working credential.
static func reject_key(candidate: Dictionary, rejected: String) -> void:
	var id := str(candidate.provider)
	if not saved(id) or profiles[id].base_url != candidate.base_url or keys.get(id, "") != rejected: return
	profiles[id].tested = false
	if config.provider == id: key_invalid = true
	if _save_rejection.is_valid(): _save_rejection.call()

## A service as it was saved, or as its preset starts.
static func profile(id: String) -> Dictionary:
	if profiles.has(id): return profiles[id]
	return {"base_url": str(Protocol.PRESETS[id].base), "model": str(Protocol.PRESETS[id].model), "film_model": ""}

## What translates live captions now, for the player's listening panel: Microsoft or a service id.
static func choice() -> String:
	if config.mode == "microsoft": return "microsoft"
	# Keep automatic sessions bound to the requested service, without selecting an unusable model.
	return str(config.provider) if ready() else ""

## Only successfully tested services belong in the playback picker.
static func choices() -> Array:
	var result := [{"value": "microsoft", "label": "Microsoft"}]
	for id: String in Protocol.PROVIDERS:
		if not saved(id): continue
		var name := I18n.t("Custom") if id == "custom" else str(Protocol.PRESETS[id].label)
		result.append({"value": id, "label": name + " · " + str(profile(id).model)})
	return result

## The player switching services: only to Microsoft or one saved before.
static func choose(id: String) -> bool:
	if id == choice(): return false
	if id == "microsoft": apply({"mode": "microsoft"}); return true
	if not saved(id): return false
	return apply({"mode": "llm", "provider": id})

## Whether a service has everything it needs to be switched to with one press.
static func saved(id: String) -> bool:
	if not profiles.has(id) or profiles[id].get("tested") != true: return false
	var entry: Dictionary = profiles[id]
	if id == config.provider and (key_invalid or key != keys.get(id, "") or config.model != entry.model or config.base_url != entry.base_url): return false
	if Protocol.endpoint(str(entry.base_url)).is_empty() or str(entry.model).is_empty(): return false
	return not bool(Protocol.PRESETS[id].key) or not str(keys.get(id, "")).is_empty()

static func needs_key() -> bool: return bool(Protocol.PRESETS[config.provider].key)

## What is still to be filled in before the service can be asked: "address", "model", "key" or "".
static func missing() -> String:
	if Protocol.endpoint(str(config.base_url)).is_empty(): return "address"
	if str(config.model).is_empty(): return "model"
	return "key" if needs_key() and key.is_empty() else ""

static func complete() -> bool: return missing().is_empty()

## Whether batches go to the viewer's service right now.
static func ready() -> bool:
	return not disabled and config.mode == "llm" and saved(str(config.provider))

## Whole films may use another model of the same service ("film_model"); empty means the main one.
static func config_for(use: String) -> Dictionary:
	if use != "film" or str(config.get("film_model", "")).is_empty(): return config
	var result := config.duplicate(); result.model = str(config.film_model)
	return result

static func engine(use: String = "") -> String: return Protocol.engine(config_for(use)) if ready() else ""

static func label(use: String = "") -> String:
	return "%s · %s" % [Protocol.PRESETS[config.provider].label, config_for(use).model]

static func key_hint(id: String = "") -> String:
	var value := str(keys.get(id, "")) if not id.is_empty() else key
	return "" if value.is_empty() else "••••" + value.right(4) if value.length() >= 12 else "••••"

static func proxy_for(url: String, route: String = "") -> String:
	if route.is_empty(): route = str(config.proxy)
	if route == "direct" or not Methods.supports(platform, "translation_proxy_for"): return ""
	return str(platform.translation_proxy_for(route, url))

static func urgent_ok() -> bool:
	if _recent_ms.size() < 3: return false
	var sorted := _recent_ms.duplicate(); sorted.sort()
	return int(sorted[int(sorted.size() / 2.0)]) <= URGENT_MEDIAN_MS

static func reason_for(result: int, code: int) -> String:
	if result == HTTPRequest.RESULT_TIMEOUT: return "timeout"
	if code in [401, 403]: return "key"
	if code == 429: return "limit"
	if result != HTTPRequest.RESULT_SUCCESS or code == 0: return "network"
	return "other"

static func text_kept() -> bool: return keep_text and Privacy.mode != Privacy.NONE

## Turning it off also forgets the lines already held.
static func set_keep_text(value: bool) -> void:
	keep_text = value
	if not value: forget_text()

static func forget_text() -> void:
	for row: Dictionary in log: row.pairs = []; row.reply = ""

static func holds_text() -> bool:
	return log.any(func(row: Dictionary) -> bool: return not row.pairs.is_empty() or not str(row.get("reply", "")).is_empty())

## One row for each batch, with what the viewer needs to judge the setup.
## `pairs` (original and translation) and `reply` (what the model wrote) stay in
## memory and are dropped when history is off. `problem` is a fixed code from
## parse_reply() and `missing` how many lines it cost; neither holds any text.
static func record(entry: Dictionary) -> void:
	var row := {"at": Time.get_unix_time_from_system(), "use": str(entry.get("use", "live")), "service": str(entry.get("service", "")),
		"chain": str(entry.get("chain", "")), "lines": int(entry.get("lines", 0)), "ms": int(entry.get("ms", 0)),
		"tokens_in": int(entry.get("tokens_in", 0)), "tokens_out": int(entry.get("tokens_out", 0)),
		"result": str(entry.get("result", "ok")), "problem": str(entry.get("problem", "")), "missing": int(entry.get("missing", 0)),
		"context": int(entry.get("context", 0)), "pairs": [], "reply": ""}
	if text_kept(): row.pairs = entry.get("pairs", []); row.reply = str(entry.get("reply", ""))
	log.push_front(row)
	while log.size() > LOG_LIMIT: log.pop_back()

## Totals for one request to one service. `reason` is empty on success.
static func count(name: String, lines: int, ms: int, reason: String, tokens_in: int = 0, tokens_out: int = 0, llm: bool = false) -> void:
	if int(stats.since) == 0: stats.since = int(Time.get_unix_time_from_system())
	var engines: Dictionary = stats.engines
	if not engines.has(name):
		if engines.size() >= 12: engines.erase(engines.keys()[0])
		engines[name] = {"requests": 0, "ok": 0, "lines": 0, "tokens_in": 0, "tokens_out": 0, "fallback": {}, "ms": []}
	var row: Dictionary = engines[name]
	row.requests = int(row.requests) + 1
	if reason.is_empty():
		row.ok = int(row.ok) + 1; row.lines = int(row.lines) + lines
		var samples: Array = row.ms
		samples.append(ms)
		while samples.size() > SAMPLE_LIMIT: samples.pop_front()
		if llm:
			_recent_ms.append(ms)
			while _recent_ms.size() > 10: _recent_ms.pop_front()
	else:
		var key_name := reason if reason in REASONS else "other"
		row.fallback[key_name] = int(row.fallback.get(key_name, 0)) + 1
	row.tokens_in = int(row.tokens_in) + tokens_in; row.tokens_out = int(row.tokens_out) + tokens_out
	if _stats_dirty_at == 0: _stats_dirty_at = Time.get_ticks_msec()

static func percentile(samples: Array, fraction: float) -> int:
	if samples.is_empty(): return 0
	var sorted := samples.duplicate(); sorted.sort()
	return int(sorted[mini(sorted.size() - 1, int(floor(sorted.size() * fraction)))])

static func reset_stats() -> void:
	stats = {"since": int(Time.get_unix_time_from_system()), "engines": {}}
	_write_stats()

## Called from the frame loop; totals reach the disk at most every ten seconds.
static func flush(force: bool = false) -> void:
	if _stats_dirty_at == 0 or (not force and Time.get_ticks_msec() - _stats_dirty_at < 10000): return
	_write_stats()

static func _write_stats() -> void:
	_stats_dirty_at = 0
	var file := FileAccess.open(stats_path, FileAccess.WRITE)
	if file: file.store_string(JSON.stringify(stats))

static func _load_stats() -> void:
	stats = {"since": 0, "engines": {}}
	if not FileAccess.file_exists(stats_path): return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(stats_path)) != OK or not json.data is Dictionary: return
	var engines: Variant = json.data.get("engines")
	if not engines is Dictionary: return
	stats.since = int(json.data.get("since", 0))
	for name: Variant in engines:
		var row: Variant = engines[name]
		if not name is String or not row is Dictionary or stats.engines.size() >= 12: continue
		var samples := []
		if row.get("ms") is Array:
			for value: Variant in row.ms:
				if (value is float or value is int) and samples.size() < SAMPLE_LIMIT: samples.append(int(value))
		var fallback := {}
		if row.get("fallback") is Dictionary:
			for reason in REASONS:
				if row.fallback.has(reason): fallback[reason] = int(row.fallback[reason])
		stats.engines[name] = {"requests": int(row.get("requests", 0)), "ok": int(row.get("ok", 0)), "lines": int(row.get("lines", 0)),
			"tokens_in": int(row.get("tokens_in", 0)), "tokens_out": int(row.get("tokens_out", 0)), "fallback": fallback, "ms": samples}

## Numbers and names only: safe for a diagnostic report.
static func diagnostics() -> Dictionary:
	var engines := {}
	for name: String in stats.engines:
		var row: Dictionary = stats.engines[name]
		engines[name] = {"requests": row.requests, "ok": row.ok, "lines": row.lines, "fallback": row.fallback,
			"median_ms": percentile(row.ms, 0.5), "p90_ms": percentile(row.ms, 0.9)}
	return {"mode": config.mode, "provider": config.provider, "model": config.model, "host": Protocol.host_class(str(config.base_url)),
		"style": config.style, "proxy": config.proxy, "key": not key.is_empty(), "thinks": thinks, "saved": profiles.keys().filter(func(id): return saved(str(id))), "key_invalid": key_invalid, "engines": engines}
