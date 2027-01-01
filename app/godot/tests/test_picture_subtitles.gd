extends SceneTree
## SUP and IDX beside a film: picked by themselves, by hand and from memory, over flat video only.
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Tracks := preload("res://scripts/file_track_memory.gd")
const Modes := preload("res://scripts/file_mode_memory.gd")
const Timing := preload("res://scripts/file_subtitle_timing.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const I18n := preload("res://scripts/i18n.gd")
const URI := "file:///picture-subtitles-test/film.mkv"
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var serial := 300
	var loads: Array = []
	var tracks: Array = []
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth: bool = false, _top: bool = false, _exact: bool = false) -> int:
		serial += 1; return serial
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_mpv_subtitle(id: int, track: int) -> bool: tracks.append([id, track]); return true
	func set_mpv_subtitle_delay(_id: int, _seconds: float) -> bool: return true
	func set_mpv_secondary_subtitle(_id: int, _track: int, _delay: float) -> bool: return true
	func list_mpv_subtitle_files(_id: int, _request: int) -> bool: return true
	func load_mpv_subtitle_file(id: int, request: int, filename: String) -> bool: loads.append([id, request, filename]); return true
	func load_mpv_subtitle_uri(id: int, request: int, uri: String) -> bool: loads.append([id, request, uri]); return true

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok: failures.append(description)

func track(id: int, filename: String, language := "", codec := "") -> Dictionary:
	return {"id": id, "title": filename, "source_file": filename, "external": true, "language": language,
		"codec": codec if not codec.is_empty() else "dvd_subtitle" if filename.ends_with(".idx") else "hdmv_pgs_subtitle"}

var host := Host.new()
var video: Node

func open(names: Array, tracks: Array = [], flat := true, uri := URI) -> void:
	video.open_local(uri, "Film", 0, true, false, "film.mkv")
	video.geometry = Geometry.Geometry.FLAT if flat else Geometry.Geometry.HALF_EQUIRECT
	show_tracks(tracks, names)
	video._restore_tracks()

func show_tracks(tracks: Array, names: Array = []) -> void:
	video.media.playback = {"details": {"pgs_supported": true, "subtitle_tracks": tracks}}
	if not names.is_empty(): video.media.playback.details.picture_subtitles = names

func loaded(id: int, state := "ready") -> void:
	video._on_subtitle_files(video.media.session_id, JSON.stringify({"operation": "load", "request": host.loads.back()[1], "state": state, "track_id": id}))

func _initialize() -> void: call_deferred("run")

