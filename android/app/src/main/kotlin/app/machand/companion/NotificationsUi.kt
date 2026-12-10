package app.machand.companion

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.andmac.proto.NotificationApp
import app.machand.companion.ui.Design
import app.machand.companion.ui.ErrorCard
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Icons
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.PrimaryButton
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.SearchPill
import app.machand.companion.ui.StatusBanner
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Type
import app.machand.companion.ui.Glyph
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.TonalButton
import app.machand.server.AppGroups
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

internal fun notificationAccessEverGranted(ctx: android.content.Context) =
    ctx.getSharedPreferences("notifications", android.content.Context.MODE_PRIVATE).getBoolean("everGranted", false)

private fun openAccessSettings(ctx: android.content.Context) =
    ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))

/** Home row: whether notifications reach the Mac, and the one step that is missing when they do not (006). Opens [NotificationsPage]. */
@Composable
internal fun NotificationsCard(preview: String? = null, open: () -> Unit) {
    val ctx = LocalContext.current
    val realGranted by NotificationHub.granted.collectAsState()
    val granted = realGranted && preview != "home-revoked"
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    val macs by NotificationHub.macs.collectAsState()
    val queued by NotificationHub.queued.collectAsState()
    val sent by NotificationHub.lastSentMs.collectAsState()
    val rules by NotificationHub.rules.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(30_000) } }

    if (!granted) {
        val was = notificationAccessEverGranted(ctx) || preview == "home-revoked"
        if (was) {
            ErrorCard("Notification sync stopped", "Notification access was turned off, so nothing reaches your Mac.") {
                PrimaryButton("Grant access") { openAccessSettings(ctx) }
            }
        }
        Glass(onClick = open) {
            TileRow(
                Icons.Bell, "Notification sync", if (was) "Needs attention" else "Off · needs notification access",
                tileColor = Design.Grey, subtitleColor = Design.t.amber,
            ) { if (was) Switch(false, null, enabled = false) else Glyph(Icons.ChevronRight, Color(0xFF79767D), 20.dp) }
        }
        return
    }
    var apps by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(rules) { apps = withContext(Dispatchers.IO) { runCatching { NotificationHub.apps().apps.count { it.enabled } }.getOrNull() } }
    val demo = preview == "home-connected"
    val count = if (demo) 14 else apps
    val last = if (demo) 120_000L else if (sent > 0) now - sent else -1L
    Glass {
        TileRow(
            Icons.Bell, "Notification sync",
            when {
                !enabled -> "Off · notifications stay on this phone"
                else -> listOfNotNull(
                    count?.let { "$it apps" },
                    if (last >= 0) "last sent ${ago(last)}" else null,
                    if (macs == 0 && queued > 0) "$queued waiting" else null,
                ).joinToString(" · ").ifEmpty { "Active" }
            },
            onClick = open,
        ) { Switch(enabled, { NotificationHub.setMirrorEnabled(it) }) }
    }
}

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "just now"
    ms < 3_600_000 -> "${ms / 60_000}m ago"
    else -> "${ms / 3_600_000}h ago"
}

private val TILES = listOf(0xFF2F9E5B, 0xFF25A35A, 0xFFC5483C, 0xFF2A8FD4, 0xFFD0603A, 0xFF8A8F98, 0xFF4A6FA5).map { Color(it) }

/** The Notification sync feature screen (006): the switch, what is sent, and the way to the per-app rules. */
@Composable
internal fun NotificationsPage(preview: String?, back: () -> Unit, chooseApps: () -> Unit) {
    val ctx = LocalContext.current
    val granted by NotificationHub.granted.collectAsState()
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    val macs by NotificationHub.macs.collectAsState()
    val queued by NotificationHub.queued.collectAsState()
    val sent by NotificationHub.lastSentMs.collectAsState()
    val rules by NotificationHub.rules.collectAsState()
    var apps by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    LaunchedEffect(rules) {
        apps = withContext(Dispatchers.IO) { runCatching { NotificationHub.apps().apps.let { l -> l.count { it.enabled } to l.size } }.getOrNull() }
    }
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(30_000) } }

    PageHeader("Notification sync", back)
    Glass {
        TileRow(Icons.Bell, "Send notifications to Mac", if (enabled) "Phone notifications appear on your Mac" else "Off · they stay on this phone") {
            Switch(enabled, { NotificationHub.setMirrorEnabled(it) }, enabled = granted)
        }
    }
    when {
        !granted -> ErrorCard("Notification access is off", "Turn it on so your apps' notifications can reach your Mac.") {
            PrimaryButton("Grant access") { openAccessSettings(ctx) }
        }
        !enabled -> StatusBanner("Off · nothing is sent to your Mac", ok = false)
        else -> StatusBanner(
            listOfNotNull(
                apps?.let { (on, all) -> "Active · $on of $all apps" } ?: "Active",
                if (sent > 0) "last sent ${ago(now - sent)}" else null,
                if (macs == 0 && queued > 0) "$queued waiting for your Mac" else null,
            ).joinToString(" · "),
        )
    }
    SectionLabel("Apps")
    Glass(onClick = chooseApps) {
        TileRow(Icons.Grid, "Choose apps", apps?.let { (on, all) -> "$on of $all apps send notifications" } ?: "Pick which apps send") {
            Glyph(Icons.ChevronRight, Color(0xFF79767D), 20.dp)
        }
    }
    Text(
        "Silent and ongoing notifications are skipped. Notifications go only to your paired Mac, encrypted, and are not stored in the cloud.",
        style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(horizontal = 6.dp),
    )
}

