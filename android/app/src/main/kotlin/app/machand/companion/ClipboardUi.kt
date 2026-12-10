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
 * The Clipboard feature screen (007): direction, the one setting (Mac to phone), the last item, the three ways to
 * send from the phone and why they need a tap, and what moved recently. Recent says that something moved, never
 * what it said.
 */
@Composable
internal fun ClipboardPage(preview: String? = null, back: () -> Unit) {
    val ctx = LocalContext.current
    val apply by ClipboardHub.applyFromMac.collectAsState()
    val recent by ClipboardHub.recent.collectAsState()
    val macs by ClipboardHub.macs.collectAsState()
    var result by remember { mutableStateOf<String?>(null) }
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { now = System.currentTimeMillis(); delay(15_000) } }
    val demo = preview == "clipboard"
    val shown = if (demo) listOf(
        ClipboardHub.Recent(true, ClipKind.CLIP_KIND_TEXT, now - 60_000, false),
        ClipboardHub.Recent(false, ClipKind.CLIP_KIND_TEXT, now - 240_000, true),
    ) else recent
    val last = shown.firstOrNull()

    PageHeader("Clipboard sharing", back)
    StatusBanner(if (macs > 0 || demo) "Connected · clipboard sharing is available" else "Your Mac is not connected right now", ok = macs > 0 || demo)

    SectionLabel("Mac to phone")
    Glass {
        TileRow(Icons.ArrowDown, "Apply the Mac clipboard", if (apply) "Copy on your Mac, paste on this phone" else "Off · the Mac clipboard stays on the Mac") {
            Switch(apply, { ClipboardHub.setApplyFromMac(it) })
        }
    }

    SectionLabel("Phone to Mac")
    Glass {
        TileRow(Icons.ArrowUp, "One tap, every time", "Android only lets an app read the clipboard while it is open")
        Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            TonalButton("Send clipboard now", Modifier, Icons.Send) { result = ClipboardReader.sendCurrent(ctx, "app") }
            result?.let { StatusBanner(it, ok = it.startsWith("Sent")) }
        }
    }
    Step(1, "Share, then Send to Mac", "Select text or an image in any app and share it.")
    Step(2, "Quick Settings tile", "Pull down the shade and tap Send clipboard.")
    InfoBanner("Why not automatic? Since Android 10 apps cannot read the clipboard in the background. Sending from the phone is always your choice; passwords and other secrets are never sent.", Icons.Info)

    SectionLabel("Last item")
    Glass {
        if (last == null) {
            Text("Nothing has moved yet.", style = Type.Body, color = Design.t.secondary)
        } else {
            ClipRow(last, now)
        }
    }
    if (shown.size > 1) {
        SectionLabel("Recent")
        Glass(padding = 4.dp) {
            Column(Modifier.padding(horizontal = 16.dp)) {
                shown.drop(1).forEach { ClipRow(it, now, Modifier.height(44.dp)) }
            }
        }
    }
}

@Composable
private fun ClipRow(r: ClipboardHub.Recent, now: Long, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Glyph(if (r.fromMac) Icons.ArrowDown else Icons.ArrowUp, Design.t.primary, 18.dp)
        val what = when { r.kind == ClipKind.CLIP_KIND_IMAGE -> "image"; r.link -> "link"; else -> "text" }
        Text("${if (r.fromMac) "From Mac" else "To Mac"} · $what", Modifier.weight(1f), style = Type.Body, color = Design.t.text)
        Text(ago(now - r.atMs), style = Type.Note, color = Design.t.secondary)
    }
}

@Composable
private fun Step(n: Int, title: String, text: String, extra: @Composable () -> Unit = {}) = Glass(padding = 14.dp) {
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
