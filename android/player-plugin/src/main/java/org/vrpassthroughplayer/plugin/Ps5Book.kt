package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject

/** What a console says about itself when asked. [around] when it answered a question to the whole network. */
internal data class Ps5Answer(val power: Ps5Wake.Power, val id: String = "", val name: String = "",
                              val around: Boolean = false)

/**
 * The consoles this headset is paired with. A console gives the same hardware id wherever it is asked, so a
 * pairing follows it to another address. One console can have several: at home and from outside.
 */
internal class Ps5Book(text: String) {
    class Console(var key: String, var id: String = "", var name: String = "", val at: MutableList<String> = mutableListOf())

    val consoles = mutableListOf<Console>()

    init {
        val root = JSONObject(text.ifEmpty { "{}" })
        root.optJSONArray("consoles")?.let { list ->
            for (i in 0 until list.length()) {
                val item = list.getJSONObject(i)
                val at = item.getJSONArray("at")
                consoles += Console(item.getString("key"),item.optString("id"),item.optString("name"),
                    MutableList(at.length()) { at.getString(it) })
            }
        }
        // Until January 2027 the keys stood under the address alone.
        for (ip in root.keys()) if (Ps5Address.v4(ip)) {
            consoles.forEach { it.at -= ip }
            consoles += Console(root.getString(ip),at = mutableListOf(ip))
        }
    }

    fun text(): String = JSONObject().put("consoles",JSONArray(consoles.map {
        JSONObject().put("key",it.key).put("id",it.id).put("name",it.name).put("at",JSONArray(it.at))
    })).toString()

    fun find(ip: String): Console? = consoles.firstOrNull { ip in it.at }

    fun addresses(): List<String> = consoles.flatMap { it.at }

    fun pair(ip: String, key: String, id: String = "", name: String = "") {
        val known = id(id)
        val console = consoles.firstOrNull { known.isNotEmpty() && it.id == known }
            ?: find(ip)?.takeIf { it.id.isEmpty() || known.isEmpty() }
            ?: Console(key).also { consoles += it }
        console.key = key
        if (known.isNotEmpty()) console.id = known
        if (name.isNotBlank()) console.name = name(name)
        move(ip,console)
    }

    /** The console that is paired at [from] can also be reached at [ip]. */
    fun link(ip: String, from: String): Boolean {
        move(ip,find(from) ?: return false)
        return true
    }

    /** A console goes with its last address. */
    fun forget(ip: String) {
        val console = find(ip) ?: return
        console.at -= ip
        if (console.at.isEmpty()) consoles -= console
    }

    /** Takes in which console answered at [ip]. True when that changed something worth saving. */
    fun seen(ip: String, said: Ps5Answer): Boolean {
        val id = id(said.id)
        if (id.isEmpty()) return false
        val before = text()
        val there = find(ip)
        var console = consoles.firstOrNull { it.id == id }
        if (there != null && there.id.isEmpty()) {
            if (console == null) console = there.also { it.id = id }
            else {
                // Paired twice, at two addresses. The key that stands at this one is the one in use.
                console.key = there.key
                for (old in there.at.toList()) move(old,console)
                consoles -= there
            }
        }
        if (console == null) there?.let { it.at -= ip } // another console has taken this address
        else {
            // It has one address at home. What was typed for reaching it from outside stays.
            if (said.around && Ps5Address.home(ip)) console.at.removeAll { it != ip && Ps5Address.home(it) }
            move(ip,console)
            if (said.name.isNotBlank()) console.name = name(said.name)
        }
        return text() != before
    }

    private fun move(ip: String, console: Console) {
        if (ip in console.at) return
        consoles.forEach { it.at -= ip }
        console.at += ip
    }

    companion object {
        private val ID = Regex("[0-9a-f]{12}")

        private fun id(text: String) = text.trim().lowercase().takeIf { ID.matches(it) && it.any { c -> c != '0' } }.orEmpty()

        fun name(text: String) = text.filter { !it.isISOControl() }.trim().take(32)
    }
}
