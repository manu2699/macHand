package app.machand.companion

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.DocumentsContract
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import app.machand.companion.ui.Chip
import app.machand.companion.ui.ChipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.Icons
import app.machand.companion.ui.InfoBanner
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.StatusBanner
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.TonalButton
import app.machand.companion.ui.Type
import kotlinx.coroutines.delay
import java.io.File
import kotlin.concurrent.thread

private fun ago(ms: Long): String = when {
    ms < 60_000 -> "now"
    ms < 3_600_000 -> "${ms / 60_000}m"
    ms < 86_400_000 -> "${ms / 3_600_000}h"
    else -> "${ms / 86_400_000}d"
}

private fun describe(e: MacDrop.Entry): String = when {
    e.fromMac -> "Received ${e.name}"
    e.state == MacDrop.State.Sent -> "Sent ${e.name}"
    e.state == MacDrop.State.Failed -> "Not sent: ${e.name}"
    else -> "Sending ${e.name}"
}

/** Home row: the last thing that moved and whether anything waits for the Mac. Opens [MacDropPage]. */
@Composable
internal fun MacDropCard(open: () -> Unit) {
    val ctx = LocalContext.current
    remember { MacDrop.init(ctx) }
    val history by MacDrop.history.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { now = System.currentTimeMillis(); delay(15_000) } }
    val last = history.firstOrNull()
    val waiting = history.count { it.state == MacDrop.State.Waiting }
    val line = if (last == null) "Share anything and pick macHand to send it to your Mac" else listOfNotNull(
        "${describe(last)} · ${ago(now - last.atMs)}",
        if (waiting > 0) "$waiting waiting" else null,
    ).joinToString(" · ")
    Glass(onClick = open) {
        TileRow(Icons.Send, "macDrop", line) { Glyph(Icons.ChevronRight, Color(0xFF79767D), 20.dp) }
    }
}

/**
 * The macDrop feature screen (009): is the Mac there, a picker to send from inside the app, how macDrop shows up in
 * both share menus, what moved lately, and where received files go. History keeps names and times, never contents.
 */
@Composable
internal fun MacDropPage(back: () -> Unit) {
    val ctx = LocalContext.current
    val hub = remember { MacDrop.hub(ctx) }
    val history by MacDrop.history.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    var listening by remember { mutableStateOf(hub.listening) }
    var pending by remember { mutableStateOf(hub.pending.size) }
    LaunchedEffect(Unit) { while (true) { now = System.currentTimeMillis(); listening = hub.listening; pending = hub.pending.size; delay(2_000) } }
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

    Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
        Glyph(Icons.ChevronLeft, Design.t.secondary, 22.dp, Modifier.clip(androidx.compose.foundation.shape.CircleShape).clickable(onClick = back).padding(end = 8.dp))
        Text("macDrop", style = Type.Note, color = Design.t.secondary)
    }
    if (listening > 0) {
        StatusBanner(if (pending > 0) "$mac is connected · sending $items" else "$mac is connected · ready to send and receive")
    } else {
        StatusBanner(
            if (pending > 0) "$mac is not connected · $items will go when it is (up to 15 min)"
            else "$mac is not connected · you can still queue items for 15 minutes",
            ok = false,
        )
    }

    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        SendTile("Files", Icons.Folder, Modifier.weight(1f)) { filePicker.launch("*/*") }
        SendTile("Photos", Icons.Image, Modifier.weight(1f)) { photoPicker.launch("image/*") }
        SendTile("Text or link", Icons.Link, Modifier.weight(1f)) { typing = true }
    }

    Glass(onClick = { guideOpen = !guideOpen }) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Quick guide: how to send", Modifier.weight(1f), style = Type.Body, color = Design.t.text)
            Glyph(if (guideOpen) Icons.ArrowUp else Icons.ArrowDown, Design.t.secondary, 18.dp)
        }
    }
    if (guideOpen) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Step(1, "From any phone app", "Tap Share, then your Mac in the top row, or macHand in the app list.") {
                ShareMock(listOf(mac to true, "macHand" to true, "Nearby Share" to false, "Copy" to false), "Android share sheet")
            }
            Step(2, "From your Mac", "Choose Share, then macHand, in Finder or any app.") {
                ShareMock(listOf("macHand" to true, "AirDrop" to false, "Messages" to false), "Mac Share menu")
            }
            Step(3, "Mac away?", "Items wait up to 15 minutes. Files go to Downloads, text to the clipboard, links show a banner.")
            Step(4, "Received here", "Saved in ${MacDrop.FOLDER}. Tap an item below to open it.")
        }
    }
    if (typing) TextDropDialog(onDismiss = { typing = false }) { text ->
        typing = false
        ServerService.start(ctx)
        val app = ctx.applicationContext
        thread(name = "macdrop-text") { MacDrop.send(app, listOf(MacDrop.Item.Words(text))) }
    }

    SectionLabel("Recent activity")
    Glass(padding = 4.dp) {
        if (history.isEmpty()) {
            Text("Nothing sent or received yet.", style = Type.Body, color = Design.t.secondary, modifier = Modifier.padding(16.dp))
        } else {
            Column(Modifier.padding(horizontal = 12.dp)) {
                history.take(15).forEach { ActivityRow(it, now) }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                    TextAction("Clear history") { MacDrop.clearHistory() }
                }
            }
        }
    }
    Text("Only names and times are kept, never contents. The last 50 items.", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(horizontal = 4.dp))

    SectionLabel("On this phone")
    Glass(onClick = { openFolder(ctx) }) {
        TileRow(Icons.Folder, MacDrop.FOLDER, "Files from your Mac are saved here. Tap to open it.") {
            Glyph(Icons.ChevronRight, Color(0xFF79767D), 20.dp)
        }
    }

}

