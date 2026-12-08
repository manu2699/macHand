package app.machand.companion

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.util.Log

/**
 * Bonjour/mDNS advertisement (001, layer 2) so a paired Mac finds the phone after its IP changes. Only a
 * hint: the Mac still checks the certificate pin. The TXT record carries the device id and nothing secret.
 */
class Advertiser(context: Context) {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private var listener: NsdManager.RegistrationListener? = null

    fun start(deviceId: String, port: Int) {
        stop()
        val info = NsdServiceInfo().apply {
            serviceName = "andmac-${deviceId.take(8)}"
            serviceType = SERVICE_TYPE
            setPort(port)
            setAttribute("id", deviceId)
        }
        val l = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(i: NsdServiceInfo) { Log.i("andmac", "advertising ${i.serviceName}") }
            override fun onRegistrationFailed(i: NsdServiceInfo, error: Int) { Log.w("andmac", "advertise failed: $error") }
            override fun onServiceUnregistered(i: NsdServiceInfo) {}
            override fun onUnregistrationFailed(i: NsdServiceInfo, error: Int) {}
        }
        nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, l)
        listener = l
    }

    fun stop() {
        listener?.let { runCatching { nsd.unregisterService(it) } }
        listener = null
    }

    private companion object { const val SERVICE_TYPE = "_andmac._tcp" }
}
