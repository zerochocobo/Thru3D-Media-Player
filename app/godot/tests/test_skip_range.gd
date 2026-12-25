extends SceneTree
## Skipping the opening and the ending: one setting per folder, where a film starts and ends, what
## follows it, the page that sets both lengths, and the marks on the time line.
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Skip := preload("res://scripts/skip_range.gd")
const Memory := preload("res://scripts/skip_range_memory.gd")
const FULL := 1500000
var checks := 0
var failures: Array[String] = []
var folder := ""

class Host extends RefCounted:
	var opens: Array = []
	var seeks: Array = []
	var next_id := 7
	func mpv_supported() -> bool: return true
	func open_mpv_video(uri: String, start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth: bool = false, _top_bottom: bool = false, exact: bool = false) -> int:
		opens.append([uri, start, exact]); next_id += 1
		return next_id
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func close_mpv_video(_id: int) -> void: pass
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, position: int, _depth: bool = false, _top_bottom: bool = false, exact: bool = false, _forward: bool = false) -> int:
		seeks.append([position, exact]); return 100 + seeks.size()

class ProbeMain extends Main:
	var opened: Array = []
	func _open_queued_video(item: Dictionary, _automatic: bool) -> void:
		opened.append(str(item.uri)); video.open_local(str(item.uri), "", 0, true, false, "", item.get("metadata", {}))
	func _on_video_playback_failed() -> void: pass

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func fresh_video(name: String) -> Node3D:
	var video := Video.new()
	for store in [video.skip_range.memory, video.recent_files, video.mode_memory, video.picture_memory, video.track_memory]: store.directory = folder.path_join(name)
	video.platform = Host.new()
	root.add_child(video); video.set_process(false)
	return video

func at(video: Node3D, position: int, duration: int = FULL, playing: bool = true) -> void:
	video._waiting_first = false; video._pending_revision.clear()
	video.control.first_frame(position); video.control.observe(position, duration)
	video.media.state = "playing" if playing else "paused"; video.requested_play = playing
	video.media.playback = {"details": {"seekable": "yes", "partially_seekable": "no"}}
	video.skip_range.tick()

func _initialize() -> void: call_deferred("run")

