package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI

class WebVideoTsDimensionsTest {
    // Generated from a synthetic blue 704x396 frame by FFmpeg/libx264, not site media.
    private val sps = "6742c01eda02c0cfef011000000300100000030328f162ea".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    // Synthetic 864x486 blue Main10 frame, generated with FFmpeg/libx265.
    private val hevcSps = "42010102200000030090000003000003005aa006c201f1f336595952930bc05a020000030002000003003210".chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun packets(split: Boolean = false, pid: Int = 256, nal: ByteArray = sps): ByteArray {
        val data = ByteArray(188 * 3) { 0xff.toByte() }
        for (n in 0..2) { val p = n * 188; data[p] = 0x47; data[p + 1] = (pid shr 8).toByte(); data[p + 2] = pid.toByte(); data[p + 3] = (0x10 + n).toByte() }
        data[1] = (0x40 or (pid shr 8)).toByte()
        byteArrayOf(0,0,1,0xe0.toByte(),0,0,0x80.toByte(),0,0).copyInto(data,4)
        val payload = byteArrayOf(0,0,0,1) + nal + byteArrayOf(0,0,0,1,0x68)
        if (!split) payload.copyInto(data,13)
        else { val start = 178; payload.copyInto(data,start,0,188-start); payload.copyInto(data,192,188-start,payload.size) }
        return data
    }
    @Test fun parsesTheCroppedDimensionsFromTheSelectedVideoPid() {
        assertEquals(704 to 396, WebVideoTsDimensions.avc(packets(),256))
        assertEquals(704 to 396, WebVideoTsDimensions.avc(packets(split=true),256))
        assertNull(WebVideoTsDimensions.avc(packets(pid=257),256))
    }
    @Test fun rejectsScramblingTransportErrorsBrokenContinuityAndInvalidAdaptation() {
        for (mutate in listOf<(ByteArray)->Unit>(
            {it[3]=0xd0.toByte()}, {it[1]=(it[1].toInt() or 0x80).toByte()},
            {it[191]=0x15}, {it[3]=0x30;it[4]=0xff.toByte()}, {it[188]=0})) {
            val data=packets(split=true);mutate(data);assertNull(WebVideoTsDimensions.avc(data,256))
        }
        assertNull(WebVideoTsDimensions.avc(ByteArray(40),256))
    }
    @Test fun pmtSuppliesThePidBeforeTheExistingContainerProbeReportsDimensions() {
        val first=ByteArray(188){0xff.toByte()}
        byteArrayOf(0x47,0x50,0,0x10,0).copyInto(first)
        "02b0170001c10000e100f0001be100f0000fe101f00000000000".chunked(2).map{it.toInt(16).toByte()}.toByteArray().copyInto(first,5)
        val info=WebVideoContainer.transportStream(first+packets())!!
        assertEquals("avc1",info.video);assertEquals("mp4a.40.2",info.audio)
        assertEquals(704,info.width);assertEquals(396,info.height)
        val ts = first + packets(split=true)
        val timed = ByteArray(4 * 192)
        repeat(4) { ts.copyInto(timed, it * 192 + 4, it * 188, (it + 1) * 188) }
        val m2ts = WebVideoContainer.transportStream(timed)!!
        assertEquals(info.video,m2ts.video);assertEquals(info.audio,m2ts.audio)
        assertEquals(704,m2ts.width);assertEquals(396,m2ts.height)
        timed[3 * 192 + 4] = 0
        assertNull(WebVideoContainer.transportStream(timed))
    }

    @Test fun completeLeadingId3TagsPreserveTsPacketAlignmentAndCannotMaskBadInput() {
        val pmt=ByteArray(188){0xff.toByte()}
        byteArrayOf(0x47,0x50,0,0x10,0).copyInto(pmt)
        "02b0170001c10000e100f0001be100f0000fe101f00000000000".chunked(2).map{it.toInt(16).toByte()}.toByteArray().copyInto(pmt,5)
        val ts = pmt + packets(split=true)
        val tag = byteArrayOf(73,68,51,4,0,0,0,0,0,0)
        val padded = byteArrayOf(73,68,51,3,0,0,0,0,1,2) + ByteArray(130)
        val footer = tag.clone().also { it[5]=16 }
        val complete = footer + byteArrayOf(51,68,73) + footer.copyOfRange(3,10)
        for (prefix in listOf(tag, padded, complete, tag + padded)) {
            val info=WebVideoContainer.transportStream(prefix + ts)!!
            assertEquals("avc1",info.video);assertEquals("mp4a.40.2",info.audio)
            assertEquals(704,info.width);assertEquals(396,info.height)
        }
        for (bad in listOf(footer, tag.copyOf(9), tag + 0.toByte(), tag.clone().also {it[3]=5},
            tag.clone().also {it[5]=1}, tag.clone().also {it[7]=-1}, tag.clone().also {it[6]=127},
            complete.clone().also {it[19]=1}, ByteArray(7))) assertNull(WebVideoContainer.transportStream(bad + ts))
        assertNull(WebVideoContainer.transportStream(tag + ts.clone().also { it[376]=0 }))
    }

