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
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.machand.companion.ui.Backdrop
import app.machand.companion.ui.Checklist
import app.machand.companion.ui.Chip
import app.machand.companion.ui.ChipKind
import app.machand.companion.ui.Design
import app.machand.companion.ui.DialogSheet
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Glyph
import app.machand.companion.ui.HeroCard
import app.machand.companion.ui.HeroChip
import app.machand.companion.ui.Icons
import app.machand.companion.ui.InfoBanner
import app.machand.companion.ui.ListDivider
import app.machand.companion.ui.ListRow
import app.machand.companion.ui.LiveDot
import app.machand.companion.ui.LocalStagger
import app.machand.companion.ui.MachandTheme
import app.machand.companion.ui.OutlinedButton
import app.machand.companion.ui.PageHeader
import app.machand.companion.ui.PillLabel
import app.machand.companion.ui.PrimaryButton
import app.machand.companion.ui.ProgressBar
import app.machand.companion.ui.SecondaryButton
import app.machand.companion.ui.SectionLabel
import app.machand.companion.ui.SettingsGear
import app.machand.companion.ui.Stagger
import app.machand.companion.ui.StepBadge
import app.machand.companion.ui.StepLine
import app.machand.companion.ui.Switch
import app.machand.companion.ui.Tab
import app.machand.companion.ui.TabBar
import app.machand.companion.ui.TabBarClearance
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.Tile
import app.machand.companion.ui.TileRow
import app.machand.companion.ui.Type
import app.machand.companion.ui.appear
import app.machand.companion.ui.tileIcon
import app.machand.server.MacCode
import app.machand.server.PairedPeer
import app.machand.server.PairingManager
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Calendar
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

/**
 * Pushed pages. [Notifications], [Clipboard] and [MacDrop] are not pages: Home and Settings ask for them and the
 * Alerts, Clipboard or Drop tab opens instead.
 */
private enum class Page { None, PairedMacs, Background, Notifications, Clipboard, MacDrop, Files, Settings }

