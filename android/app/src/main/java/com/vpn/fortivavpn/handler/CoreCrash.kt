package com.vpn.fortivavpn.handler

import android.util.Log
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.BuildConfig
import fortivacore.Fortivacore
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.math.abs

/**
 * The trace of a crash of the VPN core, kept so that the app's diagnostics
 * say the core crashed until an event has carried it (clients #627).
 *
 * A Go crash in libgojni.so ends the tunnel's process (:RunSoLibV2RayDaemon)
 * with SIGABRT. The Go runtime writes the crash's trace to logcat, which
 * Android forgets within minutes, so nothing on the phone said why. The
 * core's KeepCrash (android/core/fortivacore/crash.go) now sends a copy to
 * [CRASH_FILE] in the app's files folder. At the next start of the tunnel's
 * process it moves a non-empty one to [LAST_FILE] and answers the crash's
 * short summary: the trace's first line without any address, host, link or
 * path, and the Go function it stopped in. The trace stays on the phone.
 *
 * The tunnel's process writes that answer to [REPORT_FILE] ([keep]), and
 * the app's process reads it for its diagnostics ([diagnostics]):
 * `core_crash`, and after a crash `core_crash_line` and `core_crash_func`.
 * The Dart side sends the last two only while the backend's crash_summary
 * switch is on (ConnectDiagnostics.platformReport). The summary never goes
 * into a log line, because the core log goes with every report.
 *
 * The report stays until an event the app queued has carried it: the app
 * then calls [told], which removes it. Tunnel starts do not remove it,
 * because many of them file no event: Android's own restart of the tunnel
 * after its process crashed (a null intent), always-on, the tile and the
 * widget. A crash in the middle of a session is followed by Android's
 * restart, so a report removed at the next start would be gone before
 * the user's next connect filed an event. The router's agent keeps its
 * flag the same way, until a connected event has said it (crashUntold in
 * windows/core/internal/agent/agent.go). A newer crash replaces the
 * report, and a start that finds no crash leaves it.
 *
 * The report says which version of the app crashed and when (`version`
 * and `at`). [diagnostics] drops a report of another version code, or
 * one more than [MAX_AGE_MS] off the phone's clock, and never answers
 * it. So a crash of one build is never reported by the next one after an
 * update, and a crash goes only with an event near the time it happened.
 * The app can be updated between a crash and the next start of the
 * tunnel's process, so [keep] reads in [RUN_FILE] which version started
 * the run that crashed, and keeps no report when it was another one.
 *
 * No report is kept or sent while Share connection diagnostics is off
 * ([sharing]). Turning it off or on removes the report, and while it is
 * off [NOT_SHARED_FILE] tells the tunnel's process to keep none.
 * The tunnel's process cannot read the switch itself, because it must
 * never open Flutter's preferences file (NotificationService).
 *
 * A start of the tunnel's process whose core could not set its crash
 * output leaves [NO_TRACE_FILE]. While it is there and no crash is kept,
 * [diagnostics] leaves `core_crash` out, as a version without the crash
 * file does, because a crash of that run would leave no trace.
 */
object CoreCrash {
    private const val TAG = AppConfig.TAG

    /** Where the Go runtime writes the trace of a crash of the tunnel's process. */
    const val CRASH_FILE = "core-crash-tunnel.txt"

    /** The trace of the tunnel's process's last crash. */
    const val LAST_FILE = "core-crash-tunnel-last.txt"

    /** The crash and its summary, until an event has carried it ([told]). */
    const val REPORT_FILE = "core-crash-tunnel-report.json"

    /**
     * There while the last start of the tunnel's process could not set the
     * core's crash output: a crash of that run leaves no trace. Empty.
     */
    const val NO_TRACE_FILE = "core-crash-tunnel-no-trace"

    /**
     * There while Share connection diagnostics is off ([sharing]): the
     * tunnel's process keeps no report, and [diagnostics] answers none.
     * Empty.
     */
    const val NOT_SHARED_FILE = "core-crash-tunnel-not-shared"

    /**
     * The version code of the app that last started the tunnel's process
     * ([keep]), so the next start knows which version a crash it finds
     * came from.
     */
    const val RUN_FILE = "core-crash-tunnel-run"

    /**
     * The longest a report waits for an event, 7 days. The event goes out
     * with the time it was filed, so a crash it carries reads as a crash
     * near that time: a week still covers a person who stopped using the
     * app after the crash and comes back days later, which is when the
     * crash matters most. Past that, a crash would be counted in a week it
     * did not happen in.
     */
    val MAX_AGE_MS = TimeUnit.DAYS.toMillis(7)

