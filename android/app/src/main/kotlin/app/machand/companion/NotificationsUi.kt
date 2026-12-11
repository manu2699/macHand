package app.machand.companion

import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.andmac.proto.NotificationApp
import app.machand.companion.ui.CircleButton
import app.machand.companion.ui.Design
import app.machand.companion.ui.ErrorCard
import app.machand.companion.ui.FeatureTile
import app.machand.companion.ui.FilterChip
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Icons
import app.machand.companion.ui.ListDivider
import app.machand.companion.ui.ListRow
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.PrimaryButton
import app.machand.companion.ui.SearchPill
import app.machand.companion.ui.SecondaryButton
import app.machand.companion.ui.SettingsGear
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Type
import app.machand.server.AppGroups
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext

internal fun notificationAccessEverGranted(ctx: android.content.Context) =
    ctx.getSharedPreferences("notifications", android.content.Context.MODE_PRIVATE).getBoolean("everGranted", false)

private fun openAccessSettings(ctx: android.content.Context) =
    ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))

/** Home: the alert when notification access was given once and then taken away (006). Nothing otherwise. */
@Composable
internal fun NotificationsAccessAlert(preview: String? = null) {
    val ctx = LocalContext.current
    val realGranted by NotificationHub.granted.collectAsState()
    val granted = realGranted && preview != "home-revoked"
    if (granted) return
    if (!notificationAccessEverGranted(ctx) && preview != "home-revoked") return
    ErrorCard("Notification sync stopped", "Notification access was turned off.") {
        PrimaryButton("Turn it back on") { openAccessSettings(ctx) }
    }
}

/** Home tile: whether notifications reach the Mac, with the switch. Opens the Alerts tab. */
@Composable
internal fun NotificationsTile(preview: String? = null, modifier: Modifier = Modifier, open: () -> Unit) {
    val realGranted by NotificationHub.granted.collectAsState()
    val granted = realGranted && preview != "home-revoked"
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    val macs by NotificationHub.macs.collectAsState()
    val queued by NotificationHub.queued.collectAsState()
    val sent by NotificationHub.lastSentMs.collectAsState()
    val rules by NotificationHub.rules.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(30_000) } }
    var apps by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(rules) { apps = withContext(Dispatchers.IO) { runCatching { NotificationHub.apps().apps.count { it.enabled } }.getOrNull() } }
    val demo = preview == "home-connected"
    val count = if (demo) 14 else apps
    val last = if (demo) 120_000L else if (sent > 0) now - sent else -1L
    val status = when {
        !granted -> "Needs access"
        !enabled -> "Off"
        macs == 0 && queued > 0 -> "$queued waiting"
        else -> listOfNotNull(count?.let { countApps(it) }, if (last >= 0) ago(last) else null).joinToString(" · ").ifEmpty { "On" }
    }
    FeatureTile(
        Icons.Bell, Design.Amber, "Notifications", status, modifier,
        statusColor = if (!granted) Design.t.accent else Design.t.secondary, onClick = open,
    ) { Switch(enabled && granted, { NotificationHub.setMirrorEnabled(it) }, enabled = granted, compact = true) }
}

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "just now"
    ms < 3_600_000 -> "${ms / 60_000}m ago"
    else -> "${ms / 3_600_000}h ago"
}

/** Letter tiles cycle the flat palette; null is the ink tile. */
private val TILES: List<Color?> = listOf(Design.Amber, Design.Mint, Design.Coral, Design.SoftMint, null, Design.SoftAmber)

/** A bulk change on the Alerts tab that the owner can take back for a few seconds: each app's state before it. */
internal data class RulesUndo(val text: String, val before: Map<String, Boolean>)

internal object AppsUndo {
    val pending = MutableStateFlow<RulesUndo?>(null)

    /** Switches every app in [apps] to [on]; no confirm, the bar below offers Undo instead. */
    fun bulk(apps: List<NotificationApp>, on: Boolean, text: (Int) -> String) {
        val before = apps.filter { it.enabled != on }.associate { it.package_name to it.enabled }
        if (before.isEmpty()) return
        NotificationHub.setRules(before.mapValues { on })
        pending.value = RulesUndo(text(before.size), before)
    }

