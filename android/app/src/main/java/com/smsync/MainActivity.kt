package com.smsync

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Color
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
import com.google.android.material.card.MaterialCardView
import java.text.SimpleDateFormat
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

    companion object {
        private const val SMS_PERMISSION_CODE = 1001
        private const val CONTACTS_PERMISSION_CODE = 1002
        private const val NOTIFICATIONS_PERMISSION_CODE = 1003
        private const val PREFS_NAME = "smsync_prefs"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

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
        btnGrantSms.setOnClickListener { requestSmsPermission() }
        findViewById<Button>(R.id.btn_pair_pin).setOnClickListener { showPairingPin() }
        findViewById<Button>(R.id.btn_sync).setOnClickListener {
            if (SmsSyncService.isRunning) {
                stopService(Intent(this, SmsSyncService::class.java))
            } else {
                startSyncService()
            }
        }

        findViewById<Button>(R.id.btn_revoke_devices).setOnClickListener {
            androidx.appcompat.app.AlertDialog.Builder(this)
                .setTitle("Remove all paired Macs?")
                .setMessage("All Macs will lose access immediately. Pair again to resume syncing. This does not delete messages already stored on a Mac.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Remove all") { _, _ ->
                    stopService(Intent(this, SmsSyncService::class.java))
                    work.revokeAll()
                }.show()
        }
        work = androidx.lifecycle.ViewModelProvider(this)[ActivityWorkModel::class.java]
        work.counts.observe(this) { counts ->
            tvSmsCount.text = counts.sms?.let { formatCount(it) } ?: "–"
            tvContactCount.text = counts.contacts?.let { formatCount(it) } ?: "–"
        }
        work.security.observe(this) { state ->
            revoking = state.revoking
            pairingInProgress = state.busy && !state.revoking
            refreshStatusUi()
            if (state.code != null && SmsSyncService.isRunning && !state.revoking) {
                tvPin.text = state.code
                cardPin.visibility = android.view.View.VISIBLE
                tvPinHint.text = "Enter this complete code on your Mac. It verifies this phone and expires in two minutes."
            } else { cardPin.visibility = android.view.View.GONE; tvPin.text = "" }
            state.message?.let {
                Toast.makeText(this, it, Toast.LENGTH_LONG).show()
                work.consumeMessage()
            }
        }
        registerStatusReceiver()
        checkSmsPermission()
        refreshStatusUi()
    }

    override fun onStart() {
        super.onStart()
        uiHandler.post(refreshRunnable)
    }

    override fun onStop() {
        super.onStop()
        uiHandler.removeCallbacks(refreshRunnable)
        work.stopVisibleWork()
    }

    override fun onResume() {
        super.onResume()
        refreshStatusUi()
        checkSmsPermission()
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
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(statusReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(statusReceiver, filter)
        }
        receiverRegistered = true
    }

    private fun checkSmsPermission() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS)
            == PackageManager.PERMISSION_GRANTED
        ) {
            permissionActions.visibility = android.view.View.GONE
        } else {
            permissionActions.visibility = android.view.View.VISIBLE
            tvConnectionState.text = "SMS permission required"
            tvServerStatus.text = getString(R.string.status_server_stopped)
            setStatusDot(Color.rgb(0xC6, 0x28, 0x28))
        }
    }

    private fun refreshStatusUi() {
        val allowed = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
        findViewById<Button>(R.id.btn_sync).apply {
            setText(if (SmsSyncService.isRunning) R.string.pause_sync else R.string.start_sync)
            isEnabled = allowed && !startPending && !revoking && (SmsSyncService.isRunning || !pairingInProgress)
        }
        findViewById<Button>(R.id.btn_pair_pin).isEnabled = allowed && SmsSyncService.isRunning && !revoking && !pairingInProgress
        findViewById<Button>(R.id.btn_revoke_devices).isEnabled = !revoking && !pairingInProgress
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            permissionActions.visibility = android.view.View.VISIBLE
            tvConnectionState.text = "SMS permission required"
            tvServerStatus.text = getString(R.string.status_server_stopped)
            setStatusDot(Color.rgb(0xC6, 0x28, 0x28))
            return
        }

        permissionActions.visibility = android.view.View.GONE
        if (!SmsSyncService.isRunning) {
            cardPin.visibility = android.view.View.GONE
            tvPin.text = ""
        }

        val connected = SmsSyncService.isClientConnected

        tvConnectionState.text = when {
            !SmsSyncService.isRunning -> "Sync paused"
            connected -> "Connected to Mac"
            else -> "Sync enabled"
        }
        setStatusDot(
            when {
                connected -> Color.rgb(0x2E, 0x7D, 0x32) // authenticated live connection
                else -> Color.rgb(0x61, 0x61, 0x61)      // gray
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
            lastRequest <= 0L -> "Never"
            else -> {
                val diff = System.currentTimeMillis() - lastRequest
                when {
                    diff < 60_000L -> "Just now"
                    diff < 3_600_000L -> "${diff / 60_000L}m ago"
                    diff < 86_400_000L -> "${diff / 3_600_000L}h ago"
                    else -> SimpleDateFormat("MMM d", Locale.getDefault())
                        .format(Date(lastRequest))
                }
            }
        }
    }

    private fun formatCount(count: Int): String {
        return if (count >= 1_000_000) {
            String.format("%.1fM", count / 1_000_000.0)
        } else if (count >= 10_000) {
            String.format("%.1fk", count / 1_000.0)
        } else {
            count.toString()
        }
    }

    private fun setStatusDot(color: Int) {
        statusDot.background.setTint(color)
    }

    private fun startSyncService() {
        startPending = true
        refreshStatusUi()
        try {
            startForegroundService(Intent(this, SmsSyncService::class.java).setAction(SmsSyncService.ACTION_START))
            // The service broadcasts its actual state; never infer success from this call.
            uiHandler.postDelayed({ startPending = false; refreshStatusUi() }, 5_000)
            requestNotificationsPermissionIfNeeded()
        } catch (error: RuntimeException) {
            startPending = false
            refreshStatusUi()
            Toast.makeText(this, "Could not start sync. Keep SMSync open and try again.", Toast.LENGTH_LONG).show()
        }
    }

    private fun requestNotificationsPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATIONS_PERMISSION_CODE
            )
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
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun showPairingPin() { work.showPairingCode() }

    private fun requestSmsPermission() {
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_SMS),
            SMS_PERMISSION_CODE
        )
    }

    private fun requestContactsPermission() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CONTACTS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.READ_CONTACTS),
                CONTACTS_PERMISSION_CODE
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == SMS_PERMISSION_CODE) {
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                checkSmsPermission()
                requestContactsPermission()
                refreshStatusUi()
            } else {
                Toast.makeText(this, "SMS permission is required", Toast.LENGTH_LONG).show()
                checkSmsPermission()
            }
        } else if (requestCode == CONTACTS_PERMISSION_CODE) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            Toast.makeText(
                this,
                if (granted) "Contacts permission granted" else "Contacts permission not granted (names will be missing)",
                Toast.LENGTH_LONG
            ).show()
        }
    }
}
