extends SceneTree
## Resolution and frame rate for list rows (media_facts.gd): kept, made stale, cleared, shown.
const Facts := preload("res://scripts/media_facts.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Info := preload("res://scripts/library_presentation.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var folder := "user://test_media_facts/%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("facts.bin")
	Privacy.vault = null; Privacy.configure("all")
	Facts.reset_for_test(path)

	check(Facts.fps_text(23.976024) == "23.976" and Facts.fps_text(29.97003) == "29.97" and Facts.fps_text(60.0) == "60" and Facts.fps_text(59.94006) == "59.94",
		"Frame rates keep three decimals at most and drop trailing zeros")
	check(Facts.caption({"width": 3840, "height": 2160, "fps": 59.94}) == "3840×2160 · 60 fps", "Video caption: a whole frame rate")
	check(Facts.caption({"fps": 23.976}) == "24 fps" and Facts.caption({"fps": 29.9}) == "30 fps" and Facts.caption({"fps": 24.96}) == "25 fps" and Facts.caption({"fps": 0.3}) == "1 fps",
		"Lists round the rate: 23.976 is 24, an average of 29.9 is 30")
	check(Facts.caption({"kind": "image", "width": 6000, "height": 4000, "fps": 10.0}) == "6000×4000", "A picture has no frame rate")
	check(Facts.caption({"width": 0, "height": 0, "fps": 25.0}) == "25 fps", "Only the known half")

	# [width, height, what the card says]
	for film in [[3840, 2160, "4K"], [4096, 2160, "4K"], [3840, 1600, "4K"], [2880, 2160, "4K"], [3840, 2880, "4K"], [1920, 1080, ""], [2560, 1440, ""],
			[7680, 4320, "8K"], [7680, 3840, "8K"], [8192, 4096, "8K"], [8640, 4320, "8K"], [5760, 2880, "6K"], [6144, 3072, "6K"], [5120, 2560, "5K"], [5400, 2700, "5K"],
			[7168, 3584, "7K"], [3840, 1920, "4K"], [3840, 3840, "4K"], [11520, 5760, "12K"], [16384, 8192, "16K"],
			[3840, 1080, ""], [3840, 804, ""], [7680, 2160, "4K"], [3840, 4320, "4K"], [1920, 2160, ""],
			[1080, 1920, ""], [2160, 3840, "4K"], [0, 2160, ""], [3840, 0, ""]]:
		check(Facts.definition({"width": film[0], "height": film[1]}) == film[2], "%d×%d is called \"%s\", not \"%s\"" % [film[0], film[1], film[2], Facts.definition({"width": film[0], "height": film[1]})])
	check(Facts.definition({"kind": "image", "width": 8000, "height": 6000}).is_empty() and Facts.definition({}).is_empty(), "Only a film has one")

	var details := {"video_stream": {"codec": "hevc", "width": "3840", "height": "2160", "fps": "59.940"},
		"container_fps": "59.940060", "duration_seconds": "120.5", "file_size": "1000", "color_transfer": "pq"}
	var played := Facts.from_playback(details, {"width": 7680, "height": 2160})
	check(played.width == 3840 and played.height == 2160 and is_equal_approx(played.fps, 59.94) and played.codec == "hevc"
		and played.duration_ms == 120500 and played.size == 1000 and played.hdr == "HDR10", "Playback reports the stream's own size, rate and HDR")
	check(Facts.from_playback({"dolby_vision_profile": "8", "color_transfer": "pq"}, {"width": 10, "height": 10}).hdr == "Dolby Vision", "Dolby Vision is named before PQ")
	check(Facts.from_playback({}, {"width": 1920, "height": 1080}).width == 1920, "The decoder's format stands in for a missing stream size")

	var uri := "file:///sdcard/Movies/a.mp4"
	check(Facts.remember(uri, played), "Playback facts are kept")
	check(Facts.lookup(uri, 1000, -1).width == 3840, "Same size answers")
	check(Facts.lookup(uri, 2000, -1).is_empty(), "A different size is another file")
	check(Facts.lookup(uri).width == 3840, "Rows without a size still answer")
	Facts.remember(uri, {"kind": "video", "width": 3840, "height": 2160, "size": 1000, "modified": 55})
	check(is_equal_approx(float(Facts.lookup(uri, 1000, 55).fps), 59.94), "Later facts add to earlier ones")
	check(Facts.lookup(uri, 1000, 56).is_empty(), "A changed modified time is another file")
	Facts.remember(uri, {"kind": "video", "width": 1280, "height": 720, "size": 3000})
	check(Facts.lookup(uri, 3000).width == 1280 and float(Facts.lookup(uri, 3000).get("fps", 0.0)) == 0.0, "A changed file starts over")
	check(not Facts.remember("file:///x.mp4", {"kind": "video"}), "Nothing known is not an entry")

	var network := "smb://nas/b.mkv"
	Facts.remember(network, {"kind": "video", "width": 1920, "height": 1080, "fps": 24.0})
	Facts.finish()
	check(FileAccess.file_exists(path), "Written to disk")
	Facts.reset_for_test(path)
	check(Facts.lookup(network).width == 1920 and Facts.lookup(uri).width == 1280, "Read back after a restart")

	Privacy.configure("local")
	var hidden := "smb://nas/c.mkv"
	Facts.remember(hidden, {"kind": "video", "width": 640, "height": 480})
	Facts.finish()
	Facts.reset_for_test(path)
	check(Facts.lookup(hidden).is_empty() and Facts.lookup(uri).width == 1280, "Local-only history keeps network facts for this run only")
	Facts.remember(hidden, {"kind": "video", "width": 640, "height": 480})
	Facts.clear_memory()
	check(Facts.lookup(hidden).is_empty() and Facts.lookup(uri).width == 1280, "The favorites lock drops what was only held")
	Privacy.configure("all")

	Facts.clear(true)
	check(Facts.lookup(network).is_empty() and Facts.lookup(uri).width == 1280, "Clearing network history keeps this device's files")
	Facts.relocate(uri, "file:///sdcard/Movies/renamed.mp4")
	check(Facts.lookup(uri).is_empty() and Facts.lookup("file:///sdcard/Movies/renamed.mp4").width == 1280, "A rename carries the facts")
	Facts.forget("file:///sdcard/Movies/renamed.mp4")
	check(Facts.lookup("file:///sdcard/Movies/renamed.mp4").is_empty(), "Forgotten with its picture")

	Facts.remember("file:///sdcard/Movies/d.mp4", {"kind": "video", "width": 3840, "height": 2160, "fps": 23.976, "size": 2147483648})
	var row := {"title": "d.mp4", "uri": "file:///sdcard/Movies/d.mp4", "kind": "video", "size": 2147483648, "duration_ms": 65000, "modified": 0}
	check(Info.info(row).subtitle == "2.0 GB · 1:05 · 3840×2160 · 24 fps", "List row: size, length, resolution, frame rate")
	check(Info.info(row).badge == "4K · 2.0 GB", "A card names the definition before its size")
	check(Info.info(row, null, true).badge == "4K · 2.0 GB", "and among the recent ones")
	row = {"title": "p.jpg", "uri": "file:///p.jpg", "kind": "image", "size": 1048576, "width": 6000, "height": 4000}
	check(Info.info(row).subtitle == "1.0 MB · 6000×4000", "Picture row: size and resolution")
	row = {"title": "e.mp4", "uri": "file:///sdcard/Movies/e.mp4", "kind": "video", "size": 10}
	check(Info.info(row).subtitle == "1 KB", "Unknown files show nothing extra")
	check(Info.info(row).badge == "1 KB", "nor do their cards")
	row = {"title": "f.mp4", "uri": "file:///f.mp4", "kind": "video", "width": 1920, "height": 1080, "fps": 50.0}
	check(Info.info(row).subtitle == "1920×1080 · 50 fps", "A listing's own values are shown as they come")
	Facts.clear()
	check(not FileAccess.file_exists(path), "Clearing everything removes the file")

	print("Media facts: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("  FAIL ", failure)
	quit(1 if not failures.is_empty() else 0)
