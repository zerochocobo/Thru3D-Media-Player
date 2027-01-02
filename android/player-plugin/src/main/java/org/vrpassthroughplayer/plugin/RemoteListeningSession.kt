package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.util.concurrent.atomic.AtomicReference

/**
 * One uninterrupted stretch of a film: its audio is read ahead, sent in pieces to the viewer's computer, and the
 * headset's own recognizer fills in wherever the computer has not answered in time. A seek starts a new session.
 * [step] belongs to the listening worker; reading and recognizing run outside the monitor, so the player's clock can
 * ask for [cues], [through] and [busy] at any moment. An answer waits in [answer] until the next step.
 */
internal class RemoteListeningSession(private val start: Double, private val language: String, private val health: RemoteListening.Health,
                                      private val ask: (ByteArray, (RemoteListening.Outcome) -> Unit) -> AutoCloseable,
                                      private val read: (ShortArray, FloatArray) -> Read, private val local: Local?,
                                      private val stored: Stored = Stored.Nothing, private val now: () -> Long = System::nanoTime) {
    /** One second of audio, or less at the end of the film. */
    data class Read(val samples: Int, val windows: Int, val through: Double, val eof: Boolean, val audioEnd: Double)
    /** The recognizer on the headset: audio in order, sentences whenever one is complete. */
    fun interface Local { fun feed(samples: ShortArray, from: Int, count: Int, at: Double, restart: Boolean, finish: Boolean): List<ListeningPolicy.Cue> }
    /** What earlier visits to this film left: the end of the stretch holding a second, and where the next one begins. */
    interface Stored {
        fun end(at: Double): Double?
        fun next(at: Double): Double?
        object Nothing : Stored { override fun end(at: Double): Double? = null; override fun next(at: Double): Double? = null }
    }
    private class Asked(val from: Double, val to: Double, val last: Boolean, val levels: FloatArray) { @Volatile var call: AutoCloseable? = null }

    // Audio not yet settled. Only the worker touches it.
    private var pcm = ShortArray(40 * RATE); private var base = 0L; private var size = 0
    private var levels = FloatArray(40 * 32); private var levelBase = 0L; private var levelCount = 0
    private val second = ShortArray(RATE); private val secondLevels = FloatArray(32)
    private val began = now()
    private val recent = ArrayList<ListeningPolicy.Cue>() // From the computer.
    private val stand = ArrayList<ListeningPolicy.Cue>() // From the headset, until the computer's replace them.
    private val heard = Spans(); private val known = Spans()
    private var held: ListeningPolicy.Cue? = null
    @Volatile private var asked: Asked? = null
    private val answer = AtomicReference<Pair<Asked, RemoteListening.Outcome>?>()
    @Volatile private var cancelled = false
    /** The first second the computer has not answered for. */
    private var from = start
    // The headset's recognizer: how far it is, and where the computer's text takes over from it.
    private var standing = local != null
    private var at = start; private var until = Double.MAX_VALUE; private var restart = true; private var flush = false
    private var shown = start // The end of the computer's last line.
    @Volatile var readThrough = start; private set
    @Volatile var eof = false; private set
    @Volatile var audioEnd = 0.0; private set
    /** The computer has answered for everything up to the end of the film. */
    @get:Synchronized val finished get() = eof && from >= readThrough - .001
    private val fresh = ArrayList<ListeningPolicy.Cue>(); private val settled = ArrayList<DoubleArray>()
    private var sent = 0; private var seconds = 0.0; private var answered = 0; private var silent = 0; private var dropped = 0
    private var skipped = 0.0; private var stood = 0.0
    private val failures = sortedMapOf<String, Int>(); private val millis = ArrayList<Long>()

    /** Merged, sorted stretches of film time. */
    class Spans {
        private val rows = ArrayList<DoubleArray>()
        fun add(a: Double, b: Double) {
            if (b <= a) return
            var low = a; var high = b
            val iterator = rows.iterator()
            while (iterator.hasNext()) { val row = iterator.next(); if (row[1] >= low - .001 && row[0] <= high + .001) { low = minOf(low, row[0]); high = maxOf(high, row[1]); iterator.remove() } }
            rows.add(rows.indexOfFirst { it[0] > low }.let { if (it < 0) rows.size else it }, doubleArrayOf(low, high))
        }
        fun end(at: Double): Double = rows.firstOrNull { at >= it[0] - .3 && at < it[1] }?.get(1) ?: at
        fun holds(at: Double) = rows.any { at >= it[0] && at < it[1] }
    }

    fun cancel() { cancelled = true; asked?.call?.close() }
    /** How far the film is understood from [position] on, by either recognizer. */
    @Synchronized fun through(position: Double) = maxOf(position, known.end(maxOf(position, start)))
    /** Lines and stretches from the computer that are not stored yet; each is handed out once. */
    @Synchronized fun take(): Pair<List<ListeningPolicy.Cue>, List<DoubleArray>> = (fresh.toList() to settled.toList()).also { fresh.clear(); settled.clear() }
    @Synchronized fun report(): JSONObject = JSONObject().put("problem", health.problem).put("stand", local != null).put("standing", standing).put("sent", sent)
        .put("seconds", Math.round(seconds)).put("answered", answered).put("silent", silent).put("dropped", dropped).put("skipped", Math.round(skipped))
        .put("stood", Math.round(stood)).put("failures", JSONObject(failures as Map<*, *>)).put("median_ms", if (millis.isEmpty()) 0L else millis.sorted()[millis.size / 2])

    /** Whether [step] has something to do. */
    @Synchronized fun busy(position: Double, speed: Double, ahead: Int): Boolean = !cancelled &&
        (answer.get() != null || flush || readable(position, speed, ahead) || askable() || standable(position, speed) || late(position) || behind(position))
    private fun readable(position: Double, speed: Double, ahead: Int) = !eof && readThrough < ListeningPolicy.horizon(position, speed, ahead)
    private fun length() = if (local == null && answered == 0) RemoteListening.FIRST_ALONE_SECONDS else RemoteListening.CHUNK_SECONDS
    private fun askable() = asked == null && !finished && health.allows() && now() - began >= SETTLE_NS && (eof || readThrough >= minOf(from + length(), stored.next(from) ?: Double.MAX_VALUE))
    private fun standable(position: Double, speed: Double) = standing && at < minOf(readThrough, until) - .001 && at < ListeningPolicy.horizon(position, speed, STAND_AHEAD)
    // The film is about to reach words still being recognized, or the computer is not being asked at all.
    private fun late(position: Double): Boolean {
        if (local == null || standing || finished) return false
        val piece = asked
        if (piece == null && health.allows() || piece != null && position < piece.from - 1) return false
        return !known.holds((piece?.from ?: from) + .1)
    }
    private fun behind(position: Double) = asked == null && from + length() < position && from < readThrough

    /** One small piece of work. The caller repeats it while [busy]. */
    fun step(position: Double, speed: Double, ahead: Int) {
        if (cancelled) return
        var wanted = false; var wav: ByteArray? = null
        synchronized(this) {
            answer.getAndSet(null)?.let { (piece, outcome) -> asked = null; settle(piece, outcome, position) }
            stored.end(from)?.let { if (it > from + .001) { known.add(from, it); from = it } }
            if (behind(position)) {
                // The computer is slower than the film: these words are over, so ask for the ones to come.
                val to = minOf(position, readThrough); skipped += to - from; from = to
            }
            if (late(position)) stand(asked?.from ?: from)
            if (askable()) wav = piece(position)
            wanted = readable(position, speed, ahead)
        }
        wav?.let(::send)
        if (flush) { flush = false; keep(local!!.feed(pcm, 0, 0, at, false, true)) }
        if (wanted) more()
        if (synchronized(this) { standable(position, speed) }) recognize()
        synchronized(this) { forget(position) }
    }

    private fun more() {
        val got = read(second, secondLevels)
        if (size + got.samples > pcm.size) pcm = pcm.copyOf(pcm.size * 2)
        second.copyInto(pcm, size, 0, got.samples); size += got.samples
        if (levelCount + got.windows > levels.size) levels = levels.copyOf(levels.size * 2)
        secondLevels.copyInto(levels, levelCount, 0, got.windows); levelCount += got.windows
        synchronized(this) { audioEnd = got.audioEnd; readThrough = got.through; eof = got.eof }
    }
    private fun index(time: Double) = (Math.round((time - start) * RATE) - base).toInt().coerceIn(0, size)
    private fun window(time: Double) = (((time - start) * RATE / RemoteListening.WINDOW).toLong() - levelBase).toInt().coerceIn(0, levelCount)

    /** The next audio to send, or null when nobody speaks in it. */
    private fun piece(position: Double): ByteArray? {
        // Up to where an earlier visit's text begins; that stretch is not recognized twice.
        val border = stored.next(from)
        val to = minOf(readThrough, from + length(), border ?: Double.MAX_VALUE)
        if (to <= from) return null
        val levels = levels.copyOfRange(window(from), maxOf(window(from), window(to)))
        val piece = Asked(from, to, to == border || eof && to >= readThrough - .001, levels)
        if (RemoteListening.silent(levels) || to - from < .2) {
            silent++; accept(piece, RemoteListening.Cut(emptyList(), to - from, 0), position); return null
        }
        sent++; seconds += to - from; asked = piece
        return RemoteListening.wav(pcm, index(from), index(to) - index(from))
    }
    private fun send(wav: ByteArray) {
        val piece = asked ?: return
        val call = ask(wav) { outcome -> if (!cancelled) answer.set(piece to outcome) }
        piece.call = call
        if (cancelled) call.close()
    }

    private fun settle(piece: Asked, outcome: RemoteListening.Outcome, position: Double) {
        when (outcome) {
            is RemoteListening.Outcome.Heard -> {
                health.succeeded(); answered++
                if (millis.size < 200) millis.add(outcome.millis)
                accept(piece, RemoteListening.cut(outcome.sentences, piece.levels, piece.to - piece.from, piece.last), position)
            }
            is RemoteListening.Outcome.Failed -> {
                health.failed(outcome); failures.merge(outcome.reason, 1, Int::plus)
                // Not stored, so another visit asks again. The headset answers for these seconds now.
                stand(piece.from); from = piece.to
            }
        }
    }

    private fun accept(piece: Asked, cut: RemoteListening.Cut, position: Double) {
        val end = piece.from + cut.next
        dropped += cut.dropped
        for (row in cut.sentences) {
            // A piece begins just before the sentence it was asked for, and may hear it from there.
            val start = piece.from + row.start; val until = piece.from + row.end
            // Times this close to the voice make quick but real speech look like a decoder running wild: half a second of grace.
            val cue = ListeningPolicy.clean(ListeningPolicy.Cue(if (until - shown > .3) maxOf(start, shown) else start, until + .5, row.text), language)?.copy(end = until)
            if (cue == null) dropped++ else { recent.add(cue); fresh.add(cue); shown = cue.end }
        }
        // The line being read stays on screen; what follows comes from the computer.
        if (held == null || held!!.end <= position) held = stand.firstOrNull { ListeningPolicy.visible(it, position) }
        settled.add(doubleArrayOf(piece.from, end)); heard.add(piece.from, end); known.add(piece.from, end)
        from = end
        if (!standing || health.problem.isNotEmpty()) return
        until = minOf(until, piece.from)
        if (at < until - .001) return
        standing = false
        // It may be in the middle of a sentence that began before the computer's first one.
        flush = piece.from > start + .001 && !restart
    }

    private fun stand(time: Double) {
        if (local == null) return
        until = Double.MAX_VALUE
        if (standing) return
        standing = true; flush = false; at = maxOf(time, start + base / RATE.toDouble()); restart = true
    }
    private fun recognize() {
        val to = minOf(at + 1, readThrough, until)
        val finish = to >= until - .001 || eof && to >= readThrough - .001
        val rows = local!!.feed(pcm, index(at), index(to) - index(at), at, restart, finish)
        synchronized(this) { known.add(at, to); stood += to - at; restart = false; at = to; if (finish) standing = false }
        keep(rows)
    }
    private fun keep(rows: List<ListeningPolicy.Cue>) = synchronized(this) { rows.forEach { raw -> ListeningPolicy.heard(raw, language)?.let(stand::add) } }

    /** Lines around [position]: the computer's where it has answered, now or on an [earlier] visit, and the headset's elsewhere. */
    @Synchronized fun cues(position: Double, earlier: List<ListeningPolicy.Cue>): List<ListeningPolicy.Cue> {
        val keep = held?.takeIf { it.end > position }
        val ours = (earlier + recent).filter { keep == null || (it.start + it.end) / 2 >= keep.end || it.end <= keep.start }
        val theirs = stand.filter { it === keep || !heard.holds((it.start + it.end) / 2) }
        return RemoteListening.readable((ours + theirs).distinctBy { it.key }.sortedBy { it.start })
    }

    private fun forget(position: Double) {
        recent.removeAll { it.end < position - 30 }; stand.removeAll { it.end < position - 30 }
        val drop = index(minOf(from, if (standing) at else from, asked?.from ?: from))
        if (drop < 20 * RATE) return
        // Whole windows, so that the levels keep matching the samples.
        val windows = minOf(drop / RemoteListening.WINDOW, levelCount); val samples = windows * RemoteListening.WINDOW
        pcm.copyInto(pcm, 0, samples, size); size -= samples; base += samples
        levels.copyInto(levels, 0, windows, levelCount); levelCount -= windows; levelBase += windows
    }
    private companion object {
        const val RATE = RemoteListening.RATE
        const val STAND_AHEAD = 12
        /** A viewer still looking for the place has not stopped yet. */
        const val SETTLE_NS = 1_000_000_000L
    }
}
