package app.machand.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationManagerCompat
import app.andmac.proto.CallAction
import app.andmac.proto.CallActionRequest
import app.andmac.proto.CallState
import app.andmac.proto.Event
import app.andmac.proto.PhoneCall
import app.andmac.proto.ItemResult
import app.andmac.proto.NotificationAccess
import app.andmac.proto.NotificationActionKind
import app.andmac.proto.NotificationActionRequest
import app.andmac.proto.NotificationApp
import app.andmac.proto.NotificationAppList
import app.andmac.proto.NotificationPrefsRequest
import app.andmac.proto.NotificationState
import app.andmac.proto.PhoneNotification
import app.machand.server.CallLogic
import app.machand.server.AppGroups
import app.machand.server.NotificationBridge
import app.machand.server.NotificationRules
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * The phone's side of the notifications mirror (006): what is worth sending, where it waits while no Mac is
 * listening, and what the Mac may do with a notification. [PhoneNotificationListener] feeds it; the server reads it.
 */
object NotificationHub : NotificationBridge {
    /** At most this many notifications wait for a Mac, and for this long. */
    const val QUEUE_MAX = 50
    const val QUEUE_MS = 10 * 60_000L

    /** Debug builds post test notifications on this channel; they are mirrored although they are this app's own. */
    const val TEST_CHANNEL = "andmac-test"

    private const val PREFS = "notifications"
    private const val ATTENTION_CHANNEL = "attention"
    private const val ATTENTION_ID = 2

    private lateinit var app: Context
    private var started = false
    private val lock = Any()
    private val subscribers = LinkedHashSet<(Event) -> Unit>()
    private class Queued(val note: PhoneNotification, val atMs: Long)
    private val queue = ArrayDeque<Queued>()
    private val lastSent = HashMap<String, Int>()

    @Volatile private var listener: NotificationListenerService? = null

    private val _granted = MutableStateFlow(false)
    /** Whether the owner has given this app Notification Access. */
    val granted: StateFlow<Boolean> = _granted

    private val _connected = MutableStateFlow(false)
    /** Whether the system is delivering notifications to the listener right now. */
    val listening: StateFlow<Boolean> = _connected

    private val _macs = MutableStateFlow(0)
    /** Macs with an event stream open. */
    val macs: StateFlow<Int> = _macs

    private val _sentMs = MutableStateFlow(0L)
    /** When the last notification went to a Mac (0 = none yet). */
    val lastSentMs: StateFlow<Long> = _sentMs

    private val _queued = MutableStateFlow(0)
    val queued: StateFlow<Int> = _queued

    private val _enabled = MutableStateFlow(true)
    val mirrorEnabled: StateFlow<Boolean> = _enabled

    private val _rules = MutableStateFlow(NotificationRules())
    val rules: StateFlow<NotificationRules> = _rules

    /** Every app the owner could choose: those with a launcher icon, apart from this one. */
    private fun installedApps(): List<Pair<String, String>> {
        val pm = app.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(launcher, 0).map { it.activityInfo.packageName to it.loadLabel(pm).toString() }
            .distinctBy { it.first }.filter { it.first != app.packageName }
            .sortedBy { it.second.lowercase() }
    }

