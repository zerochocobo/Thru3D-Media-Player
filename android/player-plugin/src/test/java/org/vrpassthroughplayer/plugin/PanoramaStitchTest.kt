package org.vrpassthroughplayer.plugin

import kotlin.math.*
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** A camera turning about the neck, not about its entrance pupil. No captured data. */
class PanoramaStitchTest {
    private var n = 240
    private val f get() = n * 868.0 / 1280
    private var w = 960
    private var range = 1.15
    private var halfLamp = .085
    private val pitch = Math.toRadians(-11.2)

    private fun camera(turn: Double, tilt: Double): JSONObject {
        val s = sin(turn)
        val c = cos(turn)
        val a = sin(tilt)
        val b = cos(tilt)
        return JSONObject().put("w",n).put("h",n).put("fx",f).put("fy",f)
            .put("cx",(n-1)*.5).put("cy",(n-1)*.5)
            .put("r",JSONArray(doubleArrayOf(c,0.0,s, -s*a,b,c*a, -s*b,-a,c*b)))
    }

    // Three independent test channels. Grey paint shows exposure bands,
    // the thin lights show split edges and the rail shows vertical drift.
    private fun view(frame: Int, pair: Boolean, shake: Boolean, bytes: ByteArray) {
        val yaw = Math.toRadians(frame*5.0)
        val tilt = pitch + .018*sin(4*yaw)
        val exposure = if (shake) (13*sin(frame*1.68)).roundToInt() else 0
        val lateral = if (shake) .013*sin(frame*.96) else 0.0
        val vertical = if (shake) .009*sin(frame*.87) else 0.0
        for (side in 0..(if (pair) 1 else 0)) {
            val x0 = lateral + .06332*(side-.5)
            val z0 = if (shake) .125 else 0.0
            // Intersect the camera plane with each edge of the cylindrical
            // room's 10° light pattern once, instead of tracing 1.6M rays.
            val slopes = DoubleArray(28) { i ->
                val a = Math.toRadians((i/2-6+if (i%2 == 0) -halfLamp else halfLamp)*10.0 - frame%2*5)
                (range*sin(a)-x0)/(range*cos(a)-z0)
            }
            val edge = IntArray(slopes.size)
            for (y in 0 until n) {
                val v = (n*.5-y-.5)/f
                val dy = v*cos(tilt)+sin(tilt)
                val dz = cos(tilt)-v*sin(tilt)
                for (i in edge.indices) edge[i] = ceil(n*.5-.5+slopes[i]*dz*f).toInt()
                var next = 0
                for (x in 0 until n) {
                    while (next < edge.size && x >= edge[next]) ++next
                    val above = if (abs(dy) > .02) dy > 0 else {
                        val dx = (x+.5-n*.5)/f
                        val scale = 1.0/sqrt(dx*dx+dz*dz)
                        val vx = dx*scale
                        val vz = dz*scale
                        val cross = x0*vz-z0*vx
                        val distance = sqrt(range*range-cross*cross) - (x0*vx+z0*vz)
                        vertical+dy*scale*distance > 0
                    }
                    val k = 3*((side*n+y)*n+x)
                    bytes[k] = (120+exposure).toByte()
                    bytes[k+1] = (if (next%2 == 1) 219+exposure else 44+exposure).toByte()
                    bytes[k+2] = (if (above) 220+exposure else 30+exposure).toByte()
                }
            }
        }
    }

    private fun sweep(pair: Boolean, shake: Boolean): ByteArray {
        val sphere = ToolboxPixels.Sphere(w)
        val bytes = ByteArray(n*n*(if (pair) 6 else 3))
        for (frame in 0 until 72) {
            val yaw = Math.toRadians(5.0*frame)
            val rotation = yaw + if (shake) .005*sin(1.7*frame) else 0.0
            val tilt = pitch+.018*sin(4*yaw) + if (shake) .005*sin(1.11*frame) else 0.0
            val cfg = camera(rotation,tilt)
            if (pair) cfg.put("yaw",rotation).put("right",camera(rotation,tilt))
            view(frame,pair,shake,bytes)
            sphere.process(bytes,cfg.toString())
        }
        return sphere.process(ByteArray(0),"finish_caps").also { assertTrue(it.isNotEmpty()) }
    }

    @Test fun lightEdgesAndExposureStayContinuousDuringAHandheldTurn() = verifySweep(23,12,52,47,3000)

    @Test fun questScaleThinLightsStaySeparateInBothEyesAndMono() {
        n = 1280
        w = 3072
        range = 1.25
        halfLamp = .06
        verifySweep(110,40,125,0,18000)
    }

    private fun verifySweep(rows: Int, span: Int, maxJumps: Int, maxSplit: Int, maxMixed: Int) {
        for (pair in listOf(false,true)) {
            val out = sweep(pair,true)
            for (eye in 0..(if (pair) 1 else 0)) {
                fun pixel(x:Int,y:Int,c:Int) = out[((w/4+eye*w/2+y)*w+(x+w)%w)*3+c].toInt() and 255
                val bands = (0 until w).sumOf { abs(pixel(it,0,0)-pixel(it-1,0,0)) }
                val rail = IntArray(w) { x -> (-span..span).first { pixel(x,it,2)<125 } }
                val jumps = rail.indices.sumOf { abs(rail[it]-rail[(it+w-1)%w]) }
                val lights = (-rows..rows).map { y -> (0 until w).count { pixel(it,y,1)>130 && pixel(it-1,y,1)<=130 } }
                val split = lights.sumOf { abs(it-36) }
                val mixed = (-rows..rows).sumOf { y -> (0 until w).count { pixel(it,y,1) in 76..187 } }
                println("stitch pair=$pair eye=$eye bands=$bands jumps=$jumps split=$split mixed=$mixed")
                assertTrue("exposure bands: $bands",bands < 160)
                assertTrue("rail jumps: $jumps",jumps < maxJumps)
                // A lamp is less than five pixels wide at 960. Allow one
                // edge per row on average there, none at capture resolution.
                assertTrue("split lights: $split",split <= maxSplit)
                assertTrue("feather width: $mixed",mixed < maxMixed)
            }
        }
    }

    @Test fun steadySweepKeepsOneCopyOfEachLampAtTheBackSeamToo() {
        val out = sweep(true,false)
        for (eye in 0..1) {
            val y = w/4+eye*w/2
            fun lamp(x: Int) = (out[(y*w+(x+w)%w)*3+1].toInt() and 255) > 130
            assertEquals(36,(0 until w).count { lamp(it) && !lamp(it-1) })
            assertTrue((-10..10).any { lamp(it) })
        }
    }
}
