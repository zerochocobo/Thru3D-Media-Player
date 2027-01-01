extends SceneTree
## The danmaku API client against a small service of its own on this computer.
const Api := preload("res://scripts/danmaku_api.gd")
const Names := preload("res://scripts/danmaku_names.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const PORT := 18937

## Answers as LogVar's danmu_api does: match, episode search and comments, with numbers given out anew at every start.
class Service:
	var server := TCPServer.new()
	var clients := []
	var asked := []
	var first := 10001
	var replies := {} # path word -> [code, headers] in place of an answer, once each
	var animes := []
	var matched := {}
	var seconds := 0
	var hollow := 0 # comment lists to send empty first
	func start(port: int) -> bool: return server.listen(port, "127.0.0.1") == OK
	func serve() -> void:
		while server.is_connection_available(): clients.append([server.take_connection(), PackedByteArray()])
		for client in clients.duplicate():
			var peer: StreamPeerTCP = client[0]
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				clients.erase(client)
				continue
			if peer.get_available_bytes() > 0: client[1].append_array(peer.get_data(peer.get_available_bytes())[1])
			var text: String = client[1].get_string_from_utf8()
			if not "\r\n\r\n" in text: continue
			var length := 0
			for line in text.get_slice("\r\n\r\n", 0).split("\r\n"):
				if line.to_lower().begins_with("content-length:"): length = int(line.get_slice(":", 1))
			if client[1].size() < text.get_slice("\r\n\r\n", 0).to_utf8_buffer().size() + 4 + length: continue
			_answer(peer, text)
			clients.erase(client)
	func _answer(peer: StreamPeerTCP, text: String) -> void:
		var path := text.get_slice(" ", 1)
		var word := "comment" if "/comment/" in path else "match" if path.ends_with("/match") else "search"
		asked.append([word, path.uri_decode(), text.get_slice("\r\n\r\n", 1)])
		var code := 200
		var body := {}
		var headers := ""
		if replies.has(word) and not replies[word].is_empty():
			var reply: Array = replies[word].pop_front()
			code = reply[0]
			headers = reply[1]
		elif word == "search":
			var wanted := path.get_slice("anime=", 1).uri_decode()
			if wanted.is_empty():
				code = 400
				body = {"errorCode": 400, "success": false, "errorMessage": "Missing anime parameter"}
			else: body = {"success": true, "animes": animes.filter(func(show): return wanted in show.animeTitle).map(_numbered)}
		elif word == "match": body = matched if not matched.is_empty() else {"success": true, "isMatched": false, "matches": []}
		else:
			var id := int(path.get_slice("/comment/", 1).get_slice("?", 0))
			if id < first or id >= first + 1000: code = 404
			if hollow > 0 and code == 200:
				hollow -= 1
				body = {"videoDuration": seconds, "count": 0, "comments": []}
			else: body = {"videoDuration": seconds, "count": 1, "comments": [{"p": "2.5,1,255,[qq]", "m": str(id - first)}]} if code == 200 else {"count": 0, "comments": []}
		var data := JSON.stringify(body).to_utf8_buffer()
		peer.put_data(("HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\n%sConnection: close\r\n\r\n" % [code, data.size(), headers]).to_utf8_buffer() + data)
	func _numbered(show: Dictionary) -> Dictionary:
		var at := animes.find(show) * 100
		var episodes := []
		for index in show.titles.size(): episodes.append({"episodeId": first + at + index, "episodeTitle": show.titles[index]})
		return {"animeTitle": show.animeTitle, "episodes": episodes}

## Takes the question and says nothing for [hold] ms, as a service does while it asks every site. On a
## thread of its own: a player that waits for it must not stop it from answering in the end.
class Silent:
	var thread := Thread.new()
	var asked := 0
	func start(port: int, hold: int) -> void: thread.start(_run.bind(port, hold))
	func _run(port: int, hold: int) -> void:
		var server := TCPServer.new()
		server.listen(port, "127.0.0.1")
		var peers := []
		var until := Time.get_ticks_msec() + hold
		while Time.get_ticks_msec() < until:
			if server.is_connection_available(): peers.append(server.take_connection())
			for peer: StreamPeerTCP in peers:
				peer.poll()
				if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED and peer.get_available_bytes() > 0:
					peer.get_data(peer.get_available_bytes())
					asked += 1
			OS.delay_msec(2)

var errors := 0
var api: Node
var service := Service.new()
var last := {}

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func _initialize() -> void:
	run.call_deferred()

func settle(limit := 6000) -> void:
	var until := Time.get_ticks_msec() + limit
	while Time.get_ticks_msec() < until and (api.busy() or api.testing()):
		service.serve()
		await process_frame

func film(name: String, folder := "file:///Movies/Show/", info := {}) -> void:
	last = {}
	service.asked.clear()
	api.begin({"name": name}.merged(info), folder + name.uri_encode())

func numbered(count: int, pattern: String) -> Array: return range(1, count + 1).map(func(index): return pattern % index)

func run() -> void:
	check(service.start(PORT), "The test service listens")
	api = Api.new()
	api.store = "user://test_danmaku_api.cfg"
	root.add_child(api)
	api._preferences.clear()
	api.address = ""
	api.automatic = false
	api.loaded.connect(func(parts): last = parts)
	addresses()
	names()
	conversion()
	await matching()
	await sites()
	await series()
	await silence()
	await troubles()
	await privacy()
	await testing()
	if OS.get_cmdline_user_args().size() > 0: await live(OS.get_cmdline_user_args()[0])
	api.queue_free()
	print("Danmaku API: %d failures" % errors)
	quit(int(errors != 0))

## Giving up on a service that has not answered yet, whichever way, never holds the player up.
func silence() -> void:
	var silent := Silent.new()
	silent.start(PORT + 1, 2500)
	var address: String = api.address
	api.address = "http://127.0.0.1:%d/tok" % (PORT + 1)
	film("Slow.S01E01.mkv")
	var steps := {"another search": func(): api.search("second"), "an episode": func(): api.choose({"id": 5, "show": "a", "name": "a", "from": "", "year": 0, "episode": 1, "title": "1"}),
		"cancel": func(): api.cancel(), "the next film": func(): film("Other.S01E01.mkv"), "a new address": func(): api.end_test()}
	for step in steps:
		var before := silent.asked
		if step == "a new address": api.test(api.address)
		else: api.search("first")
		var until := Time.get_ticks_msec() + 1000
		while silent.asked == before and Time.get_ticks_msec() < until: await process_frame
		check(silent.asked > before, "The silent service was asked before " + step)
		var start := Time.get_ticks_msec()
		steps[step].call()
		check(Time.get_ticks_msec() - start < 200, "%s waited %d ms for a silent service" % [step, Time.get_ticks_msec() - start])
	# Its time running out is the same.
	api.cancel()
	var out := []
	var http: HTTPRequest = Api._request(api, api.address, "/search/episodes?anime=x", {}, func(result, _code, _headers, _body): out.append(result))
	http.cancel_request()
	http.timeout = 0.3
	http.request(api.address)
	var longest := 0
	var last_frame := Time.get_ticks_msec()
	var until := last_frame + 1200
	while out.is_empty() and Time.get_ticks_msec() < until:
		await process_frame
		longest = maxi(longest, Time.get_ticks_msec() - last_frame)
		last_frame = Time.get_ticks_msec()
	check(out == [HTTPRequest.RESULT_TIMEOUT] and longest < 250, "Timing out held a frame for %d ms: %s" % [longest, out])
	http.queue_free()
	silent.thread.wait_to_finish()
	api.reset()
	api.address = address

func addresses() -> void:
	for row in [["https://example.org/token/api/v2/", "https://example.org/token"], ["https://user:pass@host", ""], ["http://nas:9321/tok", "http://nas:9321/tok"],
			["http://1.2.3.4:9321/tok", "http://1.2.3.4:9321/tok"], ["192.168.1.5:9321", "http://192.168.1.5:9321"], ["dm.example.org/tok", "https://dm.example.org/tok"],
			["HTTPS://A.b/Tok", "https://a.b/Tok"], ["http：//192。168。1。5：9321", "http://192.168.1.5:9321"], ["http://h/tok/api/v2/match", "http://h/tok"],
			["", ""], ["ftp://h", ""], ["http://", ""], ["a b", ""], ["http://h:99999", ""], ["http://h/x?y=1", ""], ["my.ddns.net:9321", "http://my.ddns.net:9321"], ["http://[fd00::1]:9321", "http://[fd00::1]:9321"]]:
		check(Api.normalize(row[0]) == row[1], "Address %s became %s" % [row[0], Api.normalize(row[0])])
	for host in ["nas", "192.168.1.5:9321", "100.80.1.2:9321", "172.20.0.2", "box.local", "[fe80::1]:80"]: check(Api.at_home(host), "At home: " + host)
	for host in ["1.2.3.4:9321", "my.ddns.net", "172.40.0.1", "100.20.0.1"]: check(not Api.at_home(host), "Outside: " + host)
	check(Api.exposed("http://1.2.3.4:9321/tok") and not Api.exposed("https://1.2.3.4") and not Api.exposed("http://nas:9321"), "Unencrypted only matters outside the home")

func names() -> void:
	for row in [["无忧渡.Wu.You.Du.2025.S01E01.2160p.WEB-DL.mkv", [], "无忧渡.2025.S01E01"], ["庆余年.S02E03.mkv", [], "庆余年 S02E03"], ["庆余年 第二季 第3集.mp4", [], "庆余年 S02E03"],
			["[Sub] Frieren - 03 [1080p].mkv", [], "Frieren S01E03"], ["[DMG][葬送的芙莉莲][03][1080P].mkv", [], "葬送的芙莉莲 S01E03"], ["4K 无忧渡 第01集.mp4", [], "无忧渡 S01E01"],
			["01.mp4", ["无忧渡 (2025) 4K", "电视剧"], "无忧渡.2025.S01E01"], ["01.mp4", ["4K", "Season 2", "庆余年"], "庆余年 S02E01"], ["S01E01.mkv", ["Download", "sdcard"], ""], ["01.mp4", [], ""],
			["12.mp4", ["第二季", "庆余年 全36集"], "庆余年 S02E12"], ["流浪地球2.2023.4K.mkv", [], "流浪地球2.2023"], ["无忧渡01.mp4", [], "无忧渡 S01E01"], ["Apollo 13.mkv", [], "Apollo 13"], ["12 Monkeys.mkv", [], "12 Monkeys"],
			["Blade.Runner.2049.2017.2160p.mkv", [], "Blade Runner 2049.2017"], ["2012.mkv", [], "2012"], ["WALL E 2008.mkv", [], "WALL E.2008"], ["VID_20230102_1234.mp4", [], ""], ["正片.mp4", ["流浪地球 (2019)"], "流浪地球.2019"],
			["https://server/secret?token=x", [], ""], ["folder/Show.S02E03.1080p.mkv?key=secret", [], "Show S02E03"], ["无忧渡第1集@group.mp4", [], "无忧渡 S01E01"], ["全40集.mp4", ["无忧渡"], "无忧渡"], ["唐人街探案 3.mkv", [], "唐人街探案 3"]]:
		var asked := Names.query(Names.identity({"name": row[0], "folders": row[1]}))
		check(asked == row[2], "%s is asked as '%s'" % [row[0], asked])
	check(Names.query(Names.identity({"series": "无忧渡", "season": 1, "episode": 1, "name": "x.mkv"})) == "无忧渡 S01E01", "Series metadata")
	check(Names.query(Names.identity({"title": "Blade Runner 2049", "year": 2017, "name": "x.mkv"})) == "Blade Runner 2049.2017", "Film metadata")
	for row in [["无忧渡.Wu.You.Du.2025.S01E01.mkv", "无忧渡(2025)【电视剧】from iqiyi", "【qiyi】 无忧渡第1集", true], ["庆余年.S02E03.mkv", "庆余年 第二季(2024)【电视剧】from tencent", "【qq】 第3集", true],
			["庆余年.S02E03.mkv", "庆余年(2019)【电视剧】from tencent", "【qq】 第3集", false], ["庆余年.S02E03.mkv", "庆余年2(2024)【电视剧】from tencent", "【qq】 第3集", true], ["庆余年 第3集.mp4", "庆余年 第二季(2024)【电视剧】from tencent", "【qq】 第3集", false],
			["流浪地球2.2023.4K.mkv", "流浪地球2(2023)【电影】from qq", "【qq】 流浪地球2", true], ["流浪地球.mkv", "流浪地球2(2023)【电影】from qq", "【qq】 流浪地球2", false], ["无忧渡 第1集.mp4", "无忧渡(2025)【电视剧】from youku", "【youku】 01", true],
			["无忧渡 第1集.mp4", "无忧渡(2025)【电视剧】from youku", "【youku】 第11集", false], ["Breaking.Bad.S01E01.mkv", "绝命毒师(2008)【电视剧】from qq", "第1集", false], ["奔跑吧 第5期(下).mp4", "奔跑吧(2025)【综艺】from qq", "【qq】 第5期上：xx", false],
			["奔跑吧 第5期(下).mp4", "奔跑吧(2025)【综艺】from qq", "【qq】 第5期下：xx", true], ["无忧渡 第1集.mp4", "无忧渡(2025)【电视剧】from qq", "【qq】 第1集 预告", false], ["无忧渡.mp4", "无忧渡(2025)【电视剧】from qq", "【qq】 第1集", false],
			["Dune.2021.mkv", "Dune(1984)【电影】from qq", "Dune", false], ["猎罪图鉴.S02E01.mkv", "猎罪图鉴", "S02E01", true], ["猎罪图鉴.S02E01.mkv", "猎罪图鉴", "S01E01", false]]:
		check(Names.fits(Names.identity({"name": row[0]}), Names.show(row[1]), row[2]) == row[3], "%s and %s · %s: expected %s" % row)

## As a real service gives them: found through one search engine, tagged with the site they are on.
func sites() -> void:
	for row in [["360", "qiyi", "iQIYI"], ["tencent", "qq", "Tencent Video"], ["360", "bilibili1", "Bilibili"], ["youku", "", "Youku"], ["360", "", "360"]]:
		check(Names.platform(row[0], row[1]) == row[2], "Platform %s %s: %s" % [row[0], row[1], Names.platform(row[0], row[1])])
	for row in [["【qq】 庆余年第二季_03", "庆余年 第二季", "03"], ["【bilibili1】 流浪地球2(2023)", "流浪地球2", ""], ["【qiyi】 第1集", "无忧渡", "第1集"], ["【qiyi】 无忧渡第1集", "无忧渡", "第1集"], ["【qq】 三体人", "三体", "人"], ["第3期上：开场", "", "第3期上：开场"]]:
		check(Names.beyond(row[0], row[1]) == row[2], "%s beyond %s: '%s'" % [row[0], row[1], Names.beyond(row[0], row[1])])
	# The same title from the same engine, once per site.
	var before: Array = service.animes
	service.animes = [{"animeTitle": "三体 第2季(2025)【电视剧】from 360", "titles": numbered(8, "【qiyi】 第%d集")}, {"animeTitle": "三体(2023)【电视剧】from 360", "titles": numbered(30, "【qq】 第%d集")}, {"animeTitle": "三体(2023)【电视剧】from 360", "titles": numbered(30, "【mgtv】 第%d集")}]
	film("三体.S01E02.mkv")
	api.search("三体")
	await settle()
	check(api.shows.map(func(show): return [show.season, show.site]) == [[-1, "qq"], [-1, "mgtv"], [2, "qiyi"]], "This season first: " + str(api.shows.map(func(show): return [show.season, show.site])))
	api.choose(Api.row(api.shows[1], api.shows[1].episodes[1]))
	await settle()
	film("三体.S01E03.mkv")
	api.match_video()
	await settle()
	check(api.source.get("site") == "mgtv" and api.source.episode == 3, "The site is kept too: " + str(api.source))
	service.animes = before
	api.forget(false)

func conversion() -> void:
	var parsed := Api.pack_comments({"comments": [{"p": "362,1,255,a", "m": "A"}, {"p": "2.25,1,85,b", "m": "B"}, {"p": "bad", "m": "invalid"}]})
	check(parsed.parts.get(1, []) == [[2250, "B", 85]] and parsed.parts.get(2, []) == [[362000, "A", 255]], "Segment conversion")
	var shows: Array = Api.pack_shows({"animes": [{"animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "episodes": [{"episodeId": 7, "episodeTitle": "【qq】 第3集"}, {"episodeId": 0}, 4]}, {"animeTitle": "Empty", "episodes": []}, "x"]}).shows
	check(shows.size() == 1 and shows[0].name == "庆余年 第二季" and shows[0].season == 2 and shows[0].from == "tencent" and shows[0].episodes == [{"id": 7, "title": "【qq】 第3集", "episode": 3}], "Search conversion")

func matching() -> void:
	service.animes = [{"animeTitle": "庆余年(2019)【电视剧】from tencent", "titles": numbered(40, "【qq】 第%d集")}, {"animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "titles": numbered(36, "【qq】 第%d集")},
		{"animeTitle": "庆余年 第二季(2024)【电视剧】from iqiyi", "titles": numbered(36, "【qiyi】 %02d")}]
	film("庆余年.S02E03.mkv")
	check(api.phase() == "unset", "No address, no service")
	api.match_video()
	check(api._http == null and api.failed, "Nothing is asked without an address")
	check(api.configure("127.0.0.1:%d" % PORT, true) and api.address == "http://127.0.0.1:%d" % PORT and not api.attempted, "Address without http://")
	var ticket: int = api._generation
	api.reset()
	api._reply(0, 200, [], PackedByteArray(), ticket, "match")
	check(api._job.is_empty(), "Stale response")
	film("01.mp4")
	api.match_video()
	check(api._http == null and api.phase() == "missed", "A bare number is not asked")
	film("庆余年.S02E03.mkv")
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": 10103, "animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "episodeTitle": "【qq】 第3集"}]}
	api.match_video()
	await settle()
	check(api.source.get("episode") == 3 and last.get(1, []) == [[2500, "102", 255]] and service.asked.size() == 2 and "庆余年 S02E03" in service.asked[0][2], "The second season matches at once")
	film("庆余年.S02E03.mkv")
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": 10003, "animeTitle": "庆余年(2019)【电视剧】from tencent", "episodeTitle": "【qq】 第3集"}]}
	api.match_video()
	await settle()
	check(api.source.get("show", "") == "庆余年 第二季(2024)【电视剧】from tencent" and last.get(1, []) == [[2500, "102", 255]], "The wrong season is put right by a search")
	film("Joy.of.Life.S01E03.mkv")
	api.match_video()
	await settle()
	check(api.phase() == "suggest" and api.suggestion.episode == 3 and last.is_empty(), "Another language is offered, not loaded")
	api.choose(api.suggestion)
	await settle()
	check(api.phase() == "loaded" and last.get(1, []) == [[2500, "2", 255]], "The offer loads when taken")
	film("Joy.of.Life.S01E04.mkv")
	api.match_video()
	await settle()
	check(api.source.get("episode") == 4 and last.get(1, []) == [[2500, "3", 255]], "The next episode follows by itself")
	film("Joy.of.Life.S01E05.mkv")
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": 10003, "animeTitle": "庆余年(2019)【电视剧】from tencent", "episodeTitle": "【qq】 第9集"}]}
	api._preferences.erase_section("shows")
	api.match_video()
	await settle()
	check(api.phase() == "missed" and api.status == Api.MISSED, "Another episode is not even offered")
	service.matched = {}
	service.seconds = 600
	film("庆余年.S02E05.mkv")
	api.duration = 2800000
	api.match_video()
	await settle()
	check(api.phase() == "suggest" and api.status == "Different length" and last.is_empty(), "Another cut is asked about")
	var before := service.asked.size()
	api.choose(api.suggestion)
	await settle()
	check(api.phase() == "loaded" and service.asked.size() == before, "What was already fetched is not fetched again")
	service.seconds = 0

func series() -> void:
	api.forget(false)
	film("庆余年.S02E03.mkv")
	api.search("庆余年")
	await settle()
	check(api.shows.size() == 3 and api.phase() == "missed", "A search lists shows")
	api.choose(Api.row(api.shows[1], api.shows[1].episodes[2]))
	await settle()
	check(api.source.from == "iqiyi" and api.has_selection(), "Another platform is chosen")
	film("庆余年.S02E04.mkv")
	check(api.has_selection(), "The series remembers it")
	api.match_video()
	await settle()
	check(api.source.get("from") == "iqiyi" and api.source.episode == 4 and service.asked[0][0] == "search", "The next episode keeps the platform")
	film("庆余年.S01E04.mkv")
	check(not api.has_selection(), "Another season is another show")
	# The service starts again and hands out other numbers.
	service.first = 20001
	film("庆余年.S02E03.mkv")
	api.match_video()
	await settle()
	check(api.source.get("from") == "iqiyi" and last.get(1, []) == [[2500, "202", 255]], "New numbers do not matter")
	film("庆余年.S02E05.mkv")
	api.search("庆余年")
	await settle()
	service.first = 30001
	api.choose(Api.row(api.shows[0], api.shows[0].episodes[4]))
	await settle()
	check(api.source.get("from") == "tencent" and api.source.episode == 5 and last.get(1, []) == [[2500, "104", 255]], "A number that has gone is looked up again")
	# Files numbered through where the service starts each season anew.
	film("庆余年 第43集.mp4", "smb://nas/show/")
	api.search("庆余年")
	await settle()
	api.choose(Api.row(api.shows[1], api.shows[1].episodes[2]))
	await settle()
	film("庆余年 第44集.mp4", "smb://nas/show/")
	api.match_video()
	await settle()
	check(api.source.get("episode") == 4 and api.source.show.contains("第二季"), "The distance between the numbers is kept")
	# Without a title the folder is the series.
	film("01.mp4", "file:///Movies/")
	api.search("庆余年")
	await settle()
	api.choose(Api.row(api.shows[0], api.shows[0].episodes[0]))
	await settle()
	film("02.mp4", "file:///Movies/")
	api.match_video()
	await settle()
	check(api.source.get("episode") == 2, "Bare numbers follow within their folder")
	film("02.mp4", "file:///Other/")
	check(not api.has_selection(), "Another folder is another series")
	film("庆余年.S02E04.mkv")
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": 30104, "animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "episodeTitle": "【qq】 第4集"}]}
	api.set_offset(3)
	api.restore_selection()
	await settle()
	check(not api.has_selection() and api.source.get("from") == "tencent" and api.offset == 3, "Back to the automatic match")
	film("庆余年.S02E04.mkv")
	check(api.offset == 3, "The delay is kept with the film")
	service.matched = {}

