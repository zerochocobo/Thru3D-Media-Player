package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import kotlin.math.*

internal data class PhotoLook(
    val blur: Int = 0, val light: Int = 0, val skin: Int = 0,
    val x: Float = -.1f, val y: Float = -.1f,
    val format: String = "jpg", val keep: Boolean = true
) {
    val edited get() = blur + light + skin > 0
    val manual get() = x in 0f..1f && y in 0f..1f
    companion object {
        fun read(json: String): PhotoLook {
            val obj = JSONObject(json)
            fun level(name: String) = obj.optInt(name,0).coerceIn(0,3)
            return PhotoLook(level("blur"),level("light"),level("skin"),
                obj.optDouble("x",-1.0).toFloat(),obj.optDouble("y",-1.0).toFloat(),
                obj.optString("format","jpg").takeIf { it in listOf("jpg","heic","both") } ?: "jpg")
        }
    }
}

/** Working-resolution, rectified left/right guides. The full-size output is
 * always composited against the original sharp RGB, never against a thumbnail. */
internal class PortraitGuides(val left: ByteArray, val right: ByteArray, val masks: Array<FloatArray>?) {
    companion object {
        const val N = 512
        const val PIXELS = N*N

        fun reduce(pair: ByteArray, w: Int, h: Int, eye: Int): ByteArray {
            require(pair.size == w*h*6 && eye in 0..1)
            val small = ByteArray(PIXELS*3)
            for (y in 0 until N) for (x in 0 until N) {
                val x0 = x*w/N; val x1 = max(x0+1,(x+1)*w/N)
                val y0 = y*h/N; val y1 = max(y0+1,(y+1)*h/N)
                var r=0; var g=0; var b=0
                for (sy in y0 until y1) {
                    var at = (sy*2*w+eye*w+x0)*3
                    for (sx in x0 until x1) {
                        r+=pair[at++].toInt() and 255
                        g+=pair[at++].toInt() and 255
                        b+=pair[at++].toInt() and 255
                    }
                }
                val count=(x1-x0)*(y1-y0)
                val i=(y*N+x)*3
                small[i]=(r/count).toByte(); small[i+1]=(g/count).toByte(); small[i+2]=(b/count).toByte()
            }
            return small
        }

        // Separable box blur, clamped to a single eye at the seam.
        private fun smooth(src: FloatArray, radius: Int): FloatArray {
            val temp = FloatArray(PIXELS)
            val out = FloatArray(PIXELS)
            fun pass(a: FloatArray, b: FloatArray) {
                for (row in 0 until N) {
                    val first=row*N
                    var sum=0f
                    for (k in -radius..radius) sum+=a[first+max(0,k)]
                    for (j in 0 until N) {
                        b[j*N+row]=sum/(2*radius+1)
                        sum+=a[first+min(N-1,j+radius+1)]-a[first+max(0,j-radius)]
                    }
                }
            }
            pass(src,temp); pass(temp,out)
            return out
        }
    }

    // At each 8px grid point, compare horizontal patches on the same epipolar line.
    // Reject weak matches and interpolate the remaining disparity estimates.
    private val depth by lazy {
        val luma = listOf(left,right).map { a -> IntArray(PIXELS) { i ->
            ((a[3*i].toInt() and 255) + 2*(a[3*i+1].toInt() and 255) + (a[3*i+2].toInt() and 255))/4
        } }
        Array(2) { eye ->
            val a=luma[eye]; val b=luma[1-eye]
            val field=FloatArray(PIXELS); val weight=FloatArray(PIXELS)
            for (y in 5 until N-5 step 8) for (x in 5 until N-5 step 8) {
                val i=y*N+x
                var best=Int.MAX_VALUE; var second=Int.MAX_VALUE; var shift=0
                for (d in 0..min(88, if (eye==0) x-4 else N-5-x)) {
                    val offset=if (eye==0) -d else d
                    var cost=0
                    for (dy in -4..4 step 2) for (dx in -4..4 step 2) {
                        val p=i+dy*N+dx
                        cost+=abs(a[p]-b[p+offset])
                    }
                    if (cost<best) { second=best; best=cost; shift=d }
                    else if (cost<second) second=cost
                }
                if (second==Int.MAX_VALUE || best>600 || second-best<max(8,best/12)) continue
                for (dy in -3..3) for (dx in -3..3) {
                    val p=i+dy*N+dx
                    field[p]=shift.toFloat(); weight[p]=1f
                }
            }
            val den=smooth(weight,10)
            val num=smooth(field,10)
            FloatArray(PIXELS) { if (den[it]>.025f) num[it]/den[it] else -1f }
        }
    }

