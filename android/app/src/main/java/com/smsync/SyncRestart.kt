package com.smsync

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.PermissionChecker

/** Remembers whether the user wants sync on, so an update, reboot, or process death does not end it. */
object SyncRestart {
    private const val WANTED = "sync_wanted"
    internal const val CHANNEL_ID = "smsync_attention_channel"
    private const val NOTIFICATION_ID = 2
    /** Set when the user turns the alert off in the app. */
    const val ALERTS_OFF = "alerts_off"

    private fun prefs(context: Context) = context.getSharedPreferences("smsync_prefs", Context.MODE_PRIVATE)

    fun isWanted(context: Context): Boolean = prefs(context).getBoolean(WANTED, false)

    fun setWanted(context: Context, wanted: Boolean) {
        prefs(context).edit().putBoolean(WANTED, wanted).apply()
        if (!wanted) clearNotice(context)
    }

    /** Starts sync only if the user left it on. A refusal is shown instead of failing silently. */
    fun resume(context: Context) {
        if (!isWanted(context) || SmsSyncService.isRunning) return
        if (PermissionChecker.checkSelfPermission(context, Manifest.permission.READ_SMS) !=
            PermissionChecker.PERMISSION_GRANTED) {
            showNotice(context, R.string.stopped_no_access)
            return
        }
        try {
            ContextCompat.startForegroundService(context,
                Intent(context, SmsSyncService::class.java).setAction(SmsSyncService.ACTION_START))
        } catch (error: RuntimeException) {
            Log.w("SyncRestart", "Android refused to restart sync", error)
            showNotice(context, R.string.stopped_by_android)
        }
    }

    fun showNotice(context: Context, @androidx.annotation.StringRes message: Int) {
        if (prefs(context).getBoolean(ALERTS_OFF, false)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL_ID,
            context.getString(R.string.stopped_channel), NotificationManager.IMPORTANCE_DEFAULT))
        val open = PendingIntent.getActivity(context, 2, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val text = context.getString(message)
        // Without notification access this is a no-op; the app screen still shows the state.
        manager.notify(NOTIFICATION_ID, NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_smsync).setContentTitle(context.getString(R.string.stopped_title))
            .setContentText(text).setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open).setAutoCancel(true).build())
    }

    fun clearNotice(context: Context) =
        context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
}

/** Android allows a foreground service to start from both of these broadcasts. */
class SyncRestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            SyncRestart.resume(context)
        }
    }
}
