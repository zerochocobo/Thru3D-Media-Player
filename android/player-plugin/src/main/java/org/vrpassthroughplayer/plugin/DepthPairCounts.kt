package org.vrpassthroughplayer.plugin

import java.util.Locale

/** Which near map each published 2D->3D frame carried, by the signed gap frame - map's frame, over one
 * diagnostic window. A waiting frame can be published with a later frame's map (its own inference was
 * replaced): that is a negative gap, counted apart instead of as zero. behind_avg and behind_max keep their
 * earlier meaning (negative gaps as 0) so old logs compare. */
internal class DepthPairCounts {
    var frames = 0L; private set
    var same = 0L; private set
    var older = 0L; private set
    var newer = 0L; private set
    var none = 0L; private set
    private var behindSum = 0L
    var behindMax = 0L; private set
    var aheadMax = 0L; private set

    /** [gap]: frame - map's frame; null when the frame went out without a map (2D). */
    fun add(gap: Long?) {
        frames++
        when {
            gap == null -> none++
            gap == 0L -> same++
            gap > 0L -> { older++; behindSum += gap; behindMax = maxOf(behindMax, gap) }
            else -> { newer++; aheadMax = maxOf(aheadMax, -gap) }
        }
    }

    val shown: Long get() = same + older + newer
    /** Average frames behind over the frames shown with a map, a later map counting 0; null without any. */
    val behindAverage: Double? get() = if (shown > 0) behindSum.toDouble() / shown else null

    /** The fields appended to the QuestDepth summary line. */
    fun fields(): String = "pair_same=%d pair_old=%d pair_new=%d pair_none=%d ahead_max=%d".format(Locale.US, same, older, newer, none, aheadMax)

    fun reset() { frames = 0; same = 0; older = 0; newer = 0; none = 0; behindSum = 0; behindMax = 0; aheadMax = 0 }
}
