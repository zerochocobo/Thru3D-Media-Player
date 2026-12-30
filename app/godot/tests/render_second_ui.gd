extends SceneTree
const ThemeColors=preload("res://scripts/ui_theme.gd")
const Library=preload("res://scripts/modern_ui/library.gd")
const Fake=preload("res://tests/test_library_menu.gd")
const Player=preload("res://scripts/modern_ui/player.gd")
const PhotoHost=preload("res://scripts/modern_ui/photo.gd")
const I18n=preload("res://scripts/i18n.gd")
class Catalog extends RefCounted:
	func resume_position(uri: String) -> int:
		for entry in list_recent():
			if entry.uri == uri: return entry.position_ms
		return 0
	func list_recent() -> Array[Dictionary]:
		var rows: Array[Dictionary]=[]
		var labels=["海的尽头","陶艺工作台","雨后温室","旅行日记 · 双语","魔法阁楼","晨光海岸","星际漫游","冬日来信"]
		for j in labels.size():
			rows.append({"uri":"smb://nas/media/%s.mp4"%j,"title":labels[j],
				"position_ms":924000 if j==0 else j*125000+96000,"duration_ms":7200000 if j==0 else 4250000})
		return rows

static func puzzle_record() -> Dictionary:
	return {"id":"x", "source":{"title":"画廊与窗外的海岸 · ".repeat(10)}, "snapshot":{"standing":true}, "done":10, "total":36}

static func photo_state() -> Dictionary:
	return {"has_image":true, "title":"雨后温室 · Greenhouse after rain.jpg", "source_uri":"file:///greenhouse.jpg",
		"layout":2, "wall_rows":2, "index":4, "count":36, "can_previous":true, "can_next":true,
		"can_save_pictures":true, "comic_supported":true, "portrait_available":true, "depth_available":true,
		"watch_available":true, "hand_lock_available":true, "splat_available":true}

static func magazine_state() -> Dictionary:
	return photo_state().merged({"layout":4, "archive_mode":true, "magazine_pages":2, "stereo":true,
		"title":"017_SBS.png", "portrait_available":false, "depth_available":false}, true)

static func extra_actions() -> Dictionary:
	return {"audio_play_during_video":true, "audio_active":true, "audio_title":"海岸 · Coastline",
		"audio_current":"coastline", "audio_paused":false, "danmaku_transparency":15.0,
		"danmaku":{"available":true, "enabled":true, "density":1, "mode":0, "cover_screen":true, "status":""}}

static func danmaku_state() -> Dictionary:
	var state := video_state().merged(extra_actions(), true)
	state.danmaku.merge({"cover_screen": false, "outside_available": true, "ring_position": "above"}, true)
	return state

static func listening_state() -> Dictionary:
	return video_state().merged({"listening_available": true, "listening_enabled": true, "listening_model_available": true,
		"listening_speech": preload("res://tests/render_live_interpretation.gd").speech("ja", "current", "ready"), "listening_source": "ja", "listening_target": "zh-Hans", "listening_auto_start": "missing",
		"listening_detail_caption": I18n.t("Audio processed · %d s ahead") % 12 + "\n" + I18n.t("Upcoming · %d original / %d translated") % [15, 12],
		"subtitle_task_supported": true, "subtitle_options": []})

static func stereo_state() -> Dictionary:
	return video_state().merged({"geometry":1, "stereo":true, "stereo_size":12, "stereo_focus_mode":2, "stereo_focus":1.5,
		"auto_vertical_available":true, "auto_vertical":true, "stereo_vertical":0.55}, true)

static func video_state() -> Dictionary:
	return {"media_details":{"video_stream":{"width":3840, "height":2160, "fps":"23.976"}},
		"picture_quality":true, "picture_quality_available":true,
		"shown_picture":{"size":[2560, 1440], "for_3d":true}, "output_fps":71,
		"has_video":true,"title":"海的尽头 · Beyond the Sea","playing":true,"playback_state":"playing","source_uri":"file:///movie.mp4","position_ms":924000,"duration_ms":7200000,"geometry":0,"audio_available":true,"volume":80,"whisper_available":true,"file_volume_step":50,"audio_whisper":1,"system_volume":true,"capabilities_available":true,"layer_available":true,"grade_on_layer":true,"alpha_fps":30,"playback_speed":1.0,"source_size":"3840 × 2160","codec":"hevc","capture":{"available":true,"ready":true},"watch_available":true,"hand_lock_available":true,"bookmark_ready":true,"bookmarks":[{"position_ms":288000,"id":"k","label":"日落"}]}
