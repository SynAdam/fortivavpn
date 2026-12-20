package com.vpn.fortivavpn.handler

import android.content.Context
import android.os.SystemClock
import android.util.Log
import com.vpn.fortivavpn.AppConfig
import fortivacore.Fortivacore
import org.json.JSONObject
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantReadWriteLock

/**
 * The core's timed door check (Fortivacore.checkDoorTimed, backend issue
 * #365, item 1): the check measureOutboundDelay makes, with how far it got
 * on the sockets it opened to the door.
 *
 * The core sees those sockets through a system dialer it swaps in once, and
 * that swap is not safe while another check is dialling. So it is done on
 * a background thread once the app's first frame is on screen, or at the
 * first core call if that comes sooner, and every core call in this process
 * waits for it ([awaitReady]). It is done only when the backend's last
 * connection data settings, saved by the Flutter side, turned timed checks
 * on: otherwise the core is not loaded early and every check runs as before.
 *
 * Not in the activity's onCreate, where it was up to 2.5.0. The swap loads
 * the 47 MB core and starts the Go runtime, and the backend turns timed
 * checks on for every phone, so every launch did that while Flutter
 * started. On a TV box or a phone with four slow cores the two fought for
 * the CPU, and Android counts a start as slow until the first frame: in
 * Google Play's numbers for 2.4.2, 31% of TV users a day had a slow cold
 * start, against 7% on phones. Go threads of this preparation are in 24 of
 * the 36 user-perceived 2.3.0 TV ANRs (#485). Nothing on screen can ask
 * for a check before the first frame anyway.
 *
 * A run that started with no such setting, as a fresh install's first run
 * does, turns the timed check on as soon as Flutter adopts settings that ask
 * for it ([prepareLater]). Every core call holds [gate] for reading
 * ([usingCore]) and the swap holds it for writing, so it waits for the
 * checks already dialling and holds back new ones until it is done. The
 * dialer is swapped at most once per run, whichever asks first.
 *
 * Nothing here runs in the tunnel's process.
 */
object DoorChecks {
    private const val TAG = AppConfig.TAG

    /** Where Flutter's SharedPreferences keeps its values, and the key of
     * the saved `connection_data` block (AppConfigState.connectionDataKey). */
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val SETTINGS_KEY = "flutter.remote_connection_data"

    /** The longest a core call waits for the preparation. It takes well
     * under a second; this only keeps a stuck one from holding checks. */
    private const val READY_WAIT_MS = 5_000L

    /** The app's context, from the activity ([know]). Null in a process that
     * never showed the activity, where nothing is prepared. */
    @Volatile private var app: Context? = null

    @Volatile private var started = false
    @Volatile private var ready = CountDownLatch(1)

    /** Whether the timed check can run in this process. */
    @Volatile var timed = false
        private set

    /** Held for reading by every core call in this process, for writing by
     * the swap. Fair, so new checks do not pass a waiting swap. */
    private val gate = ReentrantReadWriteLock(true)

    /** Whether a late swap was asked for in this run. */
    @Volatile private var later = false

    /** The swap itself. Tests put something else here. */
    internal var swapDialer: () -> Unit = { Fortivacore.prepareDoorChecks() }

    /** The saved `connection_data` block. Tests put something else here. */
    internal var savedSetting: (Context) -> String? = { context ->
        context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
            .getString(SETTINGS_KEY, null)
    }

    /** Remembers the app, so [startPreparing] and the first core call can start the
     * preparation. Call from the activity's onCreate. Loads nothing. */
    fun know(context: Context) {
        if (app == null) app = context.applicationContext
    }

    /**
     * Starts the preparation when the saved settings, or Flutter in this run
     * ([prepareLater]), ask for timed checks. Called once the app's first
     * frame is on screen (MainActivity.onFlutterUiDisplayed), and by the
     * first core call ([awaitReady]) if that comes sooner. Later calls do
     * nothing, and so does a call before [know]. The saved settings are read
     * on the preparation's own thread: the first read of Flutter's
     * preferences file parses all of it, and the main thread must not wait
     * for that.
     */
    @Synchronized
    fun startPreparing() {
        if (started) return
        val context = app ?: return
        started = true
        val done = ready
        Thread({
            try {
                if (later || savedSettingWantsTimed(savedSetting(context))) swapOnce()
            } catch (t: Throwable) {
                Log.w(TAG, "[doors] the timed check could not be prepared", t)
            } finally {
                done.countDown()
            }
        }, "door-checks-prepare").start()
    }

    /**
     * Turn the timed check on in a run that started without it. Flutter
     * calls this when it adopts the backend's connection data settings with
     * timed checks on (prepareTimedChecks), which it does at every start once
     * it has read the saved settings, often before the first frame. Before
     * the preparation has started, it is left to [startPreparing], so the core is
     * still not loaded while the app starts. After, the swap waits on its own
     * thread for the checks already dialling and holds back new ones while it
     * runs, so no check dials while the dialer changes. Asked once per run; a
     * run that has the timed check already does nothing.
     */
    @Synchronized
    fun prepareLater() {
        if (timed || later) return
        later = true
        if (!started && app != null) return
        Thread({
            try {
                swapOnce()
            } catch (t: Throwable) {
                Log.w(TAG, "[doors] the timed check could not be prepared later", t)
            }
        }, "door-checks-prepare-later").start()
    }

