package app.machand.companion

import android.Manifest
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.os.PersistableBundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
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
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.machand.server.MacCode
import app.machand.server.PairedPeer
import app.machand.server.PairingManager
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import kotlinx.coroutines.delay

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setContent { AppTheme { Screen() } }
    }
}

/** The Mac app's look on the phone: grouped cards on a soft background, Apple's blue and green. */
@Composable
private fun AppTheme(content: @Composable () -> Unit) {
    val colors = if (isSystemInDarkTheme()) {
        darkColorScheme(
            primary = Color(0xFF3B82F7), onPrimary = Color.White, background = Color(0xFF0A0A0D), onBackground = Color(0xFFE6E6EA),
            surface = Color(0xFF1A1A1E), onSurface = Color(0xFFE6E6EA), surfaceContainerHigh = Color(0xFF242429),
            onSurfaceVariant = Color(0xFFB0B1B9), outlineVariant = Color(0xFF3A3B42),
        )
    } else {
        lightColorScheme(
            primary = Color(0xFF007AFF), onPrimary = Color.White, background = Color(0xFFF2F2F7), onBackground = Color.Black,
            surface = Color.White, onSurface = Color.Black, surfaceContainerHigh = Color.White,
            onSurfaceVariant = Color(0xFF6C6C70), outlineVariant = Color(0xFFD8D8DC),
        )
    }
    MaterialTheme(colorScheme = colors, content = content)
}

private val Green = Color(0xFF34C759)

@Composable
private fun Screen() {
    val ctx = LocalContext.current
    val status by ServerState.status.collectAsState()
    var hasFiles by remember { mutableStateOf(Environment.isExternalStorageManager()) }
    var hasNotif by remember { mutableStateOf(notificationsAllowed(ctx)) }
    val notifLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasNotif = it }

    var hasPlaces by remember { mutableStateOf(allowed(ctx, Manifest.permission.ACCESS_MEDIA_LOCATION)) }
    val placesLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasPlaces = it }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        hasPlaces = allowed(ctx, Manifest.permission.ACCESS_MEDIA_LOCATION)
        hasFiles = Environment.isExternalStorageManager()
        hasNotif = notificationsAllowed(ctx)
        // Opening the app is asking for the connection (001), unless it was switched off on purpose.
        if (hasFiles && Prefs.wanted(ctx) && !ServerState.status.value.running) ServerService.start(ctx)
    }

    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        Column(
            Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal = 18.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            val connected by ServerState.connected.collectAsState()
            val pairing = remember { Pairings.get(ctx) }
            var peers by remember { mutableStateOf(pairing.peers()) }
            LaunchedEffect(Unit) { while (true) { peers = pairing.peers(); delay(1000) } }
            val here = peers.filter { it.fingerprint in connected }
            val turnOff = { Prefs.setWanted(ctx, false); ServerService.stop(ctx) }
            // Once a Mac is paired and the phone is on, the front page is only what matters now; adding and
            // removing Macs and permissions live one tap away.
            val simple = hasFiles && status.running && peers.isNotEmpty()
            var more by remember { mutableStateOf(false) }
            androidx.activity.compose.BackHandler(enabled = more) { more = false }
            var choosingApps by remember { mutableStateOf(false) }
            androidx.activity.compose.BackHandler(enabled = choosingApps) { choosingApps = false }
            if (choosingApps) {
                AppsScreen { choosingApps = false }
                return@Column
            }

            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("macHand", Modifier.weight(1f), fontSize = 19.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onBackground)
                if (simple) TextButton(onClick = { more = !more }) { Text(if (more) "Done" else "Macs") }
            }

            if (simple && !more) {
                if (here.isNotEmpty()) {
                    ConnectedCard(here.first().name, here.size, here.first().fingerprint)
                    TransfersCard()
                    NotificationsCard { choosingApps = true }
                    StorageCard()
                    Outlined("Disconnect") { ServerState.disconnectAll?.invoke() }
                } else {
                    Waiting(peers.first().name)
                    NotificationsCard { choosingApps = true }
                    Primary("Pair a new Mac") { more = true }
                    Outlined("Stop server", turnOff)
                }
            } else {
                if (!simple) StatusCard(status, hasFiles) { on ->
                    Prefs.setWanted(ctx, on)
                    if (on) ServerService.start(ctx) else ServerService.stop(ctx)
                }
                if (!hasFiles) Card {
                    Title("Let macHand see your files")
                    Note("This is needed so your Mac can show your photos, videos and documents. Nothing is sent anywhere else.")
                    Primary("Allow access") {
                        ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                    }
                }
                if (hasFiles) ConnectMac(status)
                Macs()
                if (hasFiles) NotificationsCard { choosingApps = true }
                if (!hasNotif) Card {
                    Title("Know when it is on")
                    Note("Allow a notification that shows while your Mac can connect.")
                    TextButton(onClick = { notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS) }) { Text("Allow notifications") }
                }
                if (hasFiles && !hasPlaces) Card {
                    Title("Show where photos were taken")
                    Note("Allow this to see a photo’s location in Get Info on your Mac.")
                    TextButton(onClick = { placesLauncher.launch(Manifest.permission.ACCESS_MEDIA_LOCATION) }) { Text("Allow photo locations") }
                }
                Note("Only Macs you add can connect. Your files stay on your own Wi-Fi or USB cable.", center = true)
            }
        }
    }
}

