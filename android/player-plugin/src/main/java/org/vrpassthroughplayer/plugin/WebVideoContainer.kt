package org.vrpassthroughplayer.plugin

import androidx.media3.container.NalUnitUtil

/** Bounded container header inspection for observed resources. A MIME type alone does not
 * prove a whole video or its audio; MSE init/segment responses must not be played as movies. */
internal object WebVideoContainer {
    class Info(val video: String, val audio: String, val width: Int, val height: Int, val duration: Double,
        val pixelAspect: Double=1.0) {
        val displayWidth: Int get()=(width*pixelAspect).toInt()
    }
    private class Box(val type: String, val from: Int, val end: Int)
    private fun uint(d: ByteArray, p: Int, n: Int = 4): Long {
        require(n in 1..8 && p >= 0 && p <= d.size - n)
        var value = 0L
        repeat(n) { require(value <= Long.MAX_VALUE ushr 8); value = (value shl 8) or (d[p + it].toLong() and 255) }
        return value
    }
    private fun boxes(d: ByteArray, from: Int, end: Int, prefix: Boolean = false): List<Box> {
        val result = ArrayList<Box>(); var p = from
        while (p + 8 <= end) {
            require(result.size < 4096)
            val raw = uint(d, p); val header = if (raw == 1L) 16 else 8
            val length = if (raw == 1L) uint(d, p + 8, 8) else if (raw == 0L) (end - p).toLong() else raw
            require(length >= header)
            if (length > end - p) { require(prefix); break }
            result.add(Box(String(d, p + 4, 4, Charsets.US_ASCII), p + header, p + length.toInt()))
            p += length.toInt()
        }
        return result
    }
    fun parse(d: ByteArray, allowAv1: Boolean = false, allowMultipleMp4aTracks: Boolean = false): Info? = runCatching {
        if (d.size >= 8 && String(d, 4, 4, Charsets.US_ASCII) == "ftyp") mp4(d, allowAv1, allowMultipleMp4aTracks)
        else if (d.size >= 4 && uint(d, 0) == 0x1a45dfa3L) webm(d) else null
    }.getOrNull()

    fun liveInitialization(data: ByteArray): Info? = runCatching {
        val top = boxes(data, 0, data.size)
        require(top.firstOrNull()?.type == "ftyp" && top.none { it.type in setOf("moof", "mdat") })
        mp4(data, allowAv1 = true).also { require(it.duration == 0.0 && it.video != "none" && it.audio != "none") }
    }.getOrNull()

    internal data class LiveVideoTrack(val id: Long, val defaultFlags: Long?)

    fun liveVideoTrack(data: ByteArray): LiveVideoTrack? = runCatching {
        fun children(box: Box) = boxes(data, box.from, box.end)
        val movie = boxes(data, 0, data.size).single { it.type == "moov" }
        val id = children(movie).filter { it.type == "trak" }.mapNotNull { track ->
            val fields = children(track)
            val media = children(fields.single { it.type == "mdia" })
            val handler = media.single { it.type == "hdlr" }
            if (String(data, handler.from + 8, 4, Charsets.US_ASCII) != "vide") return@mapNotNull null
            val header = fields.single { it.type == "tkhd" }
            val version = uint(data, header.from, 1)
            require(version in 0L..1L)
            val at = header.from + if (version == 1L) 20 else 12
            require(at + 4 <= header.end)
            uint(data, at).also { require(it > 0) }
        }.single()
        val defaults = children(movie).singleOrNull { it.type == "mvex" }?.let(::children)
            ?.singleOrNull { it.type == "trex" && it.from + 24 <= it.end && uint(data, it.from + 4) == id }
        LiveVideoTrack(id, defaults?.let { uint(data, it.from + 20) })
    }.getOrNull()

