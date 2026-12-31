extends SceneTree
## One eye and the view ahead: what a request asks for, the frame's own presses, the setting and what is said
## when a film cannot be cut. The pictures themselves are checked in tools/Test-CaptureLook.py and Test-EyeCut.py.
const Fixtures := preload("res://tests/test_video_capture.gd")
const Capture := preload("res://scripts/video_capture.gd")
const View := preload("res://scripts/capture_view.gd")
const Frame := preload("res://scripts/capture_frame.gd")
const Library := preload("res://scripts/library_menu.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

class Platform extends Fixtures.Platform:
	var views := true
	func original_capture_views_supported() -> bool: return views

class Film extends Fixtures.Video:
	const SPHERE_RADIUS := 50.0
	var view_camera := Camera3D.new()
	var panel := Node3D.new()
	var viewing_eye := 0
	var frame_sequential := false
	var spatial := false
	var cube := false
	var mirror := Vector2i.ZERO
	var disc := {"menu_session": false}
	func _init() -> void:
		platform = Platform.new()
		captures = Capture.new(self)
		add_child(panel); add_child(view_camera)
	func is_spatial_video() -> bool: return spatial
	func _stream_mesh_active() -> bool: return cube
	func active_mirror() -> Vector2i: return mirror

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

func film() -> Film:
	var value := Film.new()
	root.add_child(value)
	return value

## The next request of this kind, with the fixture's worker freed again.
func shot(video: Film, choice: String) -> Dictionary:
	video.captures.view = choice
	video.captures.jobs.clear()
	check(video.captures.screenshot(), "Screenshot accepted: " + choice)
	return video.platform.requests[-1]

func vector(look: Array, at: int) -> Vector3: return Vector3(look[at], look[at + 1], look[at + 2])

func check_requests() -> void:
	var video := film()
	var plain := shot(video, "stereo")
	check(not plain.has("view"), "The default asks for the file's own picture, as before")
	for eye in 2:
		var request := shot(video, ["left", "right"][eye])
		check(int(request.view.eye) == eye and not request.view.apart and not request.view.has("look"), "One eye is asked for by the viewer's own side")
		check(request.mode == plain.mode and request.position_us == plain.position_us and request.exact_frame == plain.exact_frame, "One eye changes neither the layout stated nor the moment")
	video.spatial = true
	check(shot(video, "left").view.apart, "A spatial film's eyes are not halves of its picture")
	video.spatial = false; video.frame_sequential = true
	check(shot(video, "right").view.apart, "Nor are those of a film with alternating frames")
	video.frame_sequential = false; video.stereo_sbs = false
	for choice in ["left", "right"]: check(not shot(video, choice).has("view"), "A 2D film has nothing to take away")
	video.requested_play = true
	var ahead := shot(video, "view")
	check(ahead.view.has("look") and ahead.exact_frame, "A mono panorama has a view too, of the very moment even while playing")
	video.geometry = 0
	check(not shot(video, "view").has("view") and not video.captures.wants_frame(), "A flat 2D film is already an ordinary picture")
	video.stereo_sbs = true
	var flat := shot(video, "view")
	check(int(flat.view.eye) == 0 and not flat.view.has("look") and not video.captures.wants_frame(), "A flat 3D film's current view is one eye, without a frame")
	video.viewing_eye = 2
	check(int(shot(video, "view").view.eye) == 1, "Watching with the right eye takes the right eye")
	video.geometry = 3; video.cube = true
	check(not video.captures.wants_frame() and not shot(video, "view").has("view"), "A cube layout is not looked into")
	video.platform.results[video.platform.requests.size()] = {"state": "saved", "directory": "Pictures/Thru3D"}
	video.captures._poll_after = 0; video.captures.tick()
	check(video.captures.notice.contains(I18n.t("This film cannot be cut this way. Its own picture was saved.")), "and the viewer is told so")
	video.platform.views = false; video.cube = false
	video.captures.clip_view = "left"
	for choice in ["left", "view"]: check(not shot(video, choice).has("view"), "Without support the request stays as it always was")
	check(not video.captures.wants_frame(), "and no frame is shown")
	video.free()

func check_clips() -> void:
	var video := film()
	var loop := {"id": "a", "a_ms": 1000, "b_ms": 5000}
	for pictures in View.VALUES[View.KEY]: for choice in View.VALUES[View.CLIPS]:
		video.captures.view = pictures; video.captures.clip_view = choice; video.captures.jobs.clear(); video.captures.recording.clear()
		check(video.captures.start(), "Recording starts: " + choice)
		var live: Dictionary = video.platform.requests[-1]
		video.captures.jobs.clear(); video.captures.recording.clear()
		check(video.captures.export_loop(loop), "Loop is exported: " + choice)
		var range_clip: Dictionary = video.platform.requests[-1]
		for request in [live, range_clip]:
			if choice in ["left", "right"]: check(int(request.view.eye) == int(choice == "right") and not request.view.has("look"), "Clips keep the chosen eye")
			else: check(not request.has("view") and not request.has("refused"), "Clips keep both eyes, whatever pictures keep: " + pictures)
		video.captures.jobs.clear(); video.captures.recording.clear(); video.captures.screenshot()
		var still: Dictionary = video.platform.requests[-1]
		check(still.has("view") == (pictures != "stereo") and still.get("view", {}).has("look") == (pictures == "view")
			and (pictures not in ["left", "right"] or int(still.view.eye) == int(pictures == "right")), "Pictures keep their own choice: %s beside %s" % [pictures, choice])
	for flag in ["both_eyes", "other_eye", ""]:
		video.captures.jobs.clear(); video.captures.recording.clear(); video.captures.clip_view = "left"
		video.captures.export_loop(loop)
		video.platform.results[video.platform.requests.size()] = {"state": "saved", "directory": "Movies/Thru3D", "name": "a.mp4", flag: true}
		video.captures._poll_after = 0; video.captures.tick()
		check(video.captures.notice.contains("a.mp4") and video.captures.notice.contains(I18n.t("This film cannot be cut this way. Its own picture was saved.")) == (flag != ""),
			"A clip kept whole says so, beside where it went: " + flag)
	video.free()

func check_look() -> void:
	var video := film()
	var look := View.look(video)
	check(look.size() == 16 and vector(look, 6).is_equal_approx(Vector3.FORWARD) and vector(look, 9) == Vector3.ZERO, "Facing the film's middle")
	video.view_camera.rotation = Vector3(deg_to_rad(10), deg_to_rad(-30), 0)
	look = View.look(video)
	var ahead := vector(look, 6)
	check(absf(rad_to_deg(atan2(ahead.x, -ahead.z)) - 30.0) < 0.01 and absf(rad_to_deg(asin(ahead.y)) - 10.0) < 0.01, "Turned right and up is right and up in the film")
	# The film itself turned to where the viewer sits, zoomed and shifted: only the difference counts.
	video.panel.transform = Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(-30), 0)), Vector3(4, 0, 0))
	look = View.look(video)
	ahead = vector(look, 6)
	check(absf(atan2(ahead.x, -ahead.z)) < 0.001 and is_equal_approx(vector(look, 9).length(), 4.0 / 50.0), "The turned film's own axes, in sphere radii")
	check(vector(look, 0).cross(vector(look, 3)).is_equal_approx(-ahead), "Right, up and ahead belong together")
	video.view_camera.position = Vector3(900, 0, 0)
	check(vector(View.look(video), 9).length() < 0.98, "A viewer outside the sphere still looks from within")
	video.mirror = Vector2i(1, 0)
	check(View.look(video).slice(14) == [1, 0], "A mirrored film is saved as it is seen")
	video.free()