func troubles() -> void:
	api.limit_wait_ms = 60
	api.again_ms = 30
	film("庆余年.S02E06.mkv")
	service.replies = {"comment": [[429, ""], [429, ""]]}
	api.match_video()
	await settle()
	check(api.phase() == "loaded" and service.asked.filter(func(row): return row[0] == "comment").size() == 3, "A busy service is asked again")
	film("庆余年.S02E07.mkv")
	service.replies = {"comment": [[429, ""], [429, ""], [429, ""], [429, ""]]}
	api.match_video()
	await settle()
	check(api.phase() == "failed" and api.status == "Too many requests", "But not for ever")
	service.hollow = 1
	film("庆余年.S02E12.mkv")
	api.match_video()
	await settle()
	check(api.phase() == "loaded", "An empty answer is asked about again")
	service.hollow = 9
	film("庆余年.S02E13.mkv")
	api.match_video()
	await settle()
	check(api.phase() == "failed" and api.status == Api.EMPTY and service.hollow == 6, "Three times empty is empty: %s %d" % [api.phase(), service.hollow])
	service.hollow = 0
	service.replies = {"match": [[502, ""]]}
	film("庆余年.S02E08.mkv")
	api.match_video()
	await settle()
	check(api.phase() == "loaded", "One server error is passed over")
	service.replies = {"match": [[401, ""]]}
	film("庆余年.S02E09.mkv")
	api.match_video()
	await settle()
	check(api.phase() == "failed" and "complete" in api.status, "A refused address says so")
	service.first = 40001
	film("庆余年.S02E10.mkv")
	service.replies = {"comment": [[404, ""], [404, ""]]}
	api.match_video()
	await settle()
	check(api.phase() == "missed" and api.status == Api.EMPTY and service.asked.size() < 8, "Nothing there ends the search")
	service.replies = {}
	film("庆余年.S02E03.mkv")
	api.match_video()
	await settle()
	var shown := last
	check(api.configure(api.address, false) and api.phase() == "loaded" and last == shown and not api.automatic, "Turning automatic loading off keeps what is on screen")
	check(api.configure(api.address, true) and api.phase() == "loaded" and last == shown, "Turning it on again as well")
	check(api.configure("http://127.0.0.1:%d/other" % PORT, true) and api.source.is_empty() and last.is_empty(), "Another service starts afresh")
	check(not api.configure("http://a b", true) and api.address.ends_with("/other"), "A wrong address is not saved")
	api.configure("127.0.0.1:%d" % PORT, true)
	film("庆余年.S02E11.mkv")
	api.match_video()
	api.prefer_local()
	check(not api.busy(), "Local sidecar wins")
	api.shows = [{}]
	api.choose({"id": 40001, "show": "x", "name": "x", "from": "", "year": 0, "episode": 1, "title": ""})
	api.prefer_local()
	check(api.busy(), "Explicit selection wins")
	film("Another.mkv")
	check(api.source.is_empty() and not api.busy() and api.shows.is_empty(), "Clear old film")

