package app.machand.companion

import android.Manifest
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.os.PersistableBundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.clickable
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.machand.companion.ui.Backdrop
import app.machand.companion.ui.Checklist
import app.machand.companion.ui.Chip
import app.machand.companion.ui.ChipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.Icons
import app.machand.companion.ui.InfoBanner
import app.machand.companion.ui.LiveDot
import app.machand.companion.ui.LocalStagger
import app.machand.companion.ui.Radar
import app.machand.companion.ui.Stagger
import app.machand.companion.ui.appear
import app.machand.companion.ui.MachandTheme
import app.machand.companion.ui.OutlinedButton
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.PagerDots
import app.machand.companion.ui.PrimaryButton
import app.machand.companion.ui.ProgressBar
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.StatusBanner
import app.machand.companion.ui.StepBadge
import app.machand.companion.ui.Switch
import app.machand.companion.ui.SettingsGear
import app.machand.companion.ui.Tab
import app.machand.companion.ui.TabBarClearance
import app.machand.companion.ui.TabBar
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.Tile
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.TonalButton
import app.machand.companion.ui.Type
import app.machand.server.MacCode
import app.machand.server.PairedPeer
import app.machand.server.PairingManager
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import kotlinx.coroutines.delay
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        // Debug builds only: `--es design <screen>` shows a screen without the state it needs (docs/design/screenshots).
        val preview = if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) intent.getStringExtra("design") else null
        setContent { MachandTheme { Root(preview) } }
    }
}

private enum class Step { Alerts, Files, Access, Places }
/** [Clipboard] and [MacDrop] are not pages: Home's cards ask for them and the tab opens instead. */
private enum class Page { None, PairedMacs, Background, Notifications, Apps, Clipboard, MacDrop, Files, Settings }

private val Pale = Color(0xFF79767D)

/** How far a page is pushed from the tabs: deeper slides in from the right, shallower from the left, tabs cross-fade. */
private val Page.depth get() = when (this) { Page.None, Page.Clipboard, Page.MacDrop -> 0; Page.Apps, Page.PairedMacs, Page.Background -> 2; else -> 1 }

private fun screenMotion(from: Pair<Tab, Page>, to: Pair<Tab, Page>): ContentTransform {
    val d = to.second.depth - from.second.depth
    val slide = spring<androidx.compose.ui.unit.IntOffset>(dampingRatio = .9f, stiffness = Spring.StiffnessMediumLow)
    return when {
        d > 0 -> (slideInHorizontally(slide) { it / 3 } + fadeIn(tween(220))) togetherWith (slideOutHorizontally(slide) { -it / 6 } + fadeOut(tween(160)))
        d < 0 -> (slideInHorizontally(slide) { -it / 6 } + fadeIn(tween(220))) togetherWith (slideOutHorizontally(slide) { it / 3 } + fadeOut(tween(160)))
        else -> (fadeIn(tween(240, 60)) + scaleIn(tween(240, 60), initialScale = .985f)) togetherWith fadeOut(tween(120))
    }
}