/** A bulk change on Choose apps that the owner can take back for a few seconds: each app's state before it. */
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

/** The bar over the bottom of Choose apps after a bulk change: what changed, and Undo for 6 s. */
@Composable
internal fun AppsUndoBar() {
    val u by AppsUndo.pending.collectAsState()
    val shown = u ?: return
    LaunchedEffect(shown) { delay(6_000); if (AppsUndo.pending.value === shown) AppsUndo.pending.value = null }
    val t = Design.t
    val bg = if (t.dark) Color(0xFFE6E6EA) else Color(0xFF2F3036)
    val fg = if (t.dark) Color(0xFF1B1B1F) else Color(0xFFE6E6EA)
    val action = if (t.dark) t.primary else Color(0xFFA9C7FF)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp).clip(RoundedCornerShape(14.dp)).background(bg).padding(start = 16.dp, end = 4.dp),
        horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(shown.text, style = Type.Body, color = fg, modifier = Modifier.weight(1f))
        TextAction("Undo", color = action) { AppsUndo.undo() }
    }
}

private const val ALL = "All"
private const val ON = "On"
private const val ESSENTIALS = "Essentials"
private val TABS = listOf(ALL, ON, ESSENTIALS) + AppGroups.Group.entries.map { it.label }

/** One category per tab, underlined when chosen; the row scrolls sideways. */
@Composable
private fun CategoryTabs(selected: String, onSelect: (String) -> Unit) {
    val t = Design.t
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).drawBehind {
            drawLine(t.tabBorder, Offset(0f, size.height - 0.5.dp.toPx()), Offset(size.width, size.height - 0.5.dp.toPx()), 1.dp.toPx())
        },
    ) {
        TABS.forEach { tab ->
            val on = tab == selected
            Text(
                tab, style = Type.Filter, color = if (on) t.primary else t.idleFg,
                modifier = Modifier.clickable { onSelect(tab) }.drawBehind {
                    if (on) drawRect(t.primary, Offset(0f, size.height - 2.dp.toPx()), androidx.compose.ui.geometry.Size(size.width, 2.dp.toPx()))
                }.padding(horizontal = 12.dp, vertical = 13.dp),
            )
        }
    }
}

