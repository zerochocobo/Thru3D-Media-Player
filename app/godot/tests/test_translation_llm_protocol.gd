extends SceneTree
## OpenAI-compatible translation requests: pure protocol checks.
const P := preload("res://scripts/translation_llm_protocol.gd")
var checks := 0
var failures := []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); push_error(message)

func line(text: String, start: float = -1.0, source: String = "ja", target: String = "ko") -> Dictionary:
	var entry := {"text": text, "source": source, "target": target, "key": text.sha256_text()}
	if start >= 0: entry.start = start
	return entry

func reply(content: Variant, finish: String = "stop", usage: Dictionary = {"prompt_tokens": 40, "completion_tokens": 12}) -> String:
	return JSON.stringify({"choices": [{"message": {"role": "assistant", "content": content}, "finish_reason": finish}], "usage": usage})

func _initialize() -> void:
	# Endpoints
	check(P.endpoint("https://api.openai.com/v1") == "https://api.openai.com/v1/chat/completions", "A base gets the chat path")
	check(P.endpoint(" https://api.openai.com/v1/ ") == "https://api.openai.com/v1/chat/completions", "Spaces and a trailing slash are dropped")
	check(P.endpoint("https://x.test/v1/chat/completions") == "https://x.test/v1/chat/completions", "A full path is kept")
	check(P.endpoint("https://x.test/v1/models") == "https://x.test/v1/chat/completions", "A pasted models path is corrected")
	check(P.endpoint("http://192.168.1.5:11434/v1") == "http://192.168.1.5:11434/v1/chat/completions", "Plain HTTP is allowed for a local server")
	check(P.endpoint("api.openai.com/v1") == "" and P.endpoint("ftp://x/v1") == "" and P.endpoint("https://") == "" and P.endpoint("https://a b/v1") == "", "Addresses without a scheme or host are refused")
	check(P.models_endpoint("https://x.test/v1/chat/completions") == "https://x.test/v1/models", "The model list sits beside the chat path")
	check(P.host_class("http://192.168.1.5:11434/v1") == "local" and P.host_class("http://localhost:1234/v1") == "local" and P.host_class("http://10.0.0.2/v1") == "local", "Private addresses are local")
	check(P.host_class("https://api.deepseek.com") == "public" and P.host_class("http://172.32.0.1/v1") == "public" and P.host_class("") == "none", "Other hosts are public")
	for id in P.PROVIDERS:
		check(P.PRESETS.has(id) and (id in ["custom", "ollama"] or not P.endpoint(P.PRESETS[id].base).is_empty()), "Preset %s has a usable address" % id)
		check(P.normalize_base(P.PRESETS[id].base, id) == P.PRESETS[id].base, "Preset %s is left as it is written" % id)
	# What a viewer types for an address is completed, not dropped.
	check(P.PRESETS.ollama.base.is_empty(), "Ollama starts from no address: a made-up one looks like a setting")
	for typed in ["192.168.1.5", "192.168.1.5:11434", "http://192.168.1.5:11434", "http://192.168.1.5:11434/v1/", "192.168.1.5/api/chat", "192.168.1.5：11434", "192。168。1。5", " 192.168.1.5 "]:
		check(P.normalize_base(typed, "ollama") == "http://192.168.1.5:11434/v1", "Ollama at %s" % typed)
	check(P.normalize_base("my-pc", "ollama") == "http://my-pc:11434/v1" and P.normalize_base("https://ollama.example.com", "ollama") == "https://ollama.example.com/v1", "A name on the home network, and an https front for Ollama")
	check(P.normalize_base("192.168.1.5:1234", "custom") == "http://192.168.1.5:1234/v1" and P.normalize_base("api.example.com/v1", "custom") == "https://api.example.com/v1" and P.normalize_base("http://192.168.1.5:1234", "custom") == "http://192.168.1.5:1234", "A server at home gets http and /v1, a public name https; a whole URL is taken as written")
	for typed in ["", "ftp://x", "192.168.1.5:", "192.168.1.5:99999", "not a url", "192.168.1."]:
		check(P.normalize_base(typed, "custom").is_empty(), "No address: '%s'" % typed)
	check(P.normalize_base("192.168.1.9", "ollama", {"https": false, "port": "8080", "path": ""}) == "http://192.168.1.9:8080/v1" and P.normalize_base("192.168.1.9", "custom", {"https": true, "port": "", "path": ""}) == "https://192.168.1.9/v1", "The scheme and port already chosen on the form are kept")
	var parts: Dictionary = P.split_base("https://my.example.com:8443/ollama/v1", "ollama")
	check(parts == {"https": true, "host": "my.example.com", "port": "8443", "path": "/ollama/v1"} and P.join_base(parts) == "https://my.example.com:8443/ollama/v1", "An address splits into the form's fields and back")
	check(P.split_base("", "ollama") == {"https": false, "host": "", "port": "", "path": "/v1"} and P.split_base("", "custom").https, "An empty form starts on the service's usual scheme")
	check(P.default_port({"https": false}, "ollama") == 11434 and P.default_port({"https": true}, "ollama") == 443 and P.default_port({"https": false}, "custom") == 80, "A blank port is the service's own, or the scheme's")
	check(P.loopback("http://localhost:11434/v1") and P.loopback("http://127.0.0.1/v1") and not P.loopback("http://192.168.1.5/v1") and P.home_network("http://192.168.1.5/v1") and not P.home_network("https://api.deepseek.com"), "localhost and the home network are told apart")
	check(P.error_text("{\"error\":{\"message\":\"model 'x' not found, key sk-abc\"}}", "sk-abc") == "model 'x' not found, key …" and P.error_text("{\"error\":\"plain words\"}") == "plain words" and P.error_text("<html>") == "", "A service's own words are one short line without the key")
	var thought: Dictionary = P.parse_reply(JSON.stringify({"choices": [{"message": {"content": "<think>She greets him.</think>\nおはよう"}}]}), [{"text": "Good morning.", "source": "en", "target": "ja"}], true)
	check(thought.reason == "" and thought.outputs == ["おはよう"], "Thinking left in front of the answer is dropped")
	var home_body: Dictionary = JSON.parse_string(P.request_body(P.merge_config({}, {"provider": "ollama", "base_url": "192.168.1.5", "model": "q"}), [{"text": "Hi", "source": "en", "target": "ja"}], []))
	var cloud_body: Dictionary = JSON.parse_string(P.request_body(P.merge_config({}, {"provider": "deepseek"}), [{"text": "Hi", "source": "en", "target": "ja"}], []))
	check(home_body.max_tokens == P.MAX_OUTPUT_TOKENS and home_body.reasoning_effort == "none" and cloud_body.max_tokens < 200, "A model at home is not held to a few tokens; a paid one still is")
	# Style
	check(P.clean_style("  a\r\nb\u0007c  ") == "a\nbc", "Control characters leave a style note")
	check(P.clean_style("x".repeat(900)).length() == P.STYLE_LIMIT, "A style note is capped")
	check(P.style_text({"style": "custom", "style_custom": "keep names"}) == "keep names" and P.style_text({"style": "variety"}) == P.STYLES.variety and P.style_text({}) == "", "Preset and custom notes resolve")
	var base := {"provider": "gemini", "base_url": P.PRESETS.gemini.base, "model": "m1", "style": "general"}
	var other := base.duplicate(); other.style = "variety"
	var third := base.duplicate(); third.model = "m2"
	check(P.engine(base).begins_with("llm:") and P.engine(base).length() == 20 and P.engine(base) == P.engine(base.duplicate()), "The engine tag is stable")
	check(P.engine(base) != P.engine(other) and P.engine(base) != P.engine(third), "Style and model change the engine tag")
	# Prompt
	var prompt := P.system_prompt("ja", "ko", "", false)
	check("from Japanese into Korean" in prompt and "\"lines\"" in prompt and "Style notes" not in prompt, "The batch prompt names both languages and the reply shape")
	check("into Simplified Chinese" in P.system_prompt("", "zh-Hans", "", true) and "from" not in P.system_prompt("", "zh-Hans", "", true).get_slice(".", 0), "An unknown source language is left out")
	check(P.system_prompt("ja", "ko", "keep names", true).ends_with("Style notes from the viewer:\nkeep names"), "The viewer's note follows the fixed part")
	# Context
	var ordered := []
	for i in 12: ordered.append(line("L%d" % i, i * 4.0))
	var batch := [ordered[10], ordered[11]]
	check(P.context_for(batch, ordered) == ["L4", "L5", "L6", "L7", "L8", "L9"], "Context is the six lines before the batch")
	check(P.context_for([ordered[0]], ordered).is_empty(), "The first line has no context")
	var far := [line("old", 0.0), line("new", 100.0)]
	check(P.context_for([far[1]], far).is_empty(), "Lines more than thirty seconds back are not context")
	check(P.context_for([line("a")], [line("b"), line("a")]).is_empty(), "Lines without a time carry no context")
	# Request
	var body: Dictionary = JSON.parse_string(P.request_body(base, batch, ["L8", "L9"]))
	check(body.model == "m1" and body.temperature == 0 and body.stream == false and body.messages.size() == 2, "The request names the model and asks for no stream")
	var user: Dictionary = JSON.parse_string(body.messages[1].content)
	check(user.context == ["L8", "L9"] and user.lines.size() == 2 and int(user.lines[1].id) == 2 and user.lines[1].text == "L11", "Lines are numbered from one beside their context")
	var single: Dictionary = JSON.parse_string(P.request_body(base, [line("こんにちは")], []))
	check(single.messages[1].content == "こんにちは" and "translation only" in single.messages[0].content, "A lone line is sent as plain text")
	check(int(single.max_tokens) > 96 and int(JSON.parse_string(P.request_body(base, [line("あ".repeat(900))], [])).max_tokens) == P.MAX_OUTPUT_TOKENS, "The output allowance follows the text and is capped")
	check("Authorization: Bearer k1" in P.headers("k1") and not Array(P.headers("")).any(func(h): return h.begins_with("Authorization")), "The key is sent only when there is one")
	# Replies
	var good := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"나\"}]}"), batch, false)
	check(good.outputs == ["가", "나"] and good.reason == "" and good.tokens_in == 40 and good.tokens_out == 12, "A numbered reply maps back to its lines")
	check(P.parse_reply(reply("```json\n{\"lines\":[{\"id\":2,\"text\":\"나\"},{\"id\":1,\"text\":\"가\"}]}\n```"), batch, false).outputs == ["가", "나"], "Fences and order do not matter")
	check(P.parse_reply(reply("Sure! {\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"나\"}]} Done."), batch, false).outputs == ["가", "나"], "Words around the JSON are ignored")
	var short := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"}]}"), batch, false)
	check(short.reason == "format" and short.partial == {0: "가"} and short.problem == {"code": "missing", "count": 1}, "A missing line keeps the others and says one is missing")
	var twice := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":1,\"text\":\"나\"}]}"), batch, false)
	check(twice.reason == "format" and twice.partial == {0: "가"} and twice.problem.code == "missing", "A repeated number keeps its first answer")
	var misnumbered := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":3,\"text\":\"나\"}]}"), batch, false)
	check(misnumbered.reason == "format" and misnumbered.partial == {0: "가"} and misnumbered.problem == {"code": "ids", "count": 1}, "A number outside the batch is a wrong number")
	var blank := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"\"}]}"), batch, false)
	check(blank.reason == "format" and blank.partial == {0: "가"}, "An empty line is asked again, the rest kept")
	check(P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"\"},{\"id\":2,\"text\":\"\"}]}"), batch, false).reason == "refused", "Every line empty is a refusal")
	# What small models write instead of the asked shape, still read as answers.
	check(P.parse_reply(reply("{\"lines\":[{\"id\":\"1\",\"text\":\"가\"},{\"id\":\"2\",\"text\":\"나\"}]}"), batch, false).outputs == ["가", "나"], "Numbers written as text count")
	check(P.parse_reply(reply("{\"lines\":[{\"id\":1,\"translation\":\"가\"},{\"id\":2,\"translation\":\"나\"}]}"), batch, false).outputs == ["가", "나"], "\"translation\" stands for \"text\"")
	check(P.parse_reply(reply("[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"나\"}]"), batch, false).outputs == ["가", "나"], "A bare list without \"lines\" counts")
	check(P.parse_reply(reply("{\"translations\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"나\"}]}"), batch, false).outputs == ["가", "나"], "Another name for the list counts")
	check(P.parse_reply(reply("{\"lines\":[\"가\",\"나\"]}"), batch, false).outputs == ["가", "나"], "Plain answers count when there are exactly as many")
	var extra := P.parse_reply(reply("{\"lines\":[\"가\",\"나\",\"다\"]}"), batch, false)
	check(extra.reason == "format" and extra.partial.is_empty() and extra.problem == {"code": "extra", "count": 1}, "Too many unnumbered answers cannot be matched")
	check(P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"나\"},{\"id\":3,\"text\":\"context\"}]}"), batch, false).outputs == ["가", "나"], "Context it translated too is left out")
	var cut := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"te", "length"), batch, false)
	check(cut.reason == "format" and cut.partial == {0: "가"} and cut.problem == {"code": "cut", "count": 1}, "A reply cut off keeps the answers that are whole")
	var quote := P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"가\"},{\"id\":2,\"text\":\"他说\"走\"\"}]}"), batch, false)
	check(quote.reason == "format" and quote.partial == {0: "가"} and quote.problem.code == "missing" and "他说" in str(quote.reply), "A stray quote costs only its own line; the reply is kept for the log")
	var broken := P.parse_reply(reply("{\"lines\": oops"), batch, false)
	check(broken.reason == "format" and broken.problem.code == "not_json", "Broken JSON says so")
	check(P.parse_reply(reply("{\"result\":\"ok\"}"), batch, false).problem.code == "no_lines", "JSON without a list says so")
	check(P.parse_reply(reply("I can't help with that request."), batch, false).reason == "refused", "Prose instead of JSON is a refusal")
	check(P.parse_reply(reply(""), batch, false).reason == "refused" and P.parse_reply(reply(null), batch, false).reason == "refused", "No content is a refusal")
	check(P.parse_reply(reply("x", "content_filter"), [line("a")], true).reason == "refused", "A content filter stop is a refusal")
	check(P.parse_reply("<html>", batch, false).reason == "format" and P.parse_reply("{\"error\":{}}", batch, false).reason == "format", "Anything else is a format error")
	check(P.parse_reply(reply("\"안녕\""), [line("こんにちは")], true).outputs == ["안녕"], "Quotes around a lone line are dropped")
	check(P.parse_reply(reply("I'm sorry, but I can't assist with translating this content because it may violate the usage policies."), [line("だめ")], true).reason == "refused", "A long answer to a short line is a refusal")
	check(P.parse_reply(reply("짧은 대답"), [line("だめ")], true).outputs == ["짧은 대답"], "A short answer to a short line is kept")
	check(P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"안녕\"}]}"), [line("こんにちは")], true).outputs == ["안녕"], "A lone line answered in the batch shape is unwrapped")
	check(P.parse_reply(reply("{\"lines\":[{\"id\":1,\"text\":\"a\"},{\"id\":2,\"text\":\"b\"}]}"), [line("こんにちは")], true).reason == "format", "Two answers to a lone line are a format error")
	check(P.parse_reply(reply("ok", "stop", {}), [line("a")], true).tokens_in == 0, "Missing usage counts as zero")
	# Model list
	check(P.parse_models("{\"data\":[{\"id\":\"models/b\"},{\"id\":\"a\"},{\"x\":1}]}") == ["a", "b"] and P.parse_models("nope").is_empty(), "Model ids are listed and sorted")
	# Settings
	var merged := P.merge_config({}, {"provider": "DeepSeek"})
	check(merged.provider == "deepseek" and merged.base_url == P.PRESETS.deepseek.base and merged.model == P.PRESETS.deepseek.model, "Choosing a service fills its address and model")
	merged = P.merge_config(merged, {"model": " my-model ", "base_url": "not a url", "style": "variety", "proxy": "browser"})
	check(merged.model == "my-model" and merged.base_url == P.PRESETS.deepseek.base and merged.style == "variety" and merged.proxy == "browser", "Bad addresses are ignored, other fields apply")
	merged = P.merge_config(merged, {"style": "保留吐槽语气", "proxy": "tor"})
	check(merged.style == "custom" and merged.style_custom == "保留吐槽语气" and merged.proxy == "browser", "Free text becomes a custom note; unknown routes are ignored")
	check(P.merge_config({"provider": "gemini", "base_url": "https://mine/v1", "model": "m"}, {"provider": "gemini"}).base_url == "https://mine/v1", "Keeping the service keeps an edited address")
	check(P.clean_key(" Bearer sk-abc ") == "sk-abc" and P.clean_key("sk abc") == "" and P.clean_key("密钥") == "" and P.clean_key("k".repeat(600)) == "", "Keys are trimmed and must be printable ASCII")
	var file := P.parse_file("﻿{\"provider\":\"gemini\",\"api_key\":\"sk-1\",\"model\":\"x\",\"style\":\"综艺\"}")
	check(file.key == "sk-1" and file.has_key and file.config.model == "x" and file.config.style == "custom", "A settings file yields the key and fields")
	check(P.parse_file("[]").is_empty() and P.parse_file("sk-abc").is_empty() and not P.parse_file("{\"provider\":\"deepseek\"}").has_key, "Text without braces is not a settings file; a file may omit the key")
	# A file with a mistake is refused whole, and says where.
	var wrong := func(text: String) -> String:
		var parsed := P.parse_file(text)
		return "%s:%s" % [parsed.get("error", "ok"), parsed.get("detail", "")]
	check(wrong.call("{\"provider\":\"deepseek\",}") == "ok:" and wrong.call("{“provider”:“deepseek”}") == "json:" and wrong.call("{\"provider\":\"deepseek\"") == "json:", "A trailing comma is let through; curly quotes or a missing brace are reported as bad JSON")
	check(wrong.call("{\"provider\":\"deepseek\",\"apikey\":\"sk-1\"}") == "field:apikey", "A misspelt line is named")
	check(wrong.call("{\"provider\":\"deepseek\",\"model\":5}") == "text:model" and wrong.call("{\"model\":\"x\"}") == "missing:provider", "Values must be text, and the service must be named")
	check(wrong.call("{\"provider\":\"chatgpt\"}") == "provider:chatgpt" and wrong.call("{\"provider\":\"DeepSeek\"}") == "ok:", "Unknown services are refused; capitals are not a mistake")
	check(wrong.call("{\"provider\":\"ollama\",\"model\":\"q\"}") == "missing:base_url" and wrong.call("{\"provider\":\"openrouter\"}") == "missing:model" and wrong.call("{\"provider\":\"gemini\",\"base_url\":\"ftp://api.x.com\"}") == "address:" and wrong.call("{\"provider\":\"ollama\",\"model\":\"q\",\"base_url\":\"192.168.1.7\"}") == "ok:", "Services without a usual address or model need them written out; a bare IP is completed")
	check(wrong.call("{\"provider\":\"gemini\",\"api_key\":\"%s\"}" % P.KEY_PLACEHOLDER) == "placeholder:" and wrong.call("{\"provider\":\"gemini\",\"api_key\":\"sk 密钥\"}") == "key:" and wrong.call("{\"provider\":\"gemini\",\"proxy\":\"vpn\"}") == "proxy:vpn", "The sample key, a broken key and an unknown route are refused")
	var sample := P.file_template({"provider": "deepseek", "base_url": P.PRESETS.deepseek.base, "model": P.PRESETS.deepseek.model})
	check(JSON.parse_string(sample) is Dictionary and wrong.call(sample) == "placeholder:" and not "base_url" in sample and wrong.call(sample.replace(P.KEY_PLACEHOLDER, "sk-real-1")) == "ok:", "The sample the headset writes imports once its key is filled in")
	check("base_url" in P.file_template({"provider": "ollama", "base_url": "http://10.0.0.2:11434/v1", "model": "q"}) and not "api_key" in P.file_template({"provider": "ollama", "base_url": "http://10.0.0.2:11434/v1", "model": "q"}), "A local service's sample has its address and no key")
	# Each preset turns reasoning off its own way; the bare request carries none of it.
	var tuned := func(provider: String, plain: bool = false) -> Dictionary:
		return JSON.parse_string(P.request_body({"provider": provider, "model": P.PRESETS[provider].model}, [line("a")], [], plain))
	check(tuned.call("deepseek").thinking.type == "disabled" and tuned.call("gemini").reasoning_effort == "minimal" and tuned.call("deepseek").has("max_tokens"), "DeepSeek and Gemini are asked not to reason")
	check(tuned.call("openai").reasoning_effort == "none" and tuned.call("openai").has("max_completion_tokens") and not tuned.call("openai").has("max_tokens") and not tuned.call("openai").has("temperature"), "OpenAI takes its own names for the cap and no temperature")
	check(tuned.call("openai", true).size() == 3 and tuned.call("openai", true).has("messages") and not tuned.call("custom").has("reasoning_effort"), "The bare request has only what every service accepts")
	# Whole films: what was said before with its translation, what follows, larger answers.
	var film_lines := []
	for i in 12: film_lines.append({"text": "F%d" % i, "source": "ja", "target": "zh-Hans", "key": "f%d" % i, "start": 100.0 + i})
	var film_batch: Array = film_lines.slice(4, 8)
	var around: Dictionary = P.film_context(film_batch, film_lines, {"f3": {"text": "译3"}}, [{"text": "B1", "translation": "前1"}, {"text": "B2", "translation": ""}], [{"text": "A1"}])
	check(around.earlier.size() == 6 and around.earlier[0] == {"source": "B1", "translation": "前1"} and around.earlier[1] == {"source": "B2"} and around.earlier[5] == {"source": "F3", "translation": "译3"}, "Earlier lines carry the translations already chosen, stored film first")
	check(around.later == ["F8", "F9", "F10", "F11"], "Later lines are capped and come from the list before the stored film")
	var long_before := []
	for i in 20: long_before.append({"text": "B%d" % i, "translation": "T%d" % i})
	check(P.film_context(film_batch, film_lines, {}, long_before, []).earlier.size() == P.FILM_EARLIER and P.film_context(film_batch, film_lines, {}, long_before, []).earlier[-1].source == "F3", "Only the nearest earlier lines are sent")
	var film_body: Dictionary = JSON.parse_string(P.request_body(base, film_batch, [], false, around))
	var film_user: Dictionary = JSON.parse_string(film_body.messages[1].content)
	check(film_user.lines.size() == 4 and film_user.earlier.size() == 6 and film_user.later.size() == 4 and not film_user.has("context") and "\"earlier\"" in str(film_body.messages[0].content), "A film request names its earlier and later lines")
	var one_film: Dictionary = JSON.parse_string(P.request_body(base, [film_lines[0]], [], false, P.film_context([film_lines[0]], [film_lines[0]], {}, [], [])))
	check(str(one_film.messages[1].content).begins_with("{") and int(JSON.parse_string(P.request_body(base, [line("あ".repeat(2000))], [], false, around)).max_tokens) == P.FILM_OUTPUT_TOKENS, "A film line always answers as JSON and may answer at length")
	check(P.merge_config({"provider": "deepseek", "film_model": "x"}, {"film_model": " deepseek-pro "}).film_model == "deepseek-pro" and P.merge_config({"provider": "deepseek", "film_model": "x"}, {"provider": "openai"}).film_model == "", "The film model is trimmed and does not follow another service")
	print("Translation LLM protocol: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
