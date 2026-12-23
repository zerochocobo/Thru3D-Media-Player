package org.vrpassthroughplayer.plugin

import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Cold OpenCL compilation/audit must not overlap between the independent prepare workers.
 * [compiles] is false for a model on CPU threads: it compiles nothing, so it must not wait behind a GPU
 * model that does (a first launch held every picture's and page's 3D for the matting model's compile). */
internal object ModelPreparationGate {
    private val lock = ReentrantLock(true)
    fun <T> run(compiles: Boolean = true, block: () -> T): T = if (compiles) lock.withLock { block() } else block()
}