private fun allowed(ctx: Context, permission: String) =
    ContextCompat.checkSelfPermission(ctx, permission) == PackageManager.PERMISSION_GRANTED

private fun notificationsAllowed(ctx: Context) = allowed(ctx, Manifest.permission.POST_NOTIFICATIONS)

@Composable
private fun Chip(text: String) = Text(
    text, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = Color(0xFF7BE0A0),
    modifier = Modifier.clip(RoundedCornerShape(8.dp)).background(Color(0xFF1C3A2A)).padding(horizontal = 10.dp, vertical = 3.dp),
)

@Composable
internal fun Outlined(text: String, onClick: () -> Unit) = androidx.compose.material3.OutlinedButton(
    onClick = onClick, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth().height(44.dp),
    border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
) { Text(text, fontSize = 14.5.sp, fontWeight = FontWeight.Medium) }

@Composable
private fun ConnectedCard(name: String, count: Int, fingerprint: String) = Card {
    val views by ServerState.views.collectAsState()
    val speed by ServerState.speed.collectAsState()
    val view = views[fingerprint]
    val line = listOfNotNull(
        if (view?.usb == true) "USB" else "Wi-Fi",
        if (speed >= 100_000) rate(speed) else null,
        view?.folder?.let { folderLabel(it) }?.let { "Browsing $it" },
    ).joinToString(" · ")
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(44.dp).clip(RoundedCornerShape(11.dp)).background(MaterialTheme.colorScheme.primary), contentAlignment = Alignment.Center) {
            Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(66.dp))
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Title("Connected to $name")
            Note(if (count > 1) "$line · and ${count - 1} more" else line)
        }
        Chip("Paired")
    }
}

@Composable
private fun Waiting(name: String) = Column(
    Modifier.fillMaxWidth().padding(top = 28.dp, bottom = 12.dp),
    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp),
) {
    Box(Modifier.size(96.dp).clip(RoundedCornerShape(24.dp)).background(MaterialTheme.colorScheme.primary), contentAlignment = Alignment.Center) {
        Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(144.dp))
    }
    Text("Waiting for your Mac", fontSize = 19.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onBackground)
    Note("Open macHand on your Mac. It finds this phone on the same Wi-Fi by itself.", center = true)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { Chip("Server running"); Chip("Paired: $name") }
}

@Composable
private fun TransfersCard() {
    val list by ServerState.transfers.collectAsState()
    if (list.isEmpty()) return
    val done = list.sumOf { it.done }
    val total = list.sumOf { it.total }
    val toPhone = list.all { it.toPhone }
    val what = if (list.size == 1) "1 file" else "${list.size} files"
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(44.dp).clip(RoundedCornerShape(11.dp)).background(Color(0xFFFF9F0A)), contentAlignment = Alignment.Center) {
                Text(if (toPhone) "↓" else "↑", fontSize = 22.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Title("Transfers")
                Note("${if (toPhone) "Receiving $what from" else "Sending $what to"} your Mac · ${mb(done)} of ${mb(total)}")
            }
        }
        androidx.compose.material3.LinearProgressIndicator(
            progress = { if (total > 0) done.toFloat() / total else 0f },
            modifier = Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)),
            color = MaterialTheme.colorScheme.primary, trackColor = MaterialTheme.colorScheme.outlineVariant,
            gapSize = 0.dp, drawStopIndicator = {},
        )
    }
}

/** DCIM / Camera: the folder below its volume, or the volume's own name at the top. */
private fun folderLabel(dir: java.io.File): String {
    val parts = dir.path.split('/').filter { it.isNotEmpty() }
    // /storage/<volume>/<folders...>
    val below = if (parts.size >= 2 && parts[0] == "storage") parts.drop(2) else parts
    return if (below.isEmpty()) "Internal storage" else below.takeLast(2).joinToString(" / ")
}

