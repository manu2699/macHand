package app.machand.companion

import android.content.ClipData
import android.content.ClipboardManager
import android.widget.Toast
import androidx.compose.animation.core.animateFloatAsState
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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.andmac.proto.ClipItem
import app.andmac.proto.ClipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.FilterChip
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.HeroButton
import app.machand.companion.ui.HeroCard
import app.machand.companion.ui.Icons
import app.machand.companion.ui.ListDivider
import app.machand.companion.ui.ListRow
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.SettingsGear
import app.machand.companion.ui.SquareIconButton
import app.machand.companion.ui.Switch
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay
import java.util.UUID

/**
 * The Clipboard tab: for phones where automatic sending is not available (or not wanted), every clip is one tap away.
 * Top: what is on the phone's clipboard right now with Send to Mac, read when the tab opens or on Refresh (Android
 * only allows that while the app has focus, and shows its own "pasted from your clipboard" notice). Then what happens
 * without a tap, one switch per direction. Below: what MacHands moved recently, in memory only, a tab per direction;
 * phone items have Send to Mac, Mac items have Copy.
 */
@Composable
internal fun ClipboardTab(openSettings: () -> Unit) {
    val ctx = LocalContext.current
    val history by ClipboardHub.history.collectAsState()
    val macs by ClipboardHub.macs.collectAsState()
    val apply by ClipboardHub.applyFromMac.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    var live by remember { mutableStateOf<ClipboardReader.Read?>(null) }
    var tick by remember { mutableStateOf(0) }
    var from by rememberSaveable { mutableStateOf(From.Phone) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(15_000) } }
    // The window needs focus before Android answers; give it a moment after the tab or the app comes up.
    // Read again when a clip moves: what the Mac just sent is now on this clipboard.
    LaunchedEffect(tick, history.firstOrNull()?.item?.id) { delay(400); live = ClipboardReader.current(ctx, "tab") }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { tick++ }

    fun send(item: ClipItem) {
        val r = ClipboardHub.sendToMac(item.copy(id = UUID.randomUUID().toString(), created_ms = System.currentTimeMillis(), source = "tab"))
        Toast.makeText(ctx, if (r is ClipboardHub.Sent.Failed) r.why else "Sent to your Mac.", Toast.LENGTH_SHORT).show()
    }

    PageHeader(
        "Clipboard", subtitle = if (macs > 0) "Connected to your Mac" else "Your Mac isn’t connected",
        trailing = { SettingsGear(openSettings) },
    )

    CurrentCard(history, live, ::send) { tick++ }

    SectionLabel("Automatic")
    Glass {
        TileRow(Icons.Clipboard, "Mac to phone", if (apply) "Copy on your Mac, paste here" else "Off", tileColor = Design.Mint) {
            Switch(apply, { ClipboardHub.setApplyFromMac(it) })
        }
    }
    AutoSendSection()

    SectionLabel("Recent")
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        From.entries.forEach { f -> FilterChip(f.label, from == f) { from = f } }
    }
    HistoryList(history.filter { it.fromMac == (from == From.Mac) }, now, from.empty, ::send)
    HowItWorks(
        listOf(
            "What you copy on your Mac lands on this phone’s clipboard, ready to paste. Nothing to tap.",
            "Android blocks background clipboard reads, so sending from this phone needs a tap.",
            "From other apps, use Share › Copy to Mac, or the Send clipboard tile in Quick Settings.",
            "Passwords are never sent. History stays in this phone’s memory only.",
        ),
    )
}

/** The history tabs, by where a clip came from. */
private enum class From(val label: String, val empty: String) {
    Phone("From phone", "Nothing yet. What you send from this phone shows up here."),
    Mac("From Mac", "Nothing yet. What you copy on your Mac shows up here."),
}

