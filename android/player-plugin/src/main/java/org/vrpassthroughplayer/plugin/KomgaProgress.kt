package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import java.io.Closeable
import java.net.URLDecoder
import java.net.URLEncoder
import java.time.Instant
import java.util.UUID
import kotlin.math.roundToInt
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** A compact index of text offsets. No text, images, ZIP file or renderer survives a close. */
internal class KomgaChapters(chapters: List<BookChapter>) {
    private val hrefs = chapters.map { it.href }
    private val offsets = chapters.map { chapter ->
        val blocks = chapter.flow.blocks
        IntArray(blocks.size + 1).also { a ->
            blocks.forEachIndexed { i, block ->
                a[i + 1] = a[i] + ((block as? BookBlock.Text)?.text?.length ?: 1).coerceAtLeast(1)
            }
        }
    }
    fun fraction(at: String): Pair<String,Double>? {
        val parts = at.split('/').map { it.toIntOrNull() ?: return null }
        if (parts.size != 3) return null
        val (chapter,block,character) = parts
        val a = offsets.getOrNull(chapter) ?: return null
        if (block !in 0 until a.lastIndex || a.last() <= 0 || hrefs[chapter].isEmpty()) return null
        val pos = (a[block] + character).coerceIn(a[block],a[block+1])
        return hrefs[chapter] to pos.toDouble() / a.last()
    }
    fun restore(locator: JSONObject): String? {
        val raw = locator.optString("href").substringBefore('#')
        val decoded = runCatching { URLDecoder.decode(raw.replace("+","%2B"),"UTF-8") }.getOrNull()
        val chapter = hrefs.indexOf(raw).takeIf { it >= 0 } ?: hrefs.indexOf(decoded)
        val a = offsets.getOrNull(chapter) ?: return null
        val ratio = locator.optJSONObject("locations")?.optDouble("progression") ?: return null
        if (ratio !in 0.0..1.0 || a.last() <= 0) return null
        val pos = (ratio * a.last()).roundToInt().coerceAtMost(a.last()-1)
        val i = a.binarySearch(pos).let { if (it < 0) -it-2 else it }
        return "$chapter/$i/${pos - a[i]}"
    }
}

internal class KomgaPlace(val uri: String, private val profile: String, private val chapters: KomgaChapters? = null) {
    val identity = KomgaUri.parse(uri, chapters == null)
    private val path = "api/v1/books/${identity.second}"
    private data class Position(val href: String, val type: String, val fraction: Double, val position: Int)
    private var positions: List<Position>? = null

    /** The server validates EPUB progression against its own positions, not the headset's pagination. */
    private fun epub(account: MediaServerAccount, http: MediaServerHttp, at: String, end: Boolean): JSONObject? {
        val list = positions ?: run {
            val bytes = http.bytes(account.endpoint("$path/positions"),8 * 1024 * 1024)
            val rows = JSONObject(String(bytes)).getJSONArray("positions")
            mediaRequire(rows.length() in 1..60000)
            List(rows.length()) { i ->
                val row = rows.getJSONObject(i)
                val locations = row.getJSONObject("locations")
                Position(row.getString("href"),row.getString("type"),locations.getDouble("progression"),locations.optInt("position",i+1))
            }.also { positions = it }
        }
        val pos = when {
            chapters == null -> list.getOrNull((at.toIntOrNull() ?: return null) - 1)
            end -> list.lastOrNull()
            else -> {
                val (href,fraction) = chapters.fraction(at) ?: return null
                val before = list.asSequence().filter { it.href == href && it.fraction <= fraction }
                    .maxByOrNull { it.fraction } ?: return null
                // Komga accepts an intermediate fraction only if it lies between two positions
                // in the same resource. The server uses the preceding position for the overall %.
                val after = list.firstOrNull { it.href == href && it.position > before.position && it.fraction > fraction }
                if (after != null) before.copy(fraction=fraction) else before
            }
        } ?: return null
        val encoded = pos.href.split('/').joinToString("/") { URLEncoder.encode(it,"UTF-8").replace("+","%20") }
        return JSONObject().put("href",encoded).put("type",pos.type)
            .put("locations",JSONObject().put("progression",pos.fraction).put("position",pos.position))
    }

