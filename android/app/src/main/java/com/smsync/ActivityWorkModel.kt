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
        val qr: android.graphics.Bitmap? = null, val code: String? = null, val message: String? = null,
        val expiresAtMillis: Long? = null, val expiresAtNanos: Long? = null, val codeNotice: String? = null) {
        fun remainingMillis(): Long = minOf(
            (expiresAtMillis ?: 0) - System.currentTimeMillis(),
            ((expiresAtNanos ?: 0) - System.nanoTime()) / 1_000_000
        ).coerceAtLeast(0)
    }
    private val countValues = MutableLiveData(Counts(null, null))
    val counts: LiveData<Counts> = countValues
    private val securityValues = MutableLiveData(SecurityState())
    val security: LiveData<SecurityState> = securityValues
    private val main = Handler(Looper.getMainLooper())
    // Counts coalesce. Security admits one action plus one coalesced code-status check.
    private val countWorker = Executors.newSingleThreadExecutor()
    private val securityWorker = Executors.newSingleThreadExecutor()
    private var countBusy = false
    private var countRevision = 0L
    private var pairingRevision = 0L
    private var pairingCheckBusy = false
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
        securityValues.value = state.copy(qr = null, code = null, expiresAtMillis = null, expiresAtNanos = null, codeNotice = null)
    }

    fun showPairingCode(regenerate: Boolean = false) {
        if (cleared || securityValues.value?.busy == true) return
        val ticket = ++pairingRevision
        securityValues.value = SecurityState(busy = true)
        securityWorker.execute {
            val result = runCatching {
                val manager = AuthManager(app.getSharedPreferences("smsync_prefs", 0))
                val fingerprint = TlsIdentity.fingerprint()
                if (regenerate || manager.getActivePin() == null) manager.generatePin()
                val active = manager.getActivePinInfo() ?: error("Code became inactive")
                val code = "SMSYNC1:$fingerprint:${active.pin}"
                // QR failure leaves the selectable code available. Rendering runs on this worker.
                val qr = runCatching {
                    val matrix = com.google.zxing.qrcode.QRCodeWriter().encode(
                        code, com.google.zxing.BarcodeFormat.QR_CODE, 640, 640)
                    val pixels = IntArray(matrix.width * matrix.height) { index ->
                        if (matrix[index % matrix.width, index / matrix.width])
                            android.graphics.Color.BLACK else android.graphics.Color.WHITE
                    }
                    android.graphics.Bitmap.createBitmap(pixels, matrix.width, matrix.height,
                        android.graphics.Bitmap.Config.ARGB_8888)
                }.getOrNull()
                SecurityState(qr = qr, code = code, expiresAtMillis = active.expiresAtMillis, expiresAtNanos = active.expiresAtNanos)
            }
            main.post {
                if (!cleared) securityValues.value = if (ticket != pairingRevision) SecurityState()
                    else result.getOrElse { SecurityState(message = "Could not create a secure pairing code. Try again.") }
            }
        }
    }

    fun hidePairingCode() {
        pairingRevision++
        val state = securityValues.value ?: return
        if (state.code != null || state.codeNotice != null) {
            securityValues.value = state.copy(qr = null, code = null, expiresAtMillis = null, expiresAtNanos = null, codeNotice = null)
        }
    }

    /** One coalesced check; auth locking and preference reads stay off the UI thread. */
    fun refreshPairingCode() {
        val state = securityValues.value ?: return
        val displayed = state.code ?: return
        if (cleared || pairingCheckBusy || state.busy) return
        pairingCheckBusy = true
        val ticket = pairingRevision
        securityWorker.execute {
            val result = runCatching { AuthManager(app.getSharedPreferences("smsync_prefs", 0)).getActivePinInfo() }
            main.post {
                pairingCheckBusy = false
                if (cleared || ticket != pairingRevision) return@post
                val current = securityValues.value ?: return@post
                if (current.code != displayed || current.busy) return@post
                val active = result.getOrNull()
                if (active?.pin != displayed.substringAfterLast(':') ||
                    current.remainingMillis() <= 0) {
                    val notice = when {
                        result.isFailure -> "Could not check this code. Show a new code to try again."
                        current.remainingMillis() <= 0 -> "This code has expired. Generate a new code to continue."
                        else -> "This code is no longer active. It may have been used, replaced, or disabled. Check your Mac, or generate a new code."
                    }
                    securityValues.value = current.copy(qr = null, code = null, expiresAtMillis = null, expiresAtNanos = null, codeNotice = notice)
                }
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
