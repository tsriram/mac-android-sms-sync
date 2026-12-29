package com.smsync

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Telephony
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.PermissionChecker
import java.net.Inet4Address
import java.net.Inet6Address
import java.util.concurrent.Executors

/** User-started remote messaging. All lifecycle decisions are made on the main thread. */
class SmsSyncService : Service() {
    companion object {
        private const val TAG = "SmsSyncService"
        internal const val CHANNEL_ID = "smsync_service_channel"
        private const val NOTIFICATION_ID = 1
        private const val PREFS_NAME = "smsync_prefs"
        const val ACTION_START = "com.smsync.action.START_SERVER"
        const val ACTION_STOP = "com.smsync.action.STOP_SERVER"
        const val ACTION_STATUS = "com.smsync.action.STATUS"
        const val EXTRA_SERVER_STATUS = "server_status"

        // Shared across service instances: old cleanup finishes before a replacement binds the port.
        private val worker = Executors.newSingleThreadExecutor { task ->
            Thread(task, "smsync-service").apply { isDaemon = true }
        }
        @Volatile var serverStatus = "Sync paused. Tap Start sync when you are ready."
            private set
        @Volatile var isReadyForPairing = false
            private set
        @Volatile var isRunning = false
            private set
        @Volatile var isClientConnected = false
            private set
    }

    private val main = Handler(Looper.getMainLooper())
    private val connectivity by lazy { getSystemService(ConnectivityManager::class.java) }
    @Volatile private var generation = 0
    @Volatile private var stopping = false
    @Volatile private var session: Session? = null
    private var foreground = false
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private val permissionCheck = object : Runnable {
        override fun run() {
            if (stopping) return
            if (!hasSmsAccess()) finish("SMS access was removed. Allow access to resume.")
            else main.postDelayed(this, 30_000)
        }
    }
    private val addresses = linkedMapOf<Network, String>()
    private var currentAddress: String? = null

    private class Session(val server: LocalServer) {
        var advertiser: MdnsAdvertiser? = null
        var observer: SmsContentObserver? = null
    }

