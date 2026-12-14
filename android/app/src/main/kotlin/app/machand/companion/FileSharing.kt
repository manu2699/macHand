package app.machand.companion

import android.content.Context
import app.machand.server.FileSharingSwitch
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * The owner's "File sharing" switch. It is deliberately not saved: every time the app starts it is off, and the
 * owner turns it on for as long as they want it. It also goes back off when MacHands is turned off, so file access
 * never comes back by itself after a quit, a restart or a reboot. The server enforces it (every file route refuses
 * while it is off) and tells connected Macs the moment it changes.
 */
object FileSharing {
    private val sw = FileSharingSwitch(initial = false)
    private val state = MutableStateFlow(false)

    /** The server's switch. */
    @Suppress("UNUSED_PARAMETER")
    fun switch(ctx: Context): FileSharingSwitch = sw

    @Suppress("UNUSED_PARAMETER")
    fun enabled(ctx: Context): StateFlow<Boolean> = state

    @Suppress("UNUSED_PARAMETER")
    fun set(ctx: Context, on: Boolean) {
        sw.set(on)
        state.value = on
    }

    /** Off again: called when MacHands is turned off. */
    fun reset() {
        sw.set(false)
        state.value = false
    }
}
