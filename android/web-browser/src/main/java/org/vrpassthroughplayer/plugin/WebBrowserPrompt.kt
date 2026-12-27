package org.vrpassthroughplayer.plugin

import org.json.JSONArray
import org.json.JSONObject
import org.mozilla.geckoview.Autocomplete
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoSession.PromptDelegate

/**
 * Page dialogs Gecko hands to the embedder: `<select>` lists, alert() and confirm().
 * Without a prompt delegate Gecko silently drops them, so a page's drop-down never opens.
 * Godot draws the open prompt from [json] and answers with its id; the page waits meanwhile.
 */
class WebBrowserPrompt private constructor(val id: Long, val prompt: PromptDelegate.BasePrompt?, val json: JSONObject,
    /** A question of ours that is no Gecko prompt, answered once. */
    private var decide: ((Boolean) -> Unit)? = null) {
    val result by lazy { GeckoResult<PromptDelegate.PromptResponse>() }

    fun answer(response: JSONObject): Boolean {
        if (prompt == null) return decided(response.optString("response") == "confirm")
        if (prompt.isComplete) return false
        val reply = when (val item = prompt) {
            is PromptDelegate.ChoicePrompt -> {
                if (response.optString("response") != "confirm") item.dismiss()
                else {
                    val allowed = enabledIds(json)
                    val ids = response.optJSONArray("ids") ?: JSONArray()
                    val chosen = (0 until minOf(ids.length(), MAX_ITEMS)).map { ids.optString(it) }.filter { it in allowed }.distinct()
                    when {
                        item.type == PromptDelegate.ChoicePrompt.Type.MULTIPLE -> item.confirm(chosen.toTypedArray())
                        chosen.size == 1 -> item.confirm(chosen[0])
                        else -> return false
                    }
                }
            }
            is PromptDelegate.ButtonPrompt -> item.confirm(if (response.optString("response") == "confirm")
                PromptDelegate.ButtonPrompt.Type.POSITIVE else PromptDelegate.ButtonPrompt.Type.NEGATIVE)
            // Choosing a saved account names the option's index.
            is PromptDelegate.AutocompleteRequest<*> -> {
                val index = (response.optJSONArray("ids")?.optString(0) ?: "").toIntOrNull() ?: return false
                val option = item.options.getOrNull(index) ?: return false
                item.confirm(option)
            }
            else -> prompt.dismiss()
        }
        result.complete(reply)
        return true
    }

    fun dismiss() {
        if (prompt == null) { decided(false); return }
        if (prompt.isComplete) return
        result.complete(prompt.dismiss())
    }

    private fun decided(allowed: Boolean): Boolean {
        val answer = decide ?: return false
        decide = null; answer(allowed)
        return true
    }

    /** Plain fields of a Gecko choice, so the list layout can be tested without Gecko. */
    data class Option(val id: String, val label: String, val selected: Boolean, val disabled: Boolean,
        val separator: Boolean, val items: List<Option>?)

    companion object {
        const val MAX_ITEMS = 500
        private const val MAX_LABEL = 160
        private var next = 0L

        fun choice(prompt: PromptDelegate.ChoicePrompt): WebBrowserPrompt {
            val kind = if (prompt.type == PromptDelegate.ChoicePrompt.Type.MULTIPLE) "multiple" else "single"
            return WebBrowserPrompt(++next, prompt, JSONObject().put("kind", kind)
                .put("title", prompt.title.orEmpty().take(MAX_LABEL)).put("message", prompt.message.orEmpty().take(MAX_LABEL))
                .put("items", items(prompt.choices.orEmpty().map(::option))))
        }
        fun alert(prompt: PromptDelegate.AlertPrompt) = WebBrowserPrompt(++next, prompt, JSONObject().put("kind", "alert")
            .put("title", prompt.title.orEmpty().take(MAX_LABEL)).put("message", prompt.message.orEmpty().take(2000)))
        fun button(prompt: PromptDelegate.ButtonPrompt) = WebBrowserPrompt(++next, prompt, JSONObject().put("kind", "confirm")
            .put("title", prompt.title.orEmpty().take(MAX_LABEL)).put("message", prompt.message.orEmpty().take(2000)))

        /** Whether [site] may take over the headset (WebXR). Godot has the wording. */
        fun webVr(site: String, decide: (Boolean) -> Unit) = WebBrowserPrompt(++next, null,
            JSONObject().put("kind", "web_vr").put("title", site.take(MAX_LABEL)).put("message", ""), decide)

        /** Which saved account fills the form; the ids are option indexes. */
        fun loginSelect(prompt: PromptDelegate.AutocompleteRequest<Autocomplete.LoginSelectOption>): WebBrowserPrompt {
            val items = JSONArray()
            prompt.options.take(MAX_ITEMS).forEachIndexed { index, option ->
                items.put(JSONObject().put("id", index.toString()).put("label", option.value.username.orEmpty().take(MAX_LABEL))
                    .put("tip", WebBrowserLogins.site(option.value.origin)).put("selected", false).put("disabled", false)
                    .put("group", false).put("depth", 0).put("icon", "lock"))
            }
            return WebBrowserPrompt(++next, prompt, JSONObject().put("kind", "login_select")
                .put("title", WebBrowserLogins.site(prompt.options.firstOrNull()?.value?.origin.orEmpty())).put("message", "").put("items", items))
        }

        fun option(choice: PromptDelegate.ChoicePrompt.Choice): Option = Option(choice.id, choice.label.orEmpty(),
            choice.selected, choice.disabled, choice.separator, choice.items?.map(::option))

        /** `<optgroup>`s become an unselectable heading followed by their options; separators are dropped. */
        fun items(options: List<Option>): JSONArray {
            val result = JSONArray()
            fun add(list: List<Option>, depth: Int, groupDisabled: Boolean) {
                for (option in list) {
                    if (result.length() >= MAX_ITEMS) return
                    if (option.separator) continue
                    val group = option.items != null
                    result.put(JSONObject().put("id", option.id).put("label", option.label.trim().take(MAX_LABEL))
                        .put("selected", !group && option.selected).put("disabled", group || groupDisabled || option.disabled)
                        .put("group", group).put("depth", depth))
                    option.items?.let { add(it, depth + 1, groupDisabled || option.disabled) }
                }
            }
            add(options, 0, false)
            return result
        }

        fun enabledIds(json: JSONObject): Set<String> {
            val list = json.optJSONArray("items") ?: return emptySet()
            return (0 until list.length()).map { list.getJSONObject(it) }.filter { !it.optBoolean("disabled") }.map { it.optString("id") }.toSet()
        }
    }
}
