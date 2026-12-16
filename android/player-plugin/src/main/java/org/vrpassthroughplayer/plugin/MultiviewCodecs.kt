package org.vrpassthroughplayer.plugin

import android.media.MediaCodecList

/**
 * What the headset offers for MV-HEVC (spatial video, Dolby Vision Profile 20). Quest 3 lists
 * c2.qti.mvhevc.decoder and a Dolby decoder with Profile 20 (0x100000); PICO Space Pro lists the
 * MV-HEVC decoder as a special codec and a Dolby decoder without Profile 20 (2026-12-16). Other
 * headsets are unknown, so the diagnostic log carries the list.
 */
internal object MultiviewCodecs {
    private val types = listOf("video/x-mvhevc", "video/dolby-vision")

    fun rows(): List<String> = runCatching {
        MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.filter { !it.isEncoder }.flatMap { info ->
            info.supportedTypes.filter { type -> types.any { it.equals(type, true) } }.map { type ->
                val capabilities = runCatching { info.getCapabilitiesForType(type) }.getOrNull()
                val special = runCatching { capabilities?.isFeatureSupported("special-codec") }.getOrNull()
                val profiles = capabilities?.profileLevels?.map { "0x" + it.profile.toString(16) }?.distinct().orEmpty()
                "${info.name.take(64)} type=$type special=$special profiles=${profiles.take(16).joinToString(",")}"
            }
        }.take(16)
    }.getOrDefault(emptyList())

    fun dolbyMultiview(rows: List<String> = rows()): Boolean = rows.any {
        "type=video/dolby-vision" in it && Regex("""profiles=\S*\b0x100000\b""").containsMatchIn(it)
    }

    fun section(): String = buildString {
        append("== Multi-view decoders ==\n")
        append("board=").append(runCatching { Class.forName("android.os.SystemProperties")
            .getMethod("get", String::class.java).invoke(null, "ro.board.platform") as? String }.getOrNull().orEmpty().take(32)).append('\n')
        val rows = rows()
        if (rows.isEmpty()) append("(none listed)\n") else rows.forEach { append(it).append('\n') }
        append("dolby_profile20=").append(dolbyMultiview(rows)).append('\n')
    }
}