func main_with(video: Film) -> Node3D:
	var app := Fixtures.Main.new()
	app.video = video
	app.capture_frame = Frame.new()
	root.add_child(app.capture_frame)
	return app

func check_frame() -> void:
	var video := film()
	var app := main_with(video)
	var menu := Menu.new()
	menu.state_provider = func(): return {"has_video": true, "geometry": 1, "capture": video.captures.snapshot()}
	root.add_child(menu); app.player_menu = menu
	var frame: Node3D = app.capture_frame
	video.captures.view = "left"
	menu.toggle(); app._on_menu_action("capture_screenshot")
	check(not frame.visible and menu.visible and video.platform.requests.size() == 1, "One eye is saved at once, with the menu left alone")
	video.captures.jobs.clear(); video.captures.view = "view"
	app._on_menu_action("capture_screenshot")
	check(frame.visible and not menu.visible and video.platform.requests.size() == 1, "The camera button shows the frame first and takes nothing")
	app._on_controller_button("trigger_click", "right_hand")
	check(video.platform.requests.size() == 2 and video.platform.requests[1].view.has("look") and not frame.visible, "The trigger takes what is framed")
	check(app._controller_consumed.get("right_hand/trigger_click", false), "and does nothing else")
	app.controller_bindings.release("right_hand", "trigger_click")
	video.captures.jobs.clear(); frame.open(video.local_uri)
	check(video.captures.start(), "Recording under the frame")
	app._on_controller_button("by_button", "right_hand")
	check(not frame.visible and not video.captures.recording.is_empty() and video.platform.requests.size() == 3, "B puts the frame away and leaves the recording running")
	app.controller_bindings.release("right_hand", "by_button")
	video.captures.jobs.clear(); video.captures.recording.clear(); frame.open(video.local_uri)
	app._on_pointer_button("trigger_click", "left_hand")
	check(video.platform.requests.size() == 4 and not frame.visible, "A pinch or a mouse button takes it as well")
	video.captures.jobs.clear(); frame.open(video.local_uri)
	app.controller_bindings.press("left_hand", "grip_click")
	app._on_controller_button("trigger_click", "left_hand")
	check(frame.visible and video.platform.requests.size() == 4, "Grip and trigger remain the start of a combination")
	app.controller_bindings.release("left_hand", "grip_click"); app.controller_bindings.release("left_hand", "trigger_click")
	video.captures.screenshot()
	check(app._capture_frame_press("trigger_click") and frame.visible, "While one picture is being saved the frame waits for the next press")
	video.captures.jobs.clear(); video.valid_frame = false
	check(video.captures.can_frame() and not video.captures.wants_frame() and app._capture_frame_press("trigger_click") and frame.visible,
		"During a skip there is no picture yet: the frame stays and the press takes nothing")
	video.valid_frame = true
	frame.sync(video.local_uri, true); check(frame.visible, "The frame stays with its film")
	frame.sync("file:///next.mp4", true); check(not frame.visible, "and goes with it")
	frame.open(video.local_uri); frame.sync(video.local_uri, false); check(not frame.visible, "and when a menu comes up")
	check(not app._capture_frame_press("trigger_click"), "A hidden frame takes no press")
	app.player_menu = null; app.video = null; menu.free(); frame.free(); app.free(); video.free()

