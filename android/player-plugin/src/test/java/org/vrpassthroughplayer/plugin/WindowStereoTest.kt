package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test

class WindowStereoTest {
    private fun opens(expected: WindowLayout, name: String, width: Int, height: Int, container: String = "mono") =
        assertEquals(name, expected, WindowStereo.initial(name, container, width, height))
    private fun aspect(expected: Double, name: String, layout: WindowLayout, width: Int, height: Int) =
        assertEquals(name, expected, WindowStereo.eyeAspect(name, layout, width, height), 0.001)

    @Test fun ordinaryFilmsOpenFlat() {
        opens(WindowLayout.FLAT, "Holiday 2024.mp4", 3840, 2160)
        opens(WindowLayout.FLAT, "Portrait.mp4", 1080, 1920)
        opens(WindowLayout.FLAT, "Wide.mkv", 3840, 1600)
        opens(WindowLayout.FLAT, "clip_2D.mp4", 3840, 1080)
        opens(WindowLayout.FLAT, "tour_360.mp4", 7680, 3840)
        opens(WindowLayout.FLAT, "race_FS3D.mkv", 1920, 1080)
    }

    @Test fun namesContainersAndShapesSelectThreeD() {
        opens(WindowLayout.SIDE_BY_SIDE, "Film.3D.HSBS.1080p.mkv", 1920, 1080)
        opens(WindowLayout.SIDE_BY_SIDE, "Film.3D.mkv", 1920, 1080)
        opens(WindowLayout.TOP_BOTTOM, "Film.3D.mkv", 1920, 1080, "ab2l")
        opens(WindowLayout.TOP_BOTTOM, "Film.Half-OU.mkv", 1920, 1080)
        opens(WindowLayout.SIDE_BY_SIDE, "Film.LR.mkv", 1920, 1080, "ab2l")
        opens(WindowLayout.SIDE_BY_SIDE, "untagged.mkv", 1920, 1080, "sbs2l")
        opens(WindowLayout.SIDE_BY_SIDE, "untagged.mkv", 3840, 1080)
        opens(WindowLayout.SIDE_BY_SIDE, "scene.mp4", 5760, 2880)
        opens(WindowLayout.SIDE_BY_SIDE, "scene_180.mp4", 5760, 2880)
        opens(WindowLayout.TOP_BOTTOM, "scene.mp4", 5760, 5760)
    }

    @Test fun rightEyeFirstStaysFlat() {
        opens(WindowLayout.FLAT, "Film_RL.mkv", 3840, 1080)
        opens(WindowLayout.FLAT, "Film_BT.mkv", 1920, 1080)
        opens(WindowLayout.FLAT, "Film.mkv", 3840, 1080, "sbs2r")
    }

    @Test fun oneEyeNeedsNoOrder() {
        fun one(name: String, width: Int, height: Int, container: String = "mono") = WindowStereo.initial(name, container, width, height, stereo = false)
        assertEquals(WindowLayout.SIDE_BY_SIDE, one("Film_RL.mkv", 3840, 1080))
        assertEquals(WindowLayout.TOP_BOTTOM, one("Film_BT.mkv", 1920, 1080))
        assertEquals(WindowLayout.SIDE_BY_SIDE, one("Film.mkv", 1920, 1080, "sbs2r"))
        assertEquals(WindowLayout.TOP_BOTTOM, one("Film.mkv", 1920, 1080, "abr"))
        assertEquals(WindowLayout.FLAT, one("Holiday 2024.mp4", 3840, 2160))
        assertEquals(WindowLayout.FLAT, one("race_FS3D.mkv", 1920, 1080))
    }

    @Test fun theDecoderKnowsBetterThanTheName() {
        fun shown(joined: Boolean?, chosen: WindowLayout? = null, name: String = "Film.3D.mkv", width: Int = 1920) = WindowStereo.shown(chosen, joined, name, "mono", width, 1080)
        assertEquals(WindowLayout.SIDE_BY_SIDE, shown(null))
        // One view of an MVC film, named 3D or not, sent as side by side or not: never cut in two.
        assertEquals(WindowLayout.FLAT, shown(false))
        assertEquals(WindowLayout.FLAT, shown(false, WindowLayout.SIDE_BY_SIDE))
        assertEquals(WindowLayout.SIDE_BY_SIDE, shown(true, name = "Holiday.mkv", width = 3840))
        assertEquals(WindowLayout.SIDE_BY_SIDE, shown(true, name = "Film_RL.mkv", width = 3840))
        assertEquals(WindowLayout.SIDE_BY_SIDE, shown(true, name = "race_FS3D.mkv", width = 3840))
        assertEquals(WindowLayout.FLAT, shown(true, WindowLayout.FLAT, width = 3840))
        assertEquals(WindowLayout.TOP_BOTTOM, shown(null, WindowLayout.TOP_BOTTOM))
    }

    @Test fun alternatingFramesAreNoPacking() {
        assertEquals(true to false, WindowStereo.fromName("race_FS3D.mkv").run { sequential to swapped })
        assertEquals(true to true, WindowStereo.fromName("race_FS3D_RL.mkv").run { sequential to swapped })
        assertEquals(false, WindowStereo.fromName("Film.3D.mkv").sequential)
    }

    @Test fun eachEyeKeepsItsShape() {
        aspect(16.0 / 9, "Film.mkv", WindowLayout.FLAT, 1920, 1080)
        aspect(16.0 / 9, "Film.HSBS.mkv", WindowLayout.SIDE_BY_SIDE, 1920, 1080)
        aspect(16.0 / 9, "Film.mkv", WindowLayout.SIDE_BY_SIDE, 3840, 1080)
        aspect(16.0 / 9, "Film.HOU.mkv", WindowLayout.TOP_BOTTOM, 1920, 1080)
        aspect(16.0 / 9, "Film.mkv", WindowLayout.TOP_BOTTOM, 1920, 2160)
        aspect(2.4, "Film.Full-SBS.mkv", WindowLayout.SIDE_BY_SIDE, 3840, 800)
        aspect(1.0, "scene_LR_180.mp4", WindowLayout.SIDE_BY_SIDE, 5760, 2880)
        aspect(2.0, "scene.mp4", WindowLayout.TOP_BOTTOM, 5760, 5760)
    }

    @Test fun clock() {
        assertEquals("0:00", WindowVideos.clock(-1.0))
        assertEquals("9:05", WindowVideos.clock(545.9))
        assertEquals("1:02:03", WindowVideos.clock(3723.0))
    }
}