    fun liveStartsAtSync(data: ByteArray, track: LiveVideoTrack): Boolean = runCatching {
        fun children(box: Box) = boxes(data, box.from, box.end)
        val movie = boxes(data, 0, data.size).first { it.type == "moof" }
        val video = children(movie).filter { it.type == "traf" }.map(::children).single { fields ->
            val header = fields.single { it.type == "tfhd" }
            header.end - header.from >= 8 && uint(data, header.from + 4) == track.id
        }
        val header = video.single { it.type == "tfhd" }
        val headerFlags = uint(data, header.from + 1, 3).toInt()
        var defaults = track.defaultFlags
        if (headerFlags and 0x20 != 0) {
            var at = header.from + 8
            if (headerFlags and 0x01 != 0) at += 8
            for (flag in listOf(0x02, 0x08, 0x10)) if (headerFlags and flag != 0) at += 4
            require(at + 4 <= header.end)
            defaults = uint(data, at)
        }
        val run = video.first { it.type == "trun" && it.from + 8 <= it.end && uint(data, it.from + 4) > 0 }
        val flags = uint(data, run.from + 1, 3).toInt()
        var at = run.from + 8
        if (flags and 0x01 != 0) at += 4
        val first = if (flags and 0x04 != 0) {
            require(flags and 0x400 == 0 && at + 4 <= run.end)
            uint(data, at)
        } else if (flags and 0x400 != 0) {
            if (flags and 0x100 != 0) at += 4
            if (flags and 0x200 != 0) at += 4
            require(at + 4 <= run.end)
            uint(data, at)
        } else defaults
        first != null && first and 0x01010000L == 0L && first and 0x02000000L != 0L
    }.getOrDefault(false)

    // Only skip complete ID3v2 tags at the start. Never scan arbitrary payloads for sync bytes.
    private fun tsOffset(d: ByteArray): Int {
        var p = 0
        while (p + 10 <= d.size && d[p] == 0x49.toByte() && d[p+1] == 0x44.toByte() && d[p+2] == 0x33.toByte()) {
            val version = d[p+3].toInt()
            val flags = d[p+5].toInt() and 255
            require(version in 2..4 && d[p+4] != (-1).toByte() && flags and (255 ushr version) == 0)
            var size = 0
            for (i in p+6..p+9) {
                require(d[i] >= 0)
                size = (size shl 7) or d[i].toInt()
            }
            val end = p + 10 + size
            require(end <= d.size)
            if (version == 4 && flags and 0x10 != 0) {
                require(end + 10 <= d.size && d[end] == 0x33.toByte() && d[end+1] == 0x44.toByte() && d[end+2] == 0x49.toByte())
                require((3..9).all { d[p+it] == d[end+it] })
                p = end + 10
            } else p = end
        }
        return p
    }

    /** A complete, single-packet PMT is enough to identify muxed TS. Split/malformed PSI
     * simply declines discovery; no elementary-stream payload is decoded here. */
    fun transportStream(data: ByteArray): Info? = runCatching {
        var offset = tsOffset(data)
        val d = if (data.size - offset >= 188 * 3 && (0..2).all { data[offset + 188 * it] == 0x47.toByte() }) data else {
            // M2TS has a four-byte timestamp on every packet. Normalize only
            // the bounded inspection window, never the original playback bytes.
            val packets = minOf((data.size - offset) / 192, 512 * 1024 / 188)
            require(packets >= 3 && (0..2).all { data[offset + 192 * it + 4] == 0x47.toByte() })
            val ts = ByteArray(packets * 188)
            repeat(packets) { index ->
                val start = offset + 192 * index + 4
                require(data[start] == 0x47.toByte())
                data.copyInto(ts, index * 188, start, start + 188)
            }
            offset = 0
            ts
        }
        for (p in offset until minOf(d.size - 187, offset + 188 * 512) step 188) {
            if (d[p] != 0x47.toByte() || d[p + 1].toInt() and 0x40 == 0) continue
            val control = (d[p + 3].toInt() ushr 4) and 3
            if (control !in 1..3 || control == 2) continue
            var start = p + 4 + if (control == 3) (d[p + 4].toInt() and 255) + 1 else 0
            if (start >= p + 188) continue
            start += (d[start].toInt() and 255) + 1
            if (start + 12 >= p + 188 || d[start] != 2.toByte()) continue
            val length = ((d[start + 1].toInt() and 15) shl 8) or (d[start + 2].toInt() and 255)
            val end = start + 3 + length - 4
            if (end > p + 188) continue
            val descriptors = ((d[start + 10].toInt() and 15) shl 8) or (d[start + 11].toInt() and 255)
            var cursor = start + 12 + descriptors; var video = "none"; var audio = "none"; var videoPid = -1
            while (cursor + 5 <= end) {
                when (d[cursor].toInt() and 255) {
                    0x1b -> { video = "avc1"; videoPid = ((d[cursor + 1].toInt() and 31) shl 8) or (d[cursor + 2].toInt() and 255) }
                    0x24 -> { video = "hevc"; videoPid = ((d[cursor + 1].toInt() and 31) shl 8) or (d[cursor + 2].toInt() and 255) }
                    0x0f, 0x11 -> audio = "mp4a.40.2"
                    0x03, 0x04 -> audio = "mp3"
                }
                cursor += 5 + (((d[cursor + 3].toInt() and 15) shl 8) or (d[cursor + 4].toInt() and 255))
            }
            val dimensions = when(video) {
                "avc1" -> WebVideoTsDimensions.avc(d,videoPid,offset)
                "hevc" -> WebVideoTsDimensions.hevc(d,videoPid,offset)
                else -> null
            }
            if (video != "none" || audio != "none") return Info(video, audio, dimensions?.first ?: 0, dimensions?.second ?: 0, 0.0)
        }
        null
    }.getOrNull()

