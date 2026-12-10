package app.machand.companion

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.andmac.proto.ClipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import androidx.compose.ui.graphics.Color
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.InfoBanner
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.Icons
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.StatusBanner
import app.machand.companion.ui.StepBadge
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.TonalButton
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay

/** Home row: direction and the last thing that moved. Opens [ClipboardPage]. */
@Composable
internal fun ClipboardCard(preview: String? = null, open: () -> Unit) {
    val apply by ClipboardHub.applyFromMac.collectAsState()
    val recent by ClipboardHub.recent.collectAsState()
    val last = if (preview == "home-connected") ClipboardHub.Recent(true, ClipKind.CLIP_KIND_TEXT, System.currentTimeMillis() - 60_000, false) else recent.firstOrNull()
    val now = System.currentTimeMillis()
    Glass(onClick = open) {
        TileRow(
            Icons.Clipboard, "Clipboard sharing",
            listOfNotNull(
                if (apply) "Mac to phone: auto" else "Mac to phone: off",
                last?.let { "last ${if (it.fromMac) "from Mac" else "to Mac"} ${ago(now - it.atMs)}" },
            ).joinToString(" · "),
        ) { Glyph(Icons.ChevronRight, Color(0xFF79767D), 20.dp) }
    }
}

/**
 * "Send phone copies automatically" (007, experimental). Off by default. It needs two things only the owner can give:
 * `READ_LOGS` over adb (the app reads the system's "clipboard access denied" line to learn that something was copied)
 * and "Display over other apps" (to take focus for a moment, the only time Android lets an app read the clipboard).
 */
@Composable
internal fun AutoSendSection() {
    val ctx = LocalContext.current
    val on by ClipboardHub.autoSend.collectAsState()
    var ready by remember { mutableStateOf(ClipWatcher.ready(ctx)) }
    LaunchedEffect(on) {
        while (true) {
            ready = ClipWatcher.ready(ctx)
            if (on && ready && !ClipWatcher.isRunning) ClipWatcher.start(ctx)
            delay(2_000)
        }
    }
    SectionLabel("Automatic (advanced)")
    Glass {
        TileRow(
            Icons.ArrowUp, "Send phone copies automatically",
            if (!on) "Off · every copy on this phone goes to your Mac" else if (ready) "On · copies go to your Mac as you make them" else "On · finish the steps below",
        ) { Switch(on, { ClipboardHub.setAutoSend(it) }) }
        if (on && !ready) {
            Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!ClipWatcher.hasLogAccess(ctx)) {
                    Text("1. On your Mac, with this phone plugged in, run:", style = Type.Note, color = Design.t.secondary)
                    Text(
                        "adb shell pm grant app.machand.companion android.permission.READ_LOGS",
                        style = Type.Note.copy(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace), color = Design.t.text,
                    )
                    Text("Android then asks once to let macHand read device logs; choose Allow one-time access.", style = Type.Note, color = Design.t.secondary)
                }
                if (!android.provider.Settings.canDrawOverlays(ctx)) {
                    Text("2. Let macHand display over other apps, so it can read a copy the moment it happens.", style = Type.Note, color = Design.t.secondary)
                    TonalButton("Open the setting", Modifier, Icons.Send) {
                        ctx.startActivity(
                            android.content.Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION, android.net.Uri.parse("package:${ctx.packageName}"))
                                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                    }
                }
            }
        } else if (on) {
            Text(
                "Android shows “macHand pasted from your clipboard” each time. Passwords and other secrets are never sent. If macHand stops asking for log access after a restart of the phone, run the command again.",
                style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 10.dp),
            )
        }
    }
}

@Composable
internal fun Step(n: Int, title: String, text: String, extra: @Composable () -> Unit = {}) = Glass(padding = 14.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        StepBadge(n)
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.Title, color = Design.t.text)
            Text(text, style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp))
            extra()
        }
    }
}

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "now"
    ms < 3_600_000 -> "${ms / 60_000}m"
    else -> "${ms / 3_600_000}h"
}
