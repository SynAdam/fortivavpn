package com.vpn.fortivavpn.receiver

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.util.Log
import com.vpn.fortivavpn.handler.CoreLog

/**
 * Empties the core's log file a few minutes after a core stops, once no
 * report needs its lines (CoreLog.stopKeeping, CoreLog.expire).
 *
 * An alarm, not a timer in the tunnel's process: Android 14 and later
 * freeze that process once the tunnel is down, and its timers wait with
 * it. Not a job either: Android holds a job that needs no network until a
 * few others are ready, for up to 31 minutes. Both seen on Android 16 on
 * 2026-12-21. Android starts or thaws the app's process for the alarm.
 */
class CoreLogReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_EXPIRE) return
        val app = context.applicationContext ?: context
        // Keeps the broadcast, and so the process, alive until finish().
        val pending = goAsync()
        Thread {
            try {
                CoreLog.expire(CoreLog.file(app))
            } finally {
                pending.finish()
            }
        }.start()
    }

    companion object {
        private const val TAG = "FortivaCoreLog"

        const val ACTION_EXPIRE = "com.vpn.fortivavpn.action.CORE_LOG_EXPIRE"

        /** Apart from the notice alarm's (NoticeJobs.ALARM_ID). */
        private const val REQUEST_CODE = 26_501

        /**
         * Sets the alarm [delayMs] from now. It takes the place of one an
         * earlier stop set, so it fires after the last stop.
         */
        fun schedule(context: Context, delayMs: Long) {
            try {
                val alarms = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
                val operation = PendingIntent.getBroadcast(
                    context,
                    REQUEST_CODE,
                    Intent(context, CoreLogReceiver::class.java).setAction(ACTION_EXPIRE),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                // Inexact: no exact-alarm permission, and Android may move
                // it a few minutes to batch it with others.
                alarms.set(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    SystemClock.elapsedRealtime() + delayMs,
                    operation,
                )
            } catch (e: Exception) {
                // The next start of the app or of a core, the next message
                // check or the next report still empties it (CoreLog.expire).
                Log.e(TAG, "could not set the alarm", e)
            }
        }
    }
}
