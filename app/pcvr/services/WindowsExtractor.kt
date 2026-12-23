package org.vrpassthroughplayer.plugin

import java.io.File
import org.json.JSONObject

/** The bundled page extractor: one short process per page, started only by the user's own button. */
internal object WindowsExtractor {
    /** The folder beside this program, from the player. A development JVM cannot tell it by itself. */
    @Volatile var folder = ""
    /** Scratch space for the script YouTube serves everyone. Nothing about pages or accounts goes there. */
    @Volatile var work = ""

    val available: Boolean get() = folder.isNotEmpty() && File(folder, "run.py").isFile && File(folder, "python.exe").isFile

    fun start(): Process = ProcessBuilder(File(folder, "python.exe").path, "-X", "utf8", File(folder, "run.py").path).apply {
        directory(File(folder))
        environment().apply {
            keys.filter { it.startsWith("PYTHON", true) || it.startsWith("YTDLP", true) }.forEach(::remove)
            if (NetworkProxy.browser.enabled) WebVideoResolver.extractorProxy(this, NetworkProxy.browser)
        }
    }.start()

    /** One line, and the pipe stays open: closing it is how a cancelled extraction ends. */
    fun send(process: Process, page: WebVideoPage, stereo: Boolean, session: ByteArray) {
        val output = process.outputStream
        output.write(("{\"page\":" + JSONObject.quote(page.url) + ",\"stereo\":" + stereo + ",\"decoders\":" + asks(page, stereo) +
            ",\"work\":" + JSONObject.quote(work) + ",\"cookies\":").toByteArray(Charsets.UTF_8))
        output.write(session)
        output.write("}\n".toByteArray())
        output.flush()
    }
    private fun asks(page: WebVideoPage, stereo: Boolean) = page.site == "youtube" && !stereo

    fun result(page: WebVideoPage, stereo: Boolean, text: String): JSONObject {
        val lines = text.trim().split('\n')
        if (asks(page, stereo)) {
            val sizes = JSONObject(lines[1]).optJSONObject("decoders") ?: JSONObject()
            WindowsDecoders.sizes = sizes.keys().asSequence().associateWith { sizes.getJSONArray(it).let { s -> s.getInt(0) to s.getInt(1) } }
        }
        return JSONObject(lines[0])
    }
}

/** What the graphics card decodes, for the one site whose large formats exist only as VP9 and AV1. */
internal object WindowsDecoders {
    @Volatile var sizes: Map<String, Pair<Int, Int>>? = null
    fun fits(track: WebVideoTrack): Boolean {
        val known = sizes ?: return true
        // The processor alone keeps up with this much, whatever the card.
        if (track.width.toLong() * track.height <= 2560L * 1440) return true
        val codec = track.videoCodec
        val name = when {
            codec.startsWith("av01") -> if (codec.split('.').getOrNull(3) == "10") "av110" else "av1"
            codec.startsWith("vp09") -> if (codec.split('.').getOrNull(1) == "02") "vp910" else "vp9"
            codec.startsWith("vp9") -> if (codec == "vp9.2") "vp910" else "vp9"
            else -> return true
        }
        val (width, height) = known[name] ?: return false
        return maxOf(track.width, track.height) <= width && minOf(track.width, track.height) <= height &&
            track.width.toLong() * track.height <= width.toLong() * height
    }
}
