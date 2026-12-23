package org.vrpassthroughplayer.plugin

import java.io.IOException

/** Plays the film of a Blu-ray image whose navigation files are blank (DiscNavigationCheck), which no
 * disc reader can open although gigabytes of video are there. Without playlists the film is taken to be
 * the largest clip. On a 3D disc its other view is the clip that alternates with it on the disc; the two
 * are offered as one transport stream with both views, which the 3D camcorder route already plays. If
 * that route declines, ordinary playback still shows the base view of the same stream in 2D.
 * Only whole, unencrypted packets count, so a copy whose end was never written stops where its data does. */
internal object DiscStreamRecovery {
    const val PACKET = 192
    private const val UNIT = 32 * PACKET // An aligned unit: encryption leaves only its first 16 bytes readable.
    private const val HEAD = 1024 * 1024
    private const val CANDIDATES = 8
    private const val AVC = 0x1b
    private const val MVC = 0x20

    private fun u16(d: ByteArray, at: Int) = ((d[at].toInt() and 255) shl 8) or (d[at + 1].toInt() and 255)
    private fun pid(d: ByteArray, at: Int) = u16(d, at + 5) and 0x1FFF

    /** [views] is null for a 2D film. [size] is what can be played. */
    class Plan(val base: List<DiscNavigationCheck.Extent>, val size: Long, val views: Views?)
    /** The dependent view's extents pair with the base's one by one; [map] is the program map naming both. */
    class Views(val dependent: List<DiscNavigationCheck.Extent>, val dependentPid: Int, val mapPid: Int, val map: ByteArray)

    private class Program(val mapPid: Int, val info: ByteArray, val pcr: Int, val streams: List<Pair<Int, Int>>)

    /** The single program described at the start of a clip, or null. */
    private fun program(d: ByteArray): Program? {
        var mapPid = -1
        var section = ByteArray(0); var open = false
        for (at in 0..d.size - PACKET step PACKET) {
            if (d[at + 4] != 0x47.toByte()) return null
            val own = pid(d, at)
            if (own != (if (mapPid < 0) 0 else mapPid)) continue
            val field = d[at + 7].toInt() shr 4 and 3
            if (field and 1 == 0) continue
            var from = at + 8 + (if (field and 2 != 0) (d[at + 8].toInt() and 255) + 1 else 0)
            val end = at + PACKET
            if (from >= end) continue
            if (d[at + 5].toInt() and 0x40 != 0) {
                from += (d[from].toInt() and 255) + 1
                if (from >= end) continue
                section = d.copyOfRange(from, end); open = true
            } else if (open) section += d.copyOfRange(from, end) else continue
            if (section.size < 3) continue
            val length = 3 + (u16(section, 1) and 0xFFF)
            if (length !in 12..1024 + 3) return null
            if (section.size < length) continue
            open = false
            if (mapPid < 0) {
                if (section[0].toInt() != 0) return null
                val programs = (8..length - 8 step 4).filter { u16(section, it) != 0 }
                mapPid = u16(section, programs.singleOrNull()?.plus(2) ?: return null) and 0x1FFF
                continue
            }
            if (section[0].toInt() != 2) return null
            val info = u16(section, 10) and 0xFFF
            if (12 + info > length - 4) return null
            val streams = ArrayList<Pair<Int, Int>>()
            var i = 12 + info
            while (i + 5 <= length - 4) {
                streams.add((section[i].toInt() and 255) to (u16(section, i + 1) and 0x1FFF))
                i += 5 + (u16(section, i + 3) and 0xFFF)
            }
            return Program(mapPid, section.copyOfRange(12, 12 + info), u16(section, 8) and 0x1FFF, streams)
        }
        return null
    }

