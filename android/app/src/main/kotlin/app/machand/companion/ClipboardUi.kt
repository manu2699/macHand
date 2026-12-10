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
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.Icons
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.StatusBanner
import app.machand.companion.ui.StepBadge
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.TonalButton
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay

/**
 * The Clipboard tab (007): the one setting (Mac to phone), the three ways to send from the phone, and what moved
 * recently. Recent says that something moved, never what it said.
 */
@Composable
internal fun ClipboardTab(preview: String? = null) {
    val ctx = LocalContext.current
    val apply by ClipboardHub.applyFromMac.collectAsState()
    val recent by ClipboardHub.recent.collectAsState()
    var result by remember { mutableStateOf<String?>(null) }
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { now = System.currentTimeMillis(); delay(15_000) } }
    val demo = preview == "clipboard"
    val shown = if (demo) listOf(
        ClipboardHub.Recent(true, ClipKind.CLIP_KIND_TEXT, now - 60_000, false),
        ClipboardHub.Recent(false, ClipKind.CLIP_KIND_TEXT, now - 240_000, true),
    ) else recent

    Text("Clipboard", Modifier.padding(start = 4.dp, end = 4.dp, top = 12.dp), style = Type.ScreenTitle, color = Design.t.text)
    Glass {
        TileRow(Icons.Clipboard, "Mac to phone", "Apply the Mac clipboard automatically") {
            Switch(apply, { ClipboardHub.setApplyFromMac(it) })
        }
    }
    Text(
        "Android 10+ stops apps reading the clipboard in the background, so sending from the phone needs one tap.",
        style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(horizontal = 6.dp),
    )
    SectionLabel("Phone to Mac")
    Step(1, "Share, then Send to Mac", "Select text or an image in any app and share it.")
    Step(2, "Quick Settings tile", "Pull down the shade and tap Send clipboard.")
    Step(3, "This screen", "Copy anything, then tap the button.") {
        Column(Modifier.padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            TonalButton("Send clipboard now", Modifier, Icons.Send) { result = ClipboardReader.sendCurrent(ctx, "app") }
            result?.let { StatusBanner(it, ok = it.startsWith("Sent")) }
        }
    }
    SectionLabel("Recent")
    Glass(padding = 4.dp) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            if (shown.isEmpty()) {
                Text("Nothing yet.", Modifier.height(44.dp).padding(top = 12.dp), style = Type.Body, color = Design.t.secondary)
            }
            shown.forEach { r ->
                Row(Modifier.fillMaxWidth().height(44.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Glyph(if (r.fromMac) Icons.ArrowDown else Icons.ArrowUp, Design.t.primary, 18.dp)
                    val what = when { r.kind == ClipKind.CLIP_KIND_IMAGE -> "image"; r.link -> "link"; else -> "text" }
                    Text("${if (r.fromMac) "From Mac" else "To Mac"} · $what", Modifier.weight(1f), style = Type.Body, color = Design.t.text)
                    Text(ago(now - r.atMs), style = Type.Note, color = Design.t.secondary)
                }
            }
        }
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
