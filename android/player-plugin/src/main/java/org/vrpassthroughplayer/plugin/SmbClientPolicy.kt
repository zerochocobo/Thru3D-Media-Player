package org.vrpassthroughplayer.plugin

import org.codelibs.jcifs.smb.CIFSContext
import org.codelibs.jcifs.smb.impl.Handler
import org.codelibs.jcifs.smb.impl.SmbFile
import org.codelibs.jcifs.smb.impl.SmbAuthException
import org.codelibs.jcifs.smb.impl.SmbException
import java.net.URL
import java.util.Properties

/** CodeLibs uses jcifs.client.*, unlike the old jcifs-ng property prefix. */
internal object SmbClientPolicy {
    /** Never log exception messages: they may include a host, share or file name. */
    fun failureChain(error: Throwable) = generateSequence(error) { it.cause }.take(4).joinToString(" <- ") { cause ->
        cause.javaClass.simpleName + ((cause as? SmbException)?.let { " 0x" + Integer.toHexString(it.ntStatus) } ?: "")
    }

    /** Only an authentication/permission rejection should open the credentials editor. */
    fun needsCredentials(error: Throwable): Boolean = generateSequence(error) { it.cause }.take(16).any {
        it is SmbAuthException || it is SmbException && it.ntStatus in setOf(
            0xC0000022.toInt(), /* ACCESS_DENIED */ 0xC000006D.toInt(), /* LOGON_FAILURE */
            0xC000006E.toInt(), /* ACCOUNT_RESTRICTION */ 0xC000006F.toInt(), /* INVALID_LOGON_HOURS */
            0xC0000070.toInt(), /* INVALID_WORKSTATION */ 0xC0000071.toInt(), /* PASSWORD_EXPIRED */
            0xC0000072.toInt(), /* ACCOUNT_DISABLED */ 0xC0000193.toInt(), /* ACCOUNT_EXPIRED */
            0xC0000224.toInt(), /* PASSWORD_MUST_CHANGE */ 0xC0000234.toInt()) /* ACCOUNT_LOCKED_OUT */
    }

    /** The menu's words when the saved name leads nowhere; null for every other failure. */
    fun nameFailure(error: Throwable): String? = NAME_UNANSWERED.takeIf {
        generateSequence(error) { it.cause }.take(16).any { it is SmbNames.Unanswered }
    }
    const val NAME_UNANSWERED = "This server name does not answer. Enter its IP address instead"
    /** As playback_errors.gd says it for a film (smb_full). */
    const val FULL = "The SMB server accepts no more connections. Close the connections from other devices, or restart the server, then try again."

    /** As playback_errors.gd says it for a film (smb_other_network). */
    const val OTHER_NETWORK = "The headset and this computer are not on the same network. Connect both to the same router, then try again."

    /** As playback_errors.gd says it for a film (smb_share_missing). */
    const val SHARE_MISSING = "This shared folder is no longer on the computer. Share it again there, or open the file from where it is now."

    /** As playback_errors.gd says it for a film (smb_no_answer). */
    const val NO_ANSWER = "This computer does not answer. Check that it is on and awake, and that its address has not changed, then try again."

    private fun has(error: Throwable, status: Long) = generateSequence(error) { it.cause }.take(16).any {
        it is SmbException && it.ntStatus == status.toInt()
    }

    /** KHNWN6GJ: BAD_NETWORK_NAME, the computer answers and shares nothing of that name. */
    fun shareMissing(error: Throwable): Boolean = has(error, 0xC00000CC)

    /** 3T4AYXQJ: ACCESS_DENIED, the sign-in was accepted and this file is kept from the account. */
    fun fileDenied(error: Throwable): Boolean = has(error, 0xC0000022)

    /** The server could not read its own disk: a bad sector, a failing or sleeping USB disk. */
    fun driveError(error: Throwable): Boolean = generateSequence(error) { it.cause }.take(16).any {
        it is SmbException && it.ntStatus in setOf(0xC0000185.toInt(), /* IO_DEVICE_ERROR */
            0xC000009C.toInt(), /* DEVICE_DATA_ERROR */ 0xC000003F.toInt(), /* CRC_ERROR */
            0xC0000032.toInt(), /* DISK_CORRUPT_ERROR */ 0xC0000102.toInt(), /* FILE_CORRUPT_ERROR */
            0xC000016A.toInt()) /* DISK_OPERATION_FAILED */
    }

    /** The server answered that the file or its folder is not there. */
    fun missing(error: SmbException): Boolean = error.ntStatus in setOf(
        0xC0000034.toInt(), /* OBJECT_NAME_NOT_FOUND */ 0xC000003A.toInt(), /* OBJECT_PATH_NOT_FOUND */
        0xC000000F.toInt(), /* NO_SUCH_FILE */)

    /** Accept a server or a direct share (including Windows UNC form). */
    fun address(value: String): String {
        val normalized = value.trim().replace('\\', '/').removePrefix("smb://").trim('/')
        val host = normalized.substringBefore('/')
        require(host.isNotEmpty() && host.matches(Regex("[A-Za-z0-9_.:\\[\\]-]+"))) { "SMB address invalid" }
        require(normalized.split('/').none { it == ".." || it == "." || it.isEmpty() }) { "SMB path invalid" }
        require(!normalized.contains('?') && !normalized.contains('#')) { "SMB path invalid" }
        return normalized
    }

    fun file(location: String, context: CIFSContext): SmbFile {
        if ('?' !in location && '#' !in location && '%' !in location) return SmbFile(location, context)
        val relative = location.removePrefix("smb://")
        val authority = relative.substringBefore('/')
        val path = "/" + relative.substringAfter('/')
        // JCIFS consumes the URL path literally. Set it directly so # and ? stay
        // in the name and percent sequences such as %2F remain ordinary text.
        val handler = object : Handler(context) {
            fun literalUrl(): URL {
                val url = URL(null, "smb://$authority/", this)
                setURL(url, url.protocol, url.host, url.port, url.authority, url.userInfo, path, null, null)
                return url
            }
        }
        return SmbFile(handler.literalUrl(), context)
    }

    fun properties(guest: Boolean) = Properties().apply {
        setProperty("jcifs.client.minVersion", "SMB202")
        setProperty("jcifs.client.maxVersion", "SMB311")
        setProperty("jcifs.client.useSMB2Negotiation", "true")
        setProperty("jcifs.client.encryptionEnabled", "true")
        setProperty("jcifs.client.responseTimeout", "15000")
        setProperty("jcifs.client.connTimeout", "5000")
        // Guest sessions have no signing key. Only relax the client's IPC preference
        // for a guest login; server-required signing still wins.
        setProperty("jcifs.client.ipcSigningEnforced", (!guest).toString())
        setProperty("jcifs.resolveOrder", "DNS,BCAST")
    }
}
