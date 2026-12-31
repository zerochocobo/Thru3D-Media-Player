@tool
extends EditorPlugin

var android_export: QuestPlayerExport

func _enter_tree() -> void:
	android_export = QuestPlayerExport.new()
	add_export_plugin(android_export)

func _exit_tree() -> void:
	remove_export_plugin(android_export)
	android_export = null

class QuestPlayerExport extends EditorExportPlugin:
	const History := preload("res://scripts/version_history.gd")

	func _get_name() -> String:
		return "QuestPlayer"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
		if path == "res://addons/quest_player/bin/yvr_input.tres" and not get_option("xr_features/enable_khronos_plugin"):
			skip()
			return
		if path != History.DATA: return
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
		var version := str(ProjectSettings.get_setting("application/config/version"))
		data.entries = data.entries.filter(func(row): return History.compare(row.version, version) <= 0)
		data.entries = History.channel_entries(data.entries, str(ProjectSettings.get_setting("application/config/distribution_channel", "standard")))
		add_file(path, JSON.stringify(data).to_utf8_buffer(), false)
		skip()

	# Build-Player declares the layer-extension GDExtension for Android exports only (its library is in
	# the plugin AAR). Godot lists it in the exported extension list; the declaration itself must ship too.
	func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
		const DECLARATION := "res://addons/quest_player/layer_extensions.gdextension"
		if FileAccess.file_exists(DECLARATION):
			add_file(DECLARATION, FileAccess.get_file_as_bytes(DECLARATION), false)
		if get_option("xr_features/enable_pico_plugin"):
			add_file("res://pico_splash.png", _pico_splash(), false)

	# PICO OS 5.5 and later show this picture from launch until the first frame, when the manifest carries
	# pvr.app.splash (PICO's own SDKs write both). PNG up to 1024 x 1024, and it does not blend:
	# the system shows it in a black room, so any other background would show the edges of the picture.
	# https://developer.picoxr.com/document/unity/splash-screen/
	func _pico_splash() -> PackedByteArray:
		var logo := Image.load_from_file(ProjectSettings.globalize_path(str(ProjectSettings.get_setting("application/boot_splash/image"))))
		logo.convert(Image.FORMAT_RGBA8)
		logo.resize(1024, roundi(1024.0 * logo.get_height() / logo.get_width()), Image.INTERPOLATE_LANCZOS)
		var splash := Image.create_empty(logo.get_width(), logo.get_height(), false, Image.FORMAT_RGBA8)
		splash.fill(Color.BLACK)
		splash.blend_rect(logo, Rect2i(Vector2i.ZERO, logo.get_size()), Vector2i.ZERO)
		splash.convert(Image.FORMAT_RGB8)
		return splash.save_png_to_buffer()

	func _get_android_libraries(_platform: EditorExportPlatform, debug: bool) -> PackedStringArray:
		var libraries := PackedStringArray(["res://addons/quest_player/bin/player-plugin-%s.aar" % ("debug" if debug else "release"), "res://addons/quest_player/bin/web-browser-%s.aar" % ("debug" if debug else "release"), "res://addons/quest_player/bin/cloudcore.aar"])
		if get_option("xr_features/enable_khronos_plugin"):
			libraries.append("res://addons/quest_player/bin/yvr-openxr.aar")
		return libraries

	# iQIYI QIYU's package manager calls a package a VR application (and schedules it as one) only
	# when it carries this flag; the standard OpenXR package is the one QIYU headsets install.
	# Quest and PICO packages stay free of it (Build-Player rejects them otherwise).
	# PICO's own OpenXR build step (PXR_BuildProcessor.cs) declares an application for controllers and
	# hands as "handtracking" plus "controller" and the hand tracking permission, and one for hands
	# alone by leaving "controller" out. Godot's vendors plugin writes only "handtracking".
	# PICO Store matches eye tracking against boolean true, unlike the integer 1 for controllers.
	# https://developer-cn.picoxr.com/document/distribute/app-feature-mapping/
	# Keep launch calibration off. Gaze and pinch requests permission only when enabled.

	# The window is a plain Android screen. Its own process survives the engine, whose
	# activity ends the process it runs in.
	func _window_manifest(details: String) -> String:
		return """
        <meta-data android:name="org.godotengine.plugin.v2.QuestHybrid" android:value="org.vrpassthroughplayer.plugin.QuestHybrid" />
        <provider android:name="org.vrpassthroughplayer.plugin.WindowSources"
            android:authorities="{package}.window" android:exported="false" />
        <activity android:name="org.vrpassthroughplayer.plugin.QuestPanelActivity"
            android:exported="false" android:process=":panel" android:taskAffinity="{package}.panel"
            android:resizeableActivity="true" android:screenOrientation="landscape" android:autoRemoveFromRecents="true"
            android:configChanges="orientation|keyboardHidden|screenSize|smallestScreenSize|screenLayout|density|uiMode"
            android:theme="@android:style/Theme.Black.NoTitleBar.Fullscreen">
{details}        </activity>
""".format({"package": get_option("package/unique_name"), "details": details})

	func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		# The system window of every Quest and PICO package, see quest_hybrid.gd. Standard OpenXR packages have none.
		if get_option("xr_features/enable_meta_plugin"):
			return _window_manifest("""            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="com.oculus.intent.category.2D" />
            </intent-filter>
            <layout android:defaultWidth="1080dp" android:defaultHeight="720dp" android:minWidth="560dp" android:minHeight="380dp" />
""")
		if get_option("xr_features/enable_pico_plugin"):
			# Without "2d" the window would take the place of the scene, and the system would end the player.
			# PICO OS 6 (Space Pro) shows 3D only in a window that names its container; OS 5 passes over both lines and the provider.
			var window := _window_manifest("""            <meta-data android:name="pvr.app.type" android:value="2d" />
            <meta-data android:name="pico.spatial.windowcontainer.id" android:value="Thru3DWindow" />
            <meta-data android:name="pico.spatial.windowcontainer.defaultsize" android:value="1280x720" />
""") + """        <provider android:name="org.vrpassthroughplayer.window.SpaceWindow"
            android:authorities="%s.space" android:exported="false" android:process=":panel" />
""" % get_option("package/unique_name")
			return window + "        <meta-data android:name=\"controller\" android:value=\"1\" />\n" \
				+ "        <meta-data android:name=\"pvr.app.splash\" android:value=\"1\" />\n" \
				+ "        <meta-data android:name=\"picovr.software.eye_tracking\" android:value=\"true\" />\n" \
				+ "        <meta-data android:name=\"eyetracking_calibration\" android:value=\"false\" />\n"
		if not get_option("xr_features/enable_khronos_plugin"): return ""
		return "        <meta-data android:name=\"qiyu-sdk-flag\" android:value=\"true\" />\n"

	# HTC's launcher treats an application as VR only with this launch category (Godot's vendors
	# plugin adds it for HTC). Godot places these contents directly in the activity and its launcher
	# alias, so the category needs its own filter, like the vendors plugin's IMMERSIVE_HMD. OpenXR only.
	func _get_android_manifest_activity_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		if not get_option("xr_features/enable_khronos_plugin"): return ""
		return "            <intent-filter>\n" \
			+ "                <action android:name=\"android.intent.action.MAIN\" />\n" \
			+ "                <category android:name=\"com.htc.intent.category.VRAPP\" />\n" \
			+ "            </intent-filter>\n"

	func _get_android_manifest_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		# ToolboxCamera asks on demand. Quest needs only passthrough, not the avatar camera.
		if get_option("xr_features/enable_meta_plugin"):
			# metavrx.util 1.0.0 omits uses-sdk, so Android's merger infers a legacy
			# phone permission. Neither the window nor playback uses telephony.
			# Package visibility for the Featured Netflix shortcut. No package enumeration.
			return "    <uses-permission android:name=\"android.permission.READ_PHONE_STATE\" tools:node=\"remove\" />\n" \
				+ "    <uses-permission android:name=\"horizonos.permission.HEADSET_CAMERA\" />\n" \
				+ "    <queries><package android:name=\"com.oculus.vrshell\" /><package android:name=\"com.oculus.browser\" /></queries>\n"
		# Both QIYU passthrough (OpenXR) and PICO's XR_PICO_camera_image use CAMERA.
		var camera := "    <uses-permission android:name=\"android.permission.CAMERA\" />\n" \
			+ "    <uses-feature android:name=\"android.hardware.camera\" android:required=\"false\" />\n" \
			+ "    <uses-feature android:name=\"android.hardware.camera.autofocus\" android:required=\"false\" />\n"
		# HTC VIVE Wave starts its hand tracking service only for applications declaring this feature
		# (HTC's Unity plugin and Godot's vendors plugin both write it); optional, so other headsets
		# still install the OpenXR package. Without it XR_EXT_hand_tracking stayed idle (issue 23).
		if get_option("xr_features/enable_khronos_plugin"):
			return camera + "    <uses-feature android:name=\"wave.feature.handtracking\" android:required=\"false\" />\n"
		if not get_option("xr_features/enable_pico_plugin"): return ""
		return camera + "    <uses-permission android:name=\"com.picovr.permission.HAND_TRACKING\" />\n" \
			+ "    <uses-permission android:name=\"com.picovr.permission.EYE_TRACKING\" />\n"

	func _get_android_dependencies_maven_repos(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		if get_option("xr_features/enable_pico_plugin"):
			return PackedStringArray(["https://maven.mozilla.org/maven2/", "https://artifact.bytedance.com/repository/Volcengine", OS.get_environment("THRU3D_PICO_WINDOW_MAVEN")])
		if OS.has_environment("THRU3D_PROBE_MAVEN"):
			return PackedStringArray([OS.get_environment("THRU3D_PROBE_MAVEN"), "https://maven.mozilla.org/maven2/"])
		return PackedStringArray(["https://maven.mozilla.org/maven2/"])

	func _get_android_dependencies(_platform: EditorExportPlatform, _debug: bool) -> PackedStringArray:
		# The AAR embeds jcifs without the unused HTTP NTLM adapters. Resolve only
		# its unchanged runtime dependencies here, never the original full jcifs jar.
		var gecko := "org.mozilla.geckoview:geckoview-arm64-v8a:159.0.20261022150525"
		if OS.has_environment("THRU3D_PROBE_MAVEN"):
			gecko = OS.get_environment("THRU3D_PROBE_COORDINATE")
		var libraries := PackedStringArray(["androidx.media3:media3-exoplayer:1.11.1", "com.squareup.okhttp3:okhttp:4.12.0", "org.slf4j:slf4j-api:1.7.36", "org.bouncycastle:bcprov-jdk18on:1.85", "io.github.junkfood02.youtubedl-android:library:0.18.1", gecko])
		if get_option("xr_features/enable_meta_plugin"):
			libraries.append("com.meta.metavrx.util:util:1.0.0")
		if get_option("xr_features/enable_pico_plugin"):
			libraries.append("com.pico.spatial.ml:readback:6.3.4")
			libraries.append("org.vrpassthroughplayer:pico-window:1") # android/pico-window
		return libraries
