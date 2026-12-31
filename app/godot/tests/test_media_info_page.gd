extends SceneTree
## The grouped info page (media_info_page.gd): what it says, and that missing, mistyped or odd
## values only leave rows out. EXIF shooting details from built JPEG bytes, damaged ones included.
const Page := preload("res://scripts/media_info_page.gd")
const ImageInfo := preload("res://scripts/image_info.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: call_deferred("run")

func rows(page: Dictionary) -> Dictionary:
	var found := {}
	for side in ["left", "right"]:
		for card in page.get(side, []):
			for row in card.rows:
				if row is Array: found[str(row[0])] = str(row[1])
				else: found[card.title + ":" + str(found.size())] = str(row.line) + ("*" if row.get("current", false) else "")
	return found

func titles(page: Dictionary) -> Array:
	var found := []
	for side in ["left", "right"]:
		for card in page.get(side, []): found.append(card.title)
	return found

func lines(page: Dictionary, title: String) -> Array:
	for side in ["left", "right"]:
		for card in page.get(side, []):
			if card.title == title: return card.rows.map(func(row): return str(row.line) + ("*" if row.get("current", false) else ""))
	return []

func run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	check(Page.clean("a\u0001b\nc\td\u007fe\u0085f") == "a b c d e f", "Control characters become spaces")
	check(Page.clean(null) == "" and Page.clean(12) == "12" and Page.clean("x".repeat(500), 10).length() == 10, "Any value, bounded")
	check(Page.number("59.940") > 59.9 and Page.number("abc") == 0.0 and Page.number(null) == 0.0 and Page.number([1]) == 0.0, "Numbers from strings only when they are numbers")
	check(Page.ratio(7680, 3840) == "2:1" and Page.ratio(3840, 2160) == "16:9" and Page.ratio(1920, 804) == "2.39:1" and Page.ratio(0, 5) == "", "Aspect ratio")
	check(Page.codec_name("hevc", "Main 10") == "HEVC Main 10" and Page.codec_name("dts", "DTS-HD MA") == "DTS-HD MA" and Page.codec_name("", "") == "", "Codec names")
	check(Page.bitrate(1000000000, 1000) == "8.0 Mbps" and Page.bitrate(100000, 10) == "80 kbps" and Page.bitrate(10, 0) == "", "Average bitrate")
	check(Page.frame_rate(23.976024) == "23.976 fps (24000/1001)" and Page.frame_rate(29.97003) == "29.97 fps (30000/1001)" and Page.frame_rate(25.0) == "25 fps"
		and Page.frame_rate(29.9) == "29.9 fps" and Page.frame_rate(24.96) == "24.96 fps" and Page.frame_rate(0.0) == "" and Page.frame_rate(NAN) == "", "Info page: the exact rate, and its broadcast fraction")
	check(Page.channels(6) == "6 channels" and Page.channels(8) == "8 channels" and Page.channels(0) == "", "No invented speaker roles")
	check(Page.channels(8, "7.1") == "7.1" and Page.channels(6, "5.1(side)") == "5.1 (side)" and Page.channels(8, "7.1(wide)") == "7.1 (wide)", "Known speaker layouts")
	check(Page.channels(6, "7.1") == "6 channels" and Page.channels(4, "ambisonic 1") == "4 channels", "Conflicting or unknown layouts keep the count")
	check(Page.channels(12, "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr") == "7.1.4" and Page.channels(8, "7.1(top)") == "5.1.2"
		and Page.channels(8, "fl-fr-fc-lfe-sl-sr-tsl-tsr") == "5.1.2" and Page.channels(6, "fl-fr-fc-lfe-bl-br-tfl-tfr") == "6 channels", "Speakers above are counted last")
	check(Page.audio_path({"audio_input_layout": "fl-fr-fc-lfe-bl-br-sl-sr-tfl-tfr-tbl-tbr", "audio_channels": 12, "audio_output_layout": "stereo", "audio_output_channels": 2}) == "7.1.4 → Stereo audio", "A long list of speakers is not cut")
	check(Page.audio_path({"audio_input_layout": "stereo", "audio_output_layout": "stereo"}) == "2.0", "No redundant stereo arrow")
	check(Page.audio_path({"audio_output_layout": "stereo"}, {"channels": 6, "layout_supported": false}) == "6 channels · Unavailable", "Rejected layout has no implied output")
	check(Page.audio_summary({"audio_input_layout": "7.1", "audio_output_layout": "stereo", "audio_channels": 8, "audio_output_channels": 2,
		"audio_codec": "pcm_s24le", "audio_samplerate": 48000}) == "LPCM · 7.1 → Stereo audio · 48 kHz", "Music uses the same live audio format")

	check(Page.place("file:///storage/emulated/0/Movies/VR/a%20b.mp4") == "Local files / Movies / VR", "Local folders under the storage root")
	check(Page.place("smb://user:secret@nas/share/films/a.mkv") == "nas / share / films", "Never the user name or password")
	check(Page.place("https://cdn.example.com/token/abcdef/video.mp4?sig=1") == "cdn.example.com", "Web addresses show the host only")
	check(Page.place("content://media/external/video/5") == "", "Nothing useful, nothing shown")
	check(Page.place("file:///a/b/c/d/e/f/g/x.mp4").begins_with("…"), "Deep folders keep the nearest ones")
	check(Page.extension_name("", "Movie.MKV") == "MKV" and Page.extension_name("", "bad.m\nkv") == "" and Page.extension_name("", "none") == "", "Format from the name")

	var details := {"video_stream": {"codec": "hevc", "width": "7680", "height": "3840", "fps": "59.940", "profile": "Main 10"},
		"codec": "hevc (H.265 / HEVC)", "hwdec_current": "mediacodec", "color_transfer": "pq", "file_size": "1000000000", "audio_track_id": "2",
		"audio_channels": "6", "audio_samplerate": "48000", "audio_input_layout": "5.1", "audio_output_layout": "stereo", "audio_output_channels": "2",
		"audio_tracks": [{"id": 1, "language": "jpn", "codec": "aac", "layout": "stereo", "channels": 2, "samplerate": 48000},
			{"id": 2, "language": "eng", "title": "Director\u0001s cut\n", "codec": "eac3", "channels": 6, "samplerate": 48000}, "junk", null],
		"subtitle_tracks": [{"id": 3, "language": "chi", "codec": "subrip", "external": true}, {"id": 4, "language": "", "codec": "hdmv_pgs_subtitle"}]}
	var state := {"title": "Alps.mp4", "source_uri": "file:///sdcard/Movies/VR/Alps.mp4", "media_details": details, "duration_ms": 1000000,
		"position_ms": 61000, "stereo": true, "geometry": 1, "subtitle_track": 3, "shown_picture": {"size": [3840, 1920], "reduced": true}}
	var page := Page.video_page(state)
	var found := rows(page)
	check(titles(page) == ["Video", "Now playing", "File", "Audio", "Subtitles"], "Video page groups")
	check(found.get("Resolution") == "7680×3840 (2:1)" and found.get("Frame rate") == "59.94 fps (60000/1001)" and found.get("Codec") == "HEVC Main 10", "Video card")
	check(found.get("Dynamic range") == "HDR10" and found.get("Average bitrate") == "8.0 Mbps" and found.get("Stereo") == "Side by side 3D · VR180", "Colour, bitrate, layout")
	check(found.get("Position") == "1:01 / 16:40" and found.get("Decoding") == "Hardware decoding", "Now playing card")
	check(page.place == "Local files / Movies / VR" and found.get("Format") == "MP4", "Where and what")
	check(lines(page, "Audio") == ["Japanese · AAC · 2.0 · 48 kHz", "Director s cut · English · E-AC-3 · 5.1 → Stereo audio · 48 kHz*"], "Only the active track shows actual output")
	check(lines(page, "Subtitles") == ["Chinese · SRT · External*", "Track 4 · PGS · Embedded"], "Subtitle tracks")
	check(not MediaPage_key_changes(state), "The page's key ignores the moving position")
	var dv := {"media_details": {"dolby_vision_profile": "7", "dolby_vision_el_type": "FEL",
		"fel_frames": 240, "fel_base_frames": 4, "dolby_color_path": "GPU_P7_FEL_to_SDR"},
		"shown_picture": {"fel_composited": true}}
	var active := Page.video_page(dv)
	check(rows(active).get("Dynamic range") == "Dolby Vision P7 FEL" and rows(active).get("Enhancement layer") == "Applied", "FEL on the displayed frame")
	dv.shown_picture.fel_composited = false
	check(Page.live_text(dv, "dv_layer") == "Base layer only" and Page.page_key(active) == Page.page_key(Page.video_page(dv)), "A fallback updates the live label without rebuilding the page")
	dv.shown_picture.clear()
	check(Page.live_text(dv, "dv_layer") == "Unconfirmed", "Cumulative counters cannot prove that the current image uses FEL")
	dv.media_details.dolby_vision_el_type = "MEL"
	var minimal := rows(Page.video_page(dv))
	check(minimal.get("Dynamic range") == "Dolby Vision P7 MEL" and minimal.get("Enhancement layer") == "No picture residual", "MEL is identified separately from decoder failure")
	dv.media_details.erase("dolby_vision_el_type")
	dv.media_details.fel_enabled = false
	var disabled := rows(Page.video_page(dv))
	check(disabled.get("Dynamic range") == "Dolby Vision P7" and disabled.get("Enhancement layer") == "Base layer only", "Unsupported device does not infer MEL")
	for profile in [5, 8, 20]:
		dv.media_details.dolby_vision_profile = profile
		var single := rows(Page.video_page(dv))
		check(single.get("Dynamic range") == "Dolby Vision P%d" % profile and not single.has("Enhancement layer"), "No P7 state on other profiles")
	var bar := state.merged({"has_video":true, "output_fps":60, "alpha_mask_fps":18, "picture_quality":true, "picture_quality_available":true})
	check(Page.video_bar_caption(bar) == "7680×3840  59.94 fps   →   3840×1920  60 fps", "Bar keeps exact source rate and uses video output, not masks")
	bar.shown_picture = {"size":[7680,3840]}
	for fps in [0,59,60,61]:
		bar.output_fps = fps
		check(Page.video_bar_caption(bar) == "7680×3840  59.94 fps", "No duplicate group from a one-frame difference")
	bar.output_fps = 30
	check(Page.video_bar_caption(bar).ends_with("→   7680×3840  30 fps"), "A change in rate alone is visible")
	bar.media_details = {"video_stream":{"width":12, "fps":NAN}, "container_fps":"23.976024"}
	bar.media_format = {"width":1920, "height":1080}
	bar.shown_picture = {"size":[1920,1080], "for_3d":true}
	bar.output_fps = 0
	check(Page.video_bar_caption(bar) == "1920×1080  23.976 fps   →   Per eye 1920×1080", "Per eye even at full size, with no invented rate")
	bar.shown_picture = {"size":[3840,2160], "upscaled":true}
	bar.output_fps = 60
	check(Page.video_bar_caption(bar) == "1920×1080  23.976 fps   →   3840×2160  60 fps · Super resolution", "The bar names what enlarged the picture")
	check(Page.video_bar_caption(bar, false) == "1920×1080  23.976 fps   →   3840×2160  60 fps", "and can leave the name out where there is no room")
	check(rows(Page.video_page(bar)).get("Shown at") == "3840×2160 · Super resolution", "The information page names it alike")
	bar.merge({"picture_anime4k":true, "picture_anime4k_blocker":""}, true)
	check(Page.video_bar_caption(bar).ends_with(" · Anime4K") and rows(Page.video_page(bar)).get("Shown at") == "3840×2160 · Anime4K", "Anime4K enlarging is not called super resolution")
	bar.picture_anime4k_blocker = "load"
	check(Page.video_bar_caption(bar).ends_with(" · Super resolution"), "Anime4K that stopped enlarges nothing")
	bar.erase("picture_anime4k"); bar.output_fps = 0
	bar.shown_picture = {"size":[1920,1080]}
	check(not Page.video_bar_caption(bar).contains("Super resolution"), "At the film's own size there is nothing to name")
	bar.shown_picture = {"size":[0,0]}
	check(Page.video_bar_caption(bar) == "1920×1080  23.976 fps", "Dimensions pending")
	for patch in [{"cast":{"live_mirror":true}}, {"error":"failed"}, {"has_video":false}, {"picture_quality":false}, {"picture_quality_available":false}]:
		check(Page.video_bar_caption(bar.merged(patch, true)).is_empty(), "No stale stream on an inactive bar")

	var many := []
	for id in range(1, 12): many.append({"id": id, "codec": "aac"})
	page = Page.video_page({"media_details": {"audio_tracks": many}})
	check(lines(page, "Audio").size() == Page.TRACKS + 1 and lines(page, "Audio").back() == "5 more", "Long track lists are counted")
	page = Page.video_page({"media_details": {"audio_tracks": many, "audio_track_id": "9", "audio_input_layout": "7.1", "audio_output_layout": "stereo"}})
	check(lines(page, "Audio").has("Track 9 · AAC · 7.1 → Stereo audio*") and lines(page, "Audio").back() == "5 more", "Active track remains visible in a long list")

	for broken in [{}, {"media_details": "x"}, {"media_details": {"video_stream": [], "audio_tracks": {}, "subtitle_tracks": 5, "file_size": "lots"}},
		{"media_details": {"video_stream": {"width": null, "fps": "nan?"}}, "shown_picture": {"size": ["a"]}, "duration_ms": "x", "geometry": 99},
		{"title": null, "source_uri": 5, "shown_picture": 7, "media_format": "y"}]:
		page = Page.video_page(broken)
		check(page is Dictionary and page.has("left") and page.has("right"), "Broken state still makes a page: %s" % str(broken).left(60))
		check(Page.video_bar_caption(broken.merged({"has_video":true, "picture_quality":true, "picture_quality_available":true})).is_empty(), "Missing data leaves the bar empty")
	check(rows(Page.video_page({})).keys() == ["Stereo"], "An empty state says only the layout it is shown in")

	# EXIF: IFD0 Make/Model/pointer to the EXIF table, EXIF table exposure/aperture/ISO/time/focal/lens, GPS pointer.
	var jpeg := build_jpeg()
	var shooting := ImageInfo.inspect_details(jpeg)
	check(shooting.get("camera") == "SONY ILCE-7M4" and shooting.get("lens") == "FE 24-70mm F2.8 GM II", "Camera and lens")
	check(shooting.get("taken") == "2026-11-28 16:41:57" and shooting.get("iso") == 200 and shooting.get("location") == true, "Time, ISO, location")
	check(shooting.get("exposure") == Vector2i(1, 250) and shooting.get("aperture") == Vector2i(28, 10) and shooting.get("focal") == Vector2i(35, 1), "Exposure")
	for cut in [20, 40, 60, 90, 130, jpeg.size() - 5]:
		var partial := ImageInfo.inspect_details(jpeg.slice(0, cut))
		check(partial is Dictionary, "Cut short at %d bytes" % cut)
	var damaged := jpeg.duplicate()
	for at in range(30, damaged.size(), 7): damaged[at] = 0xff
	check(ImageInfo.inspect_details(damaged) is Dictionary, "Damaged EXIF reads as whatever survives")
	check(ImageInfo.inspect_details(PackedByteArray()) == {} and ImageInfo.read_details("") == {} and ImageInfo.read_details("smb://x/y.jpg") == {}, "Nothing to read")

	var folder := "user://test_media_info_page/%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(folder)
	var path := ProjectSettings.globalize_path(folder.path_join("DSC.JPG"))
	var file := FileAccess.open(path, FileAccess.WRITE); file.store_buffer(jpeg); file.close()
	page = Page.image_page({"uri": "file://" + path, "title": "DSC.JPG", "info": {"width": 4000, "height": 6000, "orientation": 6, "codec": "jpg", "panorama": false, "path": path}})
	found = rows(page)
	check(titles(page) == ["Image", "File", "Shooting"], "Picture page groups")
	check(found.get("Resolution") == "6000×4000 (3:2)" and found.get("Pixels") == "24 MP" and found.get("Orientation") == "Landscape, turned upright", "Upright size and shape")
	check(found.get("Aperture") == "f/2.8" and found.get("Shutter") == "1/250 s" and found.get("ISO") == "200" and found.get("Focal length") == "35 mm", "Shooting card")
	check(found.get("Location") == "Contains location data" and not str(found).contains("°"), "Location named, never given")
	check(found.get("Format") == "JPG" and found.get("Size") == "1 KB" and not found.get("Modified", "").is_empty(), "File card")
	check(titles(Page.image_page({})) == [] and titles(Page.image_page({"info": "x", "uri": null})) == [], "No picture, no cards")
	page = Page.image_page({"title": "p.png", "info": {"width": 100, "height": 100, "path": "/nonexistent/p.png"}})
	check(titles(page) == ["Image", "File"] and rows(page).get("Orientation") == "Square, not rotated", "No EXIF, no shooting card")

	print("Media info page: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("  FAIL ", failure)
	quit(1 if not failures.is_empty() else 0)

func MediaPage_key_changes(state: Dictionary) -> bool:
	var before := Page.page_key(Page.video_page(state))
	var later := state.duplicate(); later.position_ms = 99000
	return before != Page.page_key(Page.video_page(later))

## A small JPEG holding only an EXIF block (big-endian TIFF).
func build_jpeg() -> PackedByteArray:
	var tiff := PackedByteArray()
	var strings := {}
	var data := PackedByteArray()
	# Layout: header(8) | IFD0 at 8 | EXIF IFD | data area.
	var ifd0 := [[0x10f, 2, "SONY"], [0x110, 2, "ILCE-7M4"], [0x8769, 4, 0], [0x8825, 4, 0]]
	var exif := [[0x829a, 5, Vector2i(1, 250)], [0x829d, 5, Vector2i(28, 10)], [0x8827, 3, 200], [0x9003, 2, "2026:11:28 16:41:57"],
		[0x920a, 5, Vector2i(35, 1)], [0xa434, 2, "FE 24-70mm F2.8 GM II"]]
	var ifd0_at := 8
	var exif_at := ifd0_at + 2 + ifd0.size() * 12 + 4
	var data_at := exif_at + 2 + exif.size() * 12 + 4
	ifd0[2][2] = exif_at
	ifd0[3][2] = exif_at # a GPS pointer only has to exist
	tiff.append_array("MM".to_ascii_buffer()); tiff.append_array(be16(42)); tiff.append_array(be32(ifd0_at))
	for table in [ifd0, exif]:
		tiff.append_array(be16(table.size()))
		for entry in table:
			var tag: int = entry[0]; var kind: int = entry[1]; var value: Variant = entry[2]
			tiff.append_array(be16(tag)); tiff.append_array(be16(kind))
			if kind == 2:
				var text: PackedByteArray = str(value).to_ascii_buffer(); text.append(0)
				tiff.append_array(be32(text.size()))
				if text.size() <= 4:
					while text.size() < 4: text.append(0)
					tiff.append_array(text)
				else:
					tiff.append_array(be32(data_at + data.size())); data.append_array(text)
			elif kind == 5:
				tiff.append_array(be32(1)); tiff.append_array(be32(data_at + data.size()))
				data.append_array(be32(value.x)); data.append_array(be32(value.y))
			elif kind == 3:
				tiff.append_array(be32(1)); tiff.append_array(be16(value)); tiff.append_array(be16(0))
			else:
				tiff.append_array(be32(1)); tiff.append_array(be32(value))
		tiff.append_array(be32(0))
	tiff.append_array(data)
	var out := PackedByteArray([0xff, 0xd8, 0xff, 0xe1])
	out.append_array(be16(tiff.size() + 8))
	out.append_array("Exif".to_ascii_buffer()); out.append_array(PackedByteArray([0, 0]))
	out.append_array(tiff)
	out.append_array(PackedByteArray([0xff, 0xd9]))
	return out

func be16(value: int) -> PackedByteArray: return PackedByteArray([(value >> 8) & 0xff, value & 0xff])
func be32(value: int) -> PackedByteArray: return PackedByteArray([(value >> 24) & 0xff, (value >> 16) & 0xff, (value >> 8) & 0xff, value & 0xff])
