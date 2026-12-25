"""Offline checks for the isolated headset benchmark's guards and timing."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import json

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gaussian"))
from device import Device, InactiveXR, PACKAGE, cases
from inspect_viewer import gpu_context, gpu_samples, measure, verify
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
    def test_inactive_retry_restarts_and_never_takes_focus(self):
        dev = FakeDevice()
        args = dict(pose="open", inspection="wide", seconds=30)
        with patch.object(dev, "profile", side_effect=[InactiveXR(), {"drawn": 7}]) as profile:
            self.assertEqual(measure(dev, 1, **args), dict(drawn=7, discarded_intervals=1))
            self.assertEqual(profile.call_args_list[0], profile.call_args_list[1])
        dev.active = False
        with patch.object(dev, "profile", side_effect=InactiveXR()) as profile:
            with self.assertRaisesRegex(InactiveXR, "foreground"):
                measure(dev, 1, **args)
            self.assertEqual(profile.call_count, 1)
        with patch.object(dev, "profile", side_effect=RuntimeError("shader")) as profile:
            with self.assertRaisesRegex(RuntimeError, "shader"):
                measure(dev, 1, **args)
            self.assertEqual(profile.call_count, 1)

    def test_stereo_comparison_requires_order_resolution_and_pixels(self):
        baseline = dict(order_sha="order", drawn=7, resident=8, scale=1., msaa=2, eye_size="1280", hz=72,
                        pixels=dict(left="a", right="b"), fraction=1, min_fraction=1)
        verify(baseline, baseline.copy())
        for key in baseline:
            with self.assertRaises(RuntimeError):
                verify(baseline, dict(baseline, **{key: None}))
        for bad in (dict(msaa=0), dict(hz=90), dict(pixels={"left": "a", "right": "a"})):
            row = dict(baseline, **bad)
            with self.assertRaises(RuntimeError):
                verify(row, row)

    def test_app_samples_never_borrow_warmup(self):
        runtime = dict(frames=[18, 19, 18], log=[f"FPS=18,App={n}ms" for n in (6, 47, 48, 49)])
        self.assertEqual(gpu_samples(runtime, 5), [47, 48, 49])
        runtime["log"][-1] = "FPS=18"
        with self.assertRaisesRegex(RuntimeError, "Incomplete App"):
            gpu_samples(runtime, 5)

    def test_timed_gpu_context_distinguishes_frequency_changes_and_missing_values(self):
        rows = [f"FPS=17,Fov=0,1920/{mhz}MHz,Mem=2736MHz,PLS=0,Temp=43.0C/0.0C" for mhz in (300, 640, 545)]
        runtime = dict(frames=[17, 17], log=rows)
        self.assertEqual(gpu_context(runtime), dict(mhz="545/640", pls="0", temp="43", fov="0"))
        rows[-1] = "FPS=17"
        self.assertEqual(gpu_context(runtime), dict(mhz="?", pls="?", temp="?", fov="?"))

    def test_cost_probes_cannot_be_viewer_results(self):
        base = dict(variant="original", order_sha="order", drawn=7, resident=8, scale=1., msaa=2,
                    eye_size="1280", hz=72, pixels=dict(left="a", right="b"), fraction=1, min_fraction=1)
        for mode in ("projection", "blend", "nostore"):
            probe = dict(base, variant=mode, cost_only=True)
            verify(base, probe)
            with self.assertRaisesRegex(RuntimeError, "baseline"):
                verify(probe, probe)
            with self.assertRaisesRegex(RuntimeError, "cost-only"):
                verify(base, dict(probe, cost_only=False))
            with self.assertRaisesRegex(RuntimeError, "cost-only"):
                verify(base, dict(probe, variant="pairs"))
            with self.assertRaisesRegex(RuntimeError, "pixels"):
                verify(base, dict(probe, pixels=dict(left="x", right="y")))

    def test_disjoint_tiles_require_new_schedule_but_same_source_and_renders(self):
        base = dict(variant="original", order_sha="input", drawn=7, resident=8, scale=1., msaa=2,
                    eye_size="1280", hz=72, pixels=dict(left="a", right="b"), fraction=1, min_fraction=1)
        for mode in ("grouped", "spread"):
            test = dict(base, variant=mode, batch_size=2048, scheduled_sha="actual", outside_pose=0)
            verify(base, test)
            for bad in (dict(batch_size=128), dict(outside_pose=1), dict(order_sha="other"), dict(scheduled_sha="input"),
                        dict(scheduled_sha=""), dict(pixels=dict(left="a", right="c"))):
                with self.assertRaises(RuntimeError):
                    verify(base, dict(test, **bad))

    def test_slider_only_allows_differences_if_the_visible_set_exceeds_the_limit(self):
        full = dict(variant="original", order_sha="full", resident=12, drawn=10, scale=1., msaa=2,
                    eye_size="1280", hz=72, fraction=1, min_fraction=1, case=dict(pose="close"),
                    pixels=dict(left="a", right="b"))
        diff = dict(covered=100)
        for mode, limit in (("half", 6), ("q75", 9), ("flow", 8)):
            reduced = dict(full, variant=mode, batch_size=2048, order_sha="prefix", candidates=10,
                           drawn=limit, point_limit=limit, reference=full, difference=dict(left=diff, right=diff))
            if mode == "flow":
                with self.assertRaisesRegex(RuntimeError, "calibration"):
                    verify(full, reduced)
                reduced["calibration"] = dict(start=3, limit=limit, frame_ms=27)
                for bad in (dict(start=0), dict(limit=limit-1), dict(frame_ms=0)):
                    with self.assertRaisesRegex(RuntimeError, "calibration"):
                        verify(full, dict(reduced, calibration={**reduced["calibration"], **bad}))
            verify(full, reduced)
            for invalid in (dict(drawn=limit - 1), dict(drawn=limit + 1), dict(point_limit=limit - 1),
                            dict(order_sha="full"), dict(case=dict(pose="open"))):
                with self.assertRaises(RuntimeError):
                    verify(full, dict(reduced, **invalid))
        under = dict(full, drawn=5)
        ready = dict(under, batch_size=2048, variant="half", point_limit=6, reference=under, candidates=5)
        verify(under, ready)
        with self.assertRaisesRegex(RuntimeError, "pixels"):
            verify(under, dict(ready, pixels=dict(left="changed", right="b")))

    def test_distance_never_relaxes_near_or_accepts_changed_reference(self):
        base = dict(variant="original", order_sha="full", drawn=10, resident=10, scale=1., msaa=2,
                    eye_size="1280", hz=72, pixels=dict(left="a", right="b"), fraction=1, min_fraction=1,
                    case=dict(pose="distant"))
        diff = dict(holes=0, rmse=.5, covered=100)
        far = dict(base, variant="distance", candidates=10, drawn=7, batch_size=2048, order_sha="far",
                   pixels=dict(left="c", right="d"), reference=base, difference=dict(left=diff, right=diff))
        verify(base, far)
        verify(base, dict(far, variant="balanced", drawn=8))
        with self.assertRaisesRegex(RuntimeError, "density"):
            verify(base, dict(far, variant="balanced"))
        for invalid in (dict(case=dict(pose="open")), dict(drawn=4), dict(reference={}), dict(candidates=9),
                        dict(difference=dict(left=diff)), dict(difference=dict(left=dict(diff, holes=1), right=diff)),
                        dict(difference=dict(left=diff, right=dict(diff, rmse=3)))):
            with self.assertRaises(RuntimeError):
                verify(base, dict(far, **invalid))
        with self.assertRaisesRegex(RuntimeError, "pixels"):
            verify(base, dict(far, drawn=10, order_sha="full"))

    def test_inspection_checks_both_eyes_and_all_points(self):
        dev = FakeDevice()
        dev.record.update(variant="stream", drawn=120000, candidates=120000, changes=0,
                          order_sha="test", pixels={"left": "left"})
        with self.assertRaisesRegex(RuntimeError, "stereo"):
            dev.profile(inspection="stream", capture=True)
        dev.record["pixels"]["right"] = "right"
        self.assertEqual(dev.profile(inspection="stream", capture=True)["drawn"], 120000)
        dev.record["video"] = True
        with self.assertRaisesRegex(RuntimeError, "Unexpected video"):
            dev.profile(inspection="stream", capture=True)
        dev.record["video"] = False
        run = dev.run
        with patch.object(dev, "run", side_effect=lambda *a, **kw:
                          "51.0 SHADER ERROR" if a[-1] == "godot" else run(*a, **kw)):
            with self.assertRaisesRegex(RuntimeError, "Shader or script"):
                dev.profile(inspection="stream", capture=True)
        dev.record["candidates"] += 1
        with self.assertRaisesRegex(RuntimeError, "incomplete"):
            dev.profile(inspection="stream")

    def test_private_copy_uses_disposable_name_and_cleans_up(self):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as folder:
            path = Path(folder) / "original.ply"
            path.write_bytes(b"ply")
            dev = FakeDevice()
            with patch.object(dev, "upload_file") as upload:
                with self.assertRaisesRegex(RuntimeError, "aborted"), dev.inspection_copy(path) as name:
                    self.assertNotEqual(name, path.name)
                    raise RuntimeError("aborted")
                upload.assert_called_once_with(path, name)
                self.assertEqual(dev.actions[-1], "files/" + name)
                self.assertEqual(path.read_bytes(), b"ply")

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
        self.assertNotIn("ignore_hands", dev.actions[1][1])
        self.assertTrue(dev.actions[-1].endswith("automation_disable"))

    def test_inspection_restores_gestures_on_abort(self):
        dev = FakeDevice()
        with self.assertRaisesRegex(RuntimeError, "aborted"), dev.session(True, True, ignore_hands=True):
            raise RuntimeError("aborted")
        self.assertTrue(dev.actions[1][1]["ignore_hands"])
        self.assertFalse(dev.actions[2][1]["ignore_hands"])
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
