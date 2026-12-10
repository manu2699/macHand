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
 *
 * Fake calls (008), no real call needed. All on the test channel; id 12:
 *  - `-a app.machand.companion.TEST_CALL [--es caller "Ann Lee"] [--es state ringing|ongoing] [--es style category|callstyle]`
 *    posts a call notification: `category` is a CATEGORY_CALL notification with "Answer" / "Decline" / "Hang up" actions
 *    (the fallback path); `callstyle` is a real `Notification.CallStyle` (Android 12+).
 *  - `-a app.machand.companion.TEST_CALL_END` takes it away (the call ended).
 * Answer / Decline / Hang up from the Mac come back to this receiver, are logged (`CALL ANSWER`, ...) and change or remove
 * the notification, as a dialer would.
 */
class TestNotifyReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(NotificationHub.TEST_CHANNEL, "Test", NotificationManager.IMPORTANCE_HIGH))
        if (intent.action == "app.machand.companion.TEST_CANCEL") return nm.cancel(10)
        if (intent.action?.startsWith("app.machand.companion.TEST_CALL") == true) return call(context, nm, intent)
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

    private fun call(context: Context, nm: NotificationManager, intent: Intent) {
        val act = intent.action!!.removePrefix("app.machand.companion.TEST_CALL")
        when (act) {
            "_FULL" -> return
            "_END", "_DECLINE", "_HANGUP" -> {
                if (act != "_END") Log.i("andmac-test", "CALL ${act.removePrefix("_")}")
                return nm.cancel(12)
            }
            "_ANSWER" -> {
                Log.i("andmac-test", "CALL ANSWER")
                return post(context, nm, intent.getStringExtra("caller") ?: "Test Caller", ringing = false, callStyle = intent.getBooleanExtra("callstyle", false))
            }
        }
        post(
            context, nm, intent.getStringExtra("caller") ?: "Test Caller",
            ringing = intent.getStringExtra("state") != "ongoing", callStyle = intent.getStringExtra("style") == "callstyle",
        )
    }

    private fun post(context: Context, nm: NotificationManager, caller: String, ringing: Boolean, callStyle: Boolean) {
        fun self(action: String) = PendingIntent.getBroadcast(
            context, action.hashCode(),
            Intent(context, TestNotifyReceiver::class.java).setAction("app.machand.companion.TEST_CALL$action")
                .putExtra("caller", caller).putExtra("callstyle", callStyle),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = Notification.Builder(context, NotificationHub.TEST_CHANNEL).setSmallIcon(android.R.drawable.sym_action_call)
            .setCategory(Notification.CATEGORY_CALL).setOngoing(true)
        if (ringing) b.setFullScreenIntent(self("_FULL"), true)
        // Android 14+ refuses a CallStyle notification that is neither a foreground service's nor has a fullScreenIntent, so
        // the ongoing fake (no fullScreenIntent) uses the category form even when `style callstyle` was asked for.
        if (callStyle && ringing && android.os.Build.VERSION.SDK_INT >= 31) {
            val person = android.app.Person.Builder().setName(caller).setImportant(true).build()
            b.setStyle(
                if (ringing) Notification.CallStyle.forIncomingCall(person, self("_DECLINE"), self("_ANSWER"))
                else Notification.CallStyle.forOngoingCall(person, self("_HANGUP")),
            )
        } else {
            b.setContentTitle(caller).setContentText(if (ringing) "Incoming call · +44 20 7946 0958" else "Ongoing call")
            if (ringing) {
                b.addAction(Notification.Action.Builder(null, "Decline", self("_DECLINE")).build())
                b.addAction(Notification.Action.Builder(null, "Answer", self("_ANSWER")).setSemanticAction(Notification.Action.SEMANTIC_ACTION_CALL).build())
            } else {
                b.addAction(Notification.Action.Builder(null, "Hang up", self("_HANGUP")).build())
            }
        }
        runCatching { nm.notify(12, b.build()) }.onFailure { Log.w("andmac-test", "could not post the fake call: $it") }
    }
}
