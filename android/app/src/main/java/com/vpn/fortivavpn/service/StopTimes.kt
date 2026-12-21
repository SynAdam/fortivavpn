package com.vpn.fortivavpn.service

import android.os.SystemClock
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.handler.MmkvManager

/**
 * When the tunnel was last asked to stop, and when each start was asked for.
 *
 * A stop is a broadcast to the tunnel's process, and that process hears it
 * only once a start has registered its receiver
 * (V2RayServiceManager.startCore). On a slow phone a Disconnect tapped right
 * after a Connect could come before that. The stop was lost, and the start
 * came up after the person had asked for off. So each stop's time is also
 * kept in the settings both processes read (PREF_STOPPED_AT, MMKV), and each
 * start carries the time it was asked for in its intent. A start asked
 * before the newest stop is stopped, whether its process heard that stop or
 * not (V2RayVpnService.stoppedOrReplaced).
 *
 * The same times tell a stop that reaches the tunnel's process after the
 * next start from one meant for that start (V2RayVpnService.stopAsked).
 *
 * The clock is SystemClock.elapsedRealtimeNanos(): both processes read the
 * same one, it never goes back, and two readings one after the other are
 * never equal. It starts again at zero when the phone restarts.
 */
object StopTimes {
    /**
     * The start intent's extra: when the app asked for that start. A start
     * from Android (a restart, always-on) has none.
     */
    const val EXTRA_ASKED_AT = "asked_at"

    fun now(): Long = SystemClock.elapsedRealtimeNanos()

    /** Keeps the time of a stop asked now, and returns it for the stop's broadcast. */
    fun record(): Long {
        val at = now()
        MmkvManager.encodeSettings(AppConfig.PREF_STOPPED_AT, at)
        return at
    }

    /** Whether a stop was asked after a start asked at [askedAt]. See [stopped]. */
    fun stoppedSince(askedAt: Long): Boolean =
        stopped(askedAt, MmkvManager.decodeSettingsLong(AppConfig.PREF_STOPPED_AT), now())

    /**
     * Whether the stop kept at [stoppedAt] was asked after a start asked at
     * [askedAt], read at [now]. A start with no time (0) is never stopped
     * this way: nobody asked for it after a stop. A stop later than [now] is
     * from before the phone restarted.
     */
    fun stopped(askedAt: Long, stoppedAt: Long, now: Long): Boolean =
        askedAt > 0 && stoppedAt > askedAt && stoppedAt <= now

    /**
     * Whether a stop asked at [at], which the tunnel's process has just
     * heard, ends its newest start, asked at [askedAt]. Not when the start
     * was asked after the stop: the stop then came late, and is for the
     * starts before it. When either has no time (0), it does, as every stop
     * did before there were times.
     */
    fun endsNewest(at: Long, askedAt: Long): Boolean =
        at <= 0 || askedAt <= 0 || at > askedAt

    /**
     * A stop's broadcast: the time it was asked at, and after a colon why,
     * when the person stopped the tunnel outside the app (the notification,
     * the tile, the widget: V2RayVpnService.REASON_USER_STOP).
     */
    fun content(at: Long, reason: String = ""): String = if (reason.isEmpty()) "$at" else "$at:$reason"

    /** The time in a stop's broadcast, or 0 when it has none (the notification's Stop). */
    fun parse(content: String?): Long =
        content?.substringBefore(':')?.trim()?.toLongOrNull()?.takeIf { it > 0 } ?: 0L

    /** Why, in a stop's broadcast ([content]), or empty when it does not say. */
    fun reason(content: String?): String = content?.substringAfter(':', "")?.trim().orEmpty()
}
