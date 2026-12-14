package app.machand.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import app.andmac.proto.DropAck
import app.andmac.proto.DropKind
import app.andmac.proto.DropOffer
import app.andmac.proto.DropReceived
import app.andmac.proto.DropStatus
import app.andmac.proto.DropText
import app.machand.server.DropHub
import app.machand.server.DropListener
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONArray
import org.json.JSONObject

/**
 * macDrop on the phone (009): what the share sheet hands over is staged and offered to the Mac, and what the Mac
 * sends is announced with a notification. The offers themselves live in [DropHub], which the server reads.
 */
object MacDrop : DropListener {
    const val CHANNEL = "macdrop"
    const val SHORTCUT_CATEGORY = "app.machand.companion.category.MAC_DROP"
    const val ACTION_COPY = "app.machand.companion.COPY_TEXT"
    const val EXTRA_TEXT = "text"
    const val EXTRA_SHORTCUT = "android.intent.extra.shortcut.ID"

    /** Received files go here, under the primary volume. */
    const val FOLDER = "Download/MacHand"

    private lateinit var app: Context
    private var hubOrNull: DropHub? = null

    /** How far each share (batch) is: items offered, items the Mac has taken. */
    private class Batch(val total: Int, var done: Int = 0, var failed: String = "")
    private val batches = ConcurrentHashMap<String, Batch>()

    // MARK: History (names and times only, never contents)

    enum class State { Waiting, Sent, Failed, Received }

    /** One thing that moved. [path] is set for received files so they can be opened; text and links keep no content. */
    data class Entry(
        val id: String, val name: String, val fromMac: Boolean, val kind: String, val atMs: Long,
        val state: State, val path: String? = null, val detail: String = "",
    )

    private const val HISTORY_MAX = 50
    private val historyFlow = MutableStateFlow<List<Entry>>(emptyList())
    val history: StateFlow<List<Entry>> = historyFlow
    private var loaded = false

    /** Gives the object its context and loads the saved history once; safe to call from anywhere. */
    fun init(context: Context) = synchronized(this) {
        app = context.applicationContext
        if (!loaded) { loaded = true; historyFlow.value = readHistory() }
    }

    private fun prefs() = app.getSharedPreferences("macdrop", Context.MODE_PRIVATE)

    private fun readHistory(): List<Entry> = runCatching {
        val a = JSONArray(prefs().getString("history", "[]"))
        (0 until a.length()).map {
            val o = a.getJSONObject(it)
            Entry(
                o.getString("id"), o.getString("name"), o.getBoolean("fromMac"), o.getString("kind"), o.getLong("at"),
                State.valueOf(o.getString("state")), o.optString("path").ifEmpty { null }, o.optString("detail"),
            )
        }
    }.getOrDefault(emptyList())

    private fun mutateHistory(change: (List<Entry>) -> List<Entry>) = synchronized(this) {
        val next = change(historyFlow.value).sortedByDescending { it.atMs }.take(HISTORY_MAX)
        historyFlow.value = next
        val a = JSONArray()
        next.forEach {
            a.put(JSONObject().put("id", it.id).put("name", it.name).put("fromMac", it.fromMac).put("kind", it.kind).put("at", it.atMs)
                .put("state", it.state.name).put("path", it.path ?: "").put("detail", it.detail))
        }
        prefs().edit().putString("history", a.toString()).apply()
    }

    private fun record(entry: Entry) = mutateHistory { it.filterNot { e -> e.id == entry.id } + entry }

    private fun mark(ids: Collection<String>, state: State, detail: String = "") =
        mutateHistory { list -> list.map { if (it.id in ids && it.state == State.Waiting) it.copy(state = state, detail = detail) else it } }

    fun clearHistory() = mutateHistory { emptyList() }

    fun hub(context: Context): DropHub = synchronized(this) {
        init(context)
        hubOrNull ?: DropHub(File(app.cacheDir, "drop").also { it.mkdirs() }, this).also {
            hubOrNull = it
            it.purgeStale()
        }
    }