private fun rate(bytesPerSecond: Long) =
    if (bytesPerSecond >= 1_000_000) "%.0f MB/s".format(bytesPerSecond / 1e6) else "%d KB/s".format(bytesPerSecond / 1000)

private fun mb(bytes: Long) = if (bytes >= 1_000_000_000L) "%.1f GB".format(bytes / 1e9) else "%.0f MB".format(bytes / 1e6)

private fun volumesOf(ctx: Context): List<Triple<String, Long, Long>> =
    ctx.getSystemService(android.os.storage.StorageManager::class.java).storageVolumes.mapNotNull { v ->
        val dir = v.directory ?: return@mapNotNull null
        val st = runCatching { android.os.StatFs(dir.path) }.getOrNull() ?: return@mapNotNull null
        Triple(if (v.isPrimary) "Internal" else "SD card", st.totalBytes, st.totalBytes - st.availableBytes)
    }

@Composable
private fun StorageCard() {
    val ctx = LocalContext.current
    var vols by remember { mutableStateOf(volumesOf(ctx)) }
    LaunchedEffect(Unit) { while (true) { vols = volumesOf(ctx); delay(5000) } }
    if (vols.isEmpty()) return
    Card {
        Title("Storage")
        vols.forEachIndexed { i, (label, total, used) ->
            Note("$label · ${gb(used)} of ${gb(total)} used")
            androidx.compose.material3.LinearProgressIndicator(
                progress = { if (total > 0) used.toFloat() / total else 0f },
                modifier = Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)),
                color = if (i == 0) MaterialTheme.colorScheme.primary else Green,
                trackColor = MaterialTheme.colorScheme.outlineVariant, gapSize = 0.dp, drawStopIndicator = {},
            )
        }
    }
}

private fun gb(bytes: Long) = "%.0f GB".format(bytes / 1e9)

@Composable
private fun StatusCard(status: ServerStatus, hasFiles: Boolean, onToggle: (Boolean) -> Unit) = Card {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(52.dp).clip(CircleShape).background(if (status.running) Green else Color(0xFF8E8E93)),
            contentAlignment = Alignment.Center,
        ) {
            Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.size(78.dp))
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Title(if (!hasFiles) "One step left" else if (status.running) "On" else "Off")
            Note(
                when {
                    !hasFiles -> "Allow access to your files below."
                    status.running -> "Your Mac can connect."
                    status.error.isNotEmpty() -> "Could not start. Switch it on to try again."
                    else -> "Switch on to use with your Mac."
                },
            )
        }
        Switch(
            checked = status.running, onCheckedChange = onToggle, enabled = hasFiles,
            colors = SwitchDefaults.colors(checkedTrackColor = Green, checkedThumbColor = Color.White, checkedBorderColor = Green),
        )
    }
}

/** Adding a Mac (001): scan the code on its screen, or show one here for the Mac to paste. */
@Composable
private fun ConnectMac(status: ServerStatus) {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    var scanned by remember { mutableStateOf<MacCode?>(null) }
    var waiting by remember { mutableStateOf<MacCode?>(null) }
    var problem by remember { mutableStateOf("") }
    var showing by remember { mutableStateOf(false) }
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        val text = result.contents ?: return@rememberLauncherForActivityResult
        scanned = MacCode.parse(text)
        problem = if (scanned == null) "That isn’t a macHand code. Scan the one in macHand on your Mac." else ""
    }

    // The Mac collects the pairing by itself; wait until it has, or the code is too old.
    LaunchedEffect(waiting) {
        val mac = waiting ?: return@LaunchedEffect
        while (pairing.expects(mac.fingerprint)) delay(500)
        if (pairing.peers().none { it.fingerprint == mac.fingerprint }) {
            problem = "${mac.name} did not connect. Use the same Wi-Fi on both, then scan again."
        }
        waiting = null
    }

    val mac = waiting
    if (mac != null) Card {
        Title("Connecting to ${mac.name}…")
        Note("Keep macHand open on the Mac.")
        TextButton(onClick = { pairing.cancelPairing(); waiting = null }) { Text("Cancel") }
    } else if (!showing) {
        Primary("Scan code on your Mac") {
            problem = ""
            scanner.launch(
                ScanOptions().setCaptureActivity(ScanActivity::class.java).setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                    .setPrompt("Point at the code in macHand on your Mac").setBeepEnabled(false).setOrientationLocked(false),
            )
        }
        if (problem.isNotEmpty()) Note(problem, center = true)
        if (status.running) {
            TextButton(onClick = { problem = ""; showing = true }, modifier = Modifier.fillMaxWidth()) { Text("Show a code instead") }
        }
    }
    if (showing && status.running) ShowCode(status) { showing = false }

    scanned?.let { found ->
        // A QR code can come from anywhere: nothing is allowed until the owner says so.
        AlertDialog(
            onDismissRequest = { scanned = null },
            title = { Text("Connect ${found.name}?") },
            text = { Text("It will be able to see, copy and delete the files on this phone.") },
            confirmButton = {
                TextButton(onClick = {
                    pairing.expectScan(found)
                    Prefs.setWanted(ctx, true)
                    if (!status.running) ServerService.start(ctx)
                    waiting = found
                    scanned = null
                }) { Text("Allow") }
            },
            dismissButton = { TextButton(onClick = { scanned = null }) { Text("Cancel") } },
        )
    }
}

