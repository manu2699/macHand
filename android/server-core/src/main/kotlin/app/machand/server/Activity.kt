package app.machand.server

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.util.concurrent.atomic.AtomicLong

/** A file moving between the phone and a Mac right now. */
data class ActiveTransfer(val id: Long, val name: String, val toPhone: Boolean, val done: Long, val total: Long)

/** Where a connected Mac is looking: its folder on screen, and whether it came in over the cable. */
data class MacView(val folder: java.io.File?, val usb: Boolean)

/** What the Mac is copying right now, for the phone's Home screen. Previews and thumbnails are not counted. */
class TransferActivity {
    private val ids = AtomicLong()
    private val _active = MutableStateFlow<List<ActiveTransfer>>(emptyList())
    val active: StateFlow<List<ActiveTransfer>> get() = _active

    private val moved = java.util.concurrent.atomic.AtomicLong()

    /** Bytes that have moved since the server started; two readings a second apart give the speed. */
    val bytesMoved: Long get() = moved.get()

    inner class Handle(private val id: Long, private var seen: Long) {
        private var last = 0L
        /** Progress is told at most a few times a second. */
        fun progress(done: Long) {
            if (done > seen) { moved.addAndGet(done - seen); seen = done }
            val now = System.nanoTime()
            if (now - last < 250_000_000L) return
            last = now
            _active.update { l -> l.map { if (it.id == id) it.copy(done = done) else it } }
        }
        fun finish() = _active.update { l -> l.filter { it.id != id } }
    }

    fun begin(name: String, toPhone: Boolean, total: Long, done: Long = 0): Handle {
        val id = ids.incrementAndGet()
        _active.update { it + ActiveTransfer(id, name, toPhone, done, total) }
        return Handle(id, done)
    }
}
