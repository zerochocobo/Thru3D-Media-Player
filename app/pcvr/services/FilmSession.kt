package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject

/** Old Windows records have millisecond a/b fields. Let the common store own
 * queue ordering, duplicate detection, language and context selection. */
internal class FilmSession {
    private val cache = ListeningCueCache(null, "pcvr", false)
    private var target = ""

    private fun cue(j: JSONObject): ListeningPolicy.Cue? =
        ListeningPolicy.Cue.parse(j.put("start", j.getLong("a") / 1000.0).put("end", j.getLong("b") / 1000.0))

    private fun translated(c: ListeningPolicy.Cue) =
        if (c.sameTarget(target)) c.text else cache.translation(c.text, target, c.language)

    fun init(q: JSONObject): JSONObject {
        target = q.optString("target")
        val language = q.optString("language")
        for (row in q.getJSONArray("rows").objects()) {
            val c = cue(row)?.let { ListeningPolicy.clean(it, language) } ?: continue
            cache.add(c)
            val t = row.optString("translation")
            if (t.isNotBlank()) cache.translate(c.text, target, t, c.language, row.optString("engine"))
        }
        check(cache.error.isEmpty())
        return work(true)
    }

    fun commit(q: JSONObject): JSONObject {
        for (r in q.getJSONArray("rows").objects()) {
            require(cache.translate(r.getString("text"), target, r.getString("translation"),
                r.optString("language"), r.optString("engine")))
        }
        return work(false)
    }

    private fun work(initial: Boolean): JSONObject {
        val pending = if (target.isEmpty()) emptyList() else cache.pending(target)
        val (before, after) = cache.neighbours(pending, target)
        val answer = JSONObject().put("cues", cache.rows(pending, target))
            .put("before", before).put("after", after).put("translated", cache.translated(target))
        if (initial || pending.isEmpty()) {
            val rows = JSONArray()
            for (c in cache.cues(0.0, 86401.0)) {
                val row = c.json().put("a", Math.round(c.start*1000)).put("b", Math.round(c.end*1000))
                if (translated(c).isNotEmpty()) row.put("translation", translated(c))
                    .put("engine", cache.engine(c.text, target, c.language))
                rows.put(row)
            }
            answer.put("rows", rows)
        }
        return answer
    }

    fun srt(q: JSONObject): JSONObject {
        val rows = q.getJSONArray("rows").objects()
        val texts = rows.associate { row ->
            requireNotNull(cue(row)) to row.getString(if (q.optBoolean("translated")) "translation" else "text")
                .also { require(it.isNotBlank()) }
        }
        val bytes = SubtitleExport.srt(texts.keys.toList()) { texts.getValue(it) }
        return JSONObject().put("srt", bytes.toString(Charsets.UTF_8))
    }
}
