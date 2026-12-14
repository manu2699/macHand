package app.machand.companion

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import kotlin.concurrent.thread

/**
 * The "MacHands" entry in the system share sheet (009). It has no screen: it takes what was shared, hands it to
 * the Mac and finishes. Streams are copied before it finishes, because the sending app's permission to read
 * them ends with this activity. Also the home of the notification's Copy action, which needs a visible activity
 * to set the clipboard.
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.action == MacDrop.ACTION_COPY) {
            intent.getStringExtra(MacDrop.EXTRA_TEXT)?.let {
                MacDrop.copyToClipboard(this, it)
                Toast.makeText(this, "Copied", Toast.LENGTH_SHORT).show()
            }
            return finish()
        }
        val items = MacDrop.itemsOf(intent)
        if (items.isEmpty()) {
            Toast.makeText(this, "Nothing to send", Toast.LENGTH_SHORT).show()
            return finish()
        }
        if (Pairings.get(this).peers().isEmpty()) {
            Toast.makeText(this, "Pair your Mac in MacHands first", Toast.LENGTH_LONG).show()
            startActivity(Intent(this, MainActivity::class.java))
            return finish()
        }
        ServerService.start(this)
        Toast.makeText(this, "Sending to ${MacDrop.macName(this)}…", Toast.LENGTH_SHORT).show()
        val context = applicationContext
        thread(name = "macdrop-stage") {
            val problems = MacDrop.send(context, items)
            runOnUiThread {
                if (problems.isNotEmpty()) {
                    Toast.makeText(this, "Couldn’t read ${if (problems.size == 1) "1 item" else "${problems.size} items"}: ${problems.first()}", Toast.LENGTH_LONG).show()
                }
                finish()
            }
        }
    }
}
