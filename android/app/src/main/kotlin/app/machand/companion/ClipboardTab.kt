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
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.andmac.proto.ClipItem
import app.andmac.proto.ClipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import app.machand.companion.ui.HeroButton
import app.machand.companion.ui.HeroCard
import app.machand.companion.ui.Icons
import app.machand.companion.ui.InfoBanner
import app.machand.companion.ui.ListDivider
import app.machand.companion.ui.ListRow
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.SettingsGear
import app.machand.companion.ui.SquareIconButton
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Tone
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay
import java.util.UUID

/**
 * The Clipboard tab: for phones where automatic sending is not available (or not wanted), every clip is one tap away.
 * Top: Mac to phone on or off. Then the send card with what is on the phone's clipboard right now, read when the tab
 * opens or on Refresh (Android only allows that while the app has focus, and shows its own "pasted from your
 * clipboard" notice). Below: what macHand moved recently, in memory only, each with Send to Mac; items from the Mac
 * also have Copy.
 */
@Composable
internal fun ClipboardTab(openSettings: () -> Unit) {
    val ctx = LocalContext.current
    val t = Design.t
    val history by ClipboardHub.history.collectAsState()
    val macs by ClipboardHub.macs.collectAsState()
    val apply by ClipboardHub.applyFromMac.collectAsState()
    val auto by ClipboardHub.autoSend.collectAsState()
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

    PageHeader(
        "Clipboard", subtitle = if (macs > 0) "Connected to your Mac" else "Your Mac isn’t connected",
        trailing = { SettingsGear(openSettings) },
    )

    Glass {
        TileRow(Icons.Clipboard, "Mac to phone", if (apply) "Copy on your Mac, paste here" else "Off", tileColor = Design.Mint) {
            Switch(apply, { ClipboardHub.setApplyFromMac(it) })
        }
    }

    // The send card: what is on this phone's clipboard now, and the one tap that sends it.
    HeroCard(radius = 26.dp, padding = 18.dp) {
        val r = live
        val fromMacNow = history.firstOrNull()?.takeIf { it.fromMac }?.item?.let { it.text.isNotEmpty() && (r as? ClipboardReader.Read.Got)?.item?.text == it.text } == true
        val got = (r as? ClipboardReader.Read.Got)?.item?.takeIf { !fromMacNow }
        Text("PHONE TO MAC", style = Type.Section, color = t.heroSub)
        Text(
            when {
                got != null -> describe(got)
                r == ClipboardReader.Read.Sensitive -> "Looks like a password."
                fromMacNow -> "This came from your Mac."
                else -> "Copy something, then tap once."
            },
            style = Type.CardTitle.copy(fontSize = 19.sp, lineHeight = 25.sp), color = t.heroText, maxLines = 3, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 8.dp),
        )
        Text(
            when {
                r == ClipboardReader.Read.Sensitive -> "It’s hidden and won’t be sent."
                r is ClipboardReader.Read.Failed -> r.why
                else -> "Android blocks background clipboard reads, so this needs a tap."
            },
            style = Type.Note, color = t.heroSub, modifier = Modifier.padding(top = 6.dp),
        )
        Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (got != null) {
                HeroButton("Send to Mac", Modifier.weight(1f), Icons.Send) { send(got) }
                TextAction("Refresh", color = t.heroText) { tick++ }
            } else HeroButton("Check again", Modifier.weight(1f)) { tick++ }
        }
    }

    if (!auto) InfoBanner(
        "From other apps, use Share › Copy to Mac or the Send clipboard tile in Quick Settings.",
        Icons.Info,
    )

    SectionLabel("History") { if (history.isNotEmpty()) TextAction("Clear list") { ClipboardHub.clearHistory() } }
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
            if (history.isEmpty()) Text(
                "Nothing yet. What you send or receive shows up here.", style = Type.Body, color = t.secondary,
                modifier = Modifier.padding(vertical = 16.dp),
            )
            history.forEachIndexed { i, e ->
                if (i > 0) ListDivider()
                val item = e.item
                val what = when (item.kind) { ClipKind.CLIP_KIND_IMAGE -> "Image"; else -> if (isLink(item.text)) "Link" else "Text" }
                ListRow(
                    if (e.fromMac) Icons.ArrowDown else Icons.ArrowUp, describe(item),
                    listOf(if (e.fromMac) "From Mac" else "To Mac", what, tabAgo(now - item.created_ms)).joinToString(" · "),
                    tileColor = if (e.fromMac) Design.Mint else Design.SoftMint,
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (e.fromMac && item.kind == ClipKind.CLIP_KIND_TEXT) SquareIconButton(Icons.Copy, "Copy") {
                            ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("macHand", item.text))
                            Toast.makeText(ctx, "Copied.", Toast.LENGTH_SHORT).show()
                        }
                        if (item.kind == ClipKind.CLIP_KIND_TEXT || e.imageKept) SquareIconButton(Icons.Send, "Send to Mac") { send(item) }
                    }
                }
            }
        }
    }
    InfoBanner("Passwords are never sent. History stays in this phone’s memory only.", Icons.Lock, tone = Tone.Ok)

    SectionLabel("Advanced")
    AutoSendSection()
}

/** One line for a clip: its text, or an image's size. */
private fun describe(item: ClipItem): String =
    if (item.kind == ClipKind.CLIP_KIND_IMAGE) "${item.width} × ${item.height} image" + if (item.image.size == 0) " (no longer kept)" else ""
    else item.text.trim().replace('\n', ' ')

private fun isLink(t: String) = t.trim().let { (it.startsWith("http://") || it.startsWith("https://")) && !it.contains(' ') && !it.contains('\n') }

private fun tabAgo(ms: Long): String = when {
    ms < 60_000 -> "now"
    ms < 3_600_000 -> "${ms / 60_000}m"
    else -> "${ms / 3_600_000}h"
}
