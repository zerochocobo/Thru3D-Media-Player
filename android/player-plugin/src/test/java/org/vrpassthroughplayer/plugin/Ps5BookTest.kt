package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class Ps5BookTest {
    private val a = "5c9666a1b2c3"
    private val b = "5c9666d4e5f6"
    private fun on(id: String, name: String = "") = Ps5Answer(Ps5Wake.Power.ON,id,name,around = true)
    private fun asked(id: String) = Ps5Answer(Ps5Wake.Power.ON,id)
    private fun Ps5Book.keyAt(ip: String) = find(ip)?.key
    private fun Ps5Book.again() = Ps5Book(text())

    @Test fun keysOfEarlierVersionsAreKept() {
        val book = Ps5Book("""{"192.168.1.5":"KEY1","10.0.0.9":"KEY2"}""")
        assertEquals("KEY1", book.keyAt("192.168.1.5"))
        assertEquals("KEY2", book.keyAt("10.0.0.9"))
        assertEquals(setOf("192.168.1.5","10.0.0.9"), book.again().addresses().toSet())
        assertTrue(Ps5Book("").consoles.isEmpty())
        // An earlier version that was installed again wrote its own entry beside the list.
        val mixed = Ps5Book(JSONObject(book.text()).put("192.168.1.5","KEY3").toString())
        assertEquals("KEY3", mixed.keyAt("192.168.1.5"))
        assertEquals("KEY2", mixed.keyAt("10.0.0.9"))
    }

    @Test fun aPairingFollowsTheConsoleToItsNewAddress() {
        val book = Ps5Book("""{"192.168.1.5":"KEY"}""")
        assertTrue("Learns which console it is",book.seen("192.168.1.5",on(a.uppercase(),"PS5-123")))
        assertFalse("Nothing new",book.seen("192.168.1.5",on(a,"PS5-123")))
        val later = book.again()
        assertEquals("PS5-123", later.find("192.168.1.5")!!.name)
        assertTrue(later.seen("192.168.1.77",on(a,"PS5-123")))
        assertEquals("KEY", later.keyAt("192.168.1.77"))
        assertEquals(listOf("192.168.1.77"), later.addresses())
    }

    @Test fun consolesThatSwapAddressesKeepTheirKeys() {
        val book = Ps5Book("")
        book.pair("192.168.1.5","KEYA",a,"Living room")
        book.pair("192.168.1.6","KEYB",b)
        book.seen("192.168.1.5",on(b))
        assertEquals("KEYB", book.keyAt("192.168.1.5"))
        book.seen("192.168.1.6",on(a))
        assertEquals("KEYA", book.keyAt("192.168.1.6"))
        assertEquals(2, book.addresses().size)
    }

    @Test fun anAddressTakenByAnUnknownConsoleIsNotPaired() {
        val book = Ps5Book("")
        book.pair("192.168.1.5","KEYA",a)
        assertTrue(book.seen("192.168.1.5",on(b)))
        assertNull(book.find("192.168.1.5"))
        // Its own pairing waits until it is seen again.
        assertTrue(book.again().apply { seen("192.168.1.8",on(a)) }.keyAt("192.168.1.8") == "KEYA")
    }

    @Test fun anAddressFromOutsideStaysBesideTheOneAtHome() {
        val book = Ps5Book("")
        book.pair("192.168.1.5","KEY",a)
        assertTrue(book.link("203.0.113.7","192.168.1.5"))
        assertTrue(book.link("100.101.102.103","192.168.1.5"))
        assertFalse(book.link("203.0.113.8","192.168.1.99"))
        book.seen("192.168.1.9",on(a))
        assertEquals(setOf("203.0.113.7","100.101.102.103","192.168.1.9"), book.addresses().toSet())
        assertEquals(1, book.consoles.size)
        // Asked at one address it says nothing about the others.
        book.seen("203.0.113.7",asked(a))
        assertEquals(3, book.addresses().size)
        book.forget("203.0.113.7")
        assertEquals("KEY", book.keyAt("192.168.1.9"))
        book.forget("100.101.102.103")
        book.forget("192.168.1.9")
        assertTrue(book.consoles.isEmpty())
    }

    @Test fun pairingAgainReplacesTheKey() {
        val book = Ps5Book("""{"192.168.1.5":"OLD"}""")
        book.pair("192.168.1.5","NEW",a,"PS5-123\n")
        assertEquals("NEW", book.keyAt("192.168.1.5"))
        assertEquals("PS5-123", book.find("192.168.1.5")!!.name)
        book.pair("192.168.1.5","NEWER","000000000000")
        assertEquals(listOf("NEWER"), book.consoles.map { it.key })
        assertEquals("An id of zeros is none",a,book.consoles[0].id)
        // Paired at two addresses by an earlier version: one console, with the key that stands where it answers.
        val twice = Ps5Book("""{"192.168.1.5":"OLD","192.168.1.6":"NEW"}""")
        twice.seen("192.168.1.5",asked(a))
        twice.seen("192.168.1.6",on(a))
        assertEquals(listOf("NEW"), twice.consoles.map { it.key })
        assertEquals(listOf("192.168.1.6"), twice.addresses())
    }

    @Test fun aNameStaysWithItsConsole() {
        val book = Ps5Book("")
        book.pair("192.168.1.5","KEY",a)
        assertTrue(book.link("ps5.example.com","192.168.1.5"))
        assertTrue(book.link("2001:db8::7","192.168.1.5"))
        // At home it moves. What was typed for reaching it from outside stays, in any form.
        val later = book.again()
        later.seen("192.168.1.9",on(a))
        assertEquals(setOf("ps5.example.com","2001:db8::7","192.168.1.9"), later.addresses().toSet())
        assertEquals("KEY", later.keyAt("ps5.example.com"))
        later.seen("ps5.example.com",asked(b))
        assertNull("The name leads to another console now",later.find("ps5.example.com"))
    }
}
