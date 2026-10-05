package com.smsync

import android.content.Context
import android.net.wifi.WifiManager
import java.net.InetAddress
import javax.jmdns.JmDNS
import javax.jmdns.ServiceInfo

/** Owned by the service worker; failures propagate so startup can roll back. */
class MdnsAdvertiser(private val context: Context) {
    private var jmdns: JmDNS? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    fun register(address: String, port: Int = 8484) {
        check(jmdns == null)
        try {
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicastLock = wifi.createMulticastLock("smsync-discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
            val dns = JmDNS.create(InetAddress.getByName(address), "SMSync")
            jmdns = dns // Retain the socket even if registration fails.
            dns.registerService(ServiceInfo.create("_smsync._tcp.local.", "SMSync-${android.os.Build.MODEL}", port,
                0, 0, mapOf("syncmode" to "background", "fingerprint" to TlsIdentity.fingerprint())))
        } catch (error: Exception) {
            deregister()
            throw error
        }
    }

    fun deregister() {
        val dns = jmdns
        jmdns = null
        try {
            dns?.close()
        } finally {
            val lock = multicastLock
            multicastLock = null
            if (lock?.isHeld == true) lock.release()
        }
    }
}