    /** The most characters each part of the summary keeps, as the core does. */
    private const val MAX_CHARS = 120

    /** The core's KeepCrash. Tests replace it: a JVM test has no Go core. */
    internal var keepCrash: (String) -> String = { dir -> Fortivacore.keepCrash(dir) }

    /** Where [keep] writes its lines. Tests replace it. */
    internal var log: (String) -> Unit = { line -> Log.w(TAG, line) }

    /** This app's version code. Tests replace it. */
    internal var versionCode: () -> Int = { BuildConfig.VERSION_CODE }

    /** The phone's clock, in milliseconds. Tests replace it. */
    internal var now: () -> Long = { System.currentTimeMillis() }

    /**
     * The id of the report [diagnostics] last answered with, in the app's
     * process. [told] removes only that report.
     */
    @Volatile
    private var answered: String? = null

    /**
     * Points the core's crash output at [CRASH_FILE] in [dir], the app's
     * files folder, and keeps the crash of the process's previous run until
     * an event has carried it. Called in the tunnel's process right after
     * each Libv2ray.initCoreEnv, before a core can run. Never throws: a
     * phone that cannot keep the file still starts the tunnel.
     */
    @Synchronized
    fun keep(dir: File) {
        // The version that started the run whose crash this start may find,
        // before this run's replaces it.
        val ranAs = readRun(dir)
        writeRun(dir)
        val answer = try {
            JSONObject(keepCrash(dir.path))
        } catch (t: Throwable) {
            // A core without KeepCrash, or an answer that is no JSON.
            log("[core] the core's crash output could not be set: ${t.javaClass.simpleName}")
            traceKept(dir, false)
            return
        }
        val kept = answer.optBoolean("kept", false)
        if (!kept) {
            log("[core] the core's crash output could not be set: a crash of this run leaves no trace")
        }
        traceKept(dir, kept)
        if (!answer.optBoolean("crash", false)) return
        log("[core] the core ended its last run with a crash")
        if (File(dir, NOT_SHARED_FILE).exists()) {
            log("[core] no report is kept: Share connection diagnostics is off")
            return
        }
        val version = versionCode()
        if (ranAs != version) {
            // The run that crashed was started by another version, or by
            // one that did not say which: a report would say that this
            // version crashed.
            log("[core] no report is kept: the crash was of another version of the app")
            return
        }
        // The id never leaves the phone: [told] uses it to remove only the
        // report an event carried. The version and the time decide whether
        // an event may still carry it ([fresh]).
        val report = JSONObject()
            .put("id", UUID.randomUUID().toString())
            .put("version", version)
            .put("at", crashedAt(dir))
        part(answer, "line")?.let { report.put("line", it) }
        part(answer, "func")?.let { report.put("func", it) }
        write(File(dir, REPORT_FILE), report)
    }

    /**
     * An event the app queued carried `core_crash: true`
     * (VpnEventReporter, through MainActivity's "coreCrashTold"), in the
     * app's process. The report that [diagnostics] read goes, so the next
     * event does not say the same crash again. A report that a newer crash
     * wrote after that read stays for the next event. Never throws.
     */
    @Synchronized
    fun told(dir: File) {
        answered?.let { remove(dir, it) }
    }

    /**
     * Share connection diagnostics was turned on or off
     * (VpnEventReporter.setSharing, through MainActivity's
     * "coreCrashSharing"), in the app's process. Either way the report
     * goes: one kept before the switch went off must not go out after it,
     * and one kept while it was off must not go out once it is on again.
     * While it is off, [NOT_SHARED_FILE] tells the tunnel's process to
     * keep no report ([keep]). The trace in [LAST_FILE] stays on the
     * phone, as it does while the switch is on. Never throws.
     */
    @Synchronized
    fun sharing(dir: File, on: Boolean) {
        try {
            val marker = File(dir, NOT_SHARED_FILE)
            if (on) marker.delete() else marker.createNewFile()
        } catch (_: Exception) {
        }
        File(dir, REPORT_FILE).delete()
        File(dir, "$REPORT_FILE.tmp").delete()
    }

    /** Whether this start of the tunnel's process set the crash output ([NO_TRACE_FILE]). */
    private fun traceKept(dir: File, kept: Boolean) {
        try {
            val marker = File(dir, NO_TRACE_FILE)
            if (kept) marker.delete() else marker.createNewFile()
        } catch (_: Exception) {
        }
    }

