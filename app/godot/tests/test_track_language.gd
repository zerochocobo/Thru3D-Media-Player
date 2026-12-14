extends SceneTree
## Preferred audio and subtitle languages.
const TrackLanguage := preload("res://scripts/track_language.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
var failures := 0
var checks := 0

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)

func _init() -> void:
	var language := func(track): return Video._subtitle_language(track)
	var tracks := [{"id": 1, "language": "jpn"}, {"id": 2, "language": "eng"}, {"id": 3, "language": "chi"}, {"id": 4, "language": "zh-Hant"}, {"id": 5, "title": "简体中文"}]
	check(TrackLanguage.order("zh", "en") == ["zh", "en"] and TrackLanguage.order("", "en") == ["en"] and TrackLanguage.order("zh", "zh") == ["zh"]
		and TrackLanguage.order("xx", "").is_empty(), "The order drops blanks, repeats and unknown values")
	check(TrackLanguage.pick(tracks, ["zh", "en"], language) == 3, "Chinese first takes the first Chinese track")
	check(TrackLanguage.pick(tracks, ["zh", "en"], language, "zh_Hant") == 4 and TrackLanguage.pick(tracks, ["zh"], language, "zh_Hans") == 5,
		"The interface script chooses between Chinese tracks")
	check(TrackLanguage.pick(tracks.slice(0, 2), ["zh", "en"], language) == 2, "Without Chinese the second language is used")
	check(TrackLanguage.pick(tracks.slice(0, 1), ["zh", "en"], language) == 0 and TrackLanguage.pick(tracks, [], language) == 0
		and TrackLanguage.pick([], ["zh"], language) == 0, "No preferred track leaves the video's own choice")
	check(TrackLanguage.pick([{"id": 7, "language": "en-US"}, {"id": 8, "language": "und"}], ["en"], language) == 7, "Regional tags match their language")
	var audio := TrackLanguage.choices(TrackLanguage.AUDIO)
	var captions := TrackLanguage.choices(TrackLanguage.SUBTITLE)
	check(audio.size() == TrackLanguage.LANGUAGES.size() + 3 and captions.size() == TrackLanguage.LANGUAGES.size() + 1,
		"Only audio offers original, video default and system")
	for item in captions.slice(1):
		check(not str(item.label).is_empty() and language.call({"language": item.value}) == item.value, "Track codes round-trip: " + str(item.value))
	var expected := {"fra": "fr", "fre": "fr", "deu": "de", "ger": "de", "kor": "ko", "spa": "es", "por-BR": "pt", "yue-HK": "yue", "zh-yue": "yue", "zh-HK": "zh_Hant", "vie": "vi", "nld": "nl", "hi-IN": "hi", "tha": "th"}
	for tag in expected:
		check(language.call({"language": tag}) == expected[tag], "Regional and three-letter tag: " + tag)
	check(language.call({"filename":"show.ko-KR.srt"}) == "ko" and language.call({"server_language":"spa", "filename":"show.fr.srt"}) == "es", "Sidecar suffix and declared server language")
	check(language.call({"language":"chi", "title":"粤语"}) == "yue" and language.call({"language":"chi", "title":"中文（简体）"}) == "zh_Hans", "Generic Chinese metadata accepts a more specific label")
	check(language.call({"title":"French"}) == "fr" and language.call({"title":"German"}) == "de", "Language names work when tags are missing")
	var cfg := ConfigFile.new()
	var prefs := TrackLanguage.preferences(cfg)
	var initial := TrackLanguage.resolve(prefs, "auto", "ko_KR")
	check(initial.audio.is_empty() and initial.subtitle == ["ko"], "System Korean is independent of the English UI fallback")
	check(TrackLanguage.resolve(prefs, "zh_Hant", "ja_JP").script == "zh_Hant", "Explicit UI script overrides the headset locale for subtitles")
	cfg.set_value("video", "track_language", "zh"); cfg.set_value("video", "track_language_second", "en")
	prefs = TrackLanguage.preferences(cfg)
	check(prefs.audio_language == "zh" and prefs.subtitle_language == "zh" and prefs.audio_language_second == "en" and prefs.subtitle_language_second == "en", "Both channels inherit old selections")
	TrackLanguage.store(cfg, TrackLanguage.AUDIO, "original")
	prefs = TrackLanguage.preferences(cfg)
	check(prefs.audio_language == "original" and prefs.audio_language_second.is_empty() and prefs.subtitle_language_second == "en", "Editing audio cannot erase old subtitle settings")
	TrackLanguage.store(cfg, TrackLanguage.SUBTITLE, "en")
	check(TrackLanguage.preferences(cfg).subtitle_language_second.is_empty(), "Changing first to second clears the duplicate")
	TrackLanguage.store(cfg, TrackLanguage.AUDIO, "system")
	TrackLanguage.store(cfg, TrackLanguage.AUDIO_SECOND, "es")
	TrackLanguage.store(cfg, TrackLanguage.SUBTITLE, "auto")
	TrackLanguage.store(cfg, TrackLanguage.SUBTITLE_SECOND, "ja")
	var separate := TrackLanguage.resolve(TrackLanguage.preferences(cfg), "zh", "fr_CA")
	check(separate.audio == ["fr", "es"] and separate.subtitle == ["zh", "ja"], "Audio follows OS while automatic captions use explicit UI")
	check(TrackLanguage.resolve(TrackLanguage.preferences(cfg), "auto", "es_MX").audio == ["es"], "Resolved duplicates are removed")
	cfg.set_value("video", "audio_language", 7); cfg.set_value("video", "subtitle_language", "original")
	prefs = TrackLanguage.preferences(cfg)
	check(prefs.audio_language == "" and prefs.subtitle_language == "auto", "Invalid preferences fall back to channel defaults")
	var voices := [{"id": 1, "language":"en", "original":true, "commentary":true}, {"id": 2, "language":"en", "original":true, "visual_impaired":true}, {"id": 3, "title":"Original", "language":"zh"}]
	check(TrackLanguage.pick_audio(voices, ["original"], language) == 0, "No guessing by track number, title or commentary flag")
	voices.append({"id":4, "language":"ja", "original":true})
	check(TrackLanguage.pick_audio(voices, ["original"], language) == 4, "The explicitly marked main original is preferred")
	print("Track language: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
