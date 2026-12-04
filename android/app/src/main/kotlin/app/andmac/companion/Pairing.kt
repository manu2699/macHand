package app.andmac.companion

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.URLEncoder
import java.security.SecureRandom
import java.util.UUID

/** Persistent per-install identity: device id and bearer pairing token (P0: static, not one-time). */
class Identity(context: Context) {
    private val prefs = context.getSharedPreferences("andmac", Context.MODE_PRIVATE)
    val deviceId: String = prefs.getString("device_id", null) ?: UUID.randomUUID().toString().also {
        prefs.edit().putString("device_id", it).apply()
    }
    val token: String = prefs.getString("token", null) ?: ByteArray(16).also { SecureRandom().nextBytes(it) }
        .joinToString("") { "%02x".format(it) }.also { prefs.edit().putString("token", it).apply() }
}

/**
 * Pairing payload (also what the QR encodes and what the Mac P0 client accepts pasted):
 * `andmac://pair?v=1&id=<deviceId>&fp=<sha256 hex>&code=<token>&addr=<ip:port>,<ip:port>&name=<device name>`
 */
object Pairing {
    fun localAddresses(): List<String> = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .filterIsInstance<Inet4Address>()
            .map { it.hostAddress!! }
    }.getOrDefault(emptyList())

    fun payload(deviceId: String, name: String, fingerprint: String, token: String, port: Int): String {
        fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
        val addr = localAddresses().joinToString(",") { "$it:$port" }
        return "andmac://pair?v=1&id=${enc(deviceId)}&fp=$fingerprint&code=$token&addr=${enc(addr)}&name=${enc(name)}"
    }

    fun qr(text: String, size: Int = 640): Bitmap {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size)
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        for (x in 0 until size) for (y in 0 until size) bmp.setPixel(x, y, if (m[x, y]) Color.BLACK else Color.WHITE)
        return bmp
    }
}
