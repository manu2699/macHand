package app.machand.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * `adb shell am broadcast -n app.machand.companion/.TestNotifyReceiver -a app.machand.companion.TEST_NOTIFY --es text hello`
 * posts a chat-like notification with a reply action; a reply is logged (tag andmac-test) and shown as a notification.
 */
class TestNotifyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(NotificationHub.TEST_CHANNEL, "Test", NotificationManager.IMPORTANCE_HIGH))
        if (intent.action == "app.machand.companion.TEST_CANCEL") return nm.cancel(10)
        if (intent.action == "app.machand.companion.TEST_REPLY") {
            val reply = RemoteInput.getResultsFromIntent(intent)?.getCharSequence("reply")
            Log.i("andmac-test", "REPLY RECEIVED: $reply")
            nm.notify(
                11,
                Notification.Builder(context, NotificationHub.TEST_CHANNEL).setSmallIcon(android.R.drawable.stat_notify_chat)
                    .setContentTitle("Reply received").setContentText(reply?.toString() ?: "").build(),
            )
            return
        }
        val input = RemoteInput.Builder("reply").setLabel("Reply").build()
        val pending = PendingIntent.getBroadcast(
            context, 0, Intent(context, TestNotifyReceiver::class.java).setAction("app.machand.companion.TEST_REPLY"),
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val action = Notification.Action.Builder(null, "Reply", pending).addRemoteInput(input).build()
        nm.notify(
            10,
            Notification.Builder(context, NotificationHub.TEST_CHANNEL).setSmallIcon(android.R.drawable.stat_notify_chat)
                .setContentTitle("Test Friend").setContentText(intent.getStringExtra("text") ?: "Are you there?")
                .setCategory(Notification.CATEGORY_MESSAGE).addAction(action).build(),
        )
    }
}
