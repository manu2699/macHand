package app.machand.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import app.machand.server.AndMacServer
import app.machand.server.FsFileSource
import app.machand.server.ServerConfig
import app.machand.server.ThumbDiskCache
import app.machand.server.ThumbService
import app.machand.server.TlsIdentity
import app.machand.server.Trash
import app.machand.server.Uploads
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.StateFlow
import java.io.File

data class ServerStatus(
    val running: Boolean = false,
    val port: Int = 0,
    val fingerprint: String = "",
    val deviceId: String = "",
    val error: String = "",
    val startMs: Long = 0,
)

object ServerState {
    private val _status = MutableStateFlow(ServerStatus())
    val status: StateFlow<ServerStatus> = _status
    internal fun set(s: ServerStatus) { _status.value = s }

    private val _connected = MutableStateFlow<Set<String>>(emptySet())
    /** Fingerprints of the Macs connected right now. */
    val connected: StateFlow<Set<String>> = _connected
    /** Turns every connected Mac away for a few minutes; they stay paired. Set while the server runs. */
    @Volatile var disconnectAll: (() -> Unit)? = null

    internal fun setConnected(fps: Set<String>) { _connected.value = fps }

    private val _transfers = MutableStateFlow<List<app.machand.server.ActiveTransfer>>(emptyList())
    /** Files being copied to or from a Mac right now. */
    val transfers: StateFlow<List<app.machand.server.ActiveTransfer>> = _transfers
    private val _views = MutableStateFlow<Map<String, app.machand.server.MacView>>(emptyMap())
    /** Where each connected Mac is looking. */
    val views: StateFlow<Map<String, app.machand.server.MacView>> = _views
    internal fun setViews(m: Map<String, app.machand.server.MacView>) { _views.value = m }

    private val _speed = MutableStateFlow(0L)
    /** Bytes a second moving between the phone and the Macs, smoothed. */
    val speed: StateFlow<Long> = _speed
    internal fun setSpeed(v: Long) { _speed.value = v }

    internal fun setTransfers(l: List<app.machand.server.ActiveTransfer>) { _transfers.value = l }
}

