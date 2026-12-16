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
const REASONS := ["timeout", "limit", "refused", "format", "key", "network", "other"]
## Lines about to be shown go to the model only while it answers this fast.
const URGENT_MEDIAN_MS := 1200
const SAMPLE_LIMIT := 200

static var config := defaults()
static var key := ""
static var key_invalid := false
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

static func load_settings(settings: ConfigFile, owner: Object = null) -> void:
	platform = owner
	var stored := {}
	for field in FIELDS:
		if settings.has_section_key(SECTION, field) and settings.get_value(SECTION, field) is String: stored[field] = settings.get_value(SECTION, field)
	config = Protocol.merge_config(defaults(), stored)
	config.mode = "llm" if stored.get("mode") == "llm" else "microsoft"
	key = Protocol.clean_key(str(platform.translation_key_load())) if Methods.supports(platform, "translation_key_load") else key
	# A stored Gemini preset that never had a key was the old starting point, not a choice.
	var fresh := defaults()
	if key.is_empty() and fresh.provider != "gemini" and config.provider == "gemini" and config.base_url == Protocol.PRESETS.gemini.base and config.model == Protocol.PRESETS.gemini.model and str(config.film_model).is_empty():
		for field in ["provider", "base_url", "model"]: config[field] = fresh[field]
	keep_text = settings.get_value(SECTION, "log_text", true) != false
	key_invalid = false; plain = false; revision += 1
	_load_stats()

static func save(settings: ConfigFile) -> void:
	for field in FIELDS: settings.set_value(SECTION, field, str(config[field]))
	settings.set_value(SECTION, "log_text", keep_text)

## `new_key` null keeps the stored key. Returns false when the key could not be stored.
static func apply(incoming: Dictionary, new_key: Variant = null) -> bool:
	var next := Protocol.merge_config(config, incoming)
	next.mode = str(incoming.get("mode", config.mode))
	if next.mode not in ["microsoft", "llm"]: next.mode = "microsoft"
	var stored := true
	if new_key is String:
		var cleaned := Protocol.clean_key(new_key)
		if Methods.supports(platform, "translation_key_save"): stored = bool(platform.translation_key_save(cleaned))
		if stored: key = cleaned
	if next != config or (new_key is String and stored):
		config = next; key_invalid = false; plain = false; revision += 1; _recent_ms.clear()
	return stored

static func needs_key() -> bool: return bool(Protocol.PRESETS[config.provider].key)

static func complete() -> bool:
	return not Protocol.endpoint(str(config.base_url)).is_empty() and not str(config.model).is_empty() and (not needs_key() or not key.is_empty())

## Whether batches go to the viewer's service right now.
static func ready() -> bool:
	return not disabled and config.mode == "llm" and complete() and not key_invalid

## Whole films may use another model of the same service ("film_model"); empty means the main one.
static func config_for(use: String) -> Dictionary:
	if use != "film" or str(config.get("film_model", "")).is_empty(): return config
	var result := config.duplicate(); result.model = str(config.film_model)
	return result

static func engine(use: String = "") -> String: return Protocol.engine(config_for(use)) if ready() else ""

static func label(use: String = "") -> String:
	return "%s · %s" % [Protocol.PRESETS[config.provider].label, config_for(use).model]

static func key_hint() -> String:
	return "" if key.is_empty() else "••••" + key.right(4) if key.length() >= 12 else "••••"

static func proxy_for(url: String) -> String:
	if str(config.proxy) == "direct" or not Methods.supports(platform, "translation_proxy_for"): return ""
	return str(platform.translation_proxy_for(str(config.proxy), url))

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
	for row: Dictionary in log: row.pairs = []

static func holds_text() -> bool:
	return log.any(func(row: Dictionary) -> bool: return not row.pairs.is_empty())

## One row for each batch, with what the viewer needs to judge the setup.
## `pairs` (original and translation) stay in memory and are dropped when
## history is off.
static func record(entry: Dictionary) -> void:
	var row := {"at": Time.get_unix_time_from_system(), "use": str(entry.get("use", "live")), "service": str(entry.get("service", "")),
		"chain": str(entry.get("chain", "")), "lines": int(entry.get("lines", 0)), "ms": int(entry.get("ms", 0)),
		"tokens_in": int(entry.get("tokens_in", 0)), "tokens_out": int(entry.get("tokens_out", 0)),
		"result": str(entry.get("result", "ok")), "context": int(entry.get("context", 0)), "pairs": []}
	if text_kept(): row.pairs = entry.get("pairs", [])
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
		"style": config.style, "proxy": config.proxy, "key": not key.is_empty(), "key_invalid": key_invalid, "engines": engines}
