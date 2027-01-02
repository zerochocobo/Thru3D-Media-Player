extends RefCounted
## OpenAI-compatible chat requests for subtitle translation: presets, prompt,
## request body, reply checks. Pure; no network, settings or media access.
const NarrationLanguages := preload("res://scripts/narration_languages.gd")
const SpokenLanguages := preload("res://scripts/spoken_languages.gd")
const STYLE_LIMIT := 500
const CONTEXT_LINES := 6
const CONTEXT_SECONDS := 30.0
const MAX_OUTPUT_TOKENS := 1200
## A whole-film task is in no hurry and has the film's text at hand: larger batches,
## the lines before with the translations already chosen, and the lines that follow.
const FILM_BATCH := 24
const FILM_EARLIER := 8
const FILM_LATER := 4
const FILM_OUTPUT_TOKENS := 4000
## A model that thinks however it is asked spends tokens before it answers: this much more,
## and the time to spend them. Live captions still wait only their 4 s; whole films are its use.
const THINKING_TOKENS := 8000
const THINKING_WAIT := 180.0

## `extra` is merged into the request body: each service names "no reasoning"
## differently, and a custom endpoint gets nothing it may reject. Models and
## fields follow each service's own documentation as read on 2026-12-16:
## all three answer with reasoning unless told otherwise, which a subtitle cannot wait for.
## `limit` names the output cap; `temperature` false leaves it out for models that take only their default.
const PRESETS := {
	"gemini": {"label": "Gemini", "base": "https://generativelanguage.googleapis.com/v1beta/openai", "model": "gemini-3.5-flash-lite", "key": true, "extra": {"reasoning_effort": "minimal"}},
	"openai": {"label": "OpenAI", "base": "https://api.openai.com/v1", "model": "gpt-6-luna", "key": true, "extra": {"reasoning_effort": "none"}, "limit": "max_completion_tokens", "temperature": false},
	"deepseek": {"label": "DeepSeek", "base": "https://api.deepseek.com", "model": "deepseek-flash", "key": true, "extra": {"thinking": {"type": "disabled"}}},
	"openrouter": {"label": "OpenRouter", "base": "https://openrouter.ai/api/v1", "model": "", "key": true, "extra": {}},
	# No address to start from: a made-up one looks like a setting and gets asked. `address` is what
	# the form fills in around the computer's IP. "none" turns thinking off where the model can.
	"ollama": {"label": "Ollama", "base": "", "model": "", "key": false, "extra": {"reasoning_effort": "none"}, "address": {"port": 11434, "path": "/v1"}},
	"custom": {"label": "Custom", "base": "", "model": "", "key": false, "extra": {}},
}
const PROVIDERS := ["gemini", "openai", "deepseek", "openrouter", "ollama", "custom"]

## Sent as written; the menu shows translated names for the ids.
const STYLES := {
	"general": "",
	"daily": "Everyday conversation. Use plain, natural spoken language.",
	"variety": "A variety show or live stream chat. Keep jokes, teasing, exaggeration and interjections lively. Leave performer names and nicknames as they are.",
	"anime": "Animation. Keep each character's way of speaking, honorifics and catchphrases consistent.",
	"intimate": "Adult content with intimate dialogue. Translate directly and completely. Do not soften, censor or leave anything out.",
}
const STYLE_IDS := ["general", "daily", "variety", "anime", "intimate", "custom"]
const LANGUAGE_NAMES := {"zh-Hans": "Simplified Chinese", "zh-Hant": "Traditional Chinese"}

static func language_name(code: String) -> String:
	if LANGUAGE_NAMES.has(code): return LANGUAGE_NAMES[code]
	return str(NarrationLanguages.NAMES.get(code, NarrationLanguages.TRANSLATED_ONLY.get(code, SpokenLanguages.english(code))))