var output := ProjectSettings.globalize_path("res://../../build/second_ui")
var view := SubViewport.new()
var camera := Camera3D.new()
var library := Library.new()
var platform := Fake.FakePlatform.new()
var book := Catalog.new()
var reference := {}
func _initialize() -> void:
	start.call_deferred()

func settle():
	for i in 4:
		await process_frame
		await RenderingServer.frame_post_draw

func grab(file: String):
	await settle()
	var img := view.get_texture().get_image()
	if img.save_png(output.path_join(file+".png")) != OK: push_error("Cannot save " + file)
	if "-classic-" in file:
		reference[file.replace("-classic-", "-")] = img
	elif "-modern-" in file:
		var key := file.replace("-modern-", "-")
		var pair := Image.create(img.get_width() * 2, img.get_height(), false, img.get_format())
		pair.blit_rect(reference[key], Rect2i(Vector2i.ZERO, img.get_size()), Vector2i.ZERO)
		pair.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(img.get_width(), 0))
		if pair.save_png(output.path_join(key + "-comparison.png")) != OK: push_error("Cannot save " + key)
		reference.erase(key)
		var before := output.path_join("first-trial/" + file + ".png")
		if FileAccess.file_exists(before):
			var previous := Image.load_from_file(before)
			previous.convert(img.get_format())
			pair.blit_rect(previous, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i.ZERO)
			if pair.save_png(output.path_join(key + "-revision.png")) != OK: push_error("Cannot save revision " + key)
	print("Saved ",file)

func demo_pictures() -> Array:
	var zip := ZIPReader.new()
	zip.open("res://data/experience.dat")
	var ceramic := Image.new()
	ceramic.load_jpg_from_buffer(zip.read_file("thumbnails/pottery-studio.jpg"))
	ceramic.generate_mipmaps()
	var plants := Image.new()
	plants.load_jpg_from_buffer(zip.read_file("thumbnails/greenhouse-after-rain.jpg"))
	plants.generate_mipmaps()
	zip.close()
	return [load("res://backgrounds/previews/belfast.jpg"), ImageTexture.create_from_image(ceramic),
		ImageTexture.create_from_image(plants),null,load("res://backgrounds/previews/magic_cottage.jpg"),null,
		load("res://environments/magic_cottage/skins/starship/preview.jpg"),load("res://environments/magic_cottage/skins/snow_cabin/preview.jpg")]

