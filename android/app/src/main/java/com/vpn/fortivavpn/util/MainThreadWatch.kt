// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn.util

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Logs each time the main thread stays busy with one piece of work for
 * [LIMIT_MS] or longer, with where it was. It runs only in builds that can
 * be debugged (debug and profile). Release builds never start it.
 *
 * Android counts an ANR when the main thread leaves a key or a touch
 * unanswered for 5 s. On a fast test device the same work takes a fraction
 * of that, so it never shows as an ANR there. This shows it anyway:
 * `adb logcat -s FortivaMainWatch`.
 *
 * Flutter runs Dart on the main thread. Dart and engine work shows here as
 * a Java stack in MessageQueue.nativePollOnce, because the engine runs it
 * from the looper's native side.
 */
object MainThreadWatch {
    private const val TAG = "FortivaMainWatch"
    private const val LIMIT_MS = 100L
    private const val SAMPLE_MS = 25L
    private const val FRAMES = 14

    fun start(context: Context) {
        if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        val looper = Looper.getMainLooper()
        val main = Handler(looper)
        Thread({
            try {
                while (true) watchOnce(main, looper.thread)
            } catch (_: InterruptedException) {
            }
        }, "fortiva-main-watch").apply {
            isDaemon = true
            start()
        }
    }

    private fun watchOnce(main: Handler, mainThread: Thread) {
        val answered = AtomicBoolean(false)
        val asked = SystemClock.uptimeMillis()
        // At the front of the queue, so the wait is the rest of the work the
        // thread is in now, not the work queued behind it.
        main.postAtFrontOfQueue { answered.set(true) }
        Thread.sleep(LIMIT_MS)
        if (answered.get()) return
        val first = mainThread.stackTrace
        var last = first
        while (!answered.get()) {
            last = mainThread.stackTrace
            Thread.sleep(SAMPLE_MS)
        }
        val busy = SystemClock.uptimeMillis() - asked
        Log.w(TAG, "main thread busy $busy ms\n  first seen in:${frames(first)}\n  last seen in:${frames(last)}")
    }

    private fun frames(stack: Array<StackTraceElement>) =
        stack.take(FRAMES).joinToString(separator = "") { "\n    at $it" }
}
