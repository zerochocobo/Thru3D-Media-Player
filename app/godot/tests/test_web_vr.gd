extends SceneTree
## WebXR pages on the player's side: the controllers as the native code reads them, the layer that replaces the
## pages, who gets a button, the switch that waits for a restart and the question a page raises.
## With "-- render" in a window it also writes the popup and the question to build/web-vr/ in every language.
const WebVr := preload("res://scripts/web_vr.gd")
const LayerProviders := preload("res://scripts/layer_providers.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Prompts := preload("res://scripts/web_browser_prompt_panel.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const I18n := preload("res://scripts/i18n.gd")
var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()
func run() -> void:
	_hand(); _layer(); _buttons()
	await _panel()
	for failure in failures: push_error("FAIL: " + failure)
	print("WEB_VR ", checks, " checks, ", failures.size(), " failures")
	quit(1 if failures else 0)

func _hand() -> void:
	var tracker := XRControllerTracker.new()
	var values := PackedFloat32Array(); values.resize(WebVr.HAND_VALUES * 2)
	WebVr.write_hand(values, WebVr.HAND_VALUES, tracker)
	check(values.count(0.0) == values.size(), "A controller without a pose stays absent")
	var grip := Transform3D(Basis(Vector3.UP, 0.5), Vector3(0.1, 1.2, -0.3))
	var aim := Transform3D(Basis(Vector3.RIGHT, -0.4), Vector3(0.1, 1.25, -0.35))
	tracker.set_pose("grip", grip, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	tracker.set_pose("aim", aim, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	tracker.set_input("trigger", 0.7); tracker.set_input("grip", 0.2); tracker.set_input("primary", Vector2(0.5, 1.0))
	tracker.set_input("primary_click", true); tracker.set_input("ax_button", true); tracker.set_input("by_button", false)
	WebVr.write_hand(values, WebVr.HAND_VALUES, tracker)
	var hand := Array(values.slice(WebVr.HAND_VALUES))
	check(values.slice(0, WebVr.HAND_VALUES).count(0.0) == WebVr.HAND_VALUES, "The other hand is untouched")
	for part in [[0, grip], [7, aim]]:
		var at: int = part[0]
		check(Vector3(hand[at], hand[at + 1], hand[at + 2]).is_equal_approx(part[1].origin), "Position at %d" % at)
		check(Basis(Quaternion(hand[at + 3], hand[at + 4], hand[at + 5], hand[at + 6])).is_equal_approx(part[1].basis), "Orientation at %d" % at)
	var inputs := [0.7, 0.2, 0.5, 1.0, 1.0, 1.0, 0.0, 1.0]
	for index in inputs.size(): check(is_equal_approx(hand[14 + index], inputs[index]), "Input %d" % index)
	# The same order, as the native side names it.
	var source := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../../native/xr-layer/web_vr.cpp"))
	check(source.contains("kHand = %d;" % WebVr.HAND_VALUES) and source.contains("kTrigger = 14, kSqueeze, kStickX, kStickY, kStickClick, kLower, kUpper, kPresent"), "Native code reads the same layout")

func _layer() -> void:
	var provider := LayerProviders.Web.new()
	provider.entries = {1: [11, -7], 2: [22, -7]}
	check(provider._get_composition_layer_count() == 2 and provider._get_composition_layer(1) == 22, "Pages are submitted without a VR page")
	provider.immersive = func(): return 0
	check(provider._get_composition_layer_count() == 2, "Pages stay until the VR page has a picture")
	provider.immersive = func(): return 99
	check(provider._get_composition_layer_count() == 1 and provider._get_composition_layer(0) == 99, "Then only the VR page is submitted")
	check(provider._get_composition_layer_order(0) > 0 and provider._get_composition_layer_order(0) < WebVr.HINT_ORDER, "Over the eye buffers, under the hint")
	provider.immersive = Callable()
	check(provider._get_composition_layer_count() == 2, "And the pages come back")

func _buttons() -> void:
	var vr := WebVr.new()
	var camera := XRCamera3D.new(); root.add_child(camera); camera.cull_mask = 7
	vr._begin(camera)
	check(vr.shown and camera.cull_mask == 0 and camera.environment != null, "The player draws nothing meanwhile")
	vr.press("trigger_click", "right_hand")
	check(vr.shown, "A trigger is the page's")
	vr.press("menu_button", "left_hand")
	check(not vr.shown and camera.cull_mask == 7 and camera.environment == null, "The menu button gives the headset back as it was")
	check(vr.released("menu_button", "left_hand") and vr.released("trigger_click", "right_hand"), "Releases of those presses stay away from the player")
	check(not vr.released("trigger_click", "right_hand"), "The next press is the player's own")
	check(not vr.tick(camera, true, true, 72.0) and not WebVr.running, "Off, nothing runs")
	camera.free()

func _panel() -> void:
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://3d.example.com/", "active": true}]}, true)
	menu.web_video.address = "https://3d.example.com/"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	browser.next_poll = 0; browser.tick()
	var host: Node3D = browser.windows[1]; host.set_process(false)
	var changed := []
	menu.setting_changed.connect(func(key, value): changed.append([key, value]))
	host.settings_tab = host.GENERAL_TAB; host.depth_settings = true; host.refresh()
	var labels := func() -> Array: return host.find_children("*", "Label3D", true, false).map(func(item): return item.text)
	check(I18n.t("VR websites") not in labels.call(), "Other packages have no switch")
	WebVr.offered = true; host.refresh()
	check(I18n.t("VR websites") in labels.call() and I18n.t("Restart to apply") not in labels.call(), "Quest packages have it, off")
	host._depth_changed("web_webxr", true)
	check(changed == [["web_webxr", true]], "The switch reaches the player")
	browser.web_vr = true; host.refresh()
	check(browser.web_vr_pending() and labels.call().count(I18n.t("Restart to apply")) == 1, "On, it waits for a restart")
	host.depth_settings = false
	platform.browser.windows[0].prompt = {"id": 9, "kind": "web_vr", "title": "3d.example.com", "message": ""}
	browser.next_poll = 0; browser.tick(); browser.refresh_windows()
	check(browser.dialog_open(1) and (I18n.t("Open %s in VR?") % "3d.example.com") in labels.call(), "The question names the site")
	if "render" in OS.get_cmdline_user_args(): await _render(browser, host)
	browser.prompts.action(Prompts.DONE)
	var sent: Array = platform.browser_commands.filter(func(item): return item.action == "prompt")
	check(sent.size() == 1 and sent[0].response == "confirm" and int(sent[0].prompt) == 9, "Confirming lets the page in")
	WebVr.offered = false
	menu.free(); platform.free()

func _render(browser: RefCounted, host: Node3D) -> void:
	root.size = Vector2i(1500, 1100)
	var camera := Camera3D.new(); camera.position = Vector3(0, 0, 0); root.add_child(camera); camera.make_current(); camera.fov = 55
	host.global_transform = Transform3D(Basis.IDENTITY, Vector3(-0.13, 0, -1.5))
	var folder := ProjectSettings.globalize_path("res://").path_join("../../build/web-vr").simplify_path()
	DirAccess.make_dir_recursive_absolute(folder)
	for language in I18n.ids():
		I18n.use(language)
		for name in ["question", "settings"]:
			host.depth_settings = name == "settings"
			var held: Dictionary = browser.data.windows[0].prompt
			if name == "settings": browser.data.windows[0].prompt = {}
			host.refresh()
			for frame in 6: await process_frame
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(folder.path_join("%s-%s.png" % [name, language]))
			browser.data.windows[0].prompt = held
		host.depth_settings = false
	I18n.use("en"); host.refresh()
	camera.free()