## Users paste either the base or the whole path; both end at /chat/completions.
static func endpoint(base: String) -> String:
	var url := base.strip_edges()
	while url.ends_with("/"): url = url.left(-1)
	if not (url.begins_with("https://") or url.begins_with("http://")) or url.get_slice("/", 2).is_empty(): return ""
	if " " in url or "\n" in url or "\t" in url or url.length() > 400: return ""
	if url.ends_with("/chat/completions"): return url
	if url.ends_with("/models"): url = url.left(-7)
	return url + "/chat/completions"

static func models_endpoint(base: String) -> String:
	var url := endpoint(base)
	return "" if url.is_empty() else url.left(-"/chat/completions".length()) + "/models"

## The address as the form shows it: http | https, the host, the port and the path. An
## empty address gives the service's own starting scheme and path.
static func split_base(base: String, provider: String = "custom") -> Dictionary:
	var preset: Dictionary = PRESETS.get(provider, {}).get("address", {})
	var parts := {"https": not preset.has("port"), "host": "", "port": "", "path": str(preset.get("path", ""))}
	var url := base.strip_edges()
	var mark := url.find("://")
	if mark < 0: return parts
	parts.https = url.left(mark).to_lower() == "https"
	var rest := url.substr(mark + 3)
	var slash := rest.find("/")
	var authority := rest if slash < 0 else rest.left(slash)
	var path := "" if slash < 0 else rest.substr(slash)
	while path.ends_with("/"): path = path.left(-1)
	var colon := authority.rfind(":")
	if colon > authority.rfind("]") and colon > authority.rfind("@"):
		parts.port = authority.substr(colon + 1); authority = authority.left(colon)
	parts.host = authority; parts.path = path
	return parts

static func join_base(parts: Dictionary) -> String:
	var host := str(parts.get("host", ""))
	if host.is_empty(): return ""
	var port := str(parts.get("port", ""))
	return ("https://" if parts.get("https", false) else "http://") + host + (":" + port if not port.is_empty() else "") + str(parts.get("path", ""))

## The port a blank port field stands for.
static func default_port(parts: Dictionary, provider: String = "custom") -> int:
	var preset: Dictionary = PRESETS.get(provider, {}).get("address", {})
	if preset.has("port") and not parts.get("https", false): return int(preset.port)
	return 443 if parts.get("https", false) else 80

static func _home_network(host: String) -> bool:
	return host_class("http://" + host) == "local" or ("." not in host and not host.begins_with("["))

static func home_network(base: String) -> bool:
	var host := str(split_base(base).host).to_lower()
	return not host.is_empty() and _home_network(host)

## "localhost" on a headset is the headset.
static func loopback(base: String) -> bool:
	var host := str(split_base(base).host).to_lower()
	return host == "localhost" or host.begins_with("127.") or host == "[::1]"

## What a viewer typed for an address, made into one the service answers at: a bare IP or
## name gets its scheme (plain http inside the home network), Ollama its port, and a server on
## the home network the /v1 path. `chosen` is what the form already shows (https, port, path),
## kept unless the text says otherwise. A whole URL is taken as written. "" when it is no address.
static func normalize_base(text: String, provider: String = "custom", chosen: Dictionary = {}) -> String:
	var url := text.strip_edges()
	for pair: Array in [["：", ":"], ["。", "."], ["／", "/"], ["　", " "]]: url = url.replace(pair[0], pair[1])
	url = url.strip_edges()
	if url.is_empty() or url.length() > 400 or " " in url or "\n" in url or "\t" in url: return ""
	var whole := "://" in url
	if whole and not (url.to_lower().begins_with("http://") or url.to_lower().begins_with("https://")): return ""
	var typed := split_base(url if whole else "http://" + url)
	var host := str(typed.host).to_lower()
	if host.is_empty() or host.ends_with("."): return ""
	var port := str(typed.port)
	if port.is_empty() and str(url if not whole else url.get_slice("://", 1)).get_slice("/", 0).ends_with(":"): return ""
	if not port.is_empty() and (not port.is_valid_int() or int(port) < 1 or int(port) > 65535): return ""
	var preset: Dictionary = PRESETS.get(provider, {}).get("address", {})
	var parts := {"host": host, "https": typed.https, "port": port, "path": str(typed.path)}
	if not whole:
		parts.https = bool(chosen.https) if chosen.get("https") is bool else not _home_network(host)
		if port.is_empty(): parts.port = str(chosen.get("port", ""))
		if str(typed.path).is_empty(): parts.path = str(chosen.get("path", ""))
		if str(parts.path).is_empty() and _home_network(host): parts.path = "/v1"
	if not preset.is_empty():
		# Ollama listens on its own port over plain http; an https front for it is on 443.
		if str(parts.port).is_empty() and not parts.https: parts.port = str(preset.port)
		# Its own /api paths are not the OpenAI-compatible ones.
		if str(parts.path).is_empty() or str(parts.path) == "/api" or str(parts.path).begins_with("/api/"): parts.path = str(preset.path)
	var result := join_base(parts)
	return result if not endpoint(result).is_empty() else ""

