package app.machand.companion

import android.content.Context
import app.machand.server.FileSharingSwitch
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * The owner's "File sharing" switch: persisted, on by default. The server enforces it (every file route refuses
 * while it is off) and tells connected Macs the moment it changes.
 */
object FileSharing {
    private val sw = FileSharingSwitch()
    private val state = MutableStateFlow(true)
    @Volatile private var loaded = false

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences("andmac", Context.MODE_PRIVATE)

    /** The server's switch, loaded from the saved choice the first time. */
    fun switch(ctx: Context): FileSharingSwitch {
        if (!loaded) synchronized(this) {
            if (!loaded) {
                val on = prefs(ctx).getBoolean("file_sharing", true)
                sw.set(on); state.value = on; loaded = true
            }
        }
        return sw
    }

    fun enabled(ctx: Context): StateFlow<Boolean> { switch(ctx); return state }

    fun set(ctx: Context, on: Boolean) {
        switch(ctx).set(on)
        state.value = on
        prefs(ctx).edit().putBoolean("file_sharing", on).apply()
    }
}