func rows(library: Node3D) -> Array:
	return library.rows.filter(func(row): return row.get("key") in View.TITLES)

func check_setting() -> void:
	var video := film()
	var path := "user://test_capture_view.cfg"
	var app := main_with(video)
	app.settings = ConfigFile.new(); app.settings_path = path
	check(View.load_value(app.settings) == "stereo" and View.load_value(app.settings, View.CLIPS) == "stereo", "Both eyes until chosen otherwise")
	# One choice for both until 0.20.16: each goes on as it was.
	for old in {"stereo": "stereo", "left": "left", "right": "right", "view": "stereo"}.keys():
		var before := ConfigFile.new(); before.set_value("video", View.KEY, old)
		check(View.load_value(before) == old and View.load_value(before, View.CLIPS) == ("stereo" if old == "view" else old), "Kept from the single choice: " + old)
	app.settings.set_value("video", View.KEY, "left")
	video.captures.view = View.load_value(app.settings); video.captures.clip_view = View.load_value(app.settings, View.CLIPS)
	app._on_setting_changed(View.KEY, "view")
	var stored := ConfigFile.new(); stored.load(path)
	check(video.captures.view == "view" and View.load_value(stored) == "view", "The choice applies at once and is kept")
	check(video.captures.clip_view == "left" and View.load_value(stored, View.CLIPS) == "left", "and recordings stay as they were, also the next time")
	app._on_setting_changed(View.CLIPS, "right"); stored.load(path)
	check(video.captures.clip_view == "right" and View.load_value(stored, View.CLIPS) == "right" and View.load_value(stored) == "view", "Recordings have their own")
	app._on_setting_changed(View.CLIPS, "view")
	check(video.captures.clip_view == "stereo", "The view ahead is for pictures only")
	app._on_setting_changed(View.KEY, "sideways")
	check(video.captures.view == "stereo", "An unknown value is the default")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var state := {}
	var library := Library.new()
	library.settings_provider = func(): return state
	root.add_child(library)
	library.section = Library.Section.SETTINGS; library.tab = Library.VIDEO_TAB; library.visible = true
	library.refresh()
	check(rows(library).is_empty(), "No row where only the file's own picture can be saved")
	state[View.KEY] = "view"; state[View.CLIPS] = "right"; library.refresh()
	var both := rows(library)
	check(both.size() == 2 and library.rows.find(both[1]) == library.rows.find(both[0]) + 1, "Two rows, one under the other")
	check(both[0].key == View.KEY and both[0].value == "view" and both[0].choices.size() == 4 and not str(both[0].info).is_empty(), "Screenshots with four choices and their explanation")
	check(both[1].key == View.CLIPS and both[1].value == "right" and both[1].choices.size() == 3 and str(both[1].get("info", "")).is_empty(), "Recordings with three")
	check(both[0].title == I18n.t("Screenshots") and both[1].title == I18n.t("Recordings"), "Each says what it is for")
	library.free(); app.video = null; app.capture_frame.free(); app.free(); video.free()

func run() -> void:
	check_requests(); check_clips(); check_look(); check_frame(); check_setting()
	for failure in failures: push_error(failure)
	print("Capture view: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures else 0)