    @Test fun cctvUsesOnlyAnUnprotectedCompletePublishedTimelineForLowerResolutionFallback() {
        val id = "a".repeat(32)
        val document = "https://tv.cctv.com/2026/12/01/VIDE9Q11NytMEmcZPk2S74rY261201.shtml"
        val root = "https://newcntv.qcloudcdn.com/asp/hls/$id/main.m3u8"
        val directory = "https://hls.cntv.lxdns.com/asp/hls/$id/"
        val leaf = directory + "704.m3u8"
        val segment = directory + "0.ts"
        val master = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=700000,RESOLUTION=704x396\n$leaf\n"
        val body = "#EXTM3U\n#EXTINF:10,\n0.ts\n#EXT-X-ENDLIST\n"
        val pmt = ByteArray(188) { 0xff.toByte() }
        byteArrayOf(0x47,0x50,0,0x10,0).copyInto(pmt)
        "02b0170001c10000e100f0001be100f0000fe101f00000000000".chunked(2)
            .map { it.toInt(16).toByte() }.toByteArray().copyInto(pmt,5)
        val delivery = JSONObject().put("id",id).put("page",document).put("clear_hls",root).put("clear_files",JSONArray())
        val media = JSONObject().put("width",1280).put("height",720).put("duration",10)
        val reads = mutableListOf<String>()
        fun resolve(playlist: String): JSONObject? {
            val resources = mapOf(root to master.toByteArray(), leaf to playlist.toByteArray(), segment to (pmt + packets()))
            return WebVideoNetworkCapture({ uri, headers, _ ->
                reads.add(uri.toString())
                assertEquals(mapOf("referer" to document), headers)
                uri to resources.getValue(uri.toString())
            }, { true }).resolvePublishedCctv(media, delivery, JSONObject().put("cookie","browser-only"))
        }
        val selected = WebVideoFormats.select(WebVideoPage("cctv",id,document), resolve(body)!!) { true }.video
        assertEquals(URI(leaf), selected.url)
        assertEquals(704 to 396, selected.width to selected.height)
        assertEquals(body, selected.browserManifest)
        assertEquals(listOf(root,leaf,segment), reads)
        assertNull(resolve(body.replace("#EXTINF", "#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n#EXTINF")))
        assertNull(resolve(body.replace("0.ts",directory.replace(id,"b".repeat(32)) + "0.ts")))
        assertNull(resolve(body.replace("10,", "9,")))
    }
    @Test fun hevcMain10SpsReportsCroppedDimensionsAcrossPackets() {
        assertEquals(864 to 486,WebVideoTsDimensions.hevc(packets(nal=hevcSps),256))
        assertEquals(864 to 486,WebVideoTsDimensions.hevc(packets(split=true,nal=hevcSps),256))
        assertNull(WebVideoTsDimensions.hevc(packets(pid=257,nal=hevcSps),256))
        assertNull(WebVideoTsDimensions.hevc(packets(nal=hevcSps.copyOf(4)),256))
        assertNull(WebVideoTsDimensions.hevc(packets(),256))
        assertNull(WebVideoTsDimensions.avc(packets(nal=hevcSps),256))
        val nonBase=hevcSps.copyOf();nonBase[1]=9
        assertNull(WebVideoTsDimensions.hevc(packets(nal=nonBase),256))
    }
    @Test fun hevcPmtUsesTheDeclaredVideoPidAndRetainsTransportValidation() {
        val pmt=ByteArray(188){0xff.toByte()}
        byteArrayOf(0x47,0x50,0,0x10,0).copyInto(pmt)
        "02b0170001c10000e100f00024e100f0000fe101f00000000000".chunked(2).map{it.toInt(16).toByte()}.toByteArray().copyInto(pmt,5)
        val info=WebVideoContainer.transportStream(pmt+packets(nal=hevcSps))!!
        assertEquals("hevc",info.video);assertEquals("mp4a.40.2",info.audio)
        assertEquals(864,info.width);assertEquals(486,info.height)
        assertEquals(0,WebVideoContainer.transportStream(pmt+packets(pid=257,nal=hevcSps))!!.width)
        val damaged=packets(split=true,nal=hevcSps);damaged[191]=0x15
        assertNull(WebVideoTsDimensions.hevc(damaged,256))
        val scrambled=packets(nal=hevcSps);scrambled[3]=0xd0.toByte()
        assertNull(WebVideoTsDimensions.hevc(scrambled,256))
    }
}
