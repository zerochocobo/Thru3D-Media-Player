extends RefCounted
## The info page of the player and the picture viewer, grouped into cards. Building the cards is
## separate from drawing them, so the tests can read what a page says.
## Everything read here may be missing, the wrong type or carry odd characters (a track title from
## the file, a camera name from EXIF): every value is checked and cleaned, and a row with nothing to
## say is left out, so the page never fails because of what a file holds.
const I18n := preload("res://scripts/i18n.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const Facts := preload("res://scripts/media_facts.gd")
const ImageInfo := preload("res://scripts/image_info.gd")
const Presentation := preload("res://scripts/library_presentation.gd")
const NetworkStats := preload("res://scripts/network_stats.gd")

const ROW := 0.036
const HEAD := 0.058
const FOOT := 0.012
const GAP := 0.016
const KEY_SIZE := 15
const VALUE_SIZE := 16
## The page lists at most this many audio or subtitle tracks; the rest are counted.
const TRACKS := 6
const PROJECTIONS := ["Flat", "VR180", "Fisheye", "360"]
const CODECS := {"hevc": "HEVC", "h265": "HEVC", "h264": "H.264", "avc": "H.264", "av1": "AV1", "vp9": "VP9", "vp8": "VP8",
	"mpeg2video": "MPEG-2", "mpeg1video": "MPEG-1", "mpeg4": "MPEG-4", "vc1": "VC-1", "prores": "ProRes", "mjpeg": "MJPEG",
	"aac": "AAC", "ac3": "AC-3", "eac3": "E-AC-3", "dts": "DTS", "truehd": "TrueHD", "flac": "FLAC", "opus": "Opus",
	"vorbis": "Vorbis", "mp3": "MP3", "mp2": "MP2", "alac": "ALAC",
	"pcm_s16le": "LPCM", "pcm_s24le": "LPCM", "pcm_s32le": "LPCM", "pcm_s16be": "LPCM", "pcm_s24be": "LPCM",
	"pcm_s32be": "LPCM", "pcm_bluray": "LPCM", "pcm_dvd": "LPCM",
	"subrip": "SRT", "ass": "ASS", "ssa": "SSA", "webvtt": "VTT", "mov_text": "TX3G", "hdmv_pgs_subtitle": "PGS",
	"dvd_subtitle": "VobSub", "dvb_subtitle": "DVB", "text": "TXT", "jpg": "JPEG", "jpeg": "JPEG", "png": "PNG",
	"webp": "WebP", "rgba": ""}
const LANGUAGES := {"en": "English", "eng": "English", "zh": "Chinese", "zho": "Chinese", "chi": "Chinese",
	"ja": "Japanese", "jpn": "Japanese", "fr": "French", "fra": "French", "fre": "French",
	"de": "German", "deu": "German", "ger": "German", "es": "Spanish", "spa": "Spanish",
	"ko": "Korean", "kor": "Korean", "ru": "Russian", "rus": "Russian"}

## Shooting details read once per picture file.
static var _details_cache := {}

# ---- Values -----------------------------------------------------------------------------------

## Text from anywhere, safe to show: control characters become spaces, length is bounded.
static func clean(value: Variant, limit: int = 160) -> String:
	if value == null: return ""
	var text := str(value).left(limit * 2)
	var out := PackedStringArray()
	for character in text:
		var code := character.unicode_at(0)
		out.append(" " if code < 32 or code == 0x7f or (code >= 0x80 and code < 0xa0) else character)
	return "".join(out).strip_edges().left(limit)

static func dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}

static func list(value: Variant) -> Array:
	return value if value is Array else []

## A number from a JSON string, an int or a float; 0 for anything else.
static func number(value: Variant) -> float:
	if value is int or value is float: return float(value)
	if value is String and value.is_valid_float(): return value.to_float()
	return 0.0

static func language_name(code: Variant) -> String:
	var language := clean(code, 16).replace("_", "-").to_lower().get_slice("-", 0)
	if language in ["", "und"]: return ""
	return I18n.t(str(LANGUAGES.get(language, language)))

