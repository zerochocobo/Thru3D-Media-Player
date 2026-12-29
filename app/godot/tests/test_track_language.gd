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
	check(audio.size() == TrackLanguage.LANGUAGES.size() + 4 and audio[0].value == "auto" and captions.size() == TrackLanguage.LANGUAGES.size() + 1,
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
	check(prefs.audio_language == "auto" and initial.automatic and initial.reading == "ko" and TrackLanguage.resolve(prefs, "zh_Hant", "en_US").reading == "zh",
		"Audio nobody chose is automatic and knows the app's language")
	var kept := ConfigFile.new()
	kept.set_value("video", "track_language", "")
	check(TrackLanguage.preferences(kept).audio_language == "" and not TrackLanguage.resolve(TrackLanguage.preferences(kept), "zh", "zh_CN").automatic,
		"Video default chosen in an older version stays")
	kept = ConfigFile.new()
	TrackLanguage.store(kept, TrackLanguage.AUDIO, "")
	check(TrackLanguage.preferences(kept).audio_language == "", "Video default chosen here stays")
	TrackLanguage.store(kept, TrackLanguage.AUDIO, "fr"); TrackLanguage.store(kept, TrackLanguage.AUDIO_SECOND, "en")
	TrackLanguage.store(kept, TrackLanguage.AUDIO, "auto")
	check(TrackLanguage.preferences(kept).audio_language == "auto" and TrackLanguage.preferences(kept).audio_language_second == "", "Automatic audio has no second language")
	kept = ConfigFile.new()
	TrackLanguage.store(kept, TrackLanguage.SUBTITLE, "zh")
	check(TrackLanguage.preferences(kept).audio_language == "auto", "Choosing a subtitle language leaves audio automatic")
	# What a disc starts with, by the order of its tracks and the app's language.
	for case in [["rus,eng,fra", "zh", "en,ru"], ["rus,eng,zho", "zh", "en,zh,ru"], ["rus,zho", "zh", "zh,ru"], ["rus,fra", "zh", "ru"],
			["eng,zho", "zh", "en,zh"], ["jpn,eng", "zh", "ja,en"], ["kor,eng,zho", "zh", "ko,en,zh"], ["zho,eng", "zh", "zh,en"],
			["yue,zho,eng", "zh", "yue,en,zh"], ["rus,eng", "ru", "ru,en"], ["fra,eng", "de", "en,fr"], ["fra,deu", "de", "de,fr"],
			["und,und", "zh", ""], ["und,eng", "zh", "en"], ["", "zh", ""]]:
		var spoken: Array = []
		for tag in str(case[0]).split(",", false): spoken.append({"id": spoken.size() + 1, "language": tag})
		check(",".join(PackedStringArray(TrackLanguage.disc_order(spoken, case[1], language))) == case[2], "Disc order: %s in %s" % [case[0], case[1]])
	check(TrackLanguage.disc_order([{"id": 1, "language": "eng", "commentary": true}, {"id": 2, "language": "rus"}, {"id": 3, "language": "eng"}], "zh", language) == ["en", "ru"],
		"A commentary is not a disc's first track")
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
	check(prefs.audio_language == "auto" and prefs.subtitle_language == "auto", "Invalid preferences fall back to channel defaults")
	var voices := [{"id": 1, "language":"en", "original":true, "commentary":true}, {"id": 2, "language":"en", "original":true, "visual_impaired":true}, {"id": 3, "title":"Original", "language":"zh"}]
	check(TrackLanguage.pick_audio(voices, ["original"], language) == 0, "No guessing by track number, title or commentary flag")
	voices.append({"id":4, "language":"ja", "original":true})
	check(TrackLanguage.pick_audio(voices, ["original"], language) == 4, "The explicitly marked main original is preferred")
	print("Track language: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