/** How far a page is pushed from the tabs: deeper slides in from the right, shallower from the left, tabs cross-fade. */
private val Page.depth get() = when (this) { Page.None, Page.Clipboard, Page.MacDrop, Page.Notifications -> 0; Page.PairedMacs, Page.Background -> 2; else -> 1 }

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

    /** Pages that are really tabs switch the tab; the rest are pushed. */
    fun go(p: Page) {
        when (p) {
            Page.Clipboard -> { tab = Tab.Clipboard; page = Page.None }
            Page.MacDrop -> { tab = Tab.MacDrop; page = Page.None }
            Page.Notifications -> { tab = Tab.Alerts; page = Page.None }
            else -> page = p
        }
    }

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
        BackHandler(enabled = page != Page.None) { page = when (page) { Page.PairedMacs, Page.Background -> Page.Settings; else -> Page.None } }
        BackHandler(enabled = page == Page.None && (tab != Tab.Home || adding)) { tab = Tab.Home; adding = false }
        val nav = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
        val openSettings = { page = Page.Settings }
        Box(Modifier.fillMaxSize()) {
            AnimatedContent(tab to page, transitionSpec = { screenMotion(initialState, targetState) }, label = "screen") { (shownTab, shownPage) ->
                val shownTop = shownPage == Page.None
                CompositionLocalProvider(LocalStagger provides remember { Stagger() }) {
                Column(
                    Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().padding(horizontal = 18.dp)
                        .padding(bottom = if (shownTop) nav + TabBarClearance + 16.dp else nav + 24.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    when {
                        shownPage == Page.PairedMacs -> PairedMacsPage(peers, preview, { page = Page.Settings }) { page = Page.None; tab = Tab.Home; adding = true }
                        shownPage == Page.Background -> BackgroundPage { page = Page.Settings }
                        shownPage == Page.Files -> FilesPage(hasFiles, { page = Page.None }) {
                            ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                        }
                        shownPage == Page.Settings -> SettingsPage(hasFiles, hasNotif, hasPlaces, granted, peers, { page = Page.None }, { go(it) }) { a ->
                            when (a) {
                                "files" -> ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                                "access" -> ctx.startActivity(NotificationHub.accessSettingsIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                                "alerts" -> notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                "places" -> placesLauncher.launch(Manifest.permission.ACCESS_MEDIA_LOCATION)
                            }
                        }
                        shownTab == Tab.Alerts -> AlertsTab(preview, openSettings)
                        shownTab == Tab.Clipboard -> ClipboardTab(openSettings)
                        shownTab == Tab.MacDrop -> MacDropPage(openSettings)
                        else -> HomeTab(status, hasFiles, peers, adding, preview, { adding = it }, { go(it) }) { filesSkipped = false; skipped = emptySet() }
                    }
                }
                }
            }
            AnimatedVisibility(
                topLevel, Modifier.align(Alignment.BottomCenter),
                enter = slideInVertically(tween(260)) { it } + fadeIn(tween(200)), exit = slideOutVertically(tween(200)) { it } + fadeOut(tween(160)),
            ) { TabBar(tab) { tab = it; adding = false } }
            if (topLevel && tab == Tab.Alerts) Box(Modifier.align(Alignment.BottomCenter).padding(bottom = nav + TabBarClearance + 8.dp)) { AppsUndoBar() }
        }
    }
    LaunchedEffect(preview) {
        when (preview) {
            "notifications", "apps" -> tab = Tab.Alerts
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
// Brand header: the mark on its tile and the name, as on the Pair board.
// ---------------------------------------------------------------------------------------------

/** The macHand mark (brand/mark.svg) on its own: the first setup step. */
@Composable
private fun BrandMark(size: Dp, modifier: Modifier = Modifier) =
    Image(painterResource(R.drawable.ic_brand_mark), null, modifier.size(size))

/** The mark on its tile: cream in light, forest in dark (brand/icon.svg and its dark variant). */
@Composable
private fun BrandTile(size: Dp) {
    val bg = if (Design.t.dark) Color(0xFF1B4A3B) else Design.Cream
    Box(Modifier.size(size).clip(RoundedCornerShape(size * .22f)).background(bg), contentAlignment = Alignment.Center) { BrandMark(size * .86f) }
}

@Composable
private fun BrandHeader(trailing: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(top = 14.dp, start = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        BrandTile(40.dp)
        Text("macHand", Modifier.weight(1f), style = Type.HeroName.copy(fontSize = 19.sp), color = Design.t.text)
        trailing()
    }
}

// ---------------------------------------------------------------------------------------------
// Onboarding
// ---------------------------------------------------------------------------------------------

@Composable
private fun OnboardingPage(step: Step, index: Int, skip: () -> Unit, go: () -> Unit) {
    val (icon, color, title, points, note, cta) = when (step) {
        Step.Alerts -> Onboarding(
            Icons.Bell, Design.Amber, "Know when macHand is on",
            listOf("One quiet notification while macHand runs", "Disconnect or turn off from it in one tap"),
            "Android asks once. Choose Allow.", "Allow",
        )
        Step.Files -> Onboarding(
            Icons.Folder, Design.SoftMint, "Browse this phone from your Mac",
            listOf("Photos, videos, downloads and app media", "Only your paired Mac can see them", "Deleted files go to the phone’s trash first"),
            "Next, switch macHand on under “All files access”, then come back.", "Open settings",
        )
        Step.Access -> Onboarding(
            Icons.Bell, Design.Amber, "See phone notifications on your Mac",
            listOf("Only from the apps you choose", "Encrypted, straight to your Mac, never the cloud"),
            "Next, switch macHand on and confirm Android’s warning.", "Open settings",
        )
        Step.Places -> Onboarding(
            Icons.MapPin, Design.Coral, "Show where photos were taken",
            listOf("Get Info on your Mac shows the place", "Locations go nowhere but your Mac"),
            "Android asks once. Choose Allow.", "Allow",
        )
    }
    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().verticalScroll(rememberScrollState()).statusBarsPadding().padding(start = 22.dp, end = 22.dp, bottom = 120.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            BrandHeader { PillLabel("Step ${index + 1} of ${Step.entries.size}") }
            Box(Modifier.padding(top = 18.dp, start = 4.dp).appear(0)) { if (index == 0) BrandMark(96.dp) else Tile(icon, 88.dp, color = color) }
            Text(title, Modifier.padding(horizontal = 4.dp).appear(1), style = Type.Hero, color = Design.t.text)
            Box(Modifier.padding(horizontal = 4.dp).appear(2)) { Checklist(points) }
            InfoBanner(note, Icons.Info, modifier = Modifier.appear(3))
        }
        Row(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().windowInsetsPadding(WindowInsets.navigationBars).padding(start = 22.dp, end = 22.dp, bottom = 32.dp),
            horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
        ) {
            TextAction("Not now", color = Design.t.secondary, onClick = skip)
            PrimaryButton(cta, Modifier, onClick = go)
        }
    }
}

private data class Onboarding(val icon: ImageVector, val color: Color, val title: String, val points: List<String>, val note: String, val cta: String)

// ---------------------------------------------------------------------------------------------
// Home
// ---------------------------------------------------------------------------------------------

private fun greeting(): String = when (Calendar.getInstance().get(Calendar.HOUR_OF_DAY)) {
    in 5..11 -> "Good morning"
    in 12..17 -> "Good afternoon"
    else -> "Good evening"
}

@Composable
private fun HomeHeader(peers: Int, openSettings: () -> Unit) {
    PageHeader(
        greeting(),
        subtitle = when (peers) { 0 -> "Not paired yet"; 1 -> "Paired with 1 Mac"; else -> "Paired with $peers Macs" },
        trailing = { SettingsGear(openSettings) },
    )
}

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
    val shownPeers = if (peers.isEmpty() && paired) 1 else peers.size
    val openSettings = { open(Page.Settings) }

    when {
        !hasFiles -> {
            HomeHeader(shownPeers, openSettings)
            Glass {
                TileRow(Icons.Folder, "Allow file access", "Your Mac needs it to show this phone’s photos, videos and documents.", tileColor = Design.SoftMint)
                PrimaryButton("Allow access", Modifier.fillMaxWidth().padding(top = 14.dp)) {
                    ctx.startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:${ctx.packageName}")))
                }
            }
            TextAction("Show setup again", Modifier.fillMaxWidth().wrapContentWidth(), onClick = retry)
        }
        !running && !adding -> {
            HomeHeader(shownPeers, openSettings)
            StateHero("macHand is off", "Turn it on so your Mac can find this phone.", live = false)
            PrimaryButton("Turn on") { Prefs.setWanted(ctx, true); ServerService.start(ctx) }
            if (status.error.isNotEmpty()) Text("Couldn’t turn on. Try again.", style = Type.Note, color = Design.t.secondary, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
        }
        !paired || adding -> {
            ConnectMac(status, preview, cancel = if (adding) ({ setAdding(false) }) else null, openSettings = openSettings) { setAdding(false) }
        }
        here.isNotEmpty() -> {
            HomeHeader(shownPeers, openSettings)
            ConnectedHero(here.first().name, here.size, here.first().fingerprint, preview)
            TransfersCard(preview)
            NotificationsAccessAlert(preview)
            FeatureTiles(preview, open)
            BatteryCard(preview)
            RecentActivity(open)
            Column(Modifier.padding(top = 4.dp)) { OutlinedButton("Disconnect") { ServerState.disconnectAll?.invoke() } }
        }
        else -> {
            HomeHeader(shownPeers, openSettings)
            StateHero("Looking for ${peers.firstOrNull()?.name ?: "your Mac"}", "Open macHand on your Mac. It connects by itself on the same Wi-Fi.", live = true)
            NotificationsAccessAlert(preview)
            FeatureTiles(preview, open)
            BatteryCard(preview)
            RecentActivity(open)
            Column(Modifier.padding(top = 4.dp)) { OutlinedButton("Turn off", onClick = turnOff) }
        }
    }
}

/** The four connected features as equal tiles, two by two: a switch or chevron, and one live status line. */
@Composable
private fun FeatureTiles(preview: String?, open: (Page) -> Unit) {
    SectionLabel("Connected features")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        FilesTile(Modifier.weight(1f)) { open(Page.Files) }
        NotificationsTile(preview, Modifier.weight(1f)) { open(Page.Notifications) }
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        ClipboardTile(preview, Modifier.weight(1f)) { open(Page.Clipboard) }
        MacDropTile(Modifier.weight(1f)) { open(Page.MacDrop) }
    }
}

@Composable
private fun FilesTile(modifier: Modifier, open: () -> Unit) {
    val ctx = LocalContext.current
    var vols by remember { mutableStateOf(volumesOf(ctx)) }
    LaunchedWhileStarted { while (true) { vols = volumesOf(ctx); delay(5000) } }
    val used = vols.sumOf { it.third }
    val total = vols.sumOf { it.second }
    val sharing by FileSharing.enabled(ctx).collectAsState()
    app.machand.companion.ui.FeatureTile(
        Icons.Folder, Design.SoftMint, "Files",
        if (!sharing) "Off" else if (total > 0) "${gb(used)} of ${gb(total)} used" else "Browse from your Mac",
        modifier, onClick = open,
    )
}

/** The hero for the states without a connected Mac: off, or looking for it. */
@Composable
private fun StateHero(title: String, text: String, live: Boolean) {
    val t = Design.t
    HeroCard {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Tile(Icons.Laptop, 46.dp, 12.dp, 23.dp, color = Design.Amber)
            Column(Modifier.weight(1f)) {
                Text(title, style = Type.HeroName, color = t.heroText, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Row(Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.Top) {
                    if (live) Box(Modifier.padding(top = 1.dp)) { LiveDot(Design.Amber, 7.dp) }
                    Text(text, style = Type.Note.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium), color = t.heroSub)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ConnectedHero(name: String, count: Int, fingerprint: String, preview: String?) {
    val ctx = LocalContext.current
    val t = Design.t
    val views by ServerState.views.collectAsState()
    val speed by ServerState.speed.collectAsState()
    val sharing by FileSharing.enabled(ctx).collectAsState()
    val mirror by NotificationHub.mirrorEnabled.collectAsState()
    val granted by NotificationHub.granted.collectAsState()
    val apply by ClipboardHub.applyFromMac.collectAsState()
    val view = views[fingerprint]
    val line = if (preview == "home-connected" || preview == "home-revoked") "Wi-Fi · 42 MB/s · in DCIM / Camera" else listOfNotNull(
        if (view?.usb == true) "USB" else "Wi-Fi",
        if (speed >= 100_000) rate(speed) else null,
        view?.folder?.let { folderLabel(it) }?.let { "in $it" },
    ).joinToString(" · ")
    HeroCard {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Tile(Icons.Laptop, 46.dp, 12.dp, 23.dp, color = Design.Amber)
            Column(Modifier.weight(1f)) {
                Text(name, style = Type.HeroName, color = t.heroText, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(Modifier.padding(top = 5.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(Design.Mint))
                    Text(
                        "Connected · $line" + if (count > 1) " · and ${count - 1} more" else "",
                        style = Type.Note.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium), color = t.heroSub,
                        maxLines = 2, overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        val chips = listOfNotNull(
            if (sharing) "Files ready" to Icons.Folder else null,
            if (mirror && (granted || preview == "home-connected")) "Alerts on" to Icons.Bell else null,
            if (apply) "Clipboard live" to Icons.Clipboard else null,
        )
        if (chips.isNotEmpty()) {
            FlowRow(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                chips.forEach { (text, icon) -> HeroChip(text, icon) }
            }
        }
    }
}

/** What moved lately, clipboard and macDrop together, newest first. Names and times only. */
@Composable
private fun RecentActivity(open: (Page) -> Unit) {
    val ctx = LocalContext.current
    remember { MacDrop.init(ctx) }
    val clips by ClipboardHub.recent.collectAsState()
    val drops by MacDrop.history.collectAsState()
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedWhileStarted { while (true) { now = System.currentTimeMillis(); delay(30_000) } }
    val items = (
        clips.map { c ->
            val what = if (c.link) "Link" else if (c.kind == app.andmac.proto.ClipKind.CLIP_KIND_IMAGE) "Image" else "Clipboard"
            RecentItem(Icons.Clipboard, Design.Mint, if (c.fromMac) "$what from Mac" else "$what sent to Mac", c.atMs, Page.Clipboard)
        } + drops.map { e -> RecentItem(Icons.Send, Design.Coral, describeDrop(e), e.atMs, Page.MacDrop) }
        ).sortedByDescending { it.atMs }.take(3)
    if (items.isEmpty()) return
    SectionLabel("Recent")
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 2.dp)) {
            items.forEachIndexed { i, item ->
                if (i > 0) ListDivider()
                ListRow(item.icon, item.title, homeAgo(now - item.atMs), tileColor = item.color, onClick = { open(item.page) }) {
                    Glyph(Icons.ChevronRight, Design.t.muted, 16.dp)
                }
            }
        }
    }
}

private class RecentItem(val icon: ImageVector, val color: Color, val title: String, val atMs: Long, val page: Page)

private fun homeAgo(ms: Long): String = when {
    ms < 60_000 -> "Just now"
    ms < 3_600_000 -> "${ms / 60_000} min ago"
    ms < 86_400_000 -> "${ms / 3_600_000} h ago"
    else -> "${ms / 86_400_000} d ago"
}

/** The Files feature screen: storage, and the access and background settings that file browsing needs. */
@Composable
private fun FilesPage(hasFiles: Boolean, back: () -> Unit, grant: () -> Unit) {
    val ctx = LocalContext.current
    val sharing by FileSharing.enabled(ctx).collectAsState()
    PageHeader("Files", back)
    if (!hasFiles) {
        InfoBanner("Allow file access so your Mac can show this phone’s photos, videos and documents.", Icons.Info, tone = app.machand.companion.ui.Tone.Warn)
        PrimaryButton("Allow access", onClick = grant)
    }
    Glass {
        TileRow(
            Icons.Folder, "File sharing",
            if (sharing) "Your Mac can browse and open files" else "Off · your Mac can’t see your files", tileColor = Design.SoftMint,
        ) { Switch(sharing, { FileSharing.set(ctx, it) }) }
    }
    StorageCard()
    Text(
        "Deleting from your Mac moves files to this phone’s trash, so you can restore them.",
        style = Type.Note, color = Design.t.muted, modifier = Modifier.padding(horizontal = 6.dp),
    )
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
            tileColor = Design.Amber,
        )
        ProgressBar(if (total > 0) done.toFloat() / total else 0f, modifier = Modifier.padding(top = 12.dp))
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
        Text("Storage", style = Type.CardTitle, color = Design.t.text)
        vols.forEachIndexed { i, (label, total, used) ->
            Text("$label · ${gb(used)} of ${gb(total)} used", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = if (i == 0) 4.dp else 14.dp))
            ProgressBar(if (total > 0) used.toFloat() / total else 0f, if (i == 0) Design.t.switchOn else Design.Amber, Modifier.padding(top = 8.dp))
        }
    }
}

private fun gb(bytes: Long) = "%.0f GB".format(bytes / 1e9)

// ---------------------------------------------------------------------------------------------
// Pairing (001): scan the code on the Mac's screen, or show one here for the Mac to paste.
// ---------------------------------------------------------------------------------------------

@Composable
private fun ConnectMac(status: ServerStatus, preview: String? = null, cancel: (() -> Unit)? = null, openSettings: () -> Unit, done: () -> Unit) {
    val ctx = LocalContext.current
    val t = Design.t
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

    BrandHeader { SettingsGear(openSettings) }
    val mac = waiting
    if (mac != null) {
        Glass(Modifier.padding(top = 18.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                LiveDot(t.switchOn)
                Column(Modifier.weight(1f)) {
                    Text("Connecting to ${mac.name}…", style = Type.CardTitle, color = t.text)
                    Text("Keep macHand open on your Mac.", style = Type.Note, color = t.secondary, modifier = Modifier.padding(top = 2.dp))
                }
            }
            TextAction("Cancel", Modifier.padding(top = 6.dp)) { pairing.cancelPairing(); waiting = null }
        }
    } else if (!showing) {
        Text("Pair with your Mac", Modifier.padding(top = 18.dp, start = 4.dp, end = 4.dp).appear(0), style = Type.Hero, color = t.text)
        Text(
            "One scan. After that, macHand reconnects by itself.", Modifier.padding(horizontal = 4.dp).appear(1),
            style = Type.Body.copy(fontSize = 14.5.sp), color = t.secondary,
        )
        Box(Modifier.fillMaxWidth().padding(top = 8.dp).appear(2), contentAlignment = Alignment.Center) { ScanArt() }
        Column(Modifier.padding(horizontal = 4.dp, vertical = 4.dp).appear(3)) {
            StepLine(1, "Open macHand on your Mac")
            StepLine(2, "Keep both on the same Wi-Fi")
            StepLine(3, "Tap Scan code and point it at the code")
        }
        if (problem.isNotEmpty()) Text(problem, style = Type.Note, color = t.errFg, modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp))
        Row(Modifier.fillMaxWidth().appear(4), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            PrimaryButton("Scan code", if (status.running) Modifier.weight(1.15f) else Modifier.fillMaxWidth(), icon = Icons.Qr) {
                problem = ""
                scanner.launch(
                    ScanOptions().setCaptureActivity(ScanActivity::class.java).setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                        .setBeepEnabled(false).setOrientationLocked(false),
                )
            }
            if (status.running) SecondaryButton("Show a code", Modifier.weight(1f).padding(bottom = 3.dp)) { problem = ""; showing = true }
        }
        if (cancel != null) TextAction("Cancel", Modifier.fillMaxWidth().wrapContentWidth(), onClick = cancel)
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

/** The scanner board's art: a forest square with amber corner brackets, a mint scan line and a code glyph. */
@Composable
private fun ScanArt() {
    val t = Design.t
    val shape = RoundedCornerShape(30.dp)
    Box(
        Modifier.size(232.dp).shadow(14.dp, shape, clip = false, ambientColor = t.glassShadow, spotColor = t.glassShadow).clip(shape).background(t.scanFill)
            .drawBehind {
                val sw = 4.dp.toPx()
                val m = 12.dp.toPx() + sw / 2
                val l = 34.dp.toPx()
                val r = 14.dp.toPx()
                val w = size.width
                val h = size.height
                val corners = Path().apply {
                    moveTo(m, m + l); lineTo(m, m + r); quadraticBezierTo(m, m, m + r, m); lineTo(m + l, m)
                    moveTo(w - m - l, m); lineTo(w - m - r, m); quadraticBezierTo(w - m, m, w - m, m + r); lineTo(w - m, m + l)
                    moveTo(w - m, h - m - l); lineTo(w - m, h - m - r); quadraticBezierTo(w - m, h - m, w - m - r, h - m); lineTo(w - m - l, h - m)
                    moveTo(m + l, h - m); lineTo(m + r, h - m); quadraticBezierTo(m, h - m, m, h - m - r); lineTo(m, h - m - l)
                }
                drawPath(corners, Design.Amber, style = Stroke(width = sw, cap = StrokeCap.Round))
                val inset = 14.dp.toPx()
                val line = 3.dp.toPx()
                drawRoundRect(
                    Brush.horizontalGradient(listOf(Design.Mint.copy(alpha = 0f), Design.Mint, Design.Mint.copy(alpha = 0f)), startX = inset, endX = w - inset),
                    topLeft = Offset(inset, h / 2 - line / 2), size = Size(w - 2 * inset, line), cornerRadius = CornerRadius(line / 2),
                )
            },
        contentAlignment = Alignment.Center,
    ) { Glyph(Icons.Qr, Design.Cream.copy(alpha = .9f), 116.dp) }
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

    Glass(Modifier.padding(top = 18.dp), shape = Design.ListCardShape, padding = 18.dp) {
        Text("Enter this code on your Mac", style = Type.CardTitle, color = Design.t.text)
        Text("On your Mac, choose Paste a code instead.", style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp, bottom = 12.dp))
        val qr = remember(payload) { Pairing.qr(payload) }
        // The code stays black on white: scanners need the contrast and the quiet zone.
        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Color.White).padding(10.dp)) {
            Image(
                qr.asImageBitmap(), "Code for your Mac",
                Modifier.fillMaxWidth().aspectRatio(1f), filterQuality = FilterQuality.None,
            )
        }
        Text(
            "Expires in %d:%02d".format(secondsLeft / 60, secondsLeft % 60), style = Type.Note, color = Design.t.muted,
            textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
        )
        Row(Modifier.fillMaxWidth().padding(top = 4.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            TextAction(if (copied) "Copied" else "Copy code") { copy(ctx, payload); copied = true }
            TextAction("Cancel", color = Design.t.secondary) { pairing.cancelPairing(); close() }
        }
    }
}

private fun copy(ctx: Context, text: String) {
    val clip = ClipData.newPlainText("macHand code", text)
    clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
    ctx.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}

/** The confirm sheet: tile, title, text, optional pill, then Cancel and the filled action. */
@Composable
private fun GlassDialog(
    onDismiss: () -> Unit, icon: ImageVector?, title: String, text: String, pill: String? = null,
    confirm: String, dismiss: String, onConfirm: () -> Unit, destructive: Boolean = false,
) {
    val t = Design.t
    DialogSheet(onDismiss) {
        if (icon != null) Tile(icon, 56.dp, 15.dp, 28.dp)
        Text(title, style = Type.DialogTitle, color = t.text, textAlign = TextAlign.Center)
        Text(text, style = Type.Body, color = t.secondary, textAlign = TextAlign.Center)
        if (pill != null) {
            Text(
                pill, style = Type.Chip, color = t.secondary, textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(t.chip).padding(10.dp),
            )
        }
        Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically) {
            TextAction(dismiss, color = t.secondary, onClick = onDismiss)
            if (destructive) {
                Box(
                    Modifier.height(48.dp).clip(Design.ButtonShape).background(Design.Coral).clickable(onClick = onConfirm).padding(horizontal = 20.dp),
                    contentAlignment = Alignment.Center,
                ) { Text(confirm, style = Type.Button, color = tileIcon(Design.Coral)) }
            } else PrimaryButton(confirm, Modifier, onClick = onConfirm)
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
            TileRow(Icons.Laptop, mac.name, "Paired ${date.format(Date(mac.pairedAtMs))} · ${shortFingerprint(mac.fingerprint)}") {
                Chip(if (on) "Connected" else "Not connected", if (on) ChipKind.Ok else ChipKind.Idle)
            }
        }
    }
    Text(
        "Tap a Mac to forget it. To use it again, pair it again.",
        style = Type.Note, color = Design.t.muted, modifier = Modifier.padding(horizontal = 6.dp),
    )
    Column(Modifier.padding(top = 16.dp)) { PrimaryButton("Pair another Mac", icon = Icons.Laptop, onClick = pairAnother) }

    removing?.let { mac ->
        GlassDialog(
            onDismiss = { removing = null }, icon = null, title = "Forget ${mac.name}?",
            text = "It loses access to this phone until you pair it again.",
            confirm = "Forget", dismiss = "Cancel", destructive = true,
            onConfirm = { pairing.unpair(mac.fingerprint); removing = null },
        )
    }
}