@Composable
private fun Root(preview: String?) {
    val ctx = LocalContext.current
    val status by ServerState.status.collectAsState()
    var hasFiles by remember { mutableStateOf(Environment.isExternalStorageManager()) }
    var hasNotif by remember { mutableStateOf(notificationsAllowed(ctx)) }
    var hasPlaces by remember { mutableStateOf(allowed(ctx, Manifest.permission.ACCESS_MEDIA_LOCATION)) }
    val granted by NotificationHub.granted.collectAsState()
    val notifLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasNotif = it }
    val placesLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { hasPlaces = it }

    var skipped by remember { mutableStateOf(readSkipped(ctx)) }
    var filesSkipped by remember { mutableStateOf(false) }
    var tab by remember { mutableStateOf(Tab.Home) }
    var page by remember { mutableStateOf(Page.None) }
    var adding by remember { mutableStateOf(preview == "pair-dialog" || preview == "show-code") }

    LaunchedEffect(Unit) { NotificationHub.start(ctx); ClipboardHub.start(ctx); NotificationHub.refreshAccess() }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        hasPlaces = allowed(ctx, Manifest.permission.ACCESS_MEDIA_LOCATION)
        hasFiles = Environment.isExternalStorageManager()
        hasNotif = notificationsAllowed(ctx)
        NotificationHub.start(ctx)
        NotificationHub.refreshAccess()
        // Opening the app is asking for the connection (001), unless it was switched off on purpose.
        if (hasFiles && Prefs.wanted(ctx) && !ServerState.status.value.running) ServerService.start(ctx)
    }

    val everAccess = notificationAccessEverGranted(ctx)
    fun needed(s: Step) = when (s) {
        Step.Alerts -> !hasNotif
        Step.Files -> !hasFiles
        Step.Access -> !granted && !everAccess
        Step.Places -> hasFiles && !hasPlaces
    }
    val previewStep = preview?.removePrefix("onboarding-")?.takeIf { preview.startsWith("onboarding-") }
    val step = previewStep?.let { p -> Step.entries.firstOrNull { it.name.equals(p, true) } }
        ?: if (preview != null) null else Step.entries.firstOrNull { needed(it) && it.name !in skipped && !(it == Step.Files && filesSkipped) }
    fun skip(s: Step) { if (s == Step.Files) filesSkipped = true else { skipped = skipped + s.name; saveSkipped(ctx, skipped) } }

    val pairing = remember { Pairings.get(ctx) }
    var peers by remember { mutableStateOf(pairing.peers()) }
    LaunchedWhileStarted { while (true) { peers = pairing.peers(); delay(1000) } }

    Backdrop {
        if (step != null) {
            AnimatedContent(step, transitionSpec = {
                (slideInHorizontally(spring(dampingRatio = .9f, stiffness = Spring.StiffnessMediumLow)) { it / 3 } + fadeIn(tween(240))) togetherWith
                    (slideOutHorizontally(tween(200)) { -it / 5 } + fadeOut(tween(160)))
            }, label = "onboarding") { step ->
            OnboardingPage(
                step, Step.entries.indexOf(step),
                skip = { skip(step) },
                go = {
                    when (step) {
                        Step.Alerts -> notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                        Step.Files -> ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                        Step.Access -> ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        Step.Places -> placesLauncher.launch(Manifest.permission.ACCESS_MEDIA_LOCATION)
                    }
                },
            )
            }
            return@Backdrop
        }
        val topLevel = page == Page.None
        BackHandler(enabled = page != Page.None) { page = when (page) { Page.Apps -> Page.Notifications; Page.PairedMacs, Page.Background -> Page.Settings; else -> Page.None } }
        BackHandler(enabled = page == Page.None && (tab != Tab.Home || adding)) { tab = Tab.Home; adding = false }
        val nav = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
        val openSettings = { page = Page.Settings }
        Box(Modifier.fillMaxSize()) {
            AnimatedContent(tab to page, transitionSpec = { screenMotion(initialState, targetState) }, label = "screen") { (shownTab, shownPage) ->
                val topLevel = shownPage == Page.None
                CompositionLocalProvider(LocalStagger provides remember { Stagger() }) {
                Column(
                    Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().padding(horizontal = 20.dp)
                        .padding(bottom = if (topLevel) nav + TabBarClearance + 16.dp else nav + 24.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    when {
                        shownPage == Page.PairedMacs -> PairedMacsPage(peers, preview, { page = Page.Settings }) { page = Page.None; tab = Tab.Home; adding = true }
                        shownPage == Page.Background -> BackgroundPage { page = Page.Settings }
                        shownPage == Page.Notifications -> NotificationsPage(preview, { page = Page.None }) { page = Page.Apps }
                        shownPage == Page.Apps -> AppsPage({ page = Page.Notifications }) { ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                        shownPage == Page.Files -> FilesPage(hasFiles, { page = Page.None }, { page = it }) {
                            ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                        }
                        shownPage == Page.Settings -> SettingsPage(hasFiles, hasNotif, hasPlaces, granted, peers.size, { page = Page.None }, { page = it }) { a ->
                            when (a) {
                                "files" -> ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                                "access" -> ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                                "alerts" -> notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                "places" -> placesLauncher.launch(Manifest.permission.ACCESS_MEDIA_LOCATION)
                            }
                        }
                        shownTab == Tab.Clipboard -> ClipboardTab(openSettings)
                        shownTab == Tab.MacDrop -> MacDropPage(openSettings)
                        else -> HomeTab(status, hasFiles, peers, adding, preview, { adding = it }, {
                            when (it) { Page.Clipboard -> tab = Tab.Clipboard; Page.MacDrop -> tab = Tab.MacDrop; else -> page = it }
                        }) { filesSkipped = false; skipped = emptySet() }
                    }
                }
                }
            }
            AnimatedVisibility(
                topLevel, Modifier.align(Alignment.BottomCenter),
                enter = slideInVertically(tween(260)) { it } + fadeIn(tween(200)), exit = slideOutVertically(tween(200)) { it } + fadeOut(tween(160)),
            ) { TabBar(tab) { tab = it; adding = false } }
            if (page == Page.Apps) Box(Modifier.align(Alignment.BottomCenter).padding(bottom = nav + 16.dp)) { AppsUndoBar() }
        }
    }
    LaunchedEffect(preview) {
        when (preview) {
            "notifications" -> page = Page.Notifications
            "apps" -> page = Page.Apps
            "clipboard" -> tab = Tab.Clipboard
            "macdrop" -> tab = Tab.MacDrop
            "files" -> page = Page.Files
            "settings" -> page = Page.Settings
            "paired-macs", "forget-dialog" -> page = Page.PairedMacs
            "background" -> page = Page.Background
            "scan" -> ctx.startActivity(Intent(ctx, ScanActivity::class.java))
        }
    }
}

private fun readSkipped(ctx: Context): Set<String> =
    ctx.getSharedPreferences("onboarding", Context.MODE_PRIVATE).getStringSet("skipped", emptySet())!!.toSet()

private fun saveSkipped(ctx: Context, s: Set<String>) =
    ctx.getSharedPreferences("onboarding", Context.MODE_PRIVATE).edit().putStringSet("skipped", s).apply()

private fun allowed(ctx: Context, permission: String) =
    ContextCompat.checkSelfPermission(ctx, permission) == PackageManager.PERMISSION_GRANTED

private fun notificationsAllowed(ctx: Context) = allowed(ctx, Manifest.permission.POST_NOTIFICATIONS)

// ---------------------------------------------------------------------------------------------
// Onboarding
// ---------------------------------------------------------------------------------------------

@Composable
private fun OnboardingPage(step: Step, index: Int, skip: () -> Unit, go: () -> Unit) {
    val (icon, title, points, note, cta) = when (step) {
        Step.Alerts -> Onboarding(
            Icons.Bell, "Know when macHand is on",
            listOf("One quiet notification while macHand runs", "Disconnect or turn off from it in one tap"),
            "Android asks once. Choose Allow.", "Allow",
        )
        Step.Files -> Onboarding(
            Icons.Folder, "Browse this phone from your Mac",
            listOf("Photos, videos, downloads and app media", "Only your paired Mac can see them", "Deleted files go to the phone’s trash first"),
            "Next, switch macHand on under “All files access”, then come back.", "Open settings",
        )
        Step.Access -> Onboarding(
            Icons.Bell, "See phone notifications on your Mac",
            listOf("Only from the apps you choose", "Encrypted, straight to your Mac, never the cloud"),
            "Next, switch macHand on and confirm Android’s warning.", "Open settings",
        )
        Step.Places -> Onboarding(
            Icons.Folder, "Show where photos were taken",
            listOf("Get Info on your Mac shows the place", "Locations go nowhere but your Mac"),
            "Android asks once. Choose Allow.", "Allow",
        )
    }
    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().padding(start = 28.dp, end = 28.dp, top = 40.dp, bottom = 120.dp),
            verticalArrangement = Arrangement.spacedBy(22.dp),
        ) {
            PagerDots(Step.entries.size, index)
            Box(Modifier.fillMaxWidth().padding(top = 34.dp).appear(0), contentAlignment = Alignment.Center) { if (index == 0) BrandMark(96.dp) else Tile(icon, 96.dp, 23.dp, 48.dp) }
            Text(title, Modifier.fillMaxWidth().appear(1), style = Type.Hero, color = Design.t.text, textAlign = TextAlign.Center)
            Box(Modifier.appear(2)) { Checklist(points) }
            InfoBanner(note, modifier = Modifier.appear(3))
        }
        Row(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().windowInsetsPadding(WindowInsets.navigationBars).padding(start = 28.dp, end = 28.dp, bottom = 36.dp),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
        ) {
            TextAction("Not now", color = Design.t.primary, onClick = skip)
            PrimaryButton(cta, Modifier, onClick = go)
        }
    }
}

