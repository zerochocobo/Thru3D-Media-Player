package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

class SpatialPhotoTest {
    @Test fun pendingPhotosSurviveClosingTheEditorAndReopeningTheCamera() {
        val writes=mutableListOf<Pair<Boolean,ByteArray>>()
        val roll=PhotoRoll({ error("no preview") },{ _,_-> error("no effects") }) {
            name,bytes,_,_,heic,_,_ -> writes.add(heic to bytes); name
        }
        val work=mutableListOf<Runnable>()
        val pending=java.util.concurrent.atomic.AtomicInteger()
        val recent=mutableListOf<PhotoRoll.Entry>()
        fun session()=PhotoSession({ work.add(it) },roll,pending,recent)
        var camera=session()
        fun poll(raw: ByteArray) = JSONObject(camera.poll(JSONObject().put("eye_width",64)
            .put("eye_height",64),true) { raw })
        val limit=poll(ByteArray(0)).getInt("limit")
        assertEquals(0,work.size)
        val shots=List(limit) { i -> ByteArray(64*64*6) { i.toByte() } }
        shots.forEachIndexed { index, frame ->
            assertTrue(camera.shoot(if (index==0) """{"format":"both"}""" else "{}"))
            assertFalse(camera.shoot("{}"))
            assertTrue(poll(ByteArray(0)).getBoolean("exposing"))
            assertEquals(index+1,poll(frame).getInt("accepted"))
        }
        assertTrue(writes.isEmpty())
        assertFalse(camera.shoot("{}"))
        camera.edit(-1,"")
        camera=session()
        assertEquals(limit,poll(ByteArray(0)).getInt("pending"))
        assertFalse(camera.shoot("{}"))
        work.forEach { it.run() }
        assertEquals(limit,poll(ByteArray(0)).getInt("recent"))
        assertEquals(0,pending.get())
        assertTrue(camera.shoot("{}"))
        assertEquals(limit+1,writes.size)
        assertFalse(writes[0].first)
        assertTrue(writes[1].first)
        assertSame(shots[0],writes[0].second)
        for (i in shots.indices) assertSame(shots[i],writes[i+1].second)
    }

    @Test fun failedCodecOrPortraitStillPublishesOneJpg() {
        val writes=mutableListOf<String>()
        val lens=PhotoRoll.Lens(512,512,355.0,.064)
        val raw=ByteArray(512*512*6)
        val roll=PhotoRoll({ error("unused") },{ _,_-> null }) { name,bytes,_,_,heic,_,_ ->
            if (heic) error("encoder unavailable")
            assertSame(raw,bytes)
            writes.add(name)
            name
        }
        for (format in listOf("both","heic","jpg")) {
            writes.clear()
            val warnings=mutableListOf<String>()
            val entry=roll.save(roll.Editor(raw,lens),PhotoLook(blur=2,format=format)) { warnings.add(it) }
            assertEquals(listOf(entry.uri),writes)
            assertEquals(entry.display.uri,entry.uri)
            assertTrue(entry.display.name.endsWith("_Flat_FullSBS.jpg"))
            assertNull(entry.extraHeic)
            assertTrue("original" in warnings)
            assertEquals(format!="jpg","jpg" in warnings)
        }
    }

    @Test fun finderShowsTheSavedLeftEyeAndBothPublishedFiles() {
        val work=mutableListOf<Runnable>()
        val recent=mutableListOf<PhotoRoll.Entry>()
        val roll=PhotoRoll({error("must not reopen the file")},{ _,_ -> null }) {
            name,_,_,_,_,_,_ -> "content://test/$name"
        }
        val camera=PhotoSession({work.add(it)},roll,java.util.concurrent.atomic.AtomicInteger(),recent)
        val status=JSONObject().put("eye_width",64).put("eye_height",32)
        fun poll(value: Int)=JSONObject(camera.poll(status,true) {
            ByteArray(64*32*6) { if (it%(64*6)<64*3) value.toByte() else 0 }
        })
        assertTrue(camera.shoot("""{"format":"both"}"""))
        assertFalse(poll(42).has("latest"))
        work.removeAt(0).run()
        val latest=poll(0).getJSONObject("latest")
        assertTrue(latest.getString("name").endsWith(".jpg"))
        val heic=latest.getJSONObject("heic")
        assertTrue(heic.getString("name").endsWith(".heic"))
        assertEquals("content://test/"+heic.getString("name"),heic.getString("path"))
        camera.loadFolder { listOf(PhotoRoll.Output(heic.getString("path"),heic.getString("name")),
            PhotoRoll.Output("content://test/previous","Thru3D-previous.heic")) }
        work.removeAt(0).run()
        val files = JSONArray(camera.files())
        assertEquals(3,files.length())
        assertEquals(latest.getString("path"),files.getJSONObject(0).getString("uri"))
        assertEquals(heic.getString("path"),files.getJSONObject(1).getString("uri"))
        assertEquals("content://test/previous",files.getJSONObject(2).getString("uri"))
        assertTrue(MediaKinds.listedFileName(heic.getString("name")))
        assertEquals("image",MediaKinds.fileNameKind(heic.getString("name")))
        assertEquals(2.0,latest.getDouble("aspect"),0.0)
        assertTrue(camera.shoot("""{"format":"heic"}"""))
        poll(71)
        work.removeAt(0).run()
        assertArrayEquals(ByteArray(128*128*3) {42},camera.preview())
        val next=poll(0).getJSONObject("latest")
        assertTrue(next.getString("name").endsWith(".heic"))
        assertFalse(next.has("heic"))
        assertArrayEquals(ByteArray(128*128*3) {71},camera.preview())
        assertTrue(camera.edit(1,"{}"))
        assertEquals(heic.getString("path"),poll(0).getJSONObject("view").getJSONObject("heic").getString("path"))
    }