    private val prefs get() = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Idempotent: called by whoever comes first, the server or the listener. */
    fun start(context: Context) = synchronized(lock) {
        if (started) return
        app = context.applicationContext
        started = true
        _enabled.value = prefs.getBoolean("mirror", true)
        loadRules()
        _granted.value = hasAccess()
        app.contentResolver.registerContentObserver(
            Settings.Secure.getUriFor("enabled_notification_listeners"), false,
            object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) = refreshAccess()
            },
        )
        if (_granted.value) rebind()
    }

    /** 006 mirrored everything unless switched off; the first start of 008 moves what the owner chose to "only chosen apps". */
    private fun loadRules() {
        val on = prefs.getStringSet("on", emptySet())!!.toSet()
        val off = prefs.getStringSet("off", emptySet())!!.toSet()
        val calls = prefs.getBoolean("calls", true)
        if (prefs.getInt("rulesVersion", 0) < NotificationRules.VERSION) {
            val migrated = NotificationRules.migrate(on, off, installedApps().mapTo(HashSet()) { it.first }, calls)
            _rules.value = migrated
            saveRules(migrated)
        } else {
            _rules.value = NotificationRules(on, off, prefs.getBoolean("newAppsOn", false), calls)
        }
    }

    private fun saveRules(r: NotificationRules) {
        prefs.edit().putStringSet("on", r.on).putStringSet("off", r.off).putBoolean("newAppsOn", r.newAppsOn)
            .putBoolean("calls", r.callsEnabled).putInt("rulesVersion", NotificationRules.VERSION).apply()
    }

    fun hasAccess(): Boolean = NotificationManagerCompat.getEnabledListenerPackages(app).contains(app.packageName)

    /** After a reinstall the system may leave the listener unbound until asked. */
    fun rebind() {
        runCatching {
            NotificationListenerService.requestRebind(ComponentName(app, PhoneNotificationListener::class.java))
        }
    }

    fun refreshAccess() {
        val now = hasAccess()
        val was = _granted.value
        _granted.value = now
        if (now == was) return
        if (now) {
            prefs.edit().putBoolean("everGranted", true).apply()
            rebind()
            cancelAttention()
        } else {
            _connected.value = false
            if (prefs.getBoolean("everGranted", false)) postAttention()
        }
        broadcast(Event(notification_access = if (now) NotificationAccess.NOTIFICATION_ACCESS_GRANTED else NotificationAccess.NOTIFICATION_ACCESS_REVOKED))
    }

    fun connected(service: NotificationListenerService) {
        listener = service
        _connected.value = true
        prefs.edit().putBoolean("everGranted", true).apply()
        if (!_granted.value) refreshAccess()
        // A call already on screen when the listener (re)connects.
        runCatching { service.activeNotifications.orEmpty().filter(::isCall).forEach(::callPosted) }
    }

    fun disconnected() {
        listener = null
        _connected.value = false
        refreshAccess()
    }

    // ---- what the listener sees ----

    fun posted(sbn: StatusBarNotification, importance: Int) {
        notePosted(sbn.packageName)
        // A call is not an ordinary notification: it skips the exclusions, the per-app rules and the queue (008).
        if (isCall(sbn)) return callPosted(sbn)
        if (!_enabled.value) return
        val note = describe(sbn, importance) ?: return
        val digest = listOf(note.title, note.text, note.can_reply).hashCode()
        synchronized(lock) {
            if (lastSent[note.key] == digest) return    // an update that changes nothing we show
            lastSent[note.key] = digest
            if (lastSent.size > 500) lastSent.keys.drop(250).forEach { lastSent.remove(it) }
        }
        deliver(note)
    }

    fun removed(key: String) {
        callRemoved(key)
        synchronized(lock) {
            lastSent.remove(key)
            if (subscribers.isEmpty()) {
                queue.removeAll { it.note.key == key }
                _queued.value = queue.size
                return
            }
        }
        broadcast(Event(notifications_removed = listOf(key)))
    }

    private fun deliver(note: PhoneNotification) {
        val live = synchronized(lock) {
            if (subscribers.isEmpty()) {
                purge()
                queue.removeAll { it.note.key == note.key }
                queue.addLast(Queued(note, System.currentTimeMillis()))
                while (queue.size > QUEUE_MAX) queue.removeFirst()
                _queued.value = queue.size
                false
            } else true
        }
        if (live) {
            _sentMs.value = System.currentTimeMillis()
            broadcast(Event(notifications_posted = listOf(note)))
        }
    }

    private fun purge() {
        val cutoff = System.currentTimeMillis() - QUEUE_MS
        queue.removeAll { it.atMs < cutoff }
    }

    private fun broadcast(event: Event) {
        val targets = synchronized(lock) { subscribers.toList() }
        targets.forEach { it(event) }
    }

    /** Whether it is worth the Mac's attention: skips ongoing, silent, grouped summaries and media controls. */
    private fun describe(sbn: StatusBarNotification, importance: Int): PhoneNotification? {
        val pkg = sbn.packageName
        if ((pkg == app.packageName && sbn.notification.channelId != TEST_CHANNEL) || !allows(pkg)) return null
        val n = sbn.notification
        if (importance < NotificationManager.IMPORTANCE_DEFAULT) return null
        val skipFlags = Notification.FLAG_ONGOING_EVENT or Notification.FLAG_FOREGROUND_SERVICE or Notification.FLAG_GROUP_SUMMARY
        if (n.flags and skipFlags != 0) return null
        if (n.category in skipCategories) return null
        val extras = n.extras
        val title = (extras.getCharSequence(Notification.EXTRA_TITLE) ?: "").toString()
        val text = bodyOf(extras)
        if (title.isBlank() && text.isBlank()) return null
        val reply = replyAction(n)
        return PhoneNotification(
            key = sbn.key, package_name = pkg, app_name = labelOf(pkg),
            title = title.take(300), text = text.take(2000), posted_ms = sbn.postTime,
            category = n.category.orEmpty(),
            can_reply = reply != null, reply_label = reply?.title?.toString().orEmpty(),
            can_open = n.contentIntent != null,
            group_key = n.group.orEmpty(),
        )
    }

    private val skipCategories = setOf(
        Notification.CATEGORY_TRANSPORT, Notification.CATEGORY_PROGRESS, Notification.CATEGORY_SERVICE,
        Notification.CATEGORY_SYSTEM, Notification.CATEGORY_STATUS, Notification.CATEGORY_NAVIGATION,
    )

    @Suppress("DEPRECATION")
    private fun bodyOf(extras: Bundle): String {
        // A conversation: the newest line, with who said it.
        val lines = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        val last = lines?.lastOrNull() as? Bundle
        if (last != null) {
            val said = last.getCharSequence("text")?.toString().orEmpty()
            val who = (last.getCharSequence("sender") ?: (last.get("sender_person") as? android.app.Person)?.name)?.toString().orEmpty()
            val group = extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE) != null
            if (said.isNotBlank()) return if (group && who.isNotBlank()) "$who: $said" else said
        }
        return (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT) ?: "").toString()
    }

    private val labels = HashMap<String, String>()
    private fun labelOf(pkg: String): String = labels.getOrPut(pkg) {
        runCatching { app.packageManager.getApplicationLabel(app.packageManager.getApplicationInfo(pkg, 0)).toString() }.getOrDefault(pkg)
    }

    private fun replyAction(n: Notification): Notification.Action? =
        n.actions?.firstOrNull { a -> a.remoteInputs?.any { it.allowFreeFormInput } == true }

    fun allows(pkg: String): Boolean = _rules.value.allows(pkg)

    // ---- NotificationBridge ----

    override fun subscribe(onEvent: (Event) -> Unit): AutoCloseable {
        val first: Event
        synchronized(lock) {
            purge()
            first = Event(
                notifications_posted = queue.map { it.note.copy(replayed = true) },
                notification_access = accessNow(),
            )
            queue.clear()
            _queued.value = 0
            subscribers += onEvent
            _macs.value = subscribers.size
        }
        onEvent(first)
        if (first.notifications_posted.isNotEmpty()) _sentMs.value = System.currentTimeMillis()
        return AutoCloseable {
            synchronized(lock) { subscribers -= onEvent; _macs.value = subscribers.size }
        }
    }

    private fun accessNow() =
        if (_granted.value) NotificationAccess.NOTIFICATION_ACCESS_GRANTED else NotificationAccess.NOTIFICATION_ACCESS_REVOKED

    override fun state(): NotificationState {
        val service = listener
        val active = if (service == null || !_enabled.value) emptyList() else runCatching {
            val ranking = service.currentRanking
            service.activeNotifications.orEmpty().mapNotNull { sbn ->
                val r = NotificationListenerService.Ranking()
                val importance = if (ranking.getRanking(sbn.key, r)) r.importance else NotificationManager.IMPORTANCE_DEFAULT
                describe(sbn, importance)
            }.sortedBy { it.posted_ms }
        }.getOrDefault(emptyList())
        return NotificationState(access = accessNow(), mirror_enabled = _enabled.value, active = active, calls = currentCalls())
    }

    override fun act(request: NotificationActionRequest): List<ItemResult> {
        val service = listener ?: return request.keys.map { ItemResult(id = it, error = "Notification Access is off on the phone") }
        return request.keys.map { key ->
            runCatching {
                when (request.kind) {
                    NotificationActionKind.NOTIFICATION_ACTION_KIND_DISMISS -> service.cancelNotification(key)
                    NotificationActionKind.NOTIFICATION_ACTION_KIND_REPLY -> reply(service, key, request.text)
                    NotificationActionKind.NOTIFICATION_ACTION_KIND_OPEN -> open(service, key)
                }
                ItemResult(id = key)
            }.getOrElse { ItemResult(id = key, error = it.message ?: it.javaClass.simpleName) }
        }
    }

    private fun find(service: NotificationListenerService, key: String): StatusBarNotification =
        service.getActiveNotifications(arrayOf(key)).firstOrNull() ?: error("That notification is gone from the phone")

    private fun reply(service: NotificationListenerService, key: String, text: String) {
        val action = replyAction(find(service, key).notification) ?: error("This notification can't be replied to")
        val inputs = action.remoteInputs.filter { it.allowFreeFormInput }.toTypedArray()
        val results = Bundle()
        inputs.forEach { results.putCharSequence(it.resultKey, text) }
        val fill = Intent()
        RemoteInput.addResultsToIntent(inputs, fill, results)
        RemoteInput.setResultsSource(fill, RemoteInput.SOURCE_FREE_FORM_INPUT)
        action.actionIntent.send(app, 0, fill)
    }

    private fun open(service: NotificationListenerService, key: String) {
        val intent = find(service, key).notification.contentIntent ?: error("This notification has nothing to open")
        val options = android.app.ActivityOptions.makeBasic().apply {
            if (android.os.Build.VERSION.SDK_INT >= 34) {
                setPendingIntentBackgroundActivityStartMode(android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
            }
        }
        intent.send(app, 0, null, null, null, null, options.toBundle())
    }

    /** Every launchable app with its rule, and its tab and essential reason, for the phone's page and the Mac's list alike. */
    override fun apps(): NotificationAppList {
        val list = _rules.value.list(installedApps(), _enabled.value)
        val kinds = kinds(list.apps.map { it.package_name })
        return list.copy(apps = list.apps.map { a ->
            val k = kinds.getValue(a.package_name)
            a.copy(group = k.group.label, essential = k.essential?.label.orEmpty())
        })
    }

    override fun setPrefs(request: NotificationPrefsRequest): NotificationAppList {
        if (request.set_mirror_enabled) setMirrorEnabled(request.mirror_enabled)
        val r = _rules.value.apply(request)
        if (r != _rules.value) {
            _rules.value = r
            saveRules(r)
        }
        return apps()
    }

    fun setMirrorEnabled(on: Boolean) {
        _enabled.value = on
        prefs.edit().putBoolean("mirror", on).apply()
    }

    fun setCallsEnabled(on: Boolean) {
        setPrefs(NotificationPrefsRequest(set_calls_enabled = true, calls_enabled = on))
    }

    /** Several apps at once (Select all, Turn on essentials, Undo): one change, one save. */
    fun setRules(changes: Map<String, Boolean>) {
        if (changes.isEmpty()) return
        setPrefs(NotificationPrefsRequest(rules = changes.map { (pkg, on) -> NotificationApp(package_name = pkg, enabled = on) }))
    }

    // ---- what kind of app it is (Choose apps tabs and essentials) ----

    /** When each app last posted a notification, whether or not it is synced: only the essentials use it. Kept on the phone. */
    private val recentPrefs get() = app.getSharedPreferences("notification_recent", Context.MODE_PRIVATE)
    private val recent: HashMap<String, Long> by lazy {
        HashMap<String, Long>().apply { recentPrefs.all.forEach { (k, v) -> if (v is Long) put(k, v) } }
    }

    private fun notePosted(pkg: String) {
        if (pkg == app.packageName) return
        val now = System.currentTimeMillis()
        synchronized(recent) {
            if (now - (recent[pkg] ?: 0L) < 3_600_000L) return    // an hour is fine-grained enough
            recent[pkg] = now
        }
        recentPrefs.edit().putLong(pkg, now).apply()
    }

    fun postedRecently(pkg: String): Boolean =
        synchronized(recent) { System.currentTimeMillis() - (recent[pkg] ?: 0L) < RECENT_MS }

    private const val RECENT_MS = 7 * 24 * 3_600_000L

    private class AppKind(val group: AppGroups.Group, val essential: AppGroups.Reason?)

    /** What kind of app each one is does not change while it stays installed: looked up once. */
    private val groups = HashMap<String, AppGroups.Group>()

    /** Each app's tab and, for an essential, why: the curated lists first, then what Android says about it. */
    private fun kinds(pkgs: List<String>): Map<String, AppKind> {
        val pm = app.packageManager
        return pkgs.associateWith { pkg ->
            val group = synchronized(groups) { groups[pkg] } ?: run {
                val info = runCatching { pm.getApplicationInfo(pkg, 0) }.getOrNull()
                val hint = when (info?.category) {
                    android.content.pm.ApplicationInfo.CATEGORY_SOCIAL -> AppGroups.Hint.Social
                    android.content.pm.ApplicationInfo.CATEGORY_PRODUCTIVITY -> AppGroups.Hint.Productivity
                    android.content.pm.ApplicationInfo.CATEGORY_NEWS -> AppGroups.Hint.News
                    else -> AppGroups.Hint.Other
                }
                // An updated system app (Chrome, Gmail on some phones) is one the owner keeps current: not "System".
                val system = info != null && info.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM != 0 &&
                    info.flags and android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP == 0
                AppGroups.group(pkg, hint, system).also { synchronized(groups) { groups[pkg] = it } }
            }
            AppKind(group, AppGroups.essential(pkg, postedRecently(pkg)))
        }
    }

    fun setRule(pkg: String, enabled: Boolean) {
        setPrefs(NotificationPrefsRequest(rules = listOf(NotificationApp(package_name = pkg, enabled = enabled))))
    }


    // ---- calls (008) ----

    private class Tracked(
        val call: PhoneCall, val answer: PendingIntent?, val decline: PendingIntent?, val hangUp: PendingIntent?,
    )
    private val tracked = LinkedHashMap<String, Tracked>()

    private fun isCall(sbn: StatusBarNotification): Boolean {
        val n = sbn.notification
        if (sbn.packageName == app.packageName && n.channelId != TEST_CHANNEL) return false
        return n.category == Notification.CATEGORY_CALL ||
            n.extras.getString(Notification.EXTRA_TEMPLATE) == "android.app.Notification\$CallStyle"
    }

    @Suppress("DEPRECATION")
    private fun callPosted(sbn: StatusBarNotification) {
        if (!_rules.value.callsEnabled) return
        val n = sbn.notification
        val extras = n.extras
        val sdk31 = android.os.Build.VERSION.SDK_INT >= 31
        val type = if (sdk31) extras.getInt(Notification.EXTRA_CALL_TYPE, 0) else 0
        val person = if (sdk31) extras.getParcelable<android.app.Person>(Notification.EXTRA_CALL_PERSON) else null
        val title = (extras.getCharSequence(Notification.EXTRA_TITLE) ?: "").toString()
        val text = (extras.getCharSequence(Notification.EXTRA_TEXT) ?: "").toString()
        val caller = CallLogic.callerOf(person?.name?.toString(), title)
        val state = CallLogic.stateOf(type, n.fullScreenIntent != null)
        val answer = (if (sdk31) extras.getParcelable<PendingIntent>(Notification.EXTRA_ANSWER_INTENT) else null)
            ?: actionIntent(n, CallAction.CALL_ACTION_ANSWER)
        val decline = (if (sdk31) extras.getParcelable<PendingIntent>(Notification.EXTRA_DECLINE_INTENT) else null)
            ?: actionIntent(n, CallAction.CALL_ACTION_DECLINE)
        val hangUp = (if (sdk31) extras.getParcelable<PendingIntent>(Notification.EXTRA_HANG_UP_INTENT) else null)
            ?: actionIntent(n, CallAction.CALL_ACTION_HANG_UP)
        val event: PhoneCall
        synchronized(lock) {
            val before = tracked[sbn.key]?.call
            val ringing = state == CallState.CALL_STATE_RINGING
            event = PhoneCall(
                key = sbn.key, state = state, caller = caller, number = CallLogic.numberIn(caller, text, title),
                package_name = sbn.packageName, app_name = labelOf(sbn.packageName),
                since_ms = if (before != null && before.state == state) before.since_ms else System.currentTimeMillis(),
                can_answer = ringing && answer != null,
                can_decline = (if (ringing) decline else hangUp ?: decline) != null,
            )
            if (before == event) return
            tracked[sbn.key] = Tracked(event, answer, decline, hangUp)
        }
        // The state and the app, never the caller: logs stay free of who rings.
        android.util.Log.i("andmac", "call ${event.state} from ${event.package_name} answer=${event.can_answer} decline=${event.can_decline}")
        broadcast(Event(calls = listOf(event)))
    }

    private fun callRemoved(key: String) {
        val gone = synchronized(lock) { tracked.remove(key) } ?: return
        android.util.Log.i("andmac", "call ENDED from ${gone.call.package_name}")
        broadcast(Event(calls = listOf(gone.call.copy(state = CallState.CALL_STATE_ENDED, can_answer = false, can_decline = false))))
    }

    private fun currentCalls(): List<PhoneCall> =
        if (!_rules.value.callsEnabled) emptyList() else synchronized(lock) { tracked.values.map { it.call } }

    /** The notification's own action for [what]: by semantic action first, then by its title. */
    private fun actionIntent(n: Notification, what: CallAction): PendingIntent? {
        val actions = n.actions.orEmpty()
        if (what == CallAction.CALL_ACTION_ANSWER) {
            actions.firstOrNull { it.semanticAction == Notification.Action.SEMANTIC_ACTION_CALL }?.let { return it.actionIntent }
        }
        return actions.firstOrNull { CallLogic.matchesTitle(what, it.title?.toString().orEmpty()) }?.actionIntent
    }

    override fun callAction(request: CallActionRequest): ItemResult {
        val t = synchronized(lock) { tracked[request.key] } ?: return ItemResult(id = request.key, error = "That call is over")
        val intent = when (request.action) {
            CallAction.CALL_ACTION_ANSWER -> t.answer
            CallAction.CALL_ACTION_DECLINE -> t.decline
            CallAction.CALL_ACTION_HANG_UP -> t.hangUp ?: t.decline
            else -> null
        } ?: return ItemResult(id = request.key, error = "This call cannot be ${if (request.action == CallAction.CALL_ACTION_ANSWER) "answered" else "ended"} from the Mac")
        return runCatching {
            val options = android.app.ActivityOptions.makeBasic().apply {
                if (android.os.Build.VERSION.SDK_INT >= 34) {
                    setPendingIntentBackgroundActivityStartMode(android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                }
            }
            intent.send(app, 0, null, null, null, null, options.toBundle())
            ItemResult(id = request.key)
        }.getOrElse { ItemResult(id = request.key, error = it.message ?: it.javaClass.simpleName) }
    }

    // ---- the owner ----

    override fun requestAccess() = postAttention()

    fun accessSettingsIntent(): Intent =
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, ComponentName(app, PhoneNotificationListener::class.java).flattenToString())
        } else Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)

    /** A notification the owner can tap to land on the right system screen, which an app cannot open from the background. */
    private fun postAttention() {
        val nm = app.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(ATTENTION_CHANNEL, "Needs attention", NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(
            app, 0, accessSettingsIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        nm.notify(
            ATTENTION_ID,
            Notification.Builder(app, ATTENTION_CHANNEL)
                .setContentTitle("Notification mirror stopped")
                .setContentText("Notification Access is off. Tap to turn it on for macHand.")
                .setSmallIcon(R.drawable.ic_stat_machand)
                .setContentIntent(open).setAutoCancel(true).build(),
        )
    }

    private fun cancelAttention() {
        app.getSystemService(NotificationManager::class.java).cancel(ATTENTION_ID)
    }
}