/** The macHand mark (brand/mark.svg) on the opening pages: the home hero and the first setup step. */
@Composable
private fun BrandMark(size: androidx.compose.ui.unit.Dp, modifier: Modifier = Modifier) =
    Image(painterResource(R.drawable.ic_brand_mark), null, modifier.size(size))

private data class Onboarding(val icon: ImageVector, val title: String, val points: List<String>, val note: String, val cta: String)

// ---------------------------------------------------------------------------------------------
// Home
// ---------------------------------------------------------------------------------------------

@Composable
private fun HomeTab(
    status: ServerStatus, hasFiles: Boolean, peers: List<PairedPeer>, adding: Boolean, preview: String?,
    setAdding: (Boolean) -> Unit, open: (Page) -> Unit, retry: () -> Unit,
) {
    val ctx = LocalContext.current
    val connected by ServerState.connected.collectAsState()
    val realHere = peers.filter { it.fingerprint in connected }
    val here = if ((preview == "home-connected" || preview == "home-revoked") && realHere.isEmpty()) listOf(PairedPeer("preview", "MacBook", 0L)) else realHere
    val turnOff = { Prefs.setWanted(ctx, false); ServerService.stop(ctx) }
    val running = status.running || preview?.startsWith("home-") == true
    val paired = peers.isNotEmpty() || preview?.startsWith("home-") == true

    PageHeader("macHand", trailing = { SettingsGear { open(Page.Settings) } })
    when {
        !hasFiles -> {
            Glass {
                Text("Allow file access", style = Type.Title, color = Design.t.text)
                Text("Your Mac needs it to show this phone’s photos, videos and documents.", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp, bottom = 12.dp))
                PrimaryButton("Allow access") {
                    ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                }
            }
            TextAction("Show setup again", Modifier.fillMaxWidth().wrapContentWidth(), onClick = retry)
        }
        !running && !adding -> {
            Hero("macHand is off", "Turn it on so your Mac can find this phone.")
            PrimaryButton("Turn on") { Prefs.setWanted(ctx, true); ServerService.start(ctx) }
            if (status.error.isNotEmpty()) Text("Couldn’t turn on. Try again.", style = Type.Note, color = Design.t.secondary, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
        !paired || adding -> {
            ConnectMac(status, preview, cancel = if (adding) ({ setAdding(false) }) else null) { setAdding(false) }
        }
        here.isNotEmpty() -> {
            ConnectedCard(here.first().name, here.size, here.first().fingerprint, preview)
            TransfersCard(preview)
            FeatureRows(preview, open)
            BatteryCard(preview)
            Column(Modifier.padding(top = 4.dp)) { OutlinedButton("Disconnect") { ServerState.disconnectAll?.invoke() } }
        }
        else -> {
            Hero("Looking for ${peers.firstOrNull()?.name ?: "your Mac"}", "Open macHand on your Mac. It connects by itself on the same Wi-Fi.", searching = true)
            FeatureRows(preview, open)
            BatteryCard(preview)
            Column(Modifier.padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton("Turn off", onClick = turnOff)
            }
        }
    }
}

/** The connected features, one row each: what the two devices do together. */
@Composable
private fun FeatureRows(preview: String?, open: (Page) -> Unit) {
    SectionLabel("Together")
    NotificationsCard(preview) { open(Page.Notifications) }
    ClipboardCard(preview) { open(Page.Clipboard) }
    MacDropCard { open(Page.MacDrop) }
    FilesCard(preview) { open(Page.Files) }
}

@Composable
private fun FilesCard(preview: String?, open: () -> Unit) {
    val ctx = LocalContext.current
    var vols by remember { mutableStateOf(volumesOf(ctx)) }
    LaunchedWhileStarted { while (true) { vols = volumesOf(ctx); delay(5000) } }
    val used = vols.sumOf { it.third }
    val total = vols.sumOf { it.second }
    val sharing by FileSharing.enabled(ctx).collectAsState()
    Glass(onClick = open) {
        TileRow(
            Icons.Folder, "Files",
            if (!sharing) "Off · your Mac can’t see your files"
            else if (total > 0) "Browse from your Mac · ${gb(used)} of ${gb(total)} used" else "Browse from your Mac",
        ) { Glyph(Icons.ChevronRight, Pale, 20.dp) }
    }
}

/** The Files feature screen: storage, and the access and background settings that file browsing needs. */
@Composable
private fun FilesPage(hasFiles: Boolean, back: () -> Unit, open: (Page) -> Unit, grant: () -> Unit) {
    val ctx = LocalContext.current
    val sharing by FileSharing.enabled(ctx).collectAsState()
    PageHeader("Files", back)
    if (!hasFiles) {
        InfoBanner("Allow file access so your Mac can show this phone’s photos, videos and documents.", Icons.Info)
        PrimaryButton("Allow access", onClick = grant)
    }
    Glass {
        TileRow(
            Icons.Folder, "File sharing",
            if (sharing) "Your Mac can browse and open files" else "Off · your Mac can’t see your files",
        ) { Switch(sharing, { FileSharing.set(ctx, it) }) }
    }
    StorageCard()
    Text(
        "Deleting from your Mac moves files to this phone’s trash, so you can restore them.",
        style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(horizontal = 6.dp),
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Hero(title: String, text: String, searching: Boolean = false, chips: @Composable () -> Unit = {}) {
    Column(
        Modifier.fillMaxWidth().padding(top = 48.dp, bottom = 12.dp, start = 8.dp, end = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        if (searching) Radar(Design.t.primary, 104.dp) { BrandMark(104.dp) } else BrandMark(104.dp, Modifier.appear(0))
        Text(title, Modifier.appear(1), style = Type.Hero, color = Design.t.text, textAlign = TextAlign.Center)
        Text(text, Modifier.appear(2), style = Type.Body.copy(lineHeight = androidx.compose.ui.unit.TextUnit(21f, androidx.compose.ui.unit.TextUnitType.Sp)), color = Design.t.secondary, textAlign = TextAlign.Center)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(8.dp)) { chips() }
    }
}

@Composable
private fun ConnectedCard(name: String, count: Int, fingerprint: String, preview: String?) {
    val views by ServerState.views.collectAsState()
    val speed by ServerState.speed.collectAsState()
    val view = views[fingerprint]
    val line = if (preview == "home-connected" || preview == "home-revoked") "Wi-Fi · 42 MB/s · in DCIM / Camera" else listOfNotNull(
        if (view?.usb == true) "USB" else "Wi-Fi",
        if (speed >= 100_000) rate(speed) else null,
        view?.folder?.let { folderLabel(it) }?.let { "in $it" },
    ).joinToString(" · ")
    Glass {
        TileRow(Icons.Laptop, "Connected to $name", if (count > 1) "$line · and ${count - 1} more" else line) { LiveDot(Design.t.switchOn) }
    }
}

@Composable
private fun TransfersCard(preview: String?) {
    val real by ServerState.transfers.collectAsState()
    val list = real
    if (list.isEmpty() && preview != "home-connected") return
    val done = if (list.isEmpty()) 18_000_000L else list.sumOf { it.done }
    val total = if (list.isEmpty()) 48_000_000L else list.sumOf { it.total }
    val toPhone = list.isNotEmpty() && list.all { it.toPhone }
    val what = if (list.size <= 1) "1 file" else "${list.size} files"
    Glass {
        TileRow(
            Icons.Transfer, if (toPhone) "Receiving $what" else "Sending $what",
            "${mb(done)} of ${mb(total)}",
            tileColor = Design.Orange,
        )
        ProgressBar(if (total > 0) done.toFloat() / total else 0f, modifier = Modifier.padding(top = 10.dp))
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
    LaunchedWhileStarted { while (true) { vols = volumesOf(ctx); delay(5000) } }
    if (vols.isEmpty()) return
    Glass {
        Text("Storage", style = Type.Title, color = Design.t.text)
        vols.forEachIndexed { i, (label, total, used) ->
            Text("$label · ${gb(used)} of ${gb(total)} used", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = if (i == 0) 2.dp else 12.dp))
            ProgressBar(if (total > 0) used.toFloat() / total else 0f, if (i == 0) Design.t.primary else Design.StorageGreen, Modifier.padding(top = 10.dp))
        }
    }
}

private fun gb(bytes: Long) = "%.0f GB".format(bytes / 1e9)

// ---------------------------------------------------------------------------------------------
// Pairing (001): scan the code on the Mac's screen, or show one here for the Mac to paste.
// ---------------------------------------------------------------------------------------------

@Composable
private fun ConnectMac(status: ServerStatus, preview: String? = null, cancel: (() -> Unit)? = null, done: () -> Unit) {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    var scanned by remember { mutableStateOf<MacCode?>(if (preview == "pair-dialog") MacCode("a1b2c3d4e5f6a7b8", "000000", "MacBook") else null) }
    var waiting by remember { mutableStateOf<MacCode?>(null) }
    var problem by remember { mutableStateOf("") }
    var showing by remember { mutableStateOf(preview == "show-code") }
    val scanner = rememberLauncherForActivityResult(ScanContract()) { result ->
        if (ScanChoice.showCode) { ScanChoice.showCode = false; problem = ""; showing = true; return@rememberLauncherForActivityResult }
        val text = result.contents ?: return@rememberLauncherForActivityResult
        scanned = MacCode.parse(text)
        problem = if (scanned == null) "That’s not a macHand code. Scan the one on your Mac." else ""
    }

    // The Mac collects the pairing by itself; wait until it has, or the code is too old.
    LaunchedEffect(waiting) {
        val mac = waiting ?: return@LaunchedEffect
        while (pairing.expects(mac.fingerprint)) delay(500)
        if (pairing.peers().none { it.fingerprint == mac.fingerprint }) {
            problem = "${mac.name} didn’t connect. Put both on the same Wi-Fi and scan again."
        } else done()
        waiting = null
    }

    val mac = waiting
    if (mac != null) {
        Glass {
            Text("Connecting to ${mac.name}…", style = Type.Title, color = Design.t.text)
            Text("Keep macHand open on your Mac.", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp, bottom = 8.dp))
            TextAction("Cancel") { pairing.cancelPairing(); waiting = null }
        }
    } else if (!showing) {
        Hero("Pair your Mac", "Open macHand on your Mac and scan the code it shows.")
        if (problem.isNotEmpty()) Text(problem, style = Type.Note, color = Design.t.errFg, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.padding(top = 16.dp)) {
            PrimaryButton("Scan code", icon = Icons.Laptop) {
                problem = ""
                scanner.launch(
                    ScanOptions().setCaptureActivity(ScanActivity::class.java).setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                        .setBeepEnabled(false).setOrientationLocked(false),
                )
            }
            if (status.running) TonalButton("Show a code here instead") { problem = ""; showing = true }
            if (cancel != null) TextAction("Cancel", Modifier.fillMaxWidth().wrapContentWidth(), onClick = cancel)
        }
    }
    if (showing && status.running) ShowCode(status) { showing = false }

    scanned?.let { found ->
        // A QR code can come from anywhere: nothing is allowed until the owner says so.
        val fp = found.fingerprint.filter { it.isLetterOrDigit() }.take(12).uppercase().chunked(4).joinToString(" ")
        GlassDialog(
            onDismiss = { scanned = null },
            icon = Icons.Laptop, title = "Pair with “${found.name}”?",
            text = "It will see your files, the notifications you choose and your clipboard. Only pair a Mac you own.",
            pill = "Fingerprint · $fp",
            confirm = "Allow", dismiss = "Cancel",
            onConfirm = {
                pairing.expectScan(found)
                Prefs.setWanted(ctx, true)
                if (!status.running) ServerService.start(ctx)
                waiting = found
                scanned = null
            },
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

    Glass(shape = Design.ListCardShape) {
        Text("Enter this code on your Mac", style = Type.Title, color = Design.t.text)
        Text("On your Mac, choose Paste a code instead.", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp, bottom = 10.dp))
        val qr = remember(payload) { Pairing.qr(payload) }
        Image(
            qr.asImageBitmap(), "Code for your Mac",
            Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(12.dp)), filterQuality = FilterQuality.None,
        )
        Text(
            "Expires in %d:%02d".format(secondsLeft / 60, secondsLeft % 60), style = Type.Note, color = Design.t.secondary,
            textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
        )
        Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            TextAction(if (copied) "Copied" else "Copy code") { copy(ctx, payload); copied = true }
            TextAction("Cancel") { pairing.cancelPairing(); close() }
        }
    }
}

private fun copy(ctx: Context, text: String) {
    val clip = ClipData.newPlainText("macHand code", text)
    clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}

/** The sheet on the scanner board: tile, title, text, optional pill, then Cancel and the filled action. */
@Composable
private fun GlassDialog(
    onDismiss: () -> Unit, icon: ImageVector?, title: String, text: String, pill: String? = null,
    confirm: String, dismiss: String, onConfirm: () -> Unit, destructive: Boolean = false,
) {
    val t = Design.t
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        // The board's sheet is frosted over a blurred camera; without blur a near-opaque fill keeps the text readable.
        val fill = if (t.dark) Color(0xFF232327) else Color(0xF2FFFFFF)
        Column(
            Modifier.padding(horizontal = 28.dp).fillMaxWidth().clip(Design.SheetShape).background(fill)
                .padding(24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (icon != null) Tile(icon, 56.dp, 13.dp, 28.dp)
            Text(title, style = Type.DialogTitle, color = t.text, textAlign = TextAlign.Center)
            Text(text, style = Type.Body.copy(lineHeight = androidx.compose.ui.unit.TextUnit(20.3f, androidx.compose.ui.unit.TextUnitType.Sp)), color = t.secondary, textAlign = TextAlign.Center)
            if (pill != null) {
                Text(
                    pill, style = Type.Section, color = t.idleFg, textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(t.glassFill).padding(10.dp),
                )
            }
            Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
                TextAction(dismiss, onClick = onDismiss)
                if (destructive) {
                    Box(
                        Modifier.height(44.dp).clip(Design.ButtonShape).background(Color(0xFFD93025)).clickable(onClick = onConfirm).padding(horizontal = 20.dp),
                        contentAlignment = Alignment.Center,
                    ) { Text(confirm, style = Type.Title, color = Color.White) }
                } else PrimaryButton(confirm, Modifier, onClick = onConfirm)
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Paired Macs
// ---------------------------------------------------------------------------------------------

@Composable
private fun PairedMacsPage(peers: List<PairedPeer>, preview: String?, back: () -> Unit, pairAnother: () -> Unit) {
    val ctx = LocalContext.current
    val pairing = remember { Pairings.get(ctx) }
    val connected by ServerState.connected.collectAsState()
    var removing by remember { mutableStateOf<PairedPeer?>(if (preview == "forget-dialog") peers.firstOrNull() else null) }
    val date = remember { SimpleDateFormat("MMM d", Locale.getDefault()) }

    PageHeader("Paired Macs", back)
    peers.forEach { mac ->
        val on = mac.fingerprint in connected
        Glass(onClick = { removing = mac }) {
            TileRow(Icons.Laptop, mac.name, "Paired ${date.format(Date(mac.pairedAtMs))}") {
                Chip(if (on) "Connected" else "Not connected", if (on) ChipKind.Ok else ChipKind.Idle)
            }
        }
    }
    Text(
        "Tap a Mac to forget it. To use it again, pair it again.",
        style = Type.Note.copy(lineHeight = androidx.compose.ui.unit.TextUnit(17.5f, androidx.compose.ui.unit.TextUnitType.Sp)),
        color = Design.t.secondary, modifier = Modifier.padding(horizontal = 6.dp),
    )
    Column(Modifier.padding(top = 20.dp)) { PrimaryButton("Pair another Mac", icon = Icons.Laptop, onClick = pairAnother) }

    removing?.let { mac ->
        GlassDialog(
            onDismiss = { removing = null }, icon = null, title = "Forget ${mac.name}?",
            text = "It loses access to this phone until you pair it again.",
            confirm = "Forget", dismiss = "Cancel", destructive = true,
            onConfirm = { pairing.unpair(mac.fingerprint); removing = null },
        )
    }
}

// ---------------------------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------------------------

@Composable
private fun SettingsPage(
    hasFiles: Boolean, hasNotif: Boolean, hasPlaces: Boolean, access: Boolean, macs: Int,
    back: () -> Unit, open: (Page) -> Unit, act: (String) -> Unit,
) {
    PageHeader("Settings", back)
    SectionLabel("Connection")
    Glass(padding = 4.dp) {
        Column(Modifier.padding(horizontal = 12.dp)) {
            SettingsRow("Paired Macs", if (macs == 0) "None yet" else "$macs ${if (macs == 1) "Mac" else "Macs"}") { open(Page.PairedMacs) }
            SettingsRow("Stay connected", "When the screen is off") { open(Page.Background) }
        }
    }
    SectionLabel("Permissions")
    Glass(padding = 4.dp) {
        Column(Modifier.padding(horizontal = 12.dp)) {
            PermissionRow("Files", "Browse from your Mac", hasFiles) { act("files") }
            PermissionRow("Read notifications", "Notification sync", access) { act("access") }
            PermissionRow("Status notification", "Shows when macHand is on", hasNotif) { act("alerts") }
            if (hasFiles) PermissionRow("Photo locations", "Where a photo was taken", hasPlaces) { act("places") }
        }
    }
}

@Composable
private fun SettingsRow(title: String, sub: String?, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).height(50.dp).padding(vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.Row, color = Design.t.text)
            if (sub != null) Text(sub, style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 1.dp))
        }
        Glyph(Icons.ChevronRight, Pale, 20.dp)
    }
}

