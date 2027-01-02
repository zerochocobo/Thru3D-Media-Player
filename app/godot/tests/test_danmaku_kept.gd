extends SceneTree
## Comments stay with a film through everything that opens it again by itself (picture quality, 2D to 3D), films another
## app or a web page hands over can be searched for, and what was searched is offered again.
const Video := preload("res://scripts/mpv_video_display.gd")
const Service := preload("res://tests/test_danmaku_api.gd").Service
const Names := preload("res://scripts/danmaku_names.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const PORT := 18943
const CHINESE := "庆余年 第二季(2024)【电视剧】from tencent"

class Host extends "res://tests/test_external_playback.gd".Host:
	var segments := []
	var online := []
	func mpv_danmaku_segment(session: int, segment: int) -> String:
		segments.append([session, segment])
		return JSON.stringify({"items": [[1000, "旁", 0xffffff]]})
	func bilibili_danmaku_fetch(_cid: String, segment: int) -> int:
		online.append(segment)
		return online.size()
	func bilibili_danmaku_poll(_id: int) -> String: return JSON.stringify({"items": [[1000, "站", 0xffffff]]})
	func bilibili_danmaku_cancel(_id: int) -> void: online.append(0)

var service := Service.new()
var errors := 0
var checks := 0
var host := Host.new()
var video: Node3D
var danmaku: Node
var api: Node

func check(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	push_error(message)
	errors += 1

func _initialize() -> void: run.call_deferred()

func settle() -> void:
	var until := Time.get_ticks_msec() + 6000
	await process_frame
	while Time.get_ticks_msec() < until and api.busy():
		service.serve()
		await process_frame

func open(uri: String, title: String, metadata := {}) -> void:
	service.asked.clear(); host.segments.clear(); host.online.clear()
	check(video.open_local(uri, title, 0, true, false, "", metadata), "Opens: " + uri.get_slice("://", 0))

## The film plays for [seconds], long enough for anything that starts by itself.
func play(seconds := 3.0) -> void:
	video.media.state = "playing"
	video.media.frame_counter = 1
	video._waiting_first = false
	video.control.observe(5000, 2700000)
	for step in ceili(seconds / 0.5): danmaku.tick(video, 0.5)
	await settle()

func again(trigger := "picture_quality") -> void:
	service.asked.clear(); host.segments.clear(); host.online.clear()
	video._reopen_at(5000, false, trigger, false)
	await play()

func pick(name: String, episode: int) -> void:
	api.search(name)
	await settle()
	var listed: Dictionary = api.shows[0]
	api.choose(api.row(listed, listed.episodes[episode - 1]))
	await settle()

func run() -> void:
	check(service.start(PORT), "The test service listens")
	service.animes = [{"animeTitle": CHINESE, "titles": range(1, 37).map(func(index): return "【qq】 第%d集" % index)},
		{"animeTitle": "长安十二时辰(2019)【电视剧】from youku", "titles": range(1, 49).map(func(index): return "【youku】 第%d集" % index)}]
	video = Video.new()
	root.add_child(video)
	video.set_process(false)
	video.platform = host
	danmaku = video.danmaku
	api = danmaku.api
	api.store = "user://test_danmaku_kept.cfg"
	api._preferences.clear()
	api.address = "http://127.0.0.1:%d/tok" % PORT
	api.automatic = true
	danmaku.enabled = true
	titles()
	await reopened()
	await handed_over()
	await web()
	api.cancel()
	video.free()
	print("Danmaku kept: %d checks, %d failures" % [checks, errors])
	quit(int(errors != 0))

func reopened() -> void:
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": service.first + 2, "animeTitle": CHINESE, "episodeTitle": "【qq】 第3集"}]}
	open("smb://nas/tv/庆余年.S02E03.mkv", "庆余年.S02E03.mkv")
	await play()
	check(api.phase() == "loaded" and api.source.episode == 3, "Matched while it plays: " + api.phase())
	api.set_offset(4)
	await again()
	check(service.asked.is_empty() and api.phase() == "loaded" and danmaku._segments.has(1) and api.offset == 4,
		"Another picture mode asks the service nothing: %s" % [service.asked.map(func(row): return row[0])])
	# What was searched is still listed, and a request on its way still arrives.
	api.search("长安十二时辰")
	await again("mode_transition")
	check(api.shows.size() == 1 and service.asked.size() == 1 and api.source.episode == 3, "A search goes on while the film opens again")
	# A film the service does not know is not asked about again either.
	service.matched = {}
	open("smb://nas/tv/Nobody.S01E01.mkv", "Nobody.S01E01.mkv")
	await play()
	check(api.phase() == "missed" and not service.asked.is_empty(), "Nothing found")
	await again()
	check(service.asked.is_empty() and api.phase() == "missed", "And not looked for again")
	# The comment file beside the film belongs to the session, which names it anew.
	open("smb://nas/tv/Beside.S01E01.mkv", "Beside.S01E01.mkv")
	danmaku.open_sidecar(host)
	await play()
	check(danmaku.snapshot().local and service.asked.is_empty() and not host.segments.is_empty(), "A comment file beside the film")
	host.next_id = 8
	service.asked.clear(); host.segments.clear()
	video._reopen_at(5000, false, "picture_quality", false)
	await play(1.0)
	check(service.asked.is_empty() and host.segments.is_empty(), "No guess before the new session has named it")
	danmaku.open_sidecar(host)
	await play()
	check(danmaku.snapshot().local and service.asked.is_empty() and host.segments.all(func(row): return row[0] == 8), "Then read on from it: %s" % [host.segments])
	# Bilibili's own comments.
	open("https://www.bilibili.com/video/a", "A", {"web_handoff": true, "start_ms": 0, "bilibili_cid": "42"})
	await play()
	check(host.online == [1] and not danmaku.eligible, "Bilibili's own comments: %s" % [host.online])
	await again()
	check(danmaku.cid == "42" and host.online.is_empty() and danmaku._segments.has(1), "Are not fetched twice: %s" % [host.online])
	# Another film, another title of a disc and a film that does not come back leave nothing behind.
	open("smb://nas/tv/Other.S01E01.mkv", "Other.S01E01.mkv")
	check(danmaku.cid.is_empty() and danmaku._segments.is_empty() and api.source.is_empty() and api.offset == 0, "Another film starts anew")
	await pick("庆余年", 5)
	video._open_disc_title(3, 0)
	check(api.source.is_empty() and danmaku.eligible, "Another title of a disc is another episode")
	await pick("庆余年", 5)
	video.platform = null
	video._reopen_at(5000, false, "picture_quality", false)
	check(api.source.is_empty() and not danmaku.eligible, "A film that cannot open again is gone")
	video.platform = host

func external(number: int, title: String) -> void:
	open("externalvideo://%d/video" % number, title, {"external_temporary": true, "external_scheme": "http"})

func handed_over() -> void:
	service.matched = {}
	api.forget(false); api.forget_searches(false)
	external(1, "Video")
	await play()
	check(service.asked.is_empty() and api.title() == "" and api.searches.is_empty(), "A film without a name is not asked about: %s" % [service.asked])
	await pick("庆余年", 5)
	check(api.phase() == "loaded" and api.source.episode == 5, "Picked by hand")
	await again("mode_transition")
	check(service.asked.is_empty() and api.source.get("episode", 0) == 5, "It stays picked when 2D to 3D opens the film again")
	external(2, "index.m3u8")
	await play()
	check(api.title() == "庆余年", "The next film without a name starts from the last search: %s" % api.title())
	api.search("长安十二时辰", true)
	await settle()
	api.search("没有这部剧", true)
	await settle()
	check(api.searches.map(func(row): return row.text) == ["长安十二时辰", "庆余年"], "Searches that found something are kept, the latest first: %s" % [api.searches])
	api.search("庆余年", true)
	await settle()
	check(api.searches.map(func(row): return row.text) == ["庆余年", "长安十二时辰"], "Once each")
	# An app that says what it plays: the show picked once goes for its other episodes.
	external(3, "庆余年 第二季 第06集")
	check(api.title() == "庆余年" and api.film.season == 2 and api.film.episode == 6, "The app's title is read: %s" % [api.film])
	await pick("庆余年", 6)
	external(4, "庆余年 第二季 第07集")
	await play()
	check(api.source.get("episode", 0) == 7 and not api._preferences.has_section("files"), "The next episode follows, and no address that is good for once is kept")
	# Written down with the rest, and cleared with the history of what was played.
	var written := ConfigFile.new()
	written.load(api.store)
	check(written.get_value("searches", "list", []).size() == 2, "Kept for the next start")
	api.drop_search(0)
	check(api.searches.map(func(row): return row.text) == ["长安十二时辰"], "One can be forgotten")
	open("file:///Movies/Local.S01E01.mkv", "Local.S01E01.mkv")
	api._note_search("本机")
	api.forget(false)
	check(api.searches.size() == 2, "Clearing what is kept per film leaves them")
	api.forget_searches(true)
	check(api.searches.map(func(row): return row.text) == ["本机"], "Clearing what was played from the network")
	api.forget_searches(false)
	written = ConfigFile.new(); written.load(api.store)
	check(api.searches.is_empty() and not written.has_section("searches"), "And all of it")
	Privacy.configure(Privacy.NONE)
	external(5, "Video")
	await pick("庆余年", 5)
	check(api.searches.is_empty(), "Nothing is kept where no history is")
	Privacy.configure(Privacy.ALL)
	for index in 20: api._note_search("剧 %d" % index)
	check(api.searches.size() == api.SEARCHES and api.searches[0].text == "剧 19", "A short list")
	api.forget_searches(false)

func web() -> void:
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": service.first + 6, "animeTitle": CHINESE, "episodeTitle": "【qq】 第7集"}]}
	open("https://example.org/play/7", "庆余年第二季第07集在线观看 - 某某影院", {"web_handoff": true, "start_ms": 0})
	check(danmaku.eligible and danmaku.snapshot().available and danmaku.snapshot().api, "A film of a web page can have comments")
	check(api.title() == "庆余年", "Searched by the show in the page's title: %s" % api.title())
	await play()
	check(api.source.get("episode", 0) == 7, "An episode named by the page is matched like a file")
	await again("web_quality_fallback")
	check(service.asked.is_empty() and api.source.get("episode", 0) == 7, "And stays when the page's film opens again")
	# A page that names no episode is only looked up when asked.
	open("https://example.org/a", "某某论坛 今日热门", {"web_handoff": true, "start_ms": 0})
	await play()
	check(service.asked.is_empty() and api.phase() == "idle", "Any other page is not sent by itself")
	await pick("庆余年", 2)
	check(api.source.get("episode", 0) == 2 and not api._preferences.has_section("files"), "But can be searched for")
	# An address pasted into the browser.
	open("webvideo://capture/1", "video.mp4", {"web_handoff": true, "start_ms": 0})
	await play()
	check(service.asked.is_empty() and api.title() == "庆余年" and danmaku.eligible, "A bare address starts from the last search")
	# A private window.
	api.forget(false); api.forget_searches(false)
	open("https://example.org/p", "庆余年第二季第08集", {"web_handoff": true, "start_ms": 0, "private_window": true})
	await play()
	check(api.discreet and service.asked.is_empty() and api.title() == "庆余年", "A private window sends nothing by itself")
	await pick("庆余年", 8)
	check(api.source.get("episode", 0) == 8 and api.searches.is_empty() and not api._preferences.has_section("shows"), "And leaves nothing behind")

func titles() -> void:
	for row in [["庆余年第二季第05集_电视剧_高清1080P在线观看平台_腾讯视频", "庆余年", 2, 5], ["庆余年 第二季 第5集 - 在线播放 - 某某影院", "庆余年", 2, 5],
			["《庆余年第二季》第05集在线观看 - XX影视", "庆余年", 2, 5], ["正在播放庆余年第二季第05集 - 电视剧", "庆余年", 2, 5], ["庆余年-第二季-第5集-优酷", "庆余年", 2, 5],
			["某某影院 - 庆余年 第5集", "庆余年", -1, 5], ["葬送的芙莉莲 - 第03集 - 在线观看", "葬送的芙莉莲", -1, 3], ["葬送的芙莉莲/第3集", "葬送的芙莉莲", -1, 3],
			["Watch Breaking Bad S01E02 Online Free | Site", "Breaking Bad", 1, 2], ["凡人修仙传 第120集 在线观看_哔哩哔哩", "凡人修仙传", -1, 120],
			["流浪地球2-电影-完整版视频在线观看-爱奇艺", "流浪地球2", -1, 0], ["Spider-Man - Episode", "Spider-Man", -1, 0], ["第5集 庆余年 - 某某影院", "庆余年", -1, 5],
			["[Group] Title - 12", "Title", -1, 12], ["庆余年.S02E03.mkv", "庆余年", 2, 3], ["你是谁？第3集", "你是谁", -1, 3],
			["Video", "", -1, 0], ["index.m3u8", "", -1, 0], ["master", "", -1, 0], ["https://a.b/c?d=e", "", -1, 0], ["在线播放", "", -1, 0], ["", "", -1, 0]]:
		var film: Dictionary = Names.identity({"name": row[0], "titled": true})
		var name := str(film.names[0]) if not film.names.is_empty() else ""
		check(name == row[1] and film.season == row[2] and film.episode == row[3], "%s is read as %s, %d, %d" % [row[0], name, film.season, film.episode])
	check(Names.identity({"name": "index.mkv"}).names == ["index"] and Names.identity({"name": "Video"}).names == [], "Files are read as before")
