"""Coverage must not improve just by painting a previously empty background."""
from pathlib import Path
import sys
import unittest

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools" / "gaussian"))
from quality import compare


class Coverage(unittest.TestCase):
    def test_centre_ignores_background(self):
        ref = np.zeros((5, 5, 4), dtype=np.float32)
        ref[:, :, 3] = 255
        sample = ref.copy()
        sample[2, 2, :3] = 30
        row = compare(ref, sample)
        self.assertEqual((row["centre_rgb_rmse"], row["rgb_rmse"]), (30, 6))
        ref[2, 2, 3] = 0
        self.assertIsNone(compare(ref, sample)["centre_rgb_rmse"])

    def test_transparency_both_ways(self):
        ref = np.zeros((1, 4, 4), dtype=np.float32)
        ref[0, :, 3] = [255, 250, 5, 6]
        diff = ref.copy()
        diff[0, :, 3] = [127, 128, 128, 255]
        row = compare(ref, diff)
        self.assertEqual((row["pixels"], row["holes"], row["spill_pixels"]), (2, 1, 1))
        self.assertEqual(row["holes_percent"], 50)
        self.assertAlmostEqual(row["alpha_mae"], (128 + 122 + 123 + 249) / (4 * 255), places=6)

    def test_identical_and_opaque_fill(self):
        ref = np.zeros((2, 2, 4), dtype=np.float32)
        ref[0, 0, 3] = 255
        same = compare(ref, ref)
        self.assertEqual((same["holes"], same["spill_pixels"], same["alpha_mae"]), (0, 0, 0))
        filled = ref.copy()
        filled[:, :, 3] = 255
        row = compare(ref, filled)
        self.assertEqual((row["holes"], row["spill_pixels"], row["alpha_mae"]), (0, 3, .75))

    def test_bad_reference(self):
        ref = np.zeros((2, 2, 4), dtype=np.float32)
        with self.assertRaises(ValueError):
            compare(ref, ref)
        with self.assertRaises(ValueError):
            compare(ref, ref[:1])


if __name__ == "__main__":
    unittest.main()
