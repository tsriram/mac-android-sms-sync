package com.smsync

import android.database.ContentObserver

/** Coalesced invalidations cover insertions, edits, and deletions equally. */
class SmsContentObserver(
    private val onChanged: () -> Unit,
    private val dispatch: (() -> Unit) -> Unit
) : ContentObserver(null) {
    @Volatile private var cancelled = false
    private val queued = java.util.concurrent.atomic.AtomicBoolean(false)

    fun cancel() { cancelled = true }
    override fun onChange(selfChange: Boolean) { scheduleInvalidation() }
    override fun onChange(selfChange: Boolean, uri: android.net.Uri?) { scheduleInvalidation() }

    private fun scheduleInvalidation() {
        if (cancelled || !queued.compareAndSet(false, true)) return
        dispatch {
            queued.set(false)
            if (!cancelled) onChanged()
        }
    }
}