func run() -> void:
	Privacy.configure(Privacy.ALL); Privacy.configure_file_settings(Privacy.ALL)
	var directory := "user://picture-subtitles-%d" % Time.get_ticks_usec()
	video = Video.new(); root.add_child(video); video.set_process(false)
	video.mode_memory = Modes.new(directory + "/modes"); video.track_memory = Tracks.new(directory + "/tracks"); video.subtitle_timing = Timing.new(directory + "/timing")
	video.platform = host; video.subtitle_auto_load = true
	I18n.use("zh")

	open(["film.sup", "film.en.sup"])
	check(host.loads.size() == 1 and host.loads[0][2] == "film.sup", "The SUP of the film's own name is asked for by itself")
	video._restore_tracks(); video._restore_tracks()
	check(host.loads.size() == 1, "It is asked for once")
	show_tracks([track(1, "film.sup")], ["film.sup", "film.en.sup"]); loaded(1)
	check(video.subtitles.requested_track == 1 and video.subtitle_file_loading.is_empty(), "And shown when it has arrived")
	check(video.track_memory.lookup(URI).is_empty(), "An automatic choice is not written down as the user's")

	open(["film.en.sup", "film.zh.sup"])
	check(host.loads.back()[2] == "film.zh.sup", "Without one of that name the interface language decides")
	loaded(0, "error")
	var count := host.loads.size()
	video._restore_tracks(); video._restore_tracks()
	check(host.loads.size() == count and not video.subtitle_file_error.is_empty(), "A file that fails is not read again and again")
	open(["film.en.sup", "film.fr.sup"])
	check(host.loads.size() == count, "Several in other languages wait for the user")
	open(["film.en.sup"])
	check(host.loads.size() == count + 1, "A single one needs no guess")
	var preferences: Dictionary = video.track_preferences.duplicate()
	video.track_preferences = {video.TrackLanguage.SUBTITLE: "en"}
	open(["film.sup", "film.en.sup"]); check(host.loads.back()[2] == "film.en.sup", "The language the user prefers comes before the name")
	count = host.loads.size()
	video.track_preferences = preferences
	open(["film.sup"], [], false); check(host.loads.size() == count, "Nothing is read for a VR video")
	video.geometry = Geometry.Geometry.FLAT; video._restore_tracks()
	check(host.loads.size() == count + 1, "It is once the video is set to flat")
	count = host.loads.size()
	video.subtitle_auto_load = false
	open(["film.sup"]); check(host.loads.size() == count, "Automatic subtitles off means off")
	video.subtitle_auto_load = true
	open([], []); check(host.loads.size() == count, "Films without picture subtitles ask for nothing")

	# By hand.
	video.subtitle_auto_load = false
	open([], [], false)
	check(not video.select_subtitle_file("film.sup") and video.subtitle_file_error == "For flat video only" and video.subtitle_file_loading.is_empty(), "A VR video says why")
	check(not video.select_subtitle_uri("file:///storage/other.idx") and host.loads.size() == count, "Also for one from another folder, and nothing is read")
	check(video.select_subtitle_file("film.srt"), "Text is not affected"); loaded(0, "error"); count = host.loads.size()
	open([])
	check(not video.select_subtitle_file("film.sup", false, true) and video.subtitle_file_error == "Text subtitles required", "The second line of subtitles takes text")
	check(video.select_subtitle_file("film.sup"), "Pick it by hand")
	video.geometry = Geometry.Geometry.HALF_EQUIRECT; show_tracks([track(4, "film.sup")]); loaded(4)
	check(video.subtitles.requested_track == 0 and video.subtitle_file_loading.is_empty() and video.subtitle_file_error == "For flat video only", "A video changed to VR meanwhile does not stay loading")

	# One IDX, several languages.
	open([]); video.select_subtitle_file("film.idx")
	var languages := [track(5, "film.idx", "en"), track(6, "film.idx", "fr"), track(7, "film.idx", "zh")]
	show_tracks(languages); loaded(5)
	check(video.subtitles.requested_track == 7, "The interface language inside one IDX is taken")
	check(video.set_subtitle_track(6) and video.track_memory.lookup(URI).subtitle.language == "fr", "The user takes another")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var labels := languages.map(func(row): return menu._subtitle_label(row))
	check(labels[0] != labels[1] and labels[1] != labels[2] and labels.all(func(text): return text.ends_with("VobSub")), "The list tells its languages apart: %s" % [labels])
	count = host.loads.size()
	open([])
	check(host.loads.size() == count + 1 and host.loads.back()[2] == "film.idx", "The remembered file is read again")
	languages = [track(8, "film.idx", "en"), track(9, "film.idx", "fr"), track(10, "film.idx", "zh")]
	show_tracks(languages); loaded(8)
	check(video.subtitles.requested_track == 9, "With the remembered language")
	count = host.loads.size()
	open([], [], false); check(host.loads.size() == count and video.subtitle_file_error.is_empty(), "A remembered picture file is not read for VR, without a complaint")
	video.geometry = Geometry.Geometry.FLAT; video._restore_tracks()
	check(host.loads.size() == count + 1, "And comes back with flat video")

	# A media server names its SUP files. Its text subtitles come with the film and are never asked for.
	const SERVER := "medialib://server/scene/film"
	video.subtitle_auto_load = true
	open(["film.en.sup", "film.zh.sup"], [], true, SERVER)
	check(host.loads.back()[2] == "film.zh.sup" and host.loads.size() == count + 2, "A SUP on a media server comes on by itself")
	show_tracks([track(11, "film.zh.sup")]); loaded(11)
	check(video.subtitles.requested_track == 11, "And is shown")
	video.request_subtitle_files()
	video._on_subtitle_files(video.media.session_id, JSON.stringify({"operation": "list", "request": video._subtitle_list_request, "state": "ready", "files": ["film.en.sup", "film.zh.sup"]}))
	menu._state.merge({"subtitle_files_available": video.subtitle_files_available(), "subtitle_files_state": video.subtitle_files_state,
		"subtitle_files": video.subtitle_files, "subtitle_options": [track(11, "film.zh.sup")]}, true)
	check(menu._has_other_subtitles() and menu._other_subtitle_files() == ["film.en.sup"], "The list offers the other one: %s" % [menu._other_subtitle_files()])
	check(video.select_subtitle_file("film.en.sup"), "The user takes it")
	show_tracks([track(11, "film.zh.sup"), track(12, "film.en.sup")]); loaded(12)
	check(video.track_memory.lookup(SERVER).subtitle.file == "film.en.sup", "It is remembered by its name")
	count = host.loads.size()
	open(["film.en.sup", "film.zh.sup"], [], true, SERVER)
	check(host.loads.size() == count + 1 and host.loads.back()[2] == "film.en.sup", "And read again next time")
	loaded(0, "error"); count = host.loads.size()
	check(not video.select_subtitle_file("subtitle-0.srt", true) and host.loads.size() == count and video.subtitle_file_loading.is_empty(), "A text file is not asked for")
	open([], [{"id": 1, "title": "English", "source_file": "subtitle-0.srt", "external": true, "codec": "subrip", "language": "eng"}], true, SERVER)
	check(host.loads.size() == count or host.loads.back()[2] == "film.en.sup", "Text comes with the film")
	for filename in ["film.ttml", "FILM.SBV"]: check(Tracks.SubtitleSources.supported(filename) and not Tracks.SubtitleSources.picture(filename), filename)
	check(not Tracks.SubtitleSources.supported("film.dfxp"), "Nothing else was added")

	for message in failures: push_error(message)
	print("Picture subtitles: %d checks, %d failures" % [checks, failures.size()])
	video.queue_free(); menu.queue_free()
	await process_frame
	quit(1 if failures else 0)
