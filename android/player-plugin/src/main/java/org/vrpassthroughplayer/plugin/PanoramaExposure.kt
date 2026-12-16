package org.vrpassthroughplayer.plugin

import kotlin.math.*

/** A skipped direction can start a second panorama with a different exposure.
 * Once a view bridges both, use it to bring the newer part onto the first
 * part's brightness scale. No source photos or per-frame poses are retained. */
internal class PanoramaExposure(private val width: Int) {
    private val histogram = Array(8) { IntArray(511) }
    private val counts = IntArray(histogram.size)
    private val correction = IntArray(histogram.size)
    private val parent = IntArray(histogram.size)
    private var groups = 1
    private var active = 0
    private var owners: ByteArray? = null

    fun mark(index: Int) {
        owners?.set(index,active.toByte())
    }

    fun connect(lens: ToolboxPixels.Lens, rgb: ByteArray, quality: FloatArray,
                lonX: FloatArray, lonZ: FloatArray) {
        val stride = max(1,width/240)
        val height = width/2
        for (id in 0 until groups) {
            counts[id] = 0
            histogram[id].fill(0)
            parent[id] = id
            correction[id] = 0
        }
        for (y in stride/2 until height step stride) {
            val lat = (.5-(y+.5)/height)*PI
            val up = sin(lat).toFloat()
            val r = cos(lat).toFloat()
            for (x in y*7%stride until width step stride) {
                val i = y*width+x
                if (quality[i] == 0f || !lens.project(lonX[x]*r,up,lonZ[x]*r)) continue
                val group = owners?.get(i)?.toInt() ?: 0
                counts[group]++
                if (groups == 1) return
                val a = (lens.v.roundToInt()*lens.w+lens.u.roundToInt())*3
                var diff = 0
                for (c in 0..2) diff += (rgb[3*i+c].toInt() and 255)-(lens.bytes[a+c].toInt() and 255)
                histogram[group][255+diff/3]++
            }
        }
        active = (0 until groups).maxBy { counts[it] }
        if (counts[active] == 0) {
            if (groups < counts.size) {
                if (owners == null) owners = ByteArray(quality.size)
                active = groups++
            }
            return
        }
        var anchor = -1
        var reference = 0
        var merge = false
        for (id in 0 until groups) {
            val n = counts[id]
            if (n < 64) continue
            val hist = histogram[id]
            var median = 0
            var sum = 0
            while (sum+hist[median] < (n+1)/2) sum += hist[median++]
            if (abs(median-255)>45) continue
            var support = 0
            for (j in median-8..median+8) support += hist[j]
            if (support*2 <= n) continue
            if (anchor < 0) {
                anchor = id
                reference = median
            } else if (abs(reference-median) <= 32) {
                parent[id] = anchor
                correction[id] = reference-median
                merge = true
            }
        }
        if (!merge) return
        val labels = owners ?: return
        active = parent[active]
        var last = active
        for (i in labels.indices) {
            val id = labels[i].toInt()
            last = max(last,parent[id])
            if (id == parent[id]) continue
            labels[i] = parent[id].toByte()
            val gain = correction[id]
            if (gain == 0) continue
            for (j in i*3..i*3+2) rgb[j] = ((rgb[j].toInt() and 255)+gain).coerceIn(0,255).toByte()
        }
        groups = last+1
        if (groups == 1) owners = null
    }
}