    /** One section in one packet. Disc streams are typed by number under the program's HDMV mark, so the
     * per-stream descriptors can go; what still would not fit (over 30 streams) are the last subtitles. */
    private fun map(program: Program, dependentPid: Int): ByteArray {
        val room = (PACKET - 9 - 12 - program.info.size - 4) / 5 - 1
        val streams = listOf(program.streams.first { it.first == AVC }, MVC to dependentPid) +
            program.streams.filter { it.first != AVC }.take(maxOf(0, room - 1))
        val d = ByteArray(12 + program.info.size + streams.size * 5 + 4)
        fun put(at: Int, v: Int) { d[at] = (v shr 8).toByte(); d[at + 1] = v.toByte() }
        d[0] = 2; put(1, 0xB000 or (d.size - 3)); put(3, 1); d[5] = 0xC1.toByte()
        put(8, 0xE000 or program.pcr); put(10, 0xF000 or program.info.size)
        program.info.copyInto(d, 12)
        streams.forEachIndexed { i, (type, pid) ->
            val at = 12 + program.info.size + i * 5
            d[at] = type.toByte(); put(at + 1, 0xE000 or pid); put(at + 3, 0xF000)
        }
        var crc = -1
        for (i in 0 until d.size - 4) {
            crc = crc xor (d[i].toInt() shl 24)
            repeat(8) { crc = if (crc < 0) (crc shl 1) xor 0x04C11DB7 else crc shl 1 }
        }
        put(d.size - 4, crc ushr 16); put(d.size - 2, crc)
        return d
    }

    private fun synced(d: ByteArray) = (4 until d.size step PACKET).all { d[it] == 0x47.toByte() }

    /** How many of [count] leading steps are good, given that good ones come first. */
    private fun leading(count: Long, good: (Long) -> Boolean): Long {
        // A missing navigation area can leave the entire movie intact.
        // Avoid a dozen long-distance round trips for that common case.
        if (count > 2 && good(count / 2) && good(count - 1)) return count
        var low = 0L; var high = count
        while (low < high) { val middle = (low + high) / 2; if (good(middle)) low = middle + 1 else high = middle }
        return low
    }

    fun plan(read: (Long, Int) -> DiscVolumeCheck.Read, expired: () -> Boolean = { false }): Plan? = try {
        val volume = DiscNavigationCheck.Volume(read, expired)
        fun folder(of: Map<String, DiscNavigationCheck.Child>?, name: String) =
            of?.get(name)?.takeIf { it.directory }?.let { volume.children(volume.entry(it.block, it.partition)) }
        val clips = folder(folder(volume.children(volume.mount()), "BDMV"), "STREAM").orEmpty()
            .filter { !it.value.directory && it.key.endsWith(".M2TS") }.values
            .map { it to volume.entry(it.block, it.partition) }.sortedByDescending { it.second.size }
        fun extents(child: DiscNavigationCheck.Child): List<DiscNavigationCheck.Extent> {
            val entry = volume.entry(child.block, child.partition, true)
            if (entry.extents.sumOf { it.bytes } < entry.size) throw DiscNavigationCheck.Unreadable("allocation")
            return entry.extents
        }
        /** [count] whole packets of a clip lie at [at]: in the image, written and not encrypted. */
        fun packets(at: Long, count: Int): Boolean {
            if (volume.total in 1 until at + count * PACKET) return false
            return synced(volume.bytes(at, count * PACKET))
        }
        val main = clips.firstOrNull()?.takeIf { it.second.size >= UNIT }
        if (main == null) null else {
            val base = extents(main.first)
            if (base.isEmpty() || base[0].bytes < UNIT || !packets(base[0].at, UNIT / PACKET)) null
            else stereo(volume, base, clips.drop(1).take(CANDIDATES), ::extents, ::packets) ?: run {
                val units = leading(main.second.size / UNIT) { unit ->
                    // A unit can continue in the next extent.
                    val data = ByteArray(UNIT); var made = 0; var skip = unit * UNIT
                    for (extent in base) {
                        if (made == UNIT) break
                        if (skip >= extent.bytes) { skip -= extent.bytes; continue }
                        val n = minOf(extent.bytes - skip, (UNIT - made).toLong()).toInt()
                        if (volume.total in 1 until extent.at + skip + n) break
                        volume.bytes(extent.at + skip, n).copyInto(data, made); made += n; skip = 0
                    }
                    made == UNIT && synced(data)
                }
                Plan(base, units * UNIT, null).takeIf { it.size > 0 }
            }
        }
    } catch (_: DiscNavigationCheck.Unreadable) { null }

