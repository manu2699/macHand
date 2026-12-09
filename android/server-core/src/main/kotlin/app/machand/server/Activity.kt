package app.machand.server

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import java.util.concurrent.atomic.AtomicLong

/** A file moving between the phone and a Mac right now. */
data class ActiveTransfer(val id: Long, val name: String, val toPhone: Boolean, val done: Long, val total: Long)

/** What the Mac is copying right now, for the phone's Home screen. Previews and thumbnails are not counted. */
class TransferActivity {
    private val ids = AtomicLong()
    private val _active = MutableStateFlow<List<ActiveTransfer>>(emptyList())
    val active: StateFlow<List<ActiveTransfer>> get() = _active

    inner class Handle(private val id: Long) {
        private var last = 0L
        /** Progress is told at most a few times a second. */
        fun progress(done: Long) {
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
        return Handle(id)
    }
}
