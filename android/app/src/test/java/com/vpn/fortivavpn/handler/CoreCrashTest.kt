package com.vpn.fortivavpn.handler

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.concurrent.TimeUnit

/**
 * A crash of the VPN core (#627): the tunnel's process keeps it, and the
 * app's diagnostics say so, with its short summary, until an event has
 * carried it. A JVM test has no Go core, so the core's KeepCrash is
 * replaced by its answers (android/core/fortivacore/crash_test.go tests
 * the core's side with a process that really crashes).
 */
class CoreCrashTest {
    private val dir: File = Files.createTempDirectory("corecrash").toFile()

    private val keepCrash = CoreCrash.keepCrash
    private val log = CoreCrash.log
    private val versionCode = CoreCrash.versionCode
    private val now = CoreCrash.now

    /** What KeepCrash answers next. */
    private var answer = CLEAN

    /** The app's version code, which an update changes. */
    private var version = 95

    /** The phone's clock. */
    private var clock = 1_766_000_000_000L

    /** The lines CoreCrash logged. */
    private val logged = mutableListOf<String>()

    @Before
    fun setUp() {
        CoreCrash.keepCrash = { answer }
        CoreCrash.log = { logged.add(it) }
        CoreCrash.versionCode = { version }
        CoreCrash.now = { clock }
        // The run before each test's first start was of this version too.
        File(dir, CoreCrash.RUN_FILE).writeText("$version")
    }

    @After
    fun tearDown() {
        CoreCrash.keepCrash = keepCrash
        CoreCrash.log = log
        CoreCrash.versionCode = versionCode
        CoreCrash.now = now
        dir.deleteRecursively()
    }

    /** A start of the tunnel's process after a run that ended as [answer] says. */
    private fun processStarts(answer: String) {
        this.answer = answer
        CoreCrash.keep(dir)
    }

    private fun diagnostics() = CoreCrash.diagnostics(dir)

    /** The app queued an event that carried what [diagnostics] answered. */
    private fun eventCarried(): Map<String, Any> {
        val read = diagnostics()
        CoreCrash.told(dir)
        return read
    }

    @Test
    fun diagnosticsSayNoCrashAfterACleanStart() {
        processStarts(CLEAN)
        assertEquals(mapOf("core_crash" to false), diagnostics())
        assertTrue(logged.isEmpty())
        assertFalse(File(dir, CoreCrash.NO_TRACE_FILE).exists())
    }

