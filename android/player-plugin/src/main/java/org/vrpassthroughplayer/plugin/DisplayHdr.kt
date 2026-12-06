package org.vrpassthroughplayer.plugin

import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.view.Display

/**
 * Whether the headset's screen takes HDR. The player turns every HDR source into SDR, so preferring
 * YouTube's HDR formats only pays off on a headset whose display and compositor accept HDR: the user
 * wants that on PICO Space Pro if it can (2026-12-06), and no one knows yet whether it can. The
 * diagnostic log records what Android and the system properties say about each display.
 */
internal object DisplayHdr {
    private val hdrNames = mapOf(Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION to "dolby_vision",
        Display.HdrCapabilities.HDR_TYPE_HDR10 to "hdr10", Display.HdrCapabilities.HDR_TYPE_HLG to "hlg",
        Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS to "hdr10+")
    private val property = Regex("""^\[([A-Za-z0-9_.\-]{1,96})\]: \[([ -~]{0,80})\]$""")

    internal fun types(values: IntArray?): String =
        values?.takeIf { it.isNotEmpty() }?.joinToString(",") { hdrNames[it] ?: "type$it" } ?: "none"

    /** getprop rows whose name mentions HDR; vendor switches for HDR output tend to show up here. */
    internal fun properties(text: String): List<String> = text.lineSequence().mapNotNull { row ->
        val match = property.matchEntire(row.trim()) ?: return@mapNotNull null
        if (!match.groupValues[1].contains("hdr", ignoreCase = true)) return@mapNotNull null
        "${match.groupValues[1]}=${match.groupValues[2]}"
    }.take(40).toList()

    fun section(context: Context): String = buildString {
        append("== Display HDR (player output is SDR; HDR sources are converted) ==\n")
        val configuration = context.resources.configuration
        append("configuration: screen_hdr=").append(configuration.isScreenHdr)
            .append(" wide_color_gamut=").append(configuration.isScreenWideColorGamut).append('\n')
        val displays = runCatching { context.getSystemService(DisplayManager::class.java)?.displays.orEmpty().toList() }
            .getOrDefault(emptyList())
        if (displays.isEmpty()) append("(no display reported)\n")
        for (display in displays.take(6)) runCatching {
            val capabilities = display.hdrCapabilities
            append("display ").append(display.displayId)
                .append(' ').append(display.mode.physicalWidth).append('x').append(display.mode.physicalHeight)
                .append('@').append("%.1f".format(java.util.Locale.US, display.refreshRate))
                .append(" hdr=").append(display.isHdr).append(" wcg=").append(display.isWideColorGamut)
                .append(" types=").append(types(capabilities?.supportedHdrTypes))
            if (capabilities != null) append(" max_nits=").append(capabilities.desiredMaxLuminance)
                .append(" avg_nits=").append(capabilities.desiredMaxAverageLuminance)
                .append(" min_nits=").append(capabilities.desiredMinLuminance)
            if (Build.VERSION.SDK_INT >= 34) {
                append(" mode_types=").append(types(display.mode.supportedHdrTypes))
                append(" hdr_sdr_ratio=").append(if (display.isHdrSdrRatioAvailable) "%.2f".format(java.util.Locale.US, display.hdrSdrRatio) else "n/a")
            }
            append('\n')
        }.onFailure { append("display ").append(display.displayId).append(" unreadable\n") }
        val props = runCatching {
            val process = ProcessBuilder("getprop").redirectErrorStream(true).start()
            process.inputStream.bufferedReader().readText().also { process.waitFor() }
        }.map(::properties).getOrDefault(emptyList())
        append(if (props.isEmpty()) "(no HDR system property)\n" else props.joinToString("\n", postfix = "\n"))
    }
}
