package app.machand.companion

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.DocumentsContract
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import app.machand.companion.ui.Chip
import app.machand.companion.ui.ChipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.DialogSheet
import app.machand.companion.ui.FeatureTile
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.Icons
import app.machand.companion.ui.ListDivider
import app.machand.companion.ui.ListRow
import app.machand.companion.ui.LiveDot
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.PrimaryButton
import app.machand.companion.ui.SecondaryButton
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.SettingsGear
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.Tile
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Type
import app.machand.companion.ui.glass
import kotlinx.coroutines.delay
import java.io.File
import kotlin.concurrent.thread

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "now"
    ms < 3_600_000 -> "${ms / 60_000}m"
    ms < 86_400_000 -> "${ms / 3_600_000}h"
    else -> "${ms / 86_400_000}d"
}

/** One line for a macDrop entry: what happened to which file. Also used by Home's Recent list. */
internal fun describeDrop(e: MacDrop.Entry): String = when {
    e.fromMac -> "Received ${e.name}"
    e.state == MacDrop.State.Sent -> "Sent ${e.name}"
    e.state == MacDrop.State.Failed -> "Not sent: ${e.name}"
    else -> "Sending ${e.name}"
}

/** Home tile: the last thing that moved and whether anything waits for the Mac. Opens the Drop tab. */
@Composable
internal fun MacDropTile(modifier: Modifier = Modifier, open: () -> Unit) {
    val ctx = LocalContext.current
    remember { MacDrop.init(ctx) }
    val history by MacDrop.history.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(15_000) } }
    val last = history.firstOrNull()
    val waiting = history.count { it.state == MacDrop.State.Waiting }
    val line = when {
        waiting > 0 -> "$waiting waiting"
        last != null -> {
            val a = ago(now - last.atMs)
            "${if (last.fromMac) "Received" else "Sent"} ${if (a == "now") "just now" else "$a ago"}"
        }
        else -> "Share to your Mac"
    }
    FeatureTile(Icons.Send, Design.Coral, "macDrop", line, modifier, onClick = open)
}

/**
 * The Drop tab (009): is the Mac there, pickers to send from inside the app, how macDrop shows up in both share
 * menus, what moved lately, and where received files go. History keeps names and times, never contents.
 */
@Composable
internal fun MacDropPage(openSettings: () -> Unit) {
    val ctx = LocalContext.current
    val t = Design.t
    val hub = remember { MacDrop.hub(ctx) }
    val history by MacDrop.history.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    var listening by remember { mutableStateOf(hub.listening) }
    var pending by remember { mutableStateOf(hub.pending.size) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); listening = hub.listening; pending = hub.pending.size; delay(2_000) } }
    fun sendUris(uris: List<android.net.Uri>) {
        if (uris.isEmpty()) return
        if (Pairings.get(ctx).peers().isEmpty()) {
            Toast.makeText(ctx, "Pair your Mac in macHand first", Toast.LENGTH_LONG).show()
            return
        }
        ServerService.start(ctx)
        Toast.makeText(ctx, "Sending to ${MacDrop.macName(ctx)}…", Toast.LENGTH_SHORT).show()
        val app = ctx.applicationContext
        thread(name = "macdrop-pick") { MacDrop.send(app, uris.map { MacDrop.Item.Stream(it, null) }) }
    }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { sendUris(it) }
    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetMultipleContents()) { sendUris(it) }
    var typing by remember { mutableStateOf(false) }
    var guideOpen by remember { mutableStateOf(false) }
    val mac = MacDrop.macName(ctx)
    val items = "$pending item${if (pending == 1) "" else "s"}"

    PageHeader(
        "macDrop",
        subtitle = if (listening > 0) {
            if (pending > 0) "Sending $items to $mac" else "Connected to $mac"
        } else {
            if (pending > 0) "$items waiting for $mac · up to 15 min" else "$mac isn’t connected · items wait up to 15 min"
        },
        trailing = { SettingsGear(openSettings) },
    )

    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { DropArt(mac, listening > 0) }
    Text("Send to your Mac", Modifier.fillMaxWidth(), style = Type.Header.copy(fontSize = 22.sp), color = t.text, textAlign = TextAlign.Center)
    Text(
        "Files land in Downloads on $mac. Text goes to its clipboard.", Modifier.fillMaxWidth().padding(horizontal = 12.dp),
        style = Type.Body, color = t.secondary, textAlign = TextAlign.Center,
    )
    Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        PrimaryButton("Choose files", Modifier.weight(1f), Icons.Plus) { filePicker.launch("*/*") }
        SecondaryButton("Photos", Modifier.weight(1f).padding(end = 3.dp, bottom = 3.dp), Icons.Image) { photoPicker.launch("image/*") }
    }
    TextAction("Send text or a link", Modifier.fillMaxWidth().wrapContentWidth()) { typing = true }

    Glass(onClick = { guideOpen = !guideOpen }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("How to share from other apps", Modifier.weight(1f), style = Type.Title, color = t.text)
            val turn by androidx.compose.animation.core.animateFloatAsState(if (guideOpen) 90f else 0f, label = "guide-chevron")
            Glyph(Icons.ChevronRight, t.muted, 18.dp, Modifier.graphicsLayer { rotationZ = turn })
        }
    }
    androidx.compose.animation.AnimatedVisibility(
        guideOpen,
        enter = androidx.compose.animation.expandVertically() + androidx.compose.animation.fadeIn(),
        exit = androidx.compose.animation.shrinkVertically() + androidx.compose.animation.fadeOut(),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Step(1, "On this phone", "Tap Share, then $mac in the top row or macHand in the list.") {
                ShareMock(listOf(mac to true, "macHand" to true, "Nearby Share" to false, "Copy" to false), "Android share sheet")
            }
            Step(2, "On your Mac", "Choose Share › macHand in Finder or any app.") {
                ShareMock(listOf("macHand" to true, "AirDrop" to false, "Messages" to false), "Mac Share menu")
            }
            Step(3, "Where it lands", "On your Mac: files in Downloads, text on the clipboard, links as a banner.")
        }
    }
    if (typing) TextDropDialog(onDismiss = { typing = false }) { text ->
        typing = false
        ServerService.start(ctx)
        val app = ctx.applicationContext
        thread(name = "macdrop-text") { MacDrop.send(app, listOf(MacDrop.Item.Words(text))) }
    }

    SectionLabel("Recent") { if (history.isNotEmpty()) TextAction("Clear") { MacDrop.clearHistory() } }
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
            if (history.isEmpty()) {
                Text("Nothing yet.", style = Type.Body, color = t.secondary, modifier = Modifier.padding(vertical = 16.dp))
            } else history.take(15).forEachIndexed { i, e ->
                if (i > 0) ListDivider()
                ActivityRow(e, now)
            }
        }
    }
    Text("Only names and times are kept, never contents.", style = Type.Note, color = t.muted, modifier = Modifier.padding(horizontal = 6.dp))

    SectionLabel("On this phone")
    Glass(onClick = { openFolder(ctx) }) {
        TileRow(Icons.Folder, MacDrop.FOLDER, "Files from your Mac land here", tileColor = Design.SoftMint) {
            Glyph(Icons.ChevronRight, t.muted, 18.dp)
        }
    }
}

