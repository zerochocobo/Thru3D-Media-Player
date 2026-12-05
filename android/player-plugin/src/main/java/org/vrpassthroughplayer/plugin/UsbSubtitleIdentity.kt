package org.vrpassthroughplayer.plugin

import java.security.MessageDigest

/** Filesystem volume serials survive reattachment; USB session tokens deliberately do not. */
internal object UsbSubtitleIdentity {
    fun partition(part: UsbPartitions.Partition, sectorSize: Int, boot: ByteArray): String {
        val serial = when (part.filesystem) {
            "FAT32" -> 67 until 71
            "exFAT" -> 100 until 104
            "NTFS" -> 72 until 80
            else -> error("Unsupported USB filesystem")
        }
        require(boot.size >= 512 && boot.size >= serial.last + 1)
        val digest = MessageDigest.getInstance("SHA-256")
        digest.update("${part.filesystem}:${part.first}:${part.count}:$sectorSize:".toByteArray(Charsets.UTF_8))
        digest.update(boot.copyOfRange(serial.first, serial.last + 1))
        return digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
    }
}

/**
 * A partition segment is `lun-first` plus, when the volume serial was readable, the first
 * 16 hex digits of [UsbSubtitleIdentity.partition]. History and favorites keep the URI of the
 * session they came from; the tag lets a later session reopen the same volume.
 */
internal object UsbVolumeKey {
    private val pattern = Regex("""^\d+-\d+-([0-9a-f]{16})$""")
    fun key(lun: Int, first: Long, identity: String?) =
        "$lun-$first" + (identity?.takeIf { it.length >= 16 }?.let { "-" + it.take(16) } ?: "")
    fun tag(key: String): String? = pattern.find(key)?.groupValues?.get(1)
    /** The same partition and path under [root]; null when [uri] is not `usb://token/key[/...]`. */
    fun rewrite(uri: String, root: String, key: String): String? {
        if (!uri.startsWith("usb://")) return null
        val tail = uri.removePrefix("usb://").substringAfter('/', "")
        val old = tail.substringBefore('/')
        if (old.isEmpty() || tag(old) == null) return null
        return "$root/$key" + tail.removePrefix(old)
    }
}
