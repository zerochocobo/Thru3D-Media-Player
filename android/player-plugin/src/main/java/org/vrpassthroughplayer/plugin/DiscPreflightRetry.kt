package org.vrpassthroughplayer.plugin

/** Whether a failed disc preflight is worth one more pass: only a disc read over the network, and only when the
 * failure is not the demuxer refusing the layout (-38, "not supported", which a second read cannot change). A
 * network range that stalls once surfaces as invalid data, an I/O error or an HTTP error in the middle of
 * the volume's metadata (115, one 64 KB read waited 20 s and came back 502). */
internal object DiscPreflightRetry {
    private val pattern = Regex("""^Disc preflight (-?\d+)""")
    private const val UNSUPPORTED = -38

    fun code(message: String): Int? = pattern.find(message)?.groupValues?.get(1)?.toIntOrNull()

    fun repeatingVolume(message: String) = "check=volume_repeats_4g" in message

    fun worthRetry(input: String, message: String): Boolean {
        val remote = input.startsWith("http://") || input.startsWith("https://")
        val code = code(message) ?: return false
        return remote && code < 0 && code != UNSUPPORTED && !repeatingVolume(message)
    }
}