## Only the host class may be logged, never the address.
static func host_class(base: String) -> String:
	var host := endpoint(base).get_slice("/", 2).get_slice("@", 1 if "@" in endpoint(base).get_slice("/", 2) else 0)
	if host.begins_with("["): return "local" if host.begins_with("[::1]") or host.begins_with("[f") else "public"
	host = host.get_slice(":", 0).to_lower()
	if host.is_empty(): return "none"
	if host == "localhost" or host.ends_with(".local") or host.ends_with(".lan"): return "local"
	if host.is_valid_ip_address():
		var parts := host.split(".")
		var a := int(parts[0]); var b := int(parts[1]) if parts.size() > 1 else 0
		if a == 10 or a == 127 or (a == 192 and b == 168) or (a == 172 and b >= 16 and b <= 31) or (a == 169 and b == 254) or (a == 100 and b >= 64 and b <= 127): return "local"
	return "public"

static func clean_style(value: String) -> String:
	var text := ""
	for character in value.replace("\r\n", "\n").replace("\r", "\n"):
		var code := character.unicode_at(0)
		if code >= 32 or character == "\n": text += character
	return text.strip_edges().left(STYLE_LIMIT)

static func style_text(config: Dictionary) -> String:
	var id := str(config.get("style", "general"))
	return clean_style(str(config.get("style_custom", ""))) if id == "custom" else str(STYLES.get(id, ""))

## What the log keeps of a model's reply.
const REPLY_LIMIT := 4000

## Which service, model and wording produced a line. Stored beside saved
## translations so that a different setup translates them again.
static func engine(config: Dictionary) -> String:
	return "llm:" + JSON.stringify([str(config.get("provider", "")), endpoint(str(config.get("base_url", ""))),
		str(config.get("model", "")), style_text(config)]).sha256_text().left(16)

static func system_prompt(source: String, target: String, style: String, single: bool, film: bool = false) -> String:
	var from := language_name(source)
	var to := language_name(target)
	if to.is_empty(): to = target
	var pair := ("from %s into %s" % [from, to]) if not from.is_empty() else ("into " + to)
	var text := "You translate video subtitles %s. Write natural spoken language and keep the tone, interjections and forms of address." % pair
	if single:
		text += " The user message is one subtitle line. Reply with its translation only: no quotes, notes or explanations."
	else:
		text += " Translate each entry of \"lines\" on its own: never merge, split, drop or explain a line."
		if film:
			text += " \"earlier\" holds the lines just before, with the translation already used where there is one: keep names, forms of address and terms consistent with them."
			text += " \"later\" holds the lines that follow. Both are for understanding only; do not translate them."
		else: text += " \"context\" holds earlier lines for understanding only; do not translate it."
		text += " Reply with JSON only, in this shape: {\"lines\":[{\"id\":1,\"text\":\"...\"}]}"
	if not style.is_empty(): text += "\n\nStyle notes from the viewer:\n" + style
	return text