/** Foreground service (type connectedDevice, 001) hosting the HTTPS/HTTP2 server. */
class ServerService : Service() {
    private var server: AndMacServer? = null
    private var advertiser: Advertiser? = null
    private var watcher: kotlinx.coroutines.Job? = null
    private var volumes: Volumes? = null
    private var wakeLock: android.os.PowerManager.WakeLock? = null
    private var wifiLock: android.net.wifi.WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            Prefs.setWanted(this, false)          // stopped from the notification or the switch: stay off
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_DISCONNECT) {
            ServerState.disconnectAll?.invoke()
            return START_STICKY
        }
        startForegroundNotification()
        if (server == null) start()
        return START_STICKY
    }

    /** Keep CPU and Wi-Fi at full speed while a Mac is browsing; released in onDestroy. */
    @Suppress("DEPRECATION") // HIGH_PERF still honoured with screen off; LOW_LATENCY only works screen-on + foreground
    private fun acquireLocks() {
        wakeLock = getSystemService(android.os.PowerManager::class.java)
            .newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "andmac:server").apply { acquire() }
        wifiLock = applicationContext.getSystemService(android.net.wifi.WifiManager::class.java)
            .createWifiLock(android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF, "andmac:server").apply { acquire() }
    }

    private fun start() {
        acquireLocks()
        val t0 = System.currentTimeMillis()
        runCatching {
            val identity = TlsIdentity.loadOrCreate(File(filesDir, "identity.p12"))
            val ids = Identity(this)
            val roots = Volumes(this).also { volumes = it }
            PurgeWorker.schedule(this)
            val scan: (File) -> Unit = { scanNow(this, it) }
            val trash = Trash(roots, MediaStoreTrash(this), onChanged = scan)
            val source = FsFileSource(
                roots = roots,
                enricher = MediaStoreEnricher(this),
                trashed = trash::hides,
            ).apply { onTiming = { android.util.Log.i("andmac", it) } }
            val thumbs = ThumbService(source, AndroidThumbGenerator(this), ThumbDiskCache(File(cacheDir, "thumbs")), workers = WORKERS)
                .apply { onTiming = { android.util.Log.i("andmac", it) } }
            val provider = AndroidDeviceProvider(this, ids.deviceId)
            kotlin.concurrent.thread(name = "andmac-purge") { runCatching { trash.purge() } }
            val config = ServerConfig(identity, port = DEFAULT_PORT, pairing = Pairings.get(this))
            val ops = app.machand.server.FileOps(roots, trash, scan)
            val drops = MacDrop.hub(this)
            MacDrop.publishShortcuts(this)
            val s = AndMacServer(config, source, thumbs, provider, trash, Uploads(trash, scan), ops, AndroidInfoProvider(), AndroidChangeSource(this), NotificationHub, ClipboardHub, drops)
            NotificationHub.start(this)
            ClipboardHub.start(this)
            if (ClipboardHub.autoSend.value) ClipWatcher.start(this)
            s.start()
            server = s
            ServerState.disconnectAll = { s.disconnectAll() }
            val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Default)
            scope.launch { s.activity.active.collect { ServerState.setTransfers(it) } }
            scope.launch { s.macViews.collect { ServerState.setViews(it) } }
            scope.launch {
                var before = s.activity.bytesMoved
                var smooth = 0.0
                while (true) {
                    delay(1000)
                    val now = s.activity.bytesMoved
                    smooth = if (now == before) 0.0 else smooth * 0.5 + (now - before) * 0.5
                    before = now
                    ServerState.setSpeed(smooth.toLong())
                }
            }
            scope.launch { while (true) { delay(60_000); drops.sweep() } }
            watcher = scope.launch {
                s.connectedMacs.collect {
                    ServerState.setConnected(it.keys)
                    if (it.isNotEmpty() != notifConnected) startForegroundNotification(it.isNotEmpty())
                }
            }
            advertiser = Advertiser(this).also { it.start(ids.deviceId, s.boundPort) }
            ServerState.set(
                ServerStatus(
                    running = true, port = s.boundPort, fingerprint = identity.fingerprintHex,
                    deviceId = ids.deviceId,
                    startMs = System.currentTimeMillis() - t0,
                ),
            )
        }.onFailure {
            android.util.Log.e("andmac", "server did not start", it)
            ServerState.set(ServerStatus(error = "${it::class.java.simpleName}: ${it.message}"))
            stopSelf()
        }
    }

    private var notifConnected = false

    private fun action(label: String, action: String, code: Int): Notification.Action =
        Notification.Action.Builder(
            null, label,
            android.app.PendingIntent.getService(
                this, code, Intent(this, ServerService::class.java).setAction(action),
                android.app.PendingIntent.FLAG_IMMUTABLE,
            ),
        ).build()

    private fun macName(): String =
        Pairings.get(this).peers().firstOrNull { it.fingerprint in ServerState.connected.value }?.name ?: "your Mac"

    /** Disconnect is offered only while a Mac is connected; Stop is always there. */
    private fun startForegroundNotification(connected: Boolean = notifConnected) {
        notifConnected = connected
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, "Connection", NotificationManager.IMPORTANCE_LOW))
        val mac = if (connected) macName() else null
        val b = Notification.Builder(this, CHANNEL)
            .setContentTitle(if (mac != null) "Connected to $mac" else "macHand is on")
            .setContentText(if (connected) "Wi-Fi · browsing your files" else "Waiting for your Mac")
            .setSmallIcon(R.drawable.ic_stat_machand)
            .setColor(0xFF0A6CF0.toInt())
        if (connected) b.addAction(action("Disconnect", ACTION_DISCONNECT, 1))
        b.addAction(action("Stop", ACTION_STOP, 0))
        startForeground(NOTIF_ID, b.setOngoing(true).build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
    }

    override fun onDestroy() {
        ClipWatcher.stop(this)
        ServerState.disconnectAll = null
        watcher?.cancel(); watcher = null
        ServerState.setTransfers(emptyList()); ServerState.setViews(emptyMap()); ServerState.setSpeed(0)
        ServerState.setConnected(emptySet())
        advertiser?.stop(); advertiser = null
        server?.stop(); server = null
        volumes?.close(); volumes = null
        wakeLock?.takeIf { it.isHeld }?.release(); wifiLock?.takeIf { it.isHeld }?.release()
        ServerState.set(ServerStatus())
        super.onDestroy()
    }

    companion object {
        const val DEFAULT_PORT = 48484
        var WORKERS = 4
        private const val CHANNEL = "server"
        private const val NOTIF_ID = 1
        const val ACTION_STOP = "app.machand.companion.STOP"
        const val ACTION_DISCONNECT = "app.machand.companion.DISCONNECT"

        fun start(context: Context) {
            context.startForegroundService(Intent(context, ServerService::class.java))
        }
        fun stop(context: Context) {
            context.startService(Intent(context, ServerService::class.java).setAction(ACTION_STOP))
        }
    }
}
