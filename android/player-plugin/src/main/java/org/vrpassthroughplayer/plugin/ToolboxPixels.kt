package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import kotlin.math.*

/** Invoked by the tool worker, never on the camera callback or rendering thread.
 * Rows of R take a reference ray (X right, Y up, -Z forward) to optical space.
 */
internal object ToolboxPixels {
    internal class Lens(val bytes: ByteArray, cfg: JSONObject, private val offset: Int = 0, stereo: Boolean = false) {
        val w = cfg.getInt("w")
        val h = cfg.getInt("h")
        val fx = cfg.getDouble("fx").toFloat()
        val fy = cfg.getDouble("fy").toFloat()
        val cx = cfg.getDouble("cx").toFloat()
        val cy = cfg.getDouble("cy").toFloat()
        val r = FloatArray(9) { cfg.getJSONArray("r").getDouble(it).toFloat() }
        init {
            require(w in 2..4096 && h in 2..4096 && fx > 0 && fy > 0 && fx.isFinite() && fy.isFinite())
            val size = 3*w*h
            require(if (stereo) bytes.size == 2*size && (offset == 0 || offset == size)
                else bytes.size == size && offset == 0)
            require(r.all { it.isFinite() } && cx.isFinite() && cy.isFinite())
        }
        var u = 0f
        var v = 0f
        var du = 0f
        var dv = 0f
        var brightness = 0
        // Optical centre in panorama coordinates, scaled by inverse scene range.
        var ox = 0f
        var oy = 0f
        var oz = 0f
        fun score() = 1f - .95f*abs(u-w*.5f+.5f)/w - .55f*abs(v-h*.5f+.5f)/h
        fun project(rx: Float, ry: Float, rz: Float): Boolean {
            val x = rx-ox
            val y = ry-oy
            val z = rz-oz
            val d = -(r[6]*x+r[7]*y+r[8]*z)
            if (d < .05f) return false
            u = cx+fx*(r[0]*x+r[1]*y+r[2]*z)/d
            v = cy-fy*(r[3]*x+r[4]*y+r[5]*z)/d
            return u >= 0 && v >= 0 && u < w-1 && v < h-1
        }
        fun sample(out: ByteArray, to: Int, blend: Float) {
            val x = if (du == 0f) u else (u+du).coerceIn(0f,w-1.001f)
            val y = if (dv == 0f) v else (v+dv).coerceIn(0f,h-1.001f)
            val i = x.toInt()
            val j = y.toInt()
            val dx = x-i
            val dy = y-j
            val k = offset+(j*w+i)*3
            for (c in 0..2) {
                val a = k+c
                val b = a+3*w
                val upper = (bytes[a].toInt() and 255)*(1-dx)+(bytes[a+3].toInt() and 255)*dx
                val lower = (bytes[b].toInt() and 255)*(1-dx)+(bytes[b+3].toInt() and 255)*dx
                val color = (upper*(1-dy)+lower*dy+brightness).coerceIn(0f,255f)
                out[to+c] = ((out[to+c].toInt() and 255)*(1-blend)+color*blend+.5f).toInt().toByte()
            }
        }
    }

    fun resample(rgb: ByteArray, config: String): ByteArray {
        val cfg = JSONObject(config)
        val lens = Lens(rgb,cfg)
        val w = cfg.getInt("width")
        val h = cfg.getInt("height")
        val f = cfg.getDouble("f").toFloat()
        require(w in 2..4096 && h in 2..4096 && f.isFinite() && f > 0)
        val output = ByteArray(3*w*h)
        for (y in 0 until h) {
            val dy = (h*.5f-y-.5f)/f
            for (x in 0 until w) {
                if (lens.project((x+.5f-w*.5f)/f,dy,-1f)) lens.sample(output,3*(y*w+x),1f)
            }
        }
        return output
    }

    class Sphere(private val width: Int = 3072) {
        private val height = width/2
        private var depth = FloatArray(0)
        private var output = ByteArray(0)
        private var stereo: StereoPanorama? = null
        private val warp = if (width >= 384 && width%48 == 0) PanoramaWarp(width) else null
        private var origin: FloatArray? = null
        private var previous: FloatArray? = null
        private var exposure: PanoramaExposure? = null
        private val missing = IntArray(48*24)
        private val tileSize = IntArray(missing.size) { tile ->
            fun edge(n: Int) = (n*width+47)/48
            val x = tile%48
            val y = tile/48
            (edge(x+1)-edge(x))*(edge(y+1)-edge(y))
        }
        private val lonX = FloatArray(width) { sin((it+.5-width*.5)*2*PI/width).toFloat() }
        private val lonZ = FloatArray(width) { -cos((it+.5-width*.5)*2*PI/width).toFloat() }