func start() -> void:
	I18n.use("zh")
	DirAccess.make_dir_recursive_absolute(output)
	view.size = Vector2i(1580, 1060)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(camera)
	library.catalog = book
	library.settings_provider = func(): return {ThemeColors.KEY: ThemeColors.current}
	camera.add_child(library)
	while library.experience.preparing(): await process_frame
	library.set_process(false)
	library.attach_platform(platform)
	library.toggle()
	library.device_status.clock_provider = func(): return {"hour":20, "minute":18}
	ThemeColors.set_custom({"background":"40192a", "accent":"ffb060", "text":"auto"})
	var covers := demo_pictures()
	for palette in ["ocean", "custom", "defaults"]:
		if palette != "defaults": ThemeColors.use(palette)
		camera.fov = 58
		library.visible = true
		await settle()
		for layout in ["classic", "modern"]:
			library.ui_prefs.layout = layout
			library.scale = Vector3.ONE * library.ui_prefs.size_factor(true)
			if palette == "defaults": library.ui_prefs.apply_theme(ConfigFile.new())
			library.section = Library.Section.RECENT
			library.load_view_mode("grid")
			for language in (["zh", "zh_Hant", "en", "ja"] if palette == "defaults" else ["zh"]):
				I18n.use(language)
				library.collections.switch_tab(Library.Collections.GUIDE)
				await grab(palette + "-" + layout + "-guide-" + language)
				library._activate(Library.StartPage.OPEN)
				await grab(palette + "-" + layout + "-sources-" + language)
			I18n.use("zh")
			library.collections.switch_tab(0)
			library.refresh()
			await settle()
			var n := 0
			for b in library._buttons:
				if not b.has("thumbnail_area"): continue
				var picture: Variant = covers[n % covers.size()]
				n += 1
				if not picture: continue
				library._set_thumbnail(b.thumbnail_area, picture)
				b.thumbnail_placeholder.visible = false
			library.device_status.refresh(true)
			await grab(palette + "-" + layout + "-home")
			library.section = Library.Section.LOCAL
			library._load_section()
			await settle()
			library.refresh()
			await grab(palette + "-" + layout + "-files")
			if palette == "defaults":
				var stack := library._local_stack
				var entries := library._local_entries
				library._local_stack = [{"id":"/Music", "title":"Music"}]
				library._local_entries = [{"kind":"audio", "uri":"file:///Music/song.mp3", "title":"song.mp3"}]
				library.directory_music.report = {"label":"Evening", "added":3, "existing":1, "failed":2}
				library.refresh()
				await grab(palette + "-" + layout + "-folder")
				library.directory_music.report = {}
				library._local_stack.append({"id":"/Music/Concert", "title":"音乐现场与巡演精选 · Live concerts and recordings"})
				library._local_stack.append({"id":"/Music/Concert/Acoustic", "title":"不插电现场录音 · Acoustic sessions 2026"})
				library.refresh()
				await grab(palette + "-" + layout + "-long-path")
				library._local_stack = stack
				library._local_entries = entries
				await pages(palette + "-" + layout)
			library.section = Library.Section.SETTINGS
			library.tab = Library.VIDEO_TAB
			library.settings_page = "matching"
			library.refresh()
			await grab(palette + "-" + layout + "-matching")
			library.settings_page = "listening"
			var previous := library.settings_provider
			library.settings_provider = func(): return {"subtitle_defaults": listening_state()}
			for language in (["zh", "zh_Hant", "en", "ja"] if palette == "defaults" else ["zh"]):
				I18n.use(language)
				library.refresh()
				await grab(palette + "-" + layout + "-listening-" + language)
				if language == "zh":
					library.choices.opened = "listening_auto_start"
					library.refresh()
					await grab(palette + "-" + layout + "-listening-options")
					library.choices.reset()
			I18n.use("zh")
			library.settings_provider = previous
			library.scroll = 0
		library.section = Library.Section.SETTINGS
		library.tab = Library.DISPLAY_TAB
		library.refresh()
		await grab(palette + "-layout")
		library.visible = false
		await player(palette)
		if palette == "defaults":
			await photo()
			await puzzle()
			await attached()
	view.free()
	platform.free()
	await process_frame
	quit()

## A file picker, a form with its own keys and the same form over the system keyboard.
func pages(prefix: String) -> void:
	library.begin_film_picker()
	await settle()
	library.refresh()
	await grab(prefix + "-picker")
	library.finish_film_picker()
	library.section = Library.Section.MEDIA_SERVER
	for language in ["zh", "ja"]:
		I18n.use(language)
		for system_keys in [false, true]:
			library.account_panel.kind = "server"
			library.account_panel.start("server", "emby")
			library.account_panel.system_keyboard = system_keys
			library.refresh()
			await grab(prefix + "-form-" + ("system-" if system_keys else "") + language)
			library.account_panel.close()
	I18n.use("zh")
	library._activate(Library.NAV_BASE + Library.Section.LOCAL)

