package org.vrpassthroughplayer.plugin

/** ZipDepth video profiles. GPU sessions use the 384x224 graph at LOW GPU priority; CPU sessions use the
 * 320x192 graph on two threads, the default on XR2 Gen 1 headsets and a choice on any other. */
internal object VideoDepthProfiles {
    /** [threads]: CPU threads of the session, 0 for a GPU session. */
    data class Profile(val shape: String, val asset: String, val threads: Int = 0)
    val COMPATIBLE = Profile("384x224", "depth-mnn/depth_compat.mnn")
    val CPU = Profile("320x192", "depth-mnn/depth_cpu.mnn", 2)

    fun forBackend(cpu: Boolean): Profile = if (cpu) CPU else COMPATIBLE

    /** PICO Neo 3, 4, 4 Pro and Quest 2 can spend GPU time on the stereo pair when depth runs on
     * the CPU. Use the playing session's thread count, including while a backend switch is pending. */
    fun allowStretch650(platform: String, threads: Int) = threads > 0 && (platform == "pico" || platform == "quest")
}
