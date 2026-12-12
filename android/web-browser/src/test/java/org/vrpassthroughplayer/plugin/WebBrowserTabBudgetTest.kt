package org.vrpassthroughplayer.plugin

import org.junit.Assert.assertEquals
import org.junit.Test
import org.vrpassthroughplayer.plugin.WebBrowserTabBudget.LiveTab
import org.vrpassthroughplayer.plugin.WebBrowserTabBudget.Memory
import org.vrpassthroughplayer.plugin.WebBrowserTabBudget.Plan
import org.vrpassthroughplayer.plugin.WebBrowserTabBudget.Request

class WebBrowserTabBudgetTest {
    private val background = LiveTab(2, 10, visible = false, restorable = true, linked = false, input = false, held = false)
    private val current = background.copy(id = 3, visible = true, touched = 20)
    // Space Pro: tab 3 was opened by tab 2. Both are linked, neither has a pending form.
    private val pair = listOf(background.copy(linked = true), current.copy(linked = true))

    private fun plan(live: List<LiveTab>, request: Request = Request.POPUP, memory: Memory = Memory.NORMAL,
        limit: Int = 4, windows: Int = 1, tabs: Int = live.size, replacing: Int? = null) =
        WebBrowserTabBudget.plan(request, tabs, live, windows, limit, memory, replacing)

    @Test fun linkedPagesCanGrowToFourOnCapableDevices() {
        for (request in listOf(Request.POPUP, Request.NEW_TAB)) {
            var live = pair
            for (next in 4..5) {
                assertEquals(Plan(), plan(live, request, replacing = live.last().id))
                live = live.map { it.copy(visible = false) } + current.copy(id = next, linked = true)
            }
            assertEquals(Plan(error = "tab_limit"), plan(live, request))
        }
    }

    @Test fun aProtectedPairCannotGrowBeyondDeviceOrMemoryLimits() {
        assertEquals(Plan(error = "tabs_busy"), plan(pair, limit = 2))
        assertEquals(Plan(error = "tabs_memory"), plan(pair, memory = Memory.TIGHT))
        assertEquals(Plan(error = "tabs_memory"), plan(pair, memory = Memory.LOW))
        assertEquals(Plan(error = "tabs_memory"), plan(listOf(current), memory = Memory.LOW))
        assertEquals(Plan(error = "tab_limit"), plan(pair, tabs = 4, memory = Memory.LOW))
    }

    @Test fun ordinaryBackgroundPagesSleepBeforeAddingLiveSessions() {
        val older = background.copy(id = 1, touched = 1)
        for (memory in listOf(Memory.NORMAL, Memory.TIGHT)) {
            assertEquals(Plan(park = 2), plan(listOf(background, current), memory = memory))
            assertEquals(Plan(park = 1), plan(listOf(background, older, current), memory = memory))
            assertEquals(Plan(park = 4), plan(pair + background.copy(id = 4), memory = memory))
            assertEquals(Plan(park = 2), plan(listOf(background, current.copy(touched = 0)),
                Request.NEW_TAB, memory = memory, replacing = current.id))
        }
    }

    @Test fun movingAProtectedPageCanIncreaseLiveCountWithoutAddingAWindow() {
        assertEquals(true, WebBrowserTabBudget.layoutNeedsHeadroom(2, 2, live = 2, nextLive = 3))
        assertEquals(true, WebBrowserTabBudget.layoutNeedsHeadroom(1, 2, live = 2, nextLive = 2))
        assertEquals(false, WebBrowserTabBudget.layoutNeedsHeadroom(2, 2, live = 2, nextLive = 2))
        assertEquals(false, WebBrowserTabBudget.layoutNeedsHeadroom(2, 1, live = 3, nextLive = 3))
        assertEquals(false, WebBrowserTabBudget.layoutNeedsHeadroom(1, 1, live = 4, nextLive = 3))
    }

    @Test fun aPopupCannotParkItsOpenerOrAnotherVisibleWindow() {
        val visible = listOf(background.copy(visible = true), current)
        assertEquals(Plan(), plan(visible, windows = 2, replacing = current.id))
        assertEquals(Plan(error = "tabs_busy"), plan(visible, windows = 2, limit = 2))
        assertEquals(Plan(park = current.id), plan(visible, Request.NEW_TAB, windows = 2,
            limit = 2, replacing = current.id))
    }

    @Test fun inputPlaybackAndUnsavedHistoryAreNeverDiscarded() {
        for (protected in listOf(background.copy(input = true), background.copy(held = true),
            background.copy(restorable = false), background.copy(linked = true))) {
            val live = listOf(protected, current.copy(input = true))
            assertEquals(Plan(), plan(live, Request.NEW_TAB, replacing = current.id))
            assertEquals(Plan(error = "tabs_busy"), plan(live, Request.NEW_TAB, limit = 2, replacing = current.id))
        }
    }

    @Test fun wakingAnExistingTabDoesNotSpendAnotherTabSlot() {
        assertEquals(Plan(), plan(pair, Request.WAKE, tabs = 4))
        assertEquals(Plan(error = "tabs_memory"), plan(pair, Request.WAKE, tabs = 4, memory = Memory.TIGHT))
        assertEquals(Plan(park = current.id), plan(listOf(background.copy(input = true), current),
            Request.WAKE, tabs = 4, limit = 2, replacing = current.id))
    }

    @Test fun additionalVisibleWindowsKeepTheirOwnSlotsButRequireHeadroom() {
        val live = listOf(background, current)
        assertEquals(Plan(), plan(live, Request.NEW_WINDOW, windows = 2))
        assertEquals(Plan(error = "tabs_memory"), plan(live, Request.NEW_WINDOW, windows = 2, memory = Memory.TIGHT))
        assertEquals(Plan(), plan(listOf(current), memory = Memory.TIGHT))
    }
}
