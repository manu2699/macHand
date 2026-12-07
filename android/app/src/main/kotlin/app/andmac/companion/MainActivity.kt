package app.andmac.companion

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import app.andmac.server.PairingManager
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { MaterialTheme { Screen() } }
    }
}

@Composable
private fun Screen() {
    val ctx = LocalContext.current
    val status by ServerState.status.collectAsState()
    var hasAllFiles by remember { mutableStateOf(Environment.isExternalStorageManager()) }
    var hasNotif by remember {
        mutableStateOf(ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)
    }
    var report by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val notifLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasNotif = it }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { hasAllFiles = Environment.isExternalStorageManager() }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("and-mac companion", style = MaterialTheme.typography.headlineSmall)
        Text("Server: " + when {
            status.running -> "running on port ${status.port} (started in ${status.startMs} ms)"
            status.error.isNotEmpty() -> "failed: ${status.error}"
            else -> "stopped"
        })
        Text("All files access: ${if (hasAllFiles) "granted" else "missing"}  ·  Notifications: ${if (hasNotif) "granted" else "missing"}")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!hasAllFiles) Button(onClick = {
                ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
            }) { Text("Grant file access") }
            if (!hasNotif) Button(onClick = { notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS) }) { Text("Allow notifications") }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(enabled = hasAllFiles && !status.running, onClick = { ServerService.start(ctx) }) { Text("Start server") }
            OutlinedButton(enabled = status.running, onClick = { ServerService.stop(ctx) }) { Text("Stop") }
        }
        if (status.running) PairingSection(status)
        OutlinedButton(enabled = hasAllFiles, onClick = {
            scope.launch {
                report = "running…"
                report = withContext(Dispatchers.IO) { runDeviceChecks(ctx) }
            }
        }) { Text("Run P0 device checks") }
        if (report.isNotEmpty()) SelectionContainer { Text(report, style = MaterialTheme.typography.bodySmall) }
    }
}

/** Issues one-time pairing QR codes and lists / removes paired Macs. */
@Composable
private fun PairingSection(status: ServerStatus) {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    var payload by remember { mutableStateOf("") }
    var secondsLeft by remember { mutableStateOf(0) }
    var peers by remember { mutableStateOf(pairing.peers()) }

    // Poll while on screen: the code can be redeemed or expire at any time, and the Mac can unpair itself.
    LaunchedEffect(Unit) {
        while (true) {
            if (payload.isNotEmpty()) {
                secondsLeft -= 1
                if (secondsLeft <= 0 || !pairing.windowOpen) payload = ""
            }
            peers = pairing.peers()
            delay(1000)
        }
    }

    if (payload.isEmpty()) {
        Button(onClick = {
            val code = pairing.startPairing()
            secondsLeft = (PairingManager.DEFAULT_TTL_MS / 1000).toInt()
            payload = Pairing.payload(status.deviceId, android.os.Build.MODEL, status.fingerprint, code, status.port)
        }) { Text("Pair a Mac") }
    } else {
        val qr = remember(payload) { Pairing.qr(payload) }
        Image(qr.asImageBitmap(), "Pairing QR", Modifier.size(260.dp))
        Text("One-time code, expires in $secondsLeft s")
        Text("Pairing payload (paste into the Mac app)", style = MaterialTheme.typography.labelLarge)
        SelectionContainer { Text(payload, style = MaterialTheme.typography.bodySmall) }
        OutlinedButton(onClick = { pairing.cancelPairing(); payload = "" }) { Text("Cancel pairing") }
    }
    Text("Paired Macs: ${if (peers.isEmpty()) "none" else ""}", style = MaterialTheme.typography.labelLarge)
    for (p in peers) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("${p.name} · ${p.fingerprint.take(8)}")
            OutlinedButton(onClick = { pairing.unpair(p.fingerprint); peers = pairing.peers() }) { Text("Unpair") }
        }
    }
    Text("Certificate SHA-256", style = MaterialTheme.typography.labelLarge)
    SelectionContainer { Text(status.fingerprint, style = MaterialTheme.typography.bodySmall) }
}

/** P0 verification items 2 and 4 from docs/decisions/004-android-stack.md. */
private fun runDeviceChecks(ctx: android.content.Context): String {
    val sb = StringBuilder()
    val root = Environment.getExternalStorageDirectory()
    sb.appendLine("#2 MediaStore.Files coverage of ${root.path}:")
    sb.appendLine(runCatching { MediaStoreEnricher.coverage(ctx, root) }.getOrElse { "error: $it" })
    sb.appendLine()
    sb.appendLine("#4 setLastModified on shared storage:")
    val f = File(root, "Download/andmac-mtime-test.tmp")
    sb.appendLine(runCatching {
        f.writeText("x")
        val want = 1_500_000_000_000L
        val ok = f.setLastModified(want)
        val got = f.lastModified()
        f.delete()
        "set returned $ok; wanted=$want got=$got -> ${if (got == want) "PRESERVED" else "NOT honoured"}"
    }.getOrElse { "error: $it" })
    return sb.toString()
}