@Composable
private fun ShareMock(rows: List<Pair<String, Boolean>>, title: String) {
    Column(
        Modifier.padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Design.t.stepBg.copy(alpha = 0.35f))
            .padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Text(title, style = Type.Note, color = Design.t.secondary)
        rows.forEach { (label, hit) ->
            Row(Modifier.fillMaxWidth().height(34.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(20.dp).clip(RoundedCornerShape(6.dp)).background(if (hit) Design.t.primary else Design.t.outline))
                Text(label, Modifier.weight(1f), style = Type.Body, color = Design.t.text)
                if (hit) Glyph(Icons.Check, Design.t.primary, 14.dp)
            }
        }
    }
}

@Composable
private fun ActivityRow(e: MacDrop.Entry, now: Long) {
    val ctx = LocalContext.current
    val openable = e.fromMac && e.path != null && File(e.path).isFile
    val icon = if (e.kind == "link") Icons.Link else if (e.fromMac) Icons.ArrowDown else Icons.ArrowUp
    Row(
        Modifier.fillMaxWidth().heightIn(min = 52.dp).then(if (openable) Modifier.clickable { openFile(ctx, File(e.path!!)) } else Modifier),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Glyph(icon, Design.t.primary, 18.dp)
        Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
            Text(e.name, style = Type.Body, color = Design.t.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val extra = when {
                e.state == MacDrop.State.Failed && e.detail.isNotEmpty() -> " · ${e.detail}"
                openable -> " · tap to open"
                else -> ""
            }
            Text("${if (e.fromMac) "From Mac" else "To Mac"} · ${ago(now - e.atMs)}$extra", style = Type.Note, color = Design.t.secondary)
        }
        when (e.state) {
            MacDrop.State.Sent -> Chip("Sent")
            MacDrop.State.Received -> Chip("Received")
            MacDrop.State.Waiting -> Chip("Waiting", ChipKind.Idle)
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

@Composable
private fun SendTile(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Glass(modifier, padding = 14.dp, onClick = onClick) {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Glyph(icon, Design.t.primary, 26.dp)
            Text(label, style = Type.Note, color = Design.t.text, maxLines = 1)
        }
    }
}

@Composable
private fun TextDropDialog(onDismiss: () -> Unit, send: (String) -> Unit) {
    var text by remember { mutableStateOf("") }
    androidx.compose.material3.AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Send text or a link") },
        text = { androidx.compose.material3.OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), minLines = 2) },
        confirmButton = { androidx.compose.material3.TextButton({ if (text.isNotBlank()) send(text.trim()) }) { Text("Send") } },
        dismissButton = { androidx.compose.material3.TextButton(onDismiss) { Text("Cancel") } },
    )
}
