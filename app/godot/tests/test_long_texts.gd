extends SceneTree
## Every settings page, playback, photo, scene and music panel and sign-in form in a made-up language whose texts run as much
## longer than English as German's do: what is cut with no tooltip giving the whole, shrunk past
## reading, runs out of its button or into another text there, and does not in English. "SHORT" lists
## what fits only small or cut: where a language wants its shortest word.
## User args: modern; library, panels or others (one part only); report (list, never fail); language=<id> to measure a real language instead.
const Sweep := preload("res://tests/test_player_menu_activation_sweep.gd")
const HostTest := preload("res://tests/test_player_menu.gd")
const LibraryTest := preload("res://tests/test_library_menu.gd")
const NameHost := preload("res://tests/capture_name_host.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
const Library := preload("res://scripts/library_menu.gd")
const Ray := preload("res://scripts/ray_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const LONG := "xx"
var language := LONG
const SMALLEST := 11.9 # RayMenu.LEAST_CAPTION
const SMALL := 13.4 # TEXT_AUX as small as panel rows make it
const TOLERANCE := 0.003
var main: Node3D
var english := {} # long text -> English
var faults := {} # fault -> place
var tight := {} # the same for what fits only small or cut
var pages := 0
var texts := 0
var modern := false

class Namer extends HostTest.Host:
	func original_capture_names(json: String) -> String: return NameHost.new().original_capture_names(json)
	func external_playback_offer(_wanted: bool) -> bool: return true

func _initialize() -> void: _run.call_deferred()

## German takes most room where English is shortest.
static func lengthened(text: String) -> String:
	var add := ceili(text.length() * (0.6 if text.length() <= 10 else 0.45 if text.length() <= 20 else 0.35 if text.length() <= 50 else 0.3))
	return text + (" verlängerung zusätzlicher bezeichnungen und erläuterungen für längere texte").repeat(4).left(maxi(2, add)).rstrip(" ")

func _register() -> void:
	var table := {}
	for text in I18n.texts("zh"):
		# Names and units are the same in every language.
		if I18n.texts("zh")[text] == text and I18n.texts("ja")[text] == text: continue
		table[text] = lengthened(text)
		english[table[text]] = text
	I18n.languages.append({"id": LONG, "name": "Long", "tag": "xx", "code": "xx", "fonts": I18n.info("en").fonts})
	I18n._tables[LONG] = table

func _frames(count := 2) -> void:
	for i in count: await process_frame

func _rect(item: VisualInstance3D, menu: Node3D) -> Rect2:
	var box: AABB = menu.global_transform.affine_inverse() * item.global_transform * item.get_aabb()
	return Rect2(box.position.x, box.position.y, box.size.x, box.size.y)

func _source(text: String) -> String:
	return str(english.get(text, text)).replace("\n", " ").left(60)

## {fault: true} for what is on show now, each named by the English of its text.
func _measure(menu: Node3D) -> Dictionary:
	var found := {}
	var shown: Array[Dictionary] = []
	var surfaces: Array[Dictionary] = []
	for button in menu._buttons:
		if is_instance_valid(button.node) and button.node is MeshInstance3D and button.node.is_visible_in_tree() and button.node.mesh is QuadMesh:
			surfaces.append({"node": button.node, "rect": _rect(button.node, menu)})
	for label: Label3D in menu.find_children("*", "Label3D", true, false):
		if not label.is_visible_in_tree() or label.text.strip_edges().is_empty() or label.modulate.a < 0.05: continue
		var tip := false
		var above: Node = label.get_parent()
		while above != menu and above != null:
			if "tip" in str(above.name).to_lower(): tip = true
			above = above.get_parent()
		if tip: continue
		shown.append({"label": label, "rect": _rect(label, menu), "text": label.text})
	for item in shown:
		var label: Label3D = item.label
		var name := _source(item.text)
		if item.text.ends_with("…") and not english.has(item.text) and not I18n.texts("zh").has(item.text):
			var start: String = item.text.trim_suffix("…")
			for long in english:
				if long.begins_with(start) or (english[long] as String).begins_with(start): name = _source(long); break
			var whole := false
			for tip in menu._tips.values():
				if (str(tip).replace("\n", " ")).contains(start.replace("\n", " ")): whole = true; break
			found[("cut: " if whole else "cut, no tooltip: ") + name] = true
		var size := label.font_size * label.pixel_size / (Ray.TEXT_RASTER_SCALE * Ray.TEXT_PIXEL_SIZE)
		if size < SMALL: found[("small (%.1f): %s" if size >= SMALLEST else "too small (%.1f): %s") % [size, name]] = true
		for surface in surfaces:
			if surface.node != label.get_parent(): continue
			var over: float = maxf(surface.rect.position.x - item.rect.position.x, item.rect.end.x - surface.rect.end.x)
			var tall: float = maxf(surface.rect.position.y - item.rect.position.y, item.rect.end.y - surface.rect.end.y)
			if over > TOLERANCE: found["wider than its button: " + name] = true
			if tall > 0.012: found["taller than its button: " + name] = true
	for i in shown.size():
		for j in range(i + 1, shown.size()):
			var shared: Rect2 = shown[i].rect.intersection(shown[j].rect)
			# Label boxes include the line's own leading: only real contact counts.
			if shared.size.x > TOLERANCE and shared.size.y > minf(shown[i].rect.size.y, shown[j].rect.size.y) * 0.45:
				found["over each other: %s | %s" % [_source(shown[i].text), _source(shown[j].text)]] = true
	texts += shown.size()
	return found

## Draws the same place in both languages and keeps what only the long one shows.
func _compare(place: String, menu: Node3D, draw: Callable) -> void:
	I18n.use("en"); await draw.call(); await _frames()
	if not menu.visible: return
	var before := _measure(menu)
	I18n.use(language); await draw.call(); await _frames()
	var after := _measure(menu)
	var kinds := {}
	for fault in before: kinds[_kind(fault)] = true
	for fault in after:
		if kinds.has(_kind(fault)): continue
		var list := tight if fault.begins_with("small") or fault.begins_with("cut: ") else faults
		if not list.has(fault): list[fault] = place
	pages += 1

static func _kind(fault: String) -> String:
	return fault if not fault.contains("small (") else "small" + fault.get_slice("):", 1)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	modern = "modern" in args
	_register()
	for arg in args:
		if not arg.begins_with("language="): continue
		language = arg.get_slice("=", 1); english.clear()
		for text in I18n.texts(language): english[I18n.texts(language)[text]] = text
	var folder := ProjectSettings.globalize_path("user://long-texts")
	DirAccess.make_dir_recursive_absolute(folder)
	var config := ConfigFile.new()
	config.set_value("ui", "layout", "modern" if modern else "classic")
	config.set_value("appearance", "background", "dark")
	config.set_value("ui", "language", "en")
	config.save(folder.path_join("settings.cfg"))
	var viewport := SubViewport.new(); viewport.size = Vector2i(1280, 800); viewport.own_world_3d = true
	root.add_child(viewport)
	main = Sweep.InputMain.new()
	main.settings_path = folder.path_join("settings.cfg")
	main.display = Sweep.SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false); main.video.set_process(false); main.photo.set_process(false)
	main.report_timer.stop()
	main.video.history_enabled = false; main.photo.history_enabled = false
	main.video.mode_memory = Memory.new(folder.path_join("modes.cfg"))
	main.video.recent_files = Catalog.new(folder.path_join("recent.cfg"))
	main.video.platform = Namer.new()
	main.video.media.begin(7)
	var part := func(name: String) -> bool: return name in args or not ("library" in args or "panels" in args or "others" in args)
	if part.call("library"): await _library(main.recent_menu)
	if part.call("panels"):
		await _panels("video", main.video_menu, [Demo.video_state(), Demo.stereo_state(), Demo.danmaku_state()])
		await _panels("photo", main.photo_menu, [Demo.photo_state(), Demo.magazine_state()])
	if part.call("others"): await _others()
	for kind in [["SHORT", tight], ["LONG", faults]]:
		var list: Array = kind[1].keys(); list.sort()
		for fault in list: print("%s %s @ %s" % [kind[0], fault, kind[1][fault]])
	print("long texts %s: pages=%d texts=%d faults=%d" % ["modern" if modern else "classic", pages, texts, faults.size()])
	quit(0 if faults.is_empty() or "report" in args else 1)

func _library(menu: Node3D) -> void:
	menu.set_process(false)
	if not menu.visible: menu.toggle()
	for section in Library.Section.values():
		if section == Library.Section.SETTINGS: continue
		menu.section = section; menu.scroll = 0.0
		await _compare("section %s" % Library.NAV[section], menu, menu.refresh)
	menu.section = Library.Section.SETTINGS
	for tab in Library.SETTING_ORDER: await _setting(menu, tab, "")
	for page in Library.SETTING_PAGES: await _setting(menu, Library.SETTING_PAGES[page][0], page)
	# Naming saved files, with every part, with none, and where one's own words are typed.
	var names: RefCounted = menu.name_page
	for state in ["every part", "no part", "words"]:
		await _compare("settings names " + state, menu, func() -> void:
			menu.tab = Library.VIDEO_TAB; menu.settings_page = names.PAGE; menu.refresh()
			names.writing = state == "words"; names.text = "Trip"; names.parts = [] if state == "no part" else names.CaptureName.PARTS.duplicate(); menu.refresh())
	names.writing = false; menu.settings_page = ""
	menu.visible = false

func _setting(menu: Node3D, tab: int, page: String) -> void:
	var at := 0.0
	for screen in 12:
		await _compare("settings %s/%s %d" % [Library.SETTING_TABS[tab], page, screen], menu, func() -> void:
			menu.tab = tab; menu.settings_page = page; menu.refresh()
			menu.scroll = minf(at, menu._max_scroll()); menu.refresh())
		if at >= menu._max_scroll(): return
		at += 5.0

## The host's own panel, then every panel one control away from it, under each of [states].
func _panels(name: String, menu: Node3D, states: Array) -> void:
	main.player_menu = menu
	menu.set_process(false)
	for index in states.size():
		var state: Dictionary = states[index]
		menu.state_provider = func(): return state
		if not menu.visible: menu.toggle()
		var paths: Array = [[]]
		var seen := {}
		I18n.use("en"); menu._reset_navigation(); menu.refresh(); await _frames()
		for button in menu._buttons:
			if button.enabled and button.node.is_visible_in_tree(): paths.append([int(button.target)])
		for path in paths:
			var draw := func() -> void:
				menu._reset_navigation(); menu.visible = true; menu.refresh()
				for target in path: menu._activate(target)
				menu.visible = true; menu.refresh()
			I18n.use("en"); draw.call()
			var key := str(menu._buttons.map(func(button): return button.target))
			if seen.has(key): continue
			seen[key] = true
			await _compare("%s %d %s" % [name, index, path], menu, draw)
	menu.visible = false

func _others() -> void:
	var library: Node3D = main.recent_menu
	library.set_process(false)
	if not library.visible: library.toggle()
	var own: Object = library.platform
	var platform := LibraryTest.FakePlatform.new()
	library.platform = platform
	for form in ["emby", "plex", "stash", "webdav", "115", "thunder"]:
		var cloud: bool = form in ["webdav", "115", "thunder"]
		library.section = Library.Section.CLOUD if cloud else Library.Section.MEDIA_SERVER
		library.account_panel.start("cloud" if cloud else "server", form)
		await _compare("form " + form, library, library.refresh)
		library.account_panel.close()
	library.platform = own
	platform.free()
	library.visible = false
	var scene: Node3D = main.scenery_menu
	scene.set_process(false)
	for mode in ["global", "video", "photo"]:
		for view in ["scene", "adjust", "atmosphere", "mood", "beach_screen", "cottage_screen", "seats", "room", "decor", "manage", "gallery"]:
			if mode != "global" and view != "scene": continue
			await _compare("scene %s/%s" % [mode, view], scene, func() -> void: scene.open(mode); scene.view = view; scene.refresh())
	scene.visible = false
	var music: Node3D = main.music_menu
	music.set_process(false)
	for view in ["lists", "all", "queue", "tracks"]:
		await _compare("music " + view, music, func() -> void: music.open(false); music.view = view; music.refresh())
	music.visible = false
