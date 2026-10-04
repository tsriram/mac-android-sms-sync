package com.smsync

import android.database.ContentObserver
import com.smsync.models.SmsMessage

class SmsContentObserver(
    private val smsReader: SmsReader,
    private val onNewMessage: (SmsMessage) -> Unit,
    private val dispatch: (() -> Unit) -> Unit,
    private val onFailure: (Exception) -> Unit
) : ContentObserver(null) {
    private var lastKnownTimestamp = 0L
    @Volatile private var cancelled = false
    private val queued = java.util.concurrent.atomic.AtomicBoolean(false)

    fun setInitialTimestamp(timestamp: Long) { lastKnownTimestamp = timestamp }
    fun cancel() { cancelled = true }

    override fun onChange(selfChange: Boolean) { scheduleRead() }
    override fun onChange(selfChange: Boolean, uri: android.net.Uri?) { scheduleRead() }

    private fun scheduleRead() {
        if (cancelled || !queued.compareAndSet(false, true)) return
        dispatch {
            queued.set(false)
            if (!cancelled) try {
                for (message in smsReader.getSmsSince(lastKnownTimestamp)) {
                    if (cancelled) break
                    onNewMessage(message)
                    lastKnownTimestamp = maxOf(lastKnownTimestamp, message.date)
                }
            } catch (error: Exception) {
                onFailure(error)
            }
        }
    }
}