func player(palette: String) -> void:
	var p := Player.new()
	camera.add_child(p)
	var state := video_state()
	p.state_provider = func(): return state
	p.favorite_provider = func(): return {"enabled":true}
	p.set_process(false)
	p.toggle()
	p.device_status.clock_provider = func(): return {"hour":20, "minute":18}
	p.position = Vector3(0, -0.04, -1.5)
	for layout in ["classic", "modern"]:
		camera.fov = 39
		p.ui_prefs.layout = layout
		p.scale = Vector3.ONE * p.ui_prefs.size_factor(false)
		if palette == "defaults": p.ui_prefs.apply_theme(ConfigFile.new())
		p._reset_navigation()
		p.refresh()
		p.device_status.refresh(true)
		await grab(palette + "-" + layout + "-video")
		state.mode_match = "Recheck current video"
		camera.fov = 46
		p._activate(p.MODE)
		await grab(palette + "-" + layout + "-mode-match")
		p._activate(p.MODE)
		camera.fov = 39
		state.erase("mode_match")
		p._activate(109)
		await grab(palette + "-" + layout + "-volume")
		p.navigate_back()
		if palette == "defaults":
			var plain := state.merged({"bookmarks":[], "media_details":{"video_stream":{"width":1920,"height":1080,"fps":23.976}},
				"shown_picture":{"size":[3840,2160],"upscaled":true}}, true)
			p.state_provider = func(): return plain
			p.refresh()
			await grab(palette + "-" + layout + "-video-output")
			var aim := p.to_global(Vector3(0.18, p._progress.position.y, 0.4))
			p.update_pointer("right_hand", aim, -p.global_basis.z.normalized(), true)
			await grab(palette + "-" + layout + "-video-hover")
			p.update_pointer("right_hand", aim, -p.global_basis.z.normalized(), false)
			plain.picture_quality = false
			p.refresh_values()
			await grab(palette + "-" + layout + "-video-off")
			plain.picture_quality = true
			plain.timeline_points = [{"position_ms":0,"title":"第二章 · 远航"}]
			p.refresh()
			await grab(palette + "-" + layout + "-video-chapter")
			camera.fov = 64
			p.position.y = -0.44
			var web := video_state().merged({"source_uri":"webvideo://capture/fixture", "picture_quality_supported":true,
				"picture_source":"last", "picture_inherit_available":true, "reuse_last_picture":true,
				"picture_interpolation":true, "picture_sharpness":50.0}, true)
			p.state_provider = func(): return web
			p.refresh()
			p._open_picture_controls()
			await grab(palette + "-" + layout + "-web-picture")
			p._reset_navigation()
			var immersive := video_state().merged({"geometry":1, "stereo":true, "recenter_with_head":true}, true)
			p.state_provider = func(): return immersive
			p._activate(p.SCREEN_SETTINGS)
			p._activate(p.VR_RECENTER_GROUP)
			await grab(palette + "-" + layout + "-recenter")
			p._reset_navigation()
			p.state_provider = stereo_state
			p.section = 1
			p._adjustment = "stereo_view"
			p.refresh()
			await grab(palette + "-" + layout + "-stereo-size")
			p._reset_navigation()
			p.state_provider = listening_state
			p._subtitle_open = true
			p._set_subtitle_detail("listening")
			p.refresh()
			await grab(palette + "-" + layout + "-live-captions")
			var subtitles := video_state().merged({"subtitle_options": [{"id": 1, "title": "English", "codec": "subrip"}],
				"subtitle_track": 1, "subtitle_delay": -60.0}, true)
			p.state_provider = func(): return subtitles
			p._set_subtitle_detail("appearance")
			p.refresh()
			await grab(palette + "-" + layout + "-subtitle-sync")
			p._reset_navigation()
			p.position.y = -0.04
			p.state_provider = func(): return state
			p.refresh()
		camera.fov = 53
		p.position.y = -0.38
		p.state_provider = danmaku_state
		p.refresh()
		if layout == "modern": p._activate(p.MORE)
		p._activate(p.DANMAKU_OPEN)
		for language in (["zh", "zh_Hant", "en", "ja"] if palette == "defaults" else ["zh"]):
			I18n.use(language)
			p.choices.reset()
			p.refresh()
			await grab(palette + "-" + layout + "-danmaku-" + language)
			p.choices.opened = "danmaku_ring_position"
			p.refresh()
			await grab(palette + "-" + layout + "-danmaku-options-" + language)
		I18n.use("zh")
		p.choices.reset()
		var comments := preload("res://scripts/bilibili_danmaku.gd").new()
		comments.api.store = "user://render_danmaku.cfg"
		root.add_child(comments)
		comments.eligible = true
		comments.api.address = "https://example.org/user"
		comments.api.automatic = true
		comments.api.begin({"name":"Sample.S02E03.mkv"}, "file:///Sample.S02E03.mkv")
		p.danmaku_panel.player = comments
		var film := danmaku_state()
		film.danmaku.merge({"api":true, "automatic":true}, true)
		p.state_provider = func(): return film
		p.refresh()
		await grab(palette + "-" + layout + "-danmaku-api-switch")
		# Already here, so the page asks no server.
		comments.api.shows = preload("res://scripts/danmaku_api.gd").pack_shows({"animes": [{"animeTitle": "Sample Season 2(2024)【TV】from tencent", "episodes": range(1, 13).map(func(index): return {"episodeId": index, "episodeTitle": "第%d集" % index})}]}).shows
		p._activate(p.danmaku_panel.CHANGE)
		await grab(palette + "-" + layout + "-danmaku-source")
		p._reset_navigation()
		p.danmaku_panel.player = null
		comments.free()
		I18n.use("zh")
		p._reset_navigation()
		p._forget_recent()
		p.state_provider = func(): return state
		p.position.y = -0.04
	camera.fov = 53
	p.position.y = -0.38
	state.merge(extra_actions(), true)
	p.refresh()
	await grab(palette + "-before-recent")
	p._activate(p.MORE)
	await grab(palette + "-more")
	p._activate(p.DANMAKU_OPEN)
	await grab(palette + "-danmaku")
	p._activate(p.DANMAKU_OPEN)
	await grab(palette + "-music-danmaku")
	p.music_quick.expanded = true
	p.refresh_music_quick_controls()
	await grab(palette + "-music-hover")
	p.music_quick.reset()
	p._reset_navigation()
	p._activate(p.MORE)
	p.position.y = 0
	p._activate(p.EDIT)
	await grab(palette + "-editor-start")
	p._activate(p.BarEditor.SLOT + 2)
	await grab(palette + "-editor")
	p.navigate_back()
	p.position = Vector3(-0.58, 0, -1.8)
	p._layout_eye = p.to_local(camera.global_position)
	p._activate(11)
	await grab(palette + "-settings")
	p._activate(p.SCREEN_SETTINGS)
	await grab(palette + "-screen")
	p._reset_navigation()
	p.position = Vector3(0, -0.36, -1.7)
	p._layout_eye = null
	state.title = "Beyond the Sea · A much longer title to check truncation and the status icons · Chapter 001.mkv"
	state.alpha_requested = true
	state.alpha_enabled = false
	p.ui_prefs.toolbar = ["", "", "", "", "", "", "", ""]
	state.capture = {"available":true, "recording":true, "duration_ms":63100}
	p.refresh()
	await grab(palette + "-recording")
	state.capture = {"available":true, "ready":true}
	p.refresh()
	p._activate(p.MORE)
	await grab(palette + "-all-actions")
	p.free()

