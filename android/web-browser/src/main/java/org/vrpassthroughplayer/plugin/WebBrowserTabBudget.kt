package org.vrpassthroughplayer.plugin

/** Decide before mutating any Gecko sessions. A popup must keep its opener alive. */
internal object WebBrowserTabBudget {
    const val MAX_TABS = 4
    enum class Request { NEW_TAB, NEW_WINDOW, POPUP, WAKE }
    enum class Memory { NORMAL, TIGHT, LOW }
    data class LiveTab(val id: Int, val touched: Long, val visible: Boolean, val restorable: Boolean,
        val linked: Boolean, val input: Boolean, val held: Boolean) {
        val canPark get() = restorable && !linked && !input && !held
    }
    data class Plan(val park: Int? = null, val error: String? = null)

    fun target(windows: Int, limit: Int) = maxOf(2, windows).coerceAtMost(limit)

    // Moving a foreground tab to an occupied window may uncover a sleeping page at
    // the source while the moved tab stays protected. Neither window count changes.
    fun layoutNeedsHeadroom(windows: Int, nextWindows: Int, live: Int, nextLive: Int) =
        nextWindows > windows || nextLive > maxOf(2, nextWindows, live)

    fun plan(request: Request, tabs: Int, live: List<LiveTab>, windows: Int, limit: Int,
        memory: Memory, replacing: Int? = null): Plan {
        if (request != Request.WAKE) {
            if (tabs >= MAX_TABS) return Plan(error = "tab_limit")
            if (memory == Memory.LOW || (request == Request.NEW_WINDOW && memory != Memory.NORMAL))
                return Plan(error = "tabs_memory")
        }
        val nextWindows = windows + if (request == Request.NEW_WINDOW) 1 else 0
        if (live.size < target(nextWindows, limit)) return Plan()

        // Prefer an older background page to the current page even when switching tabs.
        val candidate = live.filter { it.canPark && !it.visible }.minByOrNull { it.touched }
            ?: live.firstOrNull { it.id == replacing && it.canPark &&
                (request == Request.NEW_TAB || request == Request.WAKE) }
        if (candidate != null) return Plan(park = candidate.id)

        // A protected pair (e.g. a Bilibili popup and its opener) can fill the usual
        // two slots. Allow the extra live session only within the device's hard limit.
        if (live.size >= limit) return Plan(error = "tabs_busy")
        if (memory != Memory.NORMAL) return Plan(error = "tabs_memory")
        return Plan()
    }
}
