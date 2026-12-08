package app.machand.server

import java.net.URI
import java.net.URLDecoder
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/** What a Mac's QR says (001): `andmac://mac?v=3&fp=<sha256 hex>&code=<hex>&name=<mac name>`. */
data class MacCode(val fingerprint: String, val code: String, val name: String) {
    /** Shows the Mac that this phone read its code, and binds that to the two certificates in use. */
    fun proof(serverFingerprint: String): String {
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(code.toByteArray(), "HmacSHA256")) }
        return mac.doFinal("andmac-pair-v3\n$serverFingerprint\n$fingerprint".toByteArray())
            .joinToString("") { "%02x".format(it) }
    }

    companion object {
        /** Null if [text] is not a Mac's pairing code. */
        fun parse(text: String): MacCode? {
            val uri = runCatching { URI(text.trim()) }.getOrNull() ?: return null
            if (uri.scheme != "andmac" || uri.host != "mac") return null
            val query = runCatching {
                uri.rawQuery.orEmpty().split('&').associate {
                    it.substringBefore('=') to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
                }
            }.getOrNull() ?: return null
            val fp = query["fp"]?.lowercase() ?: return null
            val code = query["code"] ?: return null
            if (query["v"] != "3" || !fp.matches(Regex("[0-9a-f]{64}")) || !code.matches(Regex("[0-9a-f]{32}"))) return null
            return MacCode(fp, code, query["name"]?.takeIf { it.isNotBlank() }?.take(64) ?: "Mac")
        }
    }
}
