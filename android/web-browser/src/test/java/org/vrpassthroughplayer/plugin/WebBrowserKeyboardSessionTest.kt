package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class WebBrowserKeyboardSessionTest {
    @Test fun delayedKeystrokeCannotCrossInputsOnTheSamePage() {
        val session = WebBrowserKeyboardSession()
        val search = session.open(1, 10, 3)
        assertTrue(session.accepts(search))
        val password = session.open(1, 10, 3)
        assertFalse(session.accepts(search))
        assertTrue(session.accepts(password))
        assertNotEquals(search.epoch, password.epoch)
    }
    @Test fun tabMovesNavigationAndTeardownRevokeQueuedCommands() {
        val session = WebBrowserKeyboardSession()
        val first = session.open(1, 10, 3)
        val navigated = session.open(1, 10, 4)
        assertFalse(session.accepts(first))
        val moved = session.open(2, 10, 4)
        assertFalse(session.accepts(navigated))
        assertFalse(session.accepts(moved.copy(tab = 11)))
        session.close()
        assertFalse(session.accepts(moved))
        val reopened = session.open(2, 10, 4)
        assertFalse(session.accepts(moved))
        assertTrue(session.accepts(reopened))
    }
    @Test fun pageFocusAndContentChangesCannotOpenAClosedKeyboard() {
        val session = WebBrowserKeyboardSession()
        assertFalse(session.renews(10, 1000)) // a page that focuses its search box as it loads
        session.open(1, 10, 3)
        assertTrue(session.renews(10, 1000))
        assertFalse(session.renews(11, 1000))
        session.close() // the viewer put it away; the field still has the focus
        assertFalse(session.renews(10, 1001))
    }
    @Test fun keyboardFollowsThePageToItsNextFieldOnly() {
        val session = WebBrowserKeyboardSession()
        val first = session.open(1, 10, 3)
        session.leave(10, 1000)
        assertNull(session.target)
        assertFalse(session.accepts(first))
        assertTrue(session.renews(10, 1010))
        assertFalse(session.renews(11, 1010))
        assertFalse(session.renews(10, 1301)) // a page that takes the focus back later
        // Gecko may report the same loss twice (blur, then hide): the second ends nothing.
        session.leave(10, 1020)
        assertTrue(session.renews(10, 1100))
        session.close()
        assertFalse(session.renews(10, 1100))
        session.leave(10, 2000) // nothing was open
        assertFalse(session.renews(10, 2000))
    }
}