    @Test
    fun diagnosticsSayNoCrashBeforeTheTunnelsProcessEverRan() {
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun theFirstEventAfterACrashCarriesItsSummary() {
        processStarts(CRASHED)
        val report = mapOf(
            "core_crash" to true,
            "core_crash_line" to "fatal error: out of memory",
            "core_crash_func" to "github.com/xtls/xray-core/common/buf.NewWithSize",
        )
        // Reads that no event carried, such as the carrier's, leave it.
        assertEquals(report, diagnostics())
        assertEquals(report, diagnostics())
        assertEquals(report, eventCarried())
        assertEquals(mapOf("core_crash" to false), diagnostics())
        // A second event of the same read finds nothing left to remove.
        CoreCrash.told(dir)
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun tunnelStartsThatFileNoEventLeaveTheCrash() {
        // The core crashes in the middle of a session. Android restarts the
        // tunnel's service with a null intent, and the app files no event
        // for a tunnel it did not start. Later the user connects again, and
        // the app reconnects by itself: KeepCrash is called with each
        // service's start, and finds no crash.
        processStarts(CRASHED)
        repeat(3) {
            processStarts(CLEAN)
            assertEquals(true, diagnostics()["core_crash"])
        }
        // The connect's event carries it.
        assertEquals(true, eventCarried()["core_crash"])
        processStarts(CLEAN)
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun noReadInThisProcessRemovesNothing() {
        processStarts(CRASHED)
        CoreCrash.told(dir)
        assertEquals(true, diagnostics()["core_crash"])
    }

    @Test
    fun aCrashKeptAfterTheEventsReadStaysForTheNextEvent() {
        processStarts(crashed("panic: first", "main.first"))
        val read = diagnostics()
        assertEquals("panic: first", read["core_crash_line"])
        // The core crashes again, and the restarted process keeps that
        // crash, before the event of the first read is queued.
        processStarts(crashed("panic: second", "main.second"))
        CoreCrash.told(dir)
        assertEquals("panic: second", eventCarried()["core_crash_line"])
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun theSummaryNeverGoesIntoALogLine() {
        processStarts(CRASHED)
        assertEquals(listOf("[core] the core ended its last run with a crash"), logged)
        val text = logged.joinToString("\n")
        assertFalse(text.contains("out of memory"))
        assertFalse(text.contains("NewWithSize"))
    }

    @Test
    fun aCrashFoundWithNoTunnelGoesWithTheNextEvent() {
        // A real ping (V2RayTestService) started the process after the
        // crash, and the process ended with no tunnel.
        processStarts(CRASHED)
        // The next process finds no crash of its own.
        processStarts(CLEAN)
        assertEquals(true, eventCarried()["core_crash"])
        assertEquals(false, diagnostics()["core_crash"])
    }

    @Test
    fun aNewCrashReplacesTheOneBefore() {
        processStarts(CRASHED)
        processStarts("""{"crash":true,"line":"panic: x","kept":true}""")
        assertEquals(mapOf("core_crash" to true, "core_crash_line" to "panic: x"), eventCarried())
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun aLineThatLogPrivacyLeavesOutOfTheLogIsLeftOutHereToo() {
        // The core's filter takes out what names an address or a host. A
        // line it missed one in, or that names a lookup, goes no further:
        // the crash and its function still go.
        for (line in listOf(
            "panic: dial tcp 192.0.2.10:443: i/o timeout",
            "panic: read udp [2001:db8::1]:53: refused",
            "panic: tls: handshake with door.example.net failed",
            "panic: lookup <removed> on <removed>: no such host",
        )) {
            processStarts(crashed(line, "main.main"))
            assertEquals(line, mapOf("core_crash" to true, "core_crash_func" to "main.main"), diagnostics())
        }
        processStarts(crashed("panic: dial tcp <removed>: i/o timeout", "main.main"))
        assertEquals("panic: dial tcp <removed>: i/o timeout", diagnostics()["core_crash_line"])
    }

    @Test
    fun eachPartIsCutTo120Characters() {
        processStarts(crashed("fatal error: " + "x".repeat(200), "a/" + "b".repeat(200)))
        val d = diagnostics()
        assertEquals("fatal error: " + "x".repeat(107), d["core_crash_line"])
        assertEquals("a/" + "b".repeat(118), d["core_crash_func"])
        // A character outside the Basic Multilingual Plane is never split.
        processStarts(crashed("panic: " + "\uD83D\uDE00".repeat(130), ""))
        assertEquals("panic: " + "\uD83D\uDE00".repeat(113), diagnostics()["core_crash_line"])
    }

    @Test
    fun aCoreThatCannotKeepItsCrashesStillStarts() {
        // A crash of such a run leaves no trace, so the diagnostics say
        // nothing about crashes, as a version without the crash file does,
        // rather than "no crash".
        CoreCrash.keepCrash = { throw UnsatisfiedLinkError("no keepCrash") }
        CoreCrash.keep(dir)
        assertEquals(emptyMap<String, Any>(), diagnostics())
        assertEquals(listOf("[core] the core's crash output could not be set: UnsatisfiedLinkError"), logged)

        logged.clear()
        CoreCrash.keepCrash = { answer }
        processStarts(CLEAN)
        assertEquals(mapOf("core_crash" to false), diagnostics())
        processStarts("""{"crash":false,"kept":false}""")
        assertEquals(listOf("[core] the core's crash output could not be set: a crash of this run leaves no trace"), logged)
        assertEquals(emptyMap<String, Any>(), diagnostics())
        processStarts(CLEAN)
        processStarts("no json")
        assertEquals(emptyMap<String, Any>(), diagnostics())
    }

    @Test
    fun aCrashFoundByAStartThatCannotKeepTheNextOneStillGoes() {
        processStarts("""{"crash":true,"line":"panic: y","kept":false}""")
        assertEquals(mapOf("core_crash" to true, "core_crash_line" to "panic: y"), eventCarried())
        // Told, and this run's crash would leave no trace.
        assertEquals(emptyMap<String, Any>(), diagnostics())
    }

    @Test
    fun aBrokenReportIsNoCrash() {
        File(dir, CoreCrash.REPORT_FILE).writeText("{\"line\":")
        assertEquals(mapOf("core_crash" to false), eventCarried())
        // The next crash replaces it.
        processStarts(CRASHED)
        assertEquals(true, diagnostics()["core_crash"])
    }

    @Test
    fun deletingTheAccountErasesTheCrash() {
        File(dir, CoreCrash.CRASH_FILE).writeText("panic: a trace a dead process left\n")
        File(dir, CoreCrash.LAST_FILE).writeText("panic: the last crash\n")
        processStarts(CRASHED)

        CoreCrash.erase(dir)

        assertEquals(mapOf("core_crash" to false), diagnostics())
        assertFalse(File(dir, CoreCrash.LAST_FILE).exists())
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
        // Emptied, not deleted: a running core's runtime still holds it.
        val crash = File(dir, CoreCrash.CRASH_FILE)
        assertTrue(crash.exists())
        assertEquals(0L, crash.length())
    }

    @Test
    fun turningSharingOffRemovesTheReport() {
        processStarts(CRASHED)
        assertEquals(true, diagnostics()["core_crash"])

        CoreCrash.sharing(dir, false)

        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
        assertTrue(File(dir, CoreCrash.NOT_SHARED_FILE).exists())
        // No event is sent while it is off, and a crash of that time
        // leaves no report, so the key is left out.
        assertEquals(emptyMap<String, Any>(), diagnostics())
    }

    @Test
    fun noReportIsKeptWhileSharingIsOff() {
        CoreCrash.sharing(dir, false)
        processStarts(CRASHED)
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
        assertEquals(
            listOf(
                "[core] the core ended its last run with a crash",
                "[core] no report is kept: Share connection diagnostics is off",
            ),
            logged,
        )
        assertEquals(emptyMap<String, Any>(), diagnostics())

        // Turned on a day later: the crash of the time it was off never goes.
        clock += TimeUnit.DAYS.toMillis(1)
        CoreCrash.sharing(dir, true)
        assertFalse(File(dir, CoreCrash.NOT_SHARED_FILE).exists())
        assertEquals(mapOf("core_crash" to false), diagnostics())
        // A crash after that goes again.
        processStarts(CRASHED)
        assertEquals(true, eventCarried()["core_crash"])
    }

    @Test
    fun turningSharingOnRemovesAReportKeptWhileItWasOff() {
        // Turned off by a version before this change, or with no answer to
        // the call: the tunnel's process kept the report.
        processStarts(CRASHED)
        CoreCrash.sharing(dir, true)
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun aReportWrittenAsSharingWentOffIsNotAnswered() {
        // The tunnel's process found no marker, and wrote the report after
        // the app's process had turned sharing off.
        processStarts(CRASHED)
        File(dir, CoreCrash.NOT_SHARED_FILE).createNewFile()
        assertEquals(emptyMap<String, Any>(), diagnostics())
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
    }

    @Test
    fun aCrashOfAnotherVersionIsNeverReported() {
        processStarts(CRASHED)
        // The app is updated before an event has carried the crash.
        version = 97
        assertEquals(mapOf("core_crash" to false), eventCarried())
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
        // Nor after going back, as a test install can: a run that version
        // 97 started crashes.
        processStarts(CLEAN)
        processStarts(CRASHED)
        assertEquals(true, diagnostics()["core_crash"])
        version = 95
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun aCrashBeforeAnUpdateFoundAfterItKeepsNoReport() {
        // Version 95 started the run that crashed. The app is updated
        // before the tunnel's process starts again.
        version = 97
        processStarts(CRASHED)
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
        assertEquals(
            "[core] no report is kept: the crash was of another version of the app",
            logged.last(),
        )
        assertEquals(mapOf("core_crash" to false), diagnostics())
        // A crash of a run that version 97 started goes.
        processStarts(CRASHED)
        assertEquals(true, eventCarried()["core_crash"])
    }

    @Test
    fun aCrashOfARunThatDidNotSayItsVersionKeepsNoReport() {
        File(dir, CoreCrash.RUN_FILE).delete()
        processStarts(CRASHED)
        assertEquals(mapOf("core_crash" to false), diagnostics())
        assertEquals("$version", File(dir, CoreCrash.RUN_FILE).readText())
    }

    @Test
    fun aReportOlderThanAWeekIsDropped() {
        processStarts(CRASHED)
        clock += CoreCrash.MAX_AGE_MS
        assertEquals(true, diagnostics()["core_crash"])
        clock += 1
        assertEquals(mapOf("core_crash" to false), eventCarried())
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
    }

    @Test
    fun aReportFromMoreThanAWeekAheadIsDropped() {
        // The phone's clock was set back after the crash.
        processStarts(CRASHED)
        clock -= CoreCrash.MAX_AGE_MS + 1
        assertEquals(mapOf("core_crash" to false), diagnostics())
    }

    @Test
    fun theCrashsTimeIsWhenItsTraceWasWritten() {
        // KeepCrash moves the trace without changing its time.
        val trace = File(dir, CoreCrash.LAST_FILE)
        fun traceWritten(daysAgo: Long) {
            CoreCrash.keepCrash = {
                trace.writeText("fatal error: out of memory\n")
                trace.setLastModified(clock - TimeUnit.DAYS.toMillis(daysAgo))
                answer
            }
        }
        traceWritten(8)
        processStarts(CRASHED)
        assertEquals(mapOf("core_crash" to false), diagnostics())

        traceWritten(6)
        processStarts(CRASHED)
        assertEquals(true, diagnostics()["core_crash"])
    }

    @Test
    fun aReportWithoutItsVersionAndTimeIsNotSent() {
        // As the build before this change wrote it.
        File(dir, CoreCrash.REPORT_FILE).writeText("""{"id":"a","line":"panic: x"}""")
        assertEquals(mapOf("core_crash" to false), diagnostics())
        assertFalse(File(dir, CoreCrash.REPORT_FILE).exists())
    }

    @Test
    fun everyStartOfTheCoreKeepsItsCrashes() {
        // Each place that readies the Go core in the tunnel's process
        // points its crash output at the file right after.
        val sources = File("src/main/java/com/vpn/fortivavpn")
        val inits = sources.walkTopDown().filter { it.extension == "kt" }
            .filter { it.readText().contains("Libv2ray.initCoreEnv(") }.toList()
        assertEquals(setOf("V2RayServiceManager.kt", "V2RayTestService.kt"), inits.map { it.name }.toSet())
        for (file in inits) {
            val text = file.readText()
            val init = text.indexOf("Libv2ray.initCoreEnv(")
            val keep = text.indexOf("CoreCrash.keep(", init)
            assertTrue(file.name, keep > init && text.substring(init, keep).count { it == '\n' } <= 5)
        }
    }

    @Test
    fun nothingTurnsTheCrashOutputOffOrElsewhere() {
        // Psiphon's psi package can point the Go runtime's crash output at
        // its own file or turn it off. Nothing in Psiphon, Xray-core or
        // AndroidLibXrayLite calls those two itself (fortivacore/crash.go),
        // so only a call from the app could take the crash file away.
        val sources = File("src/main/java").walkTopDown()
            .filter { it.extension == "kt" || it.extension == "java" }.toList()
        // The scan reads the code that starts Psiphon, so an empty result is no pass.
        assertTrue(sources.any { it.name == "PsiphonCore.kt" && it.readText().contains("Psi.start(") })
        val calls = sources.filter { f ->
            val text = f.readText()
            text.contains("configureCrashHandling") || text.contains("resetCrashHandling")
        }.map { it.name }
        assertEquals(emptyList<String>(), calls)
    }

    private companion object {
        const val CLEAN = """{"crash":false,"kept":true}"""
        const val CRASHED =
            """{"crash":true,"line":"fatal error: out of memory","func":"github.com/xtls/xray-core/common/buf.NewWithSize","kept":true}"""

        /** KeepCrash's answer for a crash with this summary. */
        fun crashed(line: String, func: String): String =
            org.json.JSONObject().put("crash", true).put("line", line).put("func", func).put("kept", true).toString()
    }
}
