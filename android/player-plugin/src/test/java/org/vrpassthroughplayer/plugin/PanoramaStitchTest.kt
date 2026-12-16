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
    private var sway = 1.0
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
        val lateral = if (shake) sway*.013*sin(frame*.96) else 0.0
        val vertical = if (shake) sway*.009*sin(frame*.87) else 0.0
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
                    val above = if (abs(dy) > .02*sway) dy > 0 else {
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
            if (!pair && shake) {
                val x0 = sway*.013*sin(frame*.96)-.06332*.5
                cfg.put("eye_m",JSONArray(doubleArrayOf(
                    cos(yaw)*x0+sin(yaw)*.125,sway*.009*sin(frame*.87),sin(yaw)*x0-cos(yaw)*.125)))
            }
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

    @Test fun monoKeepsTheRailContinuousWhenTheCameraMovesSeveralCentimetres() {
        n = 1280
        w = 3072
        range = 1.25
        halfLamp = .06
        sway = 3.0
        val out = sweep(false,true)
        fun pixel(x: Int, y: Int, channel: Int) =
            out[3*((w/4+y)*w+(x+w)%w)+channel].toInt() and 255
        val rail = IntArray(w) { x -> (-48..48).first { pixel(x,it,2)<125 } }
        val steps = IntArray(w) { abs(rail[it]-rail[(it+w-1)%w]) }
        val breaks = steps.count { it >= 5 }
        val split = (-110..110).sumOf { y ->
            abs((0 until w).count { pixel(it,y,1)>130 && pixel(it-1,y,1)<=130 } - 36)
        }
        println("mono sway breaks=$breaks peak=${steps.max()} total=${steps.sum()} split=$split")
        assertTrue("large jumps: $breaks",breaks <= 5)
        assertTrue("worst jump: ${steps.max()}",steps.max() <= 8)
        assertTrue("total drift: ${steps.sum()}",steps.sum() <= 125)
        assertTrue("split lights: $split",split < 60)
    }

    @Test fun monoMatchesNearAndFarEdgesAcrossTheSameSeam() {
        n = 640
        w = 3072
        // Two horizontal bands on concentric walls. A 4 cm height change
        // moves the near one five times as far as the distant one.
        val sphere = ToolboxPixels.Sphere(w)
        for (frame in 0..1) {
            val rgb = ByteArray(n*n*3)
            for (y in 0 until n) for (x in 0 until n) {
                val slope = (n*.5-y-.5)/hypot(f,x+.5-n*.5)
                val near = abs(slope+.22+.04*frame/.8) < .035
                val far = abs(slope-.22+.04*frame/4) < .035
                val i = 3*(y*n+x)
                rgb.fill(if (near || far) 45 else 115,i,i+3)
            }
            sphere.process(rgb,camera(Math.toRadians(20.0*frame),0.0).toString())
        }
        val picture = sphere.process(ByteArray(0),"finish")
        for (side in listOf(-1,1)) {
            val edge = (28..145).map { x ->
                (65..150).first { y ->
                    (picture[3*((w/4+side*y)*w+w/2+x)].toInt() and 255) < 80
                }
            }
            val peak = edge.zipWithNext { a,b -> abs(a-b) }.max()
            println("dual range side=$side peak=$peak")
            assertTrue("discontinuity at depth boundary: $peak",peak <= 3)
        }
    }

    @Test fun monoPreservesPostWidthsAcrossTheBackSeam() {
        n = 640
        w = 3072
        val sphere = ToolboxPixels.Sphere(w)
        for (frame in 0..1) {
            val rgb = ByteArray(n*n*3)
            val yaw = Math.toRadians(20.0*frame-10.0)
            for (x in 0 until n) {
                val ray = atan((x+.5-n*.5)/f)
                fun post(distance: Double) = abs(yaw+ray+asin(.04*frame*cos(ray)/distance)) < .032
                val far = post(4.0)
                val near = post(.8)
                for (y in 0 until n) {
                    val inside = if (y < n/2) far else near
                    val i = 3*(y*n+x)
                    rgb.fill(if (inside) 45 else 115,i,i+3)
                }
            }
            sphere.process(rgb,camera(PI+yaw,0.0).toString())
        }
        val picture = sphere.process(ByteArray(0),"finish")
        for (y in listOf(w/4-110,w/4+110)) {
            val post = (-60..60).filter { (picture[3*(y*w+(it+w)%w)].toInt() and 255)<80 }
            assertTrue("post visible",post.isNotEmpty())
            println("post count=${post.size} span=${post.last()-post.first()+1}")
            assertEquals("one continuous post",post.size,post.last()-post.first()+1)
            assertTrue("post width: ${post.size}", post.size in 27..35)
        }
    }

    // A ceiling light in front of a wall with a contrasting cornice. The
    // camera looks up during a second pass and the optical centre moves.
    @Test fun raisedCameraKeepsCeilingLightAndWallTrimIntact() {
        n = 800
        w = 3072
        val sphere = ToolboxPixels.Sphere(w)
        for (pass in 0..1) {
            val yaw = Math.toRadians(if (pass == 0) -18.0 else 18.0)
            val tilt = Math.toRadians(if (pass == 0) 6.0 else 16.0)
            val tx = pass*.28
            val ty = pass*.085
            val tz = pass*.07
            val cfg = camera(yaw,tilt).put("eye_m",JSONArray(doubleArrayOf(tx,ty,tz)))
            val rgb = ByteArray(n*n*3)
            for (y in 0 until n) {
                val v = (n*.5-y-.5)/f
                val up = v*cos(tilt)+sin(tilt)
                val forward = cos(tilt)-v*sin(tilt)
                for (x in 0 until n) {
                    val u = (x+.5-n*.5)/f
                    val dx = cos(yaw)*u+sin(yaw)*forward
                    val dz = cos(yaw)*forward-sin(yaw)*u
                    val wallX = tx+dx*(3.1+tz)/dz
                    val wallY = ty+up*(3.1+tz)/dz
                    val lightX = tx+dx*(1.8+tz)/dz
                    val lightY = ty+up*(1.8+tz)/dz
                    val value = when {
                        hypot(lightX,lightY-1.25) < .25 -> 250
                        wallY in 1.19..1.29 -> 42
                        wallY > 1.29 -> 144
                        abs(wallX-.7) < .045 || abs(wallX+.6)<.05 -> 57
                        else -> 108
                    }
                    val i = (y*n+x)*3
                    rgb.fill((value+pass*15).coerceAtMost(255).toByte(),i,i+3)
                }
            }
            sphere.process(rgb,cfg.toString())
        }
        val rgb = sphere.process(ByteArray(0),"finish")
        fun pixel(x: Int, y: Int) = rgb[3*((w/4-y)*w+w/2+x)].toInt() and 255
        val trim = (-70..70).map { x -> (135..208).firstOrNull { pixel(x,it)<80 } ?: 0 }
        val lamp = (-48..48).map { x -> (211..375).filter { pixel(x,it)>210 } }
        val jump = trim.zipWithNext { a,b -> abs(a-b) }.max()
        val missing = lamp.count { it.isEmpty() }
        val bottom = lamp.map { it.firstOrNull() ?: 0 }
        val split = bottom.zipWithNext { a,b -> abs(a-b) }.max()
        val band = (-60..60).map { pixel(it,85) }.let { it.max()-it.min() }
        println("room trim=$jump split=$split missing=$missing exposure=$band")
        assertTrue("broken light: $missing, $split",missing == 0 && split <= 5)
        assertTrue("broken trim: $jump",jump <= 4)
        assertTrue("wall exposure: $band",band <= 5)
    }

    @Test fun nodAtEveryHeadingKeepsTheCeilingAndFloorAligned() {
        verifyRoom((0 until 12).flatMap { i ->
            listOf(0,22,44,66,44,22,0,-22,-44,-66,-44,-22).map { i to it }
        })
    }

    @Test fun reverseUpperPassAndRevisitSkippedHeadings() {
        val level = (0..11).filter { it !in 4..6 }.map { it to 0 }
        val above = (11 downTo 0).map { it to 54 }
        val below = (0..11).map { it to -54 }
        val revisit = listOf(6,5,4,5,6).map { it to 0 }
        verifyRoom(level+above+below+revisit)
    }

    private fun verifyRoom(views: List<Pair<Int,Int>>) {
        n = 384
        w = 1536
        val sphere = ToolboxPixels.Sphere(w)
        // Turn at the neck, including a small sway of the body. The camera
        // travels on an arc as the wearer looks from floor to ceiling and back.
        var previous = ByteArray(48*24) { -1 }
        for ((i,degrees) in views) {
            val yaw = Math.toRadians(i*30.0)
            val tilt = Math.toRadians(degrees.toDouble())
            val reach = .19*cos(tilt)-.10*sin(tilt)
            val tx = reach*sin(yaw)+.11*sin(3*yaw)
            val ty = .19*sin(tilt)+.10*cos(tilt)+.04*cos(2*yaw)
            val tz = -reach*cos(yaw)+.10*cos(3*yaw)
            val cfg = camera(yaw,tilt).put("eye_m",JSONArray(doubleArrayOf(tx,ty,tz)))
            val rgb = ByteArray(n*n*3)
            val exposure = (16*sin(tilt*1.5)+8*cos(yaw)).roundToInt()
            for (y in 0 until n) {
                val v = (n*.5-y-.5)/f
                val up = v*cos(tilt)+sin(tilt)
                val forward = cos(tilt)-v*sin(tilt)
                for (x in 0 until n) {
                    val u = (x+.5-n*.5)/f
                    val dx = cos(yaw)*u+sin(yaw)*forward
                    val dz = sin(yaw)*u-cos(yaw)*forward
                    val dot = tx*dx+tz*dz
                    val rr = dx*dx+dz*dz
                    val t = (sqrt(dot*dot+rr*(2.8*2.8-tx*tx-tz*tz))-dot)/rr
                    val h = ty+t*up
                    val value = when {
                        h in 1.34..1.49 || h in -1.35..-1.20 -> 42
                        h > 1.49 -> 150
                        h < -1.35 -> 90
                        else -> 118
                    }
                    val k = 3*(y*n+x)
                    rgb.fill((value+exposure).toByte(),k,k+3)
                }
            }
            val grid = sphere.process(rgb,cfg.toString())
            assertTrue("coverage regressed",grid.indices.all { (grid[it].toInt() and 255) <= (previous[it].toInt() and 255) })
            previous = grid
        }
        val rgb = sphere.process(ByteArray(0),"finish")
        for (side in listOf(-1,1)) {
            fun pixel(x: Int, y: Int) = rgb[3*((w/4+side*y)*w+x)].toInt() and 255
            val edge = IntArray(w) { x -> (45..184).firstOrNull { pixel(x,it)<75 } ?: 0 }
            val jumps = IntArray(w) { abs(edge[it]-edge[(it+w-1)%w]) }
            val broken = jumps.count { it >= 4 }
            val missing = edge.count { it==0 }
            val bands = IntArray(w) { pixel(it,30) }
            val band = bands.max()-bands.min()
            println("nod side=$side missing=$missing broken=$broken peak=${jumps.max()} exposure=$band")
            if (missing > 0) {
                val x = edge.indexOf(0)
                println("first gap x=$x nearest intensity=${(45..184).minOf { pixel(x,it) }}")
            }
            assertTrue("missing $missing, breaks $broken",missing==0 && broken <= 4)
            assertTrue("abrupt edge: ${jumps.max()}",jumps.max() <= 6)
            assertTrue("uneven wall: $band",band <= 12)
        }
    }

    @Test fun reversingToFillAHoleKeepsAnAlreadyCapturedPost() {
        n = 512
        w = 1536
        val sphere = ToolboxPixels.Sphere(w)
        // Capture one post, leave a gap, then approach from the far side.
        // The close post moves relative to a much more distant doorway.
        fun add(degrees: Double, tx: Double): ByteArray {
            val yaw = Math.toRadians(degrees)
            val cfg = camera(yaw,0.0).put("eye_m",JSONArray(doubleArrayOf(tx,0.0,0.0)))
            val rgb = ByteArray(n*n*3)
            for (x in 0 until n) {
                val ray = yaw+atan((x+.5-n*.5)/f)
                val near = abs(ray+asin(tx*cos(ray)/.85)-.28) < .048
                val far = abs(ray+asin(tx*cos(ray)/4)-.46) < .032
                val value = when {
                    near -> 240
                    far -> 53
                    else -> 120
                }
                for (y in 0 until n) {
                    val k = 3*(y*n+x)
                    rgb.fill(value.toByte(),k,k+3)
                }
            }
            return sphere.process(rgb,cfg.toString())
        }
        add(0.0,0.0)
        val before = add(104.0,.02)
        val gap = 12*48+31
        assertTrue("initial gap",(before[gap].toInt() and 255)>0)
        add(76.0,.09)
        val after = add(32.0,.16)
        assertEquals("gap filled",0,after[gap].toInt())
        add(15.0,.16)
        add(32.0,.16)
        add(15.0,.16)
        val rgb = sphere.process(ByteArray(0),"finish")
        val post = (-30..100).filter { (rgb[3*(w*w/4+w/2+it)].toInt() and 255)>195 }
        println("return post width=${post.size}")
        assertTrue("one post",post.isNotEmpty() && post.last()-post.first()+1 == post.size)
        assertTrue("width and position",post.size in 20..27 && abs(post.average()-68)<5)
    }

    @Test fun monoCoverageMatchesFullProjectionAcrossWrapAndPoles() {
        w = 384
        val sphere = ToolboxPixels.Sphere(w)
        val rgb = ByteArray(n*n*3) { 85 }
        val seen = BooleanArray(w*w/2)
        val views = listOf(179 to 0, -168 to 17, 85 to 63, 0 to 90, -60 to -90, 27 to -54)
        for ((yaw,tilt) in views+views.reversed()) {
            val cfg = camera(Math.toRadians(yaw.toDouble()),Math.toRadians(tilt.toDouble()))
                .put("cx",n*.4).put("cy",n*.55)
            val lens = ToolboxPixels.Lens(rgb,cfg)
            val missing = IntArray(48*24)
            for (y in 0 until w/2) {
                val lat = (.5-(y+.5)*2/w)*PI
                val r = cos(lat).toFloat()
                for (x in 0 until w) {
                    val lon = ((x+.5)/w-.5)*2*PI
                    if (lens.project(r*sin(lon).toFloat(),sin(lat).toFloat(),-r*cos(lon).toFloat())) {
                        val margin = min(min(lens.u,n-1-lens.u),min(lens.v,n-1-lens.v))/n
                        if (margin > .025f) seen[y*w+x] = true
                    }
                    if (!seen[y*w+x]) missing[y/8*48+x/8]++
                }
            }
            val expected = ByteArray(missing.size) { ((missing[it]*255+63)/64).toByte() }
            assertArrayEquals("yaw=$yaw tilt=$tilt",expected,sphere.process(rgb,cfg.toString()))
        }
        val out = sphere.process(ByteArray(0),"finish")
        assertTrue(seen.indices.all { (out[3*it].toInt()==85) == seen[it] })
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
