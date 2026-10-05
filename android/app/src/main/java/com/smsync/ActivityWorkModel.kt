package com.smsync

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.ContactsContract
import android.provider.Telephony
import androidx.core.content.ContextCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.LiveData
import androidx.lifecycle.MutableLiveData
import java.util.concurrent.Executors

/** Retained across rotation. Workers capture application data, never an Activity or its views. */
class ActivityWorkModel(application: Application) : AndroidViewModel(application) {
    data class Counts(val sms: Int?, val contacts: Int?)
    data class SecurityState(val busy: Boolean = false, val revoking: Boolean = false,
        val code: String? = null, val message: String? = null)
    private val countValues = MutableLiveData(Counts(null, null))
    val counts: LiveData<Counts> = countValues
    private val securityValues = MutableLiveData(SecurityState())
    val security: LiveData<SecurityState> = securityValues
    private val main = Handler(Looper.getMainLooper())
    // Admission below allows at most one job per executor; repeated refreshes are coalesced.
    private val countWorker = Executors.newSingleThreadExecutor()
    private val securityWorker = Executors.newSingleThreadExecutor()
    private var countBusy = false
    private var countRevision = 0L
    private var pairingRevision = 0L
    private var signal: CancellationSignal? = null
    private var cleared = false
    private val app = application.applicationContext

    fun refreshCounts() {
        if (countBusy || cleared) return
        countBusy = true
        val ticket = countRevision
        val cancellation = CancellationSignal()
        signal = cancellation
        countWorker.execute {
            val result = Counts(countRows(Telephony.Sms.CONTENT_URI, arrayOf(Telephony.Sms._ID),
                Manifest.permission.READ_SMS, cancellation),
                countRows(ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                    arrayOf(ContactsContract.CommonDataKinds.Phone._ID), Manifest.permission.READ_CONTACTS, cancellation))
            main.post {
                countBusy = false
                if (signal === cancellation) signal = null
                if (!cleared && ticket == countRevision && !cancellation.isCanceled) countValues.value = result
            }
        }
    }

    private fun countRows(uri: android.net.Uri, projection: Array<String>, permission: String,
                          cancellation: CancellationSignal): Int? {
        if (ContextCompat.checkSelfPermission(app, permission) != PackageManager.PERMISSION_GRANTED) return null
        return try { app.contentResolver.query(uri, projection, null, null, null, cancellation)?.use { it.count } }
        catch (_: Exception) { null }
    }

    fun stopVisibleWork() {
        countRevision++
        signal?.cancel()
        pairingRevision++
        val state = securityValues.value ?: SecurityState()
        securityValues.value = state.copy(code = null)
    }

    fun showPairingCode() {
        if (cleared || securityValues.value?.busy == true) return
        val ticket = ++pairingRevision
        securityValues.value = SecurityState(busy = true)
        securityWorker.execute {
            val result = runCatching {
                val manager = AuthManager(app.getSharedPreferences("smsync_prefs", 0))
                val fingerprint = TlsIdentity.fingerprint()
                "SMSYNC1:$fingerprint:${manager.getActivePin() ?: manager.generatePin()}"
            }
            main.post {
                if (!cleared) securityValues.value = if (ticket != pairingRevision) SecurityState()
                    else SecurityState(code = result.getOrNull(), message = if (result.isFailure)
                        "Could not create a secure pairing code. Try again." else null)
            }
        }
    }

    fun revokeAll() {
        if (cleared || securityValues.value?.busy == true) return
        pairingRevision++
        securityValues.value = SecurityState(busy = true, revoking = true)
        securityWorker.execute {
            val result = runCatching { AuthManager(app.getSharedPreferences("smsync_prefs", 0)).revokeAll() }
            main.post {
                if (!cleared) securityValues.value = SecurityState(message = if (result.isSuccess)
                    "All Macs removed. Start sync and pair again when ready."
                    else "Could not remove paired Macs. Try again.")
            }
        }
    }

    fun consumeMessage() {
        securityValues.value = securityValues.value?.copy(message = null)
    }

    override fun onCleared() {
        cleared = true
        stopVisibleWork()
        countWorker.shutdownNow()
        // An authorized credential removal finishes even if the screen is closed.
        securityWorker.shutdown()
    }
}
