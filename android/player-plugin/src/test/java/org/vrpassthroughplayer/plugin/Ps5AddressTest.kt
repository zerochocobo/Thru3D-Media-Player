package org.vrpassthroughplayer.plugin

import java.net.InetAddress
import org.junit.Assert.*
import org.junit.Test

class Ps5AddressTest {
    private fun at(vararg text: String) = text.map { InetAddress.getByName(it) }.toTypedArray()

    @Test fun whatIsAnAddress() {
        for (ip in listOf("192.168.1.5","10.0.0.1","172.31.0.1")) { assertTrue(Ps5Address.valid(ip)); assertTrue(ip,Ps5Address.home(ip)) }
        for (ip in listOf("203.0.113.7","100.101.102.103","172.32.0.1","223.1.1.1")) { assertTrue(Ps5Address.valid(ip)); assertFalse(ip,Ps5Address.home(ip)) }
        for (ip in listOf("2001:db8::7","2001:db8:1:2:3:4:5:6","fd7a:115c:a1e0::1","64:ff9b::cb00:7107")) {
            assertTrue(ip,Ps5Address.valid(ip)); assertFalse(ip,Ps5Address.home(ip)); assertFalse(ip,Ps5Address.named(ip))
        }
        for (name in listOf("ps5.example.com","my-home.ddns.net","ps5.lan","1.2.3.4.nip.io","xn--fiqs8s.xn--p1ai")) {
            assertTrue(name,Ps5Address.valid(name)); assertTrue(name,Ps5Address.named(name)); assertFalse(name,Ps5Address.home(name))
        }
        for (ip in listOf("","0.0.0.0","127.0.0.1","169.254.3.4","224.0.0.1","255.255.255.255","1.2.3","1.2.3.256","01.2.3.4","a.b.c.d",
            "version","consoles","::","::1","fe80::1","ff02::1","::ffff:192.168.1.5","2001:db8","2001:db8::1::2","2001:db8:1:2:3:4:5:6:7",
            "2001:db8:1:2:3:4:5::6:7","20011:db8::1","2001:db8::g","2001:db8::1%wlan0",":2001:db8::1","ps5..com","-ps5.com","ps5-.com",
            "ps5.com:9295","http://ps5.com","ps 5.com","ps5.com/","a".repeat(64)+".com","${"abcdefgh.".repeat(29)}com"))
            assertFalse(ip,Ps5Address.valid(ip))
    }

    @Test fun anAddressIsNotLookedUp() {
        val never: (String) -> Array<InetAddress> = { throw AssertionError(it) }
        assertArrayEquals(at("192.168.1.5"), Ps5Address.all("192.168.1.5",names = never).toTypedArray())
        assertArrayEquals(at("2001:db8::7"), Ps5Address.all("2001:db8::7",names = never).toTypedArray())
        assertTrue(Ps5Address.all("::1",names = never).isEmpty())
    }

    @Test fun aNameLeadsToItsAddresses() {
        val name = "ps5.example.com"
        assertArrayEquals(at("203.0.113.7","2001:db8::7"), Ps5Address.all(name) { at("2001:db8::7","127.0.0.1","::1","fe80::1","0.0.0.0","203.0.113.7") }.toTypedArray())
        assertTrue("Unknown",Ps5Address.all(name) { throw java.net.UnknownHostException(it) }.isEmpty())
        val start = System.nanoTime()
        assertTrue("No answer",Ps5Address.all(name,100) { Thread.sleep(5000); at("203.0.113.7") }.isEmpty())
        assertTrue((System.nanoTime()-start)/1_000_000 < 2000)
    }

    @Test fun theAddressThatReachesTheConsoleIsTaken() {
        val (v4,v6) = at("203.0.113.7","2001:db8::7")
        val both = listOf(v4,v6)
        val never: (InetAddress) -> Boolean = { throw AssertionError(it) }
        assertNull(Ps5Address.pick(emptyList(),never,never))
        assertEquals("One is used as it is",v4,Ps5Address.pick(listOf(v4),never,never))
        assertEquals(v6, Ps5Address.pick(both,{ it == v6 },never))
        assertEquals("Streams, but does not answer",v6,Ps5Address.pick(both,{ false },{ it == v6 }))
        assertEquals(v4, Ps5Address.pick(both,{ false },{ false }))
    }
}
