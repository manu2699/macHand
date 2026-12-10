package app.machand.companion

import android.content.ClipData
import android.content.ClipboardManager
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.andmac.proto.ClipItem
import app.andmac.proto.ClipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.InfoBanner
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Icons
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.StatusBanner
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.TonalButton
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay
import java.util.UUID

/**
 * The Clipboard tab: for phones where automatic sending is not available (or not wanted), every clip is one tap away.
 * Top: what is on the phone's clipboard right now, read when the tab opens or on Refresh (Android only allows that
 * while the app has focus, and shows its own "pasted from your clipboard" notice). Below: what macHand moved
 * recently, in memory only, each with Send to Mac; items from the Mac also have Copy.
 */
@Composable
internal fun ClipboardTab() {
    val ctx = LocalContext.current
    val history by ClipboardHub.history.collectAsState()
    val macs by ClipboardHub.macs.collectAsState()
    val apply by ClipboardHub.applyFromMac.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    var live by remember { mutableStateOf<ClipboardReader.Read?>(null) }
    var tick by remember { mutableStateOf(0) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(15_000) } }
    // The window needs focus before Android answers; give it a moment after the tab or the app comes up.
    LaunchedEffect(tick) { delay(400); live = ClipboardReader.current(ctx, "tab") }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { tick++ }

    fun send(item: ClipItem) {
        val r = ClipboardHub.sendToMac(item.copy(id = UUID.randomUUID().toString(), created_ms = System.currentTimeMillis(), source = "tab"))
        Toast.makeText(ctx, if (r is ClipboardHub.Sent.Failed) r.why else "Sent to your Mac.", Toast.LENGTH_SHORT).show()
    }

    PageHeader("Clipboard")
    StatusBanner(if (macs > 0) "Connected · send any item to your Mac" else "Your Mac is not connected right now", ok = macs > 0)

    SectionLabel("On this phone now")
    Glass {
        val r = live
        val fromMacNow = history.firstOrNull()?.takeIf { it.fromMac }?.item?.let { it.text.isNotEmpty() && (r as? ClipboardReader.Read.Got)?.item?.text == it.text } == true
        when {
            r is ClipboardReader.Read.Got && !fromMacNow -> ItemBody(r.item, now, null) {
                TonalButton("Send to Mac", Modifier, Icons.Send) { send(r.item) }
            }
            r == ClipboardReader.Read.Sensitive -> Text("Looks like a password or secret, so it is not shown or sent.", style = Type.Body, color = Design.t.secondary)
            r is ClipboardReader.Read.Failed -> Text(r.why, style = Type.Body, color = Design.t.secondary)
            else -> Text(if (fromMacNow) "That is the item your Mac just sent." else "The clipboard is empty.", style = Type.Body, color = Design.t.secondary)
        }
        TextAction("Refresh") { tick++ }
    }

    SectionLabel("Settings")
    Glass {
        TileRow(Icons.ArrowDown, "Mac to phone", if (apply) "Copy on your Mac, paste on this phone" else "Off · the Mac clipboard stays on the Mac") {
            Switch(apply, { ClipboardHub.setApplyFromMac(it) })
        }
    }
    AutoSendSection()
    InfoBanner(
        "Android only lets an app read the clipboard while it is open, so phone to Mac is a tap: Send to Mac here, Share then Copy to Mac in any app, or the Send clipboard tile in Quick Settings. Passwords and other secrets are never sent.",
        Icons.Info,
    )

    SectionLabel("Recent")
    if (history.isEmpty()) {
        Glass { Text("Nothing has moved yet. Items you send to or receive from your Mac show up here.", style = Type.Body, color = Design.t.secondary) }
    } else {
        history.forEach { e ->
            Glass {
                ItemBody(e.item, now, e.fromMac) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (e.item.kind == ClipKind.CLIP_KIND_TEXT || e.imageKept) TonalButton("Send to Mac", Modifier, Icons.Send) { send(e.item) }
                        if (e.fromMac && e.item.kind == ClipKind.CLIP_KIND_TEXT) TextAction("Copy") {
                            ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("macHand", e.item.text))
                            Toast.makeText(ctx, "Copied.", Toast.LENGTH_SHORT).show()
                        }
                    }
                }
            }
        }
        TextAction("Clear list", Modifier.padding(top = 4.dp)) { ClipboardHub.clearHistory() }
    }
}

@Composable
private fun ItemBody(item: ClipItem, now: Long, fromMac: Boolean?, actions: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (fromMac != null) Glyph(if (fromMac) Icons.ArrowDown else Icons.ArrowUp, Design.t.primary, 16.dp)
            val what = when (item.kind) { ClipKind.CLIP_KIND_IMAGE -> "Image"; else -> if (isLink(item.text)) "Link" else "Text" }
            Text(
                listOfNotNull(fromMac?.let { if (it) "From Mac" else "To Mac" }, what, fromMac?.let { tabAgo(now - item.created_ms) }).joinToString(" · "),
                style = Type.Note, color = Design.t.secondary,
            )
        }
        Text(
            if (item.kind == ClipKind.CLIP_KIND_IMAGE) "${item.width} × ${item.height} image" + if (item.image.size == 0) " (no longer kept)" else "" else item.text,
            style = Type.Body, color = Design.t.text, maxLines = 3, overflow = TextOverflow.Ellipsis,
        )
        actions()
    }
}

private fun isLink(t: String) = t.trim().let { (it.startsWith("http://") || it.startsWith("https://")) && !it.contains(' ') && !it.contains('\n') }


private fun tabAgo(ms: Long): String = when {
    ms < 60_000 -> "now"
    ms < 3_600_000 -> "${ms / 60_000}m"
    else -> "${ms / 3_600_000}h"
}