@Composable
private fun PermissionRow(title: String, sub: String, on: Boolean, grant: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(enabled = !on, onClick = grant).height(52.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.Body, color = Design.t.text)
            Text(sub, style = Type.Note, color = Design.t.secondary)
        }
        if (on) Chip("Allowed") else Text("Allow", style = Type.Title, color = Design.t.primary, modifier = Modifier.padding(4.dp))
    }
}

// ---------------------------------------------------------------------------------------------
// Keep running in the background
// ---------------------------------------------------------------------------------------------

@Composable
private fun BackgroundPage(back: () -> Unit) {
    val ctx = LocalContext.current
    val samsung = android.os.Build.MANUFACTURER.equals("samsung", ignoreCase = true)
    PageHeader("Stay connected", back)
    InfoBanner(
        if (samsung) "Samsung phones can pause macHand when the screen is off. Two settings keep it connected."
        else "Some phones pause apps when the screen is off. This setting keeps macHand connected.",
        Icons.Info,
    )
    StepCard(1, "Battery: Unrestricted", "Settings ▸ Apps ▸ macHand ▸ Battery ▸ Unrestricted.")
    if (samsung) StepCard(2, "Never sleeping apps", "Battery ▸ Background usage limits ▸ Never sleeping apps ▸ add macHand.")
    Column(Modifier.padding(top = 6.dp)) {
        TonalButton("Open app settings") {
            ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")))
        }
    }
}

@Composable
private fun StepCard(n: Int, title: String, text: String) = Glass(padding = 14.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        StepBadge(n)
        Column {
            Text(title, style = Type.Title, color = Design.t.text)
            Text(text, style = Type.Note.copy(lineHeight = androidx.compose.ui.unit.TextUnit(17.5f, androidx.compose.ui.unit.TextUnitType.Sp)), color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp))
        }
    }
}

/** Set by the scanner's "Enter code instead" so the result handler knows to show a code, not read one. */
object ScanChoice { @Volatile var showCode = false }
