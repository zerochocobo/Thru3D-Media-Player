extends SceneTree
## The viewer's own model inside the shared translation client: routing,
## hand-over to Bing and Edge, cooling down, cache by engine, log and totals.
const Translator := preload("res://scripts/comic_translation.gd")
const Service := preload("res://scripts/translation_service.gd")
const Llm := preload("res://scripts/translation_llm_protocol.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Tasks := preload("res://scripts/subtitle_tasks.gd")
var checks := 0
var failures := []

class FakeTranslator extends Translator:
	var sent := []
	func _send(stage: String, url: String, headers: PackedStringArray, method: HTTPClient.Method, body: String = "") -> void:
		_stage = stage; _sent_at = Time.get_ticks_msec()
		sent.append({"stage": stage, "url": url, "headers": headers, "method": method, "body": body})

class KeyPlatform extends RefCounted:
	var stored := "sk-stored-0000001"
	var fail := false
	var asked := []
	func translation_key_load() -> String: return stored
	func translation_key_save(value: String) -> bool:
		if fail: return false
		stored = value; return true
	func translation_proxy_for(scope: String, url: String) -> String:
		asked.append([scope, url]); return "10.0.0.9:7890" if scope == "browser" else ""

class StorePlatform extends RefCounted:
	var rows := []
	func subtitle_translation_store(json: String) -> bool:
		rows = JSON.parse_string(json).rows; return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func ok(lines: Array) -> PackedByteArray:
	var rows := []
	for i in lines.size(): rows.append({"id": i + 1, "text": lines[i]})
	return JSON.stringify({"choices": [{"message": {"content": JSON.stringify({"lines": rows})}, "finish_reason": "stop"}],
		"usage": {"prompt_tokens": 100, "completion_tokens": 20}}).to_utf8_buffer()

func plain(text: String) -> PackedByteArray:
	return JSON.stringify({"choices": [{"message": {"content": text}, "finish_reason": "stop"}]}).to_utf8_buffer()

func cues(count: int, offset: int = 0) -> Array:
	var rows := []
	for i in count: rows.append({"text": "台詞%d" % (i + offset), "start": (i + offset) * 3.0, "end": (i + offset) * 3.0 + 2.5})
	return rows

func fresh(owner: Node3D) -> FakeTranslator:
	var Gate = Translator.WorkGate
	Gate.owner = null; Gate.next_at = 0; Gate.demand.clear(); Gate.legacy = false
	Gate.cooldown.Bing = 0; Gate.cooldown.Edge = 0; Gate.cooldown.LLM = 0
	var client := FakeTranslator.new(owner, false)
	client.llm_allowed = true; client.use = "live"; client.priority = 2; client.enabled = true; client._active = true
	client._session = {"ig": "a", "iid": "b", "key": "1", "token": "t"}; client._expires = Time.get_ticks_msec() + 600000
	return client

func go(client: FakeTranslator) -> void:
	client._next_at = 0; client._finished_at = 0; Translator.WorkGate.next_at = 0; client.tick(true)

func answer(client: FakeTranslator, body: PackedByteArray, code: int = 200, result: int = HTTPRequest.RESULT_SUCCESS, headers: PackedStringArray = PackedStringArray()) -> void:
	client._reply(result, code, headers, body, client.generation, client.sent.back().stage)

func check_automatic(owner: Node3D) -> void:
	Service._recent_ms.clear()
	var client := fresh(owner)
	client.llm_only = true
	client.observe_sentences(cues(2), "ja", "ko")
	client.urgent_keys = {client.entries[1].key: true}
	go(client)
	check(client.sent.size() == 1 and client.sent[0].stage == "llm" and client.current == [client.entries[1]], "Automatic urgent speech goes only to the chosen model even without latency samples")
	answer(client, PackedByteArray(), 0, HTTPRequest.RESULT_TIMEOUT)
	check(client.current.is_empty() and client.cache.is_empty() and client.failed.size() == 1 and client.cooldown_ms() > 0, "Automatic timeout leaves the original and reports the model cooldown")
	go(client)
	check(client.sent.size() == 1 and not Translator.WorkGate.owner, "The next batch neither uses Microsoft nor occupies the shared slot during cooldown")
	client._cooldown.LLM = 0
	go(client)
	check(client.sent.size() == 2 and client.sent.back().stage == "llm", "Translation resumes on the chosen service")
	answer(client, plain("I'm sorry, but I can't help with translating this kind of content. Please ask something else instead."))
	check(client.sent.size() == 2 and client.current.is_empty() and client.cache.is_empty(), "No Edge or Bing on an unacceptable reply")
	client.close()
	for failure in ["401", "429", "connect", "change"]:
		client = fresh(owner)
		client.llm_only = true
		client.observe_sentences(cues(2), "ja", "ko"); go(client)
		match failure:
			"connect": client._failure("llm", 0, PackedStringArray())
			"change":
				Service.apply({"mode": "microsoft"})
				answer(client, PackedByteArray(), 400)
			_: answer(client, PackedByteArray(), int(failure))
		client.observe_sentences(cues(3, 8), "ja", "ko"); go(client)
		check(client.sent.size() == 1 and client.sent.front().stage == "llm" and client.cache.is_empty() and client.current.is_empty(), "Automatic captions keep originals without Microsoft after " + failure)
		client.close()
		Service.accept_test({}, Service.key)
	client = fresh(owner)
	client.llm_only = true
	var saved := [{"text": "一", "translation": "하나", "engine": Service.engine() + "~"},
		{"text": "二", "translation": "둘", "engine": ""}, {"text": "三", "translation": "셋", "engine": Service.engine()}]
	Tasks.seed(saved, client, "ja", "ko")
	check(client.cache.size() == 1 and client.cache.values()[0].text == "셋", "Automatic mode only seeds translations actually made by this model")
	client.observe_sentences(cues(1), "ja", "ko"); go(client)
	Service.apply({"mode": "microsoft"}); go(client)
	client.observe_sentences(cues(1), "ja", "ko"); go(client)
	check(client.sent.size() == 1 and client.current.is_empty() and client.cache.is_empty(), "Changing global service while a request is running never forwards automatic captions")
	client.close()
	Service.apply({"mode": "llm"})

func _initialize() -> void:
	var owner := Node3D.new(); root.add_child(owner)
	var settings := ConfigFile.new()
	var platform := KeyPlatform.new()
	Service.stats_path = "user://test_translation_stats.json"
	if FileAccess.file_exists(Service.stats_path): DirAccess.remove_absolute(ProjectSettings.globalize_path(Service.stats_path))
	Service.log.clear(); Privacy.mode = Privacy.ALL; Service.keep_text = true
	# Settings and key
	Service.load_settings(settings, platform)
	check(Service.config.mode == "microsoft" and not Service.ready() and Service.key == "sk-stored-0000001", "Microsoft stays the default; the key comes from the protected store")
	check(Service.key_hint() == "••••0001", "Only the last four characters of the key are shown")
	check(not Service.apply({"mode": "llm"}) and not Service.saved("deepseek"), "An old key and preset are not proof of a successful test")
	check(Service.accept_test({"provider": "deepseek", "model": "m-1"}, Service.key) and Service.ready() and Service.config.base_url == Llm.PRESETS.deepseek.base, "A successful test makes the service ready")
	var before := Service.revision
	check(Service.apply({"model": "m-1"}) and Service.revision == before, "Saving the same settings changes nothing")
	platform.fail = true
	check(not Service.accept_test({"model": "unsaved"}, "sk-new") and Service.key == "sk-stored-0000001" and Service.config.model == "m-1" and Service.ready(), "A storage failure leaves the last working service intact")
	platform.fail = false
	check(Service.accept_test({}, " sk-new-key-123456 ") and Service.key == "sk-new-key-123456" and platform.stored == "sk-new-key-123456" and Service.revision == before + 1, "A new key is trimmed, stored and announced")
	Service.save(settings)
	check(not str(settings.encode_to_text()).contains("sk-new") and settings.get_value("translation_service", "model") == "m-1", "The settings file holds the model and never the key")
	check(not Service.accept_test({}, "") and Service.ready() and Service.accept_test({"provider": "ollama", "base_url": "http://192.168.1.5:11434/v1", "model": "qwen"}, "") and Service.ready(), "Only the local server can pass with no key here")
	check(Service.proxy_for("https://x") == "" and platform.asked.is_empty(), "Requests connect directly by default")
	Service.apply({"proxy": "browser"})
	check(Service.proxy_for("https://x.test/v1") == "10.0.0.9:7890" and platform.asked == [["browser", "https://x.test/v1"]], "A chosen proxy route is asked for each address")
	Service.accept_test({"provider": "deepseek", "model": "m-1", "proxy": "direct"}, "sk-new-key-123456")
	# Routing
	var client := fresh(owner)
	client.observe_sentences(cues(3), "ja", "ko"); go(client)
	var first: Dictionary = client.sent.back()
	check(first.stage == "llm" and first.url == "https://api.deepseek.com/chat/completions" and "Authorization: Bearer sk-new-key-123456" in first.headers, "Video lines go to the viewer's service with its key")
	check(JSON.parse_string(JSON.parse_string(first.body).messages[1].content).lines.size() == 3, "One request carries the batch")
	answer(client, ok(["가", "나", "다"]))
	var key0: String = client.entries[0].key
	check(client.cache[key0].text == "가" and client.cache[key0].provider == "DeepSeek" and client.cache[key0].engine == Service.engine() and client.current.is_empty(), "Translated lines are cached under the engine that made them")
	check(Service.log[0].service == "DeepSeek" and Service.log[0].result == "ok" and Service.log[0].lines == 3 and Service.log[0].tokens_in == 100 and Service.log[0].use == "live" and Service.log[0].pairs[2] == {"source": "台詞2", "text": "다"}, "The log keeps the batch, its tokens and both texts")
	var totals: Dictionary = Service.stats.engines[Service.label()]
	check(totals.requests == 1 and totals.ok == 1 and totals.lines == 3 and totals.tokens_in == 100 and totals.tokens_out == 20, "Totals count the request")
	# Context from earlier lines
	client.observe_sentences(cues(5), "ja", "ko"); go(client)
	var second: Dictionary = JSON.parse_string(JSON.parse_string(client.sent.back().body).messages[1].content)
	check(second.context == ["台詞0", "台詞1", "台詞2"] and second.lines.size() == 2, "New lines carry the ones before them as context")
	answer(client, ok(["라", "마"]))
	check(Service.log[0].context == 3, "The log notes how much context went along")
	# Timeout hands the batch to Bing and rests the model
	client.observe_sentences(cues(2, 10), "ja", "ko"); go(client)
	answer(client, PackedByteArray(), 0, HTTPRequest.RESULT_TIMEOUT)
	check(client.sent.back().stage == "bing" and client.current.size() == 2 and int(client._cooldown.LLM) > Time.get_ticks_msec() + 50000, "A timeout hands the batch to Bing and rests the model for a minute")
	answer(client, JSON.stringify([{"translations": [{"text": Translator.Protocol.marker(0) + "\n바\n\n" + Translator.Protocol.marker(1) + "\n사\n\n⟦T3DEND⟧", "to": "ko"}]}]).to_utf8_buffer())
	check(client.cache[client.entries[0].key].provider == "Bing" and client.cache[client.entries[0].key].engine == "", "A line Bing translated after a timeout is not marked as tried")
	check(Service.log[0].service == "Bing" and Service.log[0].chain == Service.label() and Service.log[0].result == "timeout", "The log shows the hand-over and its reason")
	check(Service.stats.engines[Service.label()].fallback == {"timeout": 1} and Service.stats.engines.Bing.ok == 1, "Totals split the failure and the rescue")
	client.observe_sentences(cues(1, 20), "ja", "ko"); go(client)
	check(client.sent.back().stage == "bing", "While resting, new lines go straight to Bing")
	answer(client, JSON.stringify([{"translations": [{"text": "아", "to": "ko"}]}]).to_utf8_buffer())
	check(Service.log[0].chain == "" and Service.log[0].service == "Bing", "A batch the model was not asked for shows Bing alone")
	# Rate limit honours Retry-After
	client._cooldown.LLM = 0
	client.observe_sentences(cues(1, 30), "ja", "ko"); go(client)
	check(JSON.parse_string(client.sent.back().body).messages[1].content == "台詞30", "A lone line without context is sent as plain text")
	answer(client, PackedByteArray(), 429, HTTPRequest.RESULT_SUCCESS, PackedStringArray(["Retry-After: 7"]))
	var rest := int(client._cooldown.LLM) - Time.get_ticks_msec()
	check(rest > 5000 and rest <= 7000 and client.sent.back().stage == "bing", "A rate limit rests the model for as long as the service asks")
	answer(client, JSON.stringify([{"translations": [{"text": "자", "to": "ko"}]}]).to_utf8_buffer())
	# Refusal: no rest, and the line is marked as tried
	client._cooldown.LLM = 0
	client.observe_sentences(cues(1, 40), "ja", "ko"); go(client)
	answer(client, plain("I'm sorry, but I can't help with translating this kind of content. Please ask something else instead."))
	check(client.sent.back().stage == "bing" and int(client._cooldown.LLM) == 0, "A refusal hands the line on without resting the model")
	answer(client, JSON.stringify([{"translations": [{"text": "차", "to": "ko"}]}]).to_utf8_buffer())
	var refused: Dictionary = client.cache[client.entries[0].key]
	check(refused.text == "차" and refused.engine == Service.engine() + "~" and Service.log[0].result == "refused", "A refused line shows Bing's text and is marked as tried by this setup")
	# Miscounted reply: halve, then give up after three
	client.observe_sentences(cues(4, 50), "ja", "ko"); go(client)
	answer(client, plain("{\"lines\": [oops"))
	check(client.jobs.size() == 2 and client.jobs[0].size() == 2 and client.current.is_empty() and int(client._cooldown.LLM) == 0, "A miscounted reply halves the batch")
	go(client); answer(client, plain("{\"lines\": [oops"))
	go(client); answer(client, plain("{\"lines\": [oops"))
	check(client.sent.back().stage == "bing" and int(client._cooldown.LLM) > Time.get_ticks_msec(), "Three miscounted replies in a row rest the model")
	client.reset(true); client.enabled = true
	# Wrong key: stop asking until the settings change
	client._cooldown.LLM = 0; client._session = {"ig": "a", "iid": "b", "key": "1", "token": "t"}; client._expires = Time.get_ticks_msec() + 600000
	client.observe_sentences(cues(2, 60), "ja", "ko"); go(client)
	answer(client, PackedByteArray(), 401)
	check(Service.key_invalid and not Service.ready() and client.sent.back().stage == "bing" and Service.log.is_empty() == false, "A rejected key stops requests to the service")
	answer(client, JSON.stringify([{"translations": [{"text": Translator.Protocol.marker(0) + "\n카\n\n" + Translator.Protocol.marker(1) + "\n타\n\n⟦T3DEND⟧", "to": "ko"}]}]).to_utf8_buffer())
	check(Service.log[0].result == "key", "The log names the rejected key")
	check(not Service.saved("deepseek") and not Service.choose("deepseek") and Service.choice().is_empty(), "The rejected service cannot be reselected")
	Service.accept_test({}, "sk-fixed-key-9999999")
	check(not Service.key_invalid and Service.ready(), "Saving a key clears the rejection")
	# A changed setup asks again for lines another engine made
	client.tick(true); client.observe_sentences(cues(2, 60), "ja", "ko"); go(client)
	check(client.sent.back().stage == "llm" and not client.cache.has(client.entries[0].key), "After a settings change, lines from Bing are asked from the model")
	answer(client, ok(["파", "하"]))
	var mine: String = client.entries[0].key
	Service.apply({"style": "variety"})
	client.tick(true)
	check(not client.cache.has(mine), "A new style note drops lines made with the old one")
	client.reset(true); client.enabled = true
	# Urgent lines: Edge until the model has proved quick
	Service._recent_ms.clear()
	client.observe_sentences(cues(2, 70), "ja", "ko")
	client.urgent_keys = {client.entries[0].key: true}; client.urgent = true; go(client)
	check(client.sent.back().stage == "edge" and client.current.size() == 1, "A line due now goes to Edge while the model is unproven")
	answer(client, JSON.stringify([{"translations": [{"text": "거", "to": "ko"}]}]).to_utf8_buffer())
	Service._recent_ms = [800, 900, 700]
	client.urgent_keys = {client.entries[1].key: true}; go(client)
	check(client.sent.back().stage == "llm", "Once the model answers quickly, due lines go to it")
	answer(client, plain("너"))
	Service._recent_ms = [1500, 1600, 1700]
	check(not Service.urgent_ok(), "A slow model loses due lines again")
	client.urgent_keys = {}; client.urgent = false
	# Reading stays on Microsoft
	var comic := fresh(owner); comic.llm_allowed = false
	comic.observe_sentences(cues(2, 80), "ja", "ko"); go(comic)
	check(comic.sent.back().stage == "bing", "Clients that did not opt in keep using Bing")
	comic.close()
	# Off switch and Microsoft mode
	Service.disabled = true
	client.reset(true); client.enabled = true; client._session = {"ig": "a", "iid": "b", "key": "1", "token": "t"}; client._expires = Time.get_ticks_msec() + 600000
	client.observe_sentences(cues(1, 90), "ja", "ko"); go(client)
	check(client.sent.back().stage == "bing", "The debug switch leaves the service unused")
	Service.disabled = false
	answer(client, JSON.stringify([{"translations": [{"text": "더", "to": "ko"}]}]).to_utf8_buffer())
	# Saved translations: engine travels with them
	var store := StorePlatform.new()
	var lines := cues(2, 100)
	client.reset(true); client.enabled = true
	client.observe_sentences(lines, "ja", "ko"); go(client); answer(client, ok(["러", "머"]))
	Tasks.store(store, {"cache_key": "k", "cache_instance": 1}, lines, client, {})
	check(store.rows.size() == 2 and store.rows[0].engine == Service.engine() and store.rows[0].translation == "러", "Stored lines carry their engine")
	var other := fresh(owner)
	var saved := [{"text": "台詞100", "translation": "old", "engine": ""}, {"text": "台詞101", "translation": "kept", "engine": Service.engine()},
		{"text": "台詞102", "translation": "tried", "engine": Service.engine() + "~"}]
	Tasks.seed(saved, other, "ja", "ko")
	var k := func(text: String) -> String: return Translator.Protocol.cache_key(text, "ja", "ko")
	check(not other.cache.has(k.call("台詞100")) and other.cache[k.call("台詞101")].text == "kept" and other.cache[k.call("台詞102")].text == "tried", "Only lines from this setup, or ones it already passed on, are reused")
	Service.apply({"mode": "microsoft"})
	var third := fresh(owner)
	Tasks.seed(saved, third, "ja", "ko")
	check(third.cache.size() == 3, "With Microsoft selected every saved line is reused")
	Service.apply({"mode": "llm"})
	# Log bounds, privacy, totals on disk, reset
	for i in 60: Service.record({"use": "film", "service": "Bing", "lines": 1, "pairs": [{"source": "a", "text": "b"}]})
	check(Service.log.size() == Service.LOG_LIMIT and Service.log[0].pairs.size() == 1, "The log keeps the last fifty batches")
	Privacy.mode = Privacy.NONE
	Service.record({"use": "live", "service": "Bing", "lines": 2, "pairs": [{"source": "a", "text": "b"}]})
	check(Service.log[0].pairs.is_empty() and Service.log[0].lines == 2, "With history off the log keeps numbers only")
	Privacy.mode = Privacy.ALL
	Service.flush(true)
	var requests := int(Service.stats.engines[Service.label()].requests)
	var kept_log := Service.log.size()
	Service.load_settings(settings, platform)
	check(int(Service.stats.engines[Service.label()].requests) == requests and int(Service.stats.since) > 0, "Totals survive a restart")
	check(Service.percentile([100, 200, 300, 400, 500, 600, 700, 800, 900, 1000], 0.5) == 600 and Service.percentile([100, 200, 300, 400, 500, 600, 700, 800, 900, 1000], 0.9) == 1000 and Service.percentile([], 0.5) == 0, "Median and ninetieth percentile come from the samples")
	Service.reset_stats()
	check(Service.stats.engines.is_empty() and Service.log.size() == kept_log, "Clearing totals leaves the log alone")
	var report := JSON.stringify(Service.diagnostics())
	check(not report.contains("sk-") and not report.contains("deepseek.com") and report.contains("\"host\":\"public\""), "Diagnostics hold no key or address")
	# A whole-film task: long batches, the film around them, its own model; Microsoft still gets eight.
	var film := fresh(owner); film.use = "film"; film.priority = 0
	Service.apply({"film_model": "film-pro"}); Service.plain = false; Service.key_invalid = false
	film.film_before = [{"text": "前の台詞", "translation": "앞 대사"}]; film.film_after = [{"text": "後の台詞"}]
	film.observe_sentences(cues(30, 200), "ja", "ko"); go(film)
	var film_request: Dictionary = JSON.parse_string(film.sent.back().body)
	var film_user: Dictionary = JSON.parse_string(film_request.messages[1].content)
	check(film.sent.back().stage == "llm" and film_request.model == "film-pro" and film_user.lines.size() == Llm.FILM_BATCH, "A film batch is long and goes to the film model")
	check(film_user.earlier == [{"source": "前の台詞", "translation": "앞 대사"}] and film_user.later.size() == Llm.FILM_LATER and film_user.later[0] == "台詞224", "It carries the stored film before and the lines after")
	check(Service.engine("film") != Service.engine() and not Service.engine("film").is_empty(), "Film lines are marked with the film model's engine")
	# A model that answers with thinking only gets room for it and the same batch again.
	var asked := film.sent.size()
	film._llm_reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"choices": [{"finish_reason": "length", "message": {"content": "", "reasoning": "Thinking about the batch"}}]}).to_utf8_buffer())
	var again: Dictionary = JSON.parse_string(film.sent.back().body)
	check(Service.thinks and film.sent.size() == asked + 1 and film.sent.back().stage == "llm" and int(again.max_tokens) == Llm.FILM_OUTPUT_TOKENS + Llm.THINKING_TOKENS and JSON.parse_string(again.messages[1].content).lines.size() == Llm.FILM_BATCH, "A model that only thinks is asked again with room to think")
	# Thinking alone again, with the room: counted as thinking, not as a refusal, and handed on.
	film._llm_reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"choices": [{"finish_reason": "length", "message": {"content": "", "reasoning": "Still thinking"}}], "usage": {"prompt_tokens": 700, "completion_tokens": 8000}}).to_utf8_buffer())
	var film_totals: Dictionary = Service.stats.engines[Service.label("film")]
	check(film_totals.fallback.get("thinking", 0) == 1 and not film_totals.fallback.has("refused") and film_totals.tokens_out == 8000 and film._llm_note == "thinking", "A model that keeps thinking is counted as thinking, with its tokens")
	Service.thinks = false
	check(film.current.size() == Translator.Protocol.MAX_BATCH and film.jobs[0].size() == Llm.FILM_BATCH - Translator.Protocol.MAX_BATCH and film.sent.back().stage != "llm", "A failed long batch reaches Microsoft eight lines at a time")
	film.close(); Service.apply({"film_model": ""})
	# A batch the model answered only in part: the answers stay, each missed line goes alone as plain text.
	var patchy := fresh(owner); patchy.use = "film"; patchy.priority = 0
	patchy.observe_sentences(cues(30, 400), "ja", "ko"); go(patchy)
	var patchy_batch: Array = patchy.current.duplicate()
	var answered := []
	for i in patchy_batch.size():
		if i not in [2, 6]: answered.append({"id": str(i + 1), "text": "번역%d" % i})
	patchy._llm_reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"choices": [{"finish_reason": "stop", "message": {"content": JSON.stringify({"lines": answered})}}],
		"usage": {"prompt_tokens": 900, "completion_tokens": 300}}).to_utf8_buffer())
	check(patchy.cache.size() == Llm.FILM_BATCH - 2 and str(patchy.cache[patchy_batch[0].key].engine) == Service.engine("film") and not patchy.cache.has(patchy_batch[2].key), "The lines it answered are kept as the model's")
	check(patchy.jobs[0] == [patchy_batch[2]] and patchy.jobs[1] == [patchy_batch[6]], "Each missed line waits alone at the front")
	var partial_row: Dictionary = Service.log[0]
	check(partial_row.result == "partial" and partial_row.problem == "missing" and partial_row.missing == 2 and partial_row.lines == Llm.FILM_BATCH - 2, "The log says two lines were missed")
	check(not Service.text_kept() or "번역0" in str(partial_row.reply), "What the model wrote is kept beside the lines")
	go(patchy)
	var lone: Dictionary = JSON.parse_string(patchy.sent.back().body)
	check(patchy.sent.back().stage == "llm" and lone.messages[1].content == str(patchy_batch[2].text) and "translation only" in lone.messages[0].content, "A missed line is asked on its own, without JSON")
	patchy._llm_reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), plain("빠진 줄"))
	check(str(patchy.cache[patchy_batch[2].key].text) == "빠진 줄" and not patchy._alone.has(patchy_batch[2].key), "Its answer joins the others")
	# Nothing usable at all: the batch is still halved, and the log says why.
	go(patchy); patchy._llm_reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), plain("翻訳します"))
	go(patchy)
	var whole_batch: int = patchy.current.size()
	patchy._llm_reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), plain("{\"lines\": oops"))
	check(whole_batch > 1 and patchy.current.is_empty() and patchy.jobs[0].size() == whole_batch / 2 and Service.log[0].result == "format" and Service.log[0].problem == "not_json", "Broken JSON still halves the batch and is named")
	check(Service.log[0].service == "" and Service.log[0].chain == Service.label("film"), "The failed row keeps the service it asked")
	patchy.close()
	check_automatic(owner)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Service.stats_path))
	client.close(); other.close(); third.close(); owner.free()
	print("Translation LLM client: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
