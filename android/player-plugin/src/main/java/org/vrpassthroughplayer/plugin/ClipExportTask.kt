package org.vrpassthroughplayer.plugin

import java.util.concurrent.atomic.AtomicReference

/** Either a cancel or the publication wins, and neither waits for the other: cancel comes from the render thread, and
 * a publication can take the system gallery a long time. */
internal class ClipExportTask {
    private enum class Phase { RUNNING, PUBLISHING, CANCELLED, FINISHED }
    private val phase = AtomicReference(Phase.RUNNING)
    val cancelled get() = phase.get() == Phase.CANCELLED
    /** Past the point where it can still be called off. */
    val publishing get() = phase.get() == Phase.PUBLISHING

    fun cancel(interrupt: () -> Unit): Boolean {
        if (!phase.compareAndSet(Phase.RUNNING, Phase.CANCELLED)) return false
        interrupt()
        return true
    }

    fun checkActive() = check(!cancelled) { "Clip export cancelled" }

    fun commit(publish: () -> Unit) {
        check(phase.compareAndSet(Phase.RUNNING, Phase.PUBLISHING)) { "Clip export cancelled" }
        publish()
        phase.set(Phase.FINISHED)
    }

    /** Called before the terminal result and free worker slot become visible. */
    fun finish(): Boolean {
        val before = phase.getAndUpdate { if (it == Phase.CANCELLED) it else Phase.FINISHED }
        return before == Phase.CANCELLED
    }
}
