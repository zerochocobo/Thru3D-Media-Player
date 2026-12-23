package org.vrpassthroughplayer.plugin

/** Insta360 recordings (native/mpv/insv, in libquest_mpv.so which [MpvSourceNative] loads). */
internal object InsvNative {
    /** On the source worker, with a disc probe's cancellation handle. JSON: handle (0: not opened, with reason and
     * detail), width, height, panorama_width, camera, ten_bit, two_tracks, two_files, can_steady. [otherPath]: the
     * second lens's own file, or empty. [dual] false refuses a film that needs a second decoder; [named] false is for
     * a file that only might be a recording. [aheadMiB]: how much of the second lens is read ahead over a network; 0: local. */
    @JvmStatic external fun open(probe: Long, path: String, otherPath: String, tlsCaFile: String, proxyUrl: String,
                                 dual: Boolean, named: Boolean, startMs: Long, aheadMiB: Int): String
    /** Draws the panorama of MPV's lens picture over the current EGL surface. Copy thread. */
    @JvmStatic external fun draw(handle: Long, buffer: android.hardware.HardwareBuffer, timestampNs: Long, width: Int, height: Int,
                                 outWidth: Int, outHeight: Int, flip: Boolean): Boolean
    /** With the drawing context current, before it goes. */
    @JvmStatic external fun releaseGl(handle: Long)
    /** Hold the world still by the camera's recorded attitude, where the file has one. */
    @JvmStatic external fun steady(handle: Long, enabled: Boolean)
    @JvmStatic external fun stats(handle: Long): String
    /** Ends every wait of a closing film; [close] still has to follow. */
    @JvmStatic external fun cancel(handle: Long)
    /** Stops the second lens's decoder: not on a GL thread. */
    @JvmStatic external fun close(handle: Long)
}
