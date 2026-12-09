package app.machand.server

/** How hard the phone works for the Macs connected to it (008). */
enum class Power { IDLE, ACTIVE }

/** A Mac's own request for how its event stream is served: `GET /events?mode=idle|active`; missing means active. */
fun streamIsActive(mode: String?): Boolean = mode?.lowercase() != "idle"

/** Idle event streams send an empty frame this often, so a Mac that left is noticed and a Mac that stays is sure. */
const val IDLE_HEARTBEAT_MS = 90_000L

/**
 * Works out [Power] from the open active streams and whether a transfer is moving. Every change and the
 * recomputation happen under one lock, so a late thread can never write a stale value over a newer one (008).
 */
internal class PowerTracker(private val onFirstActive: () -> Unit = {}) {
    private val lock = Any()
    private var activeStreams = 0
    private var transferring = false
    private var seenActive = false
    private val _power = kotlinx.coroutines.flow.MutableStateFlow(Power.IDLE)
    val power: kotlinx.coroutines.flow.StateFlow<Power> get() = _power

    fun activeStream(delta: Int) = update { activeStreams += delta }
    fun transfers(moving: Boolean) = update { transferring = moving }

    private fun update(change: () -> Unit) {
        var first = false
        synchronized(lock) {
            change()
            val now = if (activeStreams > 0 || transferring) Power.ACTIVE else Power.IDLE
            _power.value = now
            if (now == Power.ACTIVE && !seenActive) { seenActive = true; first = true }
        }
        if (first) runCatching(onFirstActive)
    }
}
