extends SceneTree

const Menu := preload("res://scripts/player_menu.gd")
const Recent := preload("res://scripts/recent_menu.gd")
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
const Library := preload("res://scripts/library_menu.gd")
var checks := 0
var failures: Array[String] = []

class InputMain extends "res://scripts/main.gd":
	var test_rays := {}
	func _ray(hand: String) -> Variant: return test_rays.get(hand)

class RecentStub extends "res://scripts/recent_menu.gd":
	var web_browser := preload("res://scripts/web_browser_panel.gd").new(self)
	# Read by controller diagnostics, as on the real library.
	var section := 0
	var tab := 0
	func refresh_alpha_sizes() -> void: pass
	func checkpoint_browse() -> void: pass

class Host extends RefCounted:
	var calls: Array = []
	var revision_id := 0 # Busy by default; feedback tests also exercise accepted revisions.
	func mpv_supported() -> bool: return true
	func open_mpv_video(uri: String, start: int, stereo: bool, profile: String, alpha: bool, _vulkan: bool, _depth: bool = false, _top_bottom: bool = false, _exact: bool = false) -> int:
		calls.append(["open", uri, start, stereo, profile, alpha])
		return 7
	func close_mpv_video(id: int) -> void: calls.append(["close", id])
	var frame_sequential_next := false
	func set_mpv_frame_sequential(enabled: bool) -> void: frame_sequential_next = enabled
	func set_mpv_playing(id: int, playing: bool) -> void: calls.append(["play", id, playing])
	func revise_mpv_video(id: int, stereo: bool, alpha: bool, profile: String, position: int, _depth: bool = false, _top_bottom: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		calls.append(["revise", id, stereo, alpha, profile, position])
		return revision_id
	func set_mpv_audio(id: int, track: int, volume: float, muted: bool) -> bool:
		calls.append(["audio", id, track, volume, muted])
		return true
	func set_mpv_subtitle(id: int, track: int) -> bool:
		calls.append(["subtitle", id, track])
		return true
	func set_depth_text_protection(enabled: bool) -> void: calls.append(["text_protection", enabled])
	func set_mpv_depth_view(id: int, shift: float, convergence: float) -> bool:
		calls.append(["depth_view", id, shift, convergence])
		return true
	func pick_local_video() -> int:
		calls.append(["pick"])
		return 20
	func cancel_local_video_pick(id: int) -> void: calls.append(["cancel_pick", id])

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _check_video_queue() -> void:
	var library := Library.new()
	library.rows = [{"uri": "smb://host/a.mp4", "title": "A", "kind": "video"},
		{"uri": "smb://host/p.jpg", "title": "Photo", "kind": "image"},
		{"folder": "subfolder", "title": "Folder"},
		{"uri": "cloud://folder", "title": "Container", "container": true},
		{"uri": "cloud://b.mp4", "title": "B", "kind": "video"}]
	var queue := library.video_queue()
	check(queue.map(func(item): return item.uri) == ["smb://host/a.mp4", "cloud://b.mp4"], "Video queue preserves browse order and excludes photos, folders and containers")
	library.rows.reverse()
	check(queue[0].uri == "smb://host/a.mp4", "Browsing later cannot reorder the captured playback queue")
	library.section = Library.Section.MEDIA_SERVER
	library.server_browser.entries = [{"uri": "medialib://server/scene/1", "title": "Scene", "basename": "movie_180_sbs.mp4"}]
	queue = library.video_queue()
	library.server_browser.entries[0].basename = "changed.mp4"
	check(queue.size() == 1 and queue[0].metadata.basename == "movie_180_sbs.mp4", "Server queue keeps a copy of naming metadata even when details are displayed")
	library.free()

func press_at(menu: Node3D, x: float, y: float, hand: String = "right_hand") -> bool:
	return menu.press_pointer(hand, menu.to_global(Vector3(x, y, 1)), -menu.global_basis.z, true)

func click(menu: Node3D, target: int, hand: String = "right_hand") -> bool:
	for button in menu._buttons:
		if button.target == target:
			var centre: Vector2 = button.rect.get_center()
			var ray := menu.to_global(Vector3(centre.x, centre.y, 1))
			var result: bool = menu.press_pointer(hand, ray, -menu.global_basis.z, true)
			if menu is Menu and (menu._subtitle_ids.has(target) or menu._audio_ids.has(target)): menu.release_pointer(hand, ray, -menu.global_basis.z, true)
			return result
	return false

func double_click(menu: Node3D, target: int, hand: String = "right_hand") -> bool:
	menu._icon_tap.clear()
	if not click(menu, target, hand): return false
	menu.release_pointer(hand, Vector3.ZERO, Vector3.ZERO, true)
	var result := click(menu, target, hand)
	menu.release_pointer(hand, Vector3.ZERO, Vector3.ZERO, true)
	return result

func choose_depth(menu: Node3D, fraction: float) -> bool:
	if not menu._depth_open and not click(menu, 112): return false
	var point: Vector3 = menu.to_global(Vector3(Menu.DEPTH_X, lerpf(Menu.DEPTH_SPAN.x, Menu.DEPTH_SPAN.y, fraction), 1))
	var result: bool = menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
	return result

## Battery and clock pill: text, 12/24 h, low and charging states, no battery on desktop.
func _check_device_status() -> void:
	var I18n := preload("res://scripts/i18n.gd")
	var status := {"level": 85, "charging": false, "clock24": true}
	var pill := preload("res://scripts/device_status.gd").new()
	pill.status_provider = func() -> Dictionary: return status
	var samples: Array[int] = []
	pill.clock_provider = func() -> Dictionary:
		samples.append(1)
		return {"hour": 13, "minute": 5}
	root.add_child(pill)
	var initial := samples.size()
	pill._polled_ms = Time.get_ticks_msec()
	for frame in 5: pill._process(.014)
	check(samples.size() == initial, "Status pill: no sampling between polls")
	pill._polled_ms -= pill.POLL_MS
	pill._process(.014)
	check(samples.size() == initial + 1, "Status pill: sample the clock at the next battery poll")
	check(pill.text_snapshot() == "85%   13:05" and pill._battery.visible and not pill._bolt.visible, "Status pill: battery and 24 h clock")
	status["level"] = 19
	pill.refresh(true)
	check(pill._battery.material_override.albedo_color == pill.LOW_COLOR and pill._fill.material_override.get_shader_parameter("surface_color") == pill.LOW_COLOR, "Status pill: below 20 percent and not charging shows red outline and fill")
	status["level"] = 20
	pill.refresh(true)
	check(pill._battery.material_override.albedo_color != pill.LOW_COLOR and pill._fill.material_override.get_shader_parameter("surface_color") != pill.LOW_COLOR, "Status pill: exactly 20 percent is not low battery")
	status.clear()
	status.merge({"level": 12, "charging": false, "clock24": false})
	pill.refresh(true)
	check(pill.text_snapshot() == "12%   1:05 PM" and pill._battery.material_override.albedo_color == pill.LOW_COLOR, "Status pill: 12 h clock, low battery red")
	check(is_equal_approx(pill._fill.mesh.size.y, pill.ICON * 15.0 / 24 * 0.12), "Status pill: fill follows level")
	status.clear()
	status.merge({"level": 12, "charging": true, "clock24": false})
	pill.refresh(true)
	check(pill._bolt.visible and pill._battery.material_override.albedo_color != pill.LOW_COLOR, "Status pill: charging shows bolt, not red")
	check(pill._bolt.material_override.albedo_color == pill.Menu.ACCENT and pill._battery.material_override.albedo_color == pill.Menu.ACCENT, "Status pill: charging tints bolt and battery green")
	# Power-only changes must redraw even when the percentage and clock are unchanged.
	status.merge({"charging": false, "plugged": true}, true)
	pill._polled_ms = Time.get_ticks_msec() - pill.POLL_MS
	pill.refresh()
	check(pill._bolt.visible and pill._bolt.material_override.albedo_color == pill.POWER_COLOR and pill._battery.material_override.albedo_color == pill.LOW_COLOR, "Status pill: connected but discharging shows amber power, keeps low warning")
	status["plugged"] = false
	pill._polled_ms = Time.get_ticks_msec() - pill.POLL_MS
	pill.refresh()
	check(not pill._bolt.visible, "Status pill: unplugging removes bolt without a clock or percentage change")
	status.merge({"level": 0, "charging": true, "plugged": true}, true)
	pill.refresh(true)
	check(pill._bolt.visible and not pill._fill.visible, "Status pill: zero percent still shows charging")
	status["level"] = 12
	pill.refresh(true)
	I18n.use("zh")
	pill.refresh(true)
	check(pill.text_snapshot() == "12%   下午 1:05", "Status pill: Chinese 12 h clock")
	I18n.use("en")
	status.clear()
	pill.refresh(true)
	check(pill.text_snapshot() == "13:05" and not pill._battery.visible and not pill._bolt.visible, "Status pill: clock only without a battery source")
	var brand_nodes := pill.get_child_count()
	for language in preload("res://scripts/i18n.gd").ids():
		I18n.use(language)
		for level in [100, 9, -1]:
			status.merge({"level": level, "charging": level == 100, "clock24": false}, true)
			pill.refresh(true)
			check(is_equal_approx(pill._pill.mesh.size.x, pill.WIDTH) and is_equal_approx(pill._pill.mesh.size.y, pill.Menu.FOOTER_DIAMETER), "Branded footer fits fixed equal-height slot: " + language + str(level))
			check(pill._label.position.y < 0 and pill._wordmark.position.y > 0 and pill.get_child_count() == brand_nodes, "Status refresh preserves both rows without duplicating brand: " + language + str(level))
			var right: float = pill._label.position.x + pill.Menu.text_width(pill.text_snapshot(), pill.FONT_SIZE)
			check(right <= pill._pill.mesh.size.x * 0.5 - 0.012, "Longest status keeps right inset: " + language + str(level))
	I18n.use("en")
	pill.free()

func setting_click(menu: Node3D, target: int) -> bool:
	for button in menu._buttons:
		if button.target == target:
			var centre: Vector2 = button.rect.get_center()
			var point := menu.to_global(Vector3(centre.x, centre.y, 1))
			if not menu.press_pointer("right_hand", point, -menu.global_basis.z, true): return false
			menu.release_pointer("right_hand", point, -menu.global_basis.z, true)
			return true
	return false

func choose_setting(menu: Node3D, key: String, value: Variant) -> bool:
	if key == "audio_track":
		for target in menu._audio_ids:
			if menu._audio_ids[target] == value: return click(menu, target)
		return false

	for target in menu.choices.sliders:
		if menu.choices.targets[target].key != key: continue
		var slider: Dictionary = menu.choices.sliders[target]
		var local: Vector3 = menu.to_local(slider.node.global_position)
		local.x += slider.left + slider.width * inverse_lerp(slider.span.x, slider.span.y, float(value))
		local.z = 1
		var origin: Vector3 = menu.to_global(local)
		menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
		menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
		return true
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.get("kind") == "open" and item.get("key") == key:
			if not setting_click(menu, target): return false
			break
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.get("kind") == "choose" and item.get("key") == key and menu.choices.same(item.value, value): return setting_click(menu, target)
	return false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en") # text checks are written in English
	_check_video_queue()
	var directory := ProjectSettings.globalize_path("res://../../build/output/player-menu-host/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	var host := Host.new()
	var video := Video.new()
	video.bookmark_store = preload("res://scripts/bookmark_store.gd").new(directory.path_join("bookmarks"))
	video.mode_memory = Memory.new(directory.path_join("modes"))
	video.recent_files = Catalog.new(directory.path_join("recent"))
	root.add_child(video)
	video.set_process(false)
	video.platform = host
	var main := InputMain.new()
	main.settings_path = directory.path_join("settings.cfg")
	main.video = video
	video.mode_lock_changed.connect(main._on_mode_lock_changed.bind("video"))
	var menu := Menu.new()
	menu.state_provider = main._menu_state
	menu.action_requested.connect(main._on_menu_action)
	menu.setting_requested.connect(main._on_player_setting)
	menu.adjustment_requested.connect(main._on_playback_adjustment)
	menu.adjustment_committed.connect(main._save_playback_adjustments)
	menu.recent_requested.connect(main._show_recent_menu)
	menu.seek_requested.connect(main._on_menu_seek)
	menu.volume_requested.connect(main._on_menu_volume)
	menu.subtitle_requested.connect(video.set_subtitle_track)
	menu.depth_strength_requested.connect(main._on_depth_strength.bind(false))
	menu.depth_strength_committed.connect(main._save_depth_strength)
	root.add_child(menu)
	menu.set_process(false)
	main.player_menu = menu
	var recent := RecentStub.new()
	recent.catalog = video.recent_files
	recent.player_requested.connect(main._show_player_menu)
	root.add_child(recent)
	main.recent_menu = recent
	menu.toggle()
	check(not click(menu, 102) and not click(menu, 104) and not click(menu, 112) and host.calls.is_empty(), "No-video play and both effects disabled, no native side effect")
	check(click(menu, 100) and recent.visible and not menu.visible, "Pointer recent button opens one menu")
	check(click(recent, Recent.PLAYER) and menu.visible and not recent.visible, "Pointer Player returns from recent menu")
	check(click(menu, 100) and not menu.visible and recent.visible, "Pointer open video shows the in-headset library")
	recent.dismiss()
	video.open_local("file:///menu.mp4", "测试电影 😀", 0, false)
	video._waiting_first = false
	video.media.state = "playing"
	video.media.format = {"width": 3840, "height": 1920}
	video.media.playback = {"details": {"codec": "hevc", "audio_tracks": [{"id": 1}, {"id": 2}], "audio_track_id": "1",
		"subtitle_tracks": [{"id": 1, "codec": "subrip"}, {"id": 2, "codec": "hdmv_pgs_subtitle"}, {"id": 3, "codec": "ass"}]}}
	main._show_player_menu()
	check(main._menu_state().source_size == "3840 x 1920" and main._menu_state().codec == "hevc" and main._menu_state().text_subtitle_tracks == 2, "Menu uses actual format and codec; excludes bitmap subtitles")
	check(click(menu, 102, "left_hand") and not video.requested_play and host.calls.back() == ["play", 7, false], "Left pointer pauses actual player")
	check(click(menu, 102) and video.requested_play and host.calls.back() == ["play", 7, true], "Right pointer resumes actual player")
	var shown := func(target: int) -> bool: return menu._buttons.any(func(b): return b.target == target)
	check(shown.call(112) and shown.call(104) and click(menu, 104) and video.alpha_requested,
		"Ordinary mono video opens Alpha directly from the bar")
	var portrait_revisions := host.calls.filter(func(call): return call[0] == "revise").size()
	check(main._menu_state().portrait_requested and not main._menu_state().portrait_auto and main._menu_state().depth_strength == 1.0,
		"Mono Alpha requests default relief while retaining screen distance")
	menu.refresh_values()
	check(menu._matte_busy.visible, "The passthrough icon turns while a flat film's cut-out is prepared")
	video.alpha_enabled = true; menu.refresh_values()
	check(main._menu_state().portrait_requested and not menu._matte_busy.visible, "The icon stops turning once the flat film is cut out")
	video.alpha_enabled = false
	check(double_click(menu,112) and video.portrait.strength == 1.0, "Rapid portrait 3D clicks never toggle relief")
	if not menu._depth_open: click(menu,112)
	check(click(menu,Menu.DEPTH_OFF) and is_zero_approx(video.portrait.strength) and video.alpha_requested and not video.depth_requested,
		"Portrait X turns relief off while retaining Alpha")
	check(choose_depth(menu,1.0) and video.portrait.strength == 1.0 and video.alpha_requested \
		and host.calls.filter(func(call): return call[0] == "revise").size() == portrait_revisions,
		"Portrait relief restores without model revision")
	check(click(menu,104) and not video.alpha_requested, "Leaving portrait restores ordinary 2D conversion controls")
	for layout in [1, 2, 3, 4]:
		video.set_stereo_layout(layout); menu.refresh()
		check(click(menu,104) and video.alpha_requested and video._pending_revision.alpha,
			"Flat stereo bar enables cutout: " + str(layout))
		check(video._pending_revision.stereo and video._pending_revision.top_bottom == (layout in [2,4]) \
			and not video._pending_revision.depth and video.stereo_layout() == layout,
			"Cutout revision retains native eye packing without depth synthesis: " + str(layout))
		check(main._menu_state().flat_passthrough_requested and not main._menu_state().portrait_requested \
			and not click(menu,112), "Native stereo uses flat placement and excludes synthetic depth controls")
		check(click(menu,104) and not video.alpha_requested and video.stereo_layout() == layout,
			"Leaving cutout retains original stereo layout: " + str(layout))
	video.set_stereo_layout(0); menu.refresh()
	check(not menu._mode_open and click(menu, 112, "left_hand") and video.depth_requested and video.depth_strength == 1.0 and menu._depth_open,
		"Single 3D click enables conversion at default 100% and opens adjustment")
	menu.release_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, true)
	check(click(menu, 112, "right_hand") and video.depth_requested, "A second hand cannot turn 3D off with its icon")
	menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
	check(click(menu, 112) and video.depth_requested, "Separated clicks preserve conversion")
	check(double_click(menu, 112, "left_hand") and video.depth_requested, "Rapid 3D clicks only fold/open the rail")
	check(choose_depth(menu, .25) and video.depth_requested and video._pending_revision.depth and video.depth_strength == .5, "Choosing 50% enables video 3D")
	click(menu,112)
	click(menu, 112)
	menu.update_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	var depth_tile: Dictionary = menu._buttons.filter(func(b): return b.target == 112)[0]
	check(depth_tile.node.material_override.get_shader_parameter("surface_color") == Menu.SELECTED, "Requested depth lights its primary bar button")
	check(click(menu, 112) and video.depth_requested and not menu._depth_open, "Closing the slider keeps 3D active")
	check(click(menu, 112) and menu._depth_open, "Reopen strength control")
	menu.refresh_values()
	check(menu._depth_busy != null and menu._depth_busy.visible, "Requested 3D still preparing spins a ring on its button")
	video.depth_enabled = true # Native first depth pair accepted; exercise live bridge values.
	menu.refresh_values()
	check(not menu._depth_busy.visible, "The ring stops once depth frames arrive")
	check(is_equal_approx(menu._depth_knob.position.y, lerpf(Menu.DEPTH_SPAN.x, Menu.DEPTH_SPAN.y, .25))
		and is_equal_approx(menu._depth_fill.mesh.size.y, (Menu.DEPTH_SPAN.y - Menu.DEPTH_SPAN.x) * .25)
		and menu._depth_label.text == "50%", "Restored 50% video strength occupies a quarter of the slider, which ends at 200%")
	var revisions := host.calls.filter(func(call): return call[0] == "revise").size()
	# Use physical track positions, not the conversion helper: a wrong forward/inverse pair can agree.
	var depth_y := func(fraction: float) -> float: return lerpf(Menu.DEPTH_SPAN.x, Menu.DEPTH_SPAN.y, fraction)
	check(press_at(menu, Menu.DEPTH_X, depth_y.call(.375), "left_hand") and is_equal_approx(video.depth_strength, .75)
		and host.calls.back()[0] == "depth_view" and is_equal_approx(host.calls.back()[2], .013125), "Slider sets 75% and sends actual native parallax")
	for sample in [[.25, "25%", .004375], [1.0, "100%", .0175], [1.6, "160%", .028], [.75, "75%", .013125]]:
		menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.DEPTH_X, depth_y.call(sample[0] / 2), 1)), -menu.global_basis.z, true)
		check(is_equal_approx(video.depth_strength, sample[0]) and menu._depth_label.text == sample[1]
			and is_equal_approx(menu._depth_knob.position.y, depth_y.call(sample[0] / 2))
			and is_equal_approx(menu._depth_fill.mesh.size.y, (Menu.DEPTH_SPAN.y - Menu.DEPTH_SPAN.x) * sample[0] / 2)
			and host.calls.back()[0] == "depth_view" and is_equal_approx(host.calls.back()[2], sample[2])
			and is_equal_approx(float(video.material.get_shader_parameter("depth_shift")), sample[2]),
			"Video track position, label, fill and native/shader parallax agree at " + sample[1])
	menu.update_pointer("right_hand", menu.to_global(Vector3(Menu.DEPTH_X, depth_y.call(1), 1)), -menu.global_basis.z, true)
	check(is_equal_approx(video.depth_strength, .75) and not press_at(menu, Menu.DEPTH_X, depth_y.call(1)), "Other hand cannot move or steal an active depth drag")
	menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.DEPTH_X, Menu.DEPTH_SPAN.y + .2, 1)), -menu.global_basis.z, true)
	check(video.depth_strength == 2.0 and menu._depth_label.text == "200%" and is_equal_approx(float(video.material.get_shader_parameter("depth_shift")), .035), "Drag beyond top clamps to 200% and updates shader")
	menu.release_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	check(click(menu, Menu.DEPTH_BOOST) and video.depth_strength == 2.0 and is_instance_valid(menu._depth_boost_fill), "Boost expands the rail without changing strength")
	check(press_at(menu, Menu.DEPTH_X, Menu.DEPTH_SPAN.y, "left_hand"), "Capture expanded depth rail")
	# The boost rail keeps its length: 200% to the video maximum (300%) lies along it.
	for sample in [[2.2, .0385], [2.5, .04375], [2.8, .049], [3.0, .0525]]:
		var y: float = Menu.DEPTH_SPAN.y + Menu.BOOST_HEIGHT * (sample[0] - 2.0)
		menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.DEPTH_X, y, 1)), -menu.global_basis.z, true)
		check(is_equal_approx(video.depth_strength, sample[0]) and menu._depth_label.text == "%d%%" % roundi(sample[0] * 100)
			and is_equal_approx(menu._depth_knob.position.y, y) and menu._depth_label.modulate == Menu.WARNING
			and host.calls.back()[0] == "depth_view" and is_equal_approx(host.calls.back()[2], sample[1])
			and is_equal_approx(float(video.material.get_shader_parameter("depth_shift")), sample[1]), "Boost position, label and real bridge/shader parallax are linear at " + str(sample[0]))
	check(not click(menu, Menu.DEPTH_OFF, "right_hand") and not click(menu, Menu.DEPTH_BOOST, "right_hand") and video.depth_strength == 3.0, "Other hand cannot turn off or collapse a captured 3D rail")
	menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.DEPTH_X, Menu.DEPTH_SPAN.y + Menu.BOOST_HEIGHT + .2, 1)), -menu.global_basis.z, true)
	check(video.depth_strength == 3.0, "Enhanced drag clamps at 300%")
	check(host.calls.filter(func(call): return call[0] == "revise").size() == revisions, "Nonzero drag never restarts depth inference or playback")
	menu.release_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	check(click(menu, Menu.DEPTH_OFF) and not video.depth_requested and video.depth_strength == 3.0 and not menu._depth_open, "X closes enhanced 3D and retains 300%")
	check(click(menu,112) and video.depth_requested and video.depth_strength == 3.0 and menu._depth_open and is_instance_valid(menu._depth_boost_fill), "One 3D click restores 300% with the orange extension open")
	check(click(menu, Menu.DEPTH_BOOST) and video.depth_strength == 2.0 and not is_instance_valid(menu._depth_boost_fill), "Turning boost off returns to 200% and removes the extension")
	press_at(menu, Menu.DEPTH_X, Menu.DEPTH_SPAN.y, "left_hand")
	menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.DEPTH_X, Menu.DEPTH_SPAN.x - .2, 1)), -menu.global_basis.z, true)
	check(not video.depth_requested and not video.auto_depth and video.depth_strength == 2.0 and menu._depth_label.text == "Off", "Bottom disables 3D and retains last nonzero strength")
	menu.release_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	var depth_calls := host.calls.size()
	menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.DEPTH_X, depth_y.call(1), 1)), -menu.global_basis.z, true)
	check(host.calls.size() == depth_calls, "Depth drag stops on trigger release")
	var saved_strength := ConfigFile.new()
	saved_strength.load(main.settings_path)
	check(video.mode_memory.lookup(video.local_uri).is_empty() and not saved_strength.has_section_key("video","depth_strength") and not saved_strength.has_section_key("effects", "auto_3d"), "Diagnostic playback writes neither per-file nor global video/photo strength settings")
	check(click(menu, 112) and video.depth_requested and menu._depth_open, "Clicking the disabled 3D icon re-enables it and opens the rail")
	check(double_click(menu, 112) and video.depth_requested and video.depth_strength == 2.0, "First click restores the saved 200%, second click never disables it")
	check(choose_depth(menu,1.0) and video.depth_requested, "Rail explicitly enables conversion again")
	check(click(menu,Menu.DEPTH_OFF) and not video.depth_requested and video.depth_strength == 2.0 and not menu._depth_open and menu._depth_label == null, "X disables conversion, preserves its strength and closes the rail")
	var hint_button: Dictionary = menu._buttons.filter(func(button): return button.target == 112)[0]
	menu.update_pointer("right_hand", hint_button.node.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == Menu.I18n.t("Click to adjust 3D") and hint_button.node.get_child(1).material_override.albedo_color == hint_button.foreground
		and hint_button.node.material_override.get_shader_parameter("surface_color") != Menu.SELECTED, "Disabled 3D stays neutral even under the pointer and only offers adjustment")
	video.depth_enabled = false
	video.set_projection(1)
	menu.refresh()
	var before_disabled_depth := host.calls.size()
	check(shown.call(104) and shown.call(112) and not click(menu, 112) and host.calls.size() == before_disabled_depth,
		"VR180 keeps both bar effects visible; disabled depth cannot issue a backend command")
	check(click(menu, 104) and video.alpha_requested and video._pending_revision.alpha, "Alpha button requests same-source production revision")
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
	var alpha_tile: Dictionary = menu._buttons.filter(func(b): return b.target == 104)[0]
	check(alpha_tile.node.material_override.get_shader_parameter("surface_color") == preload("res://scripts/ui_theme.gd").color("selected"), "Requested Alpha is shown on its bar button, not as status text")
	video.set_projection(3)
	menu.refresh()
	check(video.alpha_requested and video.stereo_sbs, "Switching from VR180 to 360 retains Alpha and source stereo")
	for layout in [0, 1, 2, 3, 4]:
		video.set_stereo_layout(layout); menu.refresh()
		check(shown.call(104) and shown.call(112) and not click(menu, 112), "360 keeps depth synthesis disabled: " + str(layout))
		check(click(menu, 104) and not video.alpha_requested, "360 mono/SBS/TB can turn Alpha off from the bar: " + str(layout))
		check(click(menu, 104) and video.alpha_requested and video._pending_revision.alpha \
			and video._pending_revision.stereo == (layout != 0) and video._pending_revision.top_bottom == (layout in [2, 4]) \
			and not video._pending_revision.depth and video.stereo_layout() == layout,
			"360 bar requests Alpha with the authored eye packing: " + str(layout))
	check(click(menu, 104) and not video.alpha_requested, "360 Alpha can return to ordinary playback")
	video.set_stereo_layout(0)
	check(click(menu, Menu.MODE) and click(menu, Menu.MODE_PROJECTION) and video.geometry == 0 and not video.stereo_sbs, "Back to flat 2D through the mode tiles")
	check(not shown.call(Menu.MODE_STEREO + 2) and not shown.call(Menu.MODE_STEREO + 3) and shown.call(112), "Video popup omits duplicate depth and eye-order controls, retaining bar depth")
	check(menu._buttons.filter(func(b): return b.target >= Menu.MODE_PROJECTION and b.target <= Menu.MODE_EAC).map(func(b): return b.target) == [Menu.MODE_PROJECTION, Menu.MODE_PROJECTION + 1, Menu.MODE_PROJECTION + 3, Menu.MODE_PROJECTION + 2, Menu.MODE_EAC], "YouTube follows Fisheye without changing stored IDs")
	check(click(menu, Menu.MODE_EAC) and video.geometry == 3 and video.eac_active() and not video.stereo_sbs, "YouTube switches a mono source to EAC")
	var mono_mesh := video.panel.mesh
	check(video._stream_mesh_active() and not video._layer_presentation() and video.material.get_shader_parameter("projection_mesh"), "EAC uses the eye buffer mesh, never an equirect layer")
	check(click(menu, Menu.MODE_STEREO + 1) and video.eac_active() and video.stereo_sbs and video.panel.mesh != mono_mesh, "YouTube SBS builds both eye surfaces")
	check(click(menu, Menu.MODE_STEREO + 4) and video.eac_active() and video.top_bottom, "YouTube supports stacked repacks")
	check(click(menu, Menu.MODE_STEREO) and video.eac_active() and not video.stereo_sbs, "Return to mono EAC")
	check(menu._lit_modes.has(Menu.MODE_EAC) and not menu._lit_modes.has(Menu.MODE_PROJECTION + 3), "Only the selected 360 variant is lit")
	check(click(menu, Menu.MODE_EAC) and video.mode_lock.get("youtube_eac", false), "Lock EAC independently of equirectangular")
	check(click(menu, Menu.MODE_PROJECTION + 3) and video.mode_lock.is_empty() and not video.eac_active() and not video._stream_mesh_active() and video.panel.mesh != mono_mesh, "Standard 360 restores its mesh and unlocks YouTube")
	check(click(menu, Menu.MODE_PROJECTION + 2) and video.geometry == 2 and not video.stereo_sbs, "Selecting fisheye preserves a mono source")
	check(click(menu, Menu.MODE_PROJECTION) and choose_depth(menu,.5) and video.depth_requested and not menu._mode_open, "Mono depth remains available from the main bar rail")
	check(click(menu, Menu.MODE) and click(menu, Menu.MODE_STEREO) and not video.depth_requested, "2D tile ends depth from the bar")
	check(click(menu, Menu.MODE), "Mode panel closes")
	video.control.observe(20000, 60000)
	menu.refresh_values()
	var seek_calls := host.calls.size()
	check(menu.press_pointer("left_hand", menu.to_global(Vector3(-Menu.BAR_SEEK / 4, -0.08, 1)), -menu.global_basis.z, true) and host.calls.size() == seek_calls, "Ray press previews time without starting a seek")
	menu.release_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, true)
	check(video.control.target_ms == 15000 and host.calls.back()[-1] == 15000, "Click release seeks real source to 15s")
	menu.refresh_values()
	check(menu._elapsed.text == "00:15" and is_equal_approx(menu._thumb.position.x, -Menu.BAR_SEEK / 4)
		and video.control.observed_position_ms == 20000, "Released seek keeps the thumb at its queued target while the clock remains at the original frame")
	video.control.observe(19000, 60000)
	video.control.take_pending()
	video.control.observe(18000, 60000)
	menu.refresh_values()
	check(menu._elapsed.text == "00:15" and is_equal_approx(menu._thumb.position.x, -Menu.BAR_SEEK / 4),
		"Stale source clock during first-frame wait cannot bounce the timeline back")
	video.control.first_frame()
	menu.refresh_values()
	check(menu._elapsed.text == "00:15" and video.control.observed_position_ms == 15000,
		"Confirmed first frame changes ownership without moving the thumb")
	video.control.observe(16000, 60000)
	menu.refresh_values()
	check(menu._elapsed.text == "00:16" and menu._thumb.position.x > -Menu.BAR_SEEK / 4,
		"Timeline resumes advancing from the confirmed target")
	var whole_second: float = menu._thumb.position.x
	video.control.observe(16750, 60000)
	menu.refresh_values()
	check(menu._elapsed.text == "00:16" and is_equal_approx(menu._thumb.position.x, whole_second),
		"Playback inside one second leaves the bar as drawn, so the menu layers are not repainted")
	video.control.observe(17000, 60000)
	menu.refresh_values()
	check(menu._elapsed.text == "00:17" and menu._thumb.position.x > whole_second, "The thumb steps with the elapsed text")
	video.control.observe(16000, 60000)
	menu.refresh_values()
	check(menu.press_pointer("right_hand", menu.to_global(Vector3(Menu.BAR_SEEK / 4, -0.08, 1)), -menu.global_basis.z, true), "Other ray starts a time preview")
	menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
	check(video.control.target_ms == 45000, "Other ray release seeks to 75 percent")
	check(menu.press_pointer("right_hand", menu.to_global(Vector3(Menu.BAR_SEEK / 2 + 0.02, -0.08, 1)), -menu.global_basis.z, true), "Timeline edge accepts a preview")
	menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
	check(video.control.target_ms == 59999, "Timeline release clamps before EOF")
	seek_calls = host.calls.size()
	menu.press_pointer("left_hand", menu.to_global(Vector3(-Menu.BAR_SEEK / 4, -0.08, 1)), -menu.global_basis.z, true)
	menu.update_pointer("left_hand", menu.to_global(Vector3(Menu.BAR_SEEK / 4, -0.08, 1)), -menu.global_basis.z, true)
	check(host.calls.size() == seek_calls and menu._seek_preview == 45000, "Drag changes preview only")
	menu.release_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, true)
	check(video.control.target_ms == 45000 and host.calls.filter(func(c): return c[0] == "revise").back()[-1] == 45000, "Drag submits its final target")
	seek_calls = host.calls.size()
	menu.press_pointer("left_hand", menu.to_global(Vector3(0, -0.08, 1)), -menu.global_basis.z, true)
	menu.cancel_pointer("left_hand")
	check(host.calls.size() == seek_calls, "Cancelled drag submits no seek")
	video.control.reject()
	menu.refresh_values()
	check(menu._elapsed.text == "00:16", "Rejected seek returns to the confirmed playback position")
	var call_count := host.calls.size()
	video.control.duration_ms = -1
	menu.refresh_values()
	check(not click(menu, Menu.SEEK) and host.calls.size() == call_count, "Unknown-duration timeline cannot seek")
	video.control.duration_ms = 60000
	menu.refresh_values()
	check(not menu.text_snapshot().contains("Press trigger") and not menu.text_snapshot().contains("controller"), "Product controls omit implementation and interaction instruction text")
	check(click(menu, 11) and menu.section == 1 and menu._adjustment.is_empty() and click(menu, Menu.PLAYBACK_SETTINGS) and click(menu, Menu.PLAYBACK_MODE_BUTTON + Menu.PLAYBACK_MODES.find("repeat_one")) and video.loop_enabled and menu.visible and menu.text_snapshot().contains("Repeat video") and menu.choices.opened.is_empty(), "Repeat video selects the source loop directly and leaves settings open")
	check(click(menu, Menu.SETTINGS_CLOSE) and menu.section == 0 and menu.visible, "Close folds the settings popup back to the bar")
	check(click(menu, 11) and menu.section == 1 and menu.visible and click(menu, Menu.PLAYBACK_SETTINGS), "Settings tab selected by ray")
	check(not menu.text_snapshot().contains("Test video") and not Menu.OPERATIONS[1].has("calibration"), "Settings no longer offers test videos")
	check(not menu.text_snapshot().contains("Alpha resolution") and not menu.text_snapshot().contains("Eye order"), "Mono settings hide eye order")
	var eye_order_target := Menu.SETTINGS_TILE + Menu.OPERATIONS[1].find("stereo_view")
	check(not click(menu, eye_order_target), "Settings eye order is disabled for mono video")
	check(click(menu, 111) and menu.section == 0 and choose_setting(menu, "audio_track", 2) and video.audio_track_id == 2 and click(menu, 11), "Audio dropdown selects native track IDs directly")
	check(not Menu.OPERATIONS[1].has("subtitle_back") and not Menu.OPERATIONS[1].has("subtitle_next")
		and not Menu.HEADINGS.has("Subtitles") and not Menu.OPERATIONS[1].has("audio") and not Menu.OPERATIONS[1].has("depth_strength"), "Settings omit duplicate track and depth controls")
	check(click(menu, Menu.SETTINGS_CLOSE) and click(menu, 110) and menu._subtitle_open and video.subtitles.requested_track == 0, "CC opens choices without changing subtitle selection")
	check(menu._subtitle_ids.values() == [0, 1, 3], "Picker shows Off and every supported text track, skipping bitmap subtitles")
	check(click(menu, Menu.SUBTITLE_ROW + 2) and video.subtitles.requested_track == 3 and host.calls.back() == ["subtitle", 7, 3]
		and menu._subtitle_open, "Ray selects the actual nonconsecutive ASS track ID and retains picker")
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
	var cc: Dictionary = menu._buttons.filter(func(b): return b.target == 110)[0]
	check(cc.node.material_override.get_shader_parameter("surface_color") == Menu.SELECTED
		and cc.node.get_child(1).material_override.albedo_color == Menu.ACCENT, "Enabled CC has both selected background and accent glyph")
	check(click(menu, Menu.SUBTITLE_CLOSE) and click(menu, 110), "Explicit close and CC reopen preserve current selection")
	check(not menu._buttons.any(func(b): return b.target == Menu.SUBTITLE_POSITION)
		and not menu.choices.targets.values().any(func(item): return item.get("key") == "subtitle_distance"),
		"Flat subtitle picker hides immersive distance and position controls")
	check(not shown.call(Menu.SUBTITLE_UP) and not shown.call(Menu.SUBTITLE_DOWN), "Short subtitle lists hide scrolling arrows")
	var selected: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.SUBTITLE_ROW + 2)[0]
	check(selected.base_color == Menu.SELECTED and selected.node.get_child_count() == 2, "Current subtitle row is highlighted and checked")
	check(click(menu, Menu.SUBTITLE_ROW) and video.subtitles.requested_track == 0, "Off explicitly disables subtitles")
	cc = menu._buttons.filter(func(b): return b.target == 110)[0]
	check(cc.node.get_child(1).material_override.albedo_color != Menu.ACCENT, "Off resets CC accent")
	check(click(menu, Menu.SUBTITLE_CLOSE) and not menu._subtitle_open, "Off selection remains inspectable until explicit close")
	var saved_tracks: Array = video.media.playback.details.subtitle_tracks.duplicate(true)
	video.media.playback.details.subtitle_tracks = []
	menu.refresh_values()
	check(click(menu, 110) and menu._subtitle_ids.values() == [0], "No subtitles still opens a truthful Off-only picker")
	video.media.playback.details.subtitle_tracks = saved_tracks
	menu.refresh_values()
	check(menu._subtitle_open and menu._subtitle_ids.values() == [0, 1, 3], "Late-loaded external tracks update the open picker")
	for index in 8:
		video.media.playback.details.subtitle_tracks.append({"id": 10 + index, "codec": "webvtt", "title": "clip.language%d.vtt" % index})
	menu.refresh_values()
	var footer: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.SUBTITLE_DOWN)[0]
	var last_row: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.SUBTITLE_ROW + Menu.SUBTITLE_ROWS)[0]
	check(footer.rect.end.y < last_row.rect.position.y and footer.rect.position.y > 0.255,
		"Long subtitle list scroll arrows sit below tracks and above floating actions")
	var subtitle_calls := host.calls.size()
	menu.stick_scroll(-1, 0.5)
	check(menu._subtitle_offset > 0 and host.calls.size() == subtitle_calls and video.subtitles.requested_track == 0, "Thumbstick only scrolls subtitle list; it never selects or seeks")
	check(menu._subtitle_ids.has(Menu.SUBTITLE_ROW) and menu._subtitle_ids.size() == 4, "Off stays visible while a long track list scrolls")
	check(click(menu, Menu.SUBTITLE_DOWN) and menu._subtitle_offset > 3, "Ray arrow scrolls further subtitle choices")
	check(click(menu, Menu.SUBTITLE_UP), "Ray arrow scrolls earlier subtitle choices")
	check(click(menu, 109) and not menu._subtitle_open and menu._subtitle_ids.is_empty(), "Opening volume closes subtitle picker")
	check(click(menu, 110) and menu._subtitle_open and not menu._volume_open, "Opening subtitles closes volume")
	check(click(menu, 110) and not menu._subtitle_open, "Pressing CC again dismisses picker without changing track")
	video.media.playback.details.subtitle_tracks = saved_tracks
	menu.refresh_values()
	check(click(menu, Menu.MODE) and not shown.call(Menu.MODE_STEREO + 2), "Video popup contains no eye-order tile")
	# Frame-sequential 3D joins the layout row only for files that can be it.
	var tile_x := func(target: int) -> float: return menu._buttons.filter(func(b): return b.target == target)[0].rect.get_center().x
	check(not shown.call(Menu.MODE_FS3D) and is_equal_approx(tile_x.call(Menu.MODE_STEREO), -0.4), "An ordinary film's popup has no frame-sequential tile")
	var ordinary_format: Dictionary = video.media.format.duplicate()
	var ordinary_fps: Variant = video.media.playback.details.get("container_fps", "")
	var ordinary_geometry: int = video.geometry
	video.geometry = video.Geometry.Geometry.FLAT
	video.media.format.width = 1920; video.media.format.height = 1080
	video.media.playback.details.container_fps = "47.952"
	menu.refresh()
	check(shown.call(Menu.MODE_FS3D) and is_equal_approx(tile_x.call(Menu.MODE_STEREO), -0.5) and is_equal_approx(tile_x.call(Menu.MODE_FS3D), 0.5)
		and not menu._lit_modes.has(Menu.MODE_FS3D), "A 1080p 48 fps film offers FS3D at the end of the layout row")
	video.geometry = ordinary_geometry
	video.media.format = ordinary_format; video.media.playback.details.container_fps = ordinary_fps
	menu.refresh()
	check(not shown.call(Menu.MODE_FS3D), "The tile leaves with the file")
	check(click(menu, Menu.MODE_STEREO + 1) and video.stereo_sbs, "SBS tile updates actual player format")
	var full_sbs_calls := host.calls.size()
	check(click(menu, Menu.MODE_STEREO + 5) and video.stereo_layout() == 3 and video.stereo_half and not video.top_bottom, "Half SBS tile reaches actual player")
	check(host.calls.size() == full_sbs_calls, "Full-to-half SBS changes display without rebuilding decoder")
	check(click(menu, Menu.MODE_STEREO + 6) and video.stereo_layout() == 4 and video.top_bottom, "Half TB tile changes packing axis")
	check(click(menu, Menu.MODE_PROJECTION + 2) and video.geometry == 2 and video.stereo_layout() == 4, "Fisheye preserves a half top-bottom source")
	check(click(menu, 11) and click(menu, Menu.PLAYBACK_SETTINGS) and menu._caption("eyes") == "T / B", "Settings describes top-bottom eye order")
	var order_calls := host.calls.size()
	check(click(menu, eye_order_target) and menu._adjustment == "stereo_view" and click(menu, Menu.EYE_SWAP) and video.swap_eyes and menu._caption("eyes") == "B / T", "Settings swaps actual top-bottom eye order")
	check(host.calls.size() == order_calls and click(menu, Menu.EYE_SWAP) and not video.swap_eyes, "Swapping eye order needs no decoder rebuild and can restore normal")
	check(click(menu, 400) and click(menu, Menu.MODE) and menu.section == 0 and menu._mode_open, "The mode button folds eye settings away and opens the format popup")
	check(click(menu, Menu.MODE_STEREO + 6) and video.mode_lock.layout == 4, "Half TB selection locks and saves")
	check(click(menu, Menu.MODE_STEREO + 6) and video.mode_lock.is_empty(), "Half TB lock toggles off")
	check(click(menu, Menu.MODE_STEREO + 1) and not video.stereo_half and not video.top_bottom, "Full SBS clears both half and TB")
	check(shown.call(112) and not click(menu, 112) and not video.depth_requested, "Native stereo keeps the depth shortcut visible but disabled")
	check(click(menu, 11) and click(menu, Menu.PLAYBACK_SETTINGS) and menu._caption("eyes") == "L / R" and click(menu, eye_order_target) and click(menu, Menu.EYE_SWAP) and video.swap_eyes and menu._caption("eyes") == "R / L", "Settings swaps actual SBS eye order")
	check(click(menu, Menu.VIEWING_EYE + 1) and video.viewing_eye == 1 and menu._adjust_rows.is_empty(), "Left-eye viewing uses the actual controller and hides alignment sliders")
	check(click(menu, Menu.VIEWING_EYE + 2) and video.viewing_eye == 2, "Right-eye viewing uses the actual controller")
	check(click(menu, Menu.VIEWING_EYE) and video.viewing_eye == 0 and menu._adjust_rows.has(Menu.ALIGNMENT_HORIZONTAL), "Binocular viewing restores alignment controls")
	menu._adjust_target = Menu.ALIGNMENT_HORIZONTAL
	menu._set_adjustment_at(menu._adjust_rows[menu._adjust_target].left + 0.6 * menu._adjust_rows[menu._adjust_target].width)
	check(is_equal_approx(video.stereo_horizontal, 2.0) and not menu.allows_playback_sticks(), "Expanded alignment slider reaches production controller and blocks playback sticks")
	check(click(menu, Menu.ALIGNMENT_RESET) and video.stereo_horizontal == 0.0 and video.stereo_vertical == 0.0, "Alignment reset reaches production controller")
	check(video.stereo_focus_mode == 0 and not menu._adjust_rows.has(Menu.STEREO_FOCUS), "Focus starts off, without a distance slider")
	check(click(menu, Menu.STEREO_FOCUS_MODE + 2) and video.stereo_focus_mode == 2 and menu._adjust_rows.has(Menu.STEREO_FOCUS), "Manual focus offers the distance slider")
	menu._adjust_target = Menu.STEREO_FOCUS
	menu._set_adjustment_at(menu._adjust_rows[menu._adjust_target].left + 0.5 * menu._adjust_rows[menu._adjust_target].width)
	check(is_equal_approx(video.stereo_focus, 2.65) and is_equal_approx(video.stereo_focus_shape().x, 2.65), "Focus slider reaches the production controller")
	check(click(menu, Menu.STEREO_FOCUS_MODE + 1) and video.stereo_focus_mode == 1 and not menu._adjust_rows.has(Menu.STEREO_FOCUS)
		and video.stereo_focus_shape() == Vector2.ZERO, "Automatic focus hides the slider and keeps the shared sphere until measured")
	video.autofocus.distance = 0.8
	check(is_equal_approx(video.stereo_focus_shape().x, 0.8), "Automatic focus shows the measured distance")
	video.autofocus.reset()
	check(click(menu, Menu.STEREO_FOCUS_MODE) and video.stereo_focus_mode == 0 and video.stereo_focus_shape() == Vector2.ZERO, "Focus off keeps the shared sphere")
	check(click(menu, 400) and click(menu, Menu.MODE) and menu.section == 0 and menu._mode_open, "Eye settings give way to the mode popup")
	check(click(menu, Menu.MODE_PROJECTION + 1) and video.geometry == 1, "Projection tile sets actual video geometry")
	check(click(menu, 108), "Recenter routed through preview-safe Main")
	var layout_calls := host.calls.size()
	check(click(menu, 110) and menu._subtitle_open and not menu._subtitle_detail_group().is_empty(),
		"VR CC popup opens its relevant detail pane")
	if not menu._subtitle_appearance_open: click(menu, Menu.SUBTITLE_APPEARANCE)
	check(menu._subtitle_open and click(menu, Menu.SUBTITLE_PLACEMENT) and menu.choices.sliders.size() == 3,
		"Placement provides both axes and distance")
	check(choose_setting(menu, "subtitle_vertical_position", -60) and video.subtitle_vertical_position == -60 and main.settings.get_value("subtitles", "horizontal_center_y_degrees") == -60 and menu._subtitle_open,
		"CC angle applies and persists while keeping the popup open")
	check(choose_setting(menu, "subtitle_distance", 2.0) and is_equal_approx(video.subtitle_distance, 2.0) and menu._subtitle_open,
		"CC distance slider applies without closing subtitle controls")
	check(choose_setting(menu, "subtitle_follow_view", 1) and video.subtitle_follow_view and main.settings.get_value("subtitles", "follow_view") == true
		and main._library_settings().subtitle_follow_view and menu._subtitle_open,
		"Following captions persist and are shared with global settings")
	check(video.subtitle_vertical_position == -15 and video.subtitle_horizontal_center.y == -60, "Following captions keep their own offset below the view centre")
	check(choose_setting(menu, "subtitle_vertical_position", -20) and video.subtitle_follow_horizontal_offset.y == -20 and video.subtitle_horizontal_center.y == -60
		and main.settings.get_value("subtitles", "follow_horizontal_y_degrees") == -20, "A following offset applies and persists apart from the fixed position")
	check(menu.choices.sliders.size() == 3, "An unmeasured picture keeps the distance slider for following captions")
	video.autofocus_measures = true; menu.refresh()
	check(menu.choices.sliders.size() == 2, "Measured following captions hide the distance slider")
	video.autofocus.distance = 1.0
	check(is_equal_approx(video.subtitle_shown_distance(), 0.9), "Following captions sit just in front of the measured depth")
	video.autofocus.reset()
	check(is_equal_approx(video.subtitle_shown_distance(), 2.0), "Unmeasured following captions keep the chosen distance")
	video.subtitle_follow.centre = Vector2(deg_to_rad(90), 0)
	check((video._subtitle_anchor() * Vector3.FORWARD).is_equal_approx(Vector3(cos(deg_to_rad(-20)), sin(deg_to_rad(-20)), 0)), "Following captions are placed from the view centre")
	# Zoom moves the sphere off the viewer: a focused sphere keeps that fraction of its own radius.
	var focus_state := [video.stereo_focus_mode, video.stereo_focus, video.view_zoom, video.stereo_sbs, video.geometry, video.viewing_eye]
	video.stereo_sbs = true; video.viewing_eye = 0; video.geometry = video.Geometry.Geometry.HALF_EQUIRECT; video.view_zoom = 0.4
	video.stereo_focus_mode = video.Focus.MANUAL; video.stereo_focus = 0.5
	check(is_equal_approx(video._stereo_focus_scale(), 0.5 / video.SPHERE_RADIUS) and video._stereo_focus_centre().is_equal_approx(Vector3(0, 0, -0.4 * (0.5 - video.SPHERE_RADIUS))),
		"A focused sphere moves with zoom so the viewer keeps the same place inside it")
	check(video._picture_direction(Vector3.FORWARD).is_equal_approx(Vector3.FORWARD) and video._picture_direction(Vector3.RIGHT).z > 0.3,
		"The view centre of a zoomed picture is found from the viewer's place in the sphere")
	video.stereo_focus_mode = video.Focus.OFF
	check(video._stereo_focus_centre().is_zero_approx(), "An unfocused sphere stays where zoom put it")
	video.stereo_focus_mode = focus_state[0]; video.stereo_focus = focus_state[1]; video.view_zoom = focus_state[2]; video.stereo_sbs = focus_state[3]; video.geometry = focus_state[4]; video.viewing_eye = focus_state[5]
	check(choose_setting(menu, "subtitle_follow_view", 0) and not video.subtitle_follow_view and menu.choices.sliders.size() == 3 and video.subtitle_vertical_position == -60,
		"Fixed captions return to their place and distance slider")
	check(choose_setting(menu, "subtitle_direction", 1) and video.subtitle_direction == 1
		and main.settings.get_value("subtitles", "direction") == 1 and main._library_settings().subtitle_direction == 1 and menu._subtitle_open,
		"Vertical direction persists and is shared with global settings")
	var anchor: Array = video._subtitle_anchor_direction()
	check(is_zero_approx(anchor[0]) and is_zero_approx(anchor[1]),
		"Vertical mode retains its independent centre when horizontal subtitles move")
	choose_setting(menu, "subtitle_direction", 0)
	check(host.calls.size() == layout_calls, "Changing subtitle layout never switches tracks or rebuilds playback")
	check(choose_setting(menu, "subtitle_vertical_position", 60) and video.subtitle_vertical_position == 60 and main._library_settings().subtitle_vertical_position == 60, "CC and global settings share the VR angle")
	main._on_setting_changed("subtitle_vertical_position", 0)
	menu.refresh_values()
	for target in menu.choices.sliders:
		if menu.choices.targets[target].key == "subtitle_vertical_position":
			var slider: Dictionary = menu.choices.sliders[target]
			check(is_equal_approx(slider.knob.position.x, slider.left + slider.width / 2), "External position changes refresh the CC centre knob")
	check(click(menu, 110), "Close CC to return to transport")
	# Lock: a lit tile pressed again locks projection and layout, both marked; again unlocks.
	var locks := func() -> int:
		var count := 0
		for b in menu._buttons:
			for child in b.node.get_children():
				if child is MeshInstance3D and child.material_override is StandardMaterial3D 					and child.material_override.albedo_texture == preload("res://scripts/menu_icons.gd").texture("lock"):
					count += 1
		return count
	check(click(menu, Menu.MODE) and locks.call() == 0 and video.mode_lock.is_empty(), "Unlocked by default")
	check(click(menu, Menu.MODE_PROJECTION + 1) and video.mode_lock == {"geometry": 1, "layout": 1, "depth": false, "fisheye_fov": 180}
		and locks.call() == 2 and main.settings.get_value("video", "mode_lock") == video.mode_lock, "Second press on 180 locks 180 + SBS, both tiles marked, saved")
	check(click(menu, Menu.MODE_STEREO + 1) and video.mode_lock.is_empty() and locks.call() == 0, "Pressing a locked tile unlocks")
	check(click(menu, Menu.MODE_STEREO + 1) and video.mode_lock.layout == 1 and click(menu, Menu.MODE), "Either lit tile locks")
	# Volume: the sound icon raises a vertical slider; its bottom mutes and keeps the level.
	check(click(menu, 109) and menu._volume_open and menu._buttons.any(func(b): return b.target == Menu.VOLUME), "Sound icon opens the volume slider")
	var span: Vector2 = Menu.VOLUME_SPAN
	check(press_at(menu, Menu.VOLUME_X, span.x + (span.y - span.x) * 0.9) and video.audio_volume == 90.0 and host.calls.back() == ["audio", 7, video.audio_track_id, 90.0, false], "Slider press sets the MPV volume")
	menu.update_pointer("right_hand", menu.to_global(Vector3(Menu.VOLUME_X, span.x + (span.y - span.x) * 0.4, 1)), -menu.global_basis.z, true)
	check(video.audio_volume == 40.0 and not video.audio_muted, "Dragging with the trigger held follows the ray")
	menu.update_pointer("right_hand", menu.to_global(Vector3(Menu.VOLUME_X, span.x - 0.2, 1)), -menu.global_basis.z, true)
	check(video.audio_muted and video.audio_volume == 40.0 and menu._sound_icon() == "mute", "Dragging past the bottom mutes and keeps the level")
	menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
	var calls_after_release := host.calls.size()
	menu.update_pointer("right_hand", menu.to_global(Vector3(Menu.VOLUME_X, span.y, 1)), -menu.global_basis.z, true)
	check(host.calls.size() == calls_after_release, "Released trigger stops the drag")
	check(press_at(menu, Menu.VOLUME_X, span.x + (span.y - span.x) * 0.3) and not video.audio_muted and video.audio_volume == 30.0 and menu._sound_icon() == "volume_low", "Raising the slider unmutes")
	menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
	check(click(menu, 109) and not menu._volume_open, "Sound icon closes the slider")
	check(double_click(menu, 109) and video.audio_muted and video.audio_volume == 30.0, "Sound double click mutes while retaining the level")
	hint_button = menu._buttons.filter(func(button): return button.target == 109)[0]
	menu.update_pointer("right_hand", hint_button.node.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == Menu.I18n.t("Click to adjust · Double-click to unmute"), "Ray hover explains how to restore muted sound")
	check(double_click(menu, 109) and not video.audio_muted and video.audio_volume == 30.0, "Sound double click restores the last level")
	main._on_audio_options_changed(video.audio_volume, video.audio_muted); main._notification(Main.NOTIFICATION_APPLICATION_PAUSED)
	var audio_saved := ConfigFile.new(); audio_saved.load(main.settings_path)
	var audio_restore := Main.new(); audio_restore.video = Video.new(); audio_restore.settings = audio_saved; audio_restore._restore_audio_preferences()
	check(audio_restore.video.audio_volume == 30.0 and not audio_restore.video.audio_muted, "Audio selection survives a settings round trip")
	main._on_audio_options_changed(30.0, true); main._notification(Main.NOTIFICATION_APPLICATION_PAUSED)
	audio_saved.load(main.settings_path); audio_restore._restore_audio_preferences()
	check(audio_restore.video.audio_volume == 30.0 and audio_restore.video.audio_muted, "Pausing saves mute separately from the remembered level")
	audio_restore.video.free(); audio_restore.free()
	check(click(menu, 11) and click(menu, 12) and menu.section == 2 and menu.text_snapshot().contains("3840×1920") and menu.text_snapshot().contains("HEVC"), "Info tab shows source properties from actual player")
	check(not menu._buttons.filter(func(b): return b.target == Menu.INFO_REFRESH)[0].enabled, "Unavailable Android plugin disables device refresh")
	video.picker_error = "PERMISSION_LOST"
	menu.refresh_values()
	check(menu.text_snapshot().contains("PERMISSION_LOST"), "Action error remains visible in Info")
	video.picker_error = "LOCAL_DOCUMENT_PERMISSION_LOST"
	menu.refresh_values()
	check(menu.text_snapshot().contains("File access lost. Select the video again"), "Actual Android preflight permission code gives recovery instruction")
	video.picker_error = "LOCAL_DOCUMENT_MISSING"
	menu.refresh_values()
	check(menu.text_snapshot().contains("Video no longer exists"), "Actual Android preflight missing code stays distinct from permission loss")
	main._on_controller_button("ax_button", "right_hand")
	check(menu.visible and host.calls.back()[0] != "pick", "Controller A cannot open a file through menu")
	main._process(1.0 / 72.0)
	check(menu.section == 2, "Menu ignores absent/zero tracking axes")
	main._on_controller_button("by_button", "right_hand")
	main._on_controller_release("by_button", "right_hand")
	check(menu.visible and menu.section == 0, "B returns from information to the transport first")
	main._on_controller_button("by_button", "right_hand")
	main._on_controller_release("by_button", "right_hand")
	check(not menu.visible and recent.visible and video.media.state == "closed", "B on the plain transport closes video and returns to the library")
	video.open_local("file:///menu.mp4", "测试电影 😀", 0, false)
	video._waiting_first = false; video.media.state = "playing"
	main._on_controller_button("menu_button", "left_hand")
	check(menu.visible and menu.section == 0, "Menu button reopens controls on Playback")
	main._on_controller_button("menu_button", "left_hand")
	check(not menu.visible, "Second menu button dismisses controls")
	# Dragging the picture: the flat screen swings around the eyes at its distance, still facing them.
	menu.dismiss()
	video.geometry = video.Geometry.Geometry.FLAT
	video._apply_geometry()
	video.flat_pose = Transform3D(Basis(), Vector3(0, 1.6, -2))
	video.panel.transform = video.flat_pose
	main._turn_picture(PI / 2, 0.0)
	var screen: Vector3 = video.panel.global_position
	check(screen.distance_to(Vector3(-2, 1.6, 0)) < 0.001 and video.panel.global_basis.z.distance_to(Vector3.RIGHT) < 0.001,
		"Flat screen drag swings it around the head, facing the eyes: %s" % screen)
	main._turn_picture(0.0, 0.3)
	check(absf(video.panel.global_position.distance_to(Vector3(0, 1.6, 0)) - 2.0) < 0.001 and video.panel.global_position.y > 2.1,
		"Dragging up raises the screen at the same distance")
	# Flat screen distance, size and curve.
	video.flat_pose = Transform3D(Basis(), Vector3(0, 1.6, -2))
	video.panel.transform = video.flat_pose
	main._push_screen(1.0)
	check(video.panel.global_position.distance_to(Vector3(0, 1.6, -3)) < 0.001 and is_equal_approx(video.screen_distance, 3.0),
		"Pushing the held screen moves it away along the line of sight")
	main._push_screen(-10.0)
	check(is_equal_approx(video.screen_distance, video.DISTANCE_LIMITS.x), "The screen cannot come closer than the limit")
	main._push_screen(2.0 - video.DISTANCE_LIMITS.x)
	var size: Vector2 = video._flat.size
	video.panel.visible = true # as once frames show
	var eye := Vector3(0, 1.6, 0)
	var corner: Vector3 = video.panel.global_transform * video.screen_corner(1)
	check(video.corner_at(eye, corner - eye) == 1 and video.corner_at(eye, Vector3.FORWARD) == -1, "A ray at the top-right corner finds it, the centre does not")
	video.set_corner_hover(1)
	check(video._handles[1].visible and not video._handles[0].visible, "Only the pointed corner shows its bracket")
	video.set_screen_scale(1.5)
	check(video._flat.size.is_equal_approx(size * 1.5), "Corner drag scales the screen")
	video.set_screen_scale(video.SCALE_LIMITS.y + 1.0)
	check(is_equal_approx(video.screen_scale, video.SCALE_LIMITS.y), "Size is limited")
	video.set_screen_scale(1.0)
	video.set_corner_hover(-1)
	video.set_screen_curve(video.CURVES.back())
	var bent: Vector3 = video.screen_corner(1)
	check(video.panel.mesh is ArrayMesh and bent.z > 0.05 and bent.x < size.x * 0.5 and video.screen_corner(0).x == -bent.x,
		"A curved screen bends its sides towards the viewer: %s" % bent)
	check(absf(video.panel.global_transform.origin.distance_to(eye) - 2.0) < 0.001, "Curving keeps the centre in place")
	main._on_menu_action("screen_curve")
	check(video.screen_curve == 0.0 and video.panel.mesh == video._flat, "The curve cycles back to a flat screen")
	main._on_menu_action("screen_curve")
	check(video.screen_curve == video.CURVES[1], "Curve steps from the player settings")
	video.set_screen_curve(0.0)
	video.set_screen_scale(2.0)
	main._push_screen(3.0)
	main._reset_picture()
	check(video.screen_scale == 1.0 and video.screen_distance == video.SCREEN_DISTANCE, "Right stick press restores size and distance")
	# Immersive: the sphere turns with the drag and the stick moves it nearer; the right stick press resets.
	video.set_projection(1)
	main._turn_picture(0.4, -0.2)
	check(is_equal_approx(video.view_yaw, 0.4) and is_equal_approx(video.view_pitch, -0.2), "VR drag turns the view")
	main._apply_stick_actions([{"operation": "zoom", "amount": 1.0}], 0.5)
	check(video.view_zoom > 0.2 and video.panel.global_position.distance_to(Vector3(0, 1.6, 0)) > 5.0, "Pushing the stick brings the picture nearer")
	main._apply_stick_actions([{"operation": "zoom", "amount": 1.0}], 10.0)
	check(video.view_zoom == video.ZOOM_LIMITS.y, "Zoom is limited")
	main._on_controller_button("primary_click", "right_hand")
	check(video.view_yaw == 0.0 and video.view_pitch == 0.0 and video.view_zoom == 0.0, "Right stick press straightens the view")
	video.set_projection(0)
	main._show_player_menu()
	check(click(menu, 107) and video.media.state == "closed" and host.calls.back() == ["close", 7], "Close video uses production close/cancel sequence")
	check(recent.visible and not menu.visible, "Closing the media restores the full library")
	check(not click(menu, 102), "Play disabled after close even if URI retained for recovery")
	video.load_mode_lock({"geometry": 1, "layout": 1, "depth": false, "fisheye_fov": 180})
	video.open_local("file:///lock/plain.mp4", "plain.mp4")
	check(video.geometry == 1 and video.stereo_sbs and not video.top_bottom and video._layout_pending == null, "Locked mode opens an unnamed new file")
	video.open_local("file:///lock/trip_TB.mp4", "trip_TB.mp4")
	check(video.top_bottom and video.geometry == 0, "A VR-named file follows its name, not the lock")
	video.open_local("file:///menu.mp4", "测试电影 😀")
	check(video.geometry == 3 or video.geometry == 1, "A remembered file keeps its own mode")
	video.load_mode_lock({"geometry": 9, "layout": 1, "depth": false, "fisheye_fov": 180})
	check(video.mode_lock.is_empty(), "A malformed stored lock is ignored")
	video.open_local("file:///sticky/first_2D.mp4", "first_2D.mp4")
	check(video.depth_strength == 1.0, "Diagnostic adjustments leave the ordinary global default at 100%")
	main._on_depth_strength(.65, false)
	main._save_depth_strength(false)
	saved_strength.load(main.settings_path)
	check(not video.mode_memory.lookup(video.local_uri).has("depth_strength") and is_equal_approx(saved_strength.get_value("video","depth_strength"),.65),"Ordinary playback commits video strength to the global settings file")
	video.open_local("file:///sticky/next_2D.mp4", "next_2D.mp4")
	check(not video.auto_depth and not video.depth_requested and is_equal_approx(video.depth_strength, .65), "Next 2D video starts Off with the global strength ready")
	video.open_local("file:///sticky/stereo_SBS.mp4", "stereo_SBS.mp4")
	check(video.stereo_sbs and not video.depth_requested and not video.auto_depth, "New stereo video does not inherit conversion")
	video.open_local("file:///sticky/flat_2D.mp4", "flat_2D.mp4")
	check(not video.depth_requested and is_equal_approx(video.depth_strength, .65), "Stereo playback preserves the global strength for the next flat video")
	main._on_depth_strength(0.0, false)
	main._save_depth_strength(false); saved_strength.load(main.settings_path)
	check(is_equal_approx(saved_strength.get_value("video","depth_strength"),.65),"Off retains the last nonzero global video strength on disk")
	video.open_local("file:///sticky/first_2D.mp4", "first_2D.mp4")
	check(video.depth_requested and video.auto_depth, "Off on another file cannot override this video's saved conversion")
	var privacy := preload("res://scripts/media_privacy.gd")
	var previous_history: String = privacy.mode; var previous_memory: String = privacy.file_settings
	privacy.mode = privacy.NONE; privacy.file_settings = privacy.NONE
	main._on_depth_strength(.85, false); main._save_depth_strength(false)
	saved_strength.load(main.settings_path)
	check(is_equal_approx(saved_strength.get_value("video","depth_strength"),.85),"Global strength persists even when history and per-file memory are disabled")
	privacy.mode = previous_history; privacy.file_settings = previous_memory
	main._on_menu_action("depth_strength"); saved_strength.load(main.settings_path)
	check(is_equal_approx(saved_strength.get_value("video","depth_strength"),video.depth_strength),"Strength cycling also commits the global preference")
	main.settings.set_value("video", "mode_lock", {})
	main.settings.save(main.settings_path)
	_check_device_status()
	video.open_local("file:///menu.mp4", "测试电影 😀")
	main._show_player_menu()
	menu.section = 0
	main.video_queue = [{"uri": "file:///menu.mp4", "title": "测试电影 😀"}, {"uri": "file:///next.mp4", "title": "Next"}]
	menu.refresh()
	check(not click(menu, 101), "First video disables previous")
	check(click(menu, 103) and video.local_uri == "file:///next.mp4" and host.calls.any(func(c): return c[0] == "open" and c[1] == "file:///next.mp4"), "Pointer next opens the next video through the production backend")
	check(not click(menu, 103) and menu.visible, "Last video disables next and keeps controls open")
	check(click(menu, 101) and video.local_uri == "file:///menu.mp4", "Pointer previous returns to the original video")
	check(menu._tips[101] == "Previous video" and menu._tips[103] == "Next video", "Navigation tooltips replace seek labels")
	check(menu._buttons.filter(func(b): return b.target == 101)[0].node.get_child(1).material_override.albedo_texture == menu.Icons.texture("previous_video"), "Previous button uses the skip icon")
	check(menu._buttons.filter(func(b): return b.target == 103)[0].node.get_child(1).material_override.albedo_texture == menu.Icons.texture("next_video"), "Next button uses the skip icon")
	main.video_queue.clear()
	menu.refresh_values()
	var navigation_calls := host.calls.size()
	check(not click(menu, 101) and not click(menu, 103) and host.calls.size() == navigation_calls, "A video opened without a browse queue cannot navigate or seek via skip buttons")
	var previous_platform := main.platform_plugin
	main.platform_plugin = host
	main.settings.set_value("video", "depth_text_protection", true)
	check(not main._library_settings().depth_text_protection and not main._menu_state().depth_text_protection, "Legacy true preference remains inactive at both entry points")
	video.depth_text_protection = true
	check(not video.depth_text_protection, "Direct property writes cannot enable the release-held feature")
	video.material.set_shader_parameter("depth_text_count", 1)
	main._on_player_setting("depth_text_protection", true)
	check(video.material.get_shader_parameter("depth_text_count") == 0 and not video.depth_text_protection and host.calls.back() == ["text_protection", false], "Legacy player action clears the held mask and sends only false to native")
	main._on_setting_changed("depth_text_protection", true)
	check(not main._menu_state().depth_text_protection and host.calls.back() == ["text_protection", false], "Legacy library action cannot reactivate text protection")
	check(main.settings.get_value("video", "depth_text_protection") == true, "Release hold preserves the future preference without using it")
	main.platform_plugin = previous_platform
	_check_control_sticks(main, video, menu, host)
	_check_transport_button(main, video, menu, host)
	_check_seek_feedback(main, video, menu, host)
	video.free()
	menu.free()
	recent.free()
	main.free()
	var report := {"state": "passed" if failures.is_empty() else "failed", "checks": checks, "failures": failures,
		"scope": "Production ray menus/Main/MPV video state and commands with mocked Android backend; physical Quest controls and native playback not verified"}
	FileAccess.open(directory.path_join("verification.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t"))
	for failure in failures: push_error(failure)
	print("Player menu host checks: %s (%d), evidence=%s" % [report.state, checks, directory])
	quit(0 if failures.is_empty() else 1)