    // MARK: Sending (share sheet → Mac)

    /** What one share carried. Streams are copied while the sending app's permission lasts. */
    sealed interface Item {
        class Stream(val uri: Uri, val mime: String?) : Item
        class Words(val text: String) : Item
    }

    /** Items of an ACTION_SEND / ACTION_SEND_MULTIPLE intent; empty if it carried nothing usable. */
    fun itemsOf(intent: Intent): List<Item> {
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.parcelable(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> intent.parcelables(Intent.EXTRA_STREAM)
            else -> emptyList()
        }
        if (uris.isNotEmpty()) return uris.map { Item.Stream(it, intent.type) }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim().orEmpty()
        return if (text.isEmpty()) emptyList() else listOf(Item.Words(text))
    }

    @Suppress("DEPRECATION")
    private fun Intent.parcelable(key: String): Uri? =
        if (android.os.Build.VERSION.SDK_INT >= 33) getParcelableExtra(key, Uri::class.java) else getParcelableExtra(key)

    @Suppress("DEPRECATION")
    private fun Intent.parcelables(key: String): List<Uri> =
        (if (android.os.Build.VERSION.SDK_INT >= 33) getParcelableArrayListExtra(key, Uri::class.java) else getParcelableArrayListExtra(key))
            .orEmpty()

    /** Stages and offers [items]; blocking (copies files): call off the main thread. Returns what could not be read. */
    fun send(context: Context, items: List<Item>): List<String> {
        val hub = hub(context)
        val problems = ArrayList<String>()
        val batch = UUID.randomUUID().toString()
        val total = items.size
        batches[batch] = Batch(total)
        showProgress(batch, total)
        items.forEachIndexed { i, item ->
            try {
                when (item) {
                    is Item.Words -> {
                        val bytes = item.text.toByteArray().size
                        if (bytes > DropHub.MAX_TEXT_BYTES) error("text is too long to send")
                        val link = isLink(item.text)
                        val offer = DropOffer(
                            id = hub.newId(), kind = if (link) DropKind.DROP_KIND_URL else DropKind.DROP_KIND_TEXT,
                            name = "", text = item.text, batch = batch, batch_index = i + 1, batch_count = total,
                        )
                        record(Entry(offer.id, if (link) "Link" else "Text", false, if (link) "link" else "text", System.currentTimeMillis(), State.Waiting))
                        hub.offer(offer)
                    }
                    is Item.Stream -> {
                        val id = hub.newId()
                        val name = displayName(context, item.uri)
                        val file = hub.stagedFile(id, name)
                        context.contentResolver.openInputStream(item.uri)!!.use { input ->
                            file.outputStream().use { out -> input.copyTo(out, 1 shl 18) }
                        }
                        // The Mac dates its copy from /hash, which reads the staged file: give it the original's date.
                        val modified = modifiedMs(context, item.uri) ?: System.currentTimeMillis()
                        file.setLastModified(modified)
                        record(Entry(id, name, false, "file", System.currentTimeMillis(), State.Waiting))
                        hub.offer(
                            DropOffer(
                                id = id, kind = DropKind.DROP_KIND_FILE, name = name, size = file.length(),
                                modified_ms = modified,
                                mime = context.contentResolver.getType(item.uri) ?: item.mime.orEmpty(),
                                batch = batch, batch_index = i + 1, batch_count = total,
                            ),
                        )
                    }
                }
            } catch (e: Exception) {
                android.util.Log.w("andmac", "macdrop: could not stage item", e)
                problems.add(e.message ?: e.javaClass.simpleName)
                record(Entry(UUID.randomUUID().toString(), (item as? Item.Stream)?.let { runCatching { displayName(context, it.uri) }.getOrNull() } ?: "Item",
                    false, "file", System.currentTimeMillis(), State.Failed, detail = problems.last()))
                batches[batch]?.let { it.failed = problems.first() }
            }
        }
        if (problems.size == total) { batches.remove(batch); notificationManager().cancel(batch.hashCode()) }
        else if (problems.isNotEmpty()) batches[batch] = Batch(total - problems.size).also { it.failed = problems.first() }
        return problems
    }