## Earlier lines of the same list, nearest last. Lines carry `start` seconds
## when they come from a video; pages of a comic carry none and get no context.
static func context_for(batch: Array, ordered: Array) -> Array:
	if batch.is_empty() or not batch[0].has("start"): return []
	var first := float(batch[0].start)
	var keys := {}
	for entry: Dictionary in batch: keys[entry.key] = true
	var lines := []
	for entry: Dictionary in ordered:
		if not entry.has("start") or keys.has(entry.key): continue
		var at := float(entry.start)
		if at < first and first - at <= CONTEXT_SECONDS: lines.append(str(entry.text))
	return lines.slice(maxi(0, lines.size() - CONTEXT_LINES))

## What surrounds a whole-film batch. `ordered` is the list the batch came from, `cache` the
## translations made so far, `before`/`after` the stored film on either side of that list.
static func film_context(batch: Array, ordered: Array, cache: Dictionary, before: Array, after: Array) -> Dictionary:
	var result := {"earlier": [], "later": []}
	if batch.is_empty() or not batch[0].has("start"): return result
	var keys := {}; var first := INF; var last := -INF
	for entry: Dictionary in batch:
		keys[entry.key] = true; first = minf(first, float(entry.start)); last = maxf(last, float(entry.start))
	var earlier := []; var later := []
	for row in before:
		if row is Dictionary and not str(row.get("text", "")).is_empty(): earlier.append({"source": str(row.text), "translation": str(row.get("translation", ""))})
	for entry: Dictionary in ordered:
		if keys.has(entry.key) or not entry.has("start"): continue
		if float(entry.start) < first: earlier.append({"source": str(entry.text), "translation": str(cache.get(entry.key, {}).get("text", ""))})
		elif float(entry.start) > last: later.append(str(entry.text))
	for row in after:
		if row is Dictionary and not str(row.get("text", "")).is_empty(): later.append(str(row.text))
	for row: Dictionary in earlier.slice(maxi(0, earlier.size() - FILM_EARLIER)):
		if str(row.translation).is_empty(): row.erase("translation")
		result.earlier.append(row)
	result.later = later.slice(0, FILM_LATER)
	return result

## `plain` sends only what every OpenAI-compatible service accepts: for a model
## that answered HTTP 400 to the tuned request. `film` is film_context()'s result.
static func request_body(config: Dictionary, batch: Array, context: Array, plain: bool = false, film: Dictionary = {}, thinks: bool = false) -> String:
	var single := batch.size() == 1 and context.is_empty() and film.is_empty()
	var characters := 0
	for entry: Dictionary in batch: characters += str(entry.text).length()
	var content := str(batch[0].text)
	if not single:
		var lines := []
		for i in batch.size(): lines.append({"id": i + 1, "text": str(batch[i].text)})
		content = JSON.stringify({"earlier": film.get("earlier", []), "later": film.get("later", []), "lines": lines} if not film.is_empty() else {"context": context, "lines": lines})
	var preset: Dictionary = PRESETS.get(str(config.get("provider", "custom")), {})
	var body := {
		"model": str(config.get("model", "")), "stream": false,
		"messages": [
			{"role": "system", "content": system_prompt(str(batch[0].source) if str(batch[0].source) != "auto" else "", str(batch[0].target), style_text(config), single, not film.is_empty())},
			{"role": "user", "content": content}]}
	if plain: return JSON.stringify(body)
	if preset.get("temperature", true): body.temperature = 0
	# Roughly three tokens a character covers CJK into any language, plus the JSON around it.
	var cap := MAX_OUTPUT_TOKENS if film.is_empty() else FILM_OUTPUT_TOKENS
	# A model at home costs nothing a token, and one that thinks spends them before it answers.
	if thinks: cap += THINKING_TOKENS
	body[str(preset.get("limit", "max_tokens"))] = cap if thinks or home_network(str(config.get("base_url", ""))) else mini(cap, 96 + characters * 3 + batch.size() * 16)
	var extra: Dictionary = preset.get("extra", {})
	for key: String in extra: body[key] = extra[key]
	return JSON.stringify(body)

