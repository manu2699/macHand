package app.machand.companion

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import app.machand.server.ClipPolicy

/**
 * The "Copy to Mac" share target (007): text or an image from any app, sent and gone. It has no screen of its own.
 * Where the share came from is read from the referrer, to refuse what a password manager shares.
 */
class ClipShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ClipboardHub.start(this)
        val message = handle(intent)
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        finish()
    }

    private fun handle(intent: Intent): String {
        val clipDescription = intent.clipData?.description
        val source = referrer?.takeIf { it.scheme == "android-app" }?.host
        if (ClipPolicy.isSensitive(ClipboardReader.flagged(clipDescription), source)) return "That looks like a password or secret, so it was not sent."
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        val stream: Uri? = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_STREAM)
        val item = when {
            stream != null && intent.type?.startsWith("image/") == true -> when (val r = ClipboardReader.image(this, stream, "share")) {
                is ClipboardReader.Read.Got -> r.item
                else -> return ClipboardReader.message(r)
            }
            !text.isNullOrEmpty() -> ClipboardHub.newText(text, "share")
            else -> return "Nothing to send."
        }
        return when (val s = ClipboardHub.sendToMac(item)) {
            ClipboardHub.Sent.Ok -> "Sent to your Mac."
            is ClipboardHub.Sent.Failed -> s.why
        }
    }
}
