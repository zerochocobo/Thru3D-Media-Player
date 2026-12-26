extends SceneTree

const Memory := preload("res://scripts/file_mode_memory.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
var failures: Array[String] = []
var checks := 0
var test_path := ""

class Interrupted extends "res://scripts/file_mode_memory.gd":
	func _commit(_staged: String, target: String) -> Error:
		# Model the real Windows rename gap: old target removed, replacement fails.
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
		return ERR_CANT_CREATE

class Host extends RefCounted:
	var calls: Array = []
	var depths: Array[bool] = []
	var exact := false
	var next_id := 7
	func mpv_supported() -> bool:
		return true
	func open_mpv_video(uri: String, start: int, stereo: bool, profile: String, alpha: bool, vulkan: bool, _depth: bool = false, _top_bottom: bool = false, _exact: bool = false) -> int:
		calls.append([uri, start, stereo, profile, alpha, vulkan]); exact = _exact
		depths.append(_depth)
		return next_id
	func set_mpv_playing(_id: int, _playing: bool) -> void:
		pass
	func close_mpv_video(_id: int) -> void:
		pass
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, _position: int, _depth: bool = false, _top_bottom: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		return 0

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures.append(message)

func write(path: String, data: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(data)
	file.close()

func read_again() -> RefCounted:
	var fresh := Memory.new(test_path)
	fresh.load_saved()
	return fresh

class HeldLayer extends "res://scripts/video_layer.gd":
	var hidden := 0
	var shown := 0
	func hide(_owner: Object = null) -> void: hidden += 1
	func show(_surface: Node3D, _origin: XROrigin3D, _source: int = SURFACE, _size := Vector2.ONE, _stereo: int = -1,
		_inset := Vector2.ZERO, _pano := Vector4(0, 0, 1, 1), _blend := OPAQUE, _extras: Array = [], _processed := false) -> bool:
		shown += 1
		return true

func _initialize() -> void:
	call_deferred("_run")

func _test_large_library() -> void:
	var folder := test_path.path_join("library")
	var old := Memory.new(folder, false)
	var base := {"geometry": 0, "stereo_sbs": false, "swap_eyes": false, "alpha_requested": false, "profile": "512x288"}
	var uris: Array[String] = []
	for i in 10001:
		uris.append(("file:///library/" if i % 2 == 0 else "smb://server/share/") + str(i) + ".mp4")
	var reset_key := Memory.key_for(uris[128])
	old._legacy_skip[reset_key] = true
	for i in 128:
		old.remember(uris[i], base)
		if i == 63: check(old.save(), "First legacy generation")
	check(old.save(), "Full legacy generation")
	var bank0 := FileAccess.get_sha256(old._bank_path(0))
	var bank1 := FileAccess.get_sha256(old._bank_path(1))
	var store := Memory.new(folder)
	store.load_saved()
	var turn := base.merged({"flat_rotation": -90.0})
	var added := true
	for i in range(128, uris.size()):
		if not store.remember(uris[i], turn): added = false
	check(added and store.save() and not store.dirty, "A growing library saves beyond 10,000 movies")
	check(bank0 == FileAccess.get_sha256(old._bank_path(0)) and bank1 == FileAccess.get_sha256(old._bank_path(1)),
		"Adding new movies leaves both original banks byte-for-byte unchanged")
	store.load_saved()
	check(store._pages.is_empty(), "Startup does not load additional banks")
	check(store.lookup(uris[128]) == turn, "A prior reset in a full legacy bank cannot hide a new setting")
	# Read in prefix order so the test verifies every movie without disk cache churn.
	var by_key := {}
	for i in uris.size(): by_key[Memory.key_for(uris[i])] = i
	var keys := by_key.keys()
	keys.sort()
	var found := 0
	for key in keys:
		var i: int = by_key[key]
		if store.lookup(uris[i]) == (base if i < 128 else turn): found += 1
	check(found == uris.size() and store._pages.size() <= Memory.CLEAN_PAGES, "All entries survive restart with bounded cache: " + str(found))
	var last := uris.back() as String
	var renamed := "file:///library/renamed.mp4"
	while Memory.key_for(renamed)[0] == Memory.key_for(last)[0]: renamed += "x"
	var broken := Interrupted.new(folder)
	broken.load_saved()
	check(not broken.relocate_and_save(last, renamed) and broken.lookup(last) == turn and broken.lookup(renamed).is_empty(),
		"Failed cross-page rename retains the original without publishing a phantom destination")
	check(store.relocate_and_save(last, renamed), "Rename across pages")
	store.load_saved()
	check(store.lookup(last).is_empty() and store.lookup(renamed) == turn, "Only the renamed file restores its turn")
	check(store.remember(renamed, base) and store.save(), "Update a single movie in a deep page")
	var page := store._page_for(Memory.key_for(renamed))
	write(page._bank_path(page.active_bank), "{")
	store.load_saved()
	check(store.lookup(renamed) == turn, "A truncated page restores its own preceding generation")
	store.load_saved()
	check(store.purge_scope(true), "Network-only removal includes uncached pages")
	store.load_saved()
	check(store.lookup(uris[0]) == base and store.lookup(uris[1]).is_empty() and store.lookup(uris[9999]).is_empty()
		and store.lookup(renamed) == turn, "Clearing network data leaves local files and remembers their identity")
	check(store.forget_key(Memory.key_for(renamed)), "Remove a single movie after parent pages have space again")
	store.load_saved()
	check(store.lookup(renamed).is_empty() and store.lookup(uris[9998]) == turn, "Single reset never leaks into a neighboring movie")
	check(store.purge_scope(false), "Clear all generations of all pages")
	store.load_saved()
	check(store.lookup(uris[0]).is_empty() and store.lookup(uris[9998]).is_empty(), "Cleared data stays cleared on restart")
	check(store._page_for(reset_key)._legacy_skip.has(reset_key), "A cleared movie cannot fall back to a protected legacy preference")

func _run() -> void:
	test_path = ProjectSettings.globalize_path("res://../../build/output/mode-memory-host/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(test_path)
	var uri := "content://local.documents/document/字幕%20VideoA"
	var mode := {"geometry": 1, "stereo_sbs": true, "swap_eyes": true, "alpha_requested": true, "profile": "512x288"}
	var memory := Memory.new(test_path)
	memory.load_saved()
	check(memory.sequence == 0 and memory.lookup(uri).is_empty(), "Missing preferences start safely")
	check(Memory.key_for(uri) != Memory.key_for(uri.to_lower()), "Opaque content URI retains case-sensitive identity")
	check(Memory.key_for("http://127.0.0.1:4242/t/v.mp4").is_empty() and Memory.key_for("").is_empty() and Memory.key_for("ftp://x/v").is_empty(),
		"Per-run loopback proxy and unknown schemes are not persisted")
	check(not Memory.key_for("smb://server-id/share/v.mp4").is_empty() and not Memory.key_for("http://192.168.1.5/1.mp4").is_empty(),
		"Stable SMB and DLNA library URIs keep per-file modes")
	check(not Memory.key_for("cloud://mount-id/中文%20VR.mp4").is_empty(), "Cloud mount identity survives proxy URL changes")
	check(not memory.remember(uri, {}) and not memory.remember("http://127.0.0.1:4242/t/v.mp4", mode), "Invalid modes/proxy source cannot enter memory")
	for mutation in [{"geometry": 4}, {"geometry": 0.5}, {"geometry": NAN}, {"stereo_sbs": "true"}, {"profile": "wrong"}, {"depth_requested": "true"}, {"depth_manual": "true"}]:
		var invalid := mode.duplicate(true)
		invalid.merge(mutation, true)
		check(not memory.remember(uri, invalid), "Reject invalid saved mode " + str(mutation))
	check(memory.remember(uri, mode) and memory.save(), "Initial generation writes and commits")
	check(read_again().lookup(uri) == mode and read_again().sequence == 1, "Fresh object loads first committed mode")
	var exposed: Dictionary = memory.lookup(uri)
	exposed.geometry = 0
	check(memory.lookup(uri) == mode, "Caller cannot mutate saved settings through lookup")
	check(memory.remember(uri, mode) and memory.save() and memory.sequence == 1, "Unchanged controls avoid unnecessary writes")
	var newer := mode.duplicate(true)
	newer.geometry = 2
	check(memory.remember(uri, newer) and memory.save() and read_again().lookup(uri) == newer, "Second bank wins by validated sequence")
	var bank0 := test_path.path_join("file_modes_0.json")
	var bank1 := test_path.path_join("file_modes_1.json")
	var intact := FileAccess.get_file_as_string(bank1)
	write(bank1, '{"interrupted":')
	check(read_again().lookup(uri) == mode, "Truncated newest generation falls back to previous valid bank")
	write(bank1, intact)
	var envelope: Dictionary = JSON.parse_string(intact)
	envelope.sequence = 99
	write(bank1, JSON.stringify(envelope))
	check(read_again().lookup(uri) == mode, "Sequence tampering cannot promote an older payload")
	envelope = JSON.parse_string(intact)
	envelope.payload_json += " "
	write(bank1, JSON.stringify(envelope))
	check(read_again().lookup(uri) == mode, "Checksum rejects modified payload")
	envelope = JSON.parse_string(intact)
	envelope.schema_version = 2
	write(bank1, JSON.stringify(envelope))
	check(read_again().lookup(uri) == mode, "Unknown schema does not reinterpret settings")
	var future := read_again()
	future.remember(uri, newer)
	var future_bytes := FileAccess.get_file_as_string(bank1)
	check(future.read_only and not future.save() and FileAccess.get_file_as_string(bank1) == future_bytes,
		"A downgraded reader cannot overwrite newer configuration schema")
	write(bank1, intact)
	var broken := Interrupted.new(test_path)
	broken.load_saved()
	broken.remember(uri, mode)
	check(not broken.save() and broken.dirty and broken.sequence == 2, "Failed commit retains pending choices and old in-memory generation")
	check(not FileAccess.file_exists(bank0) and read_again().lookup(uri) == newer,
		"Real target-removal gap retains another valid generation")
	check(FileAccess.file_exists(bank0 + ".tmp") and read_again().sequence == 2, "Uncommitted staging file is never loaded")
	memory = read_again()
	check(memory.remember(uri, mode) and memory.save() and read_again().sequence == 3, "Successful retry commits after interrupted write")
	var disk := FileAccess.get_file_as_string(bank0) + FileAccess.get_file_as_string(bank1)
	check(not disk.contains(uri), "Format memory stores a hash rather than document identifiers")
	for index in 129:
		memory.remember("file:///movie_%d.mp4" % index, mode)
		check(memory.save(), "Per-file entry must save")
	check(memory.entries.size() == 128 and memory.lookup("file:///movie_0.mp4") == mode
		and memory.lookup("file:///movie_128.mp4") == mode, "A full original bank keeps the oldest and saves new files separately")
	var reloaded := read_again()
	check(reloaded.lookup(uri) == mode and reloaded.lookup("file:///movie_128.mp4") == mode, "Both original and additional modes survive restart")
	_test_large_library()
	# A real Video instance exercises restore before native open and live eye swap.
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	video.mode_memory = Memory.new(test_path.path_join("integration"))
	video.mode_memory.remember(uri, newer)
	video.mode_memory.save()
	var host := Host.new()
	video.platform = host
	check(video.open_local(uri, "Selected video"), "Restored source opens")
	# Projection, stereo and eye order are restored; Alpha always starts off (player controls switch it on).
	check(host.calls.back() == [uri, 0, true, Video.AUTOMATIC_PROFILE, false, true]
		and video.geometry == 2 and video.swap_eyes and not video.alpha_requested, "Projection and eye order restore while legacy model resolution is replaced automatically")
	check(not video.alpha_enabled and not video.panel.visible, "Remembered Alpha intent cannot expose passthrough before a complete pair")
	video._waiting_first = false
	video.media.generation = 4
	check(video.toggle_eye_order() and not video.swap_eyes and video.media.session_id == 7 and video.media.generation == 4,
		"Eye order is a shader choice and preserves source/processing generation")
	var loaded := Memory.new(test_path.path_join("integration"))
	loaded.load_saved()
	check(not loaded.lookup(uri).swap_eyes, "Manual eye order persists for the exact file")
	video.stereo_sbs = false
	check(not video.toggle_eye_order(), "Mono source has no L/R swap")
	video.geometry = 0
	video.alpha_requested = false
	check(video.open_local(uri, "Calibration", 1234, false) and not host.calls.back()[4] and video.geometry == 0,
		"Explicit diagnostic open bypasses per-file settings")
	var before := video.mode_memory.sequence
	video.set_alpha(true)
	check(video.mode_memory.sequence == before, "Diagnostic controls do not rewrite user memory")
	video._remember_file = true
	video.geometry = 1
	video._reopen_after_context_loss(uri, "Recovered", 1234, true)
	check(video.geometry == 1 and video._remember_file and host.calls.back()[1] == 1234,
		"Context recovery retains unsaved live choices and memory eligibility")
	host.next_id = -1
	video.open_local(uri, "Failed open")
	before = video.mode_memory.sequence
	video.set_alpha(false)
	check(video.mode_memory.sequence == before, "Rejected source cannot overwrite its remembered settings")
	# Exercise the opt-in aspect fallback without any pixel input from the fake player.
	video.match_frames = false
	video.match_ratio = true
	host.next_id = 7
	var turned := "file:///v/turned_flat.mp4"
	check(video.open_local(turned, "turned_flat.mp4") and video.screen_rotation == 0, "Old and new files start upright")
	before = video.mode_memory.sequence
	video.set_screen_rotation(-90.0)
	video.stage_file_rotation()
	check(video.mode_memory.sequence == before, "Turn preview waits for the existing adjustment commit")
	video.commit_stereo_view()
	video.screen_rotation = 0.0
	video._remember_mode(false)
	loaded.load_saved()
	check(loaded.lookup(turned).get("flat_rotation") == -90.0, "A forced screen placement cannot overwrite the file angle")
	video.mode_memory = loaded
	video.cinema.enabled = true
	video.open_local(uri, "Other video")
	check(video.screen_rotation == 0 and video.cinema.free_rotation == 0, "An unrelated video cannot inherit either angle")
	video.open_local(turned, "turned_flat.mp4")
	video._apply_geometry()
	check(video.screen_rotation == -90 and video.cinema.free_rotation == -90, "Upright restores after a different projection")
	video.set_screen_rotation(37.0)
	video.stage_file_rotation()
	video.commit_stereo_view()
	video._reopen_after_context_loss(turned, "Recovered", 25, true)
	check(video.screen_rotation == 37.0, "An internal reopen retains the live manual turn")
	video.cinema.enabled = false
	video.open_local(turned, "turned_flat.mp4")
	check(video.screen_rotation == 37.0, "Free placement restores an exact slider angle")
	video.set_screen_rotation(0.0)
	video.stage_file_rotation()
	video.commit_stereo_view()
	loaded.load_saved()
	check(not loaded.lookup(turned).has("flat_rotation"), "Straighten removes the saved turn")
	check(Memory.flat_rotation({"flat_rotation": "90"}) == 0 and Memory.flat_rotation({"flat_rotation": INF}) == 0
		and Memory.flat_rotation({"flat_rotation": -181}) == 0, "Bad angles cannot affect placement")
	check(video.open_local("file:///v/show_RL_180.mp4", "show_RL_180.mp4") and host.calls.back()[2] == true
		and video.geometry == 1 and video.swap_eyes and video._layout_pending == null, "Name markers reach native at open")
	check(video.open_local("file:///v/clip.mp4", "clip.mp4") and host.calls.back()[2] == false and video._layout_pending != null,
		"Unmarked name waits for the frame")
	video.media.format = {"width": 8192, "height": 4096, "pixel_aspect": 1.0, "unapplied_rotation_degrees": 0}
	video._complete_layout()
	check(video.geometry == 1 and video.stereo_sbs and not video.top_bottom and not video.stereo_half
		and video._pending_revision.get("stereo", false) and video._layout_pending == null,
		"Unmarked exact 2:1 requests full SBS processing in VR180")
	video._complete_layout()
	check(video.geometry == 1 and video.stereo_sbs, "Completed automatic layout remains VR180 SBS")
	var converted_uri := "file:///v/clip.mp4"
	video.set_projection(0); video.set_stereo_layout(0)
	check(video.set_depth(true) and video.mode_memory.lookup(converted_uri).depth_requested, "Manual conversion is saved for the current file")
	video.set_depth_strength(.65); video._remember_mode()
	check(not video.mode_memory.lookup(converted_uri).has("depth_strength"),"Per-file conversion records no longer store global strength")
	video.set_portrait_enhanced(true)
	check(video.mode_memory.lookup(converted_uri).get("portrait_enhanced", false), "Detailed portrait depth is saved as an independent per-file request")
	var old_strength: Dictionary = video.mode_memory.lookup(converted_uri)
	old_strength.depth_strength = 1.95
	video.mode_memory.remember(converted_uri, old_strength); video.mode_memory.save()
	check(video.open_local("file:///other/clip.mp4", "clip.mp4") and not video.depth_requested and not video.auto_depth and not host.depths.back(),
		"Another URI with the same filename never inherits conversion")
	check(not video.portrait.enhanced, "A new URI does not inherit the previous file's second-model request")
	check(is_equal_approx(video.depth_strength,.65),"Another URI inherits the global video strength without enabling conversion")
	video.media.format = {"width": 8192, "height": 4096, "pixel_aspect": 1.0}
	video._complete_layout()
	check(video.geometry == 1 and video.stereo_sbs and not video.depth_requested and not video._pending_revision.depth,
		"Unmarked first frame defaults to VR180 SBS without inheriting the previous file's depth")
	video.set_projection(2)
	check(not video.depth_requested and not video._pending_revision.depth, "Manual VR selection never needs to exit unwanted depth processing")
	video.mode_memory = Memory.new(test_path.path_join("integration")); video.mode_memory.load_saved()
	check(video.open_local(converted_uri, "clip.mp4") and video.depth_requested and video.auto_depth and host.depths.back(),
		"A fresh store restores this file's conversion before the native open")
	check(video.portrait.enhanced, "A fresh store restores the detailed portrait depth preference")
	check(is_equal_approx(video.depth_strength,.65),"Legacy per-file strength cannot override the global video choice")
	video.media.format = {"width": 8192, "height": 4096, "pixel_aspect": 1.0}
	video._complete_layout()
	check(video.geometry == 0 and not video.stereo_sbs and video.depth_requested and video._layout_pending == null,
		"Remembered flat mono conversion overrides the exact 2:1 fallback")
	check(video.set_depth(false) and not video.mode_memory.lookup(converted_uri).depth_requested, "Manual Off updates only this file's conversion record")
	check(video.open_local("cloud://mount/movie", "clip.mp4") and not host.depths.back(), "A new network video starts without conversion")
	video.set_depth(true)
	video.set_depth_strength(.75); video._remember_mode()
	check(video.open_local(converted_uri, "clip.mp4") and not video.depth_requested and not host.depths.back(), "An older Off file ignores another video's On choice")
	check(is_equal_approx(video.depth_strength,.75),"An Off file uses the latest global nonzero strength")
	check(video.open_local("cloud://mount/movie", "clip.mp4") and video.depth_requested and host.depths.back(), "Another video's Off choice cannot overwrite the network file's On record")
	check(is_equal_approx(video.depth_strength,.75),"Network videos share the global video strength")
	video._reopen_after_context_loss(video.local_uri, video.display_name, 1234, true)
	check(video.depth_requested and host.depths.back(), "Context recovery keeps the current file's live conversion")
	check(is_equal_approx(video.depth_strength,.75),"Context recovery keeps live strength instead of resetting it")
	var legacy := mode.duplicate(true); legacy.geometry = 0; legacy.stereo_sbs = false
	video.mode_memory.remember("file:///legacy.mp4", legacy)
	check(video.open_local("file:///legacy.mp4", "legacy.mp4") and not video.auto_depth and not host.depths.back(), "A legacy mode without a depth field defaults Off")
	check(is_equal_approx(video.depth_strength,.75),"Legacy per-file settings without strength also use the global choice")
	video.set_alpha(true)
	check(video.alpha_requested and not video.mode_memory.lookup("file:///legacy.mp4").alpha_requested, "Manual passthrough is live only and is never saved On")
	video._reopen_after_context_loss(video.local_uri, video.display_name, 1234, true)
	check(video.alpha_requested and host.calls.back()[4], "Context recovery preserves live passthrough")
	video._reopen_at(1234, false)
	check(video.alpha_requested and host.calls.back()[4], "Changing the render path preserves live passthrough")
	video.requested_play = false
	var before_park := host.calls.size()
	video.park(); video.park()
	check(video.parked and video.local_uri == "file:///legacy.mp4" and host.calls.size() == before_park, "Parked: the file stays, nothing is opened")
	video.unpark(4321, false); video.unpark(9, true)
	check(not video.parked and host.calls.size() == before_park + 1 and host.calls.back()[1] == 4321 and host.calls.back()[4] and not video.requested_play,
		"Unparked once at the given place, paused, with its live choices")
	var layer := HeldLayer.new(null)
	video.video_layer = layer; video._layer_session = true; video.video_layer_shown = true; video.media.frame_counter = 9
	before_park = host.calls.size()
	video.park()
	check(layer.hidden == 1 and not video.video_layer_shown, "Parked: the picture layer goes before its decoder does")
	video._update_layer()
	check(layer.hidden == 2 and layer.shown == 0 and host.calls.size() == before_park, "Parked: no frame brings the layer back or reopens the file")
	video.video_layer = null; video._layer_session = false; video.parked = false
	video.server_playback.begin("medialib://server/scene/7")
	video.reverse.active = true
	video.park()
	check(video.server_playback.token.is_empty(), "Parked: the server is told the viewing here is over")
	check(not video.reverse.active, "Parked: a film played backwards goes on forward elsewhere")
	video.unpark(5000, true)
	check(video.requested_play and host.calls.back()[1] == 5000 and host.exact, "Unparked playing, at the exact place")
	video.park(); video.close_video()
	check(not video.parked, "Closing ends the parking")
	check(video.open_local("file:///legacy.mp4", "legacy.mp4"), "Opens again after a parked close")
	check(not host.exact, "Ordinary opens keep the keyframe start")
	video.set_alpha(true)
	check(video.open_local("file:///legacy.mp4", "legacy.mp4") and not video.alpha_requested and not host.calls.back()[4], "Reopening the same unmarked video always starts passthrough Off")
	video.set_alpha(true)
	check(video.open_local("file:///other.mp4", "other.mp4") and not video.alpha_requested and not host.calls.back()[4], "A different video never inherits manual passthrough")
	for lock in [{"geometry": 0, "layout": 0, "depth": false, "fisheye_fov": 180},
			{"geometry": 0, "layout": 0, "depth": true, "fisheye_fov": 180},
			{"geometry": 1, "layout": 1, "depth": false, "fisheye_fov": 180},
			{"geometry": 2, "layout": 4, "depth": false, "fisheye_fov": 200},
			{"geometry": 3, "layout": 2, "depth": false, "fisheye_fov": 180}]:
		video.load_mode_lock(lock)
		video.auto_depth = lock.depth
		var expected: Dictionary = lock.duplicate(); expected.depth = false
		check(video.open_local("file:///v/locked_%d.mp4" % lock.geometry, "locked_%d.mp4" % lock.geometry)
			and video.current_lock() == expected and not host.depths.back() and video._layout_pending == null, "Projection lock cannot carry depth into an unmarked source %d" % lock.geometry)
		video.media.format = {"width": 8192, "height": 4096, "pixel_aspect": 1.0}
		video._complete_layout()
		check(video.current_lock() == expected and video.mode_lock == expected and video._pending_revision.is_empty(),
			"First 2:1 frame preserves locked mode %d" % lock.geometry)
	video.load_mode_lock({})
	video.auto_depth = false
	check(video.open_local("file:///v/clip_alpha.mp4", "clip_alpha.mp4") and host.calls.back()[4] == true and not video.packed_file,
		"Alpha in the name opens with live Alpha")
	video.set_alpha(false)
	check(video.open_local("file:///v/clip_alpha.mp4", "clip_alpha.mp4") and video.alpha_requested and host.calls.back()[4], "Explicit Alpha filename still opts in after manual Off")
	check(video.open_local("file:///v/clip_passthrough.mp4", "clip_passthrough.mp4") and video.alpha_requested, "Passthrough filename marker also opts in")
	var packed_uri := "file:///v/clip_LR_180_FISHEYE_F180_alpha.mp4"
	check(video.open_local(packed_uri, "clip_LR_180_FISHEYE_F180_alpha.mp4") and host.calls.back()[4] == false
		and video.packed_file and video.alpha_wanted() and video.geometry == 2 and video.stereo_sbs, "Packed output shows its own mask without RVM")
	var opens := host.calls.size()
	check(video.set_alpha(false) and not video.alpha_wanted() and host.calls.size() == opens, "Alpha switch toggles the packed mask in place")
	video._reopen_after_context_loss(packed_uri, video.display_name, 1234, true)
	check(video.packed_file and not video.alpha_wanted() and not host.calls.back()[4], "Packed-mask Off survives context recovery without live inference")
	video.set_alpha(true); video._reopen_at(1234, false)
	check(video.packed_file and video.alpha_wanted() and not host.calls.back()[4], "Packed-mask On survives render-path changes without live inference")
	video.mode_memory.remember(packed_uri, {"geometry": 0, "stereo_sbs": false, "swap_eyes": false, "alpha_requested": false, "profile": "320x320"})
	check(video.open_local(packed_uri, "clip_LR_180_FISHEYE_F180_alpha.mp4") and video.geometry == 0 and not video.stereo_sbs,
		"The user's remembered mode wins over the name")
	video.media.format = {"width": 8192, "height": 4096, "pixel_aspect": 1.0}
	video._complete_layout()
	check(video.geometry == 0 and not video.stereo_sbs and video._pending_revision.is_empty(),
		"First 2:1 frame preserves the per-file choice over explicit VR naming")
	check_auto_3d(video, host)
	video.queue_free()
	await process_frame
	var half_uri := "file:///v/half.webm"
	var half_mode := mode.duplicate(true)
	half_mode.merge({"geometry": 2, "top_bottom": true, "stereo_half": true}, true)
	check(memory.remember(half_uri, half_mode) and memory.save() and read_again().lookup(half_uri) == half_mode, "Half packing survives both checksummed banks")
	var report := {"state": "passed" if failures.is_empty() else "failed", "checks": checks,
		"scope": "Actual Windows files and Godot player with mocked MPV; Android storage/power loss/URI permission not exercised",
		"failures": failures}
	write(test_path.path_join("verification.json"), JSON.stringify(report, "\t"))
	print("File mode memory host checks: %s (%d), evidence=%s" % [report.state, checks, test_path])
	for failure in failures:
		push_error(failure)
	quit(0 if failures.is_empty() else 1)

func check_auto_3d(video: Node3D, host: RefCounted) -> void:
	video.mode_memory = Memory.new(test_path.path_join("auto-3d"))
	check(not video.default_auto_depth, "Video conversion defaults Off independently of earlier file choices")
	video.open_local("file:///default-off.mp4", "default-off.mp4")
	video.media.format = {"width": 1920, "height": 1080}; video._complete_layout()
	check(not video.depth_requested, "New flat video remains 2D with the default disabled")
	video.default_auto_depth = true
	check(not video.depth_requested, "Changing the global default does not change the open video")
	video.open_local("file:///default-on.mp4", "default-on.mp4")
	check(not host.depths.back() and video._default_depth_pending, "Unknown layout is detected before starting default conversion")
	video.media.format = {"width": 1920, "height": 1080}; video._complete_layout()
	check(video.depth_requested and video._pending_revision.get("depth", false), "Detected flat video starts default conversion even when its provisional layout was already flat")
	video.default_auto_depth = false
	video._reopen_after_context_loss(video.local_uri, video.display_name, 1234, true)
	check(video.depth_requested and host.depths.back(), "Internal recovery retains conversion after the global default changes")
	video.set_depth(true)
	video.open_local("file:///default-on.mp4", "default-on.mp4")
	check(video.depth_requested and host.depths.back(), "Remembered On wins over global Off")
	video.set_depth(false)
	video.default_auto_depth = true
	video.open_local("file:///default-on.mp4", "default-on.mp4")
	check(not video.depth_requested and not video.auto_depth and not host.depths.back(), "Remembered Off wins over global On")
	check(video.mode_memory.remember("file:///legacy-auto.mp4", {"geometry": 0, "stereo_sbs": false,
		"swap_eyes": false, "alpha_requested": false, "profile": "320x320"}), "Legacy fixture has a valid pre-conversion mode record")
	video.open_local("file:///legacy-auto.mp4", "legacy-auto.mp4")
	check(not video.depth_requested and not video.auto_depth, "Existing file modes without a depth field retain their old Off choice")
	for name in ["movie_180_LR.mp4", "movie_360_mono.mp4", "movie_FISHEYE_LR.mp4", "movie_flat_SBS.mp4", "movie_flat_TB.mp4"]:
		video.open_local("file:///" + name, name)
		check(not host.depths.back(), "Known VR/stereo source opens without conversion: " + name)
		video.media.format = {"width": 3840, "height": 2160}; video._complete_layout()
		check(not video.depth_requested, "Known VR/stereo source stays unconverted: " + name)
	for sample in [{"width": 8192, "height": 4096}, {"width": 4096, "height": 4096},
			{"width": 7680, "height": 2160}, {"width": 1920, "height": 1080, "stereo_mode": "sbs2l"},
			{"width": 3840, "height": 1080, "spatial_video": true, "stereo_mode": "sbs2l"}]:
		video.open_local("file:///detected-%d.mp4" % checks, "unmarked.mp4")
		check(not host.depths.back(), "Pending source never starts default conversion before metadata")
		video.media.format = sample; video._complete_layout()
		check(not video.depth_requested, "Detected VR, native stereo or spatial video skips conversion: " + str(sample))
	video.open_local("file:///manual-before-layout.mp4", "unmarked.mp4")
	video.set_depth(false)
	video.media.format = {"width": 1920, "height": 1080}; video._complete_layout()
	check(not video.depth_requested, "Manual Off before detection survives delayed layout completion")
	video.open_local("file:///default_alpha.mp4", "default_alpha.mp4")
	video.media.format = {"width": 1920, "height": 1080}; video._complete_layout()
	check(video.alpha_requested and not video.depth_requested, "Filename passthrough retains priority over automatic conversion")
	for lock in [{"geometry": 0, "layout": 0}, {"geometry": 1, "layout": 1}, {"geometry": 0, "layout": 1}]:
		lock.depth = false; lock.fisheye_fov = 180
		video.load_mode_lock(lock)
		video.open_local("file:///default-lock-%d.mp4" % checks, "unmarked.mp4")
		check(not host.depths.back(), "A projection lock still waits for the decoded size")
		video.media.format = {"width": 3840, "height": 2160}; video._complete_layout()
		check(video.depth_requested == (lock.geometry == 0 and lock.layout == 0), "Global conversion respects the locked projection and eye layout")
	video.load_mode_lock({"geometry": 0, "layout": 0, "depth": false, "fisheye_fov": 180})
	video.open_local("file:///large-lock.mp4", "unmarked.mp4")
	video.media.format = {"width": 8192, "height": 4096}; video._complete_layout()
	check(video.geometry == 0 and not video.stereo_sbs and not host.depths.back() and not video.depth_requested, "Flat lock on 8K keeps 2D without conversion")
	video.load_mode_lock({})
	video.open_local("file:///web-default.mp4", "Misleading VR180 title", 0, true, false, "", {"web_fullscreen": true})
	check(not host.depths.back(), "Flat web fullscreen waits for the decoded size")
	video.media.format = {"width": 1920, "height": 1080}; video._complete_layout()
	check(video.depth_requested and video._pending_revision.get("depth", false), "Resolved flat web fullscreen follows the opted-in global default")
	video.open_local("file:///web-large.mp4", "Video", 0, true, false, "", {"web_fullscreen": true})
	video.media.format = {"width": 7680, "height": 4320}; video._complete_layout()
	check(not host.depths.back() and not video.depth_requested and not video.auto_depth, "8K web fullscreen skips automatic conversion")
	var large := "file:///large-flat.mp4"
	video.open_local(large, "movie_flat_2D.mp4")
	video.media.format = {"width": 7680, "height": 4320}; video._complete_layout()
	check(not host.depths.back() and not video.depth_requested, "Explicit flat filename cannot start automatic conversion on an 8K video")
	check(video.set_depth(true) and video._pending_revision.get("depth", false), "Manual conversion remains available on an 8K video")
	video.mode_memory = Memory.new(video.mode_memory.directory); video.mode_memory.load_saved()
	check(video.mode_memory.lookup(large).get("depth_manual", false), "The manual choice survives a fresh settings read")
	video.open_local("file:///other-large.mp4", "movie.mp4")
	video.media.format = {"width": 7680, "height": 4320}; video._complete_layout()
	check(not video.depth_requested and not host.depths.back(), "Manual conversion does not carry over to the next large file")
	video.open_local(large, "movie_flat_2D.mp4")
	check(host.depths.back() and video.depth_requested, "A saved manual 8K choice still takes effect")
	video.set_depth(false)
	video.open_local(large, "movie_flat_2D.mp4")
	video.media.format = {"width": 7680, "height": 4320}; video._complete_layout()
	check(not video.depth_requested and not host.depths.back(), "Switching back to 2D cancels the saved 8K override")
	var old_on := {"geometry": 0, "stereo_sbs": false, "swap_eyes": false, "alpha_requested": false,
		"profile": "320x320", "depth_requested": true}
	for width in [3840, 7680]:
		var uri := "file:///old-%d.mp4" % width
		video.mode_memory.remember(uri, old_on)
		video.open_local(uri, "Video")
		check(not host.depths.back(), "Pre-upgrade conversion waits for size: %d" % width)
		video.media.format = {"width": width, "height": 2160 if width == 3840 else 4320}; video._complete_layout()
		video._remember_mode(false)
		check(video.depth_requested == (width == 3840) and not video.mode_memory.lookup(uri).get("depth_manual", false),
			"Old conversion follows the size limit without becoming a manual choice: %d" % width)
	for early in [true, false]:
		var identity := "usb://stable/" + "a".repeat(64) + "/large-%s" % early
		video.mode_memory.remember(identity, old_on)
		video.open_local("usb://temporary/large-%s" % early, "Video")
		if early: video._restore_usb_mode(identity)
		video.media.format = {"width": 7680, "height": 4320}; video.media.frame_counter = 1; video._complete_layout()
		if not early: video._restore_usb_mode(identity)
		check(not video.depth_requested and not video._default_depth_pending and not video._pending_revision.get("depth", false),
			"USB identity and decoded size may arrive in either order: %s" % early)
	video.open_local("file:///manual-large.mp4", "movie.mp4")
	check(video.set_depth(true), "A viewer can select conversion while waiting for the first frame")
	video.media.format = {"width": 7680, "height": 4320}; video._complete_layout()
	check(video.depth_requested and video.auto_depth, "Manual On before first frame wins over the size limit")
	video.auto_depth = false; video.depth_requested = false
	video.open_local("file:///diagnostic.mp4", "diagnostic.mp4", 0, false)
	check(not video.depth_requested and not host.depths.back(), "Explicit diagnostic/internal mode does not apply the global default")
