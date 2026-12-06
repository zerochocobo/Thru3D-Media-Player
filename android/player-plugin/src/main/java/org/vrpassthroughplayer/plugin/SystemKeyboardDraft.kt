package org.vrpassthroughplayer.plugin

import android.app.Activity
import android.text.Editable
import android.text.TextWatcher
import android.view.View
import android.view.ViewGroup
import android.util.Log
import android.widget.EditText
import org.godotengine.godot.input.GodotEditText
import org.json.JSONObject

/**
 * The text the system keyboard actually holds. Godot 4.7.2's input bridge only replays each
 * Android edit as Backspace/character keys at Godot's own caret; a caret the user moves inside
 * the system keyboard's field never reaches Godot, so mid-name edits land in the wrong place
 * (user, 2026-11-29: rename showed ABC001_TB_360 on the keyboard but saved ABC001_LR_1TB80).
 * This watcher keeps the engine's hidden EditText content and selection for Godot to adopt.
 */
internal class SystemKeyboardDraft(private val activity: () -> Activity?) {
    @Volatile private var text = ""
    @Volatile private var caret = 0
    @Volatile private var revision = 0L
    @Volatile private var attached: EditText? = null
    @Volatile private var attaching = false
    private var logged = false

    private val watcher = object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
        // onTextChanged runs right after Godot's own watcher queued the replayed keys, so the
        // draft is current before the render thread applies them.
        override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = capture(s, start + count)
        override fun afterTextChanged(s: Editable?) = Unit
    }

    private fun capture(value: CharSequence?, end: Int) {
        val content = value?.toString() ?: ""
        text = content
        caret = content.codePointCount(0, end.coerceIn(0, content.length))
        revision++
    }

    /** Edits seen so far; the PICO keyboard watcher only needs to know that one happened. */
    val edits: Long get() = revision

    /** JSON {ready, revision, text, caret}; caret counts code points like Godot's String. */
    fun read(): String {
        if (attached == null) attach()
        return JSONObject().put("ready", attached != null).put("revision", revision)
            .put("text", text).put("caret", caret).toString()
    }

    private fun attach() {
        val host = activity() ?: return
        if (attaching) return
        attaching = true
        host.runOnUiThread {
            try {
                if (attached == null) {
                    val edit = find(host.window?.decorView)
                    if (edit != null) {
                        edit.addTextChangedListener(watcher)
                        attached = edit
                        capture(edit.text, edit.selectionEnd)
                    }
                    if (!logged) { logged = true; Log.i("QuestKeyboardDraft", "engine_field_found=${edit != null}") }
                }
            } finally { attaching = false }
        }
    }

    private fun find(view: View?): EditText? {
        if (view is GodotEditText) return view
        if (view !is ViewGroup) return null
        for (index in 0 until view.childCount) find(view.getChildAt(index))?.let { return it }
        return null
    }

    fun close() {
        val edit = attached ?: return
        attached = null
        activity()?.runOnUiThread { edit.removeTextChangedListener(watcher) }
    }
}
