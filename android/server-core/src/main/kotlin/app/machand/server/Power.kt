package app.machand.server

/** How hard the phone works for the Macs connected to it (008). */
enum class Power { IDLE, ACTIVE }

/** A Mac's own request for how its event stream is served: `GET /events?mode=idle|active`; missing means active. */
fun streamIsActive(mode: String?): Boolean = mode?.lowercase() != "idle"

/** Idle event streams send an empty frame this often, so a Mac that left is noticed and a Mac that stays is sure. */
const val IDLE_HEARTBEAT_MS = 90_000L