func privacy() -> void:
	api.forget(false)
	film("庆余年.S02E03.mkv", "cloud://hidden115-1/")
	check(api.discreet and not api.excerpt, "A hidden file is not named by itself")
	film("庆余年.S02E03_00-12-34.567--00-13-00.000_left_2.mkv", "file:///test/")
	check(api.excerpt and not api.discreet, "A recording of an episode does not take that episode's comments by itself")
	film("庆余年.S02E03.mkv", "cloud://hidden115-1/")
	check(api.discreet and not api.excerpt, "and the next film is judged anew")
	api.choose({"id": 40001, "show": "庆余年(2019)【电视剧】from tencent", "name": "庆余年", "from": "tencent", "year": 2019, "episode": 1, "title": ""})
	await settle()
	api.set_offset(3)
	check(api.phase() == "loaded" and not api._preferences.has_section("files") and not api._preferences.has_section("shows"), "Nor remembered")
	var previous := Privacy.file_settings
	Privacy.configure_file_settings(Privacy.NONE)
	film("庆余年.S02E03.mkv", "smb://test/")
	api.choose({"id": 40001, "show": "庆余年(2019)【电视剧】from tencent", "name": "庆余年", "from": "tencent", "year": 2019, "episode": 1, "title": ""})
	await settle()
	api.set_offset(3)
	check(not api._preferences.has_section("files") and not api._preferences.has_section("shows"), "Respect file memory")
	Privacy.configure_file_settings(previous)
	for folder in ["smb://test/", "file:///test/"]:
		film("庆余年.S02E03.mkv", folder)
		api.set_offset(3)
	check(api._preferences.get_section_keys("files").size() == 2, "Delays are kept")
	api.forget(true)
	check(api._preferences.get_section_keys("files").size() == 1 and api._entry("files", api.media_key).get("offset") == 3, "Network files are forgotten alone")
	api.forget(false)
	check(not api._preferences.has_section("files") and api.address != "", "The address is not one of a film's settings")