/** A one-time code on this screen, to be copied to a Mac. */
@Composable
private fun ShowCode(status: ServerStatus, close: () -> Unit) {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    var copied by remember { mutableStateOf(false) }
    var secondsLeft by remember { mutableStateOf((PairingManager.DEFAULT_TTL_MS / 1000).toInt()) }
    val payload = remember {
        Pairing.payload(status.deviceId, deviceName(ctx), status.fingerprint, pairing.startPairing(), status.port)
    }

    // The code can be used or expire at any time.
    LaunchedEffect(payload) {
        while (secondsLeft > 0 && pairing.windowOpen) {
            delay(1000)
            secondsLeft -= 1
        }
        close()
    }

    Card {
        Title("Copy this code to your Mac")
        Note("On the Mac, click Paste a code instead, then paste it there.")
        val qr = remember(payload) { Pairing.qr(payload) }
        Image(
            qr.asImageBitmap(), "Code for your Mac",
            Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(12.dp)), filterQuality = FilterQuality.None,
        )
        Note("The code works for %d:%02d".format(secondsLeft / 60, secondsLeft % 60), center = true)
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { copy(ctx, payload); copied = true }) { Text(if (copied) "Copied" else "Copy code") }
            TextButton(onClick = { pairing.cancelPairing(); close() }) { Text("Cancel") }
        }
    }
}

private fun copy(ctx: Context, text: String) {
    val clip = ClipData.newPlainText("macHand code", text)
    clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}

@Composable
private fun Macs() {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    var macs by remember { mutableStateOf(pairing.peers()) }
    var removing by remember { mutableStateOf<PairedPeer?>(null) }
    // A Mac can add or remove itself while this is on screen.
    LaunchedEffect(Unit) {
        while (true) {
            macs = pairing.peers()
            delay(1000)
        }
    }
    if (macs.isEmpty()) return
    Text("MY MACS", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 16.dp, top = 6.dp))
    Card {
        macs.forEachIndexed { i, mac ->
            if (i > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(mac.name, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface, fontSize = 14.5.sp)
                TextButton(onClick = { removing = mac }) { Text("Remove", color = Color(0xFFFF3B30)) }
            }
        }
    }
    removing?.let { mac ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text("Remove ${mac.name}?") },
            text = { Text("It will not be able to see this phone until you connect it again.") },
            confirmButton = {
                TextButton(onClick = { pairing.unpair(mac.fingerprint); macs = pairing.peers(); removing = null }) {
                    Text("Remove", color = Color(0xFFFF3B30))
                }
            },
            dismissButton = { TextButton(onClick = { removing = null }) { Text("Cancel") } },
        )
    }
}

@Composable
internal fun Card(content: @Composable ColumnScope.() -> Unit) = Column(
    Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surface).padding(16.dp),
    verticalArrangement = Arrangement.spacedBy(10.dp), content = content,
)

@Composable
internal fun Title(text: String) =
    Text(text, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurface)

@Composable
internal fun Note(text: String, center: Boolean = false) = Text(
    text, fontSize = 12.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant,
    textAlign = if (center) TextAlign.Center else TextAlign.Start, modifier = if (center) Modifier.fillMaxWidth() else Modifier,
)

@Composable
internal fun Primary(text: String, onClick: () -> Unit) = Button(
    onClick = onClick, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth().height(44.dp),
    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primary),
) { Text(text, fontSize = 14.5.sp, fontWeight = FontWeight.Medium) }

/** Text buttons with the same 12 dp corners as the filled ones, not Material's pill. */
@Composable
internal fun TextButton(
    onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) = androidx.compose.material3.TextButton(
    onClick = onClick, modifier = modifier, enabled = enabled, shape = RoundedCornerShape(12.dp), content = content,
)