## Native loading updates during a stick seek must not open a dismissed transport.
func _check_seek_feedback(main: Node3D, video: Node3D, menu: Node3D, host: RefCounted) -> void:
	main.video_menu = menu
	main.recent_menu.dismiss()
	menu._reset_navigation(); menu.dismiss()
	video.changed.connect(main._on_video_changed)
	for remote in [false, true]:
		for revision_id in [0, 8]:
			host.revision_id = revision_id
			for hand in ["left", "right"]:
				for direction in [-1, 1]:
					main.seek_feedback.clear()
					video.media.begin(7); video.media.state = "playing"
					video.local_uri = "smb://server/movie.mp4" if remote else "file:///movie.mp4"
					video.geometry = 0; video.requested_play = true; video._waiting_first = false
					video._pending_revision.clear(); video.control.close(); video.control.observe(40000, 120000)
					video._loading_status = {"remote": remote, "phase": "reading"}
					main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
					var axis := Vector2(0.99 * direction, 0)
					main._process_sticks(axis if hand == "left" else Vector2.ZERO, axis if hand == "right" else Vector2.ZERO, 0.1)
					video.changed.emit() # The next native progress report also uses this handler.
					var expected: int = 40000 + direction * 10000
					check(video.control.display_position_ms() == expected and main.seek_feedback.target_ms == expected and not menu.visible,
						"Stick jump preserves hidden controls: remote=%s revision=%d %s %d" % [remote, revision_id, hand, direction])
					main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
					check(video.control.target_ms == expected and not menu.visible, "Release seeks without opening the transport")
					# A network cache wait can continue after the seek target is presented.
					video.media.playback = {"details": {"paused_for_cache": "yes"}}
					video.changed.emit()
					video.control.reject(); video._waiting_first = false
					video.changed.emit()
					check(not menu.visible, "Post-seek buffering also preserves hidden controls")
					video.media.playback = {}; video.changed.emit()
	# Loading uses the passive status overlay; real failures still open error controls.
	main.seek_feedback.clear()
	video.control.reject(); video._pending_revision.clear(); video._waiting_first = true
	video._loading_status = {"remote": true, "phase": "connecting"}
	video.changed.emit()
	check(not menu.visible and not main._playback_status_sample().caption.is_empty(), "Remote loading keeps the transport hidden and offers passive feedback")
	video._waiting_first = false; video.changed.emit()
	main._show_player_menu()
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	main._process_sticks(Vector2(-0.99, 0), Vector2.ZERO, 0.1)
	check(menu.visible, "Seeking with the transport already open keeps it visible")
	menu.dismiss()
	video.picker_error = "Playback failed"
	main._on_video_playback_failed()
	check(menu.visible, "Actual playback failure still opens the error controls")
	video.changed.disconnect(main._on_video_changed)

