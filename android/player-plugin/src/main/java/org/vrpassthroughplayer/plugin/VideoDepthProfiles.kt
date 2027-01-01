package org.vrpassthroughplayer.plugin

/** ZipDepth video profiles. GPU sessions use the 384x224 graph at LOW GPU priority; CPU sessions use the
 * 320x192 graph on two threads, the default on XR2 Gen 1 headsets and a choice on any other. */
internal object VideoDepthProfiles {
    /** [threads]: CPU threads of the session, 0 for a GPU session. */
    data class Profile(val shape: String, val asset: String, val threads: Int = 0)
    val COMPATIBLE = Profile("384x224", "depth-mnn/depth_compat.mnn")
    val CPU = Profile("320x192", "depth-mnn/depth_cpu.mnn", 2)

    /** The project's own model, the default since 2026-12-29 (depth_model.gd offers ZipDepth beside it). It takes and
     * gives maps of ZipDepth's sizes, so everything behind the model works on the same numbers, and enlarges the
     * picture inside (512x288 on the GPU, 480x288 on the CPU), where that network keeps the curves of bodies. It
     * still takes less time: on a Quest 3 7.5 ms for 10.8 on the GPU, 17.0 for 22.1 on two threads. */
    val OWN = Profile("384x224", "depth-mnn/thru3d_depth.mnn")
    val OWN_CPU = Profile("320x192", "depth-mnn/thru3d_depth_cpu.mnn", 2)

    /** The same model with a memory of the frames before, for everything that moves (2027-01-01): the same sizes. The two
     * above are for single pictures, and for a headset where this graph does not run. */
    val MEMORY = Profile("384x224", "depth-mnn/thru3d_memory.mnn")
    val MEMORY_CPU = Profile("320x192", "depth-mnn/thru3d_memory_cpu.mnn", 2)

    fun forBackend(cpu: Boolean, own: Boolean, memory: Boolean = false): Profile =
        if (own && memory) (if (cpu) MEMORY_CPU else MEMORY) else if (own) (if (cpu) OWN_CPU else OWN) else if (cpu) CPU else COMPATIBLE

    /** PICO Neo 3, 4, 4 Pro and Quest 2 can spend GPU time on the stereo pair when depth runs on
     * the CPU. Use the playing session's thread count, including while a backend switch is pending. */
    fun allowStretch650(platform: String, threads: Int) = threads > 0 && (platform == "pico" || platform == "quest")
}
