package com.vpn.fortivavpn.service

import android.app.ActivityManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.handler.MmkvManager
import org.json.JSONArray
import org.json.JSONObject

/**
 * How each tunnel ended, kept until the app has filed it.
 *
 * The app files a session's end when the tunnel's status reaches its
 * engine (VpnService.dart). The tunnel runs in its own process, and it can
 * stop while the app's process is gone: from the notification, the quick
 * settings tile or the widget, from Android's VPN settings, or by Android
 * ending it. Nothing was filed then, and the session read 0 s online.
 *
 * So the tunnel's process keeps the run while the tunnel is up
 * ([AppConfig.PREF_TUNNEL_RUN]) and its end when it stops
 * ([AppConfig.PREF_TUNNEL_ENDS]): when it ended, how long it ran and why
 * (the REASON_ words of V2RayVpnService, empty when nothing said why). The
 * app files each end it did not see itself at its next launch, and marks
 * the ends it has filed or seen ([AppConfig.PREF_TUNNEL_ENDS_FILED]).
 *
 * Each key has one writer, so the two processes never write over each
 * other: the tunnel's process writes the run and the ends, and the app's
 * process the filed ids.
 *
 * A run is known by when it began (Unix ms), and so is its end. A process
 * killed outright, by a restart, an update of the app, a force stop or
 * Android taking its memory, never stops its run. The app finds such a run
 * at launch: still kept, and the process that kept it is gone. It ended at
 * its last sign of life ([Run.aliveMs]), for the reason [deadReason] gives.
 * The next run turns it into an end, so a run the app has not filed by then
 * is still filed later.
 */
object TunnelEnds {
    private const val TAG = "TunnelEnds"

    /** The most ends kept: the newest ones. */
    const val LIMIT = 10

    /** The most filed ids kept: the newest ones, more than ends are kept. */
    const val FILED_LIMIT = 32

    /** How often a run notes it is still up. */
    const val ALIVE_EVERY_MS = 60_000L

    /**
     * Why a run ended that no stop ended: the phone restarted or shut down,
     * or the app was updated, which ends every process of the app. Neither
     * is the tunnel failing the person, so the app files them as the end of
     * a session, not as a drop (VpnService.dart, `_fileFoundEnd`).
     */
    const val REASON_RESTART = "phone_restart"
    const val REASON_UPDATE = "app_update"

    /** A tunnel that is up, or was until its process died. */
    data class Run(val id: Long, val aliveMs: Long, val pid: Int)

    /**
     * A tunnel that ended: [id] is when it began, [endedMs] when it ended
     * (Unix ms), [ranS] how long it ran, and [reason] why.
     */
    data class End(val id: Long, val endedMs: Long, val ranS: Long, val reason: String)

    private val lock = Any()
    private val ticker by lazy { Handler(Looper.getMainLooper()) }
    private val tick = object : Runnable {
        override fun run() {
            synchronized(lock) {
                val run = readRun() ?: return
                writeRun(run.copy(aliveMs = System.currentTimeMillis()))
            }
            ticker.postDelayed(this, ALIVE_EVERY_MS)
        }
    }

    // --- The tunnel's process ---

    /**
     * The tunnel is up: keeps its run, unless [stillUp] says a stop came
     * first. That stop has already ended the run it had, so a run kept now
     * would never end. A run still kept from a process that died becomes
     * its end first.
     */
    fun began(context: Context, stillUp: () -> Boolean) {
        try {
            val updated = updatedMs(context)
            synchronized(lock) {
                if (!stillUp()) return
                val now = System.currentTimeMillis()
                val (run, ends) = began(readRun(), readEnds(), readFiled(), now, Process.myPid(), bootMs(), updated)
                writeEnds(ends)
                writeRun(run)
            }
            ticker.post {
                ticker.removeCallbacks(tick)
                ticker.postDelayed(tick, ALIVE_EVERY_MS)
            }
        } catch (e: Exception) {
            Log.w(AppConfig.TAG, "[$TAG] the run was not kept: ${e.javaClass.simpleName}")
        }
    }

    /**
     * The tunnel went down for [reason]: its run becomes its end. Nothing
     * when no run is kept, as for a start that never came up. Called before
     * the app is told, so the end is there when the app looks.
     */
    fun ended(reason: String) {
        try {
            synchronized(lock) {
                val run = readRun() ?: return
                writeEnds(ended(run, readEnds(), readFiled(), System.currentTimeMillis(), reason))
                writeRun(null)
            }
            ticker.post { ticker.removeCallbacks(tick) }
        } catch (e: Exception) {
            Log.w(AppConfig.TAG, "[$TAG] the end was not kept: ${e.javaClass.simpleName}")
        }
    }

    // --- The app's process ---