static func codec_name(codec: Variant, profile: Variant = "") -> String:
	var key := clean(codec, 40).to_lower().get_slice(" ", 0)
	var name: String = CODECS.get(key, key.to_upper())
	var detail := clean(profile, 40)
	# mpv names some profiles after the codec ("DTS-HD MA"); they stand for it alone.
	if not detail.is_empty() and detail.to_lower().begins_with(name.to_lower()): return detail
	return (name + " " + detail).strip_edges()

static func ratio(width: int, height: int) -> String:
	if width <= 0 or height <= 0: return ""
	var a := width; var b := height
	while b != 0:
		var r := a % b; a = b; b = r
	if width / a <= 32 and height / a <= 32: return "%d:%d" % [width / a, height / a]
	return "%.2f:1" % (float(width) / height)

static func resolution(width: int, height: int) -> String:
	if width <= 0 or height <= 0: return ""
	return I18n.t("%s (%s)") % ["%d×%d" % [width, height], ratio(width, height)]

## The exact rate, and the broadcast fraction it stands for when it is one: "23.976 fps (24000/1001)".
static func frame_rate(fps: float) -> String:
	if fps <= 0 or is_nan(fps) or is_inf(fps): return ""
	var text := Facts.fps_text(fps) + " fps"
	var whole := roundi(fps * 1.001)
	if whole in [24, 30, 48, 60, 120] and absf(fps - whole / 1.001) < 0.002:
		text = I18n.t("%s (%s)") % [text, "%d000/1001" % whole]
	return text

static func clock(ms: int) -> String:
	return Presentation.time(maxi(0, ms)) if ms > 0 else ""

static func modified_text(unix: int) -> String:
	if unix <= 0: return ""
	var local := unix + int(Time.get_time_zone_from_system().bias) * 60
	return Time.get_datetime_string_from_unix_time(local).replace("T", " ").left(16)

static func bitrate(bytes: float, seconds: float) -> String:
	if bytes <= 0 or seconds <= 0.5: return ""
	var bits := bytes * 8.0 / seconds
	return "%.1f Mbps" % (bits / 1000000.0) if bits >= 1000000.0 else "%d kbps" % roundi(bits / 1000.0)

## Only a known layout tells us where the speakers are. Six channels can also
## mean 6.0, for example, or a sound field with two independent channels.
const AUDIO_LAYOUTS := {"mono": 1, "stereo": 2, "2.1": 3, "3.0": 3, "3.0(back)": 3,
	"4.0": 4, "quad": 4, "quad(side)": 4, "3.1": 4, "4.1": 5, "5.0": 5, "5.0(side)": 5,
	"5.1": 6, "5.1(side)": 6, "6.0": 6, "6.0(front)": 6, "6.1": 7, "6.1(back)": 7,
	"6.1(front)": 7, "7.0": 7, "7.0(front)": 7, "7.1": 8, "7.1(wide)": 8, "7.1(wide-side)": 8}

## Speakers above the listener are counted last, as on the film's cover: 7.1.4. Their layouts come as a list
## of speakers (fl-fr-fc-…-tfl-tfr), except for one that has a name.
static func _with_height(count: int, layout: String) -> String:
	var speakers := ("fl-fr-fc-lfe-bl-br-tfl-tfr" if layout == "7.1(top)" else layout).split("-", false)
	if count > 0 and count != speakers.size(): return ""
	var above := 0; var low := 0
	for speaker in speakers:
		if speaker.begins_with("t"): above += 1
		elif speaker == "lfe": low += 1
	return "%d.%d.%d" % [speakers.size() - above - low, low, above] if above > 0 else ""

static func channels(count: int, layout: String = "") -> String:
	var name := layout.strip_edges().to_lower()
	var tall := _with_height(count, name)
	if not tall.is_empty(): return tall
	if AUDIO_LAYOUTS.has(name) and (count <= 0 or count == AUDIO_LAYOUTS[name]):
		if name == "mono": return I18n.t("Mono")
		if name == "stereo": return "2.0"
		if name == "quad": return "4.0"
		if name.ends_with("(side)"): return I18n.t("%s (side)") % ("4.0" if name == "quad(side)" else name.get_slice("(", 0))
		if name.begins_with("7.1(wide"): return I18n.t("%s (wide)") % "7.1"
		return name.get_slice("(", 0)
	return I18n.t("%d channels") % count if count > 0 else ""