    private fun stereo(volume: DiscNavigationCheck.Volume, base: List<DiscNavigationCheck.Extent>,
        others: List<Pair<DiscNavigationCheck.Child, DiscNavigationCheck.Entry>>,
        extents: (DiscNavigationCheck.Child) -> List<DiscNavigationCheck.Extent>, packets: (Long, Int) -> Boolean): Plan? {
        // On the disc each run of the dependent view lies right before the base view's run of the same time.
        val dependent = others.firstOrNull { (_, entry) -> entry.extents.firstOrNull()?.let { it.at + it.bytes } == base[0].at }
            ?.let { extents(it.first) } ?: return null
        if (dependent.size != base.size || base.indices.any { i ->
                dependent[i].at + dependent[i].bytes != base[i].at || base[i].bytes % PACKET != 0L || dependent[i].bytes % PACKET != 0L ||
                    base[i].bytes > Int.MAX_VALUE || base[i].bytes < PACKET || dependent[i].bytes < PACKET }) return null
        fun head(extent: DiscNavigationCheck.Extent) =
            program(volume.bytes(extent.at, (minOf(extent.bytes, HEAD.toLong()) / PACKET * PACKET).toInt()))
        val one = head(base[0]) ?: return null
        val two = head(dependent[0]) ?: return null
        val view = two.streams.singleOrNull { it.first == MVC }?.second ?: return null
        if (one.streams.count { it.first == AVC } != 1 || one.streams.any { it.second == view }) return null
        fun whole(extent: DiscNavigationCheck.Extent) = packets(extent.at, 1) && packets(extent.at + extent.bytes - PACKET, 1)
        val blocks = leading(base.size.toLong()) { whole(dependent[it.toInt()]) && whole(base[it.toInt()]) }.toInt()
        if (blocks == 0) return null
        return Plan(base.take(blocks), base.take(blocks).sumOf { it.bytes } + dependent.take(blocks).sumOf { it.bytes },
            Views(dependent.take(blocks), view, one.mapPid, map(one, view)))
    }

    /** [path] is what the disc preflight read: a file path, fd://N, or a loopback URL. Never throws. */
    fun inspect(path: String, timeoutMs: Int = 4000, budgetMs: Long = 20_000): Plan? = runCatching {
        val end = System.nanoTime() + budgetMs * 1_000_000
        Mp4BoxCheck.reader(path, timeoutMs)?.let { (_, read) -> plan(read) { System.nanoTime() > end } }
    }.getOrNull()
}

/** The film of [plan] as one transport stream over the image [origin]. Both views' packets are spread
 * evenly through each run, so a reader meets the two halves of a picture close together, and any offset
 * can be computed: nothing is copied or indexed. MPV asks for 32 MiB at a time, about six seconds of film, so
 * the read-ahead and its connection outlive a request: the image is then read in file order, once.
 * [close] ends what was opened for this stream alone. */
