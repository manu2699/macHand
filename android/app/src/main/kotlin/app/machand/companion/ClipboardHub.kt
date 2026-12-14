package app.machand.companion

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import androidx.core.content.FileProvider
import app.andmac.proto.ClipItem
import app.andmac.proto.ClipKind
import app.andmac.proto.ClipResult
import app.andmac.proto.ClipboardState
import app.andmac.proto.Event
import app.machand.server.ClipPolicy
import app.machand.server.ClipboardBridge
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import okio.ByteString.Companion.toByteString
import java.io.File
import java.util.UUID

/** Serves images received from the Mac to whoever pastes them; see the manifest for why it is a subclass. */
class ClipFileProvider : FileProvider()

/**
 * The phone's side of clipboard sharing (007). Mac to phone is automatic and arrives through [receive]; phone to Mac
 * is always the owner's explicit act (share sheet, tile, button) because Android 10+ stops apps reading the
 * clipboard in the background, and goes out through [sendToMac]. Nothing is queued or written to disk: a clip goes
 * to a Mac that is listening now, or the owner is told it did not.
 */
object ClipboardHub : ClipboardBridge {
    private const val PREFS = "clipboard"
    private const val RECENT_MAX = 8

    /** What the Recent list remembers: that something moved, never what it said. */
    data class Recent(val fromMac: Boolean, val kind: ClipKind, val atMs: Long, val link: Boolean)

    private const val HISTORY_MAX = 50
    private const val IMAGES_KEPT = 5

    /** The Clipboard tab's list. Kept in memory only (never written to disk) and lost when the app is killed. */
    data class Entry(val fromMac: Boolean, val item: ClipItem, val atMs: Long, val link: Boolean, val imageKept: Boolean)

    private lateinit var app: Context
    private var started = false
    private val lock = Any()
    private val subscribers = LinkedHashSet<(Event) -> Unit>()

    private val _applyFromMac = MutableStateFlow(true)
    /** Mac to phone: put what the Mac copies on this phone's clipboard. */
    val applyFromMac: StateFlow<Boolean> = _applyFromMac

    private val _autoSend = MutableStateFlow(false)
    /** Phone to Mac without a tap (experimental, needs `READ_LOGS` granted over adb; see [ClipWatcher]). Off until the owner turns it on. */
    val autoSend: StateFlow<Boolean> = _autoSend

    private val _recent = MutableStateFlow<List<Recent>>(emptyList())
    val recent: StateFlow<List<Recent>> = _recent

    private val _history = MutableStateFlow<List<Entry>>(emptyList())
    /** The last [HISTORY_MAX] clips that moved, newest first, with what they said. Images keep their bytes only for the newest few. */
    val history: StateFlow<List<Entry>> = _history

    fun clearHistory() { _history.value = emptyList() }

    private val _macs = MutableStateFlow(0)
    val macs: StateFlow<Int> = _macs

    private val prefs get() = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun start(context: Context) = synchronized(lock) {
        if (started) return
        app = context.applicationContext
        started = true
        _applyFromMac.value = prefs.getBoolean("applyFromMac", true)
        _autoSend.value = prefs.getBoolean("autoSend", false)
    }

    fun setAutoSend(on: Boolean) {
        _autoSend.value = on
        prefs.edit().putBoolean("autoSend", on).apply()
        if (on) ClipWatcher.start(app) else ClipWatcher.stop(app)
    }

    fun setApplyFromMac(on: Boolean) {
        _applyFromMac.value = on
        prefs.edit().putBoolean("applyFromMac", on).apply()
    }

    private fun note(fromMac: Boolean, item: ClipItem) {
        val link = item.kind == ClipKind.CLIP_KIND_TEXT && item.text.trim().let {
            (it.startsWith("http://") || it.startsWith("https://")) && !it.contains(' ') && !it.contains('\n')
        }
        val now = System.currentTimeMillis()
        _recent.value = (listOf(Recent(fromMac, item.kind, now, link)) + _recent.value).take(RECENT_MAX)
        _history.value = (listOf(Entry(fromMac, item, now, link, true)) + _history.value).take(HISTORY_MAX).mapIndexed { i, e ->
            if (e.item.kind == ClipKind.CLIP_KIND_IMAGE && e.imageKept && i >= IMAGES_KEPT) e.copy(item = e.item.copy(image = okio.ByteString.EMPTY), imageKept = false) else e
        }
    }

    // ---- ClipboardBridge: the Mac side talks to these ----

    override fun subscribe(onEvent: (Event) -> Unit): AutoCloseable {
        synchronized(lock) { subscribers += onEvent; _macs.value = subscribers.size }
        return AutoCloseable { synchronized(lock) { subscribers -= onEvent; _macs.value = subscribers.size } }
    }

    override fun state() = ClipboardState(apply_from_mac = _applyFromMac.value, image_support = true)

    override fun receive(item: ClipItem): ClipResult {
        if (!_applyFromMac.value) return ClipResult(ok = false, error = "off")
        val manager = app.getSystemService(ClipboardManager::class.java)
        try {
            val clip = when (item.kind) {
                ClipKind.CLIP_KIND_TEXT -> ClipData.newPlainText("MacHands", item.text)
                ClipKind.CLIP_KIND_IMAGE -> {
                    val dir = File(app.cacheDir, "clips").apply { mkdirs() }
                    dir.listFiles()?.filter { System.currentTimeMillis() - it.lastModified() > 10 * 60_000 }?.forEach { it.delete() }
                    val file = File(dir, UUID.randomUUID().toString() + if (item.mime == "image/jpeg") ".jpg" else ".png")
                    file.writeBytes(item.image.toByteArray())
                    val uri: Uri = FileProvider.getUriForFile(app, "${app.packageName}.clips", file)
                    ClipData.newUri(app.contentResolver, "MacHands", uri)
                }
            }
            manager.setPrimaryClip(clip)
        } catch (e: Exception) {
            return ClipResult(ok = false, error = e.message ?: "failed")
        }
        note(true, item)
        android.util.Log.i("andmac-clip", "from Mac: ${item.kind} ${item.text.length} chars ${item.image.size} bytes")
        return ClipResult(ok = true)
    }

