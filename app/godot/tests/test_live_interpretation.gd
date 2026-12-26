extends SceneTree
const Listening := preload("res://scripts/live_interpretation.gd")
const Memory := preload("res://scripts/file_listening_memory.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Main := preload("res://scripts/main.gd")
const Style := preload("res://scripts/subtitle_style.gd")
const Player := preload("res://scripts/mpv_video_display.gd")
class Platform extends RefCounted:
	var configurations := []
	var narration := []
	var ready := []
	var report := {"epoch": 1, "buffered": true, "state": "ready", "cues": []}
	func set_mpv_listening(_id: int, value: String) -> bool: configurations.append(JSON.parse_string(value)); return true
	func get_mpv_listening(_id: int) -> String: return JSON.stringify(report)
	func listening_ready(_id: int, epoch: int) -> void: ready.append(epoch)
	func set_mpv_narration(_id: int, value: String) -> bool: narration.append(JSON.parse_string(value)); return true
	func set_mpv_subtitle(_id: int, _track: int) -> bool: return true
	func set_mpv_subtitle_delay(_id: int, _delay: float) -> bool: return true
	func close_mpv_video(_id: int) -> void: pass
	func get_mpv_subtitle_bitmap(_id: int, _version: int) -> PackedByteArray: return PackedByteArray([255, 255, 255, 255])
	func list_mpv_subtitle_files(_id: int, _request: int) -> bool: return true
	func load_mpv_subtitle_file(_id: int, _request: int, _filename: String) -> bool: return true
class Video extends Node3D:
	var platform := Platform.new()
	var media := {"session_id": 1, "playback": {"details": {"audio_tracks": [{"id": 1}]}}}
	var cast_token := 0
	var disc := {"menu_session": false}
	var tracks := []
	var subtitle_files := []
	var subtitle_file_loading := ""
	var subtitle_line := 0
	func subtitle_tracks() -> Array: return tracks
var checks := 0
var failures := []
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label); push_error(label)
func tap(menu: Node3D, target: int) -> bool:
	for button in menu._buttons:
		if button.target != target: continue
		var origin: Vector3 = button.node.to_global(Vector3(0, 0, 1))
		menu.press_pointer("left_hand", origin, -menu.global_basis.z, true)
		menu.release_pointer("left_hand", origin, -menu.global_basis.z, true)
		return true
	return false
func choose(menu: Node3D, key: String, value: Variant) -> bool:
	for target in menu.choices.targets:
		var field: Dictionary = menu.choices.targets[target]
		if field.key == key and field.kind == "open": tap(menu, target); break
	for target in menu.choices.targets:
		var field: Dictionary = menu.choices.targets[target]
		if field.key == key and field.kind == "choose" and field.value == value: return tap(menu, target)
	return false
## The languages are on a page of their own behind their row.
func choose_language(menu: Node3D, value: String) -> bool:
	return (menu._speech_page() or tap(menu, menu.SPEECH_OPEN)) and choose(menu, "listening_source", value)
