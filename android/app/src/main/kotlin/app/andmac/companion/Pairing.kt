package app.andmac.companion

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import app.andmac.server.FilePeerStore
import app.andmac.server.PairingManager
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.io.File
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.URLEncoder
import java.util.UUID

/** Persistent per-install device id. */
class Identity(context: Context) {
    private val prefs = context.getSharedPreferences("andmac", Context.MODE_PRIVATE)
    val deviceId: String = prefs.getString("device_id", null) ?: UUID.randomUUID().toString().also {
        prefs.edit().putString("device_id", it).apply()
    }
    init { prefs.edit().remove("token").apply() }   // P0 static bearer token is gone
}

/** One [PairingManager] per process, shared by the server (verifies) and the UI (issues codes, unpairs). */
object Pairings {
    @Volatile private var instance: PairingManager? = null
    fun get(context: Context): PairingManager = instance ?: synchronized(this) {
        instance ?: PairingManager(FilePeerStore(File(context.applicationContext.filesDir, "paired-macs"))).also { instance = it }
    }
}

/**
 * Pairing payload (what the QR encodes; the Mac accepts it pasted):
 * `andmac://pair?v=2&id=<deviceId>&fp=<sha256 hex>&code=<one-time code>&addr=<ip:port>,<ip:port>&name=<device name>`
 */
object Pairing {
    fun localAddresses(): List<String> = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .filterIsInstance<Inet4Address>()
            .map { it.hostAddress!! }
    }.getOrDefault(emptyList())

    fun payload(deviceId: String, name: String, fingerprint: String, code: String, port: Int): String {
        fun enc(s: String) = URLEncoder.encode(s, "UTF-8")
        val addr = localAddresses().joinToString(",") { "$it:$port" }
        return "andmac://pair?v=2&id=${enc(deviceId)}&fp=$fingerprint&code=$code&addr=${enc(addr)}&name=${enc(name)}"
    }

    fun qr(text: String, size: Int = 640): Bitmap {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size)
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        for (x in 0 until size) for (y in 0 until size) bmp.setPixel(x, y, if (m[x, y]) Color.BLACK else Color.WHITE)
        return bmp
    }
}
