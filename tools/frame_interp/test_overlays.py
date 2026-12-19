"""GPU regression tests for overlays and image borders. Run with the harness dependencies."""
import unittest

import moderngl
import numpy as np

from harness import Interpolator


class EdgeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = moderngl.create_standalone_context()

    @classmethod
    def tearDownClass(cls):
        cls.ctx.release()

    def setUp(self):
        self.w, self.h = 960, 540
        self.tool = Interpolator(self.ctx, self.w, self.h)
        # A continuous pan with a known in-between frame, including what enters the view.
        y, x = np.mgrid[:self.h + 64, :self.w + 64]
        self.scene = (108 + 37 * np.sin(x * .17 + y * .26) + 31 * np.cos(x * .23 - y * .21)
                      + 21 * np.sin(x * .043 - y * .066)).round().astype('uint8')

    def pan(self, x, y):
        return self.scene[y:y + self.h, x:x + self.w].copy()

    def inputs(self, a, b):
        def texture(gray):
            return self.tool.frame(np.repeat(gray[:, :, None], 3, axis=2).astype('uint16') * 257)
        first, last = texture(a), texture(b)
        luma, other = self.tool.luma(first), self.tool.luma(last)
        return first, last, self.tool.field(luma, other), self.tool.field(other, luma)

    def between(self, pair, phase=.5, judged=True):
        """`judged` False: drawn along the motion found, whether or not that is believed."""
        held = None if judged else self.ctx.texture((1, 1), 4, bytes(4))
        return self.tool.mix(*pair, phase, held=held)[:, :, 0] / 257.0

    def unrepeating(self):
        """A scene whose motion has one answer: a periodic one is matched a period off here and there."""
        dots = np.random.default_rng(7).integers(12, 230, ((self.h + 64) // 4, (self.w + 64) // 4)).astype('float32')
        self.scene = np.repeat(np.repeat(dots, 4, axis=0), 4, axis=1)
        for axis in (0, 1):
            self.scene = sum(np.roll(self.scene, k, axis=axis) for k in range(-2, 3)) / 5
        self.scene = np.rint(self.scene).astype('uint8')

    def test_fixed_strokes_on_pan(self):
        # White strokes with a dark outline, including a position away from the bottom.
        for y in [45, self.h - 60]:
            a, b = self.pan(0, 0), self.pan(24, 8)
            mask = np.zeros_like(a, dtype=bool)
            for x in range(380, 560, 36):
                mask[y:y + 32, x:x + 4] = True
                mask[y:y + 32, x + 20:x + 24] = True
                for dy in [0, 12, 28]:
                    mask[y + dy:y + dy + 4, x:x + 24] = True
            outline = np.logical_or.reduce([np.roll(mask, (i, j), (0, 1))
                                            for i in range(-2, 3) for j in range(-2, 3)])
            for frame in (a, b):
                frame[outline], frame[mask] = 8, 242
            pair = self.inputs(a, b)
            for phase in [.25, .5, .75]:
                result = self.between(pair, phase, judged=False)
                self.assertLess(np.abs(result[outline] - a[outline]).mean(), 3)
                # The same rows beyond the letters must keep moving.
                truth = self.pan(int(24 * phase), int(8 * phase))
                area = np.s_[y:y + 32, 80:300]
                self.assertLess(np.abs(result[area] - truth[area]).mean(), 3)

    def test_disoccluded_edges(self):
        # Periodic textures give several equally plausible motion vectors.
        # Isolate border sampling by supplying the actual pan to the mix pass.
        for dx, dy in [(0, 24), (24, 0), (8, 16)]:
            a, b = self.pan(0, 0), self.pan(dx, dy)
            target = self.pan(dx // 2, dy // 2)
            pair = self.inputs(a, b)
            # Cropping farther right/down moves objects left/up in the image.
            for field, sign in zip(pair[2:], (-1, 1)):
                vectors = np.zeros((field.height, field.width, 4), dtype='float16')
                vectors[:, :, :2] = np.array([dx, dy]) * sign / self.tool.reduction
                field.write(vectors.tobytes())
                field.build_mipmaps()
            result = self.between(pair)
            delta = np.abs(result - target)
            edges = delta[:, 40:-40] if dy else delta[40:-40, :].T
            for strip in [edges[:10], edges[-10:]]:
                self.assertLess(strip.mean(), 1)

    def test_tracked_edges(self):
        # A non-repeating texture exercises the full search as well as the mix.
        self.unrepeating()
        for dx, dy in [(0, 24), (24, 0), (8, 16)]:
            pair = self.inputs(self.pan(0, 0), self.pan(dx, dy))
            delta = np.abs(self.between(pair) - self.pan(dx // 2, dy // 2))
            edges = delta[:, 40:-40] if dy else delta[40:-40, :].T
            for strip in [edges[:10], edges[-10:]]:
                self.assertLess(strip.mean(), 4)

    def test_scene_cut_and_cost_channel(self):
        a, b = self.pan(0, 0), self.pan(24, 8)
        smooth = self.inputs(a, b)[2].read()
        self.tool = Interpolator(self.ctx, self.w, self.h, soften=0)
        raw = self.inputs(a, b)[2].read()
        def costs(data):
            return np.frombuffer(data, dtype='float16').reshape(-1, 4)[:, 3]
        np.testing.assert_array_equal(costs(smooth), costs(raw))
        self.tool = Interpolator(self.ctx, self.w, self.h)
        pair = self.inputs(np.full_like(a, 12), np.full_like(a, 235))
        self.assertLess(self.between(pair, .25).max(), 13)
        self.assertGreater(self.between(pair, .75).min(), 234)

    def verdict(self, pair, previous=None):
        luma, other = self.tool.luma(pair[0]), self.tool.luma(pair[1])
        texture = self.tool.judge(luma, other, pair[2], pair[3], previous)
        held, share = texture.read()[:2]
        return texture, held > 127, share / 255

    def clashing(self, part):
        """Two unrelated pictures over `part` of the width, at a contrast no cut is seen in."""
        rng = np.random.default_rng(3)
        a, b = np.full((self.h, self.w), 60, 'uint8'), np.full((self.h, self.w), 60, 'uint8')
        width = int(self.w * part)
        for frame in (a, b):
            blocks = rng.integers(20, 100, (self.h // 20, self.w // 20 + 1)).astype('uint8')
            frame[:, :width] = np.repeat(np.repeat(blocks, 20, axis=0), 20, axis=1)[:, :width]
        return a, b

    def test_held_pair_shows_the_nearer_frame(self):
        a, b = self.clashing(.6)
        pair = self.inputs(a, b)
        _, held, share = self.verdict(pair)
        self.assertTrue(held)
        self.assertGreater(share, .04)
        np.testing.assert_allclose(self.between(pair, .3), a, atol=.01)
        np.testing.assert_allclose(self.between(pair, .7), b, atol=.01)

    def test_believable_motion_is_not_held(self):
        self.unrepeating()
        titled = [self.pan(0, 0), self.pan(24, 8)] # a title that stays while the picture pans
        for frame in titled:
            frame[480:512, 380:560:18], frame[480:512, 381:560:18] = 242, 242
        for a, b in [titled, (self.pan(0, 0), self.pan(0, 0))] + [(self.pan(0, 0), self.pan(*by)) for by in [(24, 8), (0, 24), (8, 16)]]:
            _, held, share = self.verdict(self.inputs(a, b))
            self.assertFalse(held)
            self.assertLess(share, .02)

    def test_hold_ends_at_a_lower_share(self):
        pair = self.inputs(*self.clashing(.6))
        first, held, share = self.verdict(pair)
        self.tool.cut = (1, 1)
        for limits, alone, after in [((share * 2, share / 2), False, True), ((share * 4, share * 2), False, False),
                                     ((share / 2, share / 4), True, True)]:
            self.tool.hold_limits = limits
            self.assertEqual(self.verdict(pair)[1], alone)
            self.assertEqual(self.verdict(pair, first)[1], after)

    def test_stereo_seam(self):
        self.tool = Interpolator(self.ctx, self.w, self.h, eyes=2)
        left = self.w // 2
        a, b = self.pan(0, 0), self.pan(24, 0)
        for frame in (a, b):
            frame[:, :left] //= 3
            frame[:, left:] = 255 - frame[:, left:] // 3
        result = self.between(self.inputs(a, b))
        self.assertLess(result[:, :left].max(), 86)
        self.assertGreater(result[:, left:].min(), 169)


if __name__ == '__main__':
    unittest.main()