    /**
     * The ends the app has not filed, oldest first, with a run whose
     * process is gone as its end ([unfiled]).
     */
    fun unfiled(context: Context): List<End> =
        unfiled(readRun(), readEnds(), readFiled(), bootMs(), updatedMs(context)) { pid ->
            tunnelProcessRuns(context, pid)
        }

    /**
     * The tunnel up now, named by when it began (Unix ms, as text), or null
     * when no run is kept. Each start of the tunnel has its own: one from
     * the app, the quick settings tile, the widget or always-on. The app
     * saves it with a session it starts, and the session's start and
     * attempt are used only while the tunnel up names the same run
     * (lib/services/saved_tunnel.dart, SavedTunnel.isFor). The run is kept
     * before the app hears the tunnel is up ([began]).
     */
    fun runId(): String? = runId(readRun())

    /** [runId] of [run]. */
    fun runId(run: Run?): String? = run?.id?.toString()

    /**
     * [runId], or null also when the process that kept the run is gone: the
     * phone restarted, the app was updated, or the process was killed
     * without the tunnel's stop, as [unfiled] tells. A tunnel started after
     * that, by always-on at boot for one, has not kept its own run yet
     * ([began]), and an app opened over it then must not take the dead run
     * for its own. The app reads this one (MainActivity, "tunnelRun"). It
     * lists the running processes, a binder call, so never on the main
     * thread.
     */
    fun liveRunId(context: Context): String? =
        liveRunId(readRun(), bootMs(), updatedMs(context)) { pid -> tunnelProcessRuns(context, pid) }

    /** [liveRunId] of [run], with its process told by [processRuns]. */
    fun liveRunId(run: Run?, bootMs: Long, updatedMs: Long, processRuns: (Int) -> Boolean): String? =
        run?.takeUnless { gone(it, bootMs, updatedMs, processRuns) }?.let { runId(it) }

    /** The app has filed, or seen, the ends of [ids]. */
    fun filed(ids: Collection<Long>) {
        if (ids.isEmpty()) return
        MmkvManager.encodeSettings(AppConfig.PREF_TUNNEL_ENDS_FILED, filed(readFiled(), ids).toString())
    }

    /**
     * Whether the tunnel's process with [pid] still runs. Android lists
     * only this app's own processes.
     */
    private fun tunnelProcessRuns(context: Context, pid: Int): Boolean {
        val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return true
        val processes = try {
            manager.runningAppProcesses.orEmpty()
        } catch (e: Exception) {
            // Unknown: the run is taken as up, and a later launch looks again.
            return true
        }
        return processes.any { it.pid == pid && it.processName.endsWith(TUNNEL_PROCESS) }
    }

    private const val TUNNEL_PROCESS = ":RunSoLibV2RayDaemon"

    /** When the phone last started (Unix ms). */
    private fun bootMs() = System.currentTimeMillis() - SystemClock.elapsedRealtime()

    /** When this app was last installed or updated (Unix ms), or 0 when unknown. */
    private fun updatedMs(context: Context): Long = try {
        context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime
    } catch (e: Exception) {
        0L
    }

    // --- What is kept, as plain values, so the tests can drive it ---

    /**
     * A run that begins at [now] in process [pid], and the ends after it:
     * a [kept] run is from a process that died without its stop, and
     * becomes its end at its last sign of life, for its [deadReason].
     */
    fun began(
        kept: Run?,
        ends: List<End>,
        filed: Set<Long>,
        now: Long,
        pid: Int,
        bootMs: Long,
        updatedMs: Long,
    ): Pair<Run, List<End>> {
        val after = if (kept == null) ends else ends + deadEnd(kept, bootMs, updatedMs)
        return Run(now, now, pid) to pruned(after, filed)
    }

    /** The ends after [run] ended at [now] for [reason]. */
    fun ended(run: Run, ends: List<End>, filed: Set<Long>, now: Long, reason: String): List<End> =
        pruned(ends + End(run.id, now, ranS(run.id, now), reason), filed)

    /**
     * The ends not filed, oldest first. A [run] is one too when its process
     * is gone: the phone restarted or the app was updated since
     * ([deadReason]), or [processRuns] says no process of its pid runs.
     */
    fun unfiled(
        run: Run?,
        ends: List<End>,
        filed: Set<Long>,
        bootMs: Long,
        updatedMs: Long,
        processRuns: (Int) -> Boolean,
    ): List<End> {
        val out = ends.filter { it.id !in filed }.toMutableList()
        if (run != null && run.id !in filed && out.none { it.id == run.id } &&
            gone(run, bootMs, updatedMs, processRuns)
        ) {
            out += deadEnd(run, bootMs, updatedMs)
        }
        return out.sortedBy { it.endedMs }
    }

