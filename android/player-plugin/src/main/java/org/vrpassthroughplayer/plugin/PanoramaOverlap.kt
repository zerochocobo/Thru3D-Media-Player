package org.vrpassthroughplayer.plugin

import kotlin.math.*

/** Estimate small residual camera motion after pose reprojection. Match the
 * incoming central strip to the already captured overlap. Both eyes get the
 * same angular correction: independent alignment would remove disparity. */
internal object PanoramaOverlap {
    private const val LIMIT = 1400
    private const val MAX_LIGHT = 26

    fun align(lens: ToolboxPixels.Lens, right: ToolboxPixels.Lens?, width: Int,
              output: ByteArray, quality: FloatArray) {
        val height = width/2
        if (right != null && (right.bytes !== lens.bytes || lens.bytes.size != 6*lens.w*lens.h)) return
        val heading = atan2(-lens.r[6],lens.r[8])
        val centre = (width*(heading/(2*PI)+.5)).toInt()
        val stride = max(1,width/300)
        val span = width/36
        val capacity = if (right == null) LIMIT else LIMIT * 2
        val us = FloatArray(capacity)
        val vs = FloatArray(capacity)
        val ref = IntArray(capacity)
        val hist = IntArray(511)
        var count = 0
        fun collect(eye: ToolboxPixels.Lens, x: Float, y: Float, z: Float, index: Int) {
            if (!eye.project(x,y,z)) return
            val u = eye.u
            val v = eye.v
            val marginX = eye.fx*.021f+1
            val marginY = eye.fy*.021f+1
            if (u < marginX || v < marginY || u > eye.w-1-marginX || v > eye.h-1-marginY) return
            val offset = if (eye === lens) 0 else eye.w*eye.h
            val target = luma(output,3*index)
            val source = luma(lens.bytes,3*(offset+v.roundToInt()*lens.w+u.roundToInt()))
            hist[255+target-source]++
            us[count] = u
            vs[count] = v+offset/lens.w
            ref[count++] = 3*index
        }
        // Sparse samples, independent of camera resolution. Do not attempt
        // registration at a pole or against an unobserved patch of the sphere.
        for (row in height/4 until height*3/4 step stride) {
            for (column in centre-span..centre+span step stride) {
                val x = (column+width+(row/stride*17)%stride)%width
                val y = row+((column+width)/stride*13)%stride
                val i = y*width+x
                if (quality[i] <= 0f) continue
                val angle = 2*PI*((x+.5)/width-.5)
                val elevation = PI*(.5-(y+.5)/height)
                val ry = sin(elevation).toFloat()
                val scale = cos(elevation).toFloat()
                val rx = scale*sin(angle).toFloat()
                val rz = -scale*cos(angle).toFloat()
                collect(lens,rx,ry,rz,i)
                if (right != null) collect(right,rx,ry,rz,i+width*height)
                if (count >= capacity-1) break
            }
            if (count >= capacity-1) break
        }
        if (count < 96) return
        var median = 0
        var sum = 0
        while (median < 510 && sum+hist[median] < (count+1)/2) sum += hist[median++]
        val light = median-255
        if (abs(light) > MAX_LIGHT) return
        // Bounded, slightly damped exposure matching avoids accumulating
        // brightness drift during a sweep. Never cross a large lighting change.
        val gain = (light*.94f).roundToInt()
        lens.brightness = gain
        if (right != null) right.brightness = gain

        // A clipped objective rejects moving objects. A small penalty keeps
        // the tracked pose on featureless walls and limits drift around a turn.
        val eyeBytes = width*height*3
        fun loss(dx: Float, dy: Float): Float {
            var error = 0
            for (i in 0 until count) {
                val eye = if (right != null && ref[i] >= eyeBytes) right else lens
                val k = 3*((vs[i]+dy*eye.fy).roundToInt()*lens.w+(us[i]+dx*eye.fx).roundToInt())
                var diff = 0
                for (c in 0..2) {
                    val delta = (lens.bytes[k+c].toInt() and 255)+light-(output[ref[i]+c].toInt() and 255)
                    diff = max(diff,abs(delta))
                }
                error += min(90,diff)
            }
            return error.toFloat()/count + 45f*(abs(dx)+abs(dy))
        }
        var u = 0f
        var v = 0f
        var best = loss(0f,0f)
        if (best < .7f) return
        if (best > 46f) {
            lens.brightness = 0
            if (right != null) right.brightness = 0
            return
        }
        // Stereo cuts follow measured baseline azimuth. Shifting successive
        // slits sideways, even by the same amount for both eyes, can cause
        // a near edge to be included twice or skipped by one eye. Correct
        // elevation only; preserve the measured longitude and disparity.
        val across = if (right == null) 2 else 0
        for (scale in floatArrayOf(.006f,.002f,.0007f)) {
            val x0 = u
            val y0 = v
            for (j in -2..2) for (i in -across..across) {
                if (i == 0 && j == 0) continue
                val dx = x0+i*scale
                val dy = y0+j*scale
                val score = loss(dx,dy)
                if (score < best) {
                    best = score
                    u = dx
                    v = dy
                }
            }
        }
        lens.du = u*lens.fx
        lens.dv = v*lens.fy
        if (right != null) {
            right.du = u*right.fx
            right.dv = v*right.fy
        }
    }

    private fun luma(rgb: ByteArray, k: Int) = ((rgb[k].toInt() and 255)+
        (rgb[k+1].toInt() and 255)*2+(rgb[k+2].toInt() and 255))/4
}