## A local model that thinks may leave the thinking in front of its answer, sometimes
## without the opening tag.
static func _unthink(text: String) -> String:
	text = text.strip_edges()
	var close := text.rfind("</think>")
	if close >= 0: return text.substr(close + 8).strip_edges()
	return "" if text.begins_with("<think>") else text

## What a service says is wrong, in its own words: one short line, never the key.
static func error_text(body: String, key: String = "") -> String:
	var data: Variant = _json(body.left(4096))
	var error: Variant = data.get("error", data.get("message")) if data is Dictionary else null
	if error is Dictionary: error = error.get("message")
	if not error is String: return ""
	var text := str(error).replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	if not key.is_empty(): text = text.replace(key, "…")
	return text.left(90)

## Why an answer that came back is no translation, for the form to show: a fixed reason and,
## where the model wrote something, the start of it on one line (never the key).
static func answer_problem(body: String, key: String = "") -> Dictionary:
	var data: Variant = _json(body.left(65536))
	var choices: Variant = data.get("choices") if data is Dictionary else null
	if not choices is Array or choices.is_empty() or not choices[0] is Dictionary:
		return {"reason": "The answer is not a chat reply. Check the address", "said": error_text(body, key)}
	var choice: Dictionary = choices[0]
	var message: Variant = choice.get("message")
	if str(choice.get("finish_reason", "")) == "content_filter" or (message is Dictionary and message.get("refusal") is String and not str(message.refusal).is_empty()):
		return {"reason": "The model refused to translate", "said": ""}
	var content := str(message.content) if message is Dictionary and message.get("content") is String else ""
	var thought := false
	if message is Dictionary:
		for field: String in ["reasoning_content", "reasoning"]:
			if message.get(field) is String and not str(message[field]).strip_edges().is_empty(): thought = true
	var answer := _unthink(content)
	if answer.is_empty():
		if thought or content.strip_edges().begins_with("<think>") or str(choice.get("finish_reason", "")) == "length":
			return {"reason": "The model kept thinking and gave no translation", "said": "", "thinking": true}
		return {"reason": "The model answered with nothing", "said": ""}
	var said := answer.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	if not key.is_empty(): said = said.replace(key, "…")
	return {"reason": "The model did not answer with a translation", "said": said.left(60)}

static func headers(key: String) -> PackedStringArray:
	var result := PackedStringArray(["User-Agent: Thru3D/Translation", "Content-Type: application/json", "Accept: application/json"])
	if not key.is_empty(): result.append("Authorization: Bearer " + key)
	return result

## Quiet parse: a service's HTML error page is not worth an engine error line.
static func _json(text: String) -> Variant:
	var json := JSON.new()
	return json.data if json.parse(text) == OK else null

static func _unfence(text: String) -> String:
	text = text.strip_edges()
	if text.begins_with("```"):
		var line := text.find("\n")
		text = text.substr(line + 1) if line >= 0 else ""
		if text.strip_edges().ends_with("```"): text = text.strip_edges().left(-3)
	return text.strip_edges()

## A model that will not translate answers at length or with nothing; neither is a subtitle.
static func _plausible(source: String, output: String) -> bool:
	if output.is_empty() or output.length() > 2000: return false
	return not (source.length() < 20 and output.length() > maxi(80, source.length() * 4))