/** What is on this phone's clipboard and not on the Mac, with the one tap that sends it; nothing when the Mac has it. */
@Composable
private fun CurrentCard(history: List<ClipboardHub.Entry>, r: ClipboardReader.Read?, send: (ClipItem) -> Unit, refresh: () -> Unit) {
    val t = Design.t
    val got = (r as? ClipboardReader.Read.Got)?.item
    // The newest clip that moved, either way, is what both sides hold.
    val shared = got != null && history.firstOrNull()?.item?.let { it.kind == got.kind && it.text == got.text && it.image == got.image } == true
    if (shared) return
    HeroCard(radius = 26.dp, padding = 18.dp) {
        Text(if (got != null) "NOT ON YOUR MAC YET" else "ON THIS PHONE’S CLIPBOARD", style = Type.Section, color = t.heroSub)
        // What is on the clipboard is content, not a headline: a quiet quote box of body text, two lines at most.
        // A status line ("Copy something…") is guidance and keeps the card-title voice.
        if (got != null) {
            Text(
                describe(got), style = Type.Body, color = t.heroText, maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(t.heroChip)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            )
        } else Text(
            when {
                r == ClipboardReader.Read.Sensitive -> "Looks like a password."
                else -> "Copy something, then tap once."
            },
            style = Type.CardTitle, color = t.heroText, maxLines = 2, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 8.dp),
        )
        // Only a reason when something is wrong; why a tap is needed at all is in "How it works" below.
        val problem = when {
            r == ClipboardReader.Read.Sensitive -> "It’s hidden and won’t be sent."
            r is ClipboardReader.Read.Failed -> r.why
            else -> null
        }
        if (problem != null) Text(problem, style = Type.Note, color = t.heroSub, modifier = Modifier.padding(top = 6.dp))
        Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (got != null) {
                HeroButton("Send to Mac", Modifier.weight(1f), Icons.Send) { send(got) }
                TextAction("Refresh", color = t.heroText) { refresh() }
            } else HeroButton("Check again", Modifier.weight(1f)) { refresh() }
        }
    }
}

/** The explanations, said once and collapsed until asked for. */
@Composable
private fun HowItWorks(lines: List<String>) {
    val t = Design.t
    var open by rememberSaveable { mutableStateOf(false) }
    Glass(onClick = { open = !open }, padding = 14.dp) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Glyph(Icons.Info, t.muted, 18.dp)
            Text("How it works", Modifier.weight(1f).padding(start = 10.dp), style = Type.Subtitle, color = t.secondary)
            val turn by animateFloatAsState(if (open) 90f else 0f, label = "how-chevron")
            Glyph(Icons.ChevronRight, t.muted, 18.dp, Modifier.graphicsLayer { rotationZ = turn })
        }
        if (open) Column(Modifier.padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            lines.forEach { Text(it, style = Type.Note, color = t.secondary) }
        }
    }
}

/** The clips, newest first. Items from the Mac have Copy; items from this phone have Send to Mac. */
@Composable
private fun HistoryList(entries: List<ClipboardHub.Entry>, now: Long, empty: String, send: (ClipItem) -> Unit) {
    val ctx = LocalContext.current
    val t = Design.t
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
            if (entries.isEmpty()) Text(empty, style = Type.Body, color = t.secondary, modifier = Modifier.padding(vertical = 16.dp))
            entries.forEachIndexed { i, e ->
                if (i > 0) ListDivider()
                val item = e.item
                val what = when (item.kind) { ClipKind.CLIP_KIND_IMAGE -> "Image"; else -> if (isLink(item.text)) "Link" else "Text" }
                ListRow(
                    if (e.fromMac) Icons.ArrowDown else Icons.ArrowUp, describe(item),
                    listOf(what, tabAgo(now - item.created_ms)).joinToString(" · "),
                    tileColor = if (e.fromMac) Design.Mint else Design.SoftMint,
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (e.fromMac && item.kind == ClipKind.CLIP_KIND_TEXT) SquareIconButton(Icons.Copy, "Copy") {
                            ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("MacHands", item.text))
                            Toast.makeText(ctx, "Copied.", Toast.LENGTH_SHORT).show()
                        }
                        if (!e.fromMac && (item.kind == ClipKind.CLIP_KIND_TEXT || e.imageKept)) SquareIconButton(Icons.Send, "Send to Mac") { send(item) }
                    }
                }
            }
        }
    }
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