    private fun mp4(d: ByteArray, allowAv1: Boolean = false, allowMultipleMp4aTracks: Boolean = false): Info {
        val top = boxes(d, 0, d.size, true)
        require(top.none { it.type == "pssh" })
        val moov = top.single { it.type == "moov" }
        val children = boxes(d, moov.from, moov.end)
        require(children.none { it.type == "pssh" })
        var video = "none"; var audio = "none"; var width = 0; var height = 0; var duration = 0.0
        var multipleMp4aAllowed = allowMultipleMp4aTracks
        var pixelAspect=1.0
        for (trak in children.filter { it.type == "trak" }) {
            val mdia = boxes(d, trak.from, trak.end).single { it.type == "mdia" }
            val m = boxes(d, mdia.from, mdia.end)
            val hdlr = m.single { it.type == "hdlr" }
            require(hdlr.end - hdlr.from >= 12)
            val type = String(d, hdlr.from + 8, 4, Charsets.US_ASCII)
            if (type !in setOf("vide", "soun")) continue
            val mdhd = m.single { it.type == "mdhd" }; val version = uint(d, mdhd.from, 1).toInt()
            require(version in 0..1)
            val scaleAt = mdhd.from + if (version == 1) 20 else 12
            val scale = uint(d, scaleAt); val length = uint(d, scaleAt + 4, if (version == 1) 8 else 4)
            if (scale > 0 && length > 0 && length != 0xffffffffL) duration = maxOf(duration, length.toDouble() / scale)
            val minf = m.single { it.type == "minf" }
            val stbl = boxes(d, minf.from, minf.end).single { it.type == "stbl" }
            val stsd = boxes(d, stbl.from, stbl.end).single { it.type == "stsd" }
            val sample = boxes(d, stsd.from + 8, stsd.end).single()
            require(sample.type !in setOf("encv", "enca"))
            if (type == "vide") {
                require(video == "none" && sample.end - sample.from >= 78)
                width = uint(d, sample.from + 24, 2).toInt(); height = uint(d, sample.from + 26, 2).toInt()
                val config = boxes(d, sample.from + 78, sample.end)
                require(config.none { it.type == "sinf" })
                val aspect=config.filter {it.type=="pasp"};require(aspect.size<=1)
                aspect.singleOrNull()?.let {
                    require(it.end-it.from==8)
                    val numerator=uint(d,it.from);val denominator=uint(d,it.from+4)
                    require(numerator>0 && denominator>0 && numerator<=denominator*16 && denominator<=numerator*16)
                    pixelAspect=numerator.toDouble()/denominator
                }
                for (colour in config.filter { it.type == "colr" }) {
                    require(colour.end - colour.from >= 10 && String(d, colour.from, 4, Charsets.US_ASCII) in setOf("nclx", "nclc"))
                    require(uint(d, colour.from + 6, 2) in setOf(1L, 2L, 6L))
                }
                video = when (sample.type) {
                    "avc1", "avc3" -> {
                        val avc = config.single { it.type == "avcC" }; require(avc.end - avc.from >= 4)
                        if(aspect.isEmpty())avcPixelAspect(d,avc,width,height)?.let {pixelAspect=it}
                        "avc1." + (1..3).joinToString("") { "%02x".format(d[avc.from + it].toInt() and 255) }
                    }
                    "vp09" -> {
                        val vp = config.single { it.type == "vpcC" }; require(vp.end - vp.from >= 7 && uint(d, vp.from + 4, 1) == 0L && uint(d, vp.from + 6, 1) shr 4 == 8L)
                        "vp09.00"
                    }
                    "hvc1", "hev1" -> {
                        val hevc = config.single { it.type == "hvcC" }
                        require(hevc.end - hevc.from >= 23 && uint(d, hevc.from + 1, 1) and 31 == 1L &&
                            uint(d, hevc.from + 17, 1) and 7 == 0L && uint(d, hevc.from + 18, 1) and 7 == 0L)
                        sample.type
                    }
                    "av01" -> {
                        require(allowAv1)
                        val av1 = config.single { it.type == "av1C" }
                        require(av1.end - av1.from >= 4 && uint(d, av1.from, 1) == 0x81L)
                        val profileLevel = uint(d, av1.from + 1, 1).toInt()
                        val format = uint(d, av1.from + 2, 1).toInt()
                        require(profileLevel ushr 5 == 0 && format and 0x3c == 0x0c)
                        val tier = if (format and 0x80 == 0) 'M' else 'H'
                        val depth = if (format and 0x40 == 0) 8 else 10
                        val codec = "av01.0.%02d%c.%02d".format(java.util.Locale.ROOT, profileLevel and 31, tier, depth)
                        require(WebVideoCapabilities.av1SdrProfile(codec) != null)
                        codec
                    }
                    // Unverified profiles/bit depth must not bypass existing SDR selection.
                    else -> error("Unverified video profile")
                }
            } else {
                val codec = when (sample.type) { "mp4a" -> "mp4a.40.2"; "Opus" -> "opus"; else -> error("Unverified audio codec") }
                // Archive whole files can contain several ordinary AAC tracks. Keep every
                // track in the file and let the native player apply normal track selection.
                if (multipleMp4aAllowed) {
                    multipleMp4aAllowed = sample.type == "mp4a" && sample.end - sample.from >= 28 &&
                        uint(d, sample.from + 8, 2) == 0L &&
                        boxes(d, sample.from + 28, sample.end).none { it.type == "sinf" || it.type == "wave" }
                }
                require(audio == "none" || multipleMp4aAllowed)
                audio = codec
            }
        }
        // SegmentBase files commonly leave mdhd.duration at zero and describe their full
        // timeline in sidx. Standalone init segments have neither duration nor references.
        if (duration == 0.0) top.firstOrNull { it.type == "sidx" }?.let { sidx ->
            val version = uint(d, sidx.from, 1); require(version in 0..1)
            val scale = uint(d, sidx.from + 8); require(scale > 0)
            val countAt = sidx.from + if (version == 0L) 22 else 30
            val count = uint(d, countAt, 2).toInt(); require(count in 1..4096 && countAt + 2 + count * 12 <= sidx.end)
            var ticks = 0L
            repeat(count) { i ->
                val p = countAt + 2 + i * 12
                require(uint(d, p) and 0x80000000L == 0L)
                ticks += uint(d, p + 4)
            }
            duration = ticks.toDouble() / scale
        }
        require(video != "none" || audio != "none")
        return Info(video, audio, width, height, duration,pixelAspect)
    }