    // ---- the owner sends something to the Mac ----

    sealed interface Sent {
        data object Ok : Sent
        data class Failed(val why: String) : Sent
    }

    fun sendToMac(item: ClipItem): Sent {
        ClipPolicy.refusal(item)?.let { return Sent.Failed(if (it == "empty") "Nothing to send." else "That is too large to send.") }
        val targets = synchronized(lock) { subscribers.toList() }
        if (targets.isEmpty()) return Sent.Failed("Your Mac is not connected.")
        targets.forEach { it(Event(clipboard = listOf(item))) }
        note(false, item)
        android.util.Log.i("andmac-clip", "to Mac: ${item.kind} ${item.text.length} chars ${item.image.size} bytes via ${item.source}")
        return Sent.Ok
    }

    fun newText(text: String, source: String) = ClipItem(
        id = UUID.randomUUID().toString(), kind = ClipKind.CLIP_KIND_TEXT, text = text,
        created_ms = System.currentTimeMillis(), source = source,
    )
}

/** Reads things the owner chose to send, and refuses what must not leave the phone. */
object ClipboardReader {
    /** The clip's description is flagged sensitive (Android 13+; `EXTRA_IS_SENSITIVE`, spelled out for older SDKs). */
    fun flagged(description: ClipDescription?): Boolean {
        val extras: PersistableBundle = description?.extras ?: return false
        return extras.getBoolean("android.content.extra.IS_SENSITIVE", false)
    }

    sealed interface Read {
        data class Got(val item: ClipItem) : Read
        data object Empty : Read
        data object Sensitive : Read
        data class Failed(val why: String) : Read
    }

    /** The primary clip, from the foreground only: Android returns nothing to an app that does not have focus. */
    fun current(ctx: Context, source: String): Read {
        val manager = ctx.getSystemService(ClipboardManager::class.java)
        val clip = try { manager.primaryClip } catch (e: SecurityException) { return Read.Failed("Android did not let MacHands read the clipboard.") }
        if (clip == null || clip.itemCount == 0) return Read.Empty
        if (ClipPolicy.isSensitive(flagged(clip.description), null)) return Read.Sensitive
        val item = clip.getItemAt(0)
        val uri = item.uri
        if (uri != null && clip.description.hasMimeType("image/*")) return image(ctx, uri, source)
        val text = (item.text ?: if (uri != null) item.coerceToText(ctx) else null)?.toString().orEmpty()
        if (text.isEmpty()) return Read.Empty
        return Read.Got(ClipboardHub.newText(text, source))
    }

    /** An image a content URI points at: PNG or JPEG as they are, anything else re-encoded as PNG. */
    fun image(ctx: Context, uri: Uri, source: String): Read {
        val bytes = try {
            ctx.contentResolver.openInputStream(uri)?.use { it.readNBytes(ClipPolicy.MAX_IMAGE_BYTES + 1) }
        } catch (e: Exception) { return Read.Failed("That image could not be read.") } ?: return Read.Empty
        if (bytes.size > ClipPolicy.MAX_IMAGE_BYTES) return Read.Failed("That image is too large to send.")
        val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0) return Read.Failed("That is not an image MacHands can send.")
        val png = bounds.outMimeType == "image/png"
        val jpeg = bounds.outMimeType == "image/jpeg"
        val (data, mime) = if (png || jpeg) bytes to bounds.outMimeType else {
            val bmp = android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return Read.Failed("That is not an image MacHands can send.")
            val out = java.io.ByteArrayOutputStream()
            bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
            out.toByteArray() to "image/png"
        }
        if (data.size > ClipPolicy.MAX_IMAGE_BYTES) return Read.Failed("That image is too large to send.")
        return Read.Got(
            ClipItem(
                id = UUID.randomUUID().toString(), kind = ClipKind.CLIP_KIND_IMAGE, image = data.toByteString(), mime = mime,
                width = bounds.outWidth, height = bounds.outHeight, created_ms = System.currentTimeMillis(), source = source,
            ),
        )
    }

    /** What the user-facing line says when [Read] is not an item. */
    fun message(r: Read): String = when (r) {
        is Read.Got -> ""
        Read.Empty -> "The clipboard is empty."
        Read.Sensitive -> "That looks like a password or secret, so it was not sent."
        is Read.Failed -> r.why
    }

    fun sendCurrentItem(item: ClipItem): String = when (val s = ClipboardHub.sendToMac(item)) {
        ClipboardHub.Sent.Ok -> "Sent to your Mac."
        is ClipboardHub.Sent.Failed -> s.why
    }

    /** Reads and sends in one go; the line to show is the result. */
    fun sendCurrent(ctx: Context, source: String): String {
        val read = current(ctx, source)
        android.util.Log.i("andmac-clip", "read for $source: ${read::class.java.simpleName}")
        return when (val r = read) {
            is Read.Got -> when (val s = ClipboardHub.sendToMac(r.item)) {
                ClipboardHub.Sent.Ok -> "Sent to your Mac."
                is ClipboardHub.Sent.Failed -> s.why
            }
            else -> message(r)
        }
    }
}
