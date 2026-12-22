package org.vrpassthroughplayer.plugin

/** Picture size from an SPS, under the name of the Media3 helper the headset build uses. */
internal object NalUnitUtil {
    class Sps(val width: Int, val height: Int, val pixelWidthHeightRatio: Float)
    private class Bits(data: ByteArray, from: Int, end: Int) {
        private val bytes = java.io.ByteArrayOutputStream().also { out ->
            var zeros = 0
            for (i in from until end) {
                val b = data[i].toInt() and 255
                if (zeros >= 2 && b == 3) { zeros = 0; continue }
                zeros = if (b == 0) zeros + 1 else 0
                out.write(b)
            }
        }.toByteArray()
        private var at = 0
        fun u(count: Int): Int { var v = 0; repeat(count) { v = v shl 1 or (bytes[at shr 3].toInt() shr (7 - (at and 7)) and 1); at++ }; return v }
        fun flag() = u(1) == 1
        fun skip(count: Int) { at += count; require(at <= bytes.size * 8) }
        fun ue(): Int { var n = 0; while (!flag()) require(++n < 32); return (1 shl n) - 1 + u(n) }
        fun se(): Int = ue().let { if (it and 1 == 1) (it + 1) / 2 else -(it / 2) }
    }
    private val aspects = listOf(1f, 1f, 12f/11, 10f/11, 16f/11, 40f/33, 24f/11, 20f/11, 32f/11, 80f/33, 18f/11, 15f/11, 64f/33, 160f/99, 4f/3, 3f/2, 2f)

    fun parseSpsNalUnit(data: ByteArray, start: Int, end: Int): Sps {
        val b = Bits(data, start + 1, end)
        val profile = b.u(8); b.skip(16); b.ue()
        var chroma = 1
        var separate = false
        if (profile in setOf(100, 110, 122, 244, 44, 83, 86, 118, 128, 138)) {
            chroma = b.ue()
            if (chroma == 3) separate = b.flag()
            b.ue(); b.ue(); b.skip(1)
            if (b.flag()) repeat(if (chroma == 3) 12 else 8) { list ->
                if (b.flag()) {
                    var last = 8; var next = 8
                    repeat(if (list < 6) 16 else 64) { if (next != 0) next = (last + b.se() + 256) % 256; if (next != 0) last = next }
                }
            }
        }
        b.ue()
        when (b.ue()) {
            0 -> b.ue()
            1 -> { b.skip(1); b.se(); b.se(); repeat(b.ue().also { require(it <= 255) }) { b.se() } }
        }
        b.ue(); b.skip(1)
        val columns = b.ue() + 1
        val rows = b.ue() + 1
        val frames = b.flag()
        if (!frames) b.skip(1)
        b.skip(1)
        var width = columns * 16
        var height = rows * 16 * if (frames) 1 else 2
        if (b.flag()) {
            val x = if (chroma == 0 || chroma == 3 || separate) 1 else 2
            val y = (if (chroma == 1 && !separate) 2 else 1) * if (frames) 1 else 2
            width -= x * (b.ue() + b.ue())
            height -= y * (b.ue() + b.ue())
        }
        var ratio = 1f
        if (b.flag() && b.flag()) {
            val kind = b.u(8)
            if (kind == 255) { val w = b.u(16); val h = b.u(16); if (w > 0 && h > 0) ratio = w.toFloat() / h }
            else ratio = aspects.getOrElse(kind) { 1f }
        }
        return Sps(width, height, ratio)
    }

    @Suppress("UNUSED_PARAMETER")
    fun parseH265SpsNalUnit(data: ByteArray, start: Int, end: Int, vps: Any?): Sps {
        val b = Bits(data, start + 2, end)
        b.skip(4)
        val layers = b.u(3)
        b.skip(1 + 88 + 8)
        val present = (0 until layers).map { b.flag() to b.flag() }
        if (layers > 0) b.skip(2 * (8 - layers))
        present.forEach { (profile, level) -> b.skip((if (profile) 88 else 0) + if (level) 8 else 0) }
        b.ue()
        val chroma = b.ue()
        if (chroma == 3) b.skip(1)
        var width = b.ue()
        var height = b.ue()
        if (b.flag()) {
            width -= (if (chroma == 1 || chroma == 2) 2 else 1) * (b.ue() + b.ue())
            height -= (if (chroma == 1) 2 else 1) * (b.ue() + b.ue())
        }
        return Sps(width, height, 1f)
    }
}