## Video supplies the selected track's live details only for that row. Music
## has the same fields on its own snapshot, with no track list.
static func audio_path(details: Dictionary, track: Dictionary = {}) -> String:
	var count := int(number(track.get("channels")))
	if count <= 0: count = int(number(details.get("audio_channels")))
	var layout := clean(details.get("audio_input_layout"), 80)
	if layout.is_empty(): layout = clean(track.get("layout"), 80)
	var source := channels(count, layout)
	if track.get("layout_supported", true) == false:
		return (source + " · " if not source.is_empty() else "") + I18n.t("Unavailable")
	var output := channels(int(number(details.get("audio_output_channels"))), clean(details.get("audio_output_layout"), 80))
	if output.is_empty() or output == source or source.is_empty(): return source
	return source + " → " + (I18n.t("Stereo audio") if output == "2.0" else output)

static func audio_summary(details: Dictionary, track: Dictionary = {}) -> String:
	var rate := int(number(track.get("samplerate")))
	if rate <= 0: rate = int(number(details.get("audio_samplerate")))
	var codec := codec_name(track.get("codec", details.get("audio_codec", "")), track.get("profile", ""))
	var parts := [codec, audio_path(details, track), ("%s kHz" % _khz(rate)) if rate > 0 else "",
		I18n.t("External") if bool(track.get("external", false)) else ""]
	return " · ".join(parts.filter(func(part): return not str(part).is_empty()))

## A local path for file:// and plain paths; "" for everything else.
static func local_path(uri: String) -> String:
	if uri.begins_with("/"): return uri
	if uri.begins_with("file://"): return MediaUri.decode_path(uri.trim_prefix("file://").get_slice("?", 0).get_slice("#", 0))
	return ""

## Where the file sits, as folders: "Local files / Movies / VR", "nas / share / films", or a web
## host alone (web addresses may carry tokens in their paths). "" when it says nothing useful.
static func place(uri: String) -> String:
	var path := local_path(uri)
	var parts: Array = []
	if not path.is_empty():
		for prefix in ["/storage/emulated/0", "/sdcard"]:
			if path.begins_with(prefix + "/"): path = path.trim_prefix(prefix); break
		parts.append(I18n.t("Local files"))
		parts.append_array(Array(path.get_base_dir().split("/", false)))
	elif uri.begins_with("smb://") or uri.begins_with("ftp://") or uri.begins_with("sftp://") or uri.begins_with("webdav://") or uri.begins_with("davs://") or uri.begins_with("dav://"):
		var rest := uri.get_slice("://", 1).get_slice("?", 0).get_slice("#", 0)
		rest = rest.get_slice("@", rest.get_slice_count("@") - 1) # never the user name
		parts.append_array(Array(MediaUri.decode_path(rest).get_base_dir().split("/", false)))
	elif uri.begins_with("http://") or uri.begins_with("https://"):
		var host := uri.get_slice("://", 1).get_slice("/", 0).get_slice("?", 0)
		parts.append(host.get_slice("@", host.get_slice_count("@") - 1))
	if parts.size() > 5: parts = ["…"] + parts.slice(parts.size() - 4)
	return clean(" / ".join(parts.map(func(part): return clean(part, 60))), 200)

static func extension_name(uri: String, title: String) -> String:
	var extension := clean(title, 200).get_extension()
	if extension.is_empty(): extension = MediaUri.filename(uri).get_extension()
	extension = clean(extension, 8)
	for character in extension:
		if not (character.is_valid_int() or (character.to_lower() >= "a" and character.to_lower() <= "z")): return ""
	return extension.to_upper()

static func card(title: String, rows: Array) -> Dictionary:
	var kept := rows.filter(func(row): return (row is Dictionary and not str(row.get("line", "")).is_empty()) or (row is Array and row.size() >= 2 and not str(row[1]).is_empty()))
	return {} if kept.is_empty() else {"title": title, "rows": kept}

# ---- Video ------------------------------------------------------------------------------------