    private fun subject(look: PhotoLook, eye: Int): FloatArray {
        val mask=masks?.get(eye)
        if (!look.manual && mask != null) return mask
        val x=(look.x.coerceIn(0f,1f)*(N-1)).roundToInt()
        val y=(look.y.coerceIn(0f,1f)*(N-1)).roundToInt()
        val picked=if (look.manual) y*N+x else PIXELS/2+N/2
        val prior=masks?.get(0)?.get(picked)
        val anchor=depth[0][picked]
        if (anchor<0) {
            if (mask != null && prior != null) return if (prior>.5f) mask else FloatArray(PIXELS) { 1f-mask[it] }
            throw IllegalStateException("focus")
        }
        val d=depth[eye]
        val selection=FloatArray(PIXELS) { i ->
            val near=if (d[i]<0) .5f else (1.3f-abs(d[i]-anchor)/max(4f,anchor*.3f)).coerceIn(0f,1f)
            when {
                mask==null || prior==null -> near
                prior<.35f -> near*(1f-mask[i])
                else -> mask[i]*(if (d[i]<0) 1f else near)
            }
        }
        return smooth(selection,3)
    }

    /** A normalized blur excludes the selected subject from the background
     * samples so bright faces do not bleed into the outline. */
    fun render(pair: ByteArray, w: Int, h: Int, look: PhotoLook, preview: Boolean): ByteArray {
        if (!look.edited) return if (preview) left else pair
        if (masks==null && (!look.manual || look.light+look.skin>0)) error("person")
        val width=if (preview) N else w
        val height=if (preview) N else h
        val stride=if (preview) N else 2*w
        val src=if (preview) left else pair
        val out=ByteArray(src.size)
        for (eye in 0..(if (preview) 0 else 1)) {
            val small=if (eye==0) left else right
            val alpha=subject(look,eye)
            val person=masks?.get(eye)
            val blur=if (look.blur==0) null else {
                val r=look.blur*3
                val weight=FloatArray(PIXELS) { (1f-alpha[it]).pow(2) }
                fun soft(a: FloatArray) = smooth(smooth(a,r),r)
                val den=soft(weight)
                Array(3) { c ->
                    val num=soft(FloatArray(PIXELS) { weight[it]*(small[it*3+c].toInt() and 255) })
                    FloatArray(PIXELS) { if (den[it]>.015f) num[it]/den[it] else (small[it*3+c].toInt() and 255).toFloat() }
                }
            }
            val clean=if (look.skin==0) null else Array(3) { c ->
                smooth(FloatArray(PIXELS) { (small[it*3+c].toInt() and 255).toFloat() },2)
            }
            for (y in 0 until height) {
                val v=((y+.5f)*N/height-.5f).coerceIn(0f,N-1.001f)
                val iy=v.toInt(); val fy=v-iy
                for (x in 0 until width) {
                    val u=((x+.5f)*N/width-.5f).coerceIn(0f,N-1.001f)
                    val ix=u.toInt(); val fx=u-ix
                    val j=iy*N+ix
                    val i=(y*stride+eye*width+x)*3
                    val foreground=sample(alpha,j,fx,fy).coerceIn(0f,1f)
                    val human=if (person!=null) sample(person,j,fx,fy).coerceIn(0f,1f) else 0f
                    val r=(src[i].toInt() and 255).toFloat()
                    val g=(src[i+1].toInt() and 255).toFloat()
                    val b=(src[i+2].toInt() and 255).toFloat()
                    val skin=human*((r-b-3)/20f).coerceIn(0f,1f)*((r-g+4)/12f).coerceIn(0f,1f)*
                        ((g-b+10)/18f).coerceIn(0f,1f)*((125f-r+b)/38f).coerceIn(0f,1f)
                    val diff=if(clean!=null) abs(g-sample(clean[1],j,fx,fy)) else 0f
                    val soften=skin*look.skin*.22f*(1f-diff/24f).coerceIn(0f,1f)
                    val lift=human*look.light*.13f+skin*look.skin*.025f
                    for (c in 0..2) {
                        var value=(src[i+c].toInt() and 255).toFloat()
                        if (clean!=null) value+=(sample(clean[c],j,fx,fy)-value)*soften
                        value+=lift*value*(1f-value/255f)
                        if (blur!=null) value+=(sample(blur[c],j,fx,fy)-value)*(1f-foreground)
                        out[i+c]=value.roundToInt().coerceIn(0,255).toByte()
                    }
                }
            }
        }
        return out
    }

    private fun sample(a: FloatArray,i: Int,x: Float,y: Float): Float =
        (a[i]*(1-x)+a[i+1]*x)*(1-y)+(a[i+N]*(1-x)+a[i+N+1]*x)*y
}