    fun undo() {
        val u = pending.value ?: return
        pending.value = null
        NotificationHub.setRules(u.before)
    }
}

private fun countApps(n: Int) = if (n == 1) "1 app" else "$n apps"

/** The bar above the tab bar after a bulk change: what changed, and Undo for 6 s. */
@Composable
internal fun AppsUndoBar() {
    val u by AppsUndo.pending.collectAsState()
    var last by remember { mutableStateOf<RulesUndo?>(null) }
    if (u != null) last = u
    LaunchedEffect(u) { val now = u ?: return@LaunchedEffect; delay(6_000); if (AppsUndo.pending.value === now) AppsUndo.pending.value = null }
    androidx.compose.animation.AnimatedVisibility(
        u != null,
        enter = androidx.compose.animation.slideInVertically(androidx.compose.animation.core.spring(dampingRatio = .8f)) { it * 2 } + androidx.compose.animation.fadeIn(),
        exit = androidx.compose.animation.slideOutVertically { it * 2 } + androidx.compose.animation.fadeOut(),
    ) { last?.let { UndoBarBody(it) } }
}

@Composable
private fun UndoBarBody(shown: RulesUndo) {
    val t = Design.t
    val shape = RoundedCornerShape(16.dp)
    // Amber reads on forest; on the cream bar of the dark theme the deeper amber text colour does.
    val action = if (t.dark) Color(0xFF8A5A00) else Design.Amber
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 18.dp).shadow(14.dp, shape, ambientColor = t.glassShadow, spotColor = t.glassShadow)
            .clip(shape).background(t.primary).padding(start = 16.dp, end = 4.dp),
        horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(shown.text, style = Type.BodyMedium, color = t.onPrimary, modifier = Modifier.weight(1f))
        TextAction("Undo", color = action) { AppsUndo.undo() }
    }
}

private const val ALL = "All"
private const val ON = "On"
private const val ESSENTIALS = "Essentials"
private val TABS = listOf(ALL, ON, ESSENTIALS) + AppGroups.Group.entries.map { it.label }

/**
 * The Alerts tab (006/008): notification sync on or off, which apps send, essentials in one tap, a filter per kind
 * of app with Select all for it, one switch per app, and calls.
 */