    override fun onBind(intent: Intent): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "SMS sync", NotificationManager.IMPORTANCE_LOW).apply {
                description = "Shows when your phone is available for Mac sync"
            }
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action != ACTION_START) {
            finish("Sync paused. Tap Start sync to resume.")
            return START_NOT_STICKY
        }
        // A stopped instance can briefly receive another start before onDestroy.
        if (stopping) return START_NOT_STICKY
        if (foreground) return START_NOT_STICKY
        try {
            // Promote before any TLS, provider, discovery, or network work.
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTIFICATION_ID, buildNotification("Starting sync…"),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING)
            } else if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, buildNotification("Starting sync…"), 0)
            } else {
                startForeground(NOTIFICATION_ID, buildNotification("Starting sync…"))
            }
            foreground = true
            isRunning = true
            if (!hasSmsAccess()) {
                finish("SMS access is missing. Allow SMS access, then tap Start sync.")
                return START_NOT_STICKY
            }
            publish("Waiting for Wi-Fi. Connect your phone and Mac to the same network.")
            main.postDelayed(permissionCheck, 30_000)
            observeNetworks()
        } catch (e: Exception) {
            Log.e(TAG, "Could not start sync service", e)
            finish("Could not start sync. Reopen SMSync and tap Start sync to retry.")
        }
        // Process death, reboot, force-stop and Android's Stop action require an explicit restart.
        return START_NOT_STICKY
    }

    private fun hasSmsAccess() = PermissionChecker.checkSelfPermission(this, Manifest.permission.READ_SMS) ==
        PermissionChecker.PERMISSION_GRANTED

    private fun isCurrent(ticket: Int) = !stopping && generation == ticket

    private fun observeNetworks() {
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) {
                val usable = properties.linkAddresses.map { it.address }
                    .filter { !it.isLoopbackAddress && !it.isLinkLocalAddress && !it.isAnyLocalAddress }
                val address = (usable.filterIsInstance<Inet4Address>().firstOrNull()
                    ?: usable.filterIsInstance<Inet6Address>().firstOrNull())?.hostAddress
                if (address == null) addresses.remove(network) else addresses[network] = address
                selectNetwork()
            }
            override fun onLost(network: Network) {
                addresses.remove(network)
                selectNetwork()
            }
        }
        networkCallback = callback
        // No INTERNET/VALIDATED requirement: local-only Wi-Fi also supports phone-to-Mac traffic.
        connectivity.registerNetworkCallback(NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(), callback, main)
    }

    private fun selectNetwork() {
        if (stopping) return
        val address = addresses.values.firstOrNull()
        if (currentAddress == address) return
        currentAddress = address
        val ticket = ++generation // Invalidates old requests and queued callbacks immediately.
        isClientConnected = false
        isReadyForPairing = false
        publish(if (address == null) "Waiting for Wi-Fi. Connect your phone and Mac to the same network."
            else "Starting secure sync…")
        worker.execute {
            closeSession()
            if (address != null && isCurrent(ticket)) openSession(address, ticket)
        }
    }

    private fun openSession(address: String, ticket: Int) {
        try {
            if (!hasSmsAccess()) throw SecurityException("SMS permission missing")
            val reader = SmsReader(contentResolver)
            val server = LocalServer(reader, ContactReader(contentResolver) {
                getSharedPreferences(PREFS_NAME, MODE_PRIVATE).getString("contact_number_region", null)
            },
                AuthManager(getSharedPreferences(PREFS_NAME, MODE_PRIVATE)),
                onClientConnected = { connectionChanged(ticket) },
                onClientDisconnected = { connectionChanged(ticket) },
                onDataRequested = { main.post {
                    if (isCurrent(ticket)) {
                        getSharedPreferences(PREFS_NAME, MODE_PRIVATE).edit()
                            .putLong("last_data_request_at", System.currentTimeMillis()).apply()
                        publish("Mac requested data. Check the Mac for sync progress.")
                    }
                } },
                hostname = address,
                isAvailable = { isCurrent(ticket) && hasSmsAccess() },
                hasContactsAccess = { PermissionChecker.checkSelfPermission(this, Manifest.permission.READ_CONTACTS) ==
                    PermissionChecker.PERMISSION_GRANTED },
                onSmsAccessLost = { main.post {
                    if (isCurrent(ticket)) finish("SMS access was removed. Allow access to resume.")
                } },
                codesDelayed = { CompanionAccess.canRequest(this) && CompanionAccess.codesDelayed(this) },
                onLastMacUnpaired = { CompanionAccess.forget(this) })
            val resources = Session(server)
            session = resources // Capture partial initialization for rollback.
            if (!isCurrent(ticket)) { closeSession(); return }
            server.startServer()
            val observer = SmsContentObserver(
                onChanged = { if (isCurrent(ticket)) server.broadcastSyncRequired() },
                dispatch = { task -> worker.execute { if (isCurrent(ticket)) task() } })
            resources.observer = observer
            contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, observer)
            if (!isCurrent(ticket)) { closeSession(); return }
            resources.advertiser = MdnsAdvertiser(this).also { it.register(address) }
            if (!isCurrent(ticket)) { closeSession(); return }
            connectionChanged(ticket)
        } catch (e: Exception) {
            Log.e(TAG, "Could not initialize sync", e)
            closeSession()
            main.post {
                if (isCurrent(ticket)) finish(if (e is SecurityException)
                    "SMS access is unavailable. Allow access and tap Start sync."
                else "Could not start secure sync. Check Wi-Fi and tap Start sync to retry.")
            }
        }
    }

    private fun connectionChanged(ticket: Int) {
        main.post {
            if (isCurrent(ticket)) {
                isReadyForPairing = session != null
                isClientConnected = session?.server?.hasClients == true
                publish(if (isClientConnected) "Connected to Mac" else "Ready for your Mac at ${currentAddress?.let { if (it.contains(':')) "[$it]" else it }}:8484")
            }
        }
    }

    // Only the worker owns resource creation and cleanup. Each cleanup runs even if another fails.
    private fun closeSession() {
        val resources = session ?: return
        session = null
        resources.observer?.cancel()
        resources.observer?.let { observer ->
            runCatching { contentResolver.unregisterContentObserver(observer) }
                .onFailure { Log.w(TAG, "Observer cleanup failed", it) }
        }
        runCatching { resources.server.stop() }.onFailure { Log.w(TAG, "Server cleanup failed", it) }
        runCatching { resources.advertiser?.deregister() }.onFailure { Log.w(TAG, "Discovery cleanup failed", it) }
    }

    private fun finish(reason: String) {
        if (stopping) return
        stopping = true
        generation++
        isRunning = false
        isReadyForPairing = false
        isClientConnected = false
        networkCallback?.let { runCatching { connectivity.unregisterNetworkCallback(it) } }
        networkCallback = null
        main.removeCallbacksAndMessages(null)
        publish(reason)
        foreground = false
        // Do not wait on network I/O before satisfying the platform's stop deadline.
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
        worker.execute { closeSession() }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        finish("Android paused sync. Open SMSync and tap Start sync to resume.")
    }

    override fun onDestroy() {
        finish("Sync stopped. Tap Start sync to resume.")
        super.onDestroy()
    }

    private fun publish(message: String) {
        serverStatus = message
        sendBroadcast(Intent(ACTION_STATUS).setPackage(packageName).putExtra(EXTRA_SERVER_STATUS, message))
        if (foreground && !stopping) getSystemService(NotificationManager::class.java)
            .notify(NOTIFICATION_ID, buildNotification(message))
    }

    private fun buildNotification(message: String): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val pause = PendingIntent.getService(this, 1, Intent(this, SmsSyncService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("SMSync available for Mac")
            .setContentText(message).setSmallIcon(R.drawable.ic_stat_smsync)
            .setContentIntent(open).addAction(0, "Pause sync", pause)
            .setOngoing(true).setSilent(true).setOnlyAlertOnce(true).build()
    }
}