internal class RecoveredDiscSource(private val origin: StreamSource, private val plan: DiscStreamRecovery.Plan,
    private val release: () -> Unit = {}) : StreamSource {
    private companion object {
        const val PACKET = DiscStreamRecovery.PACKET
        const val FIRST_READ = 256 * 1024
        // A whole run of the dependent view at once keeps the reads of a network image in order.
        const val LARGEST_READ = 8 * 1024 * 1024 / PACKET * PACKET
        // The base view follows its dependent run in the file: pass it on as it arrives.
        const val FOLLOWING_READ = 512 * 1024 / PACKET * PACKET
    }
    override val size = plan.size
    private val starts = LongArray(plan.base.size + 1).also { for (i in plan.base.indices)
        it[i + 1] = it[i] + plan.base[i].bytes + (plan.views?.dependent?.get(i)?.bytes ?: 0L) }
    override fun readSnapshot() = origin.readSnapshot()
    private fun run(offset: Long) = starts.binarySearch(offset).let { if (it >= 0) it else -it - 2 }

    /** Read-ahead of one consumer: a lane per view over one image reader. */
    private inner class Session {
        val reader = origin.open()
        val base = Lane(); val dependent = Lane()
        var next = -1L
        private val transfer by lazy { ByteArray(512 * 1024) }

        /** Read-ahead inside one run of one view; grows while the same consumer goes on. */
        inner class Lane {
            var data = ByteArray(0); var at = 0L; var count = 0
            var step = FIRST_READ / PACKET * PACKET
            fun has(from: Long) = from >= at && from < at + count
            fun load(from: Long, limit: Long, cancelled: () -> Boolean) {
                val following = this === base && dependent.count > 0 && plan.base.getOrNull(current)?.at == dependent.at + dependent.count
                val wanted = minOf((if (following) FOLLOWING_READ else step).toLong(), limit - from).toInt()
                if (data.size < wanted) data = ByteArray(wanted)
                at = from; count = 0
                var got = 0
                while (got < wanted) {
                    if (cancelled()) throw IOException("Request cancelled")
                    val chunk = minOf(wanted - got, transfer.size)
                    val n = reader.read(from + got, transfer, chunk)
                    if (n !in 1..chunk) throw IOException("Disc image ended early")
                    transfer.copyInto(data, got, 0, n); got += n
                }
                count = wanted
                if (!following) step = minOf(step * 2, LARGEST_READ)
            }
        }
        /** The run being read. */
        var current = 0
        fun begin(offset: Long) {
            if (offset != next) { base.step = FIRST_READ / PACKET * PACKET; dependent.step = base.step }
        }
        fun close() = runCatching { reader.close() }
    }
    private val lock = Any()
    private var idle: Session? = null
    @Volatile private var closed = false
    private fun take() = synchronized(lock) { idle.also { idle = null } }
    private fun keep(session: Session) {
        val old = synchronized(lock) { if (closed) session else idle.also { idle = session } }
        old?.close()
    }

    override fun open(): StreamSource.Reader {
        if (closed) throw IOException("Request cancelled")
        val session = take() ?: Session()
        return object : StreamSource.Reader {
            @Volatile private var done = false
            private var begun = false; private var failed = false
            private val base = session.base; private val dependent = session.dependent
            private val packet = ByteArray(PACKET)
            private fun cancelled() = done || closed

            override fun read(offset: Long, buffer: ByteArray, length: Int): Int {
                if (cancelled()) throw IOException("Request cancelled")
                if (!begun) { session.begin(offset); begun = true }
                failed = true // Until this read has ended well.
                return fill(offset, buffer, length).also { session.next = offset + it; failed = false }
            }

            private fun fill(offset: Long, buffer: ByteArray, length: Int): Int {
                require(offset in 0 until size && length in 1..buffer.size)
                val views = plan.views
                if (views == null) {
                    val i = run(offset); val inside = offset - starts[i]
                    return session.reader.read(plan.base[i].at + inside, buffer, minOf(length.toLong(), plan.base[i].bytes - inside, size - offset).toInt())
                }
                var made = 0
                while (made < length && offset + made < size) {
                    val at = offset + made
                    val i = run(at)
                    val others = views.dependent[i].bytes / PACKET
                    val all = others + plan.base[i].bytes / PACKET
                    val k = (at - starts[i]) / PACKET
                    val before = k * others / all
                    val second = (k + 1) * others / all > before
                    val extent = if (second) views.dependent[i] else plan.base[i]
                    val lane = if (second) dependent else base
                    val from = extent.at + (if (second) before else k - before) * PACKET
                    if (!lane.has(from)) {
                        if (made > 0) break // Hand over what is ready before waiting for more.
                        session.current = i
                        // A run starts with a base packet, but the dependent view comes first in the file.
                        val other = views.dependent[i]
                        if (!second && before == 0L && !dependent.has(other.at)) dependent.load(other.at, other.at + other.bytes, ::cancelled)
                        lane.load(from, extent.at + extent.bytes, ::cancelled)
                    }
                    lane.data.copyInto(packet, 0, (from - lane.at).toInt(), (from - lane.at).toInt() + PACKET)
                    rewrite(second, views)
                    val skip = (at % PACKET).toInt()
                    val n = minOf(PACKET - skip, length - made)
                    packet.copyInto(buffer, made, skip, skip + n); made += n
                }
                return made
            }

            /** Of the dependent clip only its video stays; the base clip's program map names both views. */
            private fun rewrite(second: Boolean, views: DiscStreamRecovery.Views) {
                val pid = (packet[5].toInt() and 0x1F shl 8) or (packet[6].toInt() and 255)
                if (second) { if (pid != views.dependentPid) blank(); return }
                if (pid != views.mapPid) return
                if (packet[5].toInt() and 0x40 == 0) { blank(); return }
                packet[7] = (0x10 or (packet[7].toInt() and 15)).toByte()
                packet[8] = 0
                views.map.copyInto(packet, 9)
                packet.fill(-1, 9 + views.map.size)
            }
            private fun blank() { packet[5] = 0x1F; packet[6] = -1; packet[7] = 0x10 }
            override fun close() {
                if (done) return
                done = true
                if (failed) session.close() else keep(session)
            }
        }
    }
    override fun close() {
        synchronized(lock) { closed = true; idle.also { idle = null } }?.close()
        release()
    }
}