## Use the same stream metadata and decoder fallbacks on the transport and the full page.
static func video_format(state: Dictionary) -> Dictionary:
	var details := dict(state.get("media_details"))
	var stream := dict(details.get("video_stream"))
	var format := dict(state.get("media_format"))
	var width := int(number(stream.get("width"))); var height := int(number(stream.get("height")))
	if width <= 0 or height <= 0:
		width = int(number(format.get("width"))); height = int(number(format.get("height")))
	# An Insta360 original's track is one lens: name the panorama both make.
	if bool(format.get("insv", false)) and number(format.get("source_width")) > 0:
		width = int(number(format.get("source_width"))); height = int(number(format.get("source_height")))
	var fps := number(stream.get("fps"))
	if not is_finite(fps) or fps <= 0: fps = number(details.get("container_fps"))
	return {"width": width, "height": height, "fps": fps if is_finite(fps) and fps > 0 else 0.0}

static func _bar_format(width: int, height: int, fps: float, per_eye := false) -> String:
	var size := "%d×%d" % [width, height] if width > 0 and height > 0 else ""
	if per_eye and not size.is_empty(): size = I18n.t("Per eye") + " " + size
	var rate := Facts.fps_text(fps) + " fps" if is_finite(fps) and fps > 0 else ""
	return size + ("  " if not size.is_empty() and not rate.is_empty() else "") + rate

## What enlarged the picture on show, or "". Anime4K takes super resolution's place while it runs.
static func enlarged_by(state: Dictionary) -> String:
	if not bool(dict(state.get("shown_picture")).get("upscaled", false)): return ""
	if bool(state.get("picture_anime4k", false)) and str(state.get("picture_anime4k_blocker", "")).is_empty(): return "Anime4K"
	return I18n.t("Super resolution")

## [named]: with what enlarged the picture, where there is room to say it.
static func video_bar_caption(state: Dictionary, named := true) -> String:
	if not state.get("picture_quality", false) or not state.get("picture_quality_available", false): return ""
	if not state.get("has_video", false) or not str(state.get("error", "")).is_empty() or dict(state.get("cast")).get("live_mirror", false): return ""
	var source := video_format(state)
	var original := _bar_format(source.width, source.height, source.fps)
	if original.is_empty(): return ""
	var shown := dict(state.get("shown_picture"))
	var size := list(shown.get("size"))
	var width := int(number(size[0])) if size.size() >= 2 else 0
	var height := int(number(size[1])) if size.size() >= 2 else 0
	var per_eye := bool(shown.get("for_3d", false))
	var resized: bool = width > 0 and height > 0 and (per_eye or width != source.width or height != source.height)
	var output := number(state.get("output_fps"))
	# A one-second sample can straddle one extra frame. Keep ordinary 23.976/24 fps playback steady.
	var rate_changed: bool = is_finite(output) and output > 0 and (source.fps <= 0 or absf(output - roundf(source.fps)) > 1.0)
	if not resized and not rate_changed: return original
	var enlarged := enlarged_by(state) if named else ""
	return original + "   →   " + _bar_format(width, height, output, per_eye) + ("" if enlarged.is_empty() else " · " + enlarged)

static func _dv_profile(details: Dictionary) -> int:
	var value := number(details.get("dolby_vision_profile"))
	return int(value) if value >= 1 and value <= 127 and value == floor(value) else 0

static func _dv_layer(state: Dictionary) -> String:
	var details := dict(state.get("media_details"))
	if _dv_profile(details) != 7: return ""
	# Only a successful residual draw on this very image confirms FEL use.
	var applied: Variant = dict(state.get("shown_picture")).get("fel_composited")
	if applied is bool and applied: return I18n.t("Applied")
	if details.get("dolby_vision_el_type") == "MEL": return I18n.t("No picture residual")
	if applied is bool or is_same(details.get("fel_enabled"), false): return I18n.t("Base layer only")
	return I18n.t("Unconfirmed")

