package app.machand.server

import app.andmac.proto.FileKind
import app.andmac.proto.ThumbFormat
import app.andmac.proto.ThumbFrame
import app.andmac.proto.ThumbItem
import app.andmac.proto.ThumbTier
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.security.MessageDigest

const val T2_EDGE = 384

/** On-disk LRU of ready-to-send T2 JPEG bytes (003: phone-side cache, default cap ~300 MB). */
class ThumbDiskCache(private val dir: File, private val capBytes: Long = 300L * 1024 * 1024) {
    init { dir.mkdirs() }

    private fun fileFor(id: String, version: String, edge: Int): File {
        val h = MessageDigest.getInstance("SHA-1").digest(id.toByteArray()).joinToString("") { "%02x".format(it) }
        return File(dir, "$h-$version-$edge.jpg")
    }

    fun get(id: String, version: String, edge: Int): ByteArray? {
        val f = fileFor(id, version, edge)
        if (!f.exists()) return null
        f.setLastModified(System.currentTimeMillis())
        return runCatching { f.readBytes() }.getOrNull()
    }

    /** Bytes on disk, counted once and then tracked: listing thousands of files per put is far too slow. */
    private var total = -1L
    private val writes = java.util.concurrent.atomic.AtomicLong()

    fun put(id: String, version: String, edge: Int, bytes: ByteArray) {
        val f = fileFor(id, version, edge)
        dir.mkdirs()
        val tmp = File(dir, "${f.name}.${writes.incrementAndGet()}.tmp")
        tmp.writeBytes(bytes)
        synchronized(this) {
            if (total < 0) total = cached().sumOf { it.length() }
            total -= f.length()                       // 0 if new
            if (tmp.renameTo(f)) total += bytes.size else tmp.delete()
            if (total > capBytes) evict()
        }
    }

    private fun cached(): Array<File> = dir.listFiles { x -> x.name.endsWith(".jpg") } ?: emptyArray()

    private fun evict() {
        val files = cached().map { Triple(it, it.lastModified(), it.length()) }
        total = files.sumOf { it.third }
        for ((f, _, size) in files.sortedBy { it.second }) {
            if (total <= capBytes * 9 / 10) break
            if (f.delete()) total -= size
        }
    }
}

/**
 * Worker permits handed out by urgency across all batches (003): lowest priority value first, then the
 * newest batch (what the user is looking at now), then request order.
 */
internal class PriorityGate(permits: Int) {
    private class Waiter(val priority: Int, val batch: Long, val order: Int) {
        val granted = CompletableDeferred<Unit>()
    }

    private var free = permits
    private val queue = java.util.PriorityQueue(
        compareBy<Waiter> { it.priority }.thenByDescending { it.batch }.thenBy { it.order },
    )

    suspend fun <T> withPermit(priority: Int, batch: Long, order: Int, block: suspend () -> T): T {
        val w = Waiter(priority, batch, order)
        synchronized(this) { if (free > 0) { free--; w.granted.complete(Unit) } else queue.add(w) }
        try {
            w.granted.await()
            return block()
        } finally {
            synchronized(this) {
                // A cancelled waiter never held a permit; everyone else passes theirs on.
                if (!queue.remove(w)) queue.poll()?.granted?.complete(Unit) ?: run { free++ }
            }
        }
    }
}

/**
 * Thumbnail batch scheduler (003): items are processed by priority (lower first) on a bounded worker pool
 * shared by all batches; cached items answer immediately; frames are emitted in completion order. Cancelling
 * the collector (client closed the stream) cancels all pending work.
 */
