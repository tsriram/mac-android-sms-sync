package com.smsync

import android.app.Application
import android.os.Handler
import android.os.Looper
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.LiveData
import androidx.lifecycle.MutableLiveData
import java.util.concurrent.Executors

/** Retained across rotation. Workers capture application data, never an Activity or its views. */
class ActivityWorkModel(application: Application) : AndroidViewModel(application) {
    /** What the screens need from storage. Null until it was read once. */
    data class Pairings(val macs: List<AuthManager.PairedMac>, val codesDelayed: Boolean)

    private val pairingValues = MutableLiveData<Pairings?>(null)
    val pairings: LiveData<Pairings?> = pairingValues
    private val messageValues = MutableLiveData<Int?>(null)
    val message: LiveData<Int?> = messageValues
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var refreshing = false
    private var cleared = false
    private val app = application.applicationContext
    private fun auth() = AuthManager(app.getSharedPreferences("smsync_prefs", 0))

    /** Checks coalesce; credential locks and companion queries stay off the UI thread. */
    fun refresh() {
        if (refreshing || cleared) return
        refreshing = true
        worker.execute {
            val result = Pairings(auth().pairedMacs(), CompanionAccess.canRequest(app) && CompanionAccess.codesDelayed(app))
            main.post {
                refreshing = false
                if (!cleared && pairingValues.value != result) pairingValues.value = result
            }
        }
    }

    fun revokeMac(id: String) {
        if (cleared) return
        worker.execute {
            val result = runCatching {
                val auth = auth()
                auth.revokeMac(id)
                SmsSyncService.disconnectRemovedMacs()
                if (!auth.hasPairedMacs()) CompanionAccess.forget(app)
            }
            main.post {
                if (cleared) return@post
                messageValues.value = if (result.isSuccess) R.string.mac_removed else R.string.mac_remove_failed
                refresh()
            }
        }
    }

    fun consumeMessage() { messageValues.value = null }

    override fun onCleared() {
        cleared = true
        worker.shutdown() // A requested removal finishes even if the screen is closed.
    }
}
