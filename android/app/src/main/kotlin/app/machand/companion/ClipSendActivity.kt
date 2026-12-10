package app.machand.companion

import android.app.Activity
import android.os.Bundle
import android.widget.Toast

/**
 * Opened by the Quick Settings tile (007). Android lets an app read the clipboard only while it is in front, so this
 * invisible activity waits until it has window focus, reads, sends and finishes.
 */
class ClipSendActivity : Activity() {
    private var done = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ClipboardHub.start(this)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || done) return
        done = true
        Toast.makeText(this, ClipboardReader.sendCurrent(this, "tile"), Toast.LENGTH_SHORT).show()
        finish()
    }
}