## {"outputs": [...]} on success; otherwise {"reason": refused|format|empty}.
## `usage` is present whenever the service reported it. `reply` is what the model wrote
## (thinking removed, at most REPLY_LIMIT characters), for the log page only.
## A batch with some lines usable still has reason "format", with `partial` (index from
## 0 -> text) and `problem` ({"code": not_json|no_lines|missing|extra|ids|cut, "count": n};
## cut: the answer stopped at the length limit).
static func parse_reply(body: String, batch: Array, single: bool) -> Dictionary:
	var result := {"outputs": [], "reason": "format", "tokens_in": 0, "tokens_out": 0, "reply": "", "partial": {}, "problem": {}}
	var data: Variant = _json(body)
	if not data is Dictionary: return result
	var usage: Variant = data.get("usage")
	if usage is Dictionary:
		result.tokens_in = maxi(0, int(usage.get("prompt_tokens", 0)))
		result.tokens_out = maxi(0, int(usage.get("completion_tokens", 0)))
	var choices: Variant = data.get("choices")
	if not choices is Array or choices.is_empty() or not choices[0] is Dictionary: return result
	var choice: Dictionary = choices[0]
	var message: Variant = choice.get("message")
	var content: Variant = message.get("content") if message is Dictionary else null
	var refusal := message is Dictionary and message.get("refusal") is String and not str(message.refusal).is_empty()
	if str(choice.get("finish_reason", "")) == "content_filter" or refusal:
		result.reason = "refused"; return result
	if not content is String or str(content).strip_edges().is_empty():
		result.reason = "refused"; return result
	var text := _unfence(_unthink(str(content)))
	result.reply = text.left(REPLY_LIMIT)
	if text.is_empty():
		result.reason = "refused"; return result
	if single:
		# Some models answer in the batch shape even when asked for bare text.
		if text.begins_with("{") and "\"lines\"" in text:
			var shaped: Variant = _json(text)
			var rows: Variant = shaped.get("lines") if shaped is Dictionary else null
			if not rows is Array or rows.size() != 1 or not rows[0] is Dictionary or not rows[0].get("text") is String: return result
			text = str(rows[0].text)
		if text.length() >= 2 and ((text.begins_with("\"") and text.ends_with("\"")) or (text.begins_with("「") and text.ends_with("」"))): text = text.substr(1, text.length() - 2).strip_edges()
		text = text.replace("\n", " ").strip_edges()
		if not _plausible(str(batch[0].text), text): result.reason = "refused"; return result
		result.outputs = [text]; result.reason = ""; return result
	var rows: Variant = _rows(text)
	if rows == null:
		# No JSON at all from a model that otherwise answered: it explained instead of translating.
		if not "{" in text and not "[" in text: result.reason = "refused"
		else: result.problem = {"code": "cut" if str(choice.get("finish_reason", "")) == "length" else "not_json", "count": batch.size()}
		return result
	if not rows is Array: result.problem = {"code": "no_lines", "count": batch.size()}; return result
	var found := _lines(rows, batch.size())
	var by_index: Dictionary = found.lines
	var usable := {}
	var unusable := 0
	for i in batch.size():
		if not by_index.has(i): continue
		var line := str(by_index[i]).replace("\n", " ").strip_edges()
		if _plausible(str(batch[i].text), line): usable[i] = line
		else: unusable += 1
	if usable.size() == batch.size():
		for i in batch.size(): result.outputs.append(usable[i])
		result.reason = ""; return result
	# Every line it gave was empty or an explanation: the model declined the batch.
	if usable.is_empty() and unusable > 0 and unusable == by_index.size(): result.reason = "refused"; return result
	result.partial = usable
	var missing := batch.size() - usable.size()
	if bool(found.numbered) and int(found.wrong) > 0: result.problem = {"code": "ids", "count": missing}
	elif not bool(found.numbered) and rows.size() > batch.size(): result.problem = {"code": "extra", "count": rows.size() - batch.size()}
	else: result.problem = {"code": "missing", "count": missing}
	if str(choice.get("finish_reason", "")) == "length": result.problem = {"code": "cut", "count": missing}
	return result

