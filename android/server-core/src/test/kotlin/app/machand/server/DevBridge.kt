package app.machand.server

import app.andmac.proto.CallAction
import app.andmac.proto.CallActionRequest
import app.andmac.proto.CallState
import app.andmac.proto.Event
import app.andmac.proto.ItemResult
import app.andmac.proto.NotificationActionRequest
import app.andmac.proto.NotificationAppList
import app.andmac.proto.NotificationPrefsRequest
import app.andmac.proto.NotificationState
import app.andmac.proto.PhoneCall
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

/**
 * Notifications and calls for the desktop dev server, driven by text commands (stdin, or lines appended to the
 * file `$TMPDIR/andmac-dev-commands`), so a Mac client can be tested without a phone:
 *
 *     call ring [name]       a call starts ringing (name defaults to "Ann Lee")
 *     call ongoing           the call is answered
 *     call end               the call is over
 *     battery <1-100>        the phone's battery level changes
 *     notify <title> | <text>  a notification is posted
 *     power                  prints the phone's power state (IDLE / ACTIVE)
 *
 * Answer / Decline / Hang up requests from the Mac change the call as a dialer would and are printed.
 */
class DevBridge(private val battery: AtomicInteger, private val power: () -> Power) : NotificationBridge {
    private val listeners = CopyOnWriteArrayList<(Event) -> Unit>()
    @Volatile private var current: PhoneCall? = null
    private var notes = 0
    private var rules = NotificationRules()
    private val apps = listOf("com.whatsapp" to "WhatsApp", "com.google.android.gm" to "Gmail", "com.example.game" to "Some Game", "com.google.android.dialer" to "Phone")

    private fun tell(e: Event) = listeners.forEach { it(e) }

    override fun subscribe(onEvent: (Event) -> Unit): AutoCloseable {
        listeners += onEvent
        return AutoCloseable { listeners -= onEvent }
    }

    override fun state() = NotificationState(mirror_enabled = true, calls = listOfNotNull(current).takeIf { rules.callsEnabled } ?: emptyList())
    override fun act(request: NotificationActionRequest) = request.keys.map { ItemResult(id = it) }
    override fun apps(): NotificationAppList = rules.list(apps, true)
    override fun setPrefs(request: NotificationPrefsRequest): NotificationAppList { rules = rules.apply(request); return apps() }
    override fun requestAccess() {}

    override fun callAction(request: CallActionRequest): ItemResult {
        val c = current ?: return ItemResult(id = request.key, error = "That call is over")
        println("CALL ACTION ${request.action} on ${request.key}")
        when (request.action) {
            CallAction.CALL_ACTION_ANSWER -> set(c.copy(state = CallState.CALL_STATE_ONGOING, can_answer = false, since_ms = System.currentTimeMillis()))
            else -> end()
        }
        return ItemResult(id = request.key)
    }

    private fun set(c: PhoneCall) { current = c; tell(Event(calls = listOf(c))) }
    private fun end() { current?.let { tell(Event(calls = listOf(it.copy(state = CallState.CALL_STATE_ENDED, can_answer = false, can_decline = false)))) }; current = null }

    fun handle(line: String) {
        val words = line.trim().split(Regex("\\s+"), limit = 3)
        when (words.firstOrNull()) {
            "call" -> when (words.getOrNull(1)) {
                "ring" -> set(PhoneCall(
                    key = "dev-call", state = CallState.CALL_STATE_RINGING, caller = words.drop(2).joinToString(" ").ifBlank { "Ann Lee" },
                    number = "+44 20 7946 0958", package_name = "com.google.android.dialer", app_name = "Phone",
                    since_ms = System.currentTimeMillis(), can_answer = true, can_decline = true,
                ))
                "ongoing" -> current?.let { set(it.copy(state = CallState.CALL_STATE_ONGOING, can_answer = false, since_ms = System.currentTimeMillis())) }
                "end" -> end()
            }
            "battery" -> { battery.set(words.getOrNull(1)?.toIntOrNull() ?: return); tell(Event(battery_percent = battery.get())) }
            "notify" -> {
                val (title, text) = line.removePrefix("notify").split("|", limit = 2).map { it.trim() }.let { it[0] to it.getOrElse(1) { "" } }
                tell(Event(notifications_posted = listOf(app.andmac.proto.PhoneNotification(
                    key = "dev-${notes++}", package_name = "com.whatsapp", app_name = "WhatsApp", title = title, text = text, posted_ms = System.currentTimeMillis(),
                ))))
            }
            "power" -> println("POWER ${power()}")
        }
    }
}
