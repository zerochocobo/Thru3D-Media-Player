package org.vrpassthroughplayer.plugin

/** An unlock belongs to one mounted account and one running player, not a form.
 * Never retain the security key, page contents or playback URL here. */
internal class Hidden115Sessions {
    data class Access(val account: String, val mount: String, val owner: String, val locking: Boolean = false)
    private val entries = mutableMapOf<String, Access>()

    @Synchronized fun current(account: String, mount: String): Access? =
        entries[account]?.takeIf { it.mount == mount }

    // A long upload can hold the mount's request queue ahead of the close
    // request. Cancel its tracked call as soon as this unlock is revoked.
    private val copies = mutableMapOf<CloudCancellation, Access>()

    fun <T> withCopy(access: Access?, stop: CloudCancellation, operation: () -> T): T {
        if (access == null) return operation()
        synchronized(this) {
            check(!access.locking && entries[access.account] == access)
            copies[stop] = access
        }
        try {
            stop.checkActive()
            return operation()
        } finally {
            synchronized(this) { copies.remove(stop) }
        }
    }

    private fun <T> update(change: () -> T): T {
        val result: T
        val stale = synchronized(this) {
            result = change()
            copies.filterValues { entries[it.account] != it }.keys
        }
        stale.forEach(CloudCancellation::cancel)
        return result
    }

    fun opened(access: Access) = update {
        check(!access.locking)
        entries[access.account] = access
    }

    // Stop resuming immediately. Preserve only a retry handle until 115 confirms the close.
    fun locking(access: Access) = update {
        val entry = entries[access.account]
        if (entry != null && entry.owner == access.owner) entries[access.account] = entry.copy(locking = true)
    }

    fun locked(access: Access) = update {
        if (entries[access.account]?.owner == access.owner) entries.remove(access.account)
    }

    fun drain(): List<Access> = update { entries.values.toList().also { entries.clear() } }
}
