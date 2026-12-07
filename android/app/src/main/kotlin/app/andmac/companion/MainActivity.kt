package app.andmac.companion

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
import androidx.compose.material3.TextButton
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
import app.andmac.server.PairedPeer
import app.andmac.server.PairingManager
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
            primary = Color(0xFF0A84FF), onPrimary = Color.White, background = Color.Black, onBackground = Color.White,
            surface = Color(0xFF1C1C1E), onSurface = Color.White, surfaceContainerHigh = Color(0xFF2C2C2E),
            onSurfaceVariant = Color(0xFF9A9AA0), outlineVariant = Color(0xFF38383A),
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

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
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
            Text("and-mac", fontSize = 34.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onBackground)
            StatusCard(status, hasFiles) { on ->
                Prefs.setWanted(ctx, on)
                if (on) ServerService.start(ctx) else ServerService.stop(ctx)
            }
            if (!hasFiles) Card {
                Title("Let and-mac see your files")
                Note("This is needed so your Mac can show your photos, videos and documents. Nothing is sent anywhere else.")
                Primary("Allow access") {
                    ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                }
            }
            if (hasFiles && status.running) ConnectMac(status)
            Macs()
            if (!hasNotif) Card {
                Title("Know when it is on")
                Note("Allow a notification that shows while your Mac can connect.")
                TextButton(onClick = { notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS) }) { Text("Allow notifications") }
            }
            Note("Only Macs you add can connect. Your files stay on your own Wi-Fi or USB cable.", center = true)
        }
    }
}

private fun notificationsAllowed(ctx: Context) =
    ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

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

/** Shows the one-time code a Mac scans (001). */
@Composable
private fun ConnectMac(status: ServerStatus) {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    var payload by remember { mutableStateOf("") }
    var secondsLeft by remember { mutableStateOf(0) }
    var copied by remember { mutableStateOf(false) }

    // The code can be used or expire at any time.
    LaunchedEffect(payload) {
        while (payload.isNotEmpty()) {
            delay(1000)
            secondsLeft -= 1
            if (secondsLeft <= 0 || !pairing.windowOpen) payload = ""
        }
    }

    if (payload.isEmpty()) {
        Primary("Connect a Mac") {
            val code = pairing.startPairing()
            secondsLeft = (PairingManager.DEFAULT_TTL_MS / 1000).toInt()
            copied = false
            payload = Pairing.payload(status.deviceId, deviceName(ctx), status.fingerprint, code, status.port)
        }
        return
    }
    Card {
        Title("Show this to your Mac")
        Note("On the Mac, open and-mac, click Scan Code and hold this screen up to the camera.")
        val qr = remember(payload) { Pairing.qr(payload) }
        Image(
            qr.asImageBitmap(), "Code for your Mac",
            Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(12.dp)), filterQuality = FilterQuality.None,
        )
        Note("The code works for %d:%02d".format(secondsLeft / 60, secondsLeft % 60), center = true)
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            TextButton(onClick = { copy(ctx, payload); copied = true }) { Text(if (copied) "Copied" else "Copy code") }
            TextButton(onClick = { pairing.cancelPairing(); payload = "" }) { Text("Cancel") }
        }
    }
}

private fun copy(ctx: Context, text: String) {
    val clip = ClipData.newPlainText("and-mac code", text)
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
    Text("MY MACS", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 16.dp, top = 6.dp))
    Card {
        macs.forEachIndexed { i, mac ->
            if (i > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(mac.name, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface, fontSize = 17.sp)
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
private fun Card(content: @Composable ColumnScope.() -> Unit) = Column(
    Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(MaterialTheme.colorScheme.surface).padding(16.dp),
    verticalArrangement = Arrangement.spacedBy(10.dp), content = content,
)

@Composable
private fun Title(text: String) =
    Text(text, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurface)

@Composable
private fun Note(text: String, center: Boolean = false) = Text(
    text, fontSize = 14.sp, color = MaterialTheme.colorScheme.onSurfaceVariant,
    textAlign = if (center) TextAlign.Center else TextAlign.Start, modifier = if (center) Modifier.fillMaxWidth() else Modifier,
)

@Composable
private fun Primary(text: String, onClick: () -> Unit) = Button(
    onClick = onClick, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth().height(50.dp),
    colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.primary),
) { Text(text, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }
