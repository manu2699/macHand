package app.machand.companion

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Environment
import android.util.Log

/**
 * An app update and a restart of the phone both stop the server. If the owner left it on, it comes back by
 * itself. Both broadcasts are among those allowed to start a foreground service from the background, and
 * `connectedDevice` is not one of the types Android 15 bars at boot.
 */
class RestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED && intent.action != Intent.ACTION_BOOT_COMPLETED) return
        // Never switched on means no pairing yet: there is nothing to come back for.
        if (!Prefs.wanted(context) || !Environment.isExternalStorageManager() || Pairings.get(context).peers().isEmpty()) return
        runCatching { ServerService.start(context) }.onFailure { Log.w("andmac", "not restarted: ${it.message}") }
    }
}
