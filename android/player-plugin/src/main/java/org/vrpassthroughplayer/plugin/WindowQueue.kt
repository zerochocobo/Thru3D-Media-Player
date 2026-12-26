package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.random.Random

/** The films that follow the one in the window: those of the list it was opened from, here or in the immersive
 *  app. What happens after a film is the immersive app's own setting, see main.gd PLAYBACK_MODES. */
internal class WindowQueue(films: List<Film>, private var more: JSONObject? = null) {
    /** By the address both players use. */
    data class Film(val address: String, val name: String, val title: String = name, val durationMs: Long = 0)

    private val films = films.distinctBy { it.address }.toMutableList()
    private val seen = HashSet<String>()

    /** [film] is next, or [page] has to be listed first; neither: it stops here. */
    class Step(val film: Film? = null, val page: JSONObject? = null)

    fun after(current: String, mode: String, pick: (Int) -> Int = Random::nextInt): Step {
        val at = films.indexOfFirst { it.address == current }
        if (at < 0) return Step()
        return when (mode) {
            "repeat_one" -> Step(films[at])
            "sequence" -> films.getOrNull(at + 1)?.let(::Step) ?: Step(page = more)
            "repeat_all" -> films.getOrNull(at + 1)?.let(::Step) ?: more?.let { Step(page = it) } ?: Step(films[0])
            "shuffle" -> {
                seen.add(current)
                val left = films.filter { it.address !in seen }
                if (left.isEmpty() && more != null) return Step(page = more)
                // Everything was shown: another round, but not the same film twice in a row.
                if (left.isEmpty()) { seen.clear(); seen.add(current) }
                val choice = left.ifEmpty { films.filter { it.address != current } }.ifEmpty { films }
                Step(choice[pick(choice.size)])
            }
            else -> Step()
        }
    }

    fun append(page: List<Film>, next: JSONObject?) {
        val known = films.mapTo(HashSet()) { it.address }
        films.addAll(page.filter { known.add(it.address) })
        more = next
    }

    companion object {
        const val FILE = "window_queue.json"

        /** What quest_hybrid.gd left beside the film it sent; null without one. */
        fun read(directory: File): WindowQueue? = runCatching {
            val sent = JSONObject(File(directory, FILE).readText())
            WindowQueue(films(sent.getJSONArray("films")), sent.optJSONObject("more"))
        }.getOrNull()

        private fun films(rows: JSONArray) = (0 until rows.length()).map(rows::getJSONObject)
            .map { Film(it.getString("uri"), it.getString("name"), it.optString("title").ifEmpty { it.getString("name") }) }
            .filter { WindowFilm.carries(it.address) && WindowListing.plays(it.name) }
    }
}
