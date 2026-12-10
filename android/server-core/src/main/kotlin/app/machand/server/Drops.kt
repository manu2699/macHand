package app.machand.server

import app.andmac.proto.DropAck
import app.andmac.proto.DropKind
import app.andmac.proto.DropOffer
import app.andmac.proto.DropReceived
import app.andmac.proto.DropText
import app.andmac.proto.Event
import java.io.File
import java.util.UUID

/** macDrop (009) as the server sees it. Implemented by [DropHub]; [NoDrops] elsewhere. */
interface DropBridge {
    /**
     * Starts sending offers to [onEvent] (as [Event]s), after first handing over what waited while no Mac
     * listened (marked `replayed`). Close to stop.
     */
    fun subscribe(onEvent: (Event) -> Unit): AutoCloseable

    /** The staged file behind an offer id, or null; asking counts as activity (it keeps the offer alive). */
    fun resolveFile(id: String): File?

    /** The Mac took (or failed to take) offers. */
    fun ack(ack: DropAck)

    /** The Mac sent text or a link. */
    fun text(text: DropText)

    /** The Mac finished uploading files into the phone's storage. */
    fun received(received: DropReceived)
}

object NoDrops : DropBridge {
    override fun subscribe(onEvent: (Event) -> Unit) = AutoCloseable { }
    override fun resolveFile(id: String): File? = null
    override fun ack(ack: DropAck) {}
    override fun text(text: DropText) {}
    override fun received(received: DropReceived) {}
}

/** What the phone does with news from the Mac. The Android app posts notifications; tests record. */
interface DropListener {
    /** The Mac acknowledged [offers] (their staged files are already gone). */
    fun acked(offers: List<DropOffer>, ack: DropAck) {}

    /** [offers] waited for [DropHub.TTL_MS] without a Mac taking them. */
    fun expired(offers: List<DropOffer>) {}

    fun text(text: DropText) {}
    fun received(received: DropReceived) {}
}

/**
 * Things the phone wants the Mac to take. Each offer waits here, with its staged copy under [dir], until the Mac
 * acknowledges it or [TTL_MS] passes without activity. While no Mac listens at most [MAX_OFFERS] wait, oldest
 * dropped first. Offers go to every open stream; the first ack wins.
 */
class DropHub(
    private val dir: File,
    private val listener: DropListener = object : DropListener {},
    private val clock: () -> Long = System::currentTimeMillis,
) : DropBridge {
    private class Held(var offer: DropOffer, val file: File?, var touchedMs: Long, var delivered: Boolean)

    private val lock = Any()
    private val held = LinkedHashMap<String, Held>()
    private val subscribers = LinkedHashSet<(Event) -> Unit>()

    /** Macs with an event stream open. */
    val listening: Int get() = synchronized(lock) { subscribers.size }

    /** Offers waiting for a Mac to take them. */
    val pending: List<DropOffer> get() = synchronized(lock) { held.values.map { it.offer } }

    fun newId(): String = PREFIX + UUID.randomUUID()

    /** Where a file for offer [id] is staged; the folder is made. */
    fun stagedFile(id: String, name: String): File {
        require(id.startsWith(PREFIX) && id.substring(PREFIX.length).matches(Regex("[A-Za-z0-9-]{8,64}"))) { "bad offer id" }
        require(Uploads.isFileName(name)) { "bad file name" }
        return File(File(dir, id.substring(PREFIX.length)), name).also { it.parentFile!!.mkdirs() }
    }

    /** Offers a staged file (made with [stagedFile]) or, for text and links, [DropOffer.text]. */
    fun offer(offer: DropOffer): Boolean {
        val file = if (offer.kind == DropKind.DROP_KIND_FILE) stagedFile(offer.id, offer.name) else null
        val gone = ArrayList<Held>()
        val live: List<(Event) -> Unit>
        synchronized(lock) {
            held[offer.id] = Held(offer, file, clock(), delivered = subscribers.isNotEmpty())
            while (held.size > MAX_OFFERS) held.remove(held.keys.first())?.let { gone.add(it) }
            live = subscribers.toList()
        }
        gone.forEach(::discard)
        if (gone.isNotEmpty()) listener.expired(gone.map { it.offer })
        live.forEach { it(Event(drops_offered = listOf(offer))) }
        return live.isNotEmpty()
    }

    /** Takes an offer back (the owner cancelled). */
    fun withdraw(ids: Collection<String>) {
        val gone = synchronized(lock) { ids.mapNotNull { held.remove(it) } }
        gone.forEach(::discard)
        if (gone.isEmpty()) return
        val live = synchronized(lock) { subscribers.toList() }
        live.forEach { it(Event(drops_withdrawn = gone.map { g -> g.offer.id })) }
    }

    /** Drops what waited too long. Called from the service now and then and on every offer. */
    fun sweep() {
        val now = clock()
        val gone = synchronized(lock) {
            val old = held.filterValues { now - it.touchedMs > TTL_MS }.keys.toList()
            old.mapNotNull { held.remove(it) }
        }
        gone.forEach(::discard)
        if (gone.isNotEmpty()) listener.expired(gone.map { it.offer })
    }

    override fun subscribe(onEvent: (Event) -> Unit): AutoCloseable {
        sweep()
        val replay = synchronized(lock) {
            subscribers.add(onEvent)
            held.values.map { h ->
                val replayed = !h.delivered
                h.delivered = true
                if (replayed) h.offer.copy(replayed = true) else h.offer
            }
        }
        if (replay.isNotEmpty()) onEvent(Event(drops_offered = replay))
        return AutoCloseable { synchronized(lock) { subscribers.remove(onEvent) } }
    }

    override fun resolveFile(id: String): File? {
        if (!id.startsWith(PREFIX)) return null
        return synchronized(lock) {
            val h = held[id] ?: return null
            h.touchedMs = clock()
            h.file?.takeIf { it.isFile }
        }
    }

    override fun ack(ack: DropAck) {
        val done = synchronized(lock) { ack.ids.mapNotNull { held.remove(it) } }
        done.forEach(::discard)
        if (done.isNotEmpty()) listener.acked(done.map { it.offer }, ack)
    }

    override fun text(text: DropText) = listener.text(text)
    override fun received(received: DropReceived) = listener.received(received)

    /** Removes staging left behind by an earlier run: nothing in memory survives a restart. */
    fun purgeStale() {
        val keep = synchronized(lock) { held.keys.map { it.removePrefix(PREFIX) }.toSet() }
        dir.listFiles()?.filter { it.name !in keep }?.forEach { it.deleteRecursively() }
    }

    private fun discard(h: Held) {
        h.file?.parentFile?.takeIf { it.parentFile == dir }?.deleteRecursively()
    }

    companion object {
        const val PREFIX = "drop:"
        const val TTL_MS = 15 * 60_000L
        const val MAX_OFFERS = 20
        const val MAX_TEXT_BYTES = 256 * 1024
    }
}