## Exercise the real XR button signal path with production menus and mocked native playback.
func _check_transport_button(main: Node3D, video: Node3D, menu: Node3D, host: RefCounted) -> void:
	video._waiting_first = false
	video.requested_play = true
	video.media.state = "playing"
	video.control.reject()
	main.recent_menu.dismiss()
	menu.dismiss()
	var tracker := XRControllerTracker.new()
	tracker.type = XRServer.TRACKER_CONTROLLER
	tracker.name = "right_hand"
	tracker.set_input("ax_button", false)
	XRServer.add_tracker(tracker)
	var controller := XRController3D.new()
	controller.tracker = "right_hand"
	controller.button_pressed.connect(main._on_controller_button.bind("right_hand"))
	controller.button_released.connect(main._on_controller_release.bind("right_hand"))
	root.add_child(controller)
	var calls: int = host.calls.size()
	tracker.set_input("ax_button", true)
	check(not video.requested_play and host.calls.back() == ["play", 7, false] and not main.recent_menu.visible, "Right A pauses video without opening the library")
	for _sample in 3: tracker.set_input("ax_button", true)
	check(host.calls.size() == calls + 1, "Holding A sends one playback command")
	tracker.set_input("ax_button", false)
	tracker.set_input("ax_button", true)
	tracker.set_input("ax_button", false)
	check(video.requested_play and host.calls.back() == ["play", 7, true], "Releasing then pressing A resumes video")
	main._show_player_menu()
	main._menu_touched_ms = -10000
	_tap_controller(tracker, "ax_button")
	check(not video.requested_play and menu.visible and menu._state.playing == false and main._menu_touched_ms >= 0, "A pauses with transport visible and refreshes the bar")
	_tap_controller(tracker, "ax_button")
	check(video.requested_play, "A resumes with transport visible")
	calls = host.calls.size()
	for property in ["section", "_mode_open", "_subtitle_open", "_adjustment", "_seek_hand", "_volume_hand", "_depth_hand", "_adjust_hand"]:
		var before: Variant = menu.get(property)
		menu.set(property, 1 if property == "section" else (true if property.ends_with("_open") else "left_hand"))
		_tap_controller(tracker, "ax_button")
		check(host.calls.size() == calls and video.requested_play, "A cannot interrupt settings, popups or either hand's capture: " + property)
		menu.set(property, before)
	menu.choices.opened = "audio_track"
	_tap_controller(tracker, "ax_button")
	check(host.calls.size() == calls, "Audio list blocks A")
	menu.choices.opened = ""
	menu.bookmarks.opened = true
	_tap_controller(tracker, "ax_button")
	check(host.calls.size() == calls, "Bookmark list blocks A")
	menu.bookmarks.opened = false
	main._show_recent_menu()
	_tap_controller(tracker, "ax_button")
	check(main.recent_menu.visible and host.calls.size() == calls, "A neither selects a library row nor changes playback")
	main.recent_menu.dismiss()
	main._grab = {"hand": "left_hand", "moved": true}
	_tap_controller(tracker, "ax_button")
	check(host.calls.size() == calls, "Other hand's picture drag blocks A with menus hidden")
	main._grab.clear()
	main.display.preview = false
	main.display.session_state = "session_visible"
	_tap_controller(tracker, "ax_button")
	check(host.calls.size() == calls, "Unfocused XR session ignores A")
	main.display.preview = true
	for hand in ["left_hand", "right_hand"]:
		main._on_controller_button("grip_click", hand)
		main._on_controller_release("grip_click", hand)
	check(host.calls.size() == calls, "Neither grip button toggles video playback")
	main.test_rays["right_hand"] = [Vector3(0, 1.6, 0), Vector3.FORWARD]
	_tap_controller(tracker, "trigger_click")
	check(menu.visible and host.calls.size() == calls, "Trigger tap still opens controls without pausing video")
	menu.dismiss()
	main._on_controller_button("ax_button", "left_hand")
	check(main.recent_menu.visible and host.calls.size() == calls, "Left X retains the library shortcut without pausing")
	main.recent_menu.dismiss()
	video.media.state = "closed"
	_tap_controller(tracker, "ax_button")
	check(video.requested_play and host.calls.size() == calls and not main.recent_menu.visible, "A with no active video is a no-op")
	XRServer.remove_tracker(tracker)
	controller.free()