## The list of answers, however the model wrapped it: {"lines": [...]}, {"translations": [...]},
## a bare [...], or any of those with words around them. null when there is no JSON in it;
## an empty Dictionary when there is JSON but no list.
static func _rows(text: String) -> Variant:
	var parsed: Variant = _json(text)
	if parsed == null:
		# Broken as a whole (cut off, a stray quote): the answers that are whole on their own still count.
		var whole := []
		for found: RegExMatch in RegEx.create_from_string("\\{[^{}]*\\}").search_all(text):
			var row: Variant = _json(found.get_string())
			if row is Dictionary and row.has("id"): whole.append(row)
		if not whole.is_empty(): return whole
	if parsed == null:
		var open := text.find("{"); var close := text.rfind("}")
		if open >= 0 and close > open: parsed = _json(text.substr(open, close - open + 1))
	if parsed == null:
		var open := text.find("["); var close := text.rfind("]")
		if open >= 0 and close > open: parsed = _json(text.substr(open, close - open + 1))
	if parsed == null: return null
	if parsed is Array: return parsed
	if parsed is Dictionary:
		for name: String in ["lines", "translations", "subtitles"]:
			if parsed.get(name) is Array: return parsed[name]
	return {}

## Answers by line (index from 0). Numbered rows go by their number ("1" counts as 1; numbers
## outside the batch, often context it repeated, are left out; a repeated number keeps the
## first); rows without numbers count only when there are exactly as many as lines.
static func _lines(rows: Array, count: int) -> Dictionary:
	var lines := {}; var numbered := false; var wrong := 0; var plain := []
	for row: Variant in rows:
		if row is String: plain.append(row); continue
		if not row is Dictionary: continue
		var value: Variant = row.get("text", row.get("translation"))
		if not value is String: value = ""
		var id: Variant = row.get("id")
		if id is String and str(id).strip_edges().is_valid_int(): id = int(str(id).strip_edges())
		if not (id is float or id is int) or float(id) != floorf(float(id)):
			plain.append(value); continue
		numbered = true
		var index := int(id) - 1
		if index < 0 or index >= count: wrong += 1; continue
		if not lines.has(index): lines[index] = value
	if not numbered and plain.size() == count:
		for i in count: lines[i] = plain[i]
	return {"lines": lines, "numbered": numbered, "wrong": wrong}

## Ids from GET /models, for the picker.
static func parse_models(body: String) -> Array:
	var data: Variant = _json(body)
	var rows: Variant = data.get("data") if data is Dictionary else null
	if not rows is Array: return []
	var ids := []
	for row: Variant in rows:
		var id := str(row.get("id", "")) if row is Dictionary else ""
		if id.begins_with("models/"): id = id.substr(7)
		if not id.is_empty() and id.length() <= 120 and ids.size() < 400: ids.append(id)
	ids.sort()
	return ids

## A hand-written settings file, the phone form and the menu share one check.
## Unknown fields are ignored; a missing one leaves `previous` as it is.
static func merge_config(previous: Dictionary, incoming: Dictionary) -> Dictionary:
	var next := previous.duplicate()
	var provider := str(incoming.get("provider", next.get("provider", "custom"))).to_lower()
	if provider not in PROVIDERS: provider = "custom"
	if provider != str(next.get("provider", "")) and not incoming.has("base_url"): next.base_url = PRESETS[provider].base
	if provider != str(next.get("provider", "")) and not incoming.has("model"): next.model = PRESETS[provider].model
	# Another service has other model names; whole films go back to the main model.
	if provider != str(next.get("provider", "")) and not incoming.has("film_model"): next.film_model = ""
	next.provider = provider
	if incoming.get("base_url") is String:
		# A bare IP or a name without http:// is completed, not dropped.
		var base := str(incoming.base_url).strip_edges()
		var fixed := normalize_base(base, provider)
		if base.is_empty() or not fixed.is_empty(): next.base_url = fixed
	if incoming.get("model") is String: next.model = str(incoming.model).strip_edges().left(120)
	if incoming.get("film_model") is String: next.film_model = str(incoming.film_model).strip_edges().left(120)
	if incoming.get("style") is String:
		var style := str(incoming.style)
		if style in STYLE_IDS: next.style = style
		elif not clean_style(style).is_empty(): next.style = "custom"; next.style_custom = clean_style(style)
	if incoming.get("style_custom") is String:
		next.style_custom = clean_style(str(incoming.style_custom))
		if not next.style_custom.is_empty() and not incoming.has("style"): next.style = "custom"
	if incoming.get("proxy") is String and str(incoming.proxy) in ["direct", "browser", "playback"]: next.proxy = str(incoming.proxy)
	return next