/** The Drop board's art: an amber glow, three ink rings, the Mac on an ink tile and its name on a glass pill. */
@Composable
private fun DropArt(mac: String, live: Boolean) {
    val t = Design.t
    val ink = t.text
    val glow = Design.Amber.copy(alpha = if (t.dark) .18f else .30f)
    Box(
        Modifier.size(250.dp).drawBehind {
            val c = Offset(size.width / 2, size.height / 2)
            drawCircle(Brush.radialGradient(listOf(glow, glow.copy(alpha = 0f)), c, size.minDimension / 2), size.minDimension / 2, c)
            val sw = 1.5.dp.toPx()
            listOf(240.dp to .10f, 176.dp to .16f, 112.dp to .26f).forEach { (d, a) ->
                drawCircle(ink.copy(alpha = a), d.toPx() / 2, c, style = Stroke(sw))
            }
        },
        contentAlignment = Alignment.Center,
    ) {
        Tile(Icons.Laptop, 76.dp, 24.dp, 36.dp)
        Row(
            Modifier.align(Alignment.BottomCenter).offset(y = (-6).dp).glass(t, CircleShape, 8.dp).padding(horizontal = 14.dp, vertical = 7.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            if (live) LiveDot(t.switchOn, 6.dp) else Box(Modifier.size(6.dp).clip(CircleShape).background(t.muted))
            Text(mac, style = Type.Chip, color = t.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun ShareMock(rows: List<Pair<String, Boolean>>, title: String) {
    val t = Design.t
    Column(
        Modifier.padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(t.chip)
            .padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Text(title, style = Type.Note, color = t.secondary)
        rows.forEach { (label, hit) ->
            Row(Modifier.fillMaxWidth().height(34.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(20.dp).clip(RoundedCornerShape(6.dp)).background(if (hit) t.inkTile else t.track))
                Text(label, Modifier.weight(1f), style = Type.Body, color = t.text)
                if (hit) Glyph(Icons.Check, t.okFg, 14.dp)
            }
        }
    }
}

@Composable
private fun ActivityRow(e: MacDrop.Entry, now: Long) {
    val ctx = LocalContext.current
    val openable = e.fromMac && e.path != null && File(e.path).isFile
    val icon = if (e.kind == "link") Icons.Link else if (e.fromMac) Icons.ArrowDown else Icons.ArrowUp
    val extra = when {
        e.state == MacDrop.State.Failed && e.detail.isNotEmpty() -> " · ${e.detail}"
        openable -> " · tap to open"
        else -> ""
    }
    ListRow(
        icon, e.name, "${if (e.fromMac) "From Mac" else "To Mac"} · ${ago(now - e.atMs)}$extra",
        tileColor = if (e.fromMac) Design.Coral else Design.SoftAmber,
        onClick = if (openable) ({ openFile(ctx, File(e.path!!)) }) else null,
    ) {
        when (e.state) {
            MacDrop.State.Sent -> Chip("Done", icon = Icons.Check)
            MacDrop.State.Received -> Chip("Received", icon = Icons.Check)
            MacDrop.State.Waiting -> Chip("Waiting", ChipKind.Warn)
            MacDrop.State.Failed -> Chip("Failed", ChipKind.Error)
        }
    }
}

private fun openFile(ctx: Context, file: File) {
    runCatching {
        val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.files", file)
        val mime = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "*/*"
        ctx.startActivity(
            Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }.onFailure { Toast.makeText(ctx, "No app can open this file", Toast.LENGTH_SHORT).show() }
}

private fun openFolder(ctx: Context) {
    val uri = DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:${MacDrop.FOLDER}")
    try {
        ctx.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (e: ActivityNotFoundException) {
        Toast.makeText(ctx, "Open Files and look in ${MacDrop.FOLDER}", Toast.LENGTH_LONG).show()
    }
}

/** Send text or a link: the dialog sheet with one text box. */
@Composable
private fun TextDropDialog(onDismiss: () -> Unit, send: (String) -> Unit) {
    val t = Design.t
    var text by remember { mutableStateOf("") }
    DialogSheet(onDismiss) {
        Text("Send text or a link", style = Type.DialogTitle, color = t.text, textAlign = TextAlign.Center)
        Box(
            Modifier.fillMaxWidth().heightIn(min = 96.dp).clip(RoundedCornerShape(16.dp)).background(t.chip)
                .border(1.dp, t.glassEdge, RoundedCornerShape(16.dp)).padding(14.dp),
        ) {
            if (text.isEmpty()) Text("Paste or type here", style = Type.Body, color = t.muted)
            BasicTextField(
                text, { text = it }, Modifier.fillMaxWidth(), textStyle = Type.Body.copy(color = t.text),
                cursorBrush = SolidColor(t.text), minLines = 2,
            )
        }
        Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
            TextAction("Cancel", color = t.secondary, onClick = onDismiss)
            PrimaryButton("Send", Modifier, Icons.Send, enabled = text.isNotBlank()) { if (text.isNotBlank()) send(text.trim()) }
        }
    }
}
