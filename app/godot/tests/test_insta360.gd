extends SceneTree
## Insta360 originals (2026-12-23): opened as one 360 picture, the stabilization switch, and what steps
## aside while the backend draws the panorama.
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/modern_ui/player.gd")
const Fixtures := preload("res://tests/test_file_mode_memory.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Naming := preload("res://scripts/media_naming.gd")
const Errors := preload("res://scripts/playback_errors.gd")
const Info := preload("res://scripts/media_info_page.gd")
const Facts := preload("res://scripts/media_facts.gd")
const I18n := preload("res://scripts/i18n.gd")
const FULL: int = preload("res://scripts/video_geometry.gd").Geometry.EQUIRECT_360
const FILM := "VID_20010102_120000_00_054.insv"
var checks := 0
var failures: Array[String] = []

class Widths extends RefCounted:
	var ordinary := -1
	var panorama := -1
	func set_mpv_output_width(width: int) -> void: ordinary = width
	func set_mpv_insv_output_width(width: int) -> void: panorama = width

class Host extends Fixtures.Host:
	var steady: Array = []
	func set_mpv_insv_steady(enabled: bool) -> void: steady.append(enabled)
	func set_layer_picture_quality(_enabled: bool) -> void: pass
	func enhance_frame_texture() -> void: pass
	func enhance_layer_texture() -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func tap(menu: Node, target: int) -> void:
	for button in menu._buttons:
		if button.target != target: continue
		var eye: Vector3 = button.node.to_global(Vector3(0, 0, 0.3))
		var ray: Vector3 = -button.node.global_basis.z
		check(menu.press_pointer("right_hand", eye, ray, true), "Press control " + str(target))
		menu.release_pointer("right_hand", eye, ray, true)
		return
	check(false, "Missing control " + str(target))

## The switch only carries the state it changes to.
func choose(menu: Node, value: bool) -> void:
	for id in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[id]
		if item.get("key") == "insta360_steady" and item.value == value:
			tap(menu, id)
			return
	check(false, "Missing stabilization choice " + str(value))

func offered(menu: Node) -> bool:
	return menu.choices.targets.values().any(func(item): return item.get("key") == "insta360_steady")

func _initialize() -> void: _run.call_deferred()

func _names() -> void:
	var full := FULL
	for file in [FILM, "LRV_20010102_120000_01_054.LRV", "trip_180_LR.insv", "CAM_20200101120000_0001_D.OSV"]:
		check(Naming.from_name(file) == {"geometry": full, "stereo": false}, "One 360 picture: " + file)
	var chosen := Naming.complete(Naming.from_name(FILM), 7680, 3840, {}, FILM)
	check(chosen.geometry == full and not chosen.stereo, "A 2:1 panorama is not taken for VR180 side by side")
	check(Naming.insta360("smb://1/a/" + FILM) and Naming.insta360("http://h/a.insv?x=b.mp4") and not Naming.insta360("a.insv.mp4"), "Only by extension")
	check(not Naming.from_name("insv_LR_180.mp4").is_empty() and Naming.from_name("insv_LR_180.mp4").stereo, "Other names unchanged")

func _texts() -> void:
	I18n.use("zh")
	for reason in ["insv_unsupported", "insv_one_lens", "insv_decoder", "osv_unsupported", "osv_decoder"]:
		var text := I18n.t(Errors.message({"code": "MPV_OPEN_FAILED", "reason": reason}))
		check(not text.is_empty() and text != Errors.REASONS[reason] and text == I18n.t(Errors.REASONS[reason]), "Named reason: " + reason)
	check(I18n.t(Video.INSTA360_PREVIEW_NOTICE) != Video.INSTA360_PREVIEW_NOTICE, "Preview notice translated")
	check(I18n.t(Video.INSTA360_LENS_NOTICE) != Video.INSTA360_LENS_NOTICE, "Missing lens notice translated")

## Every headset draws a panorama at the lenses' detail; only a size the user chose lowers it.
func _widths() -> void:
	var main := Main.new()
	var plugin := Widths.new()
	main.low_end_gpu = true
	for memory in [0, 1]:
		main.settings.set_value("video", "memory_mode", memory)
		main.settings.set_value("video", "output_width", -1)
		main._apply_memory_mode(plugin)
		check(plugin.ordinary == 4096 and plugin.panorama == 0, "Automatic size on a slower headset, memory mode " + str(memory))
		main.settings.set_value("video", "output_width", 4096)
		main._apply_memory_mode(plugin)
		check(plugin.ordinary == 4096 and plugin.panorama == 4096, "A chosen size holds for both")
	main.free()

func _sizes() -> void:
	var details := {"video_stream": {"width": 3840, "height": 3840, "fps": 29.97}, "container_fps": "29.97"}
	var format := {"width": 5120, "height": 2560, "insv": true, "source_width": 7680, "source_height": 3840}
	var named: Dictionary = Info.video_format({"media_details": details, "media_format": format})
	check(named.width == 7680 and named.height == 3840, "The info page names the panorama")
	var facts := Facts.from_playback(details, format)
	check(facts.width == 7680 and facts.height == 3840, "The list row names the panorama")
	format.erase("insv")
	check(Info.video_format({"media_details": details, "media_format": format}).width == 3840 and Facts.from_playback(details, format).width == 3840,
		"An ordinary file keeps its track's size")

func _run() -> void:
	_widths()
	_names(); _texts(); _sizes()
	Privacy.configure(Privacy.NONE)
	Privacy.configure_file_settings(Privacy.ALL)
	var path := ProjectSettings.globalize_path("res://../../build/output/insta360/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(path)
	var head := Camera3D.new()
	root.add_child(head)
	head.position = Vector3(0, 1.6, 0)
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	var host := Host.new()
	video.platform = host
	video.history_enabled = false
	video.mode_memory = Memory.new(path)
	video.recent_files.directory = path.path_join("recent")
	video.bookmark_store.directory = path.path_join("bookmarks")
	video.view_camera = head
	var main := Main.new()
	main.video = video
	main.display.preview = true
	main.settings_path = path.path_join("settings.cfg")
	var menu := Menu.new()
	menu.ui_prefs.layout = "modern" if OS.get_cmdline_user_args().has("modern") else "classic"
	root.add_child(menu)
	menu.set_process(false)
	main.player_menu = menu
	main.video_menu = menu
	menu.state_provider = main._menu_state
	menu.setting_requested.connect(main._on_player_setting)
	menu.action_requested.connect(main._on_menu_action)
	check(video.insta360_steady, "Stabilization starts on")
	check(video.open_local("file:///sdcard/DCIM/" + FILM, FILM), "Open an original")
	check(video.geometry == FULL and not video.stereo_sbs and not video.top_bottom, "Opens as 360, one picture")
	check(host.steady == [true], "The backend is told before opening")
	check(video.insta360_recording(), "Known by name before the first frame")
	video.picture_quality = true
	check(not video.picture_quality_available() and video.picture_quality_blocker() == "source", "Picture quality mode steps aside")
	video._layer_alpha_allowed = true
	check(not video._layer_alpha(), "Alpha uses the eye buffers")
	menu.toggle()
	main._place_menu(menu, true)
	menu._activate(Menu.SCREEN_SETTINGS)
	check(not offered(menu), "No switch for a recording without attitude")
	video.media.format.merge({"insv": true, "insv_steady": true}, true)
	menu.refresh()
	check(offered(menu), "Stabilization is on the screen page itself")
	choose(menu, false)
	check(not video.insta360_steady and host.steady == [true, false], "Switching off reaches the backend at once")
	check(main.settings.get_value("video", "insta360_steady", true) == false, "The choice is kept")
	choose(menu, true)
	check(video.insta360_steady and host.steady == [true, false, true], "Switching on again")
	check(not video.captures.ready() and not video.captures.loop_available(), "Screenshots and clips would save the raw lenses")
	menu.dismiss()
	check(video.open_local("file:///sdcard/Movies/plain_360.mp4", "plain_360.mp4"), "Open another film")
	check(not video.insta360_recording(), "The next file is ordinary again")
	menu.toggle()
	menu._activate(Menu.SCREEN_SETTINGS)
	check(not offered(menu), "Its settings show no switch")
	print("insta360 checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	main.free()
	quit(0 if failures.is_empty() else 1)
