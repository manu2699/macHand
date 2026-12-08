package app.machand.server

import java.io.File
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

data class PairedPeer(val fingerprint: String, val name: String, val pairedAtMs: Long)

interface PeerStore {
    fun all(): List<PairedPeer>
    fun add(peer: PairedPeer)
    fun remove(fingerprint: String)
}

/** One peer per line: `fingerprint \t pairedAtMs \t base64(name)`. Written via temp file + rename. */
class FilePeerStore(private val file: File) : PeerStore {
    @Synchronized
    override fun all(): List<PairedPeer> = if (!file.exists()) emptyList() else file.readLines().mapNotNull { line ->
        val p = line.split('\t')
        if (p.size != 3) null
        else PairedPeer(p[0], String(Base64.getDecoder().decode(p[2])), p[1].toLongOrNull() ?: 0)
    }

    @Synchronized
    override fun add(peer: PairedPeer) = write(all().filter { it.fingerprint != peer.fingerprint } + peer)

    @Synchronized
    override fun remove(fingerprint: String) = write(all().filter { it.fingerprint != fingerprint })

    private fun write(peers: List<PairedPeer>) {
        file.parentFile?.mkdirs()
        val tmp = File(file.path + ".tmp")
        tmp.writeText(peers.joinToString("") {
            "${it.fingerprint}\t${it.pairedAtMs}\t${Base64.getEncoder().encodeToString(it.name.toByteArray())}\n"
        })
        check(tmp.renameTo(file)) { "cannot write paired list" }
    }
}

/**
 * Pairing state (001): a one-time code with a short TTL opens a pairing window; redeeming it records the
 * client's certificate fingerprint. The code dies on first success, on expiry, or after [MAX_ATTEMPTS] misses.
 */
class PairingManager(private val store: PeerStore, private val clock: () -> Long = System::currentTimeMillis) {
    private var code: String? = null
    private var expiresAt = 0L
    private var misses = 0
    /** The Mac whose QR this phone scanned; only that certificate may confirm. */
    private var scanned: Pair<MacCode, Long>? = null

    @Synchronized
    fun startPairing(ttlMs: Long = DEFAULT_TTL_MS): String {
        val c = ByteArray(16).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
        code = c; expiresAt = clock() + ttlMs; misses = 0
        return c
    }

    @Synchronized
    fun cancelPairing() { code = null; scanned = null }

    /** The owner scanned [mac]'s QR and allowed it: wait for that Mac to connect. */
    @Synchronized
    fun expectScan(mac: MacCode, ttlMs: Long = DEFAULT_TTL_MS) { scanned = mac to clock() + ttlMs }

    @Synchronized
    fun expects(fingerprint: String): Boolean =
        scanned?.let { (mac, until) -> mac.fingerprint == fingerprint && clock() < until } == true

    /**
     * Pairs the scanned Mac, once, and returns the proof that this phone read its QR, which is what lets the Mac
     * pin [serverFingerprint]. Null if this certificate is not the one scanned, or too late.
     */
    @Synchronized
    fun confirmScan(fingerprint: String, name: String, serverFingerprint: String): String? {
        if (!expects(fingerprint)) return null
        val mac = scanned!!.first
        scanned = null
        store.add(PairedPeer(fingerprint, name.ifBlank { mac.name }.take(64), clock()))
        return mac.proof(serverFingerprint)
    }

    val windowOpen: Boolean
        @Synchronized get() = code != null && clock() < expiresAt

    fun isPaired(fingerprint: String): Boolean = store.all().any { it.fingerprint == fingerprint }

    fun peers(): List<PairedPeer> = store.all()

    @Synchronized
    fun redeem(sent: String, fingerprint: String, name: String): Boolean {
        val expected = code ?: return false
        if (clock() >= expiresAt) { code = null; return false }
        if (!MessageDigest.isEqual(sent.toByteArray(), expected.toByteArray())) {
            if (++misses >= MAX_ATTEMPTS) code = null
            return false
        }
        code = null
        store.add(PairedPeer(fingerprint, name.take(64), clock()))
        return true
    }

    @Synchronized
    fun unpair(fingerprint: String) {
        if (scanned?.first?.fingerprint == fingerprint) scanned = null
        store.remove(fingerprint)
    }

    companion object {
        const val DEFAULT_TTL_MS = 120_000L
        const val MAX_ATTEMPTS = 5
    }
}
