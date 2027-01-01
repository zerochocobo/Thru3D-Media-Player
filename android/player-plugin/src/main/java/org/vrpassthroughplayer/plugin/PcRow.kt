package org.vrpassthroughplayer.plugin

/**
 * The keys in the row under the picture, and a finger on the touchpad among them. A key is down for as
 * long as it is held, but never shorter than [SHORTEST]: a game looks at its keys once a frame, and a
 * quick pull of the trigger would pass between two looks. The finger stays until the press under it is over.
 * [send] takes all keys that are down and where the finger is, -1 for nowhere.
 */
internal class PcRow(
    private val now: () -> Long,
    private val later: (Long, () -> Unit) -> Unit,
    private val send: (Int, Int, Int) -> Unit
) {
    companion object {
        const val SHORTEST = 120L
        const val TOUCHPAD = 14
    }

    private var keys = 0
    private var ending = 0 // let go, but not down long enough yet
    private val since = LongArray(16)
    private var x = -1
    private var y = -1
    private var lifting = false
    private var round = 0 // what was planned before clear() no longer counts

    private fun down(bit: Int) = keys shr bit and 1 == 1

    private fun lift() { x = -1; y = -1; lifting = false; send(keys,x,y) }

    @Synchronized fun key(bit: Int, press: Boolean) {
        if (bit !in since.indices) return
        val flag = 1 shl bit
        if (press) {
            // Twice in quick succession are two presses, with a gap between them.
            if (ending and flag != 0) up(flag)
            if (down(bit)) return
            keys = keys or flag
            since[bit] = now()
            send(keys,x,y)
        } else if (down(bit) && ending and flag == 0) {
            val wait = since[bit] + SHORTEST - now()
            if (wait <= 0) { up(flag); return }
            ending = ending or flag
            val planned = round
            val pressed = since[bit]
            later(wait) { over(flag,bit,planned,pressed) }
        }
    }

    @Synchronized private fun over(flag: Int, bit: Int, planned: Int, pressed: Long) {
        if (planned == round && since[bit] == pressed && ending and flag != 0) up(flag)
    }

    private fun up(flag: Int) {
        keys = keys and flag.inv()
        ending = ending and flag.inv()
        send(keys,x,y)
        if (lifting && !down(TOUCHPAD)) lift()
    }

    @Synchronized fun touch(across: Int, along: Int) {
        if (across < 0) {
            if (x < 0) return
            if (down(TOUCHPAD)) lifting = true else lift()
            return
        }
        if (lifting) lift() // another finger, not the last one jumping
        if (across == x && along == y) return
        x = across
        y = along
        send(keys,x,y)
    }

    @Synchronized fun clear() {
        round++
        ending = 0
        if (keys == 0 && x < 0) return
        keys = 0
        lift()
    }
}