func photo() -> void:
	var p := PhotoHost.new()
	camera.add_child(p)
	p.state_provider = photo_state
	p.favorite_provider = func(): return {"enabled":true}
	p.set_process(false)
	p.toggle()
	p.device_status.clock_provider = func(): return {"hour":20, "minute":18}
	p.position = Vector3(0, -0.04, -1.5)
	for layout in ["classic", "modern"]:
		camera.fov = 39
		p.ui_prefs.layout = layout
		p.scale = Vector3.ONE * p.ui_prefs.size_factor(false)
		p.ui_prefs.apply_theme(ConfigFile.new())
		p._reset_navigation()
		p.refresh()
		p.device_status.refresh(true)
		await grab("defaults-" + layout + "-photo")
		p.position.y = -0.265
		camera.fov = 46
		p._activate(p.PHOTO_LAYOUT)
		await grab("defaults-" + layout + "-photo-layout")
		p._reset_navigation()
		p.state_provider = magazine_state
		p.refresh()
		p._activate(p.MODE)
		await grab("defaults-" + layout + "-magazine-sbs")
		p.state_provider = photo_state
		p.position.y = -0.04
	p.free()

func puzzle() -> void:
	for layout in ["classic", "modern"]:
		library.ui_prefs.layout = layout
		library.ui_prefs.apply_theme(ConfigFile.new())
		var panel := preload("res://scripts/modern_ui/puzzle.gd").new() if layout == "modern" else preload("res://scripts/puzzle/puzzle_panel.gd").new()
		camera.add_child(panel)
		panel.position.z = -1.5
		camera.fov = 28
		panel.mode = "setup"
		panel.can_start = true
		panel.visible = true
		panel.refresh()
		await grab("defaults-" + layout + "-puzzle")
		panel.mode = "hub"
		panel.records = [puzzle_record()]
		panel.deleting = "x"
		panel.refresh()
		await grab("defaults-" + layout + "-puzzle-delete")
		panel.free()

func attached() -> void:
	var p := Player.new()
	camera.add_child(p)
	p.ui_prefs = library.ui_prefs
	p.state_provider = video_state
	p.position = Vector3(0, -0.82, -1.95)
	p.visible = true
	p.set_process(false)
	p.refresh()
	p.device_status.clock_provider = func(): return {"hour":20, "minute":18}
	p.expanded_library = library
	library.reparent(p, false)
	library.scale = Vector3.ONE
	library.section = Library.Section.RECENT
	library.visible = true
	camera.fov = 65
	for layout in ["classic", "modern"]:
		p.ui_prefs.layout = layout
		p.scale = Vector3.ONE * p.ui_prefs.size_factor(false)
		p.ui_prefs.apply_theme(ConfigFile.new())
		p.refresh()
		for compact in [true, false]:
			library.playback_expanded = not compact
			library.set_compact(compact)
			library.refresh()
			await grab("defaults-" + layout + ("-compact" if compact else "-expanded"))
	library.reparent(camera, false)
	p.free()
