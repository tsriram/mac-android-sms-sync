package com.smsync

import android.Manifest
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.net.Uri
import android.provider.Settings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.Button
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.app.NotificationManagerCompat
import com.google.android.material.card.MaterialCardView
import java.util.Date
import java.util.Locale

class MainActivity : AppCompatActivity() {

    private lateinit var permissionActions: android.view.View
    private lateinit var btnGrantSms: Button
    private lateinit var tvConnectionState: TextView
    private lateinit var tvServerStatus: TextView
    private lateinit var statusDot: android.view.View
    private lateinit var tvSmsCount: TextView
    private lateinit var tvContactCount: TextView
    private lateinit var tvLastSync: TextView
    private lateinit var cardPin: MaterialCardView
    private lateinit var tvPin: TextView
    private lateinit var tvPinHint: TextView

    private lateinit var work: ActivityWorkModel
    private var receiverRegistered = false
    private var startPending = false
    private var revoking = false
    private var pairingInProgress = false
    private var optionalExpanded = false
    private var permissionRequestCode = 0
    private var codeRequestPending = false
    private val codeAccessDialog = registerForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.StartIntentSenderForResult()) { finishCodeRequest() }
    private val uiHandler = Handler(Looper.getMainLooper())

    private val statusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val status = intent.getStringExtra(SmsSyncService.EXTRA_SERVER_STATUS)
            if (status != null) {
                tvServerStatus.text = status
            }
            startPending = false
            refreshStatusUi()
        }
    }

    private val refreshRunnable = object : Runnable {
        override fun run() {
            refreshStatusUi()
            refreshCounts()
            uiHandler.postDelayed(this, 3_000)
        }
    }

    private val pairingRefreshRunnable = object : Runnable {
        override fun run() {
            work.refreshPairingCode()
            work.security.value?.let { renderPairingCode(it) }
            uiHandler.postDelayed(this, 1_000)
        }
    }

    companion object {
        private const val SMS_PERMISSION_CODE = 1001
        private const val CONTACTS_PERMISSION_CODE = 1002
        private const val NOTIFICATIONS_PERMISSION_CODE = 1003
        private const val PREFS_NAME = "smsync_prefs"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        for (id in listOf(R.id.tv_setup_step, R.id.pairing_heading, R.id.stats_heading, R.id.codes_heading, R.id.tv_connection_state)) {
            androidx.core.view.ViewCompat.setAccessibilityHeading(findViewById(id), true)
        }
        for (id in listOf(R.id.tv_sms_count_group, R.id.tv_contact_count_group, R.id.tv_last_sync_group)) {
            androidx.core.view.ViewCompat.setScreenReaderFocusable(findViewById(id), true)
        }
        optionalExpanded = savedInstanceState?.getBoolean("optionalExpanded") ?: false
        permissionRequestCode = savedInstanceState?.getInt("permissionRequestCode") ?: 0

        permissionActions = findViewById(R.id.permission_actions)
        btnGrantSms = findViewById(R.id.btn_grant_sms)
        tvConnectionState = findViewById(R.id.tv_connection_state)
        tvServerStatus = findViewById(R.id.tv_server_status)
        statusDot = findViewById(R.id.status_dot)
        tvSmsCount = findViewById(R.id.tv_sms_count)
        tvContactCount = findViewById(R.id.tv_contact_count)
        tvLastSync = findViewById(R.id.tv_last_sync)
        cardPin = findViewById(R.id.card_pin)
        tvPin = findViewById(R.id.tv_pin)
        tvPinHint = findViewById(R.id.tv_pin_hint)

        findViewById<Button>(R.id.btn_contact_region).setOnClickListener { chooseContactRegion() }
        updateContactRegion()
        btnGrantSms.setOnClickListener { requestAccess(Manifest.permission.READ_SMS, SMS_PERMISSION_CODE) }
        findViewById<Button>(R.id.btn_optional_access).setOnClickListener {
            optionalExpanded = !optionalExpanded
            refreshPermissionsUi()
        }
        findViewById<Button>(R.id.btn_contacts_access).setOnClickListener {
            requestAccess(Manifest.permission.READ_CONTACTS, CONTACTS_PERMISSION_CODE)
        }
        findViewById<Button>(R.id.btn_notifications_access).setOnClickListener {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasAccess(Manifest.permission.POST_NOTIFICATIONS)) {
                requestAccess(Manifest.permission.POST_NOTIFICATIONS, NOTIFICATIONS_PERMISSION_CODE)
            } else { openPermissionSettings(Manifest.permission.POST_NOTIFICATIONS) }
        }
        findViewById<Button>(R.id.btn_pair_pin).setOnClickListener { showPairingPin() }
        findViewById<Button>(R.id.btn_regenerate_code).setOnClickListener {
            val active = work.security.value?.let { it.code != null && it.remainingMillis() > 0 } == true
            if (active) {
                androidx.appcompat.app.AlertDialog.Builder(this)
                    .setTitle(R.string.pairing_replace_title)
                    .setMessage(R.string.pairing_replace_message)
                    .setNegativeButton(android.R.string.cancel, null)
                    .setPositiveButton(R.string.pairing_new_code) { _, _ -> regeneratePairingCode() }
                    .show()
            } else { regeneratePairingCode() }
        }
        findViewById<Button>(R.id.btn_sync).setOnClickListener {
            if (SmsSyncService.isRunning) {
                SyncRestart.setWanted(this, false)
                stopService(Intent(this, SmsSyncService::class.java))
            } else {
                startSyncService()
            }
        }

        findViewById<Button>(R.id.btn_allow_codes).setOnClickListener { requestCodeAccess() }
        findViewById<Button>(R.id.btn_revoke_devices).setOnClickListener { work.loadPairedMacs() }
        work = androidx.lifecycle.ViewModelProvider(this)[ActivityWorkModel::class.java]
        work.counts.observe(this) { counts ->
            tvSmsCount.text = counts.sms?.let { formatCount(it) } ?: getString(R.string.count_unknown)
            tvContactCount.text = counts.contacts?.let { formatCount(it) } ?: getString(R.string.count_unknown)
            renderCodeAccess(counts.codesDelayed)
        }
        work.security.observe(this) { state ->
            revoking = state.revoking
            pairingInProgress = state.busy && !state.revoking
            refreshStatusUi()
            renderPairingCode(state)
            state.message?.let {
                Toast.makeText(this, it, Toast.LENGTH_LONG).show()
                work.consumeMessage()
            }
        }
        work.pairedMacs.observe(this) { macs ->
            if (macs != null) { work.consumePairedMacs(); showPairedMacs(macs) }
        }
        registerStatusReceiver()
        refreshStatusUi()
    }

    private fun showPairedMacs(macs: List<AuthManager.PairedMac>) {
        val dialog = androidx.appcompat.app.AlertDialog.Builder(this).setTitle(R.string.paired_macs_title)
            .setNegativeButton(R.string.paired_macs_close, null)
        if (macs.isEmpty()) {
            dialog.setMessage(R.string.paired_macs_none).show()
            return
        }
        fun date(at: Long) = android.text.format.DateUtils.getRelativeTimeSpanString(at,
            System.currentTimeMillis(), android.text.format.DateUtils.MINUTE_IN_MILLIS).toString()
        fun name(mac: AuthManager.PairedMac) = mac.name ?: getString(R.string.paired_mac_unnamed)
        val rows = macs.map { mac ->
            name(mac) + "\n" + (mac.seenAt?.let { getString(R.string.paired_mac_seen, date(it)) }
                ?: mac.pairedAt?.let { getString(R.string.paired_mac_paired, date(it)) }
                ?: getString(R.string.paired_mac_unknown))
        }
        dialog.setItems(rows.toTypedArray()) { _, index ->
            androidx.appcompat.app.AlertDialog.Builder(this)
                .setTitle(getString(R.string.revoke_mac_title, name(macs[index])))
                .setMessage(R.string.revoke_mac_message)
                .setNegativeButton(android.R.string.cancel, null)
                .setPositiveButton(R.string.revoke_mac_confirm) { _, _ -> work.revokeMac(macs[index].id) }
                .show()
        }.setNeutralButton(R.string.remove_paired_macs) { _, _ -> confirmRemoveAll() }.show()
    }

    private fun confirmRemoveAll() {
        androidx.appcompat.app.AlertDialog.Builder(this)
            .setTitle(R.string.revoke_macs_title)
            .setMessage(R.string.revoke_macs_message)
            .setNegativeButton(android.R.string.cancel, null)
            .setPositiveButton(R.string.revoke_macs_confirm) { _, _ ->
                SyncRestart.setWanted(this, false)
                stopService(Intent(this, SmsSyncService::class.java))
                work.revokeAll()
            }.show()
    }

    override fun onStart() {
        super.onStart()
        // Opening the app is enough to resume sync that Android stopped.
        SyncRestart.resume(this)
        uiHandler.post(refreshRunnable)
        uiHandler.post(pairingRefreshRunnable)
    }

    override fun onStop() {
        super.onStop()
        uiHandler.removeCallbacks(refreshRunnable)
        uiHandler.removeCallbacks(pairingRefreshRunnable)
        work.stopVisibleWork()
    }

    override fun onResume() {
        super.onResume()
        refreshStatusUi()
    }

    override fun onDestroy() {
        uiHandler.removeCallbacksAndMessages(null)
        if (receiverRegistered) {
            unregisterReceiver(statusReceiver)
            receiverRegistered = false
        }
        super.onDestroy()
    }

    private fun registerStatusReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter(SmsSyncService.ACTION_STATUS)
        // Compat enforces the same private-sender rule on Android 12 and older.
        ContextCompat.registerReceiver(this, statusReceiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        receiverRegistered = true
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean("optionalExpanded", optionalExpanded)
        outState.putInt("permissionRequestCode", permissionRequestCode)
        super.onSaveInstanceState(outState)
    }

    private fun hasAccess(permission: String): Boolean =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    private fun needsSettings(permission: String): Boolean =
        !hasAccess(permission) && getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
            .getBoolean("permission_answered_$permission", false) &&
            !ActivityCompat.shouldShowRequestPermissionRationale(this, permission)

    private fun notificationsEnabled(): Boolean {
        val channel = getSystemService(NotificationManager::class.java)
            .getNotificationChannel(SmsSyncService.CHANNEL_ID)
        return NotificationManagerCompat.from(this).areNotificationsEnabled() &&
            channel?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun refreshPermissionsUi() {
        val smsAllowed = hasAccess(Manifest.permission.READ_SMS)
        permissionActions.visibility = if (smsAllowed) android.view.View.GONE else android.view.View.VISIBLE
        btnGrantSms.setText(if (needsSettings(Manifest.permission.READ_SMS)) R.string.open_sms_settings else R.string.grant_sms_permission)
        btnGrantSms.isEnabled = permissionRequestCode == 0
        findViewById<TextView>(R.id.tv_sms_permission_status).apply {
            setText(if (needsSettings(Manifest.permission.READ_SMS)) R.string.sms_denied_settings else R.string.sms_denied_retry)
            visibility = if (getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
                .getBoolean("permission_answered_${Manifest.permission.READ_SMS}", false) ||
                ActivityCompat.shouldShowRequestPermissionRationale(this@MainActivity, Manifest.permission.READ_SMS)) {
                android.view.View.VISIBLE
            } else { android.view.View.GONE }
        }
        findViewById<Button>(R.id.btn_optional_access).apply {
            visibility = if (smsAllowed) android.view.View.VISIBLE else android.view.View.GONE
            setText(if (optionalExpanded) R.string.optional_access_hide else R.string.optional_access_show)
            androidx.core.view.ViewCompat.setStateDescription(this,
                getString(if (optionalExpanded) R.string.access_expanded else R.string.access_collapsed))
        }
        findViewById<android.view.View>(R.id.optional_access).visibility =
            if (smsAllowed && optionalExpanded) android.view.View.VISIBLE else android.view.View.GONE

        val contactsAllowed = hasAccess(Manifest.permission.READ_CONTACTS)
        findViewById<TextView>(R.id.tv_contacts_access).text = getString(
            if (contactsAllowed) R.string.contacts_access_allowed else R.string.contacts_access_help) +
            if (needsSettings(Manifest.permission.READ_CONTACTS)) "\n" + getString(R.string.optional_denied_settings) else ""
        findViewById<Button>(R.id.btn_contacts_access).apply {
            setText(if (contactsAllowed || needsSettings(Manifest.permission.READ_CONTACTS)) R.string.open_contacts_settings else R.string.allow_contacts)
            isEnabled = permissionRequestCode == 0
        }
        val notificationsAllowed = notificationsEnabled()
        val notificationSettings = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            hasAccess(Manifest.permission.POST_NOTIFICATIONS) || needsSettings(Manifest.permission.POST_NOTIFICATIONS)
        findViewById<TextView>(R.id.tv_notifications_access).text = getString(
            if (notificationsAllowed) R.string.notifications_access_allowed else R.string.notifications_access_help) +
            if (!notificationsAllowed && notificationSettings) "\n" + getString(R.string.optional_denied_settings) else ""
        findViewById<Button>(R.id.btn_notifications_access).apply {
            setText(if (notificationSettings) R.string.open_notification_settings else R.string.allow_notifications)
            isEnabled = permissionRequestCode == 0
        }

        val (title, detail) = when {
            !smsAllowed -> R.string.setup_sms_step to R.string.setup_sms_help
            startPending -> R.string.setup_starting_step to R.string.setup_starting_help
            !SmsSyncService.isRunning -> R.string.setup_start_step to R.string.setup_start_help
            !SmsSyncService.isReadyForPairing -> R.string.setup_network_step to R.string.setup_network_help
            SmsSyncService.isClientConnected -> R.string.setup_connected_step to R.string.setup_connected_help
            else -> R.string.setup_pair_step to R.string.setup_pair_help
        }
        findViewById<TextView>(R.id.tv_setup_step).setText(title)
        findViewById<TextView>(R.id.tv_setup_help).setText(detail)
    }

    private fun requestAccess(permission: String, requestCode: Int) {
        if (permissionRequestCode != 0) return
        // The visible disclosure/rationale precedes this explicit user action.
        if (hasAccess(permission) || needsSettings(permission)) {
            openPermissionSettings(permission)
            return
        }
        permissionRequestCode = requestCode
        refreshPermissionsUi()
        try {
            ActivityCompat.requestPermissions(this, arrayOf(permission), requestCode)
        } catch (_: RuntimeException) {
            permissionRequestCode = 0
            refreshPermissionsUi()
            Toast.makeText(this, R.string.permission_request_failed, Toast.LENGTH_LONG).show()
        }
    }

    private fun openPermissionSettings(permission: String) {
        val intent = if (permission == Manifest.permission.POST_NOTIFICATIONS) {
            val channel = getSystemService(NotificationManager::class.java)
                .getNotificationChannel(SmsSyncService.CHANNEL_ID)
            if (channel?.importance == NotificationManager.IMPORTANCE_NONE) {
                Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, SmsSyncService.CHANNEL_ID)
            } else { Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName) }
        } else { Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")) }
        try { startActivity(intent) }
        catch (_: ActivityNotFoundException) {
            Toast.makeText(this, R.string.settings_unavailable, Toast.LENGTH_LONG).show()
        }
    }

    private fun refreshStatusUi() {
        refreshPermissionsUi()
        val allowed = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
        findViewById<Button>(R.id.btn_sync).apply {
            setText(if (SmsSyncService.isRunning) R.string.pause_sync else R.string.start_sync)
            isEnabled = allowed && !startPending && !revoking && (SmsSyncService.isRunning || !pairingInProgress)
        }
        findViewById<Button>(R.id.btn_pair_pin).isEnabled = allowed && SmsSyncService.isReadyForPairing && !revoking && !pairingInProgress
        findViewById<Button>(R.id.btn_revoke_devices).isEnabled = !revoking && !pairingInProgress
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            work.hidePairingCode()
            cardPin.visibility = android.view.View.GONE
            tvPin.text = ""
            permissionActions.visibility = android.view.View.VISIBLE
            tvConnectionState.setText(R.string.permission_missing)
            tvServerStatus.text = getString(R.string.status_server_stopped)
            setStatusDot(ContextCompat.getColor(this, R.color.status_red))
            return
        }

        permissionActions.visibility = android.view.View.GONE
        if (!SmsSyncService.isReadyForPairing) {
            work.hidePairingCode()
            cardPin.visibility = android.view.View.GONE
            tvPin.text = ""
        }

        val connected = SmsSyncService.isClientConnected

        tvConnectionState.setText(when {
            !SmsSyncService.isRunning -> R.string.sync_paused
            connected -> R.string.sync_connected
            else -> R.string.sync_enabled
        })
        setStatusDot(
            when {
                connected -> ContextCompat.getColor(this, R.color.status_green) // authenticated live connection
                else -> ContextCompat.getColor(this, R.color.status_gray)      // gray
            }
        )

        tvServerStatus.text = SmsSyncService.serverStatus
        updateLastSyncLabel()
    }

    private fun refreshCounts() { work.refreshCounts() }

    private fun updateLastSyncLabel() {
        val lastRequest = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
            .getLong("last_data_request_at", 0L)
        tvLastSync.text = when {
            lastRequest <= 0L -> getString(R.string.last_request_never)
            else -> {
                val date = Date(lastRequest)
                getString(R.string.last_request_at,
                    android.text.format.DateFormat.getDateFormat(this).format(date),
                    android.text.format.DateFormat.getTimeFormat(this).format(date))
            }
        }
    }

    private fun formatCount(count: Int): String = java.text.NumberFormat.getIntegerInstance().format(count)

    private fun setStatusDot(color: Int) {
        statusDot.background.setTint(color)
    }

    private fun startSyncService() {
        startPending = true
        SyncRestart.setWanted(this, true)
        refreshStatusUi()
        try {
            startForegroundService(Intent(this, SmsSyncService::class.java).setAction(SmsSyncService.ACTION_START))
            // The service broadcasts its actual state; never infer success from this call.
            uiHandler.postDelayed({ startPending = false; refreshStatusUi() }, 5_000)
        } catch (error: RuntimeException) {
            startPending = false
            refreshStatusUi()
            Toast.makeText(this, R.string.sync_start_failed, Toast.LENGTH_LONG).show()
        }
    }

    private fun updateContactRegion() {
        val country = getSharedPreferences(PREFS_NAME, MODE_PRIVATE).getString("contact_number_region", null)
        findViewById<Button>(R.id.btn_contact_region).text = if (country == null) {
            getString(R.string.contact_region_not_set)
        } else {
            getString(R.string.contact_region_selected, Locale.Builder().setRegion(country).build().displayCountry)
        }
    }

    private fun chooseContactRegion() {
        val countries = Locale.getISOCountries().sortedBy { Locale.Builder().setRegion(it).build().displayCountry }
        val choices = listOf(getString(R.string.contact_region_none)) + countries.map { Locale.Builder().setRegion(it).build().displayCountry }
        val prefs = getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
        val current = prefs.getString("contact_number_region", null)
        val selected = if (current == null) 0 else countries.indexOf(current) + 1
        androidx.appcompat.app.AlertDialog.Builder(this)
            .setTitle(R.string.contact_region_title)
            .setSingleChoiceItems(choices.toTypedArray(), selected) { dialog, index ->
                prefs.edit().putString("contact_number_region", if (index == 0) null else countries[index - 1]).apply()
                updateContactRegion()
                dialog.dismiss()
                Toast.makeText(this, R.string.contact_region_saved, Toast.LENGTH_LONG).show()
            }
            .setNegativeButton(android.R.string.cancel, null)
            .show()
    }

    private fun renderCodeAccess(delayed: Boolean) {
        findViewById<android.view.View>(R.id.card_codes).visibility =
            if (delayed) android.view.View.VISIBLE else android.view.View.GONE
        val available = CompanionAccess.canRequest(this)
        findViewById<TextView>(R.id.tv_codes_help).setText(if (available) R.string.codes_help else R.string.codes_unavailable)
        findViewById<Button>(R.id.btn_allow_codes).apply {
            visibility = if (available) android.view.View.VISIBLE else android.view.View.GONE
            isEnabled = !codeRequestPending
        }
    }

    private fun requestCodeAccess() {
        if (codeRequestPending || Build.VERSION.SDK_INT < 37 || !CompanionAccess.canRequest(this)) return
        codeRequestPending = true
        findViewById<Button>(R.id.btn_allow_codes).isEnabled = false
        CompanionAccess.request(this, onDialog = { sender ->
            if (isDestroyed) return@request
            try { codeAccessDialog.launch(androidx.activity.result.IntentSenderRequest.Builder(sender).build()) }
            catch (_: RuntimeException) { finishCodeRequest() }
        }, onDone = { allowed ->
            if (isDestroyed) return@request
            finishCodeRequest()
            if (allowed) SmsSyncService.announceChange()
            Toast.makeText(this, if (allowed) R.string.codes_allowed else R.string.codes_not_allowed, Toast.LENGTH_LONG).show()
        })
    }

    private fun finishCodeRequest() {
        codeRequestPending = false
        findViewById<Button>(R.id.btn_allow_codes).isEnabled = true
        refreshCounts()
    }

    private fun showPairingPin() {
        if (SmsSyncService.isReadyForPairing && !revoking) work.showPairingCode()
    }

    private fun regeneratePairingCode() {
        if (SmsSyncService.isReadyForPairing && !revoking) work.showPairingCode(regenerate = true)
    }

    private fun renderPairingCode(state: ActivityWorkModel.SecurityState) {
        val ready = SmsSyncService.isReadyForPairing && hasAccess(Manifest.permission.READ_SMS) && !state.revoking
        val seconds = (state.remainingMillis() + 999) / 1_000
        val active = state.code != null && seconds > 0
        val visible = ready && (state.code != null || state.codeNotice != null)
        cardPin.visibility = if (visible) android.view.View.VISIBLE else android.view.View.GONE
        findViewById<android.widget.ImageView>(R.id.pairing_qr).apply {
            setImageBitmap(if (ready && active) state.qr else null)
            visibility = if (ready && active && state.qr != null) android.view.View.VISIBLE else android.view.View.GONE
        }
        tvPin.text = if (ready && active) state.code else ""
        tvPin.visibility = if (ready && active) android.view.View.VISIBLE else android.view.View.GONE
        findViewById<TextView>(R.id.tv_pin_expiry).apply {
            text = if (active) getString(R.string.pairing_expires, seconds / 60, seconds % 60)
                else if (state.codeNotice != null) getString(state.codeNotice) else getString(R.string.pairing_expired)
        }
        tvPinHint.setText(if (active) R.string.pairing_code_hint else R.string.pairing_expired_hint)
        findViewById<Button>(R.id.btn_regenerate_code).isEnabled = ready && !state.busy
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode !in setOf(SMS_PERMISSION_CODE, CONTACTS_PERMISSION_CODE, NOTIFICATIONS_PERMISSION_CODE)) return
        permissionRequestCode = 0
        // Empty results mean interruption, not a permanent denial.
        if (permissions.isNotEmpty() && grantResults.isNotEmpty()) {
            getSharedPreferences(PREFS_NAME, MODE_PRIVATE).edit()
                .putBoolean("permission_answered_${permissions[0]}", true).apply()
        }
        refreshStatusUi()
        refreshCounts()
        // Granting SMS never starts sync or triggers an optional permission prompt.
    }
}
