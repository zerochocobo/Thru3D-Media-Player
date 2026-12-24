package org.vrpassthroughplayer.plugin

import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.SecureRandom

/** The names a file server gives itself. An SMB server states them in its NTLM challenge, before anyone logs
 * in: two small requests, no account, no password and no failed login on the server. They tell the saved
 * server from another machine at the same address. They are no proof against a machine that lies. */
internal class SmbIdentity(netbios: String, dns: String) {
    // Some NAS systems never got a host name of their own; "localhost" tells nobody apart.
    val netbios = netbios.trim().takeUnless { it.equals("localhost", true) }.orEmpty()
    val dns = dns.trim().substringBefore('.').takeUnless { it.equals("localhost", true) }.orEmpty()
    val computer get() = netbios.ifEmpty { dns }

    /** NetBIOS names end after 15 characters. */
    fun named(name: String): Boolean = name.isNotEmpty() && (name.equals(netbios, true) || name.equals(dns, true) ||
        name.length > 15 && name.take(15).equals(netbios, true))

    companion object {
        private const val SIGNATURE = "NTLMSSP\u0000"
        private const val MORE_PROCESSING = 0xC0000016.toInt()

        /** Null when nothing there speaks SMB 2 or 3, or it gives no name. */
        fun ask(address: String, port: Int, timeoutMs: Int): SmbIdentity? = runCatching {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(address, port), timeoutMs)
                socket.soTimeout = timeoutMs
                val input = DataInputStream(socket.getInputStream())
                socket.getOutputStream().write(negotiate(ByteArray(32).also { SecureRandom().nextBytes(it) }))
                check(status(receive(input)) == 0)
                socket.getOutputStream().write(sessionSetup())
                challenge(receive(input))
            }
        }.getOrNull()

        private fun receive(input: DataInputStream): ByteArray {
            val size = input.readInt() and 0xffffff
            if (size !in 64..65536) throw IOException("SMB reply size")
            return ByteArray(size).also(input::readFully)
        }

        private fun status(reply: ByteArray): Int = little(reply).run {
            if (getInt(0) != 0x424d53fe) throw IOException("Not SMB 2") // FE 'S' 'M' 'B'
            getInt(8)
        }

        /** SMB 2.0.2 to 3.1.1 (MS-SMB2 2.2.3). */
        fun negotiate(random: ByteArray): ByteArray = frame(0, 0) {
            val dialects = intArrayOf(0x0202, 0x0210, 0x0300, 0x0302, 0x0311)
            putShort(36).putShort(dialects.size.toShort()).putShort(1).putShort(0).putInt(0)
            put(random, 0, 16)
            // 3.1.1 wants its contexts eight byte aligned after the dialects: header 64, body 36, dialects 10, padding 2.
            putInt(112).putShort(1).putShort(0)
            dialects.forEach { putShort(it.toShort()) }
            putShort(0)
            putShort(1).putShort(22).putInt(0) // Pre-authentication integrity: SHA-512 and a salt.
            putShort(1).putShort(16).putShort(1).put(random, 16, 16)
        }

        /** Opens NTLM and says nothing about the user (MS-SMB2 2.2.5, SPNEGO around MS-NLMP 2.2.1.1). */
        fun sessionSetup(): ByteArray = frame(1, 1) {
            val hello = ByteBuffer.allocate(32).order(ByteOrder.LITTLE_ENDIAN)
                .put(SIGNATURE.toByteArray(Charsets.US_ASCII)).putInt(1)
                .putInt(0x20888205).array() // Unicode, target name and target information.
            val token = tag(0xa2, tag(0x04, hello))
            val mechanisms = tag(0xa0, tag(0x30, bytes(0x06, 0x0a, 0x2b, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x02, 0x02, 0x0a)))
            val spnego = tag(0x60, bytes(0x06, 0x06, 0x2b, 0x06, 0x01, 0x05, 0x05, 0x02) + tag(0xa0, tag(0x30, mechanisms + token)))
            putShort(25).put(0).put(1).putInt(0).putInt(0).putShort(88).putShort(spnego.size.toShort()).putLong(0).put(spnego)
        }

        /** The names in a session setup reply that carries an NTLM challenge (MS-NLMP 2.2.1.2). */
        fun challenge(reply: ByteArray): SmbIdentity? {
            if (reply.size < 64 || status(reply) != MORE_PROCESSING) return null
            val signature = SIGNATURE.toByteArray(Charsets.US_ASCII)
            val at = (64..reply.size - 48).firstOrNull { start -> signature.indices.all { reply[start + it] == signature[it] } } ?: return null
            val data = little(reply)
            if (data.getInt(at + 8) != 2) return null
            val names = HashMap<Int, String>()
            var next = at + data.getInt(at + 44)
            val end = next + (data.getShort(at + 40).toInt() and 0xffff)
            if (next < at || end > reply.size) return null
            while (next + 4 <= end) {
                val id = data.getShort(next).toInt()
                val length = data.getShort(next + 2).toInt() and 0xffff
                if (id == 0 || next + 4 + length > end) break
                if (id == 1 || id == 3) names[id] = String(reply, next + 4, length, Charsets.UTF_16LE)
                next += 4 + length
            }
            return SmbIdentity(names[1].orEmpty(), names[3].orEmpty()).takeIf { it.computer.isNotEmpty() }
        }

        private fun frame(command: Int, message: Long, body: ByteBuffer.() -> Unit): ByteArray {
            val packet = ByteBuffer.allocate(512).order(ByteOrder.LITTLE_ENDIAN)
            packet.position(4)
            packet.putInt(0x424d53fe).putShort(64).putShort(command.toShort()).putInt(0).putShort(command.toShort()).putShort(1)
                .putInt(0).putInt(0).putLong(message).putLong(0).putLong(0).put(ByteArray(16))
            packet.body()
            val size = packet.position() - 4
            return packet.array().copyOf(size + 4).also { ByteBuffer.wrap(it).putInt(size) }
        }

        private fun little(data: ByteArray) = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
        private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }
        /** DER with a one byte length: everything here stays far below 128. */
        private fun tag(id: Int, content: ByteArray) = byteArrayOf(id.toByte(), content.size.toByte()) + content
    }
}