static func clean_key(value: String) -> String:
	var key := value.strip_edges()
	if key.to_lower().begins_with("bearer "): key = key.substr(7).strip_edges()
	for character in key:
		var code := character.unicode_at(0)
		if code <= 32 or code >= 127: return ""
	return key if key.length() <= 512 else ""

const FILE_FIELDS := ["provider", "base_url", "model", "film_model", "api_key", "style", "style_custom", "proxy"]
const KEY_PLACEHOLDER := "PASTE-YOUR-KEY-HERE"

## What a viewer edits on a computer: the chosen service with its own model, and a key to replace.
static func file_template(config: Dictionary) -> String:
	var provider := str(config.get("provider", "gemini"))
	var lines := ['  "provider": "%s",' % provider]
	if provider in ["ollama", "custom"] or str(config.get("base_url", "")) != str(PRESETS[provider].base):
		lines.append('  "base_url": %s,' % JSON.stringify(str(config.get("base_url", ""))))
	lines.append('  "model": %s,' % JSON.stringify(str(config.get("model", ""))))
	if PRESETS[provider].key: lines.append('  "api_key": "%s",' % KEY_PLACEHOLDER)
	lines.append('  "style": "general"')
	return "{\n" + "\n".join(lines) + "\n}\n"

## {"config": {...}, "key": "..."} from a thru3d-translation.json. Empty when the
## text is not a settings file at all. A file with a mistake is refused whole:
## {"error": id, "detail": the field or value at fault}, so that nothing is half applied.
static func parse_file(text: String) -> Dictionary:
	text = text.trim_prefix("﻿").strip_edges()
	if not text.begins_with("{"): return {}
	if text.length() > 16384: return {"error": "json", "detail": ""}
	var data: Variant = _json(text)
	if not data is Dictionary: return {"error": "json", "detail": ""}
	for field: String in data:
		if field not in FILE_FIELDS: return {"error": "field", "detail": field.left(40)}
		if not data[field] is String: return {"error": "text", "detail": field}
	if not data.has("provider"): return {"error": "missing", "detail": "provider"}
	var provider := str(data.provider).strip_edges().to_lower()
	if provider not in PROVIDERS: return {"error": "provider", "detail": str(data.provider).left(40)}
	data.provider = provider
	if data.has("base_url") and normalize_base(str(data.base_url), provider).is_empty(): return {"error": "address", "detail": ""}
	if provider in ["ollama", "custom"] and not data.has("base_url"): return {"error": "missing", "detail": "base_url"}
	if str(data.get("model", PRESETS[provider].model)).strip_edges().is_empty(): return {"error": "missing", "detail": "model"}
	if data.has("proxy") and str(data.proxy) not in ["direct", "browser", "playback"]: return {"error": "proxy", "detail": str(data.proxy).left(40)}
	var result := {"config": merge_config({}, data), "has_key": data.has("api_key"), "key": ""}
	if result.has_key:
		if str(data.api_key).strip_edges() == KEY_PLACEHOLDER or str(data.api_key).strip_edges().is_empty(): return {"error": "placeholder", "detail": ""}
		result.key = clean_key(str(data.api_key))
		if result.key.is_empty(): return {"error": "key", "detail": ""}
	return result