    /** Swaps the dialer, unless it already is. Both ways in can run at once:
     * the write lock puts them one after the other, and the second finds
     * [timed] set. */
    private fun swapOnce() {
        gate.writeLock().lock()
        try {
            if (timed) return
            swapDialer()
            timed = true
        } finally {
            gate.writeLock().unlock()
        }
    }

    /** Run [block], a call into the core, once the preparation is done and
     * never while the dialer is being swapped. */
    fun <T> usingCore(block: () -> T): T {
        awaitReady()
        gate.readLock().lock()
        try {
            return block()
        } finally {
            gate.readLock().unlock()
        }
    }

    /** For tests: back to a run that has not prepared anything. */
    internal fun forgetForTests() {
        timed = false
        later = false
        started = false
        app = null
        ready = CountDownLatch(1)
        swapDialer = { Fortivacore.prepareDoorChecks() }
        savedSetting = { context ->
            context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
                .getString(SETTINGS_KEY, null)
        }
    }

    /** The reading of a timed check that gave no answer within the wait:
     * closed, in the words the app uses for its own wait. */
    fun noAnswer(timeoutMs: Long): Map<String, Any?> =
        mapOf("timed" to true, "ms" to -1L, "error" to "no answer in $timeoutMs ms")

    /** Waits until the preparation is done, and starts it if the first frame
     * has not come yet. Every core call in this process goes through here
     * first. Returns at once in a process that never showed the activity. */
    fun awaitReady() {
        if (!started) startPreparing()
        if (!started) return
        try {
            ready.await(READY_WAIT_MS, TimeUnit.MILLISECONDS)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }

    /**
     * The timed check's JSON for [config], or null when it cannot run.
     *
     * [deadline] is when the caller's wait of [timeoutMs] ends, on
     * SystemClock.elapsedRealtime(). The core is given what is left of it,
     * so time spent queued or waiting for the preparation counts, as it does
     * for the plain check. With nothing left the check does not start and
     * reads as no answer.
     */
    fun check(config: String, url: String, timeoutMs: Long, deadline: Long): String? {
        awaitReady()
        if (!timed) return null
        val left = deadline - SystemClock.elapsedRealtime()
        if (left <= 0) return noAnswerJson(timeoutMs)
        return try {
            inTheCallersWords(usingCore { Fortivacore.checkDoorTimed(config, url, left) }, timeoutMs)
        } catch (t: Throwable) {
            Log.w(TAG, "[doors] the timed check failed to run", t)
            null
        }
    }

    private const val NO_ANSWER = "no answer in "

    private fun noAnswerJson(timeoutMs: Long): String =
        JSONObject().put("ms", -1L).put("error", "$NO_ANSWER$timeoutMs ms").toString()

    /** [json] with the core's "no answer in N ms", where N is what was left
     * of the wait, said with the caller's whole wait, as the plain check
     * says it. Anything else is returned as it is. */
    fun inTheCallersWords(json: String?, timeoutMs: Long): String? {
        if (json.isNullOrBlank()) return json
        return try {
            val o = JSONObject(json)
            if (!o.optString("error", "").startsWith(NO_ANSWER)) return json
            o.put("error", "$NO_ANSWER$timeoutMs ms").toString()
        } catch (e: Exception) {
            json
        }
    }

    /** Whether the saved `connection_data` JSON turns timed checks on. */
    fun savedSettingWantsTimed(saved: String?): Boolean {
        if (saved.isNullOrBlank()) return false
        return try {
            JSONObject(saved).optBoolean("timed_checks", false)
        } catch (e: Exception) {
            false
        }
    }

    /**
     * The keys realPingDetail adds to its map from a timed check's [json]:
     * `ms`, `error` (shortened) and the timeline, with `timed` true. Null
     * when [json] is not a result the core writes, so the caller falls back
     * to the plain check's words.
     */
    fun readingOf(json: String?): Map<String, Any?>? {
        if (json.isNullOrBlank()) return null
        val o = try {
            JSONObject(json)
        } catch (e: Exception) {
            return null
        }
        if (!o.has("ms")) return null
        val out = mutableMapOf<String, Any?>("timed" to true, "ms" to o.optLong("ms", -1L))
        for ((key, name) in TIMELINE_KEYS) {
            if (o.has(key) && !o.isNull(key)) out[name] = o.optLong(key)
        }
        val phase = o.optString("phase", "")
        if (phase.isNotEmpty()) out["phase"] = phase
        val error = o.optString("error", "")
        if (error.isNotEmpty()) out["error"] = DoorCheck.shorten(error)
        return out
    }

    /** The core's JSON keys and the map keys the Flutter side reads. */
    private val TIMELINE_KEYS = listOf(
        "boot_ms" to "bootMs",
        "cold_ms" to "coldMs",
        "dns_ms" to "dnsMs",
        "dial_ms" to "dialMs",
        "first_byte_ms" to "firstByteMs",
        "tls_ms" to "tlsMs",
        "reply_ms" to "replyMs",
        "bytes_out" to "bytesOut",
        "bytes_in" to "bytesIn",
        "dials" to "dials",
        "dial_fails" to "dialFails",
    )
}