    /** Reuse the same pinned SPS parser as WebVideoTsDimensions; never infer PAR from the DOM. */
    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    private fun avcPixelAspect(data: ByteArray,config: Box,width: Int,height: Int): Double?=runCatching {
        require(config.end-config.from>=7 && uint(data,config.from,1)==1L)
        val count=(uint(data,config.from+5,1) and 31).toInt();require(count in 1..31)
        var cursor=config.from+6;val ratios=ArrayList<Double>()
        repeat(count) {
            require(cursor+2<=config.end);val size=uint(data,cursor,2).toInt();cursor+=2
            require(size>0 && size<=config.end-cursor && data[cursor].toInt() and 31==7)
            val sps=NalUnitUtil.parseSpsNalUnit(data,cursor,cursor+size)
            require(sps.width==width && sps.height==height)
            val ratio=sps.pixelWidthHeightRatio.toDouble();require(ratio.isFinite() && ratio in (1.0/16)..16.0)
            ratios.add(ratio);cursor+=size
        }
        ratios.distinct().single()
    }.getOrNull()

    private class Element(val id: Long, val from: Int, val end: Int)
    private fun vint(d: ByteArray, p: Int, id: Boolean): Pair<Long, Int> {
        val first = uint(d, p, 1).toInt(); require(first != 0)
        val n = Integer.numberOfLeadingZeros(first) - 24 + 1; require(n <= if (id) 4 else 8)
        var value = (if (id) first else first and (255 ushr n)).toLong()
        for (i in 1 until n) value = (value shl 8) or uint(d, p + i, 1)
        return (if (!id && value == (1L shl (7 * n)) - 1) -1 else value) to p + n
    }
    private fun elements(d: ByteArray, from: Int, end: Int, prefix: Boolean = false): List<Element> {
        val result = ArrayList<Element>(); var p = from
        while (p < end) {
            require(result.size < 4096)
            val (id, next) = vint(d, p, true); val (size, a) = vint(d, next, false)
            if (id == 0x1f43b675L) break // First Cluster: never inspect payload as metadata.
            val e = if (id == 0x18538067L && (size < 0 || size > end - a)) end else {
                if (size > end - a) { require(prefix); break }
                require(size >= 0); a + size.toInt()
            }
            result.add(Element(id, a, e)); p = e
        }
        return result
    }
    private fun webm(d: ByteArray): Info {
        val segment = elements(d, 0, d.size, true).single { it.id == 0x18538067L }
        val children = elements(d, segment.from, segment.end, true)
        val tracks = children.single { it.id == 0x1654ae6bL }
        var video = "none"; var audio = "none"; var width = 0; var height = 0; var duration = 0.0
        children.firstOrNull { it.id == 0x1549a966L }?.let { info ->
            val fields = elements(d, info.from, info.end)
            val scale = fields.firstOrNull { it.id == 0x2ad7b1L }?.let { uint(d, it.from, it.end - it.from) } ?: 1000000
            fields.firstOrNull { it.id == 0x4489L }?.let {
                val b = java.nio.ByteBuffer.wrap(d, it.from, it.end - it.from)
                val value = when (it.end - it.from) { 4 -> b.float.toDouble(); 8 -> b.double; else -> error("Invalid duration") }
                duration = value * scale / 1e9
            }
        }
        for (entry in elements(d, tracks.from, tracks.end).filter { it.id == 0xaeL }) {
            val fields = elements(d, entry.from, entry.end)
            require(fields.none { it.id == 0x6d80L }) // ContentEncodings, including encryption.
            val codec = fields.single { it.id == 0x86L }.let { String(d, it.from, it.end - it.from, Charsets.US_ASCII) }
            when (codec) {
                "V_VP8", "V_VP9" -> {
                    require(video == "none"); video = if (codec == "V_VP9") "vp9" else "vp8"
                    val v = fields.single { it.id == 0xe0L }; val dimensions = elements(d, v.from, v.end)
                    // Explicit non-SDR metadata isn't eligible for this conservative path.
                    dimensions.firstOrNull { it.id == 0x55b0L }?.let { colour ->
                        for (field in elements(d, colour.from, colour.end)) {
                            if (field.id == 0x55b2L) require(uint(d, field.from, field.end - field.from) == 8L)
                            if (field.id == 0x55baL) require(uint(d, field.from, field.end - field.from) in setOf(1L, 2L, 6L))
                        }
                    }
                    width = dimensions.single { it.id == 0xb0L }.let { uint(d, it.from, it.end - it.from).toInt() }
                    height = dimensions.single { it.id == 0xbaL }.let { uint(d, it.from, it.end - it.from).toInt() }
                }
                "A_OPUS", "A_VORBIS" -> { require(audio == "none"); audio = if (codec == "A_OPUS") "opus" else "vorbis" }
                else -> error("Unverified WebM codec")
            }
        }
        require(duration.isFinite() && duration >= 0 && (video != "none" || audio != "none"))
        return Info(video, audio, width, height, duration)
    }
}
