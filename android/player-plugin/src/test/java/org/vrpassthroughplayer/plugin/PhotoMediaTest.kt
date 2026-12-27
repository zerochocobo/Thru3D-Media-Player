package org.vrpassthroughplayer.plugin

import org.junit.Assert.*
import org.junit.Test

class PhotoMediaTest {
    @Test fun newFormatsKeepTheirImageKindAcrossSourcesAndLiteralNames() {
        for(ext in listOf("avif","avifs","gif","apng","dng","cr2","cr3","nef","nrw","arw","raf","rw2","orf","pef","srw","insp")) {
            assertTrue(MediaKinds.image("smb://host/photos/图.$ext?token=1"))
            assertEquals("image",MediaKinds.fileNameKind("照片 #1?.${ext.uppercase()}"))
            assertTrue(MediaKinds.supportedFileName("照片 #1?.${ext.uppercase()}"))
            assertFalse(MediaKinds.image("image.$ext.exe"))
        }
        assertFalse(MediaKinds.image("unknown.raw"))
    }
    @Test fun lensPhotosAreToldByTheirEndAndNothingElse() {
        val magic = "8db42d694ccc418790edff439fe026bf".toByteArray()
        val jpeg = byteArrayOf(0xff.toByte(), 0xd8.toByte())
        val file = java.io.File.createTempFile("lenses", ".jpg")
        try {
            fun with(vararg parts: ByteArray) = file.apply { writeBytes(parts.reduce { a, b -> a + b }) }
            assertTrue(InsvPhoto.candidate(with(jpeg, ByteArray(2000), magic)))
            assertFalse(InsvPhoto.candidate(with(jpeg, ByteArray(2000), magic, ByteArray(1))))
            assertFalse(InsvPhoto.candidate(with(ByteArray(2002), magic)))
            assertFalse(InsvPhoto.candidate(with(jpeg, magic)))
        } finally { file.delete() }
        assertFalse(InsvPhoto.candidate(java.io.File("missing.insp")))
        assertFalse(InsvPhoto.candidate(ByteArray(0), magic))
    }
    @Test fun mixedSourcesKeepPhotoKinds() {
        for (name in listOf("photo.JPG", "portrait.jpeg", "alpha.png", "photo.webp?token=1#view", "spatial.HEIC", "camera.heif?token=1", "sky.TIF", "sky.tiff?token=1")) {
            assertTrue(name, MediaKinds.supported(name))
            assertEquals("image", MediaKinds.kind(name))
        }
        assertEquals("video", MediaKinds.kind("movie.mp4?cover=a.jpg"))
        assertFalse(MediaKinds.supported("image.jpg.exe"))
        assertFalse(MediaKinds.supported("document.svg"))
    }
    @Test fun tiffFileNamesSurviveLocalSmbAndCloudClassification() {
        for (name in listOf("/Pictures/星空.tif", "smb://host/share/sky.TIFF", "cloud://provider/sky.tif", "https://cdn.example.org/sky.tiff?download=1",
            "file:///Pictures/天空.HDR", "smb://saved/share/sky.exr", "cloud://provider/sky.rgbe", "cloud://provider/sky.EXR")) {
            assertTrue(name, MediaKinds.image(name))
            assertEquals("image", MediaKinds.kind(name))
        }
        assertEquals("image", MediaKinds.fileNameKind("星空 #1?.TIFF"))
        assertTrue(MediaKinds.supportedFileName("星空 #1?.TIFF"))
        assertFalse(MediaKinds.image("sky.tif.exe"))
    }
    @Test fun dlnaPhotosUseFullImageAndDoNotStealVideoCovers() {
        val entries = DlnaClient.didl("""<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">
          <item id="1"><dc:title>Photo</dc:title><upnp:class>object.item.imageItem.photo</upnp:class>
            <res protocolInfo="http-get:*:image/jpeg:*" resolution="160x80">http://host/thumb</res>
            <res protocolInfo="http-get:*:image/jpeg:*" resolution="8192x4096">http://host/full</res></item>
          <item id="2"><dc:title>Film</dc:title><upnp:class>object.item.videoItem</upnp:class>
            <res protocolInfo="http-get:*:image/jpeg:*">http://host/cover.jpg</res>
            <res protocolInfo="http-get:*:video/mp4:*">http://host/video</res></item>
        </DIDL-Lite>""")
        assertEquals(2, entries.length())
        assertEquals("image", entries.getJSONObject(0).getString("kind"))
        assertEquals("http://host/full", entries.getJSONObject(0).getString("uri"))
        assertEquals("video", entries.getJSONObject(1).getString("kind"))
        assertEquals("http://host/video", entries.getJSONObject(1).getString("uri"))
    }
}
