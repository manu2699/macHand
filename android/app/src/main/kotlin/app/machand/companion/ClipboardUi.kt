package app.machand.companion

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.andmac.proto.ClipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.FeatureTile
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Icons
import app.machand.companion.ui.SecondaryButton
import app.machand.companion.ui.StepBadge
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay

/** Home tile: Mac-to-phone on or off, and the last thing that moved. Opens the Clipboard tab. */
@Composable
internal fun ClipboardTile(preview: String? = null, modifier: Modifier = Modifier, open: () -> Unit) {
    val apply by ClipboardHub.applyFromMac.collectAsState()
    val recent by ClipboardHub.recent.collectAsState()
    val last = if (preview == "home-connected") ClipboardHub.Recent(true, ClipKind.CLIP_KIND_TEXT, System.currentTimeMillis() - 60_000, false) else recent.firstOrNull()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(30_000) } }
    FeatureTile(
        Icons.Clipboard, Design.Mint, "Clipboard",
        last?.let { "${if (it.fromMac) "From Mac" else "To Mac"} ${ago(now - it.atMs)}" } ?: if (apply) "Copy on Mac, paste here" else "Off",
        modifier, onClick = open,
    ) { Switch(apply, { ClipboardHub.setApplyFromMac(it) }, compact = true) }
}

/**
 * "Send phone copies automatically" (007, experimental). Off by default. It needs two things only the owner can give:
 * `READ_LOGS` over adb (the app reads the system's "clipboard access denied" line to learn that something was copied)
 * and "Display over other apps" (to take focus for a moment, the only time Android lets an app read the clipboard).
 */
@Composable
internal fun AutoSendSection() {
    val ctx = LocalContext.current
    val t = Design.t
    val on by ClipboardHub.autoSend.collectAsState()
    var ready by remember { mutableStateOf(ClipWatcher.ready(ctx)) }
    LaunchedEffect(on) {
        while (true) {
            ready = ClipWatcher.ready(ctx)
            if (on && ready && !ClipWatcher.isRunning) ClipWatcher.start(ctx)
            delay(2_000)
        }
    }
    Glass {
        TileRow(
            Icons.ArrowUp, "Phone to Mac, automatically",
            if (!on) "Advanced · needs a one-time setup" else if (ready) "Every copy goes to your Mac" else "Finish setup below",
            tileColor = Design.SoftMint,
        ) { Switch(on, { ClipboardHub.setAutoSend(it) }) }
        if (on && !ready) {
            Column(Modifier.padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!ClipWatcher.hasLogAccess(ctx)) {
                    Text("1. Plug this phone into your Mac and run:", style = Type.Note, color = t.secondary)
                    Text(
                        "adb shell pm grant app.machand.companion android.permission.READ_LOGS",
                        style = Type.Note.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace), color = t.text,
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(t.chip).padding(10.dp),
                    )
                    Text("When Android asks about device logs, choose Allow one-time access.", style = Type.Note, color = t.secondary)
                }
                if (!android.provider.Settings.canDrawOverlays(ctx)) {
                    Text("2. Let MacHands appear over other apps, so it can catch each copy.", style = Type.Note, color = t.secondary)
                    SecondaryButton("Open the setting", Modifier, Icons.Send) {
                        ctx.startActivity(
                            android.content.Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION, android.net.Uri.parse("package:${ctx.packageName}"))
                                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    }
                }
            }
        } else if (on) {
            Text(
                "Android shows “MacHands pasted from your clipboard” each time. After a phone restart, run the command again.",
                style = Type.Note, color = t.secondary, modifier = Modifier.padding(top = 12.dp),
            )
        }
    }
}

/** A numbered guide card: step badge, title, text, and anything below it. */
@Composable
internal fun Step(n: Int, title: String, text: String, extra: @Composable () -> Unit = {}) = Glass(padding = 14.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        StepBadge(n)
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.CardTitle, color = Design.t.text)
            Text(text, style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp))
            extra()
        }
    }
}

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "just now"
    ms < 3_600_000 -> "${ms / 60_000}m ago"
    else -> "${ms / 3_600_000}h ago"
}