    /**
     * What MainActivity's diagnostics say about a crash of the core, in the
     * app's process: `core_crash`, true until an event has carried the
     * crash ([told]), and with it the crash's summary. The line goes only
     * when LogPrivacy would keep it in the core log too: a line it would
     * leave out there is left out here, and the function goes alone. With
     * no crash kept, `core_crash` is false, or left out while
     * [NO_TRACE_FILE] says a crash would leave no trace.
     *
     * A report of another version of the app, or more than [MAX_AGE_MS]
     * off the phone's clock, is removed and never answered. While
     * [NOT_SHARED_FILE] is there, a report is removed and `core_crash` is
     * left out, because a crash of that time leaves no report. No event is
     * sent then anyway.
     */
    @Synchronized
    fun diagnostics(dir: File): Map<String, Any> {
        val out = HashMap<String, Any>()
        var report = read(File(dir, REPORT_FILE))
        if (File(dir, NOT_SHARED_FILE).exists()) {
            report?.let { remove(dir, it.optString("id")) }
            return out
        }
        if (report != null && !fresh(report)) {
            remove(dir, report.optString("id"))
            report = null
        }
        if (report == null) {
            if (!File(dir, NO_TRACE_FILE).exists()) out["core_crash"] = false
            return out
        }
        answered = report.optString("id")
        out["core_crash"] = true
        part(report, "line")
            ?.takeUnless { LogPrivacy.namesDestination(it) }
            ?.let { out["core_crash_line"] = it }
        part(report, "func")?.let { out["core_crash_func"] = it }
        return out
    }

    /**
     * Erases what the phone keeps about the core's crashes, as when the
     * account is deleted: the trace of the last crash and the report go,
     * and [CRASH_FILE] is emptied. Emptied, not deleted: a running core's
     * runtime keeps writing to the file it was given. Never throws.
     */
    @Synchronized
    fun erase(dir: File) {
        try {
            val crash = File(dir, CRASH_FILE)
            if (crash.exists()) RandomAccessFile(crash, "rw").use { it.setLength(0) }
        } catch (_: Exception) {
        }
        File(dir, LAST_FILE).delete()
        File(dir, REPORT_FILE).delete()
        File(dir, "$REPORT_FILE.tmp").delete()
    }

    /**
     * Whether an event may carry [report]: it says this version of the app
     * crashed, at most [MAX_AGE_MS] from now either way. A report without
     * them, as one of an earlier build of this change, may not.
     */
    private fun fresh(report: JSONObject): Boolean {
        if (report.optInt("version", -1) != versionCode()) return false
        val at = report.optLong("at", 0)
        return at > 0 && abs(now() - at) <= MAX_AGE_MS
    }

    /** Removes the report in [dir] if it is still the one with [id]: a newer crash's stays. */
    private fun remove(dir: File, id: String) {
        val file = File(dir, REPORT_FILE)
        if (read(file)?.optString("id") == id) file.delete()
    }

    /**
     * When the crash happened: when the runtime wrote [LAST_FILE], which
     * KeepCrash moved without changing that time, or now if the file
     * system does not say.
     */
    private fun crashedAt(dir: File): Long =
        File(dir, LAST_FILE).lastModified().takeIf { it > 0 } ?: now()

    /** The version code [RUN_FILE] holds, or null when there is none. */
    private fun readRun(dir: File): Int? =
        try {
            File(dir, RUN_FILE).takeIf { it.isFile }?.readText()?.trim()?.toIntOrNull()
        } catch (_: Exception) {
            null
        }

    /** This version into [RUN_FILE]. Never throws. */
    private fun writeRun(dir: File) {
        try {
            File(dir, RUN_FILE).writeText(versionCode().toString())
        } catch (_: Exception) {
        }
    }

    /** A part of the summary, at most [MAX_CHARS] characters, or null when it is empty. */
    private fun part(json: JSONObject, key: String): String? {
        val text = json.optString(key, "").takeIf { it.isNotBlank() } ?: return null
        // Characters as the core counts them, so a cut never splits one.
        if (text.codePointCount(0, text.length) <= MAX_CHARS) return text
        return text.substring(0, text.offsetByCodePoints(0, MAX_CHARS))
    }

    private fun read(file: File): JSONObject? =
        try {
            if (file.isFile) JSONObject(file.readText()) else null
        } catch (_: Exception) {
            null
        }

    /** Whole or not at all, because the app's process may read it meanwhile. */
    private fun write(file: File, json: JSONObject) {
        try {
            val temp = File(file.parentFile, "${file.name}.tmp")
            temp.writeText(json.toString())
            if (!temp.renameTo(file)) temp.delete()
        } catch (_: Exception) {
        }
    }
}
