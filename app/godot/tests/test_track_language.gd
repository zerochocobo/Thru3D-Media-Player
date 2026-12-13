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
		and TrackLanguage.order("xx", null).is_empty(), "The order drops blanks, repeats and unknown values")
	check(TrackLanguage.pick(tracks, ["zh", "en"], language) == 3, "Chinese first takes the first Chinese track")
	check(TrackLanguage.pick(tracks, ["zh", "en"], language, "zh_Hant") == 4 and TrackLanguage.pick(tracks, ["zh"], language, "zh_Hans") == 5,
		"The interface script chooses between Chinese tracks")
	check(TrackLanguage.pick(tracks.slice(0, 2), ["zh", "en"], language) == 2, "Without Chinese the second language is used")
	check(TrackLanguage.pick(tracks.slice(0, 1), ["zh", "en"], language) == 0 and TrackLanguage.pick(tracks, [], language) == 0
		and TrackLanguage.pick([], ["zh"], language) == 0, "No preferred track leaves the video's own choice")
	check(TrackLanguage.pick([{"id": 7, "language": "en-US"}, {"id": 8, "language": "und"}], ["en"], language) == 7, "Regional tags match their language")
	check(TrackLanguage.choices("Video default").map(func(option): return option.value) == ["", "zh", "en", "ja"], "The setting offers the three languages and the default")
	print("Track language: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
