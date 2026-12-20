package org.vrpassthroughplayer.plugin

import android.view.InputDevice
import android.view.KeyEvent

/** External keyboards and the PC key panel track their own presses. The IME sends text separately.
 * Track physical presses so losing focus or unplugging a keyboard cannot strand a modifier on the PC. */
internal class PcKeyboard(
    private val send: (Int, Boolean, Int) -> Unit = { vk, down, mods ->
        PcNative.input(3, vk or (mods shl 8), if (down) 1 else 0, null)
    }
) {
    private val keyboards = mutableSetOf<Int>()
    private val held = linkedSetOf<Pair<Int, Int>>()
    private val panel = linkedSetOf<Int>()
    private var requested = false
    private var focused = true

    @Synchronized fun routing() = requested && focused

    @Synchronized fun route(enabled: Boolean) {
        requested = enabled
        if (!enabled) release()
    }

    @Synchronized fun focus(active: Boolean) {
        focused = active
        if (!active) {
            release()
            releasePanel()
        }
    }

    @Synchronized fun device(id: Int, keyboard: Boolean) {
        if (keyboard) keyboards.add(id)
        else if (keyboards.remove(id)) release(id)
    }

    private fun release(id: Int? = null) {
        for (key in held.toList().asReversed()) if (id == null || key.first == id) up(key)
    }

    private fun up(key: Pair<Int,Int>) {
        if (held.remove(key) && held.none { it.second == key.second }) transmit(key.second, false)
    }

    private fun transmit(code: Int, down: Boolean) {
        var modifiers = if (extended(code)) 16 else 0
        for ((_, key) in held) modifiers = modifiers or modifier(virtualKey(key))
        send(virtualKey(code), down, modifiers)
    }

    // The panel sends Win32 virtual keys while physical keyboard routing is suspended.
    @Synchronized fun panelKey(vk: Int, down: Boolean) {
        if (vk !in 1..255 || (down && !focused)) return
        val changed = if (down) panel.add(vk) else panel.remove(vk)
        if (!changed) return
        // Match the physical keyboard's extended flag for navigation, right Ctrl and right Alt.
        var modifiers = if (vk in 0x21..0x28 || vk == 0x2d || vk == 0x2e || vk == 0xa3 || vk == 0xa5) 16 else 0
        for (key in panel) modifiers = modifiers or modifier(key)
        send(vk, down, modifiers)
    }

    @Synchronized fun releasePanel() {
        for (vk in panel.toList().asReversed()) panelKey(vk, false)
    }

    private fun modifier(vk: Int) = when (vk) {
        0xa0, 0xa1 -> 1
        0xa2, 0xa3 -> 2
        0xa4, 0xa5 -> 4
        0x5b, 0x5c -> 8
        else -> 0
    }

    fun capture(event: KeyEvent): Boolean {
        if (!event.isFromSource(InputDevice.SOURCE_KEYBOARD) && !event.isFromSource(InputDevice.SOURCE_DPAD)) return false
        return key(event.deviceId, event.keyCode, event.action == KeyEvent.ACTION_DOWN && !event.isCanceled, event.repeatCount)
    }

    @Synchronized fun key(id: Int, code: Int, down: Boolean, repeat: Int = 0): Boolean {
        if (!requested || !focused || id !in keyboards) return false
        when (code) {
            KeyEvent.KEYCODE_POWER, KeyEvent.KEYCODE_HOME, KeyEvent.KEYCODE_APP_SWITCH,
            KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE,
            KeyEvent.KEYCODE_SLEEP, KeyEvent.KEYCODE_WAKEUP, KeyEvent.KEYCODE_BRIGHTNESS_UP, KeyEvent.KEYCODE_BRIGHTNESS_DOWN -> return false
        }
        if (virtualKey(code) == 0) return true // never let an unrecognised external key trigger a local shortcut
        val key = id to code
        if (!down) up(key)
        else if (repeat == 0 && held.add(key) && held.count { it.second == code } == 1) transmit(code, true)
        return true
    }

    companion object {
        fun eligible(external: Boolean, virtual: Boolean, type: Int, sources: Int) =
            external && !virtual && type == InputDevice.KEYBOARD_TYPE_ALPHABETIC &&
                !PcGamepad.eligible(external, virtual, sources)

        private fun extended(code: Int) = when (code) {
            KeyEvent.KEYCODE_NUMPAD_ENTER, KeyEvent.KEYCODE_NUMPAD_DIVIDE, KeyEvent.KEYCODE_CTRL_RIGHT,
            KeyEvent.KEYCODE_ALT_RIGHT, KeyEvent.KEYCODE_INSERT, KeyEvent.KEYCODE_FORWARD_DEL,
            KeyEvent.KEYCODE_MOVE_HOME, KeyEvent.KEYCODE_MOVE_END, KeyEvent.KEYCODE_PAGE_UP,
            KeyEvent.KEYCODE_PAGE_DOWN, KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> true
            else -> false
        }

        // Moonlight's keyboard packet uses Win32 virtual keys on the US layout.
        private fun virtualKey(code: Int) = when (code) {
            in KeyEvent.KEYCODE_A..KeyEvent.KEYCODE_Z -> 0x41 + code - KeyEvent.KEYCODE_A
            in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9 -> 0x30 + code - KeyEvent.KEYCODE_0
            in KeyEvent.KEYCODE_F1..KeyEvent.KEYCODE_F12 -> 0x70 + code - KeyEvent.KEYCODE_F1
            in KeyEvent.KEYCODE_NUMPAD_0..KeyEvent.KEYCODE_NUMPAD_9 -> 0x60 + code - KeyEvent.KEYCODE_NUMPAD_0
            KeyEvent.KEYCODE_DEL -> 0x08
            KeyEvent.KEYCODE_TAB -> 0x09
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> 0x0D
            KeyEvent.KEYCODE_BREAK -> 0x13
            KeyEvent.KEYCODE_CAPS_LOCK -> 0x14
            KeyEvent.KEYCODE_ESCAPE, KeyEvent.KEYCODE_BACK -> 0x1B
            KeyEvent.KEYCODE_SPACE -> 0x20
            KeyEvent.KEYCODE_PAGE_UP -> 0x21
            KeyEvent.KEYCODE_PAGE_DOWN -> 0x22
            KeyEvent.KEYCODE_MOVE_END -> 0x23
            KeyEvent.KEYCODE_MOVE_HOME -> 0x24
            KeyEvent.KEYCODE_DPAD_LEFT -> 0x25
            KeyEvent.KEYCODE_DPAD_UP -> 0x26
            KeyEvent.KEYCODE_DPAD_RIGHT -> 0x27
            KeyEvent.KEYCODE_DPAD_DOWN -> 0x28
            KeyEvent.KEYCODE_SYSRQ -> 0x2C
            KeyEvent.KEYCODE_INSERT -> 0x2D
            KeyEvent.KEYCODE_FORWARD_DEL -> 0x2E
            KeyEvent.KEYCODE_META_LEFT -> 0x5B
            KeyEvent.KEYCODE_META_RIGHT -> 0x5C
            KeyEvent.KEYCODE_MENU -> 0x5D
            KeyEvent.KEYCODE_NUMPAD_MULTIPLY -> 0x6A
            KeyEvent.KEYCODE_NUMPAD_ADD -> 0x6B
            KeyEvent.KEYCODE_NUMPAD_COMMA -> 0x6C
            KeyEvent.KEYCODE_NUMPAD_SUBTRACT -> 0x6D
            KeyEvent.KEYCODE_NUMPAD_DOT -> 0x6E
            KeyEvent.KEYCODE_NUMPAD_DIVIDE -> 0x6F
            KeyEvent.KEYCODE_NUM_LOCK -> 0x90
            KeyEvent.KEYCODE_SCROLL_LOCK -> 0x91
            KeyEvent.KEYCODE_SHIFT_LEFT -> 0xA0
            KeyEvent.KEYCODE_SHIFT_RIGHT -> 0xA1
            KeyEvent.KEYCODE_CTRL_LEFT -> 0xA2
            KeyEvent.KEYCODE_CTRL_RIGHT -> 0xA3
            KeyEvent.KEYCODE_ALT_LEFT -> 0xA4
            KeyEvent.KEYCODE_ALT_RIGHT -> 0xA5
            KeyEvent.KEYCODE_MEDIA_NEXT -> 0xB0
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> 0xB1
            KeyEvent.KEYCODE_MEDIA_STOP -> 0xB2
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PAUSE -> 0xB3
            KeyEvent.KEYCODE_SEMICOLON -> 0xBA
            KeyEvent.KEYCODE_EQUALS, KeyEvent.KEYCODE_NUMPAD_EQUALS -> 0xBB
            KeyEvent.KEYCODE_COMMA -> 0xBC
            KeyEvent.KEYCODE_MINUS -> 0xBD
            KeyEvent.KEYCODE_PERIOD -> 0xBE
            KeyEvent.KEYCODE_SLASH -> 0xBF
            KeyEvent.KEYCODE_GRAVE -> 0xC0
            KeyEvent.KEYCODE_LEFT_BRACKET -> 0xDB
            KeyEvent.KEYCODE_BACKSLASH -> 0xDC
            KeyEvent.KEYCODE_RIGHT_BRACKET -> 0xDD
            KeyEvent.KEYCODE_APOSTROPHE -> 0xDE
            else -> 0
        }
    }
}
