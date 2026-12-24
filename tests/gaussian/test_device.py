"""Offline checks for the isolated headset benchmark's guards and timing."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import json

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gaussian"))
from device import Device, PACKAGE, cases
from report import assess
from mixed import Library, SCAN


class FakeDevice(Device):
    def __init__(self):
        super().__init__("offline")
        self.actions = []
        self.focused = True
        self.active = True
        self.record = {"tracked": True, "gpu": [9, 11, 12], "points": [120000, 120000, 120000]}

    def command(self, operation, **params):
        self.actions.append((operation, params))

    def shell(self, *args):
        if args[0] == "dumpsys":
            return "topResumedActivity=" + (PACKAGE if self.active else "other") + "/activity"
        if args[0] == "date":
            return "50"
        if args[0] == "pidof":
            return "42"
        self.actions.append(args[-1])

    def status(self):
        return {"head_tracked": self.focused, "xr_state": "session_focussed"}

    def run(self, *args, **kwargs):
        if args[0] == "logcat":
            assert "--pid=42" in args
            return "45.5 FPS=4\n51.0 FPS=26,Stale=20\n52.0 FPS=72,Stale=0\n53.0 FPS=70,Stale=2\n54.0 FPS=72,Stale=1"
        return json.dumps(self.record)


class Bench(unittest.TestCase):
    def test_video_requires_progress_in_both_views(self):
        for view in ("placed", "active_scene"):
            dev = FakeDevice()
            dev.record.update(video=True, active_scene=True)
            for video, start, end, ok in ((True, 2000, 7200, True), (True, 100, 140, False),
                                         (False, 1000, 9000, False), (True, -1, 9000, False)):
                dev.record["video"] = video
                positions = [{"video": {"display_position_ms": value}} for value in (start, end)]
                with patch.object(dev, "status", side_effect=positions):
                    params = {view: True, "seconds": 4}
                    if ok:
                        result = dev.profile(require_video=True, **params)
                        self.assertEqual(result["playback_ms"], [start, end])
                        self.assertEqual(result["case"], params)
                    else:
                        with self.assertRaisesRegex(RuntimeError, "Playback|playback"):
                            dev.profile(require_video=True, **params)

    def test_no_wake_other_app(self):
        dev = FakeDevice()
        dev.active = False
        with self.assertRaisesRegex(RuntimeError, "isolated"), dev.session(True):
            self.fail()
        self.assertEqual(dev.actions, [])

    def test_sleep_only_if_diagnostic_app_was_last(self):
        dev = FakeDevice()
        paused = "mLastPausedActivity: " + PACKAGE + "/app"
        top = "topResumedActivity=" + PACKAGE + "/app"
        with patch.object(dev, "shell", side_effect=[paused, "mWakefulness=Asleep", "ok", top, "ok"]) as shell:
            with dev.session(True):
                pass
            self.assertTrue(shell.call_args.args[-1].endswith("automation_disable"))
        for screen in ("mWakefulness=Dozing", "mWakefulness=Awake"):
            with patch.object(dev, "shell", side_effect=[paused, screen]):
                with self.assertRaisesRegex(RuntimeError, "isolated"), dev.session(True):
                    self.fail()
        for other in ("topResumedActivity=other/app", "mLastPausedActivity: other/app"):
            with patch.object(dev, "shell", side_effect=[other + "\n" + paused]):
                with self.assertRaisesRegex(RuntimeError, "isolated"), dev.session(True):
                    self.fail()

    @patch("device.time.sleep")
    def test_no_empty_frame(self, _):
        dev = FakeDevice()
        dev.focused = False
        with self.assertRaisesRegex(RuntimeError, "tracked"), dev.session(True):
            self.fail()
        self.assertTrue(dev.actions[-1].endswith("automation_disable"))

    def test_cleanup(self):
        dev = FakeDevice()
        with self.assertRaisesRegex(RuntimeError, "aborted"), dev.session(True, True):
            raise RuntimeError("aborted")
        self.assertEqual(dev.actions[1][1]["render_fraction"], 1)
        self.assertEqual(dev.actions[2][1]["render_fraction"], -1)
        self.assertTrue(dev.actions[-1].endswith("automation_disable"))

    def test_filter(self):
        dev = FakeDevice()
        self.assertEqual(dev.profile(seconds=4)["runtime"]["frames"], [72, 70, 72])
        self.assertEqual(dev.profile(seconds=4)["runtime"]["stale"], 3)
        dev.record["gpu"] = [.002, .003, .004]
        with self.assertRaisesRegex(RuntimeError, "Inactive"):
            dev.profile()
        dev.record["points"] = [0, 0, 0]
        self.assertEqual(dev.profile(seconds=4)["runtime"]["median"], 72)
        dev.record["tracked"] = False
        with self.assertRaisesRegex(RuntimeError, "Inactive"):
            dev.profile()

    def test_hidden_library_is_independent_of_scenery_menu(self):
        dev = FakeDevice()
        for menu in (None, True):
            dev.record["menu"] = menu
            with self.assertRaisesRegex(RuntimeError, "main menu"):
                dev.profile(require_hidden=True)
        self.assertTrue(dev.profile()["menu"])
        dev.record.update(menu=False, scenery_menu=True)
        self.assertTrue(dev.profile(require_hidden=True)["scenery_menu"])

    def test_independent_headroom_checks(self):
        row = dict(tracked=True, fps=71.8, hz=72, gpu=[11, 13, 14], frames=718, late=2,
                   runtime={"median": 72, "frames": [72] * 9, "stale": 0},
                   fraction=1, min_fraction=1, points=[120000, 120000, 120000])
        self.assertEqual(assess(row), "ok")
        self.assertEqual(assess(dict(row, video=True)), "playback?")
        self.assertEqual(assess(dict(row, video=True, playback_ms=[500, 10500])), "ok")
        self.assertEqual(assess(dict(row, gpu=[])), "unverified")
        for points in ([], [0, 0, 0], [float("nan"), 0, 0]):
            self.assertEqual(assess(dict(row, points=points)), "unverified")
        sample = dict(median=72, frames=[72] * 8 + [69], stale=7)
        self.assertEqual(assess(dict(row, runtime=sample)), "stale")
        self.assertEqual(assess(dict(row, runtime=dict(sample, stale=6))), "ok")
        for missing in ({"stale": None}, {"stale": -1}, {"frames": [72]}, {"frames": []}):
            self.assertEqual(assess(dict(row, runtime=dict(sample, **missing))), "unverified")
        for key in ("fraction", "min_fraction"):
            for value in (None, float("nan"), 0):
                self.assertEqual(assess(dict(row, **{key: value})), "unverified")
        self.assertEqual(assess(dict(row, tracked=False)), "unverified")
        self.assertEqual(assess(dict(row, fraction=.8)), "scaled")
        self.assertEqual(assess(dict(row, min_fraction=.95)), "scaled")
        self.assertEqual(assess(dict(row, gpu=[12.8, 13.6, 14])), "gpu")
        self.assertEqual(assess(dict(row, late=20)), "late")
        self.assertEqual(assess(dict(row, hz=90)), "fps,gpu")
        self.assertEqual(assess(dict(refused="full")), "refused")

    def test_placements_use_production_limits(self):
        matrix = dict(cases("placements", 6))
        self.assertEqual(matrix["four-unique"], dict(matrix["four"], distinct=True))
        self.assertEqual(matrix["six-low"]["file"], "large.ply")
        self.assertTrue(matrix["six-low"]["low"])
        self.assertTrue(matrix["eight-sparse"]["distinct"])
        for params in matrix.values():
            self.assertTrue({"prop_cap", "kernel", "budget", "radius"}.isdisjoint(params))
            self.assertLessEqual(params["copies"], 6 if params.get("low") else 8)

    def test_mixed_requires_empty_libraries(self):
        dev = FakeDevice()
        for scene, props in ((True, False), (False, True)):
            places = dict(active="", rows=["existing"] if scene else [], pending=False, busy=False)
            decor = dict(background="dark", scene="", decor={"rows": ["existing"] if props else []},
                         props=[], saved=[])
            with patch.object(dev, "scene", side_effect=[places, decor]) as request:
                with self.assertRaisesRegex(RuntimeError, "empty libraries"):
                    Library(dev).prepare()
                self.assertEqual([call.kwargs["step"] for call in request.call_args_list], ["state", "state"])

    def test_mixed_rechecks_item_identity_before_cleanup(self):
        dev = FakeDevice()
        library = Library(dev)
        library.scene_id = "test"
        library.items = {"sample.ply": "expected"}
        decor = dict(place="scene:test", available=True, load={"scene": 79944},
                     rows=[{"name": "sample.ply", "id": "unrelated"}])
        with patch.object(dev, "scene", return_value=dict(scene="test", decor=decor)) as request:
            with self.assertRaisesRegex(RuntimeError, "library changed"):
                library.clear()
            request.assert_called_once_with("prop", step="menu", on=False)

    def test_scan_uses_its_own_library_and_ground(self):
        dev = FakeDevice()
        library = Library(dev, gaussian=True)
        self.assertEqual((library.room, library.copies), (SCAN, 4))
        empty = dict(active="", rows=[], pending=False, busy=False)
        dark = dict(background="dark", scene="", decor={"rows": []}, props=[], saved=[])
        state = dict(active="test", rows=[dict(id="test", name=SCAN, thumb=True)], gaussian=True,
                     floor_ready=True, can_walk=False, pending=False)
        for digest, ground in (("other", True), ("test", False)):
            state["can_walk"] = ground
            with patch.object(dev, "scene", side_effect=[empty, dark, state]) as request, \
                    patch.object(library, "source", side_effect=lambda name: dict(name=name)), \
                    patch("mixed.source_id", return_value=digest):
                with self.assertRaisesRegex(RuntimeError, "Unexpected scan"):
                    library.prepare()
                self.assertEqual([call.kwargs["step"] for call in request.call_args_list], ["state", "state", "add"])
                self.assertEqual(request.call_args.kwargs["name"], SCAN)

    def test_scan_and_decorations_can_use_the_same_file(self):
        dev = FakeDevice()
        library = Library(dev, gaussian=True)
        library.scene_id = "same"
        library.items[SCAN] = "same"
        rows = [dict(name=SCAN, id="same")]
        decor = dict(place="scene:same", available=True, load={"scene": 0}, rows=rows)
        record = dict(scene="same", props=[dict(id="same", kind="gaussian", cached=bool(i)) for i in range(2)],
                      saved=[dict(item="same")] * 2, decor=decor)
        library.check(record, 2, 1)
        decor["load"]["scene"] = 79944
        with self.assertRaisesRegex(RuntimeError, "Unexpected scene"):
            library.check(record, 2, 1)

    def test_existing_scene_is_read_only(self):
        self.assertEqual(dict(cases("placed", 15)), {"placed": {"placed": True, "seconds": 15, "warmup": 3}})

    def test_active_scene_cannot_pass_with_an_overlay(self):
        config = dict(cases("active", 15))
        self.assertEqual(config, {"active": {"active_scene": True, "seconds": 15, "warmup": 3}})
        dev = FakeDevice()
        with self.assertRaisesRegex(RuntimeError, "current Gaussian scene"):
            dev.profile(**config["active"])
        dev.record["active_scene"] = True
        self.assertTrue(dev.profile(**config["active"])["active_scene"])

    def test_missing_repeat_counter(self):
        dev = FakeDevice()
        run = dev.run
        with patch.object(dev, "run", side_effect=lambda *a, **k: run(*a, **k).replace("Stale=2", "")):
            self.assertIsNone(dev.profile(seconds=4)["runtime"]["stale"])

    def test_controlled_comparison(self):
        matrix = dict(cases("compare", 12))
        for name in ("grid", "varied", "dense", "room"):
            reference = matrix["compat-" + name].copy()
            cap = reference.pop("baseline")
            self.assertEqual(reference, matrix["native-auto-" + name])
            if name == "room":
                self.assertEqual(matrix["compat-room-near"], matrix["native-auto-room-near"])
                self.assertNotIn("file", matrix["compat-room-near"])
            else:
                self.assertEqual(matrix["native-fixed-" + name], dict(reference, budget=cap))

    def test_approach_keeps_scene_for_recovery(self):
        matrix = dict(cases("approach", 20))
        for key in ("varied", "double", "room", "dense"):
            self.assertIn("file", matrix["front-" + key])
            self.assertNotIn("file", matrix["approach-" + key])
            self.assertGreater(matrix["approach-" + key]["dolly"], 0)
            self.assertEqual(matrix["back-" + key], dict(seconds=20, warmup=4))

    def test_isolation(self):
        for name in ("room", "dense", "double", "varied", "props", "placements", "compare", "approach", "all"):
            runs = list(cases(name, 7))
            self.assertIn("file", runs[0][1])
            self.assertEqual(len({label for label, _ in runs}), len(runs))
            for _, params in runs:
                self.assertEqual(params["seconds"], 7)


if __name__ == "__main__":
    unittest.main()