static func video_page(state: Dictionary) -> Dictionary:
	var details := dict(state.get("media_details"))
	var stream := dict(details.get("video_stream"))
	var uri := clean(state.get("source_uri", ""), 4096)
	var source := video_format(state)
	var codec := codec_name(stream.get("codec", ""), stream.get("profile", ""))
	if codec.is_empty(): codec = codec_name(clean(details.get("codec", ""), 80).get_slice(" (", 0))
	var duration_ms := int(number(state.get("duration_ms", 0)))
	var size := number(details.get("file_size"))
	var hdr := Facts.hdr_name(details)
	var profile := _dv_profile(details)
	if profile:
		hdr = "Dolby Vision P%d" % profile
		var el := clean(details.get("dolby_vision_el_type"), 12)
		if profile == 7 and el in ["FEL", "MEL"]: hdr += " " + el
	var layout := "2D"
	if bool(state.get("frame_sequential", false)): layout = "FS3D"
	elif bool(state.get("stereo", false)): layout = I18n.t("Top and bottom 3D" if bool(state.get("top_bottom", false)) else "Side by side 3D")
	var geometry := int(number(state.get("geometry", 0)))
	var projection := I18n.t(PROJECTIONS[geometry]) if geometry >= 0 and geometry < PROJECTIONS.size() else ""
	var video := card(I18n.t("Video"), [
		[I18n.t("Resolution"), resolution(source.width, source.height)],
		[I18n.t("Frame rate"), frame_rate(source.fps)],
		[I18n.t("Codec"), codec],
		[I18n.t("Dynamic range"), hdr if not hdr.is_empty() else ("SDR" if not stream.is_empty() and not codec.is_empty() else "")],
		[I18n.t("Average bitrate"), bitrate(size, duration_ms / 1000.0)],
		[I18n.t("Stereo"), layout + (" · " + projection if not projection.is_empty() else "")],
		[I18n.t("Duration"), clock(duration_ms)]])
	var shown := dict(state.get("shown_picture"))
	var shown_size := list(shown.get("size"))
	var shown_text := ""
	if shown_size.size() >= 2 and int(number(shown_size[0])) > 0:
		var note := ""
		if bool(shown.get("upscaled", false)): note = enlarged_by(state)
		elif bool(shown.get("reduced", false)):
			note = I18n.t("Reduced for 2D to 3D" if bool(shown.get("for_3d", false)) else "Reduced to the output resolution")
		shown_text = "%d×%d" % [int(number(shown_size[0])), int(number(shown_size[1]))] + ("" if note.is_empty() else " · " + note)
	var hwdec := clean(details.get("hwdec_current", ""), 40)
	var decoding := "" if not details.has("hwdec_current") else I18n.t("Software decoding" if hwdec in ["", "no"] else "Hardware decoding")
	var depth := clean(state.get("portrait_depth_status", ""), 120)
	if depth.is_empty() and bool(state.get("depth_requested", false)) and not str(state.get("depth_error", "")).is_empty():
		depth = I18n.t("3D unavailable") + ": " + clean(state.get("depth_error", ""), 120)
	var mask_fps := number(state.get("alpha_mask_fps", 0))
	var playing := card(I18n.t("Now playing"), [
		[I18n.t("Shown at"), shown_text], [I18n.t("Decoding"), decoding],
		[I18n.t("Enhancement layer"), _dv_layer(state), "dv_layer"],
		[I18n.t("Position"), position_text(state), "position"], [I18n.t("2D to 3D"), depth],
		# What the matting model manages, beside the limit the user set: frames between two masks mix them.
		[I18n.t("Cut-out rate"), "%d FPS" % roundi(mask_fps) if mask_fps >= 1.0 else ""]])
	var file := card(I18n.t("File"), [
		[I18n.t("Size"), Presentation.size(int(size))],
		[I18n.t("Modified"), modified_text(_modified(uri))],
		[I18n.t("Format"), extension_name(uri, str(state.get("title", "")))]])
	var current_audio := int(number(details.get("audio_track_id")))
	var audio_lines: Array = []
	var audio_tracks := list(details.get("audio_tracks")).filter(func(track): return track is Dictionary and int(number(track.get("id", 0))) > 0)
	var visible_tracks := audio_tracks.slice(0, TRACKS)
	for track in audio_tracks.slice(TRACKS):
		if int(number(track.get("id"))) == current_audio:
			visible_tracks[-1] = track
			break
	for track in visible_tracks:
		var current := int(number(track.get("id"))) == current_audio
		var summary := audio_summary(details if current else {}, track)
		audio_lines.append({"line": _track_text(track, [summary]), "summary": summary, "current": current})
	if audio_tracks.size() > TRACKS: audio_lines.append({"line": I18n.t("%d more") % (audio_tracks.size() - TRACKS)})
	if str(details.get("audio_output", "")) == "null": audio_lines.append({"line": I18n.t("No sound output · restart the headset")})
	var current_subtitle := int(number(state.get("subtitle_track", 0)))
	var subtitle_lines: Array = []
	var subtitle_tracks := list(details.get("subtitle_tracks")).filter(func(track): return track is Dictionary and int(number(track.get("id", 0))) > 0)
	for track in subtitle_tracks.slice(0, TRACKS):
		subtitle_lines.append({"line": _track_text(track, [codec_name(track.get("codec", "")), I18n.t("External" if bool(track.get("external", false)) else "Embedded")]),
			"current": current_subtitle > 0 and int(number(track.get("id", 0))) == current_subtitle})
	if subtitle_tracks.size() > TRACKS: subtitle_lines.append({"line": I18n.t("%d more") % (subtitle_tracks.size() - TRACKS)})
	var left: Array = [video, playing].filter(func(item): return not item.is_empty())
	var right: Array = [file, card(I18n.t("Audio"), audio_lines), card(I18n.t("Subtitles"), subtitle_lines)].filter(func(item): return not item.is_empty())
	# Network sources only: what the source delivers next to the file's bitrate above, and how the
	# headset is attached. It goes under the shorter column.
	var network := dict(state.get("network"))
	if not network.is_empty():
		var rows: Array = []
		for row in [["Read speed", "read"], ["Fastest so far", "peak"], ["Buffered", "buffered"], ["Wi-Fi", "wifi"]]:
			rows.append([I18n.t(row[0]), NetworkStats.text(network, row[1]), row[1]])
		var net := card(I18n.t("Network"), rows)
		if not net.is_empty(): (left if column_height(left) <= column_height(right) else right).append(net)
	return {"title": clean(state.get("title", ""), 200), "place": place(uri), "left": left, "right": right}