    private fun isLink(text: String): Boolean =
        !text.any { it.isWhitespace() } && (text.startsWith("http://") || text.startsWith("https://"))

    /** The name to save under: what the sender calls it, made safe. */
    /**
     * When the shared item was last changed, so the Mac's copy keeps the original date. MediaStore gives seconds,
     * a documents provider milliseconds; anything else (or an app that does not say) gets null.
     */
    fun modifiedMs(context: Context, uri: Uri): Long? = runCatching {
        for ((column, scale) in listOf(MediaStore.MediaColumns.DATE_MODIFIED to 1000L, DocumentsContract.Document.COLUMN_LAST_MODIFIED to 1L)) {
            val v = runCatching {
                context.contentResolver.query(uri, arrayOf(column), null, null, null)?.use { c ->
                    if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null
                }
            }.getOrNull()
            if (v != null && v > 0) return@runCatching v * scale
        }
        null
    }.getOrNull()

    fun displayName(context: Context, uri: Uri): String {
        var name = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/') ?: "file"
        name = name.replace(Regex("[/\\u0000-\\u001f]"), "_").trim().ifEmpty { "file" }
        if (name.startsWith(".")) name = "_$name"
        if (name.toByteArray().size > 200) name = name.take(100) + "." + name.substringAfterLast('.', "").take(10).ifEmpty { "bin" }
        return name
    }

    fun macName(context: Context): String {
        val pairings = Pairings.get(context)
        return pairings.peers().firstOrNull { it.fingerprint in ServerState.connected.value }?.name
            ?: pairings.peers().firstOrNull()?.name ?: "your Mac"
    }

    // MARK: Direct Share

    /** One sharing shortcut per paired Mac, so it appears in the share sheet's top row. */
    fun publishShortcuts(context: Context) {
        runCatching {
            val shortcuts = Pairings.get(context).peers().take(4).map { peer ->
                ShortcutInfoCompat.Builder(context, "mac-${peer.fingerprint.take(16)}")
                    .setShortLabel(peer.name)
                    .setLongLabel("Send to ${peer.name}")
                    .setIcon(IconCompat.createWithResource(context, R.drawable.ic_stat_machand))
                    .setCategories(setOf(SHORTCUT_CATEGORY))
                    .setLongLived(true)
                    .setIntent(Intent(context, ShareActivity::class.java).setAction(Intent.ACTION_DEFAULT))
                    .build()
            }
            ShortcutManagerCompat.setDynamicShortcuts(context, shortcuts)
        }.onFailure { android.util.Log.w("andmac", "macdrop: shortcuts", it) }
    }

    // MARK: Notifications

    private fun notificationManager(): NotificationManager =
        app.getSystemService(NotificationManager::class.java).also {
            it.createNotificationChannel(NotificationChannel(CHANNEL, "macDrop", NotificationManager.IMPORTANCE_DEFAULT))
        }

    private fun builder(title: String, text: String?) = Notification.Builder(app, CHANNEL)
        .setSmallIcon(R.drawable.ic_stat_machand)
        .setColor(0xFF12332A.toInt())
        .setContentTitle(title)
        .apply { if (text != null) setContentText(text).setStyle(Notification.BigTextStyle().bigText(text)) }

    private fun noun(n: Int) = if (n == 1) "1 item" else "$n items"

    private fun showProgress(batch: String, total: Int) {
        val mac = macName(app)
        val waiting = hubOrNull?.listening == 0
        notificationManager().notify(
            batch.hashCode(),
            builder(if (waiting) "Waiting for $mac" else "Sending ${noun(total)} to $mac",
                if (waiting) "It goes when your Mac connects (up to 15 minutes)." else null)
                .setOngoing(true).setProgress(0, 0, true).build(),
        )
    }

