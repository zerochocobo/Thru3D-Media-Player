package org.vrpassthroughplayer.plugin

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SidecarDanmakuTest {
    @get:Rule val folder = TemporaryFolder()
    private val valid = """<i><d p="1.25,1,25,16777215,0,0,user,0">开始</d></i>"""

    @Test fun localDiscoveryKeepsTheSubtitleSlotsAndSkipsOrdinaryXml() {
        val video = folder.newFile("片名.S01E03.mkv")
        folder.newFile("片名.S01E03.xml").writeText("<movie><title>剧名</title></movie>")
        val file = folder.newFile("片名.S01E03.DANMU.XML").apply { writeText(valid) }
        folder.newFile("片名.S01E04.xml").writeText(valid)
        repeat(8) { folder.newFile("片名.S01E03.$it.ass").writeText("subtitle") }
        val sidecar = SidecarDanmaku()
        val tracks = SidecarSubtitles.forLocal(video, danmaku = sidecar)
        assertEquals(8, tracks.size)
        assertTrue(tracks.all { it.title.endsWith(".ass") })
        val released = mutableListOf<String>()
        val packets = sidecar.load({ released.add(it) }) { false }
        assertEquals(listOf("片名.S01E03.xml", file.name), released.map { java.io.File(it).name })
        assertEquals(1250, JSONObject(packets.getValue(1)).getJSONArray("items").getJSONArray(0).getInt(0))
    }

    @Test fun oneDirectoryReadAndNoStreamUntilTheWorkerRuns() {
        val opened = mutableListOf<String>()
        val file = folder.newFile("a.xml").apply { writeText(valid) }
        val sidecar = SidecarDanmaku()
        var listings = 0
        val tracks = SidecarSubtitles.forDirectoryVideo("a.mp4",
            list = { listings++; listOf("a.danmaku.xml", "a.xml", "a.srt", "ab.xml", "a.bak.xml") },
            isDirectory = { _, _ -> false }, danmaku = sidecar,
            open = { _, name -> opened.add(name); SidecarSubtitles.Track(file.absolutePath, name) })
        assertEquals(listOf("a.srt"), tracks.map { it.title })
        assertEquals(listOf("a.srt"), opened)
        assertTrue(sidecar.load({}) { false }.isNotEmpty())
        assertEquals(listOf("a.srt", "a.xml"), opened)
        assertEquals(1, listings)
    }

    @Test fun missingAmbiguousOrUnrelatedFilesAreIgnored() {
        val sidecar = SidecarDanmaku()
        sidecar.discover("a.mkv", listOf("a.srt", "a.弹幕.ass", "a.json", "a.xml.bak", "a.xml/", "other.xml",
            "a.xml", "A.XML", "a.part2.xml", "sub/a.xml", "a01.xml")) { error("not a match") }
        assertFalse(sidecar.pending)
        assertFalse(SidecarSubtitles.supportedFile("a.xml"))
        assertTrue(sidecar.load({}) { false }.isEmpty())
    }

    @Test fun cloudUsesOnlyUniqueNonemptyFilesAndRetiresLeasesEvenOnFailure() {
        val bad = folder.newFile("broken.xml").apply { writeText("<i><d>") }
        val good = folder.newFile("ok.xml").apply { writeText(valid) }
        val raw = listOf(CloudFile("a.xml", false, 1, "one"), CloudFile("a.xml", false, 1, "two"),
            CloudFile("a.danmu.xml", true, 1, "folder"), CloudFile("a.彈幕.xml", false, 0, "empty"),
            CloudFile("a.danmaku.xml", false, bad.length(), bad.absolutePath),
            CloudFile("a.弹幕.xml", false, good.length(), good.absolutePath))
        val sidecar = SidecarDanmaku()
        val opened = mutableListOf<String>()
        val released = mutableListOf<String>()
        assertTrue(SidecarSubtitles.forCloud("/a.mkv", raw, danmaku = sidecar) { opened.add(it.id); it.id }.isEmpty())
        assertTrue(sidecar.load({}) { true }.isEmpty())
        assertTrue(opened.isEmpty())
        assertTrue(sidecar.load({ released.add(it) }) { false }.isNotEmpty())
        assertEquals(listOf(bad.absolutePath, good.absolutePath), opened)
        assertEquals(opened, released)
    }

    @Test fun packetsUseAbsoluteMillisecondsWithSortedTextAndRgbAcrossGaps() {
        val xml = """<?xml version="1.0" encoding="UTF-8"?>
            <i><chatid>1</chatid>
            <d p="720,5,25,0,0,0,u,0"><![CDATA[黑色 <3]]></d>
            <d p="359.999,4,25,16711680,0,0,u,0">A&amp;B &#x1F600;</d>
            <d p="0,1,25,255">片头</d>
            <d p="0,7,25,0">advanced</d><d p="0,1,25,0,0,1">subtitle</d>
            <d p="3,1,25,0"><span>nested</span></d>
            <d p="NaN,1,25,0">bad time</d><d p="3,1,25,16777216">bad color</d>
            <d p="1,1,25,0">   </d><d>no time</d>
            </i>"""
        val packets = SidecarDanmaku.parse(("\uFEFF" + xml).toByteArray())
        assertEquals(setOf(1, 3), packets.keys)
        val first = JSONObject(packets.getValue(1)).getJSONArray("items")
        assertEquals(2, first.length())
        assertEquals(0, first.getJSONArray(0).getInt(0))
        assertEquals(359999, first.getJSONArray(1).getInt(0))
        assertEquals("A&B 😀", first.getJSONArray(1).getString(1))
        assertEquals(0xff0000, first.getJSONArray(1).getInt(2))
        val later = JSONObject(packets.getValue(3)).getJSONArray("items").getJSONArray(0)
        assertEquals(720000, later.getInt(0))
        assertEquals("黑色 <3", later.getString(1))
        assertEquals(0, later.getInt(2))
    }

    @Test fun invalidEmptyOrUnsafeXmlNeverMakesTheControlAvailable() {
        for (xml in listOf("", "<i/>", "<i><d p='-1,1,25,0'>invalid</d></i>",
                "<movie>$valid</movie>", valid.dropLast(4), "<!DOCTYPE i [<!ENTITY test 'a'>]>$valid")) {
            val file = folder.newFile().apply { writeText(xml) }
            val sidecar = SidecarDanmaku()
            sidecar.discover("a.mp4", listOf("a.xml")) { file.absolutePath }
            assertTrue(sidecar.load({}) { false }.isEmpty())
        }
    }
}
