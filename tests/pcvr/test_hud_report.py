import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/pcvr"))
from hud_report import analyze, RUNTIME

HEADER = RUNTIME+"  SteamVR/OpenXR   2.19.7"


def hud(n, **params):
    values = dict(state="session_focussed", tracked=True, draws=21, menu=False, frames=n*180,
                  video_fps=59.9, fps=90, size="(7680.0, 3840.0)", projection=1, stereo=True,
                  direct=True, hardware=True, adapter="not-for-export", title="private-video")
    values.update(params)
    return "[VP_EVENT] "+json.dumps(dict(event="pcvr_hud", monotonic_us=n*3000000, details=values))


class HudReport(unittest.TestCase):
    def test_standby_and_other_runtimes(self):
        self.assertFalse(analyze([HEADER, hud(1, state="session_synchronized"), hud(2),
                                  RUNTIME+" Other", hud(3), hud(4)])["intervals"])

    def test_menu_and_video_are_separate(self):
        data = analyze([HEADER, hud(1), hud(2, fps=58), hud(3, menu=True), hud(4, menu=True)])
        closed = data["intervals"]["menu_closed"]
        self.assertEqual((closed["xr_median"], closed["video_median"], closed["xr_below_60"]), (74, 59.9, 1))
        self.assertEqual(data["intervals"]["menu_open"]["samples"], 2)
        self.assertNotIn("private-video", str(data))
        self.assertNotIn("not-for-export", str(data))

    def test_idle_scene_is_kept_apart_from_video(self):
        def still(n, **p):
            row = json.loads(hud(n, **p)[11:])
            for key in ("size", "frames", "video_fps", "projection", "stereo", "direct", "hardware"):
                del row["details"][key]
            return "[VP_EVENT] "+json.dumps(row)
        data = analyze([HEADER, still(1), still(2, fps=58), hud(3), still(4, menu=True), still(5, menu=True)])
        self.assertFalse(data["intervals"])
        self.assertEqual((data["idle"]["menu_closed"]["samples"], data["idle"]["menu_closed"]["xr_min"]), (2, 58))
        self.assertEqual(data["idle"]["menu_open"]["samples"], 2)
        self.assertNotIn("video_median", data["idle"]["menu_open"])
        self.assertFalse(analyze([RUNTIME+" Other", still(1), still(2)])["idle"])
        self.assertFalse(analyze([HEADER, still(1, tracked=False), still(2, tracked=False)])["idle"])

    def test_reset_stall_gaps_and_bad_inputs(self):
        for p in [dict(tracked=False), dict(draws=0), dict(frames=0), dict(frames=180),
                  dict(stereo=False), dict(size="(1920, 1080)"), dict(video_fps=float("nan"))]:
            with self.subTest(p=p):
                self.assertFalse(analyze([HEADER, hud(1), hud(2, **p)])["intervals"])
        self.assertFalse(analyze([HEADER, hud(1), hud(4), "Godot Engine", hud(5), hud(6)])["intervals"])


if __name__ == "__main__":
    unittest.main()
