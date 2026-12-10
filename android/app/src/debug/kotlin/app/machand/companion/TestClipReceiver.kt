package app.machand.companion

import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent

/** Debug only: `am broadcast -n app.machand.companion/.TestClipReceiver -a app.machand.companion.TEST_CLIP --es text machand-test-1` puts a test string on the clipboard. */
class TestClipReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val text = intent.getStringExtra("text") ?: return
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("test", text))
    }
}