/** Choose apps (006/008): essentials in one tap, a tab per kind of app, Select all for the tab, and one switch per app. */
@Composable
internal fun AppsPage(back: () -> Unit, grant: () -> Unit) {
    var apps by remember { mutableStateOf<List<NotificationApp>?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var tab by rememberSaveable { mutableStateOf(ALL) }
    val rules by NotificationHub.rules.collectAsState()
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    val granted by NotificationHub.granted.collectAsState()
    val sent by NotificationHub.lastSentMs.collectAsState()
    LaunchedEffect(rules) { apps = withContext(Dispatchers.IO) { NotificationHub.apps().apps } }
    DisposableEffect(Unit) { onDispose { AppsUndo.pending.value = null } }

    PageHeader("Choose apps", back)
    Text(
        "Only the apps you choose below are synced to your Mac.",
        style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(horizontal = 6.dp),
    )
    val callsOn = rules.callsEnabled
    Glass {
        TileRow(Icons.Bell, "Calls", if (callsOn) "Incoming calls appear on your Mac" else "Off", tileColor = Design.Grey) {
            Switch(callsOn, { NotificationHub.setCallsEnabled(it) })
        }
    }

    if (!granted) {
        ErrorCard("Notification access is off", "Turn it on so your apps' notifications can reach your Mac.") {
            PrimaryButton("Grant access", onClick = grant)
        }
    }
    val list = apps
    if (list == null) {
        Text("Loading apps…", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(4.dp))
        return
    }
    val on = list.count { it.enabled }
    val now = System.currentTimeMillis()
    StatusBanner(
        if (!enabled) "Sync is off · nothing is sent to your Mac" else "Active · $on of ${list.size} apps" + if (sent > 0) " · last sent ${ago(now - sent)}" else "",
        ok = enabled,
    )

    val essentials = list.filter { it.essential.isNotEmpty() }
    if (essentials.isNotEmpty()) {
        val off = essentials.count { !it.enabled }
        Glass {
            if (off == 0) {
                TileRow(Icons.Check, "Essentials are on", "${countApps(essentials.size)} you are likely to want on your Mac", tileColor = Design.t.primary) {
                    TextAction("See which") { tab = ESSENTIALS; query = "" }
                }
            } else Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                TileRow(
                    Icons.Bell, "Recommended: ${countApps(essentials.size)}",
                    "Messaging, calls, email and calendar · $off ${if (off == 1) "is" else "are"} off", tileColor = Design.t.primary,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    TonalButton("Turn on essentials", Modifier.weight(1f)) { AppsUndo.bulk(essentials, true) { "Turned on ${countApps(it)}" } }
                    TextAction("See which") { tab = ESSENTIALS; query = "" }
                }
            }
        }
    }

    SearchPill(query) { query = it }
    CategoryTabs(tab) { tab = it }
    val shown = list.filter { a ->
        (query.isBlank() || a.name.contains(query, ignoreCase = true)) && when (tab) {
            ALL -> true
            ON -> a.enabled
            ESSENTIALS -> a.essential.isNotEmpty()
            else -> a.group.ifEmpty { AppGroups.Group.Other.label } == tab
        }
    }
    val shownOn = shown.count { it.enabled }
    Row(Modifier.fillMaxWidth().padding(start = 4.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        Text(if (query.isBlank()) "$shownOn of ${shown.size} on" else "${shown.size} ${if (shown.size == 1) "match" else "matches"} · $shownOn on", style = Type.Note, color = Design.t.secondary)
        Row {
            val dim = Design.t.secondary
            TextAction("Select all", color = if (shownOn < shown.size) Design.t.primary else dim) {
                AppsUndo.bulk(shown, true) { "Turned on ${countApps(it)}" }
            }
            TextAction("Deselect all", color = if (shownOn > 0) Design.t.primary else dim) {
                AppsUndo.bulk(shown, false) { "Turned off ${countApps(it)}" }
            }
        }
    }
    Glass(shape = Design.ListCardShape, padding = 0.dp, modifier = Modifier.padding(0.dp)) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 6.dp)) {
            shown.forEach { a ->
                val note = if (tab == ESSENTIALS) a.essential.let { if (it == AppGroups.Reason.Banking.label) "$it · sent this week" else it }
                else if (a.suggested) "Suggested" else null
                Row(Modifier.fillMaxWidth().height(62.dp).padding(horizontal = 6.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)).background(TILES[(a.package_name.hashCode() and 0x7fffffff) % TILES.size]),
                        contentAlignment = Alignment.Center,
                    ) { Text(a.name.firstOrNull()?.uppercase() ?: "?", style = Type.Title.copy(fontSize = androidx.compose.ui.unit.TextUnit(18f, androidx.compose.ui.unit.TextUnitType.Sp)), color = Color.White) }
                    Column(Modifier.weight(1f)) {
                        Text(a.name, style = Type.Row, color = Design.t.text, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                        if (note != null) Text(note, style = Type.Note, color = Design.t.secondary)
                    }
                    Switch(a.enabled, { NotificationHub.setRule(a.package_name, it) })
                }
            }
            if (shown.isEmpty()) Text(if (query.isBlank()) "No apps here." else "No app matches.", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(vertical = 16.dp, horizontal = 6.dp))
        }
    }
    Text(
        if (tab == ESSENTIALS) "Picked from what the app is (messaging, calls, email, calendar, banking) and whether it sent a notification this week. Silent and ongoing notifications are skipped."
        else "Select all and Deselect all change only the apps in this tab. Silent and ongoing notifications are skipped. Calls are not affected by these switches.",
        style = Type.Note.copy(lineHeight = androidx.compose.ui.unit.TextUnit(17.5f, androidx.compose.ui.unit.TextUnitType.Sp)),
        color = Design.t.secondary, modifier = Modifier.padding(horizontal = 6.dp),
    )
    // Room for the Undo bar so it never covers the last row.
    androidx.compose.foundation.layout.Spacer(Modifier.height(56.dp))
}
