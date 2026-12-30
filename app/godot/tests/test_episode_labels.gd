extends SceneTree
## An episode of a media server says which one it is wherever its title stands: the home cards, the
## banner, the lists, the detail page and the player, in both layouts and for every kind of server.
const Names := preload("res://scripts/episode_label.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Episodes := preload("res://scripts/media_server_episodes.gd")
const Points := preload("res://scripts/timeline_point_source.gd")
const I18n := preload("res://scripts/i18n.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Section := preload("res://scripts/library_menu.gd").Section
var checks := 0
var failures: Array[String] = []

class Catalog extends RefCounted:
	func list_recent() -> Array: return []

class Server extends Node:
	signal media_list(id: int, payload: String)
	var asked := {}
	func media_server_request(text: String) -> int: asked = JSON.parse_string(text); return 7
	func media_server_cancel(_id: int) -> void: pass

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func same(found: Variant, wanted: Variant, label: String) -> void:
	check(found == wanted, "%s: %s instead of %s" % [label, found, wanted])

func request_id(b: RefCounted, action: String) -> int:
	for id in b.pending:
		if b.pending[id].action == action: return id
	return -1

func texts(node: Node) -> Array:
	var found := []
	var stack: Array = [node]
	while not stack.is_empty():
		var next: Node = stack.pop_back()
		if next is Label3D and not next.text.is_empty(): found.append(next.text)
		stack.append_array(next.get_children())
	return found

func emby(number: int, season: int = 1) -> Dictionary:
	return {"id": "e%d_%d" % [season, number], "uri": "medialib://profile/scene/e%d_%d" % [season, number], "title": "Pilot%d" % number, "kind": "video", "type": "Episode",
		"series_title": "Show", "series_id": "show", "season_id": "s1", "season_number": season, ("episode_number" if season > 0 else "special_number"): number,
		"duration_ms": 2400000, "position_ms": 600000, "server_played_ms": 1000000 - number, "has_cover": false}

## What Jellyfin, fnOS and Plex rows carry.
func other(number: int, season: int = 1) -> Dictionary:
	var row := emby(number, season)
	for key in ["season_number", "episode_number", "special_number"]: row.erase(key)
	return row.merged({"search_season": season, "search_episode": number})

func place(item: Dictionary) -> String: return Names.place(item, func(show, rest): return show + rest)

func words() -> void:
	I18n.use("zh")
	same(Names.code(emby(12)), "S01E12", "Emby")
	same(Names.code(emby(2, 0)), "S00E02", "an Emby special")
	same(Names.code(other(3, 2)), "S02E03", "another server")
	same(Names.code(other(2, 0)), "S00E02", "another server's special")
	var bare := emby(7); bare.erase("season_number")
	same(Names.code(bare), "E07", "a season the server does not number")
	same(place(emby(12)), "Show · 第 1 季 第 12 集", "the line above the title")
	same(place(emby(2, 0)), "Show · 特别篇 第 2 集", "the line above a special")
	same(place(bare), "Show · 第 7 集", "the line without a season")
	same(Names.full(emby(12)), "Show S01E12 Pilot12", "the player's title")
	same(Names.numbered(emby(12).merged({"title": "Show.S01E12.mkv"}, true)), "Show.S01E12.mkv", "a file name that says it already")
	same(Names.full(emby(12).merged({"title": "Show.S01E12.mkv"}, true)), "Show.S01E12.mkv", "and names its show")
	same(Names.full(emby(4).merged({"series_title": "You", "title": "Are You There"}, true)), "You S01E04 Are You There", "a short show's name within a title is no name")
	var plex := other(5, 2).merged({"type": "episode", "title": "Show · Pilot"}, true)
	same(Names.numbered(plex), "S02E05  Show · Pilot", "a Plex list")
	same(Names.full(plex), "Show S02E05 Pilot", "Plex names the show once")
	same(Names.own_title(plex), "Pilot", "and not under the line that does")
	for untouched in [{"type": "Movie", "uri": "medialib://profile/scene/m", "title": "Film", "episode_number": 1, "series_title": "Show"}, {"title": "Film"},
		emby(1).merged({"uri": "file:///S01E01.mkv", "title": "S01E01 · Pilot"}, true)]:
		same([Names.numbered(untouched), Names.full(untouched), place(untouched)], [untouched.title, untouched.title, ""], "what is no server's episode")
	var unnumbered := emby(1); unnumbered.erase("episode_number")
	same([Names.numbered(unnumbered), place(unnumbered)], ["Pilot1", "Show"], "an episode without a number still names its show")

	var long := emby(12).merged({"series_title": "The Unusually Long Name of a Television Series That Goes On"}, true)
	same(Names.full(long), "The Unusually Long Name of a Televis… S01E12 Pilot12", "a long show leaves the number on the player")
	same(Names.full(emby(12).merged({"series_title": "痛".repeat(40)}, true)), "痛".repeat(18) + "… S01E12 Pilot12", "in ideographs too")
	same(Names.series(long), long.series_title, "its whole name stays for the tip and the detail page")

func playing() -> void:
	var first := Names.playing({}, "medialib://profile/scene/e1_12", emby(12))
	same(Names.full(first), "Show S01E12 Pilot12", "opened from a card")
	same(Names.playing(first, first.uri, {"web_handoff": false}), first, "an internal reopen keeps it")
	check(Names.playing(first, "medialib://profile/scene/film", {}).is_empty(), "another film does not")
	check(Names.playing(first, "smb://nas/film.mkv", {"title": "film.mkv"}).is_empty(), "nor does a file")
	# A row of the history has the title only; the server's answer about chapters names the episode.
	var server := Server.new(); root.add_child(server)
	var source := Points.new(); source.platform = server
	var told := []
	source.identified.connect(func(uri: String, detail: Dictionary): told.append(Names.playing({}, uri, detail)))
	source.start("medialib://profile/scene/e1_12", {})
	server.media_list.emit(7, JSON.stringify({"state": "ready", "generation": server.asked.generation, "detail": emby(12)}))
	same(told.map(func(item): return Names.full(item)), ["Show S01E12 Pilot12"], "opened from the history")
	server.free()

func pages(layout: String, provider: String) -> void:
	var name := layout + " " + provider + " "
	var row := emby if provider == "emby" else other
	var platform := Fixture.Platform.new()
	var menu = preload("res://scripts/modern_ui/library.gd").new()
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.ui_prefs.layout = layout; menu.section = Section.MEDIA_SERVER; menu.catalog = Catalog.new()
	var b: RefCounted = menu.server_browser
	b.server = {"id": "profile", "name": "NAS", "provider": provider}; b.display_preferences.clear()
	b.open_home()
	platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": [], "home_latest": true, "sorts": ["created_at", "title"]},
		"libraries": [{"id": "lib", "title": "TV", "has_cover": false}], "recent_opened": [row.call(3)]})
	var banner: Dictionary = row.call(5).merged({"image_variants": {"Backdrop": {"id": "e1_5", "image_type": "Backdrop", "image_index": 0, "image_tag": "t"}}})
	platform.answer(request_id(b, "home_latest"), {"latest": [{"library": {"id": "lib", "title": "TV", "collection_type": "tvshows"}, "items": [banner, row.call(2, 0)]}]})
	menu.refresh()
	var shown := texts(menu)
	check("S01E03 · Pilot3" in shown, name + "recently opened card " + str(shown))
	check("S01E05 · Pilot5" in shown and "S00E02 · Pilot2" in shown, name + "newest cards " + str(shown))
	check("Show S01E05 Pilot5" in shown, name + "banner " + str(shown))
	b.home_data.latest[0]["items"][0].series_title = "The Unusually Long Name of a Television Series That Goes On"
	b.gallery.home_page._show_slide(0)
	check("… S01E05 Pilot5" in b.gallery.home_page.hero.title.text, name + "a long show leaves the number on the banner " + b.gallery.home_page.hero.title.text)
	check(menu._tips.values().has("S01E03 · Pilot3\nShow"), name + "a card's tip names the show")
	b.choose({"container_node": {"id": "s1", "type": "Season", "title": "Season 1", "container": true, "season_number": 1, "child_count": 3}})
	platform.answer(request_id(b, "browse"), {"entries": [row.call(1), row.call(12), row.call(2, 0)], "total": 3})
	for mode in ["list", "grid"]:
		menu.view_mode = mode; menu.refresh(); shown = texts(menu)
		check(["S01E01  Pilot1", "S01E12  Pilot12", "S00E02  Pilot2"].all(func(text): return text in shown), name + mode + " " + str(shown))
	b.choose({"scene": row.call(12)})
	platform.answer(request_id(b, "detail"), {"detail": row.call(12)})
	menu.refresh(); shown = texts(menu)
	check("Show · 第 1 季 第 12 集" in shown and "Pilot12" in shown, name + "detail " + str(shown))
	b.detail = row.call(12).merged({"series_title": "痛".repeat(200)}, true); menu.refresh()
	check(texts(menu).any(func(text): return text.begins_with("痛") and text.ends_with("… · 第 1 季 第 12 集")), name + "a long show leaves the number on the detail page")
	b.detail = row.call(12); menu.refresh()
	var chosen := []
	menu.chosen.connect(func(_uri: String, title: String): chosen.append(title))
	b.gallery.action(Browser.ACTION + 30)
	same(chosen, ["Pilot12"], name + "the history and the searches still get the server's own title")
	same(Names.full(b.selection), "Show S01E12 Pilot12", name + "the player is told the number")
	menu.free(); platform.free()

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	words(); playing()
	for layout in ["classic", "modern"]:
		for provider in ["emby", "jellyfin", "fnos"]: pages(layout, provider)
	# A special keeps its own number when the season is queued around it.
	var kept: Dictionary = Names.playing({}, emby(2, 0).uri, emby(2, 0))
	same(Names.full(kept), "Show S00E02 Pilot2", "a special in the player")
	check(not Episodes.identified(emby(2, 0)), "a special is not placed among the season's numbers")
	for failure in failures: push_error(failure)
	print("episode_labels: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
