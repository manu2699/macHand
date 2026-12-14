package app.machand.companion

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import app.machand.companion.ui.Icons
import app.machand.companion.ui.SquareIconButton
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.Tile
import app.machand.companion.ui.Type

fun ignoringBatteryOptimizations(context: Context): Boolean =
    context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)

private fun isSamsung() = android.os.Build.MANUFACTURER.equals("samsung", ignoreCase = true)

private const val TIPS = "tips"
private const val BATTERY_DISMISSED = "battery_dismissed"

/**
 * Home: MacHands runs all day (008), and a phone's battery manager can stop it. A slim banner until the app is exempt,
 * with one text button and a close; Settings > Stay connected keeps the full steps. The system dialog is the owner's
 * step; the app cannot grant it.
 */
@Composable
internal fun BatteryCard(preview: String? = null) {
    val ctx = LocalContext.current
    val t = Design.t
    var exempt by remember { mutableStateOf(ignoringBatteryOptimizations(ctx)) }
    var dismissed by remember { mutableStateOf(ctx.getSharedPreferences(TIPS, Context.MODE_PRIVATE).getBoolean(BATTERY_DISMISSED, false)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { exempt = ignoringBatteryOptimizations(ctx) }
    if ((exempt || dismissed) && preview != "home-battery") return
    Glass(padding = 12.dp) {
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Tile(Icons.Bolt, 36.dp, 10.dp, 18.dp, color = Design.SoftAmber)
            Column(Modifier.weight(1f)) {
                Text("Keep MacHands running with the screen off", style = Type.Subtitle, color = t.text)
                Text(
                    if (isSamsung()) "Also set Battery to Unrestricted." else "Almost no battery.",
                    style = Type.Note, color = t.muted, modifier = Modifier.padding(top = 1.dp),
                )
            }
            TextAction("Allow") {
                val ask = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${ctx.packageName}"))
                runCatching { ctx.startActivity(ask) }.onFailure {
                    ctx.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                }
            }
            SquareIconButton(Icons.Close, "Dismiss") {
                dismissed = true
                ctx.getSharedPreferences(TIPS, Context.MODE_PRIVATE).edit().putBoolean(BATTERY_DISMISSED, true).apply()
            }
        }
    }
}

/**
 * Like `LaunchedEffect`, but only while the screen is on: a loop in a stopped activity would keep waking the
 * process all day, and this app has nothing to do on an idle phone (008).
 */
@Composable
internal fun LaunchedWhileStarted(block: suspend kotlinx.coroutines.CoroutineScope.() -> Unit) {
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    androidx.compose.runtime.LaunchedEffect(owner) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED, block)
    }
}