class ThumbService(
    private val source: FileSource,
    private val generator: ThumbGenerator,
    private val cache: ThumbDiskCache,
    workers: Int = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(1, 4),
) {
    private val gate = PriorityGate(workers)
    private val batches = java.util.concurrent.atomic.AtomicLong()
    private val counter = java.util.concurrent.atomic.AtomicLong()
    private val genTotal = java.util.concurrent.atomic.AtomicLong()
    private val putTotal = java.util.concurrent.atomic.AtomicLong()
    var onTiming: ((String) -> Unit)? = null

    fun stream(items: List<ThumbItem>): Flow<ThumbFrame> = channelFlow {
        val ordered = items.sortedBy { it.priority }
        val batch = batches.incrementAndGet()
        ordered.forEachIndexed { order, item ->
            launch(Dispatchers.IO) {
                if (item.tier == ThumbTier.THUMB_TIER_T1_MICRO) { send(embedded(item)); return@launch }
                // Cache hits skip the worker semaphore: they are just disk reads.
                val hit = quickCacheLookup(item)
                if (hit != null) { send(hit); return@launch }
                // Send outside the permit: a slow reader must not hold up other batches.
                send(gate.withPermit(item.priority, batch, order) { generate(item) })
            }
        }
    }

    private fun versionOf(id: String): Pair<File, app.andmac.proto.FileEntry>? {
        // Resolve the id once (an index lookup for stable ids), then work from the path.
        val file = source.resolveFile(id) ?: return null
        val entry = source.stat(file.path, withMeta = false) ?: return null
        return file to entry
    }

    /** T1: disk read of the embedded thumbnail only; no worker permit, no phone-side cache. */
    private fun embedded(item: ThumbItem): ThumbFrame {
        val (file, entry) = versionOf(item.id) ?: return err(item, "not found")
        val t0 = System.nanoTime()
        val bytes = runCatching { generator.embedded(file) }.getOrNull() ?: return err(item, "no embedded thumbnail")
        return ThumbFrame(
            id = item.id, tier = ThumbTier.THUMB_TIER_T1_MICRO, format = ThumbFormat.THUMB_FORMAT_JPEG,
            payload = okio.ByteString.of(*bytes), thumb_version = entry.thumb_version,
            gen_ms = ((System.nanoTime() - t0) / 1_000_000).toInt(),
        )
    }

    private fun quickCacheLookup(item: ThumbItem): ThumbFrame? {
        val (_, entry) = versionOf(item.id) ?: return err(item, "not found")
        if (entry.thumb_version.isEmpty()) return err(item, "no thumbnail for this file type")
        val bytes = cache.get(item.id, entry.thumb_version, T2_EDGE) ?: return null
        return ok(item, entry.thumb_version, bytes, fromCache = true, genMs = 0)
    }

    private suspend fun generate(item: ThumbItem): ThumbFrame = withContext(Dispatchers.IO) {
        val (file, entry) = versionOf(item.id) ?: return@withContext err(item, "not found")
        if (entry.kind != FileKind.FILE_KIND_IMAGE && entry.kind != FileKind.FILE_KIND_VIDEO) {
            return@withContext err(item, "unsupported kind")
        }
        val t0 = System.nanoTime()
        val result = runCatching { generator.generate(file, entry, T2_EDGE) }
        val bytes = result.getOrNull()
            ?: return@withContext err(item, "generation failed: ${result.exceptionOrNull()?.let { "${it::class.simpleName}: ${it.message}" } ?: "no thumbnail"}")
        val ms = ((System.nanoTime() - t0) / 1_000_000).toInt()
        val t1 = System.nanoTime()
        runCatching { cache.put(item.id, entry.thumb_version, T2_EDGE, bytes) }   // a cache failure must not fail the batch
        val putMs = (System.nanoTime() - t1) / 1_000_000
        val c = counter.incrementAndGet()
        genTotal.addAndGet(ms.toLong()); putTotal.addAndGet(putMs)
        if (c % 25L == 0L) onTiming?.invoke("thumbs n=$c avgGen=${genTotal.get() / c}ms avgPut=${putTotal.get() / c}ms kind=${entry.kind}")
        ok(item, entry.thumb_version, bytes, fromCache = false, genMs = ms)
    }

    private fun ok(item: ThumbItem, version: String, bytes: ByteArray, fromCache: Boolean, genMs: Int) =
        ThumbFrame(
            id = item.id, tier = ThumbTier.THUMB_TIER_T2_GRID, format = ThumbFormat.THUMB_FORMAT_JPEG,
            payload = okio.ByteString.of(*bytes), thumb_version = version, from_cache = fromCache, gen_ms = genMs,
        )

    private fun err(item: ThumbItem, msg: String) =
        ThumbFrame(id = item.id, tier = item.tier, format = ThumbFormat.THUMB_FORMAT_NONE, error = msg)
}