func _initialize() -> void: run.call_deferred()
func run() -> void:
	check(Listening.status_label("source_busy") == "Source connection limit reached. Try again shortly.", "CDN connection limit has a distinct status")
	check(Listening.status_label("audio_error") == "Unable to open the audio track", "Audio opening failure is distinct from model availability")
	var digest := Listening.listening_digest({"state": "preparing", "phase": "models", "position": 600.0, "cached_until": 640.0, "model_instance": 7,
		"hold": "output", "hold_s": 81.26, "holds": {"output": 812, "late_clock": 3.0, "bad": "x"}, "restarts": {"seek": 2},
		"cues": [{"text": "secret"}], "cache_loaded": true, "tick_age": 0.04})
	check(digest.state == "preparing" and digest.phase == "models" and digest.hold == "output" and is_equal_approx(digest.hold_s, 81.3), "Listening digest keeps the stage and the hold")
	check(digest.cached_ahead == 40.0 and digest.engine and digest.cache_loaded and digest.cues == 1, "Listening digest reports cache and engine")
	check(digest.holds == {"output": 812, "late_clock": 3} and digest.restarts == {"seek": 2}, "Listening digest keeps only numeric counts")
	check(not JSON.stringify(digest).contains("secret"), "Listening digest never carries recognized text")
	var odd := Listening.listening_digest({"state": 3, "position": "x", "ahead": NAN, "buffered": "yes", "holds": [1], "cues": "x"})
	check(odd.state == "" and odd.ahead == 0.0 and not odd.buffered and odd.holds.is_empty() and odd.cues == -1, "Malformed listening report digests without errors")
	check(Listening.listening_digest({}).state == "none", "Missing listening controller reads as none")
	var video := Video.new(); root.add_child(video)
	var item := Listening.new(video)
	item.memory = Memory.new("user://live-interpretation-test")
	Privacy.configure_file_settings("all")
	var settings := ConfigFile.new()
	item.load_settings(settings); item.reset_source("file:///movie-a.mp4")
	check(item.auto_start == "off" and item.translation_only, "Fresh settings default to manual activation and translation only")
	check(item.source == "ja" and item.target == "" and not item.enabled, "Japanese default; no global opt-in or translation")
	check(item.set_option("listening_lead", 8.0) and item.lead == 8, "JSON integer-valued float uses the same lookahead choices as the UI")
	check(not item.set_option("listening_lead", 8.5) and item.lead == 8, "Fractional lookahead remains invalid")
	settings.set_value("live_interpretation", "lead", 20.0); item.load_settings(settings)
	check(item.lead == 20, "Legacy numeric preference restores without falling back to twelve")
	settings.erase_section("live_interpretation"); item.load_settings(settings)
	check(item.available() and item.set_option("listening_enabled", true), "No subtitles exposes listening")
	item.set_option("listening_source", "en"); item.set_option("listening_lead", 20); item.save(settings)
	check(not settings.has_section_key("live_interpretation", "enabled"), "Activation never saved globally")
	item.reset_source("file:///movie-b.mp4")
	check(not item.enabled and item.source == "en" and item.lead == 20, "Next video off, global choices retained")
	item.reset_source("file:///movie-a.mp4")
	check(item.enabled, "Original video's activation restored")
	video.tracks = [{"id": 2, "language": "en"}]; check(item.available() and item.active(), "Embedded subtitles do not block listening")
	video.tracks.clear(); video.subtitle_files = ["movie.srt"]; check(item.available(), "Sidecar candidates do not block listening")
	video.subtitle_files.clear(); video.cast_token = 3; check(not item.available(), "Ephemeral casting does not inherit activation")
	video.cast_token = 0
	video.media.playback.details.audio_tracks = []; item._poll_at = Time.get_ticks_msec() + 60000; item.tick()
	check(item.active() and video.platform.configurations[-1].enabled, "A seek's empty track list keeps the running session and its model")
	check(not item.available(), "Switching on still requires an audio track")
	check(item.snapshot().listening_available, "Running listening switch remains visible while seek metadata is empty")
	var sent: Dictionary = video.platform.configurations[-1]
	check(sent.media == Memory.key_for("file:///movie-a.mp4") and sent.persist and not sent.network, "Recognized text may persist per file under the per-file settings policy")
	Privacy.configure_file_settings("none"); item._payload = ""; item.tick()
	check(not video.platform.configurations[-1].persist, "No per-file memory keeps recognized text in memory only")
	Privacy.configure_file_settings("all"); item._payload = ""; item.tick()
	video.media.playback.details.audio_tracks = [{"id": 1}]
	var cue := {"start": 5.0, "end": 7.0, "text": "Hello"}
	video.platform.report.cues = [cue]; item._poll_at = 0; item.tick()
	check(item.text_at(4.99) == "" and item.text_at(5.0) == "Hello" and item.text_at(7.0) == "", "Media-time cue; never early or after end")
	check(video.platform.ready == [1], "Original-only startup releases after lookahead")
	item.report.position = 5.0; item.report.playing = false; item.report.age = 0.1
	check(item.playback_position(9.0) == 5.0, "Paused audio clock does not extrapolate")
	item.report.playing = true; item.report.speed = 2.0
	check(item.playback_position(9.0) >= 5.2 and item.playback_position(9.0) < 5.4, "Audible clock extrapolates at playback speed")
	item.report.age = 0.6
	check(item.playback_position(9.0) == 9.0, "Stale audio report falls back to presented frame")
	item.target = "zh-Hans"
	var key: String = item.Protocol.cache_key("Hello", "en", "zh-Hans")
	item.translator.cache[key] = {"text": "你好"}
	check(item.text_at(6) == "你好", "Translation alone by default")
	var generation: int = item.translator.generation
	check(item.set_option("listening_translation_only", false) and item.text_at(6) == "你好\nHello", "Bilingual shows translation above original")
	item.save(settings, false); item.translation_only = true; item.load_settings(settings)
	check(not item.translation_only and item.text_at(6) == "你好\nHello", "Remember an explicit bilingual preference")
	check(item.set_option("listening_translation_only", true) and item.text_at(6) == "你好", "Translation only changes the current cue immediately")
	item.save(settings, false); item.translation_only = false; item.load_settings(settings)
	check(item.snapshot().listening_translation_only and item.text_at(6) == "你好", "Display preference survives reload")
	item.translator.cache[key].text = "  "
	check(item.text_at(6) == "Hello", "Blank translation leaves the recognized text visible")
	item.translator.cache[key].text = "你好"
	check(item.set_option("listening_translation_only", false) and item.text_at(6) == "你好\nHello" and generation == item.translator.generation, "Display changes preserve recognition and translation")
	item.report.position = 6.0; item.report.playing = false; item.report.age = 0.0; item._received_at = Time.get_ticks_msec()
	item._observe_shown(item.report.cues); item._observe_shown(item.report.cues)
	check(item.translator.stats.due.size() == 1 and item.translator.stats.due[0][0] == 1, "A line shown translated is counted once")
	var later := {"start": 6.5, "end": 8.0, "text": "Bye"}
	item.report.cues = [cue, later]; item.report.position = 7.0; item._observe_shown(item.report.cues)
	check(item.translator.stats.due.back()[0] == 0 and item._missed.size() == 1, "A line shown untranslated is remembered")
	item.translator.cache[item.Protocol.cache_key("Bye", "en", "zh-Hans")] = {"text": "再见"}; item._observe_shown(item.report.cues)
	check(item._missed.is_empty() and item.translator.stats.miss_wait_ms.size() == 1, "Its late translation time is recorded")
	var soon := {"start": 9.5, "end": 11.0, "text": "Soon"}
	item.report.position = 6.0; item.report.cues = [cue, soon]
	var due: Dictionary = item._due_untranslated(item.report.cues)
	check(due.size() == 1 and due.has(item.Protocol.cache_key("Soon", "en", "zh-Hans")), "An untranslated line within 4 s is due")
	item.report.position = 4.0
	check(item._due_untranslated(item.report.cues).is_empty(), "Translated current lines and later lines are not due")
	item.translator._session = {"ig": "kept"}
	video.media.session_id += 1; item._poll_at = Time.get_ticks_msec() + 60000; item.tick()
	check(item.translator.cache.has(key) and item.translator._session.get("ig") == "kept", "A seek's new player session keeps translations and the Bing session")
	item.WorkGate.legacy = true; video.media.session_id += 1; item.tick(); item.WorkGate.legacy = false
	check(item.translator.cache.is_empty(), "Legacy scheduling cleared them on every player session")
	item.translator.cache[key] = {"text": "\u4f60\u597d"}
	item.report.cues = [cue]
	check(Style.display_text(item.text_at(6), 1) == "你好" and Style.display_text(item.text_at(6), 2) == "Hello", "Shared line selection chooses translation or original")
	item.report.state = "preparing"; item.report.phase = "models"; item.report.model_progress = 25
	check(item.preparation_caption().ends_with("25%"), "Model verification shows measured progress")
	item.report.phase = "recognition"; item.report.buffer_progress = 40; item.report.buffered = false
	check(item.preparation_caption() == Listening.I18n.t("Recognizing speech…"), "Audio progress is not presented as subtitle completion")
	item.report.phase = "task"; item.report.cache_progress = 48
	check(item.preparation_caption() == Listening.I18n.t("Pre-generating · %d%%") % 48, "A pre-generation task for this film shows its progress, not a model check")
	item.report.phase = "model_load"
	check(not "%" in item.preparation_caption(), "Unknown model load progress is not fabricated")
	item.report.state = "ready"; item.report.buffered = true
	check(item.preparation_caption().is_empty(), "Ready subtitles clear preparation feedback")
	video.platform.report.epoch = 2; video.platform.report.cues = []; item._poll_at = 0; item.tick()
	check(item.text_at(6).is_empty() and item.translator.cache.has(key), "Seek clears old cues while retaining bounded translation cache")
	var client = item.translator; client.enabled = true
	client.cache.clear()
	client.observe_sentences([cue, cue], "en", "zh-Hans")
	check(client.jobs.size() == 1 and client.jobs[0].size() == 1, "Repeated final sentences merge to one request")
	client.cache[key] = {"text": "你好"}; client._signature = ""; client.observe_sentences([cue], "en", "zh-Hans")
	check(client.jobs.is_empty(), "Cached sentence never retranslates")
	client.cache.clear(); client._signature = ""; client.observe_sentences([cue], "en", "en")
	check(client.jobs.is_empty(), "Matching language requires no provider")
	check(client.request_spacing_ms == 2000, "Video translation requests spaced at least two seconds")
	# Both providers cooling down: keep the sentence queued, never fail it unsent.
	client._signature = ""; client.observe_sentences([cue], "en", "zh-Hans")
	client._cooldown = {"Bing": Time.get_ticks_msec() + 60000, "Edge": Time.get_ticks_msec() + 30000}
	client._next_at = 0; client.tick(true)
	check(client.failed.is_empty() and client.jobs.size() == 1 and client.current.is_empty() and client._next_at >= Time.get_ticks_msec() + 29000,
		"Cooling providers requeue sentences until the earliest one is available")
	client.failed[key] = Time.get_ticks_msec() - client.RETRY_MS - 1; client.jobs.clear(); client._signature = ""
	client.observe_sentences([cue], "en", "zh-Hans")
	check(client.jobs.size() == 1, "A failed sentence is retried after the retry interval")
	client.jobs.clear(); client.failed[key] = Time.get_ticks_msec() - client.RETRY_MS - 1; client._next_at = 0
	client.tick(true)
	check(client.jobs.size() == 1, "A failed line still on screen retries without new text arriving")
	client.failed.clear(); client.jobs.clear(); client._cooldown = {"Bing": 0, "Edge": 0}
	# Head-locked status without opening the control bar.
	var saved_target: String = item.target; var saved_report: Dictionary = item.report
	item.target = ""; item.report = {"state": "ready", "buffered": true, "ahead": 12.4, "cues": []}
	check(item.status_caption(100.0).is_empty(), "Brief caption gaps do not flash a status")
	item._empty_caption_since = Time.get_ticks_msec() - 4001
	check(item.status_caption(100.0) == Listening.I18n.t("No text recognized for this segment"), "Sustained empty result does not claim audio or subtitles are ready")
	item.report.phase = "task"
	check(item.status_caption(100.0) == Listening.I18n.t("No text recognized for this segment"), "Pre-generation does not promise nonexistent current text")
	item.report.erase("phase")
	item.report.cues = [{"start": 99.0, "end": 101.0, "text": "Hello"}]
	check(item.status_caption(100.0).is_empty(), "A shown subtitle needs no status")
	item.target = "zh-Hans"; item.report.cues = []
	client.entries = [{"key": key}]; client.jobs = [[{"key": key}]]
	check(item.status_caption(100.0).is_empty(), "Unrelated queued translations do not mislabel an empty current segment")
	client._cooldown = {"Bing": Time.get_ticks_msec() + 30000, "Edge": Time.get_ticks_msec() + 45000}
	check(item.status_caption(100.0).is_empty(), "Cooldown does not claim an original is showing when no cue exists")
	client._cooldown = {"Bing": 0, "Edge": 0}; client.jobs.clear(); client.failed[key] = Time.get_ticks_msec()
	check(item.status_caption(100.0).is_empty(), "Failed future translations do not claim visible original text")
	client.failed.clear(); item.report.cues = [{"start": 99.0, "end": 101.0, "text": "Hello"}]
	var shown_key: String = item.Protocol.cache_key(item.Protocol.normalize("Hello", item.Protocol.language(item.source)), item.Protocol.language(item.source), item.target)
	client.cache[shown_key] = {"text": "你好"}
	check(item.status_caption(100.0).is_empty(), "A translated shown line needs no status")
	client.cache.erase(shown_key)
	client.jobs = [[{"key": key}]]
	check(item.status_caption(100.0) == Listening.I18n.t("Translating · %d pending") % 1, "A shown original still being translated says so")
	client.jobs.clear()
	check(item.status_caption(100.0) == Listening.I18n.t("Some lines untranslated · showing original"), "A shown original with no translation work is explained")
	item.report.state = "preparing"; item.report.phase = "recognition"; client.jobs = [[{"key": key}], [{"key": "other"}]]
	check(item.preparation_caption() == Listening.I18n.t("Translating · %d pending") % 2, "Preparing translation counts its queue")
	client.jobs.clear()
	item.report = {"state": "audio_error"}
	check(item.status_caption(100.0) == Listening.I18n.t("Unable to open the audio track"), "Errors stay visible without the control bar")
	client.failed.clear(); client.entries = []; item.target = saved_target; item.report = saved_report
	check(Listening.rows({"listening_available": false}).is_empty(), "Unsupported playback has no listening controls")
	var rows := Listening.rows({"listening_available": true, "listening_enabled": true})
	check(rows.size() == 6 and rows.all(func(row): return row.get("speech", false) or not str(row.field.key).begins_with("narration")), "Live preferences without narration")
	var menu := Menu.new()
	menu.state_provider = func():
		var state := {"has_video": true, "title": "Video", "duration_ms": 240000, "subtitle_options": [], "subtitle_track": 0}
		state.merge(item.snapshot()); return state
	menu.setting_requested.connect(func(key, value):
		if key == "subtitle_line": video.subtitle_line = value
		else: item.set_option(key, value); item.save(settings))
	root.add_child(menu); menu.toggle(); menu.set_process(false); menu._subtitle_open = true; menu.refresh(); menu._activate(menu.SUBTITLE_LISTENING)
	check(menu._buttons.all(func(button): return button.target != menu.SUBTITLE_ROW), "Listening is the only on/off control without subtitles")
	var controls: Array = menu._subtitle_controls()
	check(controls[0].field.key == "listening_enabled" and menu._subtitle_groups().back().group == "appearance", "Listening controls use their right pane while appearance stays on the left")
	menu._subtitle_appearance_open = true; menu.refresh(); controls = menu._subtitle_controls()
	check(not controls.any(func(row): return row.get("field", {}).get("key", "") == "listening_enabled") and menu._subtitle_group_states.has("listening"), "Appearance replaces detail controls while listening state remains on the left")
	check(controls.any(func(row): return row.get("field", {}).get("key", "") == "subtitle_line"), "Listening exposes the shared subtitle line control")
	check(choose(menu, "subtitle_line", 2) and video.subtitle_line == 2, "Ray selects original-only line through shared control")
	menu._activate(menu.SUBTITLE_LISTENING)
	check(choose_language(menu, "ja") and item.source == "ja" and menu._speech_page(), "Ray source selection commits")
	tap(menu, menu.SPEECH_BACK); menu.refresh()
	menu.refresh()
	check(choose(menu, "listening_target", "") and item.target == "", "Ray selects original only")
	menu.refresh()
	check(choose(menu, "listening_lead", 8) and item.lead == 8, "Ray lookahead selection commits")
	menu.refresh()
	check(choose(menu, "listening_enabled", false) and not item.enabled, "Ray switch disables listening")
	menu.refresh(); controls = menu._subtitle_controls()
	check(controls.size() == 6 and controls[0].field.key == "listening_enabled", "All listening preferences remain available while switched off")
	check(choose(menu, "listening_auto_start", "missing") and item.auto_start == "missing" and not item.enabled, "Player auto-start applies to new videos")
	menu.refresh()
	check(choose(menu, "listening_translation_only", true) and item.translation_only and not item.enabled, "Player display preference works while switched off")
	check(menu._buttons.all(func(button): return button.target != menu.SUBTITLE_ROW), "Disabled listening does not add a redundant Off row")
	var with_subtitles := {"has_video": true, "subtitle_options": [{"id": 1, "title": "English", "codec": "subrip"}], "subtitle_track": 1,
		"listening_available": true, "listening_enabled": false, "narration_available": true,
		"subtitle_files_available": true, "subtitle_files_state": "ready", "subtitle_files": ["movie.en.srt"]}
	menu.state_provider = func(): return with_subtitles
	menu.refresh()
	check(menu._buttons.any(func(button): return button.target == menu.SUBTITLE_ROW), "Authored subtitles retain their Off choice")
	controls = menu._subtitle_controls()
	check(controls[0].field.key == "listening_enabled" and menu._subtitle_groups().any(func(group): return group.group == "appearance"), "Embedded subtitles retain listening and appearance entries")
	check(menu._subtitle_groups().any(func(group): return group.group == "narration" and group.enabled), "Authored subtitle narration remains available with listening off")
	check(choose(menu, "listening_enabled", true) and item.enabled, "Ray can enable listening with authored subtitles present")
	with_subtitles.listening_enabled = true; menu._subtitle_appearance_open = true
	with_subtitles.subtitle_options[0].codec = "hdmv_pgs_subtitle"; menu.refresh()
	controls = menu._subtitle_controls()
	check(controls.any(func(row): return row.get("field", {}).get("key", "") == "subtitle_line"), "A selected PGS track does not hide live text appearance controls")
	check(controls.all(func(row): return not str(row.get("field", {}).get("key", "")).begins_with("narration_")), "Listening does not offer authored subtitle narration")
	menu._subtitle_files_open = true; menu.refresh(); menu._activate(menu.SUBTITLE_LISTENING)
	check(menu._subtitle_controls()[0].field.key == "listening_enabled" and choose(menu, "listening_enabled", false), "Listening switch remains usable while browsing sidecars")
	item.set_option("listening_enabled", true); item._poll_at = 0; item.tick()
	video.subtitle_file_loading = "file:///movie.srt"; item.tick()
	check(item.available() and video.platform.configurations[-1].enabled, "Pending subtitle import keeps listening available and running")
	video.subtitle_file_loading = ""; item._poll_at = 0; item.tick()
	check(item.available() and video.platform.configurations[-1].enabled, "Cancelled or failed import leaves listening running")
	video.tracks = [{"id": 7, "external": true, "codec": "subrip"}]; item.tick()
	check(item.available() and video.platform.configurations[-1].enabled, "Automatic external subtitle discovery does not stop listening")
	video.tracks.clear()
	var restored := Listening.new(video); restored.memory = Memory.new(item.memory.directory); restored.memory.load_saved(); restored.load_settings(settings)
	restored.reset_source("file:///movie-a.mp4")
	check(not restored.enabled and restored.source == "ja" and restored.lead == 8, "Reload restores global choices and per-video off")
	Privacy.configure_file_settings("none")
	check(not restored.memory.remember("file:///private.mp4", {"enabled": true}), "Privacy disables new activation persistence")
	Privacy.configure_file_settings("all")
	check_player_switching()
	check_auto_start()
	restored.translator.close(); menu.free()
	item.memory.entries.clear(); item.memory.dirty = true; item.memory.save()
	item.translator.close(); video.free()
	print("Live interpretation: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func check_auto_start() -> void:
	var player := Player.new(); root.add_child(player); player.set_process(false)
	var host := Platform.new(); player.platform = host
	player.media.begin(26); player._remember_file = false
	player.local_uri = "file:///auto-listening.mp4"
	var live := player.listening
	live.memory = Memory.new("user://live-auto-start-test")
	var settings := ConfigFile.new()
	settings.set_value(Listening.SECTION, "auto_start", true)
	settings.set_value(Listening.SECTION, "translation_only", "bad")
	live.load_settings(settings)
	check(live.translation_only and not live.set_option("listening_translation_only", 0), "Invalid display preference uses translation only")
	check(live.auto_start == "off" and not live.set_option("listening_auto_start", "bad"), "An invalid preference never starts speech")
	check(live.set_option("listening_auto_start", "missing"), "Accept the no-subtitles preference")
	live.save(settings, false)
	live.auto_start = "off"; live.load_settings(settings)
	check(live.auto_start == "missing" and Listening.Tasks.new(player).snapshot().listening_auto_start == "missing", "The restored preference reaches global settings")
	live.reset_source(player.local_uri)
	player.media.playback = {"details": {"audio_tracks": [], "subtitle_tracks": []}}
	player._restore_tracks()
	check(not live.enabled, "Wait for audio")
	player.media.playback.details.audio_tracks = [{"id": 1}]
	player.media.playback.details.erase("subtitle_tracks")
	player._restore_tracks()
	check(not live.enabled, "A missing track report is not a video without subtitles")
	player.media.playback.details.subtitle_tracks = [{"id": 2, "codec": "subrip"}]
	player._subtitle_auto_pending = false
	player._subtitle_load_request = 11; player._restore_tracks()
	check(not live.enabled, "An external subtitle is still loading")
	player._subtitle_load_request = 0; player._restore_tracks(); live.tick()
	check(live.enabled and host.configurations.back().enabled and not live.translator.enabled, "Unselected tracks allow offline automatic listening")
	live.save(settings)
	check(live.memory.lookup(player.local_uri).is_empty(), "Automatic activation never creates a per-film preference")
	player.subtitle_auto_load = true; player._subtitle_auto_pending = true
	player.media.playback.details.subtitle_tracks.append({"id": 3, "external": true, "codec": "subrip"})
	player._restore_tracks(); live.tick()
	check(player.subtitles.requested_track == 3 and not live.enabled and not host.configurations.back().enabled and live.memory.lookup(player.local_uri).is_empty(), "A late automatic sidecar wins without persisting Off")
	live.reset_source("file:///authored.mp4"); player._restore_tracks()
	check(not live.enabled, "A selected subtitle wins over missing-only mode")
	live.set_option("listening_auto_start", "always")
	live.reset_source("file:///always.mp4"); player._restore_tracks()
	check(live.enabled and player.subtitles.requested_track == 3, "Always keeps the original selection available underneath")
	var reopening := live.capture_reopen()
	live.reset_source(); live.reset_source("file:///always.mp4", false); live.restore_reopen(reopening)
	check(live.enabled and not live.translator.llm_only and live.capture_reopen() == reopening, "Layer reopens retain the activation and selected service")
	live.set_option("listening_enabled", false); live.save(settings)
	live.reset_source("file:///next.mp4"); player._restore_tracks()
	check(live.enabled, "Turning off one film does not affect the next")
	live.reset_source("file:///always.mp4"); player._restore_tracks()
	check(not live.enabled, "The saved per-film Off wins over Always")
	live.reset_source("file:///manual.mp4"); player._restore_tracks()
	check(player.set_subtitle_track(2) and not live.enabled and live.memory.lookup("file:///manual.mp4") == {"enabled": false}, "Manually selecting an authored track opts this film out")
	live.target = "zh-Hans"
	var microsoft := preload("res://tests/test_translation_llm_client.gd").FakeTranslator.new(player, false)
	microsoft.llm_allowed = true; microsoft.use = "live"
	live.translator.close(); live.translator = microsoft
	live.reset_source("file:///microsoft.mp4"); player._restore_tracks()
	check(live.enabled and not microsoft.llm_only, "Always uses Microsoft without an API key")
	host.report.cues = [{"start": 0.0, "end": 1.0, "text": "こんにちは"}]
	host.report.position = 0.1
	live.tick()
	microsoft._next_at = 0; Listening.WorkGate.next_at = 0; microsoft.tick(true)
	check(microsoft.sent.size() == 1 and microsoft.sent[0].stage == "edge", "Microsoft receives an urgent line on automatic start")
	live.set_option("listening_translation_only", true)
	check(live.text_at(0.1) == "こんにちは", "Pending Microsoft line shows the original")
	var response := [{"translations": [{"text": "你好", "to": "zh-Hans"}]}]
	microsoft._reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(response).to_utf8_buffer(), microsoft.generation, "edge")
	check(live.text_at(0.1) == "你好" and microsoft.sent.size() == 1, "Translation replaces the original without a second request")
	live.set_option("listening_enabled", true)
	live.save(settings)
	player.subtitles.select(0); player._subtitle_auto_pending = false
	live.set_option("listening_auto_start", "missing")
	live.reset_source("file:///missing-ms.mp4"); player._restore_tracks()
	check(live.enabled and not microsoft.llm_only, "Missing subtitles also starts Microsoft")
	host.report.cues = [{"start": 12.0, "end": 13.0, "text": "次"}]
	live.tick()
	microsoft._next_at = 0; Listening.WorkGate.next_at = 0; microsoft.tick(true)
	check(microsoft.sent.back().stage == "session", "Lookahead follows the usual Microsoft request path")
	for stage in ["session", "edge"]:
		microsoft._reply(HTTPRequest.RESULT_SUCCESS, 429, PackedStringArray(["Retry-After: 360"]), PackedByteArray(), microsoft.generation, stage)
	host.report.cues.append({"start": 0.0, "end": 1.0, "text": "今"})
	host.ready.clear(); live._poll_at = 0; live.tick()
	check(microsoft.cooldown_ms() > 350000 and microsoft.sent.size() == 3 and live.text_at(0.1) == "今" and host.ready == [1], "Both Microsoft routes respect Retry-After and release untranslated captions")
	Listening.WorkGate.cooldown.Edge = 0; Listening.WorkGate.cooldown.Bing = 0
	live.set_option("listening_auto_start", "always")
	live.reset_source("file:///original.mp4"); live.target = "ja"; player._restore_tracks()
	check(live.enabled, "A matching language needs no online translator")
	live.target = "zh-Hans"
	var untested := ConfigFile.new()
	var saved_model := {"mode": "llm", "provider": "ollama", "base_url": "http://localhost:11434/v1", "model": "test"}
	for field in saved_model: untested.set_value(Listening.Service.SECTION, field, saved_model[field])
	Listening.Service.load_settings(untested)
	live.reset_source("file:///untested-api.mp4"); player._restore_tracks()
	check(not live.enabled and not Listening.Service.ready(), "An unverified legacy model cannot silently switch automatic captions to Microsoft")
	Listening.Service.accept_test(saved_model, "")
	live.reset_source("file:///microsoft.mp4"); player._restore_tracks()
	check(live.enabled and live.translator.llm_only, "A previously enabled video also protects the API selected for automatic starts")
	live.reset_source("file:///own-api.mp4"); player._restore_tracks()
	check(live.enabled and live.translator.llm_only, "A configured model permits automatic translation")
	var fake := preload("res://tests/test_translation_llm_client.gd").FakeTranslator.new(player, false)
	fake.llm_allowed = true; fake.use = "live"
	live.translator.close(); live.translator = fake
	live.reset_source("file:///next-api.mp4"); player._restore_tracks()
	host.report.cues = [{"start": 0.0, "end": 1.0, "text": "こんにちは"}]
	host.report.position = 0.1
	live.tick()
	fake._next_at = 0; Listening.WorkGate.next_at = 0; fake.tick(true)
	check(fake.sent.size() == 1 and fake.sent[0].stage == "llm", "A due cue reaches only the selected API through the live controller")
	fake._reply(HTTPRequest.RESULT_TIMEOUT, 0, PackedStringArray(), PackedByteArray(), fake.generation, "llm")
	host.report.cues.append({"start": 1.0, "end": 2.0, "text": "次"})
	host.ready.clear(); live._poll_at = 0; live.tick()
	check(fake.sent.size() == 1 and live.text_at(0.1) == "こんにちは" and not fake.jobs.is_empty() and host.ready == [1], "Cooldown releases the original even with more speech waiting")
	check(live.choose_service("microsoft") and live.enabled and not fake.llm_only and fake.jobs.is_empty(), "An explicit Microsoft choice releases the old API queue")
	check(live.choose_service("ollama") and live.enabled and fake.llm_only, "Switching back restores API-only automatic translation")
	Listening.WorkGate.cooldown.LLM = 0
	player.cast_token = 2; live.reset_source("http://test.invalid/cast.mp4"); player._restore_tracks()
	check(not live.enabled and not live.translator.llm_only, "Casting never inherits automatic activation")
	player.cast_token = 0; live.reset_source("file:///test.mp4", false); player._restore_tracks()
	check(not live.enabled, "Diagnostic opens do not automatically start a model")
	Listening.Service.apply({"mode": "microsoft"})
	live.set_option("listening_auto_start", "off")
	live.reset_source("file:///microsoft.mp4"); player._restore_tracks()
	check(live.enabled and not live.translator.llm_only, "The previous explicit per-film On is still remembered")
	live.memory.entries.clear(); live.memory.dirty = true; live.memory.save()
	player.free()

