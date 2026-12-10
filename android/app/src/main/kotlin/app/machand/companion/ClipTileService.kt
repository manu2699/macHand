package app.machand.companion

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** "Send clipboard" in Quick Settings (007). The owner adds it to the shade; an app cannot place it. */
class ClipTileService : TileService() {
    override fun onStartListening() {
        qsTile?.apply {
            label = "Send clipboard"
            if (Build.VERSION.SDK_INT >= 29) subtitle = "to your Mac"
            icon = Icon.createWithResource(this@ClipTileService, R.drawable.ic_tile_clipboard)
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    @Suppress("DEPRECATION")
    override fun onClick() {
        val intent = Intent(this, ClipSendActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        } else startActivityAndCollapse(intent)
    }
}
