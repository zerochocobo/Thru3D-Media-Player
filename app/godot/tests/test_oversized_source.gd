extends SceneTree
## HEVC larger than the 8192x4320 GPU slots, which only PICO Space Pro decodes: the film plays, and what works on
## copies of its pictures (AI passthrough, 2D to 3D, picture quality mode, reverse playback) stays off and says why.
const Video := preload("res://scripts/mpv_video_display.gd")
const Reverse := preload("res://scripts/reverse_playback.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Modern := preload("res://scripts/modern_ui/player.gd")
const I18n := preload("res://scripts/i18n.gd")
const FILM := "file:///film_360_TB.mp4"
var checks := 0
var failures: Array[String] = []

class BindingProbe extends "res://scripts/pair_texture_binding.gd":
	func bind(target: ShaderMaterial, pair: Dictionary) -> bool:
		material = target; ticket = pair.duplicate(true); return true

class Host extends RefCounted:
	var revisions: Array = []
	var pair: Dictionary = {}
	func mpv_supported() -> bool: return true
	func revise_mpv_video(id: int, _stereo: bool, alpha: bool, _profile: String, _target: int,
		depth: bool, _tb: bool, _exact: bool, _forward: bool = false) -> int:
		revisions.append([alpha, depth]); return id + 1
	func set_mpv_playing(_id: int, _value: bool) -> void: pass
	func set_mpv_speed(_id: int, _value: float) -> bool: return true
	func close_mpv_video(_id: int) -> void: pass
	func claim_mpv_pair(_id: int, _token: int) -> String: return JSON.stringify(pair)
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func detach_mpv_pair(_id: int, _token: int) -> bool: return true
	func mpv_reverse(_id: int, _command: int, _position: int, _value: bool) -> bool: return true
	func mpv_reverse_state(_id: int) -> PackedInt32Array: return PackedInt32Array([0, 0, 0, 0, 1920, 1080, 60000, 0, 150, 1])
	func enhance_frame_texture() -> void: pass
	func enhance_layer_texture() -> void: pass
	func set_layer_picture_quality(_enabled: bool) -> void: pass

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

## A picture [size] arrives. [drawn] is what the eye buffers get of it, smaller where the slots cannot hold it.
func show(video: Node3D, size: Vector2i, us: int, drawn := Vector2i.ZERO) -> void:
	if drawn == Vector2i.ZERO: drawn = size
	video.platform.pair = {"session_id": video.media.session_id, "logical_session_id": 7, "generation": 2,
		"format_revision": 1, "effect_revision": 1, "model_generation": 1, "color_target": "layer",
		"frame_id": us, "pts_us": us, "source_epoch": 2, "slot_token": 10, "width": drawn.x, "height": drawn.y,
		"source_width": size.x, "source_height": size.y,
		"alpha_requested": false, "inference_ran": false, "source_pts_verified": true}
	video._pending_pair = video.platform.pair
	video._present_pending()

func open(video: Node3D, uri := FILM) -> void:
	video.reverse = Reverse.new(video)
	video.platform = Host.new()
	video.control.close(); video._pending_revision.clear(); video._waiting_first = false
	video.alpha_requested = false; video.depth_requested = false; video.auto_depth = false; video.packed_file = false
	video.geometry = Video.Geometry.Geometry.FLAT; video.stereo_sbs = false; video.top_bottom = false
	video.local_uri = uri; video.picker_error = ""; video.cast_token = 0
	video.media.begin(7); video.media.state = "playing"; video.media.error = ""
	video.media.playback = {"details": {"seekable": "yes", "container_fps": "30.000000"}}
	video._layer_session = true; video.requested_play = true
	video.control.observe(0, 600000)

func sizes() -> void:
	check(Video.exceeds_slots(7680, 5760) and Video.exceeds_slots(7680, 7680) and Video.exceeds_slots(8192, 8192), "The three films users sent logs of")
	check(not Video.exceeds_slots(8192, 4320) and not Video.exceeds_slots(8192, 4096) and not Video.exceeds_slots(5760, 5760), "8K and square 5.7K are ordinary")

func effects(video: Node3D) -> void:
	open(video); show(video, Vector2i(3840, 2160), 1000000)
	check(not video.oversized_source() and video.reverse.reason().is_empty(), "An ordinary film is left alone")
	check(video.set_depth(true), "with 2D to 3D")
	open(video)
	check(not video.oversized_source(), "Nothing is known before the first picture")
	show(video, Vector2i(7680, 7680), 1000000)
	check(video.oversized_source(), "The first picture names the size")
	check(video.platform.revisions.is_empty(), "A film opened plainly is not made again")
	check(not video.set_depth(true) and not video.depth_requested and not video.auto_depth, "No 2D to 3D")
	check(not video.set_alpha(true) and not video.alpha_requested, "No AI passthrough")
	check(video.reverse.reason() == Reverse.OVERSIZED and not video.reverse.start(), "No reverse playback, with the reason")
	check(not video.picture_quality_available() and video.picture_quality_blocker() == "size", "No picture quality mode, with the reason")
	check(Menu.PICTURE_QUALITY_BLOCKERS.size == Reverse.OVERSIZED, "Both say the same")
	check(video.set_depth(false) and video.set_alpha(false), "Turning them off is always taken")
	# The eye buffers draw it smaller; the size the film has still decides.
	open(video, "file:///hdr.mp4"); show(video, Vector2i(8192, 8192), 1000000, Vector2i(5948, 5948))
	check(video.oversized_source() and int(video.media.format.width) == 5948, "Known in the eye buffers too")
	video.local_uri = "file:///next.mp4"
	check(not video.oversized_source() and not video.picture_quality_blocker() == "size", "The next film starts afresh")

## The file's memory, its name or the default can start an effect before the size is known.
func started_with(video: Node3D) -> void:
	for effect in ["depth_requested", "alpha_requested"]:
		open(video, "file:///%s.mp4" % effect); video.set(effect, true); video.auto_depth = effect == "depth_requested"
		show(video, Vector2i(8192, 8192), 1000000, Vector2i(5948, 5948))
		check(not video.get(effect) and not video.auto_depth, "The first picture ends it: " + effect)
		check(video.platform.revisions == [[false, false]], "and the session goes on without it: %s %s" % [effect, video.platform.revisions])
		video._drop_oversized_effects()
	# Passthrough asked for before the film's first report waits for it (_try_revision). No picture is taken until that
	# request has been carried out; the first one after it ends the effect.
	open(video, "file:///asked_early.mp4"); video.alpha_requested = true
	video._pending_revision = {"stereo": false, "alpha": true, "profile": "", "position_ms": -1, "depth": false, "top_bottom": false, "seek_mode": "speed"}
	show(video, Vector2i(8192, 8192), 1000000, Vector2i(5948, 5948))
	check(not video.oversized_source() and video.platform.revisions.is_empty(), "The request goes first")
	video._pending_revision.clear(); show(video, Vector2i(8192, 8192), 1000000, Vector2i(5948, 5948))
	check(not video.alpha_requested and video.platform.revisions == [[false, false]], "then the size ends it: %s" % [video.platform.revisions])
	# A 360 recording of an Insta360 camera is larger than its decoded pictures and never copied whole.
	open(video, "file:///clip.insv")
	video._follow_oversized({"insv": true, "width": 7680, "height": 3840, "source_width": 11904, "source_height": 5952})
	check(not video.oversized_source(), "A camera's panorama is another matter")

func menus() -> void:
	for layout in [Menu, Modern]:
		var menu: Node3D = layout.new()
		menu._state = {"has_video": true, "geometry": 0, "stereo": false}
		check(menu._can_depth() and menu._enabled("depth") and menu._enabled("alpha"), "Ordinary films offer both")
		menu._state.oversized = true
		check(not menu._can_depth() and not menu._enabled("depth") and not menu._enabled("alpha"), "Greyed for this size")
		check(menu._depth_tip() == I18n.t(Menu.OVERSIZED), "and the button says why")
		menu.free()

func run() -> void:
	I18n.use("en")
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video._binding = BindingProbe.new(); video._remember_file = false; video.history_enabled = false
	sizes()
	effects(video)
	started_with(video)
	menus()
	for message in failures: printerr("OVERSIZED_SOURCE failure: ", message)
	print("OVERSIZED_SOURCE checks=", checks, " failures=", failures.size())
	video.platform = null; video.free()
	quit(failures.size())