func check_player_switching() -> void:
	var player := Player.new(); root.add_child(player); player.set_process(false)
	var host := Platform.new(); player.platform = host
	player.media.begin(19); player.local_uri = "file:///listening-switch.mp4"
	player._remember_file = false; player.listening.memory.read_only = true
	player.media.playback = {"details": {"audio_tracks": [{"id": 1}], "subtitle_tracks": [{"id": 2, "codec": "subrip", "language": "en"}]}}
	player.media.last_pair = {"session_id": 19}; player._waiting_first = false; player.panel.visible = true
	player._subtitle_poll_ms = Time.get_ticks_msec() + 60000; player._subtitle_received_ms = Time.get_ticks_msec()
	player.subtitles.select(2); player.subtitles.text = "Authored English"
	player.narration.enabled = true; player.narration.hide_subtitles = true; player.narration.apply()
	check(host.narration.back().enabled and player.narration.hides_display(), "Original text subtitle supports narration before switching")
	check(player.listening.set_option("listening_enabled", true), "Production controller enables listening over an embedded track")
	player.listening.report = {"cues": [{"start": 0.0, "end": 10.0, "text": "Live text"}]}
	player.narration.apply(); player._poll_subtitles()
	check(not host.narration.back().enabled and player.narration.enabled and not player.narration.hides_display(), "Listening suspends TTS without erasing narration preferences")
	check(player.caption.visible and player.caption.text == "Live text" and player.subtitles.requested_track == 2, "Live text owns the display and retains the original track")
	player.subtitle_line = 2
	player.listening.set_option("listening_translation_only", true)
	player.listening.target = "zh-Hans"
	player._poll_subtitles()
	check(player.caption.text == "Live text", "The second-line filter preserves the fallback original")
	var key := Listening.Protocol.cache_key("Live text", "ja", "zh-Hans")
	player.listening.translator.cache[key] = {"text": "译文"}
	player._poll_subtitles()
	check(player.caption.text == "译文", "The second-line filter preserves a single translation")
	player.subtitle_line = 0
	player.listening.set_option("listening_enabled", false); player.narration.hide_subtitles = false
	player.narration.apply(); player._poll_subtitles()
	check(host.narration.back().enabled and player.caption.text == "Authored English", "Turning listening off restores original text and narration")
	player.subtitles.text = ""; player.subtitles.bitmap = {"visible": true, "version": 1, "x": 0, "y": 0, "width": 1, "height": 1, "canvas_width": 1, "canvas_height": 1}
	player._poll_subtitles()
	check(player.bitmap_subtitles.texture != null, "Original bitmap subtitle is displayed before switching")
	player.listening.set_option("listening_enabled", true); player._poll_subtitles()
	check(player.bitmap_subtitles.texture == null and not player.material.get_shader_parameter("bitmap_subtitle_enabled"), "Listening removes bitmap overlays even while preparing")
	player.listening.set_option("listening_enabled", false); player._poll_subtitles()
	check(player.bitmap_subtitles.texture != null, "Turning listening off restores original bitmap display")
	player.listening.set_option("listening_enabled", true)
	check(player.set_subtitle_track(0) and not player.listening.enabled, "Manual subtitle Off exits listening")
	player.listening.set_option("listening_enabled", true)
	check(player.set_subtitle_track(2) and not player.listening.enabled, "Manual embedded track selection exits listening")
	player.listening.set_option("listening_enabled", true)
	player.subtitles.select(0); player.subtitle_files.append("movie.en.srt")
	check(player.select_subtitle_file("movie.en.srt") and player.listening.active(), "Import keeps listening running until a replacement is ready")
	player.media.playback.details.subtitle_tracks.append({"id": 7, "codec": "subrip", "external": true})
	player._on_subtitle_files(19, JSON.stringify({"operation": "load", "request": player._subtitle_load_request, "state": "ready", "track_id": 7}))
	check(player.subtitles.requested_track == 7 and not player.listening.enabled and player.listening.available(), "Successful manual import exits listening but retains its entry")
	player.free()
