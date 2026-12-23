package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DiscStreamRecoveryTest {
    private val packet = 192
    private val unit = 32 * packet // three sectors

    private fun packet(pid: Int, serial: Int, start: Boolean = false, payload: ByteArray = ByteArray(0)) = ByteArray(packet) { -1 }.also { d ->
        d.fill(0, 0, 4)
        d[4] = 0x47; d[5] = ((if (start) 0x40 else 0) or (pid shr 8)).toByte(); d[6] = pid.toByte(); d[7] = (0x10 or (serial and 15)).toByte()
        payload.copyInto(d, 8)
        if (payload.isEmpty()) { d[8] = (serial shr 16).toByte(); d[9] = (serial shr 8).toByte(); d[10] = serial.toByte() }
    }
    /** PAT and program map behind their pointer byte; the checksum is not looked at. */
    private fun pat(map: Int) = byteArrayOf(0, 0, 0xB0.toByte(), 13, 0, 1, 1, 0, 0, 0, 1, (0xE0 or (map shr 8)).toByte(), map.toByte(), 0, 0, 0, 0)
    private fun map(vararg streams: Pair<Int, Int>): ByteArray {
        val info = byteArrayOf(5, 4, 'H'.code.toByte(), 'D'.code.toByte(), 'M'.code.toByte(), 'V'.code.toByte())
        val body = streams.flatMap { (type, pid) -> listOf(type, 0xE0 or (pid shr 8), pid and 255, 0xF0, 2, 0x52, 1) }.map { it.toByte() }.toByteArray()
        val length = 9 + info.size + body.size + 4
        return byteArrayOf(0, 2, (0xB0 or (length shr 8)).toByte(), length.toByte(), 0, 1, 1, 0, 0, 0xF0.toByte(), 1, 0xF0.toByte(), info.size.toByte()) + info + body + ByteArray(4)
    }
    private fun clip(units: Int, video: Int, map: ByteArray): ByteArray {
        val packets = ArrayList<ByteArray>()
        packets.add(packet(0, 0, true, pat(0x100)))
        // A map longer than one packet, as discs with many tracks have.
        map.toList().chunked(184).forEachIndexed { i, part -> packets.add(packet(0x100, i, i == 0, part.toByteArray())) }
        while (packets.size < units * 32) packets.add(packet(video, packets.size))
        return packets.fold(ByteArray(0)) { all, one -> all + one }
    }
    private val audio = (0 until 35).map { 0x83 to 0x1100 + it }.toTypedArray()
    private val base = clip(10, 0x1011, map(0x1b to 0x1011, *audio))
    private val dependent = clip(5, 0x1012, map(0x20 to 0x1012))
    private val blank = linkedMapOf("BDMV/index.bdmv" to ByteArray(120), "BDMV/CLIPINF/00000.clpi" to ByteArray(900))

    /** [runs] pairs of runs, dependent first, with gaps between them. */
    private fun disc(baseData: ByteArray = base, dependentData: ByteArray = dependent, gap: Int = 0): ByteArray {
        val views = List(2) { ArrayList<Pair<Int, ByteArray>>() }
        var block = UdfImage.CLIPS
        for (i in 0 until 5) {
            views[1].add(block to dependentData.copyOfRange(i * unit, (i + 1) * unit)); block += 3 + gap
            views[0].add(block to baseData.copyOfRange(i * 2 * unit, (i + 1) * 2 * unit)); block += 6 + 2
        }
        return UdfImage.of(blank, linkedMapOf("BDMV/STREAM/00001.m2ts" to views[1], "BDMV/STREAM/00000.m2ts" to views[0],
            "BDMV/STREAM/00002.m2ts" to listOf(block to clip(1, 0x1011, map(0x1b to 0x1011)))))
    }
    private fun reads(image: ByteArray, size: Int = image.size) = { offset: Long, length: Int ->
        if (offset >= size) DiscVolumeCheck.Read(ByteArray(0), total = size.toLong())
        else DiscVolumeCheck.Read(image.copyOfRange(offset.toInt(), minOf(size.toLong(), offset + length).toInt()), total = size.toLong())
    }
    @Test fun blankAnchorUsesCheckedReserveAndMirrorForBothViews() {
        val image = UdfImage.reserve(disc())
        val last = image.size - UdfImage.SECTOR
        val navigation = DiscNavigationCheck.walk(reads(image))
        assertTrue(navigation.incomplete)
        assertTrue(navigation.line.contains("backup=valid"))
        val plan = DiscStreamRecovery.plan(reads(image))!!
        assertNotNull(plan.views)
        assertEquals(5, plan.base.size)
        assertEquals((base.size + dependent.size).toLong(), plan.size)
        // The other standard reserve position is sufficient if the last anchor is bad.
        image[last + 4]++
        assertNotNull(DiscStreamRecovery.plan(reads(image))?.views)
        image[last - 256 * UdfImage.SECTOR + 4]++
        assertNull(DiscStreamRecovery.plan(reads(image)))
    }

    @Test fun neverGuessAMetadataAddressFromDamagedOrUnverifiedDescriptors() {
        fun refused(image: ByteArray) {
            assertTrue(!DiscNavigationCheck.walk(reads(image)).incomplete)
            assertNull(DiscStreamRecovery.plan(reads(image)))
        }
        val sector = UdfImage.SECTOR
        val image = disc()
        refused(UdfImage.reserve(image, wrongLocation = true))
        refused(UdfImage.reserve(image, shortMap = true))
        val valid = UdfImage.reserve(image)
        // Nonblank unknown primary, partition, logical volume, metadata allocation and file set.
        for (offset in listOf(256 * sector, valid.size - 256 * sector + 22, valid.size - 255 * sector + 264,
            (UdfImage.START + 200) * sector + 220, (UdfImage.START + 32) * sector + 404)) {
            refused(valid.copyOf().also { it[offset]++ })
        }
        refused(valid.copyOf(valid.size - 1))
        refused(UdfImage.reserve(UdfImage.of(mapOf("OTHER/a.txt" to byteArrayOf(1)))))
        assertNull(DiscStreamRecovery.plan(reads(valid)) { true })
        val read = reads(valid)
        assertNull(DiscStreamRecovery.plan({ at, n -> DiscVolumeCheck.Read(read(at, n).bytes, total = -1) }))
    }
    private fun memory(image: ByteArray) = object : StreamSource {
        override val size = image.size.toLong()
        override fun open() = object : StreamSource.Reader {
            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                val n = minOf(length.toLong(), size - offset, 5000).toInt()
                image.copyInto(buffer, 0, offset.toInt(), offset.toInt() + n); return n
            }
            override fun close() {}
        }
    }
    private fun all(source: StreamSource, from: Long = 0, step: Int = 70_000): ByteArray = source.open().use { reader ->
        val out = ByteArray((source.size - from).toInt()); var at = 0
        while (at < out.size) {
            val part = ByteArray(minOf(step, out.size - at)); val n = reader.read(from + at, part, part.size)
            assertTrue(n > 0); part.copyInto(out, at, 0, n); at += n
        }
        out
    }
    private fun pids(stream: ByteArray) = (stream.indices step packet).map {
        assertEquals(0x47.toByte(), stream[it + 4]); ((stream[it + 5].toInt() and 31) shl 8) or (stream[it + 6].toInt() and 255) }

    @Test fun bothViewsBecomeOneStream() {
        val image = disc()
        assertTrue(DiscNavigationCheck.walk(reads(image)).incomplete)
        val plan = DiscStreamRecovery.plan(reads(image))!!
        assertNotNull(plan.views); assertEquals((base.size + dependent.size).toLong(), plan.size)
        val stream = all(RecoveredDiscSource(memory(image), plan)); val pids = pids(stream)
        // Every picture packet of each view once and in order; nothing else of the dependent clip.
        for ((video, clip) in listOf(0x1011 to base, 0x1012 to dependent)) {
            fun of(data: ByteArray) = (data.indices step packet).filter { at -> (((data[at + 5].toInt() and 31) shl 8) or (data[at + 6].toInt() and 255)) == video }
                .map { data.copyOfRange(it, it + packet).toList() }
            assertEquals(of(clip), of(stream))
        }
        assertEquals(1, pids.count { it == 0 }); assertEquals(1, pids.count { it == 0x100 })
        // Evenly spread: one dependent packet in every three.
        assertTrue((0 until pids.size - 60 step 3).drop(10).all { at -> pids.subList(at, at + 3).count { it == 0x1012 } == 1 })
        // One whole section naming both views, with a valid checksum.
        val at = pids.indexOf(0x100) * packet + 9
        val length = 3 + (((stream[at + 1].toInt() and 15) shl 8) or (stream[at + 2].toInt() and 255))
        assertTrue(length <= 183)
        assertEquals(listOf(0x1b, 0x20, 0x83), (0..2).map { stream[at + 18 + it * 5].toInt() and 255 })
        var crc = -1
        for (i in at until at + length) { crc = crc xor (stream[i].toInt() shl 24); repeat(8) { crc = if (crc < 0) (crc shl 1) xor 0x04C11DB7 else crc shl 1 } }
        assertEquals(0, crc)
    }

    @Test fun anyOffsetReadsTheSameBytes() {
        val image = disc(); val source = RecoveredDiscSource(memory(image), DiscStreamRecovery.plan(reads(image))!!)
        val stream = all(source)
        for (from in listOf(1L, 191L, 192L, 5000L, 18431L, 18432L, 50_001L, source.size - 1))
            assertArrayEquals(stream.copyOfRange(from.toInt(), stream.size), all(source, from, 777))
    }

    /** Requests of the player end every 32 MiB; each must go on from what the one before had read. */
    @Test fun requestsShareOneReadOfTheImage() {
        val image = disc(); val plan = DiscStreamRecovery.plan(reads(image))!!
        var opened = 0; var closed = 0; var bytes = 0L; var broken = false
        val origin = memory(image)
        val source = RecoveredDiscSource(object : StreamSource {
            override val size = origin.size
            override fun open(): StreamSource.Reader { opened++; val reader = origin.open(); return object : StreamSource.Reader {
                override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                    if (broken) throw java.io.IOException("lost")
                    return reader.read(offset, buffer, length).also { bytes += it }
                }
                override fun close() { closed++; reader.close() }
            } }
        }, plan)
        val expected = all(RecoveredDiscSource(memory(image), plan)); val buffer = ByteArray(5000)
        var at = 0
        while (at < expected.size) source.open().use { reader ->
            val end = minOf(at + 20_000, expected.size)
            while (at < end) {
                val n = reader.read(at.toLong(), buffer, minOf(buffer.size, end - at))
                assertArrayEquals(expected.copyOfRange(at, at + n), buffer.copyOf(n)); at += n
            }
        }
        assertEquals(1, opened); assertEquals(source.size, bytes)
        // Back to another place: the same image reader, the right bytes.
        source.open().use { assertEquals(buffer.size, it.read(192L, buffer, buffer.size)); assertArrayEquals(expected.copyOfRange(192, 192 + buffer.size), buffer) }
        assertEquals(1, opened)
        // Two at once do not share one; a failed one is not used again.
        val one = source.open(); val two = source.open(); assertEquals(2, opened)
        broken = true; assertTrue(runCatching { two.read(source.size - 192, buffer, 192) }.isFailure); two.close(); assertEquals(1, closed)
        one.close(); source.close(); assertEquals(2, closed)
        assertTrue(runCatching { source.open() }.isFailure)
    }

    @Test fun aMissingEndIsLeftOut() {
        val image = disc()
        // The last run of the base view is at blocks 600 + 4*11 + 3.
        val cut = (UdfImage.START + UdfImage.CLIPS + 47 + 2) * UdfImage.SECTOR
        val expected = (4 * 3 * unit).toLong()
        assertEquals(expected, DiscStreamRecovery.plan(reads(image.copyOf().also { it.fill(0, cut) }))!!.size)
        assertEquals(expected, DiscStreamRecovery.plan(reads(image, cut))!!.size)
    }

    @Test fun withoutAMatchingSecondViewTheMainClipPlays() {
        val image = disc(gap = 1)
        val plan = DiscStreamRecovery.plan(reads(image))!!
        assertNull(plan.views)
        assertArrayEquals(base, all(RecoveredDiscSource(memory(image), plan)))
        // Not an MVC clip: 2D as well.
        assertNull(DiscStreamRecovery.plan(reads(disc(dependentData = clip(5, 0x1012, map(0x1b to 0x1012)))))!!.views)
        // The third unit on is gone; units continue across extents of two units.
        val cut = (UdfImage.START + UdfImage.CLIPS + 12 + 4 + 3) * UdfImage.SECTOR
        assertEquals(3L * unit, DiscStreamRecovery.plan(reads(image.copyOf().also { it.fill(0, cut) }))!!.size)
    }

    @Test fun whatIsNotAFilmIsRefused() {
        val encrypted = base.copyOf().also { d -> for (u in 0 until d.size / unit) for (i in u * unit + 16 until (u + 1) * unit) d[i] = (d[i].toInt() xor (i * 37)).toByte() }
        assertNull(DiscStreamRecovery.plan(reads(disc(baseData = encrypted))))
        assertNull(DiscStreamRecovery.plan(reads(disc(ByteArray(base.size), ByteArray(dependent.size)))))
        assertNull(DiscStreamRecovery.plan(reads(UdfImage.of(blank))))
        assertNull(DiscStreamRecovery.plan(reads(ByteArray(600 * 2048))))
        assertNull(DiscStreamRecovery.plan({ _, _ -> error("not read") }, { true }))
        assertNull(DiscStreamRecovery.inspect("/gone.iso"))
    }

    @Test fun theServerOffersItBesideTheImage() {
        val image = disc(); val plan = DiscStreamRecovery.plan(reads(image))!!
        val expected = all(RecoveredDiscSource(memory(image), plan))
        LocalStreamServer().use { server ->
            val lease = server.publish(memory(image), "video.iso")
            val url = server.recoveredDisc(lease, plan)!!
            assertTrue(TsMvcPreflight.candidate(url))
            assertArrayEquals(expected, java.net.URL(url).readBytes())
            server.revoke(url)
            server.revoke(lease); assertNull(server.recoveredDisc(lease, plan))
        }
    }
}