func _tap_controller(tracker: XRControllerTracker, action: String) -> void:
	tracker.set_input(action, true)
	tracker.set_input(action, false)

## Feed the production per-frame routing with real menus/video state and a mocked Android backend.
func _check_control_sticks(main: Node3D, video: Node3D, menu: Node3D, host: RefCounted) -> void:
	video.geometry = 0
	video._waiting_first = false
	video.requested_play = true
	video.media.state = "playing"
	video.control.reject()
	video.control.observe(40000, 120000)
	video.media.playback = {"details": {"audio_tracks": [{"id": 1}], "subtitle_tracks": []}}
	for index in 9: video.media.playback.details.subtitle_tracks.append({"id": index + 1, "codec": "subrip"})
	menu._reset_navigation()
	menu.visible = true
	menu.refresh()
	main._menu_touched_ms = Time.get_ticks_msec()
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	main._process_sticks(Vector2(.99, 0), Vector2(-.99, 0), 0.1)
	check(video.control.display_position_ms() == 50000 and main.seek_feedback.target_ms == 50000 and menu._elapsed.text == "00:50", "Visible transport jumps the first hand's +10s on its push, not the other hand's")
	var calls: int = host.calls.size()
	main._process_sticks(Vector2(.99, 0), Vector2(-.99, 0), 0.1)
	check(host.calls.size() == calls, "Holding visible-bar sticks does not repeat seeks")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	main._process_sticks(Vector2(-.99, 0), Vector2(.99, 0), 0.1)
	check(video.control.target_ms == 40000 and main.seek_feedback.target_ms == 40000 and menu._elapsed.text == "00:40", "After recentering the next push jumps the reverse step")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	video.audio_volume = 50.0
	main._process_sticks(Vector2(0, .99), Vector2.ZERO, 0.1)
	check(video.audio_volume == 60.0, "Visible transport bar retains left vertical volume")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	video.geometry = 1
	var zoom: float = video.view_zoom
	main._process_sticks(Vector2.ZERO, Vector2(0, .9), 0.2)
	main._process_sticks(Vector2.ZERO, Vector2(0, .9), 0.2)
	check(video.view_zoom > zoom and main.stick_controls.right_zooming, "Visible immersive controls retain continuous right vertical zoom")
	video.geometry = 0
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	# Lists and settings consume the same axes without playback side effects.
	menu._subtitle_open = true
	menu.refresh()
	calls = host.calls.size()
	main._process_sticks(Vector2(0, -.99), Vector2(.99, 0), 1.0)
	check(menu._subtitle_offset > 0 and host.calls.size() == calls, "Subtitle popup scrolls without volume or seek commands")
	menu._subtitle_open = false
	menu.refresh()
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(host.calls.size() == calls, "Closing a list with a held stick cannot cause a seek")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	menu._activate(111)
	main._process_sticks(Vector2(0, -.99), Vector2(.99, 0), 0.5)
	check(menu._audio_open and host.calls.size() == calls, "Audio track popup owns sticks without selecting, seeking or changing volume")
	menu._activate(menu.AUDIO_CLOSE); menu.refresh()
	check(not menu._audio_open, "The actual audio popup close action restores the transport")
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(host.calls.size() == calls, "Audio popup exit also requires stick recenter before playback shortcuts")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	video.bookmark_store.add(video.local_uri, str(video._bookmark_metadata.get("basename", "")), video._bookmark_metadata.get("size", -1), 1000)
	menu.bookmarks.opened = true
	menu.refresh()
	main._process_sticks(Vector2(.99, 0), Vector2(0, .99), 0.2)
	check(host.calls.size() == calls and not main.stick_controls.right_zooming, "Bookmark list also owns the sticks")
	menu.bookmarks.opened = false
	menu.section = 1
	menu.refresh()
	menu.refresh_values()
	var captioned := []
	for operation in ["depth_render", "seek_mode", "video_auto_3d"]:
		for button in menu._buttons:
			if button.target == Menu.SETTINGS_TILE + Menu.OPERATIONS[1].find(operation) and not str(button.node.get_child(0).text).is_empty():
				captioned.append(operation)
	check(captioned.is_empty(), "Value refreshes leave no caption under choice-field tiles (it showed behind Fill gaps): %s" % [captioned])
	main._process_sticks(Vector2(.99, 0), Vector2(.99, 0), 0.1)
	check(host.calls.size() == calls, "Expanded settings cannot seek")
	menu.section = 0
	menu._mode_open = true
	menu.refresh()
	main._process_sticks(Vector2(.99, 0), Vector2(.99, 0), 0.1)
	check(host.calls.size() == calls, "Projection popup cannot seek")
	menu._mode_open = false
	menu.refresh()
	var original_recent: Node3D = main.recent_menu
	var library := Library.new()
	library.section = Library.Section.LOCAL
	for index in 30: library._local_entries.append({"uri": "file:///item%d.mp4" % index, "title": "Video %d" % index})
	root.add_child(library)
	main.recent_menu = library
	library.toggle()
	main._process_sticks(Vector2(0, -.99), Vector2(.99, 0), 0.3)
	check(library.scroll > 0 and host.calls.size() == calls, "Media library scrolls without controlling the current video")
	library.dismiss()
	main.recent_menu = original_recent
	library.free()
	# Actual ray timeline capture remains exclusive, including the other hand's stick.
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	var origin: Vector3 = menu.to_global(Vector3(0, -0.08, 0.1))
	var direction: Vector3 = -menu.global_basis.z
	main.test_rays.left_hand = [origin, direction]
	main.stick_controls.right_zooming = true
	check(main._update_menu_pointer("left_hand", true), "Timeline press starts a real pointer capture through Main")
	check(main.stick_controls.left_latched and main.stick_controls.right_latched and not main.stick_controls.right_zooming, "Capture suspends sticks immediately before the next process frame")
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(host.calls.size() == calls and not menu.allows_playback_sticks(), "Timeline drag blocks the other stick without submitting the preview")
	menu.release_pointer("left_hand", origin, direction, true)
	main.test_rays.clear()
	calls = host.calls.size()
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(video.control.target_ms == 60000 and host.calls.size() == calls, "Capture release submits its own target; held stick remains blocked until center")
	for property in ["_volume_hand", "_depth_hand", "_adjust_hand"]:
		menu.set(property, "left_hand")
		check(menu.has_pointer_capture() and not menu.allows_playback_sticks(), "Slider capture disables playback sticks: " + property)
		menu.set(property, "")
	menu.bookmarks.capture = {"hand": "left_hand"}
	check(menu.has_pointer_capture() and not menu.allows_playback_sticks(), "Bookmark press also captures playback input")
	menu.bookmarks.capture.clear()
	main.test_rays.left_hand = [origin, direction]
	main._update_menu_pointer("left_hand", true)
	main.test_rays.clear()
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(menu._seek_hand.is_empty() and host.calls.size() == calls, "Tracking cancellation before the first capture frame cannot turn a held stick into a seek")
	# Focus and hidden transport behavior share the same latch state.
	main.display.preview = false
	main.display.session_state = "session_visible"
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	main.display.preview = true
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(host.calls.size() == calls, "Focus recovery with a held stick waits for center")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	main._menu_touched_ms = Time.get_ticks_msec() - main.CONTROLS_HIDE_MS - 1
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), 0.1)
	check(menu.visible and menu._elapsed.text == "01:10" and Time.get_ticks_msec() - main._menu_touched_ms < 1000, "A visible-bar seek refreshes feedback and resets its hide timer")
	menu.dismiss()
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	main._process_sticks(Vector2(-.99, 0), Vector2.ZERO, 0.1)
	check(main.seek_feedback.target_ms == 60000 and video.control.target_ms == 60000, "Hidden transport jumps the same left -10s on the push")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	# Hover misses are not interaction, paused/awaiting seeks keep their controls visible.
	menu.toggle()
	video.control.reject()
	video.control.observe(50000, 120000)
	video.requested_play = false
	main._menu_touched_ms = Time.get_ticks_msec() - main.CONTROLS_HIDE_MS - 1
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	check(menu.visible, "Paused video does not hide controls")
	video.requested_play = true
	video.control.seek_absolute(55000)
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	check(menu.visible, "Queued seek keeps the target visible")
	video.control.take_pending()
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	check(menu.visible, "Waiting for a new source frame keeps controls visible")
	video.control.reject()
	main.test_rays.right_hand = [menu.to_global(Vector3(0, 0.025, 0.1)), direction]
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	check(menu.visible and Time.get_ticks_msec() - main._menu_touched_ms < 1000, "A real button hover resets the idle timer")
	main.test_rays.clear()
	main._menu_touched_ms = Time.get_ticks_msec() - main.CONTROLS_HIDE_MS - 1
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	check(not menu.visible and menu._hover.is_empty(), "Playing video hides after inactivity even when both rays recorded NONE")
