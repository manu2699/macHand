package app.machand.companion

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.andmac.proto.NotificationApp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

private val Green = Color(0xFF34C759)
private val Orange = Color(0xFFFF9F0A)

/** Home: whether notifications reach the Mac, and the one step that is missing when they do not (006). */
@Composable
internal fun NotificationsCard(chooseApps: () -> Unit) {
    val ctx = LocalContext.current
    LaunchedEffect(Unit) { NotificationHub.start(ctx); NotificationHub.refreshAccess() }
    val granted by NotificationHub.granted.collectAsState()
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    val macs by NotificationHub.macs.collectAsState()
    val queued by NotificationHub.queued.collectAsState()
    val sent by NotificationHub.lastSentMs.collectAsState()
    val rules by NotificationHub.rules.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { now = System.currentTimeMillis(); delay(30_000) } }

    if (!granted) {
        Card {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Badge(Orange, "!")
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Title(if (ctxEverGranted(ctx)) "Notification mirror stopped" else "Show phone notifications on your Mac")
                    Note(if (ctxEverGranted(ctx)) "Notification Access was turned off, so nothing reaches your Mac."
                    else "Read them on your Mac, reply to messages, and dismiss them on both.")
                }
            }
            Note("Android shows a system screen. Turn macHand on and confirm the warning. If it is greyed out: App info ▸ ⋮ ▸ Allow restricted settings first.")
            Primary("Open settings") { ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }
        return
    }
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Badge(Green, "🔔")
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Title("Notifications on your Mac")
                Note(
                    when {
                        !enabled -> "Off"
                        macs == 0 -> "Mac not connected. Up to ${NotificationHub.QUEUE_MAX} notifications wait ${NotificationHub.QUEUE_MS / 60_000} min" +
                            (if (queued > 0) " · $queued waiting" else "")
                        sent > 0 -> "Active · last sent ${ago(now - sent)}"
                        else -> "Active"
                    },
                )
            }
            Switch(
                checked = enabled, onCheckedChange = { NotificationHub.setMirrorEnabled(it) },
                colors = SwitchDefaults.colors(checkedTrackColor = Green, checkedThumbColor = Color.White, checkedBorderColor = Green),
            )
        }
        TextButton(onClick = chooseApps, modifier = Modifier.fillMaxWidth()) {
            Text(if (rules.off.isEmpty() && rules.on.isEmpty()) "Choose apps" else "Choose apps · ${rules.off.size} off")
        }
    }
}

private fun ctxEverGranted(ctx: android.content.Context) =
    ctx.getSharedPreferences("notifications", android.content.Context.MODE_PRIVATE).getBoolean("everGranted", false)

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "just now"
    ms < 3_600_000 -> "${ms / 60_000} min ago"
    else -> "${ms / 3_600_000} h ago"
}

@Composable
private fun Badge(color: Color, glyph: String) = androidx.compose.foundation.layout.Box(
    Modifier.size(44.dp).clip(RoundedCornerShape(11.dp)).background(color), contentAlignment = Alignment.Center,
) { Text(glyph, fontSize = 20.sp, fontWeight = FontWeight.SemiBold, color = Color.White) }

/** One switch per app (006). Silent and ongoing notifications are skipped whatever is chosen here. */
@Composable
internal fun AppsScreen(back: () -> Unit) {
    var apps by remember { mutableStateOf<List<NotificationApp>?>(null) }
    var query by remember { mutableStateOf("") }
    val rules by NotificationHub.rules.collectAsState()
    val enabled by NotificationHub.mirrorEnabled.collectAsState()
    LaunchedEffect(rules) { apps = withContext(Dispatchers.IO) { NotificationHub.apps().apps } }

    Row(verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = back) { Text("‹ Back") }
        Text("Apps to mirror", Modifier.weight(1f), fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onBackground)
    }
    val list = apps
    if (list == null) { Note("Loading apps…"); return }
    Note("${list.count { it.enabled }} of ${list.size} apps" + if (!enabled) " · mirroring is off" else "")
    OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), singleLine = true, placeholder = { Text("Search apps") })
    Card {
        val shown = list.filter { query.isBlank() || it.name.contains(query, ignoreCase = true) }
        shown.forEachIndexed { i, a ->
            if (i > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(a.name, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface, fontSize = 14.5.sp)
                Switch(
                    checked = a.enabled, onCheckedChange = { NotificationHub.setRule(a.package_name, it) },
                    colors = SwitchDefaults.colors(checkedTrackColor = Green, checkedThumbColor = Color.White, checkedBorderColor = Green),
                )
            }
        }
        if (shown.isEmpty()) Note("No app matches.")
    }
}
