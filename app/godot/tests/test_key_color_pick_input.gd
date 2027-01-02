extends SceneTree
## ChromaKey's eyedropper through the real player: its button in the mode popup puts the menus away, the
## trigger or a pinch takes a colour and brings the popup back, B or the palm-up gesture changes nothing.
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Picker := preload("res://scripts/key_color_picker.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	func mpv_supported() -> bool: return true
	func open_mpv_video(_u: String, _s: int, _st: bool, _p: String, _a: bool, _v: bool, _d: bool = false, _t: bool = false, _e: bool = false) -> int: return 21
	func revise_mpv_video(_i: int, _s: bool, _a: bool, _p: String, _at: int, _d: bool = false, _t: bool = false, _e: bool = false, _k: bool = false) -> int: return 21
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func set_mpv_video_layer(_enabled: bool) -> void: pass

## Everything but the GPU: headless has no picture to read, so the colour is given.
class GivenColor extends Picker:
	var give: Variant = Color(0.02, 0.03, 0.02)
	func cursor(_origin: Vector3, _direction: Vector3) -> Variant: return Vector3(0, 1.5, -2)
	func read_due(_parent: Node3D, _eye: Vector3) -> void:
		if _aim == null or found or give == null: return
		color = give; found = true; surface.try_key_pick(color, 0.0)

class RoutingMain extends Main:
	var grabs := 0
	func _ray(_hand: String) -> Variant: return [Vector3(0, 1.5, 0), Vector3.FORWARD]
	func _begin_grab(_hand: String, _keep_controls: bool = false) -> void: grabs += 1
	func _update_background() -> void: pass
	func _input_focused() -> bool: return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var layout := OS.get_cmdline_user_args().has("modern")
	var app := RoutingMain.new(); app.settings_path = "user://key_pick_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	if layout: app.ui_prefs.layout = "modern"
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.video_menu.dismiss()
	var video: Node3D = app.video
	video.set_process(false); video.platform = Host.new(); video.video_layer = null
	video.open_local("file:///key_pick.mp4", "key_pick.mp4", 0, true)
	var texture := ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))
	var ticket := {"session_id": video.media.session_id, "slot_token": 1, "width": 1920, "height": 1080, "color_target": "texture", "color_uv_scale": [1.0, 1.0], "rotation_degrees": 0, "pts_us": 1}
	video._binding.layer = false; video._binding.material = video.material; video._binding.color_rid = texture.get_rid(); video._binding.ticket = ticket
	video.media.last_pair = ticket.duplicate(true); video.media.frame_counter = 1; video.media.state = "paused"
	video.media.format = {"width": 1920, "height": 1080, "pixel_aspect": 1.0, "source_rotation_degrees": 0, "unapplied_rotation_degrees": 0}
	video._waiting_first = false; video.panel.visible = true
	check(video.set_chroma_key(true) and video.chroma_active(), "ChromaKey is on")
	var picker := GivenColor.new(); app.key_picker = picker
	app._show_player_menu()
	var menu: Node3D = app.player_menu
	if layout: check(menu._modern_finish(), "The modern player menu is up")
	menu.open_modes()
	var target: Array = menu._buttons.filter(func(b): return b.target == Menu.MODE_CHROMA_PICK)
	check(target.size() == 1 and target[0].enabled, "The eyedropper is in ChromaKey's panel")

	# The trigger: out, take, back.
	menu._activate(Menu.MODE_CHROMA_PICK)
	check(picker.drawing() and not menu.visible and video.chroma.raw, "Its button puts the menus away and shows the whole film")
	app._tick_key_pick()
	check(picker.drawing() and picker._caption.visible, "Words say what to do")
	check(app._route_controller_button("trigger_click", "right_hand") == "routed.key_color_pick" and app.grabs == 0, "The trigger goes to it, not to the picture")
	app._tick_key_pick()
	check(video.chroma.preset == "picked" and not video.chroma.raw and picker.drawing(), "Held, the colour is tried")
	app._route_controller_release("trigger_click", "right_hand")
	app._tick_key_pick()
	check(not picker.drawing() and video.chroma.picked.is_equal_approx(Color(0.02, 0.03, 0.02)), "Let go, it is kept")
	check(menu.visible and menu._mode_open, "and ChromaKey's panel is back")
	check(app.get_node_or_null("KeyColorCaption") == null or app.get_node("KeyColorCaption").is_queued_for_deletion(), "Its words are gone")

	# B: nothing changed.
	var before: Dictionary = video.chroma.snapshot()
	picker.give = Color(0.1, 0.5, 0.1)
	menu._activate(Menu.MODE_CHROMA_PICK)
	app._route_controller_button("trigger_click", "right_hand"); app._tick_key_pick()
	check(video.chroma.snapshot() != before, "Another colour is being tried")
	app._route_controller_button("by_button", "right_hand")
	check(not picker.drawing() and video.chroma.snapshot() == before and menu.visible and menu._mode_open, "B puts the colour before back, and the panel")

	# A bare hand: pinch and the palm-up gesture.
	menu._activate(Menu.MODE_CHROMA_PICK)
	app._on_pointer_button("trigger_click", "left_hand"); app._tick_key_pick()
	app._on_pointer_release("trigger_click", "left_hand"); app._tick_key_pick()
	check(not picker.drawing() and video.chroma.picked.is_equal_approx(Color(0.1, 0.5, 0.1)) and app.grabs == 0, "A pinch takes a colour too")
	menu._activate(Menu.MODE_CHROMA_PICK)
	app._on_pointer_button("menu_button", "left_hand")
	check(not picker.drawing() and video.chroma.picked.is_equal_approx(Color(0.1, 0.5, 0.1)), "The palm-up gesture leaves it as it was")

	# Released where there is no film: it stays out. ChromaKey turned off or the film closed: it goes.
	menu._activate(Menu.MODE_CHROMA_PICK)
	picker.give = null; picker.press("right_hand", Vector3.ZERO, Vector3.FORWARD); picker._aim = null; picker.release("right_hand", null)
	app._tick_key_pick()
	check(picker.drawing() and video.chroma.raw, "Beside the film nothing is taken and it can be tried again")
	video.set_chroma_key(false); app._tick_key_pick()
	check(not picker.drawing() and not video.chroma.picking(), "ChromaKey off puts it away")
	app._on_pointer_button("trigger_click", "right_hand")
	check(app.grabs == 1, "and the trigger is the picture's again")
	video.media.state = "closed"; video.local_uri = ""
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("KeyColorPickInput: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
