package org.vrpassthroughplayer.plugin

/**
 * No field contents: a lease identifies one editor, including focus changes within a page.
 *
 * Gecko restarts input for every focus and content change, the page's own included, and asks for a
 * keyboard (showSoftInput) only for the viewer's tap. As under a system keyboard, only the tap brings
 * the in-app keyboard up; a restart renews one that is already up ([renews]).
 */
internal class WebBrowserKeyboardSession {
    data class Target(val window: Int, val tab: Int, val navigation: Long, val epoch: Long)
    private var sequence = 0L
    @Volatile var target: Target? = null
        private set
    private var leftTab = 0
    private var leftAt = 0L
    fun open(window: Int, tab: Int, navigation: Long): Target =
        Target(window, tab, navigation, ++sequence).also { target = it; leftTab = 0 }
    fun close() { target = null; leftTab = 0 }
    /** The field lost focus. A page that moves on to its next field by itself (one box per digit) keeps the keyboard. */
    fun leave(tab: Int, now: Long) {
        if (target?.tab == tab) { leftTab = tab; leftAt = now }
        target = null
    }
    fun renews(tab: Int, now: Long): Boolean =
        target?.tab == tab || (leftTab == tab && now - leftAt in 0..HANDOVER_MS)
    fun accepts(candidate: Target): Boolean = target == candidate
    private companion object { const val HANDOVER_MS = 300L }
}
