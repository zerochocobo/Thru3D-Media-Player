extends SceneTree

const Memory := preload("res://scripts/file_track_memory.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Modes := preload("res://scripts/file_mode_memory.gd")
const Recent := preload("res://scripts/recent_files.gd")
var checks := 0
var failures: Array[String] = []
var directory := ""
const URI := "smb://server/share/movie.mp4"
const AUDIO := [{"id": 1, "title": "Original", "language": "en", "codec": "aac", "external": false},
	{"id": 4, "title": "Dubbing", "language": "zh", "codec": "aac", "external": true}]
const SUBS := [{"id": 7, "title": "English", "language": "en", "codec": "ass", "external": false},
	{"id": 12, "title": "中文字幕", "language": "zh", "codec": "subrip", "external": true},
	{"id": 15, "title": "PGS", "language": "zh", "codec": "hdmv_pgs_subtitle", "external": false}]

class Host extends RefCounted:
	var calls: Array = []
	var serial := 10
	var audio_ok := true
	var read_policies: Array = []
	var close_policies: Array = []
	func set_mpv_interleave_compat(enabled: bool) -> void: read_policies.append(enabled)
	var subtitle_ok := true
	func mpv_supported() -> bool: return true
	func open_mpv_video(uri: String, start: int, stereo: bool, profile: String, alpha: bool, _vulkan: bool,
		depth: bool = false, _top_bottom: bool = false, _exact: bool = false) -> int:
		serial += 1
		calls.append(["open", serial, uri, start, stereo, profile, alpha, depth])
		return serial
	func close_mpv_video(id: int) -> void:
		close_policies.append(read_policies.back() if not read_policies.is_empty() else false)
		calls.append(["close", id])
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_mpv_audio(id: int, track: int, volume: float, muted: bool) -> bool:
		calls.append(["audio", id, track, volume, muted]); return audio_ok
	func set_mpv_subtitle(id: int, track: int) -> bool:
		calls.append(["subtitle", id, track]); return subtitle_ok
	func revise_mpv_video(id: int, _stereo: bool, _alpha: bool, _profile: String, _position: int,
		_depth: bool = false, _top_bottom: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		serial += 1; calls.append(["revise", id, serial]); return serial

class Interrupted extends "res://scripts/file_track_memory.gd":
	func _commit(_staged: String, _target: String) -> Error: return ERR_CANT_CREATE

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func fresh(path: String) -> RefCounted:
	var store := Memory.new(path); store.load_saved(); return store

func state(video: Node, audio: Array = AUDIO, subs: Array = SUBS, id: int = -1) -> void:
	video._on_state(video.media.session_id if id < 0 else id, JSON.stringify({"state": "ready",
		"details": {"audio_tracks": audio, "subtitle_tracks": subs, "pgs_supported": true}}))

func player(path: String) -> Node:
	var video := Video.new()
	video.mode_memory = Modes.new(path)
	video.recent_files = Recent.new(path)
	video.track_memory = Memory.new(path)
	video.history_enabled = false
	video.layer_enabled = false
	video.platform = Host.new()
	root.add_child(video)
	video.set_process(false)
	return video

func disc_tracks(tags: String, codec := "ac3") -> Array:
	var tracks: Array = []
	for tag in tags.split(","): tracks.append({"id": tracks.size() + 1, "title": "", "language": tag, "codec": codec, "external": false})
	return tracks

## An ISO or a disc folder with no language chosen: no default is marked, so the first track would play.
func _discs() -> void:
	var video := player(directory.path_join("discs"))
	var host: Host = video.platform
	var ui := preload("res://scripts/i18n.gd")
	ui.use("zh")
	video.track_preferences = {"audio_language": "auto", "audio_language_second": "", "subtitle_language": "auto", "subtitle_language_second": ""}
	var opened := 0
	for case in [["rus,eng,fra", 2], ["rus,eng,zho", 2], ["rus,zho", 2], ["eng,zho", -1], ["jpn,eng", -1], ["rus,fra", -1], ["und,und", -1]]:
		for address in ["smb://server/share/film%d.iso", "file:///sdcard/film%d/BDMV", "smb://server/share/film%d/VIDEO_TS/VIDEO_TS.IFO"]:
			opened += 1
			var uri: String = address % opened
			check(video.open_local(uri, "disc"), "A disc opens: " + uri)
			var before := host.calls.size()
			state(video, disc_tracks(case[0]), [])
			check(video.audio_track_id == case[1], "%s starts with %d: %s" % [case[0], case[1], uri])
			check((case[1] > 0) == host.calls.slice(before).any(func(c): return c[0] == "audio" and c[2] > 0), "A disc whose first track stays is not touched: " + str(case[0]))
			check(video.track_memory.lookup(uri).is_empty(), "An automatic choice is not saved: " + uri)
	video.open_local("smb://server/share/plain.mkv", "plain.mkv")
	state(video, disc_tracks("rus,eng,zho"), [])
	check(video.audio_track_id == -1, "An ordinary file keeps its own default track")
	# A media server's disc has no ".iso" in its address; the title report names it.
	video.open_local("medialib://server/item/9", "Server disc")
	state(video, disc_tracks("rus,eng"), [])
	check(video.audio_track_id == -1, "Not known to be a disc yet")
	video.disc.playing = 800; video._restore_tracks()
	check(video.audio_track_id == 2, "The title report makes it one")
	video.track_preferences = {"audio_language": "", "subtitle_language": "auto"}
	video.open_local("smb://server/share/chosen.iso", "chosen.iso")
	state(video, disc_tracks("rus,eng"), [])
	check(video.audio_track_id == -1, "Video default chosen by the user holds on a disc")
	video.track_preferences = {"audio_language": "auto"}
	video.open_local("smb://server/share/manual.iso", "manual.iso")
	state(video, disc_tracks("rus,eng"), [])
	check(video.audio_track_id == 2 and video.select_audio_track(1), "The first track can still be picked")
	video.open_local("smb://server/share/manual.iso", "manual.iso")
	state(video, disc_tracks("rus,eng"), [])
	check(video.audio_track_id == 1, "And is remembered for this disc")
	# The disc's own menu keeps its sound.
	video.open_local("smb://server/share/menu.iso", "menu.iso")
	video.disc.menu_session = true
	state(video, disc_tracks("rus,eng"), [])
	check(video.audio_track_id == -1, "The disc menu is left alone")
	video.disc.menu_session = false
	# Another title has tracks of its own: English again, even when it is not the same track.
	for wanted in ["auto", "en"]:
		video.track_preferences = {"audio_language": wanted}
		var uri := "smb://server/share/series_%s.iso" % wanted
		video.open_local(uri, "series.iso")
		state(video, disc_tracks("rus,eng"), [])
		video.disc.titles = [{"playlist": 1}, {"playlist": 2}]; video.disc.main = 1; video.disc.playing = 1
		video._reopen_at(0, false)
		state(video, disc_tracks("rus,eng"), [])
		check(video.audio_track_id == 2, "A reopened title keeps English: " + wanted)
		check(video.select_disc_title(2), "The next title opens: " + wanted)
		state(video, disc_tracks("rus,fra,eng", "dts"), [])
		check(video.audio_track_id == 3, "The next title starts in English too: " + wanted)
		check(video.track_memory.lookup(uri).is_empty(), "Nothing was saved for the disc: " + wanted)
	# The chosen track cannot be played: back to the one that would have played.
	video.track_preferences = {"audio_language": "auto"}
	video.open_local("smb://server/share/refused.iso", "refused.iso")
	state(video, disc_tracks("rus,eng"), [])
	video._on_state(video.media.session_id, JSON.stringify({"state": "ready", "details": {"audio_tracks": disc_tracks("rus,eng"), "subtitle_tracks": [],
		"audio_track_id": 0, "audio_failure": {"track_id": 2, "serial": 1, "reason": "unsupported"}}}))
	check(video.audio_track_id == 1, "A refused English track falls back to the disc's first")
	var tracks := disc_tracks("rus,eng,eng"); tracks[1].layout_supported = false
	video.open_local("smb://server/share/layout.iso", "layout.iso")
	state(video, tracks, [])
	check(video.audio_track_id == 3, "A layout known not to play is passed over")
	ui.use("en")
	video.queue_free(); await process_frame

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var legacy_mix := Memory.describe(4, [{"id":4,"external":true,"title":"Clone voice"}])
	check(Memory.resolve(legacy_mix,[{"id":6,"external":true,"title":"movie.si.mix.m4a"},{"id":7,"external":true,"title":"movie.chs.m4a"}])==6,"Legacy dubbing preference migrates to the named prepared mix")
	directory = ProjectSettings.globalize_path("res://../../build/output/file-track-preferences-20261012/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(directory)
	var path := directory.path_join("storage")
	var choice := {"audio": Memory.describe(4, AUDIO), "subtitle": Memory.describe(12, SUBS)}
	var store := Memory.new(path)
	check(store.remember(URI, choice) and store.save() and fresh(path).lookup(URI) == choice, "Both choices survive disk reload")
	check(store.remember(URI, choice) and store.save() and store.sequence == 1, "Unchanged choices do not write a generation")
	check(store.lookup("smb://server/share/Movie.mp4").is_empty(), "File identities remain case sensitive and separate")
	check(not store.remember("http://127.0.0.1:123/t/movie", choice), "Ephemeral proxy identities cannot be saved")
	check(not store.remember(URI, {"subtitle": {"id": 0.5}}) and not store.remember(URI, {"video": {"id": 0}}), "Malformed channels and IDs rejected")
	var off := {"audio": {"id": -1}, "subtitle": {"id": 0}}
	check(store.remember(URI, off) and store.save() and fresh(path).lookup(URI) == off, "Auto audio and disabled subtitles survive reload")
	var broken := FileAccess.open(store._bank_path(store.active_bank), FileAccess.WRITE)
	broken.store_string("truncated"); broken.close()
	check(fresh(path).lookup(URI) == choice, "Damaged latest generation falls back to the valid previous bank")
	var interrupted := Interrupted.new(path); interrupted.load_saved()
	check(interrupted.remember(URI, off) and not interrupted.save() and fresh(path).lookup(URI) == choice, "Failed atomic commit preserves previous preferences")
	check(store.relocate(URI, "smb://server/share/renamed.mp4") and store.save()
		and fresh(path).lookup(URI).is_empty() and fresh(path).lookup("smb://server/share/renamed.mp4") == off, "Rename migrates both track choices")
	var renamed_subs := SUBS.duplicate(true); renamed_subs[0].id = 12; renamed_subs[1].id = 29
	renamed_subs.reverse()
	check(Memory.resolve(choice.subtitle, renamed_subs) == 29, "Changed order and reused numeric ID resolve by metadata")
	check(Memory.resolve(choice.subtitle, [SUBS[0]]) == Memory.UNRESOLVED, "Missing external caption never selects an unrelated track")
	var duplicates := [{"id": 1, "codec": "aac"}, {"id": 2, "codec": "aac"}]
	var ambiguous := Memory.describe(2, duplicates)
	check(Memory.resolve(ambiguous, duplicates) == 2, "Unchanged duplicate layout retains the selected ID")
	check(Memory.resolve(ambiguous, [duplicates[0]]) == Memory.UNRESOLVED, "Partially loaded duplicate list cannot select the wrong remaining track")
	check(Memory.resolve(ambiguous, [{"id": 6, "codec": "aac"}, {"id": 7, "codec": "aac"}]) == Memory.UNRESOLVED,
		"Renumbered ambiguous tracks do not arbitrarily choose the first")
	var video := player(directory.path_join("player"))
	var host: Host = video.platform
	check(video.open_local(URI, "movie.mp4"), "File opens with default selections")
	state(video)
	check(video.set_subtitle_track(12) and video.select_audio_track(4), "Manual subtitle and audio choices accepted")
	check(fresh(video.track_memory.directory).lookup(URI) == choice, "Manual choices persist even when play history is disabled")
	var serial: int = video.track_memory.sequence
	video.change_volume(-20); video.toggle_mute()
	check(video.track_memory.sequence == serial, "Volume and mute do not rewrite track preference")
	video.subtitles.sequence = 99
	video.subtitles.text = "old cue"
	video._layer_session = true
	video.set_alpha(true)
	video._try_revision()
	check(host.calls.any(func(c): return c[0] == "open" and c[6]) and video.subtitles.sequence == 0 and video.subtitles.text.is_empty(),
		"Layer-to-portrait actually reopens source and resets only cue fencing")
	state(video, AUDIO, [SUBS[0]])
	check(video.audio_track_id == 4 and video.subtitles.requested_track == 0 and video._track_restore.has("subtitle"), "Audio restores while late external subtitle waits")
	state(video, AUDIO, renamed_subs)
	check(video.subtitles.requested_track == 29 and video._track_restore.is_empty() and video.audio_volume == 80 and video.audio_muted,
		"Late caption restores under its new ID, volume and mute remain")
	check(video.track_memory.sequence == serial, "Automatic restore does not overwrite saved identities")
	video.alpha_requested = false
	video._layer_session = true
	video.set_depth(true); video._try_revision()
	state(video, AUDIO, SUBS)
	check(video.depth_requested and video.audio_track_id == 4 and video.subtitles.requested_track == 12, "Layer-to-2D/3D retains both choices")
	video._network_interleave_compat = true
	video._reopen_at(1200, true); state(video)
	check(host.read_policies.back() == true and video._network_interleave_compat, "Confirmed read policy crosses close/open and stays with this source")
	check(host.close_policies.back() == true, "Internal compatibility reopen reserves its lease before close")
	check(video.audio_track_id == 4 and video.subtitles.requested_track == 12, "Returning to the compositor layer retains choices")
	video.subtitles.sequence = 42
	video._layer_session = false
	var count: int = host.calls.size()
	video.seek_absolute(3000); video._try_revision()
	check(video.subtitles.requested_track == 12 and video.audio_track_id == 4 and video.subtitles.sequence == 42
		and not host.calls.slice(count).any(func(c): return c[0] == "subtitle"), "Same-core revision keeps choices and cue fencing without redundant commands")
	video._reopen_at(3100, false); state(video)
	check(host.read_policies.back() == true, "A display-path reopen retains confirmed network compatibility")
	check(video.subtitles.requested_track == 12 and video.audio_track_id == 4, "Immediate reopen after revision retains identities before new metadata arrives")
	video._reopen_after_context_loss(URI, "movie.mp4", 3200, true); state(video)
	check(video.subtitles.requested_track == 12 and video.audio_track_id == 4, "Graphics context recovery restores both tracks")
	video.queue_free(); await process_frame
	video = player(directory.path_join("player")); host = video.platform
	video.prefer_clone_voice = true
	check(video.open_local(URI, "movie.mp4"), "Fresh controller reopens the same file")
	check(host.read_policies.back() == false, "A fresh file open cannot inherit a previous source's compatibility override")
	state(video)
	check(video.audio_track_id == 4 and video.subtitles.requested_track == 12, "App restart restores both file choices")
	check(video.set_subtitle_track(0) and video.select_audio_track(-1), "Explicit disabled subtitle and automatic audio accepted")
	video.close_video(); video.open_local(URI, "movie.mp4"); state(video); video._process(0.0)
	check(host.close_policies.back() == false, "A user close cancels pending compatibility input ownership")
	check(video.audio_track_id == -1 and video.subtitles.requested_track == 0 and video._clone_applied, "Explicit auto audio overrides global dubbing and disabled subtitle stays disabled")
	video.set_subtitle_track(12); video.select_audio_track(4)
	var old_id: int = video.media.session_id
	video.close_video(); video.open_local("smb://server/share/other.mp4", "other.mp4")
	state(video, AUDIO, SUBS, old_id)
	check(video._track_restore.is_empty() and video.audio_track_id == -1 and video.subtitles.requested_track == 0,
		"Different file and stale state cannot inherit previous selections")
	var current_id: int = video.media.session_id
	video._reopen_after_context_loss(URI, "old recovery", 0, true, old_id)
	check(video.local_uri == "smb://server/share/other.mp4" and video.media.session_id == current_id,
		"Deferred recovery from another file cannot replace the current file")
	video._reopen_after_context_loss(video.local_uri, "stale recovery", 0, true, old_id)
	check(video.media.session_id == current_id, "Stale recovery from an earlier session of the same file is ignored")
	state(video)
	check(not video._clone_applied, "Untouched file keeps the global dubbing path available")
	video.set_subtitle_track(-1); video.select_audio_track(0)
	video.close_video(); video.open_local("smb://server/share/other.mp4", "other.mp4"); state(video)
	check(video.audio_track_id == 0 and video.subtitles.requested_track == -1, "Disabled audio and automatic subtitles also persist")
	video.subtitle_auto_load = true
	video.close_video(); video.open_local("smb://server/share/fresh.mp4", "fresh.mp4")
	video._reopen_at(500, false)
	state(video, AUDIO, [{"id": 21, "title": "fresh.srt", "language": "", "codec": "subrip", "external": true}])
	check(video.subtitles.requested_track == 21, "An internal reopen before tracks arrive keeps automatic subtitle selection")
	video.subtitle_auto_load = false
	video.close_video(); video.open_local(URI, "movie.mp4", 0, false); state(video)
	check(video._track_restore.is_empty() and video.audio_track_id == -1 and video.subtitles.requested_track == 0,
		"Diagnostic opens bypass user track preferences")
	serial = video.track_memory.sequence
	video.set_subtitle_track(7); video.select_audio_track(1)
	check(video.track_memory.sequence == serial, "Diagnostic selection cannot overwrite stored user choices")
	video.close_video(); video.open_local(URI, "movie.mp4")
	state(video, [AUDIO[0]], [SUBS[0]])
	check(video._track_restore.size() == 2, "Missing external tracks stay pending")
	check(video.set_subtitle_track(7) and video.select_audio_track(1), "Manual choice can replace a pending restoration")
	state(video)
	check(video.subtitles.requested_track == 7 and video.audio_track_id == 1 and video._track_restore.is_empty(), "Late external tracks cannot undo a newer manual choice")
	video.track_memory.read_only = true
	check(video.set_subtitle_track(12) and video.select_audio_track(4), "Storage failure does not break accepted live choices")
	video._reopen_at(4000, false); state(video)
	check(video.subtitles.requested_track == 12 and video.audio_track_id == 4, "Live track choices survive reopen even when disk save failed")
	video.track_memory.read_only = false
	video.track_memory.save()
	host.subtitle_ok = false; host.audio_ok = false
	video._reopen_at(4100, false); state(video)
	check(video._track_restore.size() == 2, "Native rejection retains pending restoration")
	serial = video.track_memory.sequence
	check(not video.set_subtitle_track(7) and not video.select_audio_track(1) and video._track_restore.size() == 2
		and video.track_memory.sequence == serial, "Rejected manual commands cannot cancel pending choices or rewrite memory")
	host.subtitle_ok = true; host.audio_ok = true; state(video)
	check(video._track_restore.is_empty() and video.subtitles.requested_track == 12 and video.audio_track_id == 4, "Native readiness retries the original choices")
	video.set_subtitle_track(15)
	video.geometry = 1; video._apply_geometry(); video._restore_tracks()
	check(video.subtitles.requested_track == 0 and video._track_restore.has("subtitle")
		and int(video.track_memory.lookup(URI).subtitle.id) == 15, "Unsupported immersive PGS is temporarily off without overwriting its file choice")
	video.geometry = 0; video._apply_geometry(); video._restore_tracks()
	check(video.subtitles.requested_track == 15 and video._track_restore.is_empty(), "Returning to flat mode restores the retained PGS selection")
	video.queue_free(); await process_frame
	# preferred languages start a new file; a file's own memory and a manual pick win.
	var preferred := player(directory.path_join("preferred"))
	var preferred_host: Host = preferred.platform
	preferred.track_preferences = {"audio_language":"zh", "audio_language_second":"en", "subtitle_language":"zh", "subtitle_language_second":"en"}
	check(preferred.open_local("smb://server/share/other.mkv", "other.mkv"), "A file with no memory opens")
	state(preferred, [AUDIO[0]], [SUBS[0]])
	check(preferred.audio_track_id == 1 and preferred.subtitles.requested_track == 7, "With no Chinese track the second language starts")
	state(preferred, AUDIO, SUBS)
	check(preferred.audio_track_id == 1 and preferred.subtitles.requested_track == 7, "A track arriving after the choice does not switch it")
	check(preferred.track_memory.lookup("smb://server/share/other.mkv").is_empty(), "A preferred language is not saved as the file's choice")
	check(preferred.open_local("smb://server/share/third.mkv", "third.mkv"), "Another file opens")
	state(preferred)
	check(preferred.audio_track_id == 4 and preferred.subtitles.requested_track == 12, "Chinese audio and subtitles start when the file has them")
	check(preferred.select_audio_track(1) and preferred.set_subtitle_track(7), "A manual pick is accepted")
	state(preferred)
	check(preferred.audio_track_id == 1 and preferred.subtitles.requested_track == 7, "A manual pick is not overridden by the preference")
	check(preferred.open_local("smb://server/share/third.mkv", "third.mkv"), "The file opens again")
	state(preferred)
	check(preferred.audio_track_id == 1 and preferred.subtitles.requested_track == 7, "The file's remembered tracks win over the preference")
	# The first report can reveal HDR and the tracks together. It reopens the file
	# before the usual track selection pass, just as on Space Pro.
	var embedded := [{"id": 1, "title": "中文（简体）", "language": "zh", "codec": "subrip", "external": false}]
	preferred.track_preferences = {"audio_language":"zh", "subtitle_language":"zh"}
	preferred.set_hdr_to_sdr("on")
	preferred.open_local("smb://server/share/hdr.mkv", "hdr.mkv")
	var layer_id: int = preferred.media.session_id
	preferred._layer_requested = true
	preferred._on_state(layer_id, JSON.stringify({"state": "ready", "layer_active": true,
		"details": {"hdr_source": true, "audio_tracks": AUDIO, "subtitle_tracks": embedded}}))
	check(preferred.media.session_id != layer_id, "HDR conversion actually reopened the layer session")
	state(preferred, AUDIO, embedded)
	check(preferred.subtitles.requested_track == 1, "HDR conversion keeps the pending embedded Chinese subtitle preference")
	check(preferred.audio_track_id == 4, "HDR conversion does not mistake the initial audio default for a manual choice")
	preferred.set_subtitle_auto_load(false)
	preferred.open_local("smb://server/share/late.mkv", "late.mkv")
	preferred._reopen_after_context_loss(preferred.local_uri, "late.mkv", 0, true)
	var with_sidecar := embedded + [{"id": 2, "title": "late.srt", "language": "en", "codec": "subrip", "external": true}]
	state(preferred, AUDIO, with_sidecar)
	check(preferred.subtitles.requested_track == 0 and preferred.audio_track_id == 4, "Context recovery respects disabled auto-load and pending audio")
	preferred.set_subtitle_auto_load(true)
	check(preferred.subtitles.requested_track == 1, "Enabling auto-load after recovery applies language order before sidecar fallback")
	preferred.set_subtitle_track(0)
	preferred.select_audio_track(-1)
	preferred._reopen_at(0, false)
	state(preferred, AUDIO, embedded)
	preferred.set_subtitle_auto_load(true)
	check(preferred.subtitles.requested_track == 0 and preferred.audio_track_id == -1, "Explicit Off and default audio survive a reopen and auto-load toggle")
	preferred.set_subtitle_auto_load(false)
	preferred.open_local("smb://server/share/toggle.mkv", "toggle.mkv")
	state(preferred, [], with_sidecar)
	preferred_host.subtitle_ok = false
	var calls_before_toggle := preferred_host.calls.size()
	preferred.set_subtitle_auto_load(true)
	check(preferred_host.calls.slice(calls_before_toggle) == [["subtitle", preferred.media.session_id, 1]],
		"Enabling auto-load tries the preferred embedded subtitle first, even when the native bridge is not ready")
	preferred_host.subtitle_ok = true
	state(preferred, [], with_sidecar)
	check(preferred.subtitles.requested_track == 1, "The same preferred track is retried when the bridge is ready")
	preferred.track_preferences = {}
	check(preferred.open_local("smb://server/share/fourth.mkv", "fourth.mkv"), "A file opens with no preference set")
	var before := preferred_host.calls.size()
	state(preferred, AUDIO, [SUBS[0], SUBS[2]])
	check(not preferred_host.calls.slice(before).any(func(c): return c[0] == "audio" and c[2] > 0), "No preference leaves the video's own audio track")
	var ui := preload("res://scripts/i18n.gd")
	ui.use("zh")
	var voices := [{"id":1, "language":"zh", "codec":"aac"}, {"id":2, "language":"jpn", "codec":"aac", "original":true, "commentary":true}, {"id":3, "language":"jpn", "codec":"aac", "original":true}]
	var captions := [{"id":1, "language":"zh-Hant", "codec":"subrip"}, {"id":2, "language":"eng", "codec":"subrip"}, {"id":3, "language":"zh-Hans", "codec":"subrip"}]
	preferred.open_local("smb://server/share/chinese.mkv", "chinese.mkv")
	state(preferred, [voices[0]], captions)
	check(preferred.audio_track_id == -1 and preferred.subtitles.requested_track == 3, "A Chinese show automatically gets embedded Chinese captions, even with Chinese audio")
	preferred.track_preferences = {"audio_language":"original", "subtitle_language":"zh"}
	state(preferred, voices, captions)
	check(preferred.audio_track_id == -1, "Updating the preference does not change a playing movie")
	preferred.open_local("smb://server/share/dub.mkv", "dub.mkv")
	state(preferred, voices, captions)
	check(preferred.audio_track_id == 3 and preferred.subtitles.requested_track == 3, "Japanese original and Simplified Chinese subtitles can start together")
	preferred.select_audio_track(1); preferred.set_subtitle_track(0)
	preferred.open_local("smb://server/share/dub.mkv", "dub.mkv")
	state(preferred, voices, captions)
	check(preferred.audio_track_id == 1 and preferred.subtitles.requested_track == 0, "A manual dub and Off still win on reopen")
	preferred.open_local("smb://server/share/unmarked.mkv", "unmarked.mkv")
	state(preferred, voices.slice(0, 2), captions)
	check(preferred.audio_track_id == -1 and preferred.subtitles.requested_track == 3, "Unmarked originals leave audio at the video default")
	preferred.track_preferences = {"audio_language":"fr", "audio_language_second":"ja", "subtitle_language":"ko", "subtitle_language_second":"en"}
	preferred.open_local("smb://server/share/fallback.mkv", "fallback.mkv")
	state(preferred, voices, captions)
	check(preferred.audio_track_id == 3 and preferred.subtitles.requested_track == 2, "Audio and subtitle fallback orders are independent")
	preferred.set_subtitle_auto_load(false)
	preferred.open_local("smb://server/share/no-captions.mkv", "no-captions.mkv")
	state(preferred, voices, captions)
	check(preferred.audio_track_id == 3 and preferred.subtitles.requested_track == 0, "Disabling automatic captions keeps audio preferences")
	preferred.queue_free(); await process_frame
	await _discs()
	print("File track preferences: %d checks, %d failures" % [checks, failures.size()])
	var report := FileAccess.open(directory.path_join("verification.json"), FileAccess.WRITE)
	report.store_string(JSON.stringify({"checks": checks, "failures": failures,
		"scope": "Actual Godot controller and Windows persistence with mocked native MPV; no headset installation"}, "\t")); report.close()
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