    @Test fun eachPressRequestsOnlyOneSynchronizedPair() {
        val recent=mutableListOf<PhotoRoll.Entry>()
        val camera=PhotoSession({it.run()}, PhotoRoll({error("preview")},{ _,_ -> null }) {
            name,_,_,_,_,_,_ -> name
        },java.util.concurrent.atomic.AtomicInteger(),recent)
        val status=JSONObject().put("eye_width",64).put("eye_height",64)
        var reads=0
        fun poll()=JSONObject(camera.poll(status,true) { reads++; ByteArray(64*64*6) })
        for (i in 1..4) {
            assertTrue(camera.shoot("{}"))
            assertEquals(i,poll().getInt("saved_count"))
            assertFalse(poll().getBoolean("exposing"))
            assertEquals(i,reads)
        }
        assertEquals(4,recent.size)
    }

    @Test fun lowerSquareModesPreserveAspectAndOrder() {
        val side=1024
        val pair=ByteArray(side*side*6)
        for (i in 0..1) {
            val plane=ByteBuffer.wrap(ByteArray(side*side*3) { (it/3/side/8+i*120).toByte() })
            assertTrue(SpaceProPhoto.copyEye(plane,pair,i==1,side))
        }
        assertEquals(1,pair[8*side*6].toInt())
        assertEquals(121,pair[8*side*6+side*3].toInt())
    }

    @Test fun cameraPacketMatchesTwoIndependentRectifications() {
        val w=64; val h=48
        val packet=ByteBuffer.allocate(15+6*w*h).order(ByteOrder.LITTLE_ENDIAN).putInt(11).array()
        val cfg=JSONObject("""{"w":64,"h":48,"width":64,"height":48,"cx":31.5,"cy":23.5,
            "fx":38,"fy":39,"r":[1,0,0,0,1,0,0,0,1],"f":42}""")
        val eyes=List(2) { eye ->
            val rgb=ByteArray(w*h*3) { (it*13+eye*31).toByte() }
            rgb.copyInto(packet,15+eye*rgb.size)
            ToolboxPixels.resample(rgb,cfg.toString())
        }
        val sbs=ToolboxPixels.photo(packet,JSONArray().put(cfg).put(cfg),w,h)
        for (y in 0 until h) for (eye in 0..1) {
            val start=(2*y+eye)*w*3
            assertArrayEquals(eyes[eye].copyOfRange(3*y*w,3*(y+1)*w),sbs.copyOfRange(start,start+3*w))
        }
    }

    @Test fun portraitRetainsTheSubjectAndDoesNotBleedBetweenEyes() {
        val n=512
        val rgb=ByteArray(n*n*6) { i ->
            val x=(i/3)%(2*n)
            if (x>=n) 0 else if (x%2==0) 110 else 50
        }
        val masks=Array(2) { FloatArray(n*n) { if (it%n in 150..350) 1f else 0f } }
        val guides=PortraitGuides(PortraitGuides.reduce(rgb,n,n,0),PortraitGuides.reduce(rgb,n,n,1),masks)
        assertSame(rgb,guides.render(rgb,n,n,PhotoLook(),false))
        val result=guides.render(rgb,n,n,PhotoLook(blur=2),false)
        assertEquals(110,result[250*3].toInt())
        assertTrue(result[50*3].toInt() in 76..84)
        assertEquals(0,result[n*3].toInt())
        val light=guides.render(rgb,n,n,PhotoLook(light=2),true)
        assertTrue(light[250*3].toInt()>110)
        assertEquals(110,light[50*3].toInt())
        assertEquals(110,rgb[250*3].toInt())
    }

    @Test fun formatDefaultsAndClamp() {
        assertEquals(PhotoLook(x=-1f,y=-1f),PhotoLook.read("{}"))
        val opts=PhotoLook.read("""{"blur":6,"skin":-2,"light":1,"format":"both","keep":false}""")
        assertEquals(3,opts.blur)
        assertEquals(0,opts.skin)
        assertTrue(opts.keep)
        assertEquals("both",opts.format)
    }

    @Test fun spatialHeicFromTwoActualIdrPictures() {
        val w=2048
        val eyes=listOf("red","blue").map { color ->
            val proc=try {
                ProcessBuilder("ffmpeg","-loglevel","error","-f","lavfi","-i","color=$color:s=2048x2048",
                    "-frames:v","1","-c:v","libx265","-x265-params","pools=1:log-level=error",
                    "-f","hevc","pipe:1").redirectError(ProcessBuilder.Redirect.INHERIT).start()
            } catch (e: java.io.IOException) { Assume.assumeNoException(e); throw e }
            val raw=proc.inputStream.use { it.readBytes() }
            assertEquals(0,proc.waitFor())
            StereoHeic.eye(raw)
        }
        val out=ByteArrayOutputStream()
        StereoHeic.write(out,eyes,w,w,1450.0,.064)
        val info=checkNotNull(HeifPhotoInfo.readPrefix(out.toByteArray()))
        assertTrue(info.stereo)
        assertEquals(1,info.left)
        assertEquals(2,info.right)
        assertEquals(1,info.primary)
        assertEquals(2048,info.width)
        assertEquals(70.46,info.horizontalFovDegrees!!,.1)
        val file=File("build/verification/spatial-photo.heic")
        checkNotNull(file.parentFile).mkdirs()
        file.writeBytes(out.toByteArray())
    }
}
