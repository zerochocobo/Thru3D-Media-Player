import datetime
import unittest
import zipfile
import io

from isolation import ROOT, apk, baseline, check_reference, differences, git
import stage
import package
import portable
import json
import re


class BoundaryTests(unittest.TestCase):
    def test_android(self):
        data = baseline("HEAD")
        self.assertEqual(len(data["android"]["distributions"]), 5)
        self.assertEqual(len(data["android"]["codes"]), 3)
        self.assertNotIn("app/pcvr/README.md", data["inputs"])

    def test_reviewed_windows_png_calls(self):
        for name in ("app/pcvr/godot/scene_cache.gd","app/pcvr/tests/test_player.gd","app/pcvr/tests/test_volume.gd"):
            source = (ROOT/name).read_text(encoding="utf8")
            self.assertFalse(stage.violations(name, source))
            self.assertTrue(stage.violations(name, source+"\n"+stage.EXCEPTIONS[name][0]))
            self.assertTrue(stage.violations(name, source+"\ntexture.save_png_to_buffer()"))

    def test_detect_added_removed_changed(self):
        self.assertEqual(differences(dict(a=1, b=2), dict(a=2, c=3)), ["a", "b", "c"])

    def test_reject_windows_only_dependencies(self):
        for value in ["preload('res://pcvr/main.gd')", r"app\pcvr\foo", "& ./tools/Build-PCVR.ps1"]:
            with self.assertRaises(ValueError):
                check_reference("main.gd", value)
        check_reference("main.gd", 'preload("res://scripts/toolbox/pc_desktop.gd")')

    def test_reject_packaged_pc_resources(self):
        for path in ["assets/pcvr/entry.gdc", "assets/pcvr_tests/test.gdc", "lib/x86_64/avcodec.dll"]:
            blob = io.BytesIO()
            with zipfile.ZipFile(blob, "w") as z:
                for name in ["AndroidManifest.xml", "classes.dex", "assets/project.binary", path]:
                    z.writestr(name, b"synthetic")
            with self.assertRaisesRegex(ValueError, "Windows payload"):
                apk(blob)

    def test_boot(self):
        source = git("show", "HEAD:app/godot/project.godot").decode("utf-8-sig")
        pc = stage.settings(source, "pcvr/main.tscn", "gl_compatibility")
        self.assertIn('run/main_scene="res://pcvr/main.tscn"', pc)
        self.assertIn("openxr/enabled=true\nopenxr/startup_alert=false", pc)
        self.assertIn('config/custom_user_dir_name="user_data"', pc)
        release = stage.settings(source, "pcvr/main.tscn", "gl_compatibility", build="Release")
        self.assertIn('config/custom_user_dir_name="user_data"', release)
        self.assertIn("file_logging/enable_file_logging.pc=true", release)
        for cfg in (release, pc):
            self.assertIn("window/size/viewport_width=320\nwindow/size/viewport_height=180", cfg)
        self.assertIn("window/size/viewport_width=1280", stage.settings(source,"pcvr/main.tscn","gl_compatibility","Test"))
        self.assertIn("Thru3D-PCVR-Test", stage.settings(source,"pcvr/main.tscn","gl_compatibility","Test"))
        with self.assertRaises(ValueError):
            stage.settings(source, "pcvr/main.tscn", "gl_compatibility", "Test", "Release")
        self.assertNotIn("extensions/meta/", pc)
        with self.assertRaises(ValueError):
            stage.settings(source.replace("openxr/enabled=true", "openxr/enabled=false"), "x", "mobile")

    def test_notes_are_pc_only(self):
        for testing in (True, False):
            self.assertIsNone(stage.destination("app/godot/data/release_notes.json", testing))
            self.assertEqual(stage.destination("app/pcvr/release_notes.json", testing), "data/release_notes.json")
        source = git("show", "HEAD:app/godot/project.godot").decode("utf-8-sig")
        version = re.search(r'(?m)^config/version="([^"]+)"', source)[1]
        stage.check_notes(ROOT / "app/pcvr/release_notes.json", version)

    def test_profiles(self):
        source = git("show", "HEAD:app/godot/openxr_action_map.tres").decode("utf-8-sig")
        pc = stage.actions(source)
        definitions = set(re.findall(r' id="([^"]+)"', pc))
        self.assertEqual(set(re.findall(r'SubResource\("([^"]+)"\)', pc)), definitions)
        self.assertEqual(pc.count("interaction_profile_path = "), 5)
        for profile in stage.controllers.PROFILES:
            self.assertIn(f'/interaction_profiles/{profile}"', pc)
        for path in ("input/trackpad", "input/trigger/click", "input/squeeze/force", "output/haptic"):
            for hand in ("left", "right"):
                self.assertIn(f'"/user/hand/{hand}/{path}"', pc)
        for hand in ("left", "right"):
            for path in ("aim/pose", "grip/pose", "trigger/value", "select/click", "thumbstick"):
                self.assertIn(f'"/user/hand/{hand}/input/{path}"', pc)
        for item in ("trigger_click", "grip_click", "primary", "ax_button", "by_button", "menu_button", "haptic"):
            self.assertIn(f'resource_name = "{item}"', pc)

    def test_package_rules(self):
        names = {"project.binary", ".godot/extension_list.cfg", "pcvr/decoder/player.gdextension",
                 "pcvr_tests/xr_probe.tscn.remap", "pcvr_tests/xr_probe.gdc"}
        package.check(names, "Probe")
        for forbidden in ("addons/quest_player/plugin.cfg", "arm64.so", "keys.jks", "tests/test.gdc",
                          "pcvr_tests/test_network.gdc", "pcvr_tests/benchmark_seek.gdc"):
            with self.assertRaises(ValueError):
                package.check(names | {forbidden}, "Probe")
        self.assertIsNone(stage.destination("app/pcvr/tests/test_player.gd", False))
        self.assertIsNone(stage.destination("app/godot/addons/quest_player/plugin.cfg", False))

    def test_portable_boundary(self):
        records = json.loads((ROOT / "third_party/desktop-video/manifest.json").read_text())
        names = {item["name"] for item in records["files"]}
        names.update(portable.companions.EXPECTED)
        names.update((portable.companions.stereo.DLL, portable.gaussian.DLL))
        names.update("web-video/" + name for name in portable.companions.web_video.names())
        names.update({"Thru3D-Engine.exe", "Thru3D-Engine.pck", "README.txt", "LICENSE",
                      "LICENSE-ffmpeg.txt", "LICENSE-godot-cpp.txt", "LICENSE-EIRTeam-gdextension.txt"})
        names = {name if name in ("Thru3D-PCVR.exe", "README.txt") else "runtime/" + name for name in names}
        build = dict(mode="Player", build="Release", head="abc", input_hash="def", source="Revision",
                     files=[dict(name=name) for name in names])
        inputs = dict(build, revision="abc")
        portable.validate(build, inputs, names)
        self.assertEqual({p for p in names if "/" not in p}, {"Thru3D-PCVR.exe", "README.txt"})
        for required in ("runtime/Thru3D-Engine.exe", "runtime/FFmpegPlayer.dll", "runtime/Thru3D-Cloud.exe", "runtime/web-video/run.py"):
            self.assertIn(required, names)
            with self.assertRaises(ValueError):
                portable.validate(build, inputs, names - {required})
        for extra in ("android.jks", "history.json", "debug.log", "other.dll", "runtime/private.db",
                      "Thru3D-Engine.exe", "runtime/Thru3D-PCVR.exe", "runtime/web-video/cookies.txt", "web-video/run.py", "runtime/" + portable.rooms.DLL):
            with self.assertRaises(ValueError):
                portable.validate(build, inputs, names | {extra})
        with self.assertRaises(ValueError):
            portable.validate(build, dict(inputs, revision="other"), names)

    def test_archive_is_named_like_the_headset_releases(self):
        project = '[application]\nconfig/version="0.20.10"\n'
        day = datetime.date(2026, 12, 25)
        self.assertEqual("Thru3D-PCVR-0.20.10-release-20261225", portable.archive_name({"build": "Release"}, project, day))
        self.assertEqual("Thru3D-PCVR-0.20.10-debug-20261225", portable.archive_name({"build": "Debug"}, project, day))
        with self.assertRaises(ValueError):
            portable.archive_name({"build": "Release"}, "", day)

    def test_extra_test_imports(self):
        player = {"mode": "Player", "files": {"a.png": "1", "a.png.import": "2"}}
        test = {**player["files"], "media/new.png": "3", "media/new.png.import": "4"}
        stage.check_import_inputs(player, test, "Test")
        with self.assertRaises(ValueError):
            stage.check_import_inputs(player, test, "Player")
        for name in player["files"]:
            with self.assertRaises(ValueError):
                stage.check_import_inputs(player, {**test, name: "changed"}, "Test")
        with self.assertRaises(ValueError):
            stage.check_import_inputs(player, {**test, "other.png.import": "5"}, "Test")
        with self.assertRaises(ValueError):
            stage.check_import_inputs({"mode": "Test", "files": test}, player["files"], "Test")

    def test_library_copy_preflight(self):
        name = "scripts/library_copy.gd"
        source = (ROOT / "app/godot" / name).read_text(encoding="utf-8-sig")
        old = 'begins_with("file:///")'
        expected = 'begins_with("file://") and row.get("can_delete", false)'
        self.assertEqual(stage.portable_script(name, source), source.replace(old, expected))
        for changed in (source.replace(old, "true"), source + old):
            with self.assertRaisesRegex(ValueError, "local file check"):
                stage.portable_script(name, changed)

    def test_console_streaming_is_cut(self):
        # The headset's PS5 streaming grows inside the files both players share. Found here in a second,
        # not eight minutes into a package.
        import remote, remote_kotlin
        text = git("show", "HEAD:native/pc-stream/pc_stream.cpp").decode("utf-8")
        remote.without_console(text[text.index("API jint JNICALL PC(start)"):])
        with self.assertRaises(ValueError):
            remote.without_console(text[text.index("API jint JNICALL PC(start)"):] + "int psLeft;\n")
        text = git("show", "HEAD:android/player-plugin/src/main/java/org/vrpassthroughplayer/plugin/PcConnection.kt").decode("utf-8")
        self.assertIn("vrPad.choose(x == 1)", remote_kotlin.without_console(text))

    def test_exported_shared_menus(self):
        for name in ("main.gd", "library_menu.gd", "modern_ui/library.gd"):
            path = "app/godot/scripts/" + name
            source = git("show", "HEAD:" + path).decode("utf-8-sig")
            check_reference(path, source)


if __name__ == "__main__":
    unittest.main()
