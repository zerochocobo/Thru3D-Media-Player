package org.vrpassthroughplayer.plugin

/** Scene import natives (native/unity-scene), built into libquest_rvm: Unity bundle unpacker, ETC2 encoder and scene light. Blocking; call off the main thread. */
internal object UnityScene {
    private const val NORMAL = 2
    private val loaded = try { System.loadLibrary("quest_rvm"); true } catch (_: UnsatisfiedLinkError) { false }
    private external fun unpack(bundle: String, output: String, maxTexture: Int, maxSkyTexture: Int): String?

    private external fun light(input: String, output: String, threads: Int): String?

    /** [alpha]: 0 opaque, 1 with alpha, [NORMAL] for a normal map (thru3d_etc2_encode). */
    private external fun encodeEtc2(rgba: ByteArray, width: Int, height: Int, alpha: Int, chain: Boolean, threads: Int): ByteArray?

    private external fun encodeBand(bitmap: android.graphics.Bitmap, x: Int, width: Int, height: Int, y: Int, rows: Int,
                                    levels: Int, output: java.nio.ByteBuffer, offset: Long, threads: Int): Boolean

    /** Rows [y, y + rows) of a [width] x [height] opaque picture, from column [x] of a decoded band, into the
     * picture's ETC2 levels at [offset] of a direct buffer: see thru3d_etc2_encode_band. */
    fun etc2Band(bitmap: android.graphics.Bitmap, x: Int, width: Int, height: Int, y: Int, rows: Int, levels: Int,
                 output: java.nio.ByteBuffer, offset: Long): Boolean =
        loaded && encodeBand(bitmap, x, width, height, y, rows, levels, output, offset, 3)
    fun available() = loaded

    /** RGBA8 mip chain to an ETC2 mip chain; empty when unavailable or the input does not fit its size. */
    fun etc2(rgba: ByteArray, width: Int, height: Int, alpha: Boolean): ByteArray =
        if (!loaded) ByteArray(0) else encodeEtc2(rgba, width, height, if (alpha) 1 else 0, true, 3) ?: ByteArray(0)

    /** The same for a normal map: its red and green alone, as EAC RG11. */
    fun etc2Normal(rgba: ByteArray, width: Int, height: Int): ByteArray =
        if (!loaded) ByteArray(0) else encodeEtc2(rgba, width, height, NORMAL, true, 3) ?: ByteArray(0)

    fun opaqueEtc2Level(rgba: ByteArray, width: Int, height: Int): ByteArray? =
        if (loaded) encodeEtc2(rgba, width, height, 0, false, 3) else null

    /** Empty on success, otherwise a short reason. */
    fun run(bundle: String, output: String, maxTexture: Int, maxSkyTexture: Int): String =
        if (!loaded) "Unity scenes are not supported on this build" else unpack(bundle, output, maxTexture, maxSkyTexture).orEmpty()

    /** Works out light for a described scene (scene_light.gd). Empty on success, otherwise a short reason. */
    fun lightUp(input: String, output: String): String =
        if (!loaded) "Scene light is not supported on this build" else light(input, output, 3).orEmpty()
}
