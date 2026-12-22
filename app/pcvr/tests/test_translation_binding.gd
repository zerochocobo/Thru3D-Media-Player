extends SceneTree
# No sockets or real secrets. Simulate the shared encrypted store's exact cleartext interface.
const Service := preload("res://scripts/translation_service.gd")
const Protocol := preload("res://scripts/translation_llm_protocol.gd")
class MemoryStore extends RefCounted:
	var contents := ""
	func translation_key_load() -> String: return contents
	func translation_key_save(value: String) -> bool:
		contents = value
		return true

func _initialize() -> void:
	var profile := ConfigFile.new()
	var store := MemoryStore.new()
	var fixture := "pcvr-synthetic-credential"
	Service.load_settings(profile,store)
	var local := Service.accept_test({"provider":"ollama","model":"test","base_url":"http://127.0.0.1:11434/v1"},"")
	var cloud := Service.accept_test({"provider":"openai","model":"test","base_url":"https://example.invalid/v1"},fixture)
	var switched := Service.choose("ollama")
	Service.save(profile)
	Service.load_settings(profile,store)
	var wrong := not Service.key.is_empty() or "Authorization" in str(Protocol.headers(Service.key))
	var valid: bool = local and cloud and switched and Service.ready() and Service.config.provider=="ollama"
	var retained := Service.choose("openai") and Service.key==fixture
	print("PCVR_KEY_BINDING setup=",valid," wrong_provider=",wrong," retained=",retained)
	quit(0 if valid and not wrong and retained else 1)