## The text of a row the menu keeps up to date without drawing the page again.
static func live_text(state: Dictionary, key: String) -> String:
	if key == "position": return position_text(state)
	if key == "dv_layer": return _dv_layer(state)
	return NetworkStats.text(dict(state.get("network")), key)

static func position_text(state: Dictionary) -> String:
	var duration := int(number(state.get("duration_ms", 0)))
	if duration <= 0: return ""
	return Presentation.time(int(number(state.get("position_ms", 0)))) + " / " + Presentation.time(duration)

static func _khz(rate: int) -> String:
	return ("%.1f" % (rate / 1000.0)).trim_suffix(".0")

## "Japanese · AAC · 2.0 · 48 kHz": the track's own title first when it has one.
static func _track_text(track: Dictionary, parts: Array) -> String:
	var title := clean(track.get("title", ""), 60)
	var language := language_name(track.get("language", ""))
	var head: Array = []
	if not title.is_empty(): head.append(title)
	# A title that already names the language ("简体中文") is enough.
	if not language.is_empty() and not title.contains(language): head.append(language)
	if head.is_empty(): head.append(I18n.t("Track %d") % int(number(track.get("id", 0))))
	return " · ".join(head + parts.filter(func(part): return not str(part).is_empty()))

## The menu rebuilds the page every frame to see whether it changed: a local file is asked about once.
## [modified time, size], zeros for anything that is not a readable local file.
static var _stat_cache := {}
static func _stat(uri: String) -> Array:
	var path := local_path(uri)
	if path.is_empty(): return [0, 0]
	if not _stat_cache.has(path):
		if _stat_cache.size() > 64: _stat_cache.clear()
		var stat := [0, 0]
		if FileAccess.file_exists(path):
			stat[0] = int(FileAccess.get_modified_time(path))
			var handle := FileAccess.open(path, FileAccess.READ)
			if handle: stat[1] = handle.get_length()
		_stat_cache[path] = stat
	return _stat_cache[path]

