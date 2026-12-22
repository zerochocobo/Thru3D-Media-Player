package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class WebVideoStereo180Test {
    private val page = WebVideoPage.parse("https://www.youtube.com/watch?v=2gO7I5bSrhw")
    private fun mesh(stereo: Int, geometry: Int = 1, count: Int = 1) = JSONObject()
        .put("geometry", geometry).put("kind", "mesh").put("stereo_mode", stereo)
        .put("meshes", JSONArray(List(count) { JSONObject() }))
    private fun info(label: String = "public"): JSONObject {
        fun track(video: Boolean) = JSONObject().put("format_id", if (video) "315" else "251")
            .put("protocol", "https").put("ext", "webm").put("url", "https://example.org/$label/$video")
            .put("vcodec", if (video) "vp9" else "none").put("acodec", if (video) "none" else "opus")
            .put("width", if (video) 3840 else 0).put("height", if (video) 2160 else 0)
            .put("format_note", if (video) "2160s60, mesh" else "audio")
        return JSONObject().put("id", page.id).put("duration", 70)
            .put("formats", JSONArray().put(track(true)).put(track(false)))
    }
    private fun original(projection: JSONObject? = mesh(0)): WebVideoDescriptor {
        val pair = WebVideoFormats.select(page, info("session")) { true }
        return WebVideoDescriptor(page, "title", pair.video, pair.audio, 70.0, projection = projection)
    }

    @Test fun sameFormatIdCanHaveDifferentEyesAndAudio() {
        val first = original()
        val actual = WebVideoResolver.preferStereo180(first, { info() }, { true }, { mesh(2) }, {})
        assertEquals(first.video.formatId, actual.video.formatId)
        assertEquals("/public/true", actual.video.url.path)
        assertEquals("/public/false", actual.audio!!.url.path)
        assertEquals(2, actual.projection!!.getInt("stereo_mode"))
    }

    @Test fun noRetryForFlatStereoOrFullSphere() {
        for (projection in listOf(null, mesh(2), mesh(0, count = 2), mesh(0, geometry = 3))) {
            val first = original(projection)
            assertSame(first, WebVideoResolver.preferStereo180(first, { throw AssertionError() }, { true }, { null }, {}))
        }
    }

    private fun highInfo(): JSONObject = info().also { json ->
        val formats = json.getJSONArray("formats")
        formats.put(JSONObject(formats.getJSONObject(0).toString()).put("format_id", "571")
            .put("width", 7680).put("height", 4000).put("fps", 60).put("vcodec", "av01.0.17M.08")
            .put("url", "https://example.org/public/high").put("ext", "mp4"))
    }

    @Test fun higherQualityKeepsPublicStereoPairAsOneShotFallback() {
        val catalog = highInfo()
        val base = WebVideoResolver.preferStereo180(original(), { catalog }, { it.height <= 2160 }, { mesh(2) }, {})
        val high = WebVideoResolver.preferHigherQuality(base, catalog, { it.fps == 60.0 }, { mesh(2) }, {})
        assertEquals("571", high.video.formatId)
        assertEquals("/public/false", high.audio!!.url.path)
        assertSame(base, high.fallback)
        val streams = WebVideoStreams { error("no server") }
        streams.remember(high)
        assertNull(streams.fallback("other"))
        assertSame(base, streams.fallback(page.url))
        assertSame(base, streams.descriptor(page.url))
        assertNull(streams.fallback(page.url))
        streams.close()
    }

    @Test fun keep4kForUnsupportedHardwareDifferentEyesOrUnverifiedMesh() {
        val base = original(mesh(2))
        val catalog = highInfo()
        for (projection in listOf(null, mesh(0), mesh(2, geometry = 3), mesh(2, count = 2))) {
            assertSame(base, WebVideoResolver.preferHigherQuality(base, catalog, { true }, { projection }, {}))
        }
        assertSame(base, WebVideoResolver.preferHigherQuality(base, catalog, { false }, { throw AssertionError() }, {}))
        assertSame(base, WebVideoResolver.preferHigherQuality(base, catalog, { true }, { error("offline") }, {}))
        assertThrows(IllegalStateException::class.java) {
            WebVideoResolver.preferHigherQuality(base, catalog, { true }, { mesh(2) }, { error("cancelled") })
        }
    }

    @Test fun keepThePlayablePairUnlessTheSameVideoIsVerifiedStereo180() {
        val first = original()
        for (response in listOf(info().put("id", "ZUAUn-o2cYE"), info().put("duration", 15),
            info().put("has_drm", true), info().put("formats", JSONArray()))) {
            assertSame(first, WebVideoResolver.preferStereo180(first, { response }, { true }, { mesh(2) }, {}))
        }
        for (projection in listOf(null, mesh(0), mesh(2, geometry = 3))) {
            assertSame(first, WebVideoResolver.preferStereo180(first, { info() }, { true }, { projection }, {}))
        }
        assertSame(first, WebVideoResolver.preferStereo180(first, { info() }, { false }, { mesh(2) }, {}))
        assertSame(first, WebVideoResolver.preferStereo180(first, { error("offline") }, { true }, { mesh(2) }, {}))
        assertThrows(IllegalStateException::class.java) {
            WebVideoResolver.preferStereo180(first, { info() }, { true }, { mesh(2) }, { error("cancelled") })
        }
    }
}
