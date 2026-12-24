package org.vrpassthroughplayer.plugin

import android.content.Context
import org.json.JSONObject
import java.util.Locale

/**
 * The Godot setting is mirrored here so recreated native activities keep the same language.
 * The languages and their texts are the player's own files (app/godot/i18n), packaged as assets.
 */
internal object UiLanguage {
    @Volatile private var languages: List<JSONObject>? = null
    @Volatile private var catalog: Pair<String, JSONObject>? = null

    fun parse(json: String): List<JSONObject> = JSONObject(json).getJSONArray("languages").let { list ->
        (0 until list.length()).map(list::getJSONObject) }

    private fun languages(context: Context): List<JSONObject> = languages ?: synchronized(this) {
        languages ?: runCatching { parse(asset(context, "languages.json")) }.getOrNull()?.also { languages = it }
    } ?: emptyList()

    private fun asset(context: Context, path: String) =
        context.assets.open(path).bufferedReader(Charsets.UTF_8).use { it.readText() }

    fun setChoice(context: Context, value: String) {
        val known = languages(context).any { it.getString("id") == value }
        context.getSharedPreferences("ui_language", Context.MODE_PRIVATE).edit()
            .putString("choice", if (known) value else "auto").apply()
    }

    /** The same rules as i18n.gd: an explicit script takes precedence over the country. */
    fun resolve(languages: List<JSONObject>, choice: String, locale: String): String {
        if (languages.any { it.getString("id") == choice }) return choice
        val parts = locale.replace('-', '_').lowercase(Locale.ROOT).split('_')
        val found = languages.filter { it.getString("code") == parts.first() }
        if (found.isEmpty()) return "en"
        val plain = (found.firstOrNull { !it.has("script") } ?: found.first()).getString("id")
        found.firstOrNull { it.optString("script") in parts }?.let { return it.getString("id") }
        if (parts.drop(1).any { it.length == 4 }) return plain
        return found.firstOrNull { entry -> entry.optJSONArray("regions")?.let { regions ->
            (0 until regions.length()).any { regions.getString(it) in parts } } == true }?.getString("id") ?: plain
    }

    fun current(context: Context): String = resolve(languages(context),
        context.getSharedPreferences("ui_language", Context.MODE_PRIVATE).getString("choice", "auto") ?: "auto",
        context.resources.configuration.locales[0].toLanguageTag())

    fun tr(context: Context, english: String, simplified: String): String {
        val language = current(context)
        if (language == "en") return english
        val data = catalog?.takeIf { it.first == language } ?: synchronized(this) {
            catalog?.takeIf { it.first == language }
                ?: runCatching { language to JSONObject(asset(context, "ui/$language.json")) }.getOrNull()?.also { catalog = it }
        }
        val fallback = if (language == "zh") simplified else english
        return data?.second?.optString(english, fallback) ?: fallback
    }
}