static func _modified(uri: String) -> int:
	return int(_stat(uri)[0])

# ---- Picture ----------------------------------------------------------------------------------

## source: {"uri", "title", "info"} for the shown picture; info is its decoded header (width,
## height, orientation, codec, panorama, path).
static func image_page(source: Dictionary) -> Dictionary:
	var info := dict(source.get("info"))
	var uri := clean(source.get("uri", ""), 4096)
	var title := clean(source.get("title", ""), 200)
	var width := int(number(info.get("width"))); var height := int(number(info.get("height")))
	var orientation := int(number(info.get("orientation", 1)))
	if orientation in [5, 6, 7, 8]: var turned := width; width = height; height = turned
	var shape := ""
	if width > 0 and height > 0:
		shape = I18n.t("Landscape" if width > height else ("Portrait" if height > width else "Square"))
		shape = I18n.t("%s, %s") % [shape, I18n.t("not rotated" if orientation <= 1 else "turned upright")]
	var path := clean(info.get("path", ""), 4096)
	var details := shooting_details(path)
	var megapixels := width * height / 1000000.0
	var picture := card(I18n.t("Image"), [
		[I18n.t("Resolution"), resolution(width, height)],
		[I18n.t("Pixels"), ("%.1f MP" % megapixels).replace(".0 MP", " MP") if megapixels >= 0.1 else ""],
		[I18n.t("Orientation"), shape],
		[I18n.t("Color space"), clean(details.get("color_space", ""), 20)],
		[I18n.t("Panorama"), "" if not info.has("panorama") else I18n.t("Yes" if bool(info.get("panorama", false)) else "No")]])
	var size := int(number(source.get("size", 0)))
	if size <= 0: size = int(_stat(uri)[1])
	var format := extension_name(uri, title)
	if format.is_empty(): format = codec_name(info.get("codec", ""))
	var file := card(I18n.t("File"), [[I18n.t("Size"), Presentation.size(size)], [I18n.t("Modified"), modified_text(_modified(uri))], [I18n.t("Format"), format]])
	var exposure: Variant = details.get("exposure")
	var aperture: Variant = details.get("aperture")
	var focal: Variant = details.get("focal")
	var shooting := card(I18n.t("Shooting"), [
		[I18n.t("Taken"), clean(details.get("taken", ""), 20)],
		[I18n.t("Camera"), clean(details.get("camera", ""), 60)],
		[I18n.t("Lens"), clean(details.get("lens", ""), 60)],
		[I18n.t("Aperture"), "f/%s" % _decimal(float(aperture.x) / aperture.y) if aperture is Vector2i and aperture.y > 0 else ""],
		[I18n.t("Shutter"), _shutter(exposure)],
		["ISO", str(int(details.get("iso", 0))) if int(details.get("iso", 0)) > 0 else ""],
		[I18n.t("Focal length"), ("%s mm" % _decimal(float(focal.x) / focal.y) if focal is Vector2i and focal.y > 0 else "")
			+ (" · " + I18n.t("%d mm full-frame") % int(details.focal_35mm) if int(details.get("focal_35mm", 0)) > 0 and focal is Vector2i else "")],
		[I18n.t("Location"), I18n.t("Contains location data") if bool(details.get("location", false)) else ""]])
	return {"title": title, "place": place(uri), "left": [picture, file].filter(func(item): return not item.is_empty()),
		"right": [shooting].filter(func(item): return not item.is_empty())}

static func shooting_details(path: String) -> Dictionary:
	if path.is_empty(): return {}
	if not _details_cache.has(path):
		if _details_cache.size() > 64: _details_cache.clear()
		_details_cache[path] = ImageInfo.read_details(path)
	return _details_cache[path]

static func _decimal(value: float) -> String:
	return ("%.1f" % value).trim_suffix(".0")

static func _shutter(exposure: Variant) -> String:
	if not exposure is Vector2i or exposure.x <= 0 or exposure.y <= 0: return ""
	var seconds: float = float(exposure.x) / exposure.y
	if seconds >= 0.3: return _decimal(seconds) + " s"
	return "1/%d s" % roundi(1.0 / seconds)