    /**
     * Whether the process that kept [run] is gone: the phone restarted or
     * the app was updated since ([deadReason]), or [processRuns] says no
     * process of its pid runs.
     */
    private fun gone(run: Run, bootMs: Long, updatedMs: Long, processRuns: (Int) -> Boolean): Boolean =
        run.aliveMs < bootMs || run.id < updatedMs || !processRuns(run.pid)

    /**
     * Why [run] ended, when its process died without its stop. A restart
     * and an update of the app each end every process of the app: a run
     * last alive before the phone's [bootMs], or begun before the app was
     * last installed ([updatedMs]), ended there, at the earlier of the two
     * when both came after it. Anything else killed the process: a force
     * stop, or Android taking its memory. A process killed that way and
     * not found before a restart or an update reads as ended by it.
     */
    fun deadReason(run: Run, bootMs: Long, updatedMs: Long): String {
        val restarted = run.aliveMs < bootMs
        val updated = run.id < updatedMs
        return when {
            restarted && updated -> if (updatedMs < bootMs) REASON_UPDATE else REASON_RESTART
            restarted -> REASON_RESTART
            updated -> REASON_UPDATE
            else -> V2RayVpnService.REASON_KILLED
        }
    }

    /** [filed] with [ids], the newest [FILED_LIMIT] of them. */
    fun filed(filed: Set<Long>, ids: Collection<Long>): JSONArray =
        JSONArray((filed + ids).sortedDescending().take(FILED_LIMIT))

    private fun deadEnd(run: Run, bootMs: Long, updatedMs: Long) =
        End(run.id, run.aliveMs, ranS(run.id, run.aliveMs), deadReason(run, bootMs, updatedMs))

    private fun ranS(startMs: Long, endMs: Long) = ((endMs - startMs) / 1000).coerceAtLeast(0)

    /** The ends the app has not filed, the newest [LIMIT], one per run. */
    private fun pruned(ends: List<End>, filed: Set<Long>): List<End> =
        ends.filter { it.id !in filed }
            .distinctBy { it.id }
            .sortedBy { it.endedMs }
            .takeLast(LIMIT)

    fun runToJson(run: Run): JSONObject =
        JSONObject().put("id", run.id).put("alive_ms", run.aliveMs).put("pid", run.pid)

    fun runFromJson(raw: String?): Run? = try {
        raw?.takeIf { it.isNotBlank() }?.let {
            val o = JSONObject(it)
            Run(o.getLong("id"), o.getLong("alive_ms"), o.getInt("pid"))
        }
    } catch (e: Exception) {
        null
    }

    fun endToJson(end: End): JSONObject = JSONObject()
        .put("id", end.id)
        .put("ended_ms", end.endedMs)
        .put("ran_s", end.ranS)
        .put("reason", end.reason)

    fun endsToJson(ends: List<End>): JSONArray = JSONArray().apply { ends.forEach { put(endToJson(it)) } }

    fun endsFromJson(raw: String?): List<End> = try {
        val array = JSONArray(raw?.takeIf { it.isNotBlank() } ?: "[]")
        (0 until array.length()).mapNotNull { i ->
            array.optJSONObject(i)?.let { o ->
                End(o.getLong("id"), o.getLong("ended_ms"), o.optLong("ran_s"), o.optString("reason"))
            }
        }
    } catch (e: Exception) {
        emptyList()
    }

    fun filedFromJson(raw: String?): Set<Long> = try {
        val array = JSONArray(raw?.takeIf { it.isNotBlank() } ?: "[]")
        (0 until array.length()).map { array.getLong(it) }.toSet()
    } catch (e: Exception) {
        emptySet()
    }

    /** An end as the app's channel gives it ("tunnelEnds"). */
    fun endToMap(end: End): Map<String, Any> = mapOf(
        "id" to end.id.toString(),
        "ended_ms" to end.endedMs,
        "ran_s" to end.ranS,
        "reason" to end.reason,
    )

    private fun readRun() = runFromJson(MmkvManager.decodeSettingsString(AppConfig.PREF_TUNNEL_RUN))
    private fun readEnds() = endsFromJson(MmkvManager.decodeSettingsString(AppConfig.PREF_TUNNEL_ENDS))
    private fun readFiled() = filedFromJson(MmkvManager.decodeSettingsString(AppConfig.PREF_TUNNEL_ENDS_FILED))

    private fun writeRun(run: Run?) {
        MmkvManager.encodeSettings(AppConfig.PREF_TUNNEL_RUN, run?.let { runToJson(it).toString() })
    }

    private fun writeEnds(ends: List<End>) {
        MmkvManager.encodeSettings(AppConfig.PREF_TUNNEL_ENDS, endsToJson(ends).toString())
    }
}
