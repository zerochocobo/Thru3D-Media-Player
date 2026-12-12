package org.vrpassthroughplayer.plugin

/**
 * How the decoder asks the local proxy for one file (user report 2026-12-12, log 7EVRZUZV: an Emby film got
 * twice its bitrate from the proxy and still ran out of buffer, while another film on the same server read at
 * 32 MB/s). Counts of requests and of jumps away from where the bytes already sent end, and how far the
 * backward jumps reach into bytes sent before. Only counts; no offset leaves this class.
 */
internal class ProxyRequestTrace {
    private var requests = 0L
    private var forwardJumps = 0L
    private var forwardBytes = 0L
    private var backJumps = 0L
    private var backBytes = 0L
    private var cut = 0L
    private var sent = 0L
    /** The byte after the last one any response sent; -1 before the first. */
    private var position = -1L

    @Synchronized fun begin(start: Long) {
        requests++
        if (position < 0 || start == position) return
        if (start > position) { forwardJumps++; forwardBytes += start - position }
        else { backJumps++; backBytes += position - start }
    }

    @Synchronized fun sent(count: Int, next: Long) {
        if (count <= 0) return
        sent += count; position = next
    }

    /** next: the byte after the last one sent; end: the last byte the response promised. */
    @Synchronized fun finish(next: Long, end: Long) {
        if (next <= end) cut++
    }

    @Synchronized fun snapshot(): Map<String, Long> = mapOf(
        "proxy_requests" to requests, "proxy_forward_jumps" to forwardJumps, "proxy_forward_bytes" to forwardBytes,
        "proxy_back_jumps" to backJumps, "proxy_back_bytes" to backBytes, "proxy_cut" to cut, "proxy_sent_bytes" to sent)
}