    override fun acked(offers: List<DropOffer>, ack: DropAck) {
        val nm = notificationManager()
        val mac = macName(app)
        mark(offers.map { it.id }, if (ack.status == DropStatus.DROP_STATUS_RECEIVED) State.Sent else State.Failed, ack.detail.ifEmpty { "your Mac did not take it" })
        for (batch in offers.map { it.batch }.toSet()) {
            val state = batches[batch] ?: continue
            val mine = offers.count { it.batch == batch }
            if (ack.status == DropStatus.DROP_STATUS_RECEIVED) state.done += mine
            else if (state.failed.isEmpty()) state.failed = ack.detail.ifEmpty { "your Mac did not take it" }
            val id = batch.hashCode()
            if (state.failed.isNotEmpty() && ack.status != DropStatus.DROP_STATUS_RECEIVED) {
                batches.remove(batch)
                nm.notify(id, builder("Not sent to $mac", state.failed).setAutoCancel(true).build())
            } else if (state.done >= state.total) {
                batches.remove(batch)
                nm.notify(id, builder("Sent to $mac", noun(state.total)).setAutoCancel(true).setTimeoutAfter(15_000).build())
            }
        }
    }

    override fun expired(offers: List<DropOffer>) {
        val nm = notificationManager()
        mark(offers.map { it.id }, State.Failed, "Mac was not connected")
        for (batch in offers.map { it.batch }.toSet()) {
            if (batches.remove(batch) == null) continue
            nm.notify(
                batch.hashCode(),
                builder("Not sent to ${macName(app)}", "Your Mac was not connected. Share it again when it is.").setAutoCancel(true).build(),
            )
        }
    }

    // MARK: Receiving (Mac → phone)

    override fun text(text: DropText) {
        val from = text.from.ifEmpty { "your Mac" }
        val id = (text.text + System.nanoTime()).hashCode()
        record(Entry(UUID.randomUUID().toString(), if (text.is_url) "Link" else "Text", true, if (text.is_url) "link" else "text", System.currentTimeMillis(), State.Received))
        val b = if (text.is_url) {
            builder("Link from $from", text.text)
                .setContentIntent(activity(id, Intent(Intent.ACTION_VIEW, Uri.parse(text.text)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)))
        } else {
            builder("Text from $from", text.text)
        }
        // Setting the clipboard needs a visible activity on Android 10+, so it is an action, not automatic.
        val copy = Intent(app, ShareActivity::class.java).setAction(ACTION_COPY).putExtra(EXTRA_TEXT, text.text)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        b.addAction(Notification.Action.Builder(null, "Copy", activity(id + 1, copy)).build())
        if (!text.is_url) b.setContentIntent(activity(id + 1, copy))
        notificationManager().notify(id, b.setAutoCancel(true).build())
    }

    override fun received(received: DropReceived) {
        val from = received.from.ifEmpty { "your Mac" }
        val files = received.files.mapNotNull { f -> File(f.path).takeIf { it.isFile } }
        if (files.isEmpty()) return
        files.forEach { runCatching { scanNow(app, it) } }
        files.forEach { record(Entry(UUID.randomUUID().toString(), it.name, true, "file", System.currentTimeMillis(), State.Received, it.path)) }
        val title = if (files.size == 1) files[0].name else "${files.size} files"
        val id = files[0].path.hashCode()
        val b = builder(title, "From $from · saved in $FOLDER").setAutoCancel(true)
        if (files.size == 1) {
            val uri = FileProvider.getUriForFile(app, "${app.packageName}.files", files[0])
            val mime = android.webkit.MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(files[0].extension.lowercase()) ?: "*/*"
            val open = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            b.setContentIntent(activity(id, open))
            b.addAction(Notification.Action.Builder(null, "Open", activity(id, open)).build())
        }
        notificationManager().notify(id, b.build())
    }

    private fun activity(code: Int, intent: Intent): PendingIntent =
        PendingIntent.getActivity(app, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun copyToClipboard(context: Context, text: String) {
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("MacHands", text))
    }
}
