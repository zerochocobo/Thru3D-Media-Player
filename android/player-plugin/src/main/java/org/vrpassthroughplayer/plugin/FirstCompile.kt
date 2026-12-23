package org.vrpassthroughplayer.plugin

import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** One GPU model whose first use on an install compiles for seconds: that compile runs on a thread of its own, and
 * only then is the work that needs it queued on the worker it shares with other models. */
internal class FirstCompile(name: String) {
    @Volatile private var done = false
    private val thread by lazy {
        ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue()) { Thread(it, name) }.apply { allowCoreThreadTimeOut(true) }
    }

    /** Runs [work] exactly once: here and now when the programs are known to be there, else after [compile] (true: it
     * ran). Work cancelled meanwhile still runs, to clean up after itself; a failed compile leaves the error to it. */
    fun before(cancelled: () -> Boolean, prepared: () -> Boolean, compile: () -> Boolean, work: () -> Unit) {
        if (done) { work(); return }
        thread.execute {
            try { if (!done && !cancelled()) done = prepared() || compile() }
            catch (_: Throwable) { done = true }
            finally { work() }
        }
    }
}