## What the page says apart from its live rows: the menu draws again when this changes.
static func page_key(page: Dictionary) -> String:
	var parts := PackedStringArray([str(page.get("title", "")), str(page.get("place", ""))])
	for side in ["left", "right"]:
		for item in list(page.get(side)):
			parts.append(str(dict(item).get("title", "")))
			for row in list(dict(item).get("rows")):
				if row is Array and row.size() < 3: parts.append(str(row))
				elif row is Array: parts.append("live:" + str(row[2])) # its value changes freely, its presence does not
				elif row is Dictionary: parts.append(str(row))
	return "|".join(parts)

# ---- Drawing ----------------------------------------------------------------------------------

static func card_height(item: Dictionary) -> float:
	return HEAD + list(item.get("rows")).size() * ROW + FOOT

static func column_height(cards: Array) -> float:
	var height := 0.0
	for item in cards: height += card_height(item) + GAP
	return maxf(0.0, height - GAP)

## The page's height under its header: the taller column.
static func body_height(page: Dictionary) -> float:
	return maxf(column_height(list(page.get("left"))), column_height(list(page.get("right"))))

## Both columns from (left, top), width wide, on menu (a player_menu). Returns the value labels of
## live rows by key (the position), so the menu can update them without drawing again.
static func draw(menu: Node3D, page: Dictionary, left: float, top: float, width: float, live: Dictionary = {}) -> Dictionary:
	var column := (width - GAP) / 2
	# One key column for the whole page, as wide as its longest label (Japanese runs long), within limits.
	var keys := 0.085
	for side in ["left", "right"]:
		for item in list(page.get(side)):
			for row in list(dict(item).get("rows")):
				if row is Array and row.size() >= 2: keys = maxf(keys, menu.text_width(str(row[0]), KEY_SIZE))
	keys = minf(keys, column * 0.4)
	for side in 2:
		var y := top
		for item in list(page.get("left" if side == 0 else "right")):
			y = _draw_card(menu, item, left + side * (column + GAP), y, column, live, keys)
	return live

static func _draw_card(menu: Node3D, item: Dictionary, left: float, top: float, width: float, live: Dictionary, keys: float) -> float:
	var height := card_height(item)
	var plate: MeshInstance3D = menu._quad(Vector2(width, height), Vector3(left + width / 2, top - height / 2, 0.002), Color(menu.TILE, 0.55), 11)
	plate.material_override.set_shader_parameter("corner_radius", 0.016)
	menu.add_child(plate)
	menu._decorations.append(plate)
	var heading: Label3D = menu._label(str(item.get("title", "")), Vector3(left + 0.022, top - 0.03, 0.005), KEY_SIZE)
	heading.font = menu.ui_bold_font(); heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; heading.modulate = menu.ACCENT
	var y := top - 0.07
	for row in list(item.get("rows")):
		if row is Dictionary:
			var current := bool(row.get("current", false))
			if current: menu._icon("check", Vector3(left + 0.034, y, 0.005), 0.024, menu.ACCENT)
			var text := str(row.get("line", ""))
			var summary := str(row.get("summary", ""))
			var suffix := ""
			if not summary.is_empty() and menu.text_width("… · " + summary, VALUE_SIZE) <= width - 0.08:
				suffix = " · " + summary
				text = text.trim_suffix(suffix)
			var line: Label3D = menu._label(menu._fit_title(text, suffix, width - 0.08, VALUE_SIZE), Vector3(left + 0.06, y, 0.005), VALUE_SIZE)
			line.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		elif row is Array and row.size() >= 2:
			var key: Label3D = menu._label(menu._fit_title(str(row[0]), "", keys, KEY_SIZE), Vector3(left + 0.022, y, 0.005), KEY_SIZE)
			key.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; key.modulate = menu.MUTED
			var value_left := 0.022 + keys + 0.03
			var value: Label3D = menu._label(menu._fit_title(str(row[1]), "", width - value_left - 0.02, VALUE_SIZE), Vector3(left + value_left, y, 0.005), VALUE_SIZE)
			value.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if row.size() >= 3: live[str(row[2])] = value
		y -= ROW
	return top - height - GAP