    fun send(account: MediaServerAccount, http: MediaServerHttp, at: String, end: Boolean, modified: Instant,
             allowed: () -> Boolean) {
        mediaRequire(account.provider == "komga" && account.id == identity.first)
        if (!allowed()) return
        val locator = if (profile == "EPUB") epub(account,http,at,end) ?: return else {
            val page = at.toIntOrNull()?.takeIf { it in 1..20000 } ?: return
            JSONObject().put("href","pages/$page").put("type",if (profile == "PDF") "application/pdf" else "image/jpeg")
                .put("locations",JSONObject().put("position",page))
        }
        val device = JSONObject().put("id",deviceId(account.id)).put("name","Thru3D")
        val body = JSONObject().put("device",device).put("modified",modified.toString()).put("locator",locator)
        if (allowed()) http.bytes(account.endpoint("$path/progression"),65536,body,method="PUT")
    }

    companion object {
        private fun deviceId(server: String) = UUID.nameUUIDFromBytes("Thru3D/$server".toByteArray()).toString()
        /** A missing or unsupported progress API must not prevent reading the book. */
        fun resume(account: MediaServerAccount, http: MediaServerHttp, raw: JSONObject): JSONObject {
            val state = raw.optJSONObject("readProgress") ?: return JSONObject()
            if (!PlaybackPrivacy.networkHistory) return JSONObject()
            val result = JSONObject().put("read_page",state.optInt("page")).put("completed",state.optBoolean("completed"))
            val id = KomgaUri.id(raw.getString("id"))
            try {
                val bytes = http.bytes(account.endpoint("api/v1/books/$id/progression"),256 * 1024)
                if (bytes.isEmpty()) return JSONObject()
                val progression = JSONObject(String(bytes))
                val instant = Instant.parse(progression.getString("modified"))
                result.put("modified",instant.toEpochMilli()/1000.0)
                    .put("own_device",progression.optJSONObject("device")?.optString("id") == deviceId(account.id))
                val locator = progression.optJSONObject("locator")
                if (locator != null) result.put("locator",locator)
            } catch (_: Exception) { /* Use the book's page if there is no newer local position. */ }
            return result
        }
    }
}

/** Coalesce rapid turns per book. A delayed write keeps the time of the turn. Never retry a 409. */
internal class KomgaProgress(private val resolve: (String) -> MediaServerAccount) : Closeable {
    private val worker = ScheduledThreadPoolExecutor(1) { Thread(it,"KomgaProgress").apply { isDaemon = true } }
        .apply { removeOnCancelPolicy = true }
    private class Turn { var task: ScheduledFuture<*>? = null }
    private val pending = mutableMapOf<String,Turn>()
    private var active: MediaServerHttp? = null
    private var generation = 0
    @Synchronized fun turn(book: KomgaPlace, at: String, end: Boolean) {
        if (!PlaybackPrivacy.networkHistory || worker.isShutdown) return
        val modified = Instant.now()
        val token = generation
        pending.remove(book.uri)?.task?.cancel(false)
        val turn = Turn()
        pending[book.uri] = turn
        turn.task = worker.schedule({
            synchronized(this) {
                if (pending[book.uri] !== turn) return@schedule
                pending.remove(book.uri)
            }
            try {
                val account = resolve(book.identity.first)
                MediaServerHttp(account,5000,10000).use { http ->
                    synchronized(this) {
                        if (generation != token) return@schedule
                        active = http
                    }
                    try {
                        book.send(account,http,at,end,modified) {
                            PlaybackPrivacy.networkHistory && resolve(account.id) == account
                        }
                    } finally { synchronized(this) { active = null } }
                }
            } catch (_: Exception) { /* Local progress remains available. Do not replay a stale turn. */ }
        },1200,TimeUnit.MILLISECONDS)
    }
    @Synchronized fun clear() {
        generation++
        pending.values.forEach { it.task?.cancel(false) }
        pending.clear()
        active?.close()
    }
    @Synchronized override fun close() { clear(); worker.shutdownNow() }
}