@Composable
internal fun AlertsTab(preview: String?, openSettings: () -> Unit) {
    val ctx = LocalContext.current
    var apps by remember { mutableStateOf<List<NotificationApp>?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(preview == "apps") }
    var tab by rememberSaveable { mutableStateOf(ALL) }
    val rules by NotificationHub.rules.collectAsState()
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    val granted by NotificationHub.granted.collectAsState()
    val macs by NotificationHub.macs.collectAsState()
    val queued by NotificationHub.queued.collectAsState()
    val sent by NotificationHub.lastSentMs.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(30_000) } }
    LaunchedEffect(rules) { apps = withContext(Dispatchers.IO) { NotificationHub.apps().apps } }
    DisposableEffect(Unit) { onDispose { AppsUndo.pending.value = null } }
    val t = Design.t

    PageHeader("Alerts", subtitle = "Phone notifications on your Mac") {
        CircleButton(if (searching) Icons.Close else Icons.Search, if (searching) "Close search" else "Search apps") {
            searching = !searching
            if (!searching) query = ""
        }
        SettingsGear(openSettings)
    }
    if (!granted) ErrorCard("Needs notification access", "Android has to let macHand read notifications first.") {
        PrimaryButton("Allow access") { openAccessSettings(ctx) }
    }

    val list = apps
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) { TABS.forEach { name -> FilterChip(name, name == tab) { tab = name } } }

    val shown = list.orEmpty().filter { a ->
        (query.isBlank() || a.name.contains(query, ignoreCase = true)) && when (tab) {
            ALL -> true
            ON -> a.enabled
            ESSENTIALS -> a.essential.isNotEmpty()
            else -> a.group.ifEmpty { AppGroups.Group.Other.label } == tab
        }
    }
    val shownOn = shown.count { it.enabled }

    // Summary: the master switch, what was sent, and Select all for this filter.
    Glass(shape = RoundedCornerShape(20.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(
                    when {
                        !enabled -> "Notification sync is off"
                        list != null -> "Syncing ${list.count { it.enabled }} of ${list.size} apps"
                        else -> "Notification sync is on"
                    },
                    style = Type.CardTitle, color = t.text,
                )
                Text(
                    if (!enabled) "Notifications stay on this phone"
                    else listOfNotNull(
                        if (sent > 0) "Last sent ${ago(now - sent)}" else "Nothing sent yet",
                        if (macs == 0 && queued > 0) "$queued waiting for your Mac" else null,
                    ).joinToString(" · "),
                    style = Type.Note, color = t.secondary, modifier = Modifier.padding(top = 2.dp),
                )
            }
            Switch(enabled, { NotificationHub.setMirrorEnabled(it) }, enabled = granted)
        }
        if (list != null) {
            Spacer(Modifier.height(12.dp))
            ListDivider()
            Row(Modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (query.isBlank()) "$shownOn of ${shown.size} on" else "${shown.size} ${if (shown.size == 1) "match" else "matches"} · $shownOn on",
                    style = Type.Note, color = t.secondary, modifier = Modifier.weight(1f),
                )
                TextAction("Select all", color = if (shownOn < shown.size) t.accent else t.muted) {
                    AppsUndo.bulk(shown, true) { "Turned on ${countApps(it)}" }
                }
                TextAction("Deselect all", color = if (shownOn > 0) t.accent else t.muted) {
                    AppsUndo.bulk(shown, false) { "Turned off ${countApps(it)}" }
                }
            }
        }
    }

    if (list == null) {
        Text("Loading apps…", style = Type.Note, color = t.secondary, modifier = Modifier.padding(4.dp))
        return
    }

    val essentials = list.filter { it.essential.isNotEmpty() }
    if (essentials.isNotEmpty() && tab != ESSENTIALS) {
        val off = essentials.count { !it.enabled }
        Glass {
            if (off == 0) {
                TileRow(Icons.Check, "Essentials are on", countApps(essentials.size), tileColor = Design.Mint) {
                    TextAction("See which") { tab = ESSENTIALS; query = "" }
                }
            } else Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                TileRow(
                    Icons.Bell, "Essentials · ${countApps(essentials.size)}",
                    "Messaging, calls, email, calendar · $off off", tileColor = Design.Amber,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    SecondaryButton("Turn on essentials", Modifier.weight(1f)) { AppsUndo.bulk(essentials, true) { "Turned on ${countApps(it)}" } }
                    TextAction("See which") { tab = ESSENTIALS; query = "" }
                }
            }
        }
    }

    if (searching || query.isNotEmpty()) SearchPill(query, { query = it })

    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
            shown.forEachIndexed { i, a ->
                if (i > 0) ListDivider()
                val note = if (tab == ESSENTIALS) a.essential.let { if (it == AppGroups.Reason.Banking.label) "$it · sent this week" else it }
                else if (a.suggested) "Suggested" else null
                ListRow(
                    null, a.name, note, tileColor = TILES[(a.package_name.hashCode() and 0x7fffffff) % TILES.size],
                    letter = a.name.firstOrNull()?.uppercase() ?: "?",
                ) { Switch(a.enabled, { NotificationHub.setRule(a.package_name, it) }, compact = true) }
            }
            if (shown.isEmpty()) Text(
                if (query.isBlank()) "No apps here." else "No app matches.", style = Type.Note, color = t.secondary,
                modifier = Modifier.padding(vertical = 16.dp),
            )
        }
    }

    val callsOn = rules.callsEnabled
    Glass {
        TileRow(Icons.Phone, "Calls", if (callsOn) "Answer or decline from your Mac" else "Off", tileColor = Design.SoftAmber) {
            Switch(callsOn, { NotificationHub.setCallsEnabled(it) })
        }
    }
    Text(
        (if (tab == ESSENTIALS) "Chosen by kind of app and whether it notified you this week. " else "Select all and Deselect all apply to this filter only. ") +
            "Silent and ongoing notifications are skipped. Encrypted, sent only to your paired Mac.",
        style = Type.Note, color = t.muted, modifier = Modifier.padding(horizontal = 6.dp),
    )
    // Room for the Undo bar so it never covers the last row.
    Spacer(Modifier.height(56.dp))
}
