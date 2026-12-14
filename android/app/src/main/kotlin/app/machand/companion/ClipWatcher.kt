package app.machand.companion

import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import java.io.BufferedReader
import java.io.InputStreamReader

/**
 * Automatic phone to Mac clipboard (007, experiment). Android 10+ denies clipboard reads to a background app, and the
 * system logs each denial. With `READ_LOGS` granted over adb the app can read its own denials from logcat, which
 * is a signal that "something was copied": it then shows a 1-pixel overlay window (needs "Display over other apps"; a
 * background activity start is blocked), which has input focus for a moment and can read. Both steps are the owner's.
 *
 * The listener only exists to make the system log a denial (a background `primaryClip` read); it never sees the clip.
 * Nothing here logs clip contents.
 */
object ClipWatcher {
    private const val TAG = "andmac-clipwatch"
    private val main = Handler(Looper.getMainLooper())
    private var listener: ClipboardManager.OnPrimaryClipChangedListener? = null
    @Volatile private var reader: Process? = null
    @Volatile private var running = false
    @Volatile private var lastLaunchMs = 0L

    val isRunning get() = running

    /** Both one-time owner steps are done: `READ_LOGS` over adb, and "Display over other apps". */
    fun ready(ctx: Context) = hasLogAccess(ctx) && android.provider.Settings.canDrawOverlays(ctx)

    fun hasLogAccess(ctx: Context) =
        ctx.checkSelfPermission(android.Manifest.permission.READ_LOGS) == android.content.pm.PackageManager.PERMISSION_GRANTED

    fun start(ctx: Context) {
        if (running) return
        val app = ctx.applicationContext
        if (!ready(app)) { android.util.Log.i(TAG, "not ready: log access ${hasLogAccess(app)}"); return }
        running = true
        val cm = app.getSystemService(ClipboardManager::class.java)
        val l = ClipboardManager.OnPrimaryClipChangedListener {
            android.util.Log.i(TAG, "clip changed (listener fired)")
            // A background read: refused by the system, which logs the denial we are waiting for.
            runCatching { cm.primaryClip }
        }
        listener = l
        main.post { cm.addPrimaryClipChangedListener(l) }
        kotlin.concurrent.thread(name = "andmac-clipwatch", isDaemon = true) { tail(app) }
    }

    fun stop(ctx: Context) {
        running = false
        val cm = ctx.applicationContext.getSystemService(ClipboardManager::class.java)
        listener?.let { l -> main.post { cm.removePrimaryClipChangedListener(l) } }
        listener = null
        reader?.destroy(); reader = null
    }

    private fun tail(app: Context) {
        while (running) {
            try {
                val p = ProcessBuilder("logcat", "-T", "1", "-v", "brief", "-s", "ClipboardService:E")
                    .redirectErrorStream(true).start()
                reader = p
                BufferedReader(InputStreamReader(p.inputStream)).use { r ->
                    while (running) {
                        val line = r.readLine() ?: break
                        if (line.contains("Denying clipboard access to ${app.packageName}")) onDenied(app)
                    }
                }
            } catch (e: Exception) {
                android.util.Log.w(TAG, "logcat reader: ${e.javaClass.simpleName}")
            }
            if (running) Thread.sleep(2000)
        }
    }

    private fun onDenied(app: Context) {
        val now = System.currentTimeMillis()
        if (now - lastLaunchMs < 700) return
        lastLaunchMs = now
        android.util.Log.i(TAG, "denial seen, grabbing")
        main.post { grabWithOverlay(app) }
    }

    /** A 1-pixel, untouchable but focusable overlay window: it holds input focus just long enough for a clipboard read. */
    private fun grabWithOverlay(app: Context) {
        val wm = app.getSystemService(android.view.WindowManager::class.java)
        var done = false
        val view = object : android.view.View(app) {
            override fun onWindowFocusChanged(hasWindowFocus: Boolean) {
                super.onWindowFocusChanged(hasWindowFocus)
                if (!hasWindowFocus || done) return
                done = true
                android.util.Log.i(TAG, "overlay has focus")
                deliver(app)
                runCatching { wm.removeView(this) }
            }
        }
        val lp = android.view.WindowManager.LayoutParams(
            1, 1, android.view.WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                android.view.WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or android.view.WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            android.graphics.PixelFormat.TRANSPARENT,
        ).apply { gravity = android.view.Gravity.TOP or android.view.Gravity.START; setTitle("MacHands clipboard") }
        runCatching { wm.addView(view, lp) }.onFailure { android.util.Log.w(TAG, "overlay failed: ${it.javaClass.simpleName}") }
        // Never leave it up.
        main.postDelayed({ if (!done) { done = true; android.util.Log.i(TAG, "overlay never got focus"); runCatching { wm.removeView(view) } } }, 1500)
    }

    private var lastSent = 0
    /** Reads the clipboard (call with window focus) and sends it, unless it is one the Mac sent or was already sent. */
    fun deliver(ctx: Context) {
        val cm = ctx.getSystemService(ClipboardManager::class.java)
        val clip = runCatching { cm.primaryClip }.getOrNull()
        if (clip == null || clip.itemCount == 0) { android.util.Log.i(TAG, "grab: empty or denied"); return }
        if (clip.description.label == "MacHands") { android.util.Log.i(TAG, "grab: from the Mac, skipped"); return }
        val read = ClipboardReader.current(ctx, "auto")
        if (read !is ClipboardReader.Read.Got) { android.util.Log.i(TAG, "grab: ${read::class.java.simpleName}"); return }
        val h = read.item.text.hashCode() * 31 + read.item.image.hashCode()
        if (h == lastSent) { android.util.Log.i(TAG, "grab: repeat, skipped"); return }
        lastSent = h
        android.util.Log.i(TAG, "grab: " + ClipboardReader.sendCurrentItem(read.item))
    }
}
