extends SceneTree
## Real media, actual decoder threads, fresh private history banks, no OS account access.
const Player := preload("res://pcvr/video.gd")
const Files := preload("res://pcvr/files.gd")
const Captions := preload("res://pcvr/captions.gd")
const History := preload("res://scripts/recent_files.gd")
const Marks := preload("res://scripts/bookmark_store.gd")
var failed := false
var checks := 0
var work := "user://pcvr-media-" + str(Time.get_unix_time_from_system())
var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples")
var uri := Files.video_uri(samples.path_join("pcvr-multi.mkv"))
var listings := {}

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failed = true
		push_error("PCVR_MEDIA " + label)

func until(condition: Callable) -> bool:
	var end := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < end:
		if condition.call(): return true
		await process_frame
	return false

func player() -> Node3D:
	var node := Player.new()
	node.recent_files = History.new(work.path_join("history"))
	node.bookmark_store = Marks.new(work.path_join("marks"))
	node.history_enabled = true
	node.subtitle_auto_load = true
	root.add_child(node)
	return node

func run() -> void:
	var parser := Captions.new()
	var sample := PackedByteArray([0xD6,0xD0,0xCE,0xC4,0xD7,0xD6,0xC4,0xBB])
	var raw := PackedByteArray()
	for i in 64: raw.append_array(sample)
	var store = ClassDB.instantiate("PcvrStorage")
	check(not store.detect_encoding(raw).is_empty(),"Windows ICU detector")
	check(Captions.decode(raw,"auto","zh")=="中文字幕".repeat(64),"Shared automatic subtitle decode")
	var timing := preload("res://scripts/file_subtitle_timing.gd")
	parser.register("C:/one dir/test.srt")
	parser.register("C:/two dir/test.srt")
	check(timing.track_key(parser.tracks[0])!=timing.track_key(parser.tracks[1]),"Same name in two directories")
	var rows := parser.parse("\ufeffWEBVTT\n\n00:00.100 --> 00:01.500 align:start\n<i>Hello</i>\n\n00:00.500 --> 00:02.000\nWorld", false)
	check(rows.size() == 2 and rows[0][2] == "Hello" and rows[0][0] == 100, "VTT")
	rows = parser.parse("Dialogue: 0,0:00:00.12,0:00:03.25,Default,,0,0,0,,{\\i1}Hello, there\\N字幕", true)
	check(rows.size() == 1 and rows[0][1] == 3250 and rows[0][2] == "Hello, there\n字幕", "ASS")
	var many := []
	for i in 10023: many.append({"title":str(i)})
	check(Files.partition(many, samples, -1).size() == many.size() and Files.partition(many, samples, 10).size() == 23, "large directory pages")
	var pins := Files.shortcuts("//nas/movies;D:/Films;d:/Films/;smb://invalid;https://invalid;//user@nas/f;file://x;//?/c:/")
	check(pins.size() == 2 and pins[0].id == "//nas/movies/" and pins[1].id == "D:/Films/", "explicit roots, no credentials")
	var files := Files.new()
	root.add_child(files)
	files.media_list.connect(func(id, payload): listings[id] = JSON.parse_string(payload))
	var browse := files.media_subtitle_local_browse(samples)
	await until(func(): return listings.has(browse))
	var entries: Array = listings.get(browse, {}).get("entries", [])
	check(entries.any(func(t): return t.title == "pcvr-multi.srt") and not entries.any(func(t): return t.get("kind", "") == "video"), "subtitle picker")
	browse = files.media_local_browse(samples)
	await until(func(): return listings.has(browse))
	entries = listings.get(browse, {}).get("entries", [])
	check(entries.any(func(t): return t.title == "pcvr-photo.png" and t.get("kind", "") == "image"), "photo provider")
	files.queue_free()
	var v := player()
	check(v.open_library(uri, "Multi", {}, true), "open")
	if await until(func(): return not v.bookmark_snapshot().is_empty()):
		v.toggle_play()
		var tracks: Array = v.media.playback.details.audio_tracks
		check(tracks.size() == 2 and tracks[1].language == "jpn" and tracks[1].title == "Alternate", "metadata")
		check(await until(func(): return v.subtitle_tracks().size() == 2), "embedded plus external tracks")
		check(v.set_subtitle_track(4) and v.caption.text == "Synthetic caption", "embedded text")
		var camera := Camera3D.new()
		root.add_child(camera)
		v.view_camera = camera
		v.set_projection(1)
		v.subtitle_follow_view = true
		await process_frame
		await process_frame
		var start_pose: Transform3D = v.projected_subtitles.plane_pose
		camera.rotation.y = deg_to_rad(40.0)
		await create_timer(0.55).timeout
		var moved: Transform3D = v.projected_subtitles.plane_pose
		check((moved.basis.z).angle_to(start_pose.basis.z)>deg_to_rad(22.0),"Paused embedded subtitle actually follows a head turn")
		v.subtitle_follow_view = false
		await process_frame
		await process_frame
		var fixed: Transform3D = v.projected_subtitles.plane_pose
		camera.rotation.y = deg_to_rad(-40.0)
		await create_timer(0.4).timeout
		check(v.projected_subtitles.plane_pose.basis.is_equal_approx(fixed.basis),"Fixed subtitle ignores a head turn")
		v.set_projection(0)
		v.view_camera = null
		camera.queue_free()
		check(v.dual_subtitles.set_enabled(true),"Dual subtitles")
		check(not v.dual_subtitles.select(4),"Prevent duplicate track")
		check(v.select_subtitle_uri(Files.video_uri(samples.path_join("pcvr-multi.srt")),false,true),"Load secondary")
		check(await until(func(): return v.caption.text=="Synthetic caption\nSynthetic caption"),"Dual composition")
		check(v.dual_subtitles.set_delay(2.0) and v.caption.text=="Synthetic caption","Independent delay")
		var secondary: Dictionary = v.subtitle_encoding_row(v.dual_subtitles.state.requested_track)
		check(not secondary.is_empty(),"External subtitle encoding control")
		if not secondary.is_empty():
			var edit: Dictionary = secondary.value.merged({"encoding":"UTF-8"},true)
			if v._encoding_pending.is_empty():
				check(v.set_subtitle_encoding(edit.merged({"encoding":"UTF-16LE"},true),true),"Start competing automatic restore")
			var pending: Dictionary = v._encoding_pending.duplicate()
			check(pending.get("restoring",false),"Encoding restore pending")
			check(not v.set_subtitle_encoding(edit.merged({"source_uri":"wrong"},true)),"Reject wrong subtitle owner")
			check(v._encoding_pending==pending,"Rejected user change preserves restore")
			check(v.set_subtitle_encoding(edit),"Change secondary encoding")
			check(await until(func(): return v._encoding_pending.is_empty() and v._caption_jobs.is_empty()),"Secondary re-decode")
			check(v.subtitle_encoding_row(edit.track_id).value.encoding=="UTF-8" and v.dual_subtitles.state.requested_delay==2.0,"Preserve independent delay")
			check(v.set_subtitle_encoding(edit.merged({"encoding":"UTF-16LE"},true)),"Start invalid encoding")
			check(await until(func(): return v._encoding_pending.is_empty()) and v.subtitle_file_error!="" and v.subtitle_encoding_row(edit.track_id).value.encoding=="UTF-8","Bad encoding preserves original")
			check(v.set_subtitle_encoding(edit.merged({"encoding":"auto"},true)),"Outstanding re-decode")
		check(v.dual_subtitles.set_enabled(false) and v.caption.text=="Synthetic caption","Keep primary")
		check(await until(func(): return v._encoding_pending.is_empty()) and v.caption.text=="Synthetic caption","Ignore late secondary result")
		check(v.select_subtitle_uri(Files.video_uri(samples.path_join("pcvr-multi.srt"))), "sidecar request")
		check(await until(func(): return v.subtitles.requested_track >= 1000000 and v.caption.visible), "sidecar")
		check(v.set_subtitle_delay(2.0) and not v.caption.visible, "caption delay")
		check(v.set_subtitle_delay(0.0) and v.caption.visible, "caption restore")
		check(v.seek_absolute(1050,"exact") and not v.caption.visible and v.bookmark_snapshot().is_empty(), "seek clears stale frame")
		check(await until(func(): return not v.bookmark_snapshot().is_empty()), "seek presented")
		var scope: String = v.bookmark_scope()
		check(v.bookmark_action("add", "", scope) == "Bookmark added", "add")
		v.set_stereo_layout(3)
		check(not v.select_audio_track(99) and v.select_audio_track(3), "switch request")
		check(await until(func(): return not v._opening and not v._candidate and not v.bookmark_snapshot().is_empty()), "switch presented")
		check(v.media.playback.details.audio_track_id == 3 and v.audio_track_id == 3, "actual second audio stream")
		check(not v.requested_play and v._desktop_player.paused and v.stereo_half and v.caption.visible and v.bookmark_scope() == scope, "switch pause and layout")
		check(v.select_audio_track(0) and v._desktop_player.volume_db <= -79.0 and v.select_audio_track(3) and v._desktop_player.volume_db > -79.0, "off and restore")
		check(v.set_subtitle_track(0) and not v.caption.visible, "hide")
		check(not v._desktop_texture.has_meta("pcvr_mixed_ms"), "delayed stream silent before offset")
		check(v.set_playback_speed(1.5), "speed")
		v.toggle_play()
		# The film goes on by the length of the frame before, which was a long one: count from the next.
		for i in 3: await process_frame
		var before := Time.get_ticks_msec()
		var initial: int = v.control.observed_position_ms
		check(await until(func(): return v._desktop_texture.has_meta("pcvr_mixed_ms")), "decoder delivered audio to mixer")
		v.toggle_play()
		var mixed := float(v._desktop_texture.get_meta("pcvr_mixed_ms", -1))
		var ratio: float = (v.control.observed_position_ms - initial) / float(maxi(1, Time.get_ticks_msec() - before))
		print("PCVR_MIX pts=", mixed, " speed=", ratio)
		check(mixed > 1500 and mixed < 1900 and ratio > 1.1 and ratio < 1.95, "audio offset and speed")
		check(v.set_playback_speed(1.0) and v.set_audio_delay(0.35), "delay audio")
		v.toggle_play()
		check(await until(func(): return float(v._desktop_texture.get_meta("pcvr_mixed_ms",0))>mixed+160),"Delayed mixer resumes")
		var lag := float(v.control.observed_position_ms)-float(v._desktop_texture.get_meta("pcvr_mixed_ms",0))
		check(lag>=250 and lag<550,"Measured delayed mix")
		check(v.set_audio_delay(-1.0) and v.audio_delay==-1.0, "Sound ahead of the picture")
		check(await until(func(): return float(v._desktop_texture.get_meta("pcvr_mixed_ms",0))>mixed+620),"Mixer continues after reset")
		v.toggle_play()
		check(v.seek_absolute(1050,"exact"), "reset speed")
		await until(func(): return not v.bookmark_snapshot().is_empty())
		check(not v.open_library("https://invalid/", "invalid") and v.bookmark_scope() == scope and v.local_uri == uri, "reject candidate")
		v.close_video()
		check(v.bookmark_scope() != scope and v.bookmark_snapshot().is_empty(), "closed scope")
		v.queue_free()
		await process_frame
		v = player()
		check(v.recent_files.resume_position(uri) > 900 and v.open_recent(uri), "new player reopens saved history")
		if await until(func(): return not v.bookmark_snapshot().is_empty()):
			v.toggle_play()
			check(v.bookmark_snapshot().position_ms > 900 and v.bookmarks_snapshot().bookmarks.size() == 1, "resume and persistent bookmark")
			v.recent_files.forget(uri)
			v.close_video()
			check(v.recent_files.lookup(uri).is_empty(), "forget stays forgotten")
			check(v.open_library(uri, "Multi", {}, true), "reopen from beginning")
			check(await until(func(): return not v.bookmark_snapshot().is_empty()) and v.bookmark_snapshot().position_ms < 500, "restart")
		else: check(false, "resume presented")
	else: check(false, "open presented")
	v.close_video()
	v.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=", checks, " failed=", failed)
	quit(1 if failed else 0)
