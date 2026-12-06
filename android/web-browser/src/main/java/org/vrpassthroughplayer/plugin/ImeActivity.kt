package org.vrpassthroughplayer.plugin

import android.os.Build
import android.view.KeyEvent
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper

/**
 * Counts edits the system keyboard sends to Gecko fields. On PICO, Godot cannot see the
 * keyboard while it holds focus; an edit right after a click it judged "outside the
 * keyboard" means its keyboard estimate is wrong, so it must not close the keyboard.
 * Only wraps on PICO so other headsets keep Gecko's connection untouched.
 */
object ImeActivity {
    @Volatile var count = 0L
        private set
    val enabled: Boolean = Build.MANUFACTURER.contains("pico", true) || Build.BRAND.contains("pico", true)

    fun mark() { count++ }

    fun wrap(connection: InputConnection?): InputConnection? =
        if (!enabled || connection == null) connection else Counted(connection)

    private class Counted(target: InputConnection) : InputConnectionWrapper(target, true) {
        override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean { mark(); return super.commitText(text, newCursorPosition) }
        override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean { mark(); return super.setComposingText(text, newCursorPosition) }
        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean { mark(); return super.deleteSurroundingText(beforeLength, afterLength) }
        override fun sendKeyEvent(event: KeyEvent?): Boolean { mark(); return super.sendKeyEvent(event) }
        override fun performEditorAction(editorAction: Int): Boolean { mark(); return super.performEditorAction(editorAction) }
    }
}
