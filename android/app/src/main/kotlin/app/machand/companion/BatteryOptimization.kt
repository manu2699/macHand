package app.machand.companion

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import app.machand.companion.ui.Design
import app.machand.companion.ui.Glass
import app.machand.companion.ui.PrimaryButton
import app.machand.companion.ui.TextAction
import app.machand.companion.ui.Type

fun ignoringBatteryOptimizations(context: Context): Boolean =
    context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)

private fun isSamsung() = android.os.Build.MANUFACTURER.equals("samsung", ignoreCase = true)

/**
 * Home: macHand runs all day (008), and a phone's battery manager can stop it. Shown until the app is exempt.
 * The system dialog is the owner's step; the app cannot grant it.
 */
@Composable
internal fun BatteryCard(preview: String? = null) {
    val ctx = LocalContext.current
    var exempt by remember { mutableStateOf(ignoringBatteryOptimizations(ctx)) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { exempt = ignoringBatteryOptimizations(ctx) }
    if (exempt && preview != "home-battery") return
    Glass {
        Text("Let macHand run in the background", style = Type.Title, color = Design.t.text)
        Text(
            "So your Mac keeps getting your clipboard, notifications and calls while the phone is idle. This costs almost no battery." +
                if (isSamsung()) " On Samsung, also open Battery settings for macHand and choose Unrestricted." else "",
            style = Type.Note, color = Design.t.secondary, modifier = Modifier.padding(top = 2.dp, bottom = 12.dp),
        )
        PrimaryButton("Allow") {
            val ask = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${ctx.packageName}"))
            runCatching { ctx.startActivity(ask) }.onFailure {
                ctx.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            }
        }
        if (isSamsung()) {
            TextAction("Open battery settings", Modifier.padding(top = 4.dp)) {
                ctx.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")),
                )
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