func testing() -> void:
	var address: String = api.address
	api.test("127.0.0.1:%d/token" % PORT)
	await settle()
	check(api.test_status == "" and api.test_address == "http://127.0.0.1:%d/token" % PORT and api.address == address, "A working address, not saved by the test")
	check(service.asked.back()[1].ends_with("anime="), "Tested without a search that keeps every site busy")
	for row in [[404, "This address does not work. Check it for missing or wrong characters"], [401, "The server refused the address. Check that it is complete"], [500, "Service error"]]:
		service.replies = {"search": [[row[0], ""]]}
		api.test("127.0.0.1:%d" % PORT)
		await settle()
		check(api.test_status == row[1], "Test %d said %s" % [row[0], api.test_status])
	service.replies = {"search": [[301, "Location: https://127.0.0.1:%d/token/api/v2/search/episodes?anime=x\r\n" % PORT]]}
	api.test("127.0.0.1:%d/token" % PORT)
	while api.test_address.begins_with("http://") and api.testing():
		service.serve()
		await process_frame
	check(api.test_address == "https://127.0.0.1:%d/token" % PORT, "A server that wants https gets it")
	api.end_test()
	check(Api.trouble(HTTPRequest.RESULT_CANT_CONNECT, 0) == "Connection failed" and Api.trouble(HTTPRequest.RESULT_TIMEOUT, 0) == "Timed out", "Nobody there")

## A real service, given on the command line. Prints no address.
func live(address: String) -> void:
	api.configure(address, true)
	api.limit_wait_ms = 21000
	film("无忧渡.S01E01.mkv")
	api.match_video()
	await settle(60000)
	print("Live match: ", api.phase(), " ", api.status)
	check(api.phase() == "loaded", "Live match + comments")
	api.search("无忧渡")
	await settle(60000)
	print("Live search: ", api.shows.size(), " shows")
	check(not api.shows.is_empty(), "Live search")
