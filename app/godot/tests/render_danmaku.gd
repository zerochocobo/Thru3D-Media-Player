extends SceneTree
## Desktop pictures of everything danmaku: the player's panel, the source page, and the settings page
## with the address form. Arguments: "modern", "settings" for those pages alone, and languages to draw instead of all.
const Library := preload("res://scripts/modern_ui/library.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const Host := preload("res://scripts/bilibili_danmaku.gd")
const Api := preload("res://scripts/danmaku_api.gd")
const Form := preload("res://scripts/danmaku_form.gd")
const I18n := preload("res://scripts/i18n.gd")

class Platform extends "res://tests/test_dlna_menu.gd".Platform:
	func media_local_browse(_path: String) -> int: return 0

var output := ProjectSettings.globalize_path("res://../../build/danmaku")
var viewport := SubViewport.new()
var errors := 0

func _initialize() -> void: call_deferred("_render")

func grab(name: String) -> void:
	for frame in 3: await RenderingServer.frame_post_draw
	if viewport.get_texture().get_image().save_png(output.path_join(name + ".png")) != OK: errors += 1

static func found() -> Array:
	var titles := func(pattern: String, count: int): return range(1, count + 1).map(func(index): return {"episodeId": index + 100, "episodeTitle": pattern % index})
	return Api.pack_shows({"animes": [{"animeTitle": "庆余年 第二季(2024)【电视剧】from 360", "episodes": titles.call("【qq】 第%d集", 36)}, {"animeTitle": "庆余年 第二季(2024)【电视剧】from iqiyi", "episodes": titles.call("【qiyi】 %02d", 36)},
		{"animeTitle": "庆余年(2019)【电视剧】from tencent", "episodes": titles.call("【qq】 第%d集", 46)}, {"animeTitle": "庆余年之帝王业 番外特别节目超长名称(2021)【综艺】from youku", "episodes": titles.call("【youku】 第%d期上：主演齐聚聊幕后", 12)},
		{"animeTitle": "庆余年大电影(2025)【电影】from imgo", "episodes": titles.call("【imgo】 正片%d", 1)}, {"animeTitle": "庆余年 动态漫(2022)【动漫】from bilibili", "episodes": titles.call("【bilibili1】 第%d话", 120)}]}).shows

func _render() -> void:
	var args := OS.get_cmdline_user_args()
	var modern := "modern" in args
	var languages: Array = I18n.ids().filter(func(id): return id in args)
	if languages.is_empty(): languages = Array(I18n.ids())
	var layout := "modern" if modern else "classic"
	DirAccess.make_dir_recursive_absolute(output)
	viewport.size = Vector2i(1600, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 53
	viewport.add_child(camera)
	var config := ConfigFile.new()
	var host := Host.new()
	host.api.store = "user://render_danmaku.cfg"
	root.add_child(host)
	host.api._preferences.clear()
	host.eligible = true
	host.api.address = ""; host.api.automatic = false
	host.api.begin({"name": "庆余年.S02E03.mkv"}, "file:///庆余年.S02E03.mkv")
	host.enabled = true
	var player := Player.new()
	player.ui_prefs.layout = layout
	camera.add_child(player)
	player.position = Vector3(0, -0.38, -1.4)
	var state := Demo.video_state().merged({"danmaku_transparency": 15.0}, true)
	player.state_provider = func(): return state.merged({"danmaku": host.snapshot().merged({"outside_available": true}, true)}, true)
	player.danmaku_panel.player = host
	player.setting_requested.connect(func(key, value): host.setting(key, value, config))
	player.show(); player.refresh()
	var panel: RefCounted = player.danmaku_panel
	var row := Api.row(found()[0], found()[0].episodes[2])
	for language in ([] if "settings" in args else languages):
		I18n.use(language)
		var tag := layout + "-%s-" + str(language)
		player._reset_navigation(); player._danmaku_open = true
		host.api.reset(); host.api.begin({"name": "庆余年.S02E03.mkv"}, "file:///庆余年.S02E03.mkv")
		for shot in ["unset", "idle", "busy", "suggest", "missed", "similar", "failed", "loaded", "outside"]:
			host.api.address = "" if shot == "unset" else "http://192.168.1.5:9321/token"
			host.api.automatic = shot in ["busy", "loaded", "suggest", "outside"]
			host.api._pending = "match" if shot == "busy" else ""
			host.api.status = {"busy": Api.LOADING, "failed": "The server refused the address. Check that it is complete"}.get(shot, "")
			host.api.failed = shot == "failed"
			host.api.shows = found() if shot == "similar" else []
			host.api.attempted = shot not in ["unset", "idle"]
			host.api.suggestion = row if shot == "suggest" else {}
			host.api.source = row if shot in ["loaded", "outside"] else {}
			host.cover_screen = shot != "outside"
			player.refresh()
			await grab(tag % ("panel-" + shot))
		host.cover_screen = true
		host.api.shows = found() # nothing to ask for
		player._activate(panel.CHANGE)
		panel._asked = true
		host.api.shows = []; host.api._query = "庆余年"; panel.query = "庆余年"
		host.api._pending = "search"; host.api.status = Api.SEARCHING
		player.refresh(); await grab(tag % "source-none")
		host.api._pending = ""; host.api.status = ""
		host.api.shows = found()
		player.refresh(); await grab(tag % "source-shows")
		host.api.searches = ["庆余年", "长安十二时辰", "The Untamed 陈情令 Special Edition with a very long name indeed", "凡人修仙传", "三体"].map(func(text): return {"text": text, "at": 0, "network": true})
		panel._list_searches(true)
		player.refresh(); await grab(tag % "source-recent")
		panel._list_searches(false)
		player.refresh(); await grab(tag % "source-shows-recent")
		host.api.searches = []
		panel._open_show(host.api, 0)
		player.refresh(); await grab(tag % "source-episodes")
		panel._open_show(host.api, 3)
		player.refresh(); await grab(tag % "source-named")
		panel._open_show(host.api, 5)
		player.refresh(); await grab(tag % "source-many")
		player._reset_navigation(); player.section = 1
		player.refresh(); await grab(tag % "playback-page")
	player.free()
	camera.fov = 65
	var platform := Platform.new()
	var menu := Library.new()
	menu.ui_prefs.layout = layout
	camera.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.danmaku_form.player = host
	menu.settings_provider = func(): return host.preferences()
	menu.setting_changed.connect(func(key, value): host.setting(key, value, config))
	menu._activate(Library.NAV_BASE + Library.Section.SETTINGS)
	for language in languages:
		I18n.use(language)
		var tag := layout + "-%s-" + str(language)
		host.api.address = ""; host.api.automatic = false; host.cover_screen = false
		menu._leave_settings_page()
		menu.open_settings_page("danmaku"); await grab(tag % "settings-unset")
		menu.open_settings_page(Form.PAGE); await grab(tag % "form-new")
		menu.close_settings_page()
		host.api.address = "http://1.2.3.4:9321/87654321"; host.api.automatic = true; host.cover_screen = true
		menu.refresh(); await grab(tag % "settings-set")
		menu.open_settings_page(Form.PAGE); await grab(tag % "form-saved")
		menu.danmaku_form._tested(false)
		host.api.test_status = "This address does not work. Check it for missing or wrong characters"; host.api.test_address = host.api.address
		menu.danmaku_form._tested(false); await grab(tag % "form-failed")
		menu.close_settings_page()
	menu.free(); platform.free(); host.free(); viewport.queue_free()
	await process_frame
	print("Danmaku previews, errors=", errors)
	quit(1 if errors else 0)