/** 4F:A1:9C: the first bytes of a Mac's fingerprint, enough to tell two Macs apart. */
private fun shortFingerprint(fp: String) = fp.filter { it.isLetterOrDigit() }.take(6).uppercase().chunked(2).joinToString(":")

// ---------------------------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------------------------

@Composable
private fun SettingsPage(
    hasFiles: Boolean, hasNotif: Boolean, hasPlaces: Boolean, access: Boolean, peers: List<PairedPeer>,
    back: () -> Unit, open: (Page) -> Unit, act: (String) -> Unit,
) {
    val ctx = LocalContext.current
    val t = Design.t
    val connected by ServerState.connected.collectAsState()
    val sharing by FileSharing.enabled(ctx).collectAsState()
    val mirror by NotificationHub.mirrorEnabled.collectAsState()
    val rules by NotificationHub.rules.collectAsState()
    val apply by ClipboardHub.applyFromMac.collectAsState()
    var apps by remember { mutableStateOf<Int?>(null) }
    LaunchedEffect(rules) { apps = withContext(Dispatchers.IO) { runCatching { NotificationHub.apps().apps.count { it.enabled } }.getOrNull() } }

    PageHeader("Settings", close = back)

    // The paired Mac: the connected one first.
    val mac = peers.firstOrNull { it.fingerprint in connected } ?: peers.firstOrNull()
    Glass(Modifier.padding(top = 4.dp), onClick = { open(Page.PairedMacs) }) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Tile(Icons.Laptop, 48.dp, 13.dp, 24.dp)
            Column(Modifier.weight(1f)) {
                Text(mac?.name ?: "No Mac paired yet", style = Type.CardTitle, color = t.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Row(Modifier.padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (mac != null) {
                        val on = mac.fingerprint in connected
                        Box(Modifier.size(8.dp).clip(CircleShape).background(if (on) t.switchOn else t.muted))
                        Text("${if (on) "Connected" else "Not connected"} · fingerprint ${shortFingerprint(mac.fingerprint)}", style = Type.Note.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium), color = t.secondary)
                    } else Text("Pair one from Home", style = Type.Note, color = t.secondary)
                }
            }
            Glyph(Icons.ChevronRight, t.muted, 18.dp)
        }
    }

    SectionLabel("Features")
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            ListRow(Icons.Folder, "File access", if (sharing) "Your Mac can browse files" else "Off", tileColor = Design.SoftMint) {
                Switch(sharing, { FileSharing.set(ctx, it) }, compact = true)
            }
            ListDivider()
            ListRow(
                Icons.Bell, "Notification sync",
                when { !access -> "Needs notification access"; !mirror -> "Off"; else -> apps?.let { if (it == 1) "1 app chosen" else "$it apps chosen" } ?: "On" },
                tileColor = Design.Amber, subtitleColor = if (!access) t.accent else t.muted,
                onClick = { open(Page.Notifications) },
            ) { Switch(mirror, { NotificationHub.setMirrorEnabled(it) }, enabled = access, compact = true) }
            ListDivider()
            ListRow(Icons.Clipboard, "Clipboard", if (apply) "Mac to phone automatic" else "Off", tileColor = Design.Mint, onClick = { open(Page.Clipboard) }) {
                Switch(apply, { ClipboardHub.setApplyFromMac(it) }, compact = true)
            }
            ListDivider()
            ListRow(Icons.Send, "macDrop", "Share to and from your Mac", tileColor = Design.Coral, onClick = { open(Page.MacDrop) }) {
                Glyph(Icons.ChevronRight, t.muted, 18.dp)
            }
        }
    }

    SectionLabel("Connection")
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            ListRow(Icons.Bolt, "Stay connected", "When the screen is off", tileColor = Design.SoftAmber, onClick = { open(Page.Background) }) {
                Glyph(Icons.ChevronRight, t.muted, 18.dp)
            }
            ListDivider()
            ListRow(
                Icons.Shield, "Paired Macs", if (peers.isEmpty()) "None yet" else "${peers.size} trusted",
                tileColor = Design.Mint, onClick = { open(Page.PairedMacs) },
            ) { Glyph(Icons.ChevronRight, t.muted, 18.dp) }
        }
    }

    SectionLabel("Permissions")
    Glass(padding = 0.dp) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            PermissionRow("Files", "Browse from your Mac", hasFiles) { act("files") }
            ListDivider()
            PermissionRow("Read notifications", "Notification sync", access) { act("access") }
            ListDivider()
            PermissionRow("Status notification", "Shows when macHand is on", hasNotif) { act("alerts") }
            if (hasFiles) {
                ListDivider()
                PermissionRow("Photo locations", "Where a photo was taken", hasPlaces) { act("places") }
            }
        }
    }
}

@Composable
private fun PermissionRow(title: String, sub: String, on: Boolean, grant: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(enabled = !on, onClick = grant).padding(vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.Row, color = Design.t.text)
            Text(sub, style = Type.Note, color = Design.t.muted, modifier = Modifier.padding(top = 2.dp))
        }
        if (on) Chip("Allowed", icon = Icons.Check) else Text("Allow", style = Type.Filter, color = Design.t.accent, modifier = Modifier.padding(4.dp))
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
        PrimaryButton("Open app settings") {
            ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")))
        }
    }
}

@Composable
private fun StepCard(n: Int, title: String, text: String) = Glass(padding = 14.dp) {
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        StepBadge(n)
        Column {
            Text(title, style = Type.CardTitle, color = Design.t.text)
            Text(text, style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp))
        }
    }
}

/** Set by the scanner's "Enter code instead" so the result handler knows to show a code, not read one. */
object ScanChoice { @Volatile var showCode = false }