func run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	folder = ProjectSettings.globalize_path("res://../../build/output/skip-range-host/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(folder)
	keys(); stored(); starting(); ending(); following(); page()
	for message in failures: printerr("FAIL " + message)
	print("SKIP RANGE checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func keys() -> void:
	for scheme in ["file:///sdcard/Movies/", "smb://nas/share/", "cloud://baidu/tv/"]:
		var one := Memory.folder_of(scheme + "Show/S01E01.mkv")
		check(not one.is_empty() and one == Memory.folder_of(scheme + "Show/S01E02.mkv"), "Episodes of a folder share one key: " + scheme)
		check(one != Memory.folder_of(scheme + "Other/S01E01.mkv"), "Another folder has its own: " + scheme)
	var searched := {"type": "cloud", "path": "/elsewhere", "stack": [{"id": "/elsewhere", "title": ""}]}
	check(Memory.folder_of("cloud://baidu/tv/Show/1.mkv", searched) == Memory.folder_of("cloud://baidu/tv/Show/1.mkv"), "A film found by search belongs to its own folder")
	var season := {"type": "server", "server_id": "s", "library_id": "tv", "folder_path": [{"id": "series"}, {"id": "s1"}], "item_id": "e1"}
	var episode := "medialib://s/scene/e1"
	check(Memory.folder_of(episode, season) == Memory.folder_of("medialib://s/scene/e2", {"type": "server", "server_id": "s", "folder_path": []}, {"season_id": "s1"}),
		"An episode belongs to its season from the library, the home page or Recent")
	check(Memory.folder_of(episode, season) != Memory.folder_of(episode, season.merged({"server_id": "t"}, true)), "Servers are kept apart")
	check(Memory.folder_of(episode).is_empty() and Memory.folder_of("content://documents/1").is_empty() and Memory.folder_of("https://example.com/a.mp4").is_empty(), "Without a known folder a film stands alone")
	check(Skip.disc("file:///a/Film.ISO") and Skip.disc("file:///a/VIDEO_TS/VIDEO_TS.IFO") and Skip.disc("file:///a/Film/BDMV") and not Skip.disc("file:///a/iso.mkv"), "Discs have titles of their own")

func stored() -> void:
	var store := Memory.new(folder.path_join("store")); store.load_saved()
	var value := {"enabled": true, "intro_ms": 90000, "outro_ms": 45000}
	store.place("file:///tv/a/1.mkv", {}, {})
	check(store.remember("file:///tv/a/1.mkv", value) and store.save(), "Saved")
	var again := Memory.new(folder.path_join("store")); again.load_saved()
	check(again.lookup("file:///tv/a/2.mkv") == value and again.lookup("file:///tv/b/1.mkv").is_empty(), "The next episode reads it after a restart, other folders do not")
	check(again.relocate_and_save("file:///tv/a/1.mkv", "file:///tv/b/1.mkv") and again.lookup("file:///tv/a/2.mkv") == value and again.lookup("file:///tv/b/1.mkv").is_empty(), "Moving a file leaves the folder's setting behind")
	again.move_folder("file:///tv/a/-", "file:///tv/c/-")
	check(again.lookup("file:///tv/c/2.mkv") == value and again.lookup("file:///tv/a/2.mkv").is_empty(), "Renaming the folder takes it along")
	for bad in [{}, {"enabled": 1, "intro_ms": 0, "outro_ms": 0}, {"enabled": true, "intro_ms": -1, "outro_ms": 0}, {"enabled": true, "intro_ms": NAN, "outro_ms": 0}, {"enabled": true, "intro_ms": 0, "outro_ms": Memory.LONGEST_MS + 1}]:
		check(not again.remember("file:///tv/d/1.mkv", bad), "Refused: " + str(bad))
	again.remember("smb://nas/tv/1.mkv", value)
	check(again.purge_scope(true) and again.lookup("smb://nas/tv/1.mkv").is_empty() and again.lookup("file:///tv/c/2.mkv") == value, "Clearing network settings keeps local folders")
	var connected := "usb://session/disk/Show/1.mkv"
	var identity := "usb://stable/" + "a".repeat(64) + "/Show/1.mkv"
	again.place(connected, {}, {}); again.register_usb_identity(connected, identity); again.place(connected, {}, {})
	again.remember(connected, value)
	var replugged := Memory.new(folder.path_join("store")); again.save(); replugged.load_saved()
	replugged.register_usb_identity("usb://later/disk/Show/2.mkv", identity.replace("1.mkv", "2.mkv"))
	check(replugged.lookup("usb://later/disk/Show/2.mkv") == value, "A USB folder is known again after reconnecting")

func starting() -> void:
	var video := fresh_video("start"); var host: Host = video.platform; var skip: Skip = video.skip_range
	video.open_local("file:///tv/a/1.mkv", "1"); at(video, 0)
	check(host.opens.back() == ["file:///tv/a/1.mkv", 0, false] and skip.available() and not skip.active(), "A folder starts without skipping")
	skip.set_length(Skip.INTRO, 90.4); skip.set_length(Skip.OUTRO, 9999.0)
	check(skip.enabled and skip.intro_ms == 90000 and skip.outro_ms == Memory.LONGEST_MS, "Whole seconds within the limit; setting a length switches it on")
	skip.set_length(Skip.OUTRO, 60.0); at(video, 5000)
	check(host.seeks.is_empty() and skip.commit(), "Setting it never moves the film that is playing")
	video.open_local("file:///tv/a/2.mkv", "2")
	check(host.opens.back() == ["file:///tv/a/2.mkv", 90000, true], "The next episode opens right after the opening")
	check(skip.caption(Time.get_ticks_msec()).is_empty(), "Nothing is said before a picture is there")
	at(video, 90000)
	check(host.seeks.is_empty() and skip.caption(Time.get_ticks_msec()) == "Intro skipped" and skip.start_ms() == 90000 and skip.end_ms() == FULL - 60000, "It says so once and knows both ends")
	video.open_local("file:///tv/a/3.mkv", "3", 700000)
	check(host.opens.back() == ["file:///tv/a/3.mkv", 700000, false], "A resumed film keeps its place")
	at(video, 700000)
	video.open_local("file:///tv/a/3.mkv", "3", 12000, false); at(video, 12000)
	check(host.opens.back()[1] == 12000 and skip.enabled and host.seeks.is_empty(), "Reopening the decoder keeps place and setting")
	video.open_local("file:///tv/a/trailer.mkv", "t"); at(video, 40000, 40000)
	check(host.opens.back()[1] == 90000 and host.seeks == [[0, true]] and not skip.active(), "A clip too short to be an episode plays whole")
	at(video, 39000, 40000)
	check(not skip.ended, "and to its own end")
	video.open_local("file:///tv/b/1.mkv", "b"); at(video, 0)
	check(host.opens.back()[1] == 0 and not skip.enabled and skip.intro_ms == 90000 and skip.outro_ms == 60000, "Another folder is off and offers the lengths used last")
	video.open_local("file:///tv/a/Film.iso", "disc"); at(video, 0)
	check(host.opens.back()[1] == 0 and not skip.available(), "A disc image is left alone")
	video.open_local("file:///tv/a/4.mkv", "4", 0, true, false, "", {"web_handoff": true})
	check(host.opens.back()[1] == 0 and not skip.available(), "So is a page's video")
	video.open_local("file:///tv/a/5.mkv", "5"); at(video, 90000); skip.set_enabled(false); skip.commit()
	video.open_local("file:///tv/a/6.mkv", "6"); at(video, 0)
	check(host.opens.back()[1] == 0 and not skip.enabled and skip.intro_ms == 90000, "Switched off for the folder, lengths kept")
	var usb := "usb://s/disk/Show/1.mkv"; var identity := "usb://stable/" + "b".repeat(64) + "/Show/"
	video.open_local(usb, "u"); at(video, 0); skip.usb_identity(identity + "1.mkv")
	skip.set_length(Skip.INTRO, 30); skip.set_length(Skip.OUTRO, 0); skip.commit()
	host.seeks.clear(); video.open_local("usb://t/disk/Show/2.mkv", "u2"); at(video, 0)
	check(host.seeks.is_empty(), "A drive not recognised yet starts at the beginning")
	skip.usb_identity(identity + "2.mkv"); skip.tick()
	check(host.seeks == [[30000, true]], "and skips as soon as it is")
	video.close_video(); video.free()

func ending() -> void:
	var video := fresh_video("end"); var host: Host = video.platform; var skip: Skip = video.skip_range
	var completed: Array = []
	video.playback_completed.connect(func(): completed.append(true))
	video.open_local("file:///tv/a/1.mkv", "1"); at(video, 0)
	skip.set_length(Skip.INTRO, 90); skip.set_length(Skip.OUTRO, 60); skip.commit()
	var mark := FULL - 60000
	at(video, mark - 200); check(completed.is_empty() and not video.playback_end_ready(), "Before the ending the film just plays")
	at(video, mark + 40)
	check(completed.size() == 1 and video.playback_end_ready(), "Reaching the ending ends the film")
	at(video, mark + 80); video._process_playback_end()
	check(completed.size() == 1, "once")
	skip.hold()
	check(not video.requested_play and not video.playback_end_ready() and skip.caption(Time.get_ticks_msec()) == "Outro skipped", "With nothing to follow it stops there")
	at(video, mark + 120)
	check(completed.size() == 1 and video.requested_play, "Playing on shows the ending")
	video.seek_absolute(mark - 5000); at(video, mark - 5000); at(video, mark + 40)
	check(completed.size() == 2, "Seeking back and playing into it ends the film again")
	video.seek_absolute(mark + 20000); at(video, mark + 20000)
	check(completed.size() == 2 and not video.playback_end_ready(), "Seeking into the ending shows it")
	video.seek_absolute(mark - 1000); at(video, mark - 1000); at(video, mark + 40, FULL, false)
	check(completed.size() == 2, "A paused film ends nothing")
	video.seek_absolute(mark - 1000); at(video, mark - 1000); skip.editing = true; at(video, mark + 40)
	check(completed.size() == 2, "Nor does moving the mark under the picture")
	skip.editing = false; at(video, mark + 80)
	check(completed.size() == 2, "not even after the page is left")
	video.seek_absolute(mark - 1000); at(video, mark - 1000); video.loop_enabled = true; host.seeks.clear(); at(video, mark + 40)
	check(completed.size() == 2 and host.seeks == [[90000, true]], "Repeating goes back to the end of the opening")
	video.loop_enabled = false; at(video, 90000)
	video.media.state = "ended"; video.requested_play = false; host.seeks.clear(); video.toggle_play()
	check(host.seeks == [[90000, true]], "So does starting over from the last frame")
	at(video, 90000)
	check(skip.over(mark + 1) and not skip.over(mark - 1), "Left in the ending counts as seen")
	at(video, mark + 1000)
	video.recent_files.opened(video.local_uri, "1", true)
	video.recent_files.save_progress(video.local_uri, mark + 1000, FULL, skip.over(mark + 1000), true)
	check(video.recent_files.resume_position(video.local_uri) == 0, "and is not resumed there")
	completed.clear(); skip.set_enabled(false); at(video, mark - 100); at(video, mark + 100)
	check(completed.is_empty() and skip.end_ms() == FULL and not skip.over(mark + 1), "Switched off nothing is skipped")
	video.close_video(); video.free()

func following() -> void:
	var main := ProbeMain.new()
	main.settings_path = folder.path_join("follow.cfg")
	main.video = fresh_video("follow")
	var video: Node3D = main.video; var skip: Skip = video.skip_range
	main.video_queue.assign([{"uri": "file:///tv/a/1.mkv", "title": "1"}, {"uri": "file:///tv/a/2.mkv", "title": "2"}])
	video.playback_completed.connect(main._on_video_completed)
	video.open_local("file:///tv/a/1.mkv", "1"); at(video, 0)
	main._on_playback_adjustment(Skip.INTRO, 80.0); main._on_playback_adjustment(Skip.OUTRO, 30.0); main._save_skip_range()
	check(main.settings.get_value("video", "skip_intro_seconds") == 80 and main.settings.get_value("video", "skip_outro_seconds") == 30, "The lengths used last are kept")
	var mark := FULL - 30000
	main.playback_mode = "sequence"; at(video, mark - 100); at(video, mark + 10)
	main._advance_completed_video(video.local_uri, video.media.session_id, video.control.sequence)
	check(main.opened == ["file:///tv/a/2.mkv"] and video.platform.opens.back() == ["file:///tv/a/2.mkv", 80000, true], "The next episode follows at the ending, past its own opening")
	check(video.recent_files.resume_position("file:///tv/a/1.mkv") == 0, "The first one counts as seen")
	at(video, 80000); at(video, mark - 100); at(video, mark + 10)
	main._advance_completed_video(video.local_uri, video.media.session_id, video.control.sequence)
	check(main.opened.size() == 1 and not video.requested_play, "After the last one playback stops")
	video.seek_absolute(mark - 5000); main.playback_mode = "single"; at(video, mark - 5000); at(video, mark + 10)
	check(main.opened.size() == 1 and not video.requested_play, "Playing one film stops there as well")
	main._on_player_setting(Skip.SWITCH, false)
	check(not skip.enabled and not skip.memory.lookup("file:///tv/a/9.mkv").enabled, "The switch is saved for the folder")
	check(main._video_file_memories().has(skip.memory), "Clearing per-file settings clears it too")
	var later := ProbeMain.new(); later.settings_path = main.settings_path; later.settings.load(main.settings_path); later.video = fresh_video("later"); later._restore_skip_range()
	check(later.video.skip_range.last == Vector2i(80000, 30000), "A new folder offers them after a restart")
	for app in [main, later]:
		app.video.close_video(); app.video.free(); app.video = null; app.free()

func button(menu: Node3D, target: int) -> Dictionary:
	for row in menu._buttons:
		if row.target == target: return row
	return {}

func click(menu: Node3D, target: int) -> bool:
	var row := button(menu, target)
	if row.is_empty() or not row.enabled: return false
	var origin: Vector3 = row.node.to_global(Vector3(0, 0, 1)); var direction: Vector3 = -row.node.global_basis.z
	menu.press_pointer("right", origin, direction, true); menu.release_pointer("right", origin, direction, true)
	return true

func page() -> void:
	for modern in [false, true]: page_in("modern" if modern else "classic", modern)

func page_in(layout: String, modern: bool) -> void:
	var video := fresh_video("page-" + layout); var skip: Skip = video.skip_range
	var main := Main.new(); main.settings_path = folder.path_join(layout + ".cfg"); main.video = video
	var menu: Node3D = (preload("res://scripts/modern_ui/player.gd") if modern else Menu).new()
	if modern: menu.ui_prefs.layout = "modern"
	root.add_child(menu); menu.set_process(false)
	menu.state_provider = func():
		return {"has_video": true, "title": "Episode", "geometry": 0, "source_uri": video.local_uri, "duration_ms": video.control.duration_ms, "position_ms": video.control.observed_position_ms,
			"playing": true, "seek_mode": "speed", "playback_speed": 1.0, "skip_range": skip.snapshot(), "skip_intro": skip.intro_ms / 1000, "skip_outro": skip.outro_ms / 1000}
	menu.setting_requested.connect(main._on_player_setting); menu.adjustment_requested.connect(main._on_playback_adjustment)
	video.open_local("file:///tv/%s/1.mkv" % layout, "1"); at(video, 88000)
	menu.visible = true; menu.section = 1; menu.refresh()
	check(button(menu, Menu.SKIP_RANGE).get("value_label").text == "Off", layout + ": the row says it is off")
	check(is_equal_approx(menu._progress.position.x - menu._progress.mesh.size.x / 2, -menu.BAR_SEEK / 2) and not menu._skip_marks[0][0].visible and not menu._skip_marks[1][1].visible, layout + ": a plain time line")
	check(click(menu, Menu.SKIP_RANGE) and menu.setting_skip_range() and menu._adjust_rows.has(Menu.SKIP_INTRO) and menu._adjust_rows.has(Menu.SKIP_OUTRO), layout + ": its page has both sliders")
	check(button(menu, Menu.SKIP_INTRO_HERE).enabled and not button(menu, Menu.SKIP_OUTRO_HERE).enabled and str(menu._tips[Menu.SKIP_OUTRO_HERE]).contains("5"), layout + ": the ending cannot start this early, and the tip says why")
	check(click(menu, Menu.SKIP_INTRO_HERE) and skip.intro_ms == 88000 and skip.enabled, layout + ": the opening ends at the picture shown")
	menu.refresh()
	check(menu._adjust_rows[Menu.SKIP_INTRO].label.text == "01:28", layout + ": as minutes and seconds")
	check(click(menu, Menu.NUDGE_UP + Menu.SKIP_INTRO) and skip.intro_ms == 89000 and click(menu, Menu.NUDGE_DOWN + Menu.SKIP_INTRO) and skip.intro_ms == 88000, layout + ": − and + move one second")
	var row: Dictionary = menu._adjust_rows[Menu.SKIP_OUTRO]
	for fraction in [0.2, 1.0, 0.0, 0.3]:
		var point := Vector3(row.left + row.width * fraction, row.button.rect.get_center().y, 1)
		menu.press_pointer("right", menu.to_global(point), -menu.global_basis.z, true); menu.release_pointer("right", menu.to_global(point), -menu.global_basis.z, true)
		check(skip.outro_ms == roundi(300 * fraction) * 1000, layout + ": the track reaches %s" % fraction)
	menu.refresh_values()
	var start: float = -menu.BAR_SEEK / 2 + menu.BAR_SEEK * 88000 / FULL; var end: float = -menu.BAR_SEEK / 2 + menu.BAR_SEEK * (FULL - 90000) / FULL
	check(menu._skip_marks[0][1].visible and is_equal_approx(menu._skip_marks[0][1].position.x, start) and is_equal_approx(menu._skip_marks[1][1].position.x, end), layout + ": ticks where the film starts and ends")
	check(absf(menu._skip_marks[1][0].position.x + menu._skip_marks[1][0].mesh.size.x / 2 - menu.BAR_SEEK / 2) < 0.0001 and absf(menu._skip_marks[0][0].mesh.size.x - menu.BAR_SEEK * 88000 / FULL) < 0.0001, layout + ": the skipped parts reach the ends of the line")
	at(video, 750000); menu.refresh_values()
	check(absf(menu._progress.position.x - menu._progress.mesh.size.x / 2 - start) < 0.0001 and absf(menu._thumb.position.x) < 0.0001, layout + ": progress runs from the opening's end")
	at(video, 20000); menu.refresh_values()
	check(not menu._progress.visible and menu._thumb.position.x < start, layout + ": inside the opening only the knob moves")
	menu.navigate_back()
	check(not menu._skip_open and menu.section == 1 and button(menu, Menu.SKIP_RANGE).get("value_label").text == "01:28 / 01:30", layout + ": back on the first page the row shows both lengths")
	video.open_local("file:///tv/%s/Film.iso" % layout, "disc"); at(video, 0); menu.refresh()
	check(button(menu, Menu.SKIP_RANGE).is_empty(), layout + ": a disc has no such row")
	menu.free(); main.video = null; main.free(); video.close_video(); video.free()