        @Synchronized fun process(rgb: ByteArray, config: String): ByteArray {
            when(config) {
                "clear", "finish", "finish_caps" -> {
                    stereo?.let { pair ->
                        val result = if (config == "clear") ByteArray(0) else pair.finish(config == "finish_caps")
                        if (config == "clear" || result.isNotEmpty()) stereo = null
                        return result
                    }
                    // Check the actual pixels, not rounded tile percentages. A declined
                    // finish must leave the scan available for the next camera frame.
                    if (config == "finish_caps" && !PanoramaCaps.complete(output, depth, width)) {
                        return ByteArray(0)
                    }
                    val result = if (config == "clear") ByteArray(0) else output
                    origin = null
                    previous = null
                    exposure = null
                    depth = FloatArray(0)
                    output = ByteArray(0)
                    return result
                }
            }
            val cfg = JSONObject(config)
            val other = cfg.optJSONObject("right")
            if (other != null) {
                // A sweep has a fixed format. Never mix a leftover mono view
                // with a new pair, or substitute a single eye on frame loss.
                if (depth.isNotEmpty() || cfg.optInt("w") != other.optInt("w") ||
                    cfg.optInt("h") != other.optInt("h")) return ByteArray(0)
                val yaw = cfg.optDouble("yaw",Double.NaN).toFloat()
                if (!yaw.isFinite()) return ByteArray(0)
                val left = Lens(rgb,cfg,0,true)
                val right = Lens(rgb,other,rgb.size/2,true)
                val pair = stereo ?: StereoPanorama(width).also { stereo = it }
                return pair.add(left,right,yaw)
            }
            if (stereo != null) return ByteArray(0)
            val lens = Lens(rgb,cfg)
            val position = cfg.optJSONArray("eye_m")?.let { xyz ->
                FloatArray(3) { xyz.getDouble(it).toFloat() }.takeIf { it.all(Float::isFinite) }
            }
            val local = if (depth.isEmpty()) null else warp
            // With closely spaced views, the narrow moving cut works better
            // than freezing parts of thin edges on every small step.
            val last = previous
            val protect = position != null && last != null &&
                last[6]*lens.r[6]+last[7]*lens.r[7]+last[8]*lens.r[8] < .985f
            previous = lens.r
            if (depth.isEmpty()) {
                origin = position
                if (position != null) exposure = PanoramaExposure(width)
                depth = FloatArray(width*height)
                output = ByteArray(3*width*height)
                tileSize.copyInto(missing)
            } else {
                val start = origin
                if (start != null && position != null) {
                    local?.alignPosition(lens,output,depth,lonX,lonZ,
                        position[0]-start[0],position[1]-start[1],position[2]-start[2])
                }
                exposure?.connect(lens,output,depth,lonX,lonZ)
                PanoramaOverlap.align(lens,null,width,output,depth)
                local?.fit(lens,output,depth,lonX,lonZ)
                if (protect) local?.protect(lens,output,depth,lonX,lonZ)
            }
            // Bound each parallel by the camera's diagonal field of view.
            // For a unit ray, depth = horizontal*cos(longitude-heading) - r[7]*up.
            val dx = max(lens.cx,lens.w-1-lens.cx)/lens.fx
            val dy = max(lens.cy,lens.h-1-lens.cy)/lens.fy
            // Translation moves any unit ray by at most asin(|origin|).
            val shift = sqrt(lens.ox*lens.ox+lens.oy*lens.oy+lens.oz*lens.oz)
            val slope = sqrt(dx*dx+dy*dy)
            val minDepth = (sqrt(1f-shift*shift)-slope*shift)/sqrt(1f+slope*slope)-.001f
            val axis = hypot(lens.r[6],lens.r[8])
            val centre = (width*(atan2(-lens.r[6],lens.r[8])/(2*PI)+.5)).toInt()
            for (y in 0 until height) {
                val lat = (height*.5-y-.5)*PI/height
                val ry = sin(lat).toFloat()
                val length = cos(lat).toFloat()
                val row = y*width
                val tileRow = y*24/height*48
                val horizontal = length*axis
                val limit = minDepth+lens.r[7]*ry
                if (limit > horizontal) continue
                val half = if (limit <= -horizontal) width/2 else
                    ceil(acos((limit/horizontal).coerceIn(-1f,1f))*width/(2*PI)).toInt()+1
                val first = centre-half
                val end = min(first+width,centre+half+1)
                for (column in first until end) {
                    val x = when {
                        column < 0 -> column+width
                        column >= width -> column-width
                        else -> column
                    }
                    val i = row+x
                    if (lens.project(lonX[x]*length,ry,lonZ[x]*length)) {
                        val border = min(min(lens.u,lens.w-1-lens.u)/lens.w,
                            min(lens.v,lens.h-1-lens.v)/lens.h)
                        // A minimum border distance has a wide plateau above and
                        // below the equator. Prefer the central meridian even on
                        // those rows, with a short feather at the actual cut.
                        val score = lens.score()
                        if (border > .025f && score > depth[i]) {
                            // Protect the whole outline including its lower-scored side.
                            // Reapplying a per-pixel quality cutoff here slices through it.
                            if (protect && depth[i] > 0f && local?.keepPrevious(x,y) == true) continue
                            if (depth[i] == 0f) missing[tileRow+x*48/width]--
                            val mix = if (depth[i] == 0f) 1f else min(1f,(score-depth[i])*50)
                            local?.apply(lens,x,y)
                            lens.sample(output,3*i,mix)
                            exposure?.mark(i)
                            depth[i] = score
                        }
                    }
                }
            }
            return ByteArray(missing.size) { ((missing[it]*255+tileSize[it]-1)/tileSize[it]).toByte() }
        }
    }
}
