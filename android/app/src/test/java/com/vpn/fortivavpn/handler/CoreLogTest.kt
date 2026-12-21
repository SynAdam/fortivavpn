package com.vpn.fortivavpn.handler

import android.content.Context
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.mockito.Mockito
import java.io.File
import java.nio.file.Files
import java.util.Calendar
import java.util.TimeZone

/**
 * The core's log in a release build: a private file, kept short, whose
 * last lines join the app's logcat lines by time in a connection report.
 */
class CoreLogTest {
    private val dir: File = Files.createTempDirectory("corelog").toFile()

    private val expireLater = CoreLog.expireLater

    /** The delays the stops asked the alarm for (CoreLogReceiver). */
    private val asked = mutableListOf<Long>()

    @Before
    fun setUp() {
        CoreLog.expireLater = { _, delayMs -> asked.add(delayMs) }
    }

    @After
    fun tearDown() {
        CoreLog.expireLater = expireLater
        dir.deleteRecursively()
    }

    private fun context(): Context = Mockito.mock(Context::class.java).also {
        Mockito.`when`(it.cacheDir).thenReturn(dir)
    }

    private val tehran = TimeZone.getTimeZone("Asia/Tehran")

    private fun at(zone: TimeZone, year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int): Long =
        Calendar.getInstance(zone).apply {
            clear()
            set(year, month - 1, day, hour, minute, second)
        }.timeInMillis

    @Test
    fun aReleaseBuildSendsTheCoreLogToThePrivateFile() {
        assertEquals(File(dir, "core.log").path, CoreLog.target(context(), debugBuild = false))
    }

    @Test
    fun aDebugBuildLeavesTheCoreLogInLogcat() {
        assertNull(CoreLog.target(context(), debugBuild = true))
    }

    /** 100 lines of 9 bytes each: "line 001\n" to "line 100\n". */
    private fun hundredLines(): File = File(dir, "core.log").apply {
        writeText((1..100).joinToString("") { "line %03d\n".format(it) })
    }

    @Test
    fun aLongFileIsCutBackToItsLastWholeLines() {
        val file = hundredLines()
        // The last 100 bytes start inside line 89, so that line is left out.
        CoreLog.trim(file, max = 500, keep = 100)
        assertEquals((90..100).map { "line %03d".format(it) }, file.readLines())
    }

    @Test
    fun aCutThatStartsALineKeepsThatLine() {
        val file = hundredLines()
        // The last 99 bytes are lines 90 to 100.
        CoreLog.trim(file, max = 500, keep = 99)
        assertEquals((90..100).map { "line %03d".format(it) }, file.readLines())
    }

    @Test
    fun theCoreWritesOnAfterACut() {
        val file = hundredLines()
        CoreLog.trim(file, max = 500, keep = 99)
        file.appendText("line 101\n")
        assertEquals("line 101", CoreLog.tail(file, 1).single())
    }

    @Test
    fun aShortFileIsLeftAlone() {
        val file = File(dir, "core.log")
        val text = "line 1\nline 2\n"
        file.writeText(text)
        CoreLog.trim(file, max = 500, keep = 100)
        assertEquals(text, file.readText())
    }

    @Test
    fun noFileIsNoTrouble() {
        val file = File(dir, "core.log")
        CoreLog.trim(file)
        assertFalse(file.exists())
        assertEquals(emptyList<String>(), CoreLog.tail(file, 150))
    }

    /** A time in whole seconds, which every file system keeps. */
    private val written = 1_766_311_200_000L

    /** [hundredLines], last written at [written]. */
    private fun oldLines(): File = hundredLines().apply { assertTrue(setLastModified(written)) }

    @Test
    fun aFileNoCoreHasTouchedForFiveMinutesIsEmptied() {
        val file = oldLines()
        CoreLog.expire(file, now = written + CoreLog.KEEP_MS)
        // Emptied, not deleted: a core that still runs writes on to it.
        assertTrue(file.exists())
        assertEquals(0L, file.length())
    }

    @Test
    fun aFileTheCoreWroteToLatelyIsKept() {
        val file = oldLines()
        CoreLog.expire(file, now = written + CoreLog.KEEP_MS - 1000)
        assertEquals(900L, file.length())
    }

    @Test
    fun aQuietRunningCoresFileIsKept() {
        val file = oldLines()
        // The core wrote nothing for four minutes, and the keeper looked.
        CoreLog.keep(file, now = written + 4 * 60_000L)
        CoreLog.expire(file, now = written + CoreLog.KEEP_MS + 1000)
        assertEquals(900L, file.length())
    }

    @Test
    fun anEmptyOrMissingFileIsNoTroubleToExpire() {
        val file = File(dir, "core.log")
        CoreLog.expire(file, now = written + CoreLog.KEEP_MS)
        CoreLog.erase(file)
        assertFalse(file.exists())
    }

    @Test
    fun anEraseEmptiesTheFileAtOnceAndTheCoreWritesOn() {
        val file = hundredLines()
        CoreLog.erase(file)
        assertEquals(0L, file.length())
        file.appendText("line 101\n")
        assertEquals(listOf("line 101"), CoreLog.tail(file, 150))
    }

    @Test
    fun aStopAsksForAnAlarmThatFindsTheFileOld() {
        val file = hundredLines()
        CoreLog.stopKeeping(context())
        // A report about the stop still reads the lines.
        assertEquals("line 100", CoreLog.tail(file, 1).single())
        // Stopped at [written]. The core wrote its last line 30 seconds
        // later. The alarm fires no sooner than the delay it asked for.
        assertTrue(file.setLastModified(written + 30_000))
        CoreLog.expire(file, now = written + asked.single())
        assertEquals(0L, file.length())
    }

    @Test
    fun aCoreThatStartsLongAfterTheLastDoesNotJoinItsLines() {
        val file = oldLines()
        CoreLog.startKeeping(context())
        assertEquals(0L, file.length())
        CoreLog.stopKeeping(context())
    }

    @Test
    fun theTailIsTheLastLines() {
        val file = File(dir, "core.log")
        file.writeText((1..20).joinToString("") { "line $it\n" })
        assertEquals(listOf("line 18", "line 19", "line 20"), CoreLog.tail(file, 3))
    }

    @Test
    fun withNoCoreLinesTheLogcatLinesStayAsTheyWere() {
        val logcat = "12-21 13:30:00.123 I/com.vpn.fortivavpn( 4242): [connect] up\n"
        assertEquals(logcat, CoreLog.merge(logcat, emptyList(), 150, tehran))
    }

    @Test
    fun theCoreLinesJoinTheLogcatLinesByTime() {
        val now = at(tehran, 2026, 12, 21, 14, 0, 0)
        val logcat = listOf(
            "--------- beginning of main",
            "12-21 13:29:59.000 I/com.vpn.fortivavpn( 4242): [connect] starting",
            "12-21 13:30:02.000 W/com.vpn.fortivavpn( 4242): [connect] slow",
        ).joinToString("\n", postfix = "\n")
        // 10:00 UTC is 13:30 in Tehran.
        val core = listOf(
            "2026/12/21 10:00:00.500123 [Info] [111] app/dispatcher: one",
            "a line the core wrote with no time",
            "2026/12/21 10:00:03.000000 [Warning] [111] app/dispatcher: two",
        )
        val out = CoreLog.merge(logcat, core, 150, tehran, now).split('\n')
        assertEquals(
            listOf(
                "--------- beginning of main",
                "12-21 13:29:59.000 I/com.vpn.fortivavpn( 4242): [connect] starting",
                "12-21 13:30:00.500 I/GoLog: [Info] [111] app/dispatcher: one",
                "12-21 13:30:00.500 I/GoLog: a line the core wrote with no time",
                "12-21 13:30:02.000 W/com.vpn.fortivavpn( 4242): [connect] slow",
                "12-21 13:30:03.000 I/GoLog: [Warning] [111] app/dispatcher: two",
                "",
            ),
            out,
        )
    }

    @Test
    fun aLineWrittenDuringACutTakesItsPlaceByTime() {
        val now = at(tehran, 2026, 12, 21, 14, 0, 0)
        val logcat = listOf(
            "12-21 13:30:01.000 I/com.vpn.fortivavpn( 4242): [connect] up",
            "12-21 13:30:05.000 I/com.vpn.fortivavpn( 4242): [connect] check",
        ).joinToString("\n", postfix = "\n")
        // The core wrote "three" between the cut and the write back, so it
        // is first in the file.
        val core = listOf(
            "2026/12/21 10:00:04.000000 [Info] three",
            "2026/12/21 10:00:00.000000 [Info] one",
            "2026/12/21 10:00:02.000000 [Info] two",
        )
        assertEquals(
            listOf(
                "12-21 13:30:00.000 I/GoLog: [Info] one",
                "12-21 13:30:01.000 I/com.vpn.fortivavpn( 4242): [connect] up",
                "12-21 13:30:02.000 I/GoLog: [Info] two",
                "12-21 13:30:04.000 I/GoLog: [Info] three",
                "12-21 13:30:05.000 I/com.vpn.fortivavpn( 4242): [connect] check",
                "",
            ),
            CoreLog.merge(logcat, core, 150, tehran, now).split('\n'),
        )
    }

    @Test
    fun onlyTheLastLinesAreKept() {
        val now = at(tehran, 2026, 12, 21, 14, 0, 0)
        val logcat = "12-21 13:30:01.000 I/com.vpn.fortivavpn( 4242): [connect] up\n"
        val core = listOf(
            "2026/12/21 10:00:00.000000 [Info] one",
            "2026/12/21 10:00:02.000000 [Info] two",
        )
        assertEquals(
            "12-21 13:30:01.000 I/com.vpn.fortivavpn( 4242): [connect] up\n" +
                "12-21 13:30:02.000 I/GoLog: [Info] two\n",
            CoreLog.merge(logcat, core, 2, tehran, now),
        )
    }

    @Test
    fun aLogcatLineFromLastYearComesFirst() {
        // Ten seconds into the new year in Tehran.
        val now = at(tehran, 2027, 1, 1, 0, 0, 10)
        val logcat = "12-31 23:59:59.000 I/com.vpn.fortivavpn( 4242): [connect] old\n"
        // 2026-12-31 20:30:05 UTC is 2027-01-01 00:00:05 in Tehran.
        val core = listOf("2026/12/31 20:30:05.000000 [Info] new")
        assertEquals(
            "12-31 23:59:59.000 I/com.vpn.fortivavpn( 4242): [connect] old\n" +
                "01-01 00:00:05.000 I/GoLog: [Info] new\n",
            CoreLog.merge(logcat, core, 150, tehran, now),
        )
    }

    @Test
    fun theDigitsDoNotFollowThePhonesLanguage() {
        val before = java.util.Locale.getDefault()
        java.util.Locale.setDefault(java.util.Locale.forLanguageTag("fa-IR"))
        try {
            val out = CoreLog.merge("", listOf("2026/12/21 10:00:00.000000 [Info] one"), 150, tehran)
            assertEquals("12-21 13:30:00.000 I/GoLog: [Info] one\n", out)
        } finally {
            java.util.Locale.setDefault(before)
        }
    }

    @Test
    fun theCoreLinesStillGoThroughLogPrivacy() {
        val core = listOf(
            "2026/12/21 10:00:00.000000 [Info] [111] app/dispatcher: sniffed domain: example.com",
            "2026/12/21 10:00:00.100000 [Info] [111] proxy/vless/outbound: tunneling request to tcp:198.51.100.7:443",
            "2026/12/21 10:00:00.200000 [Info] [222] proxy/socks: TCP Connect request to tcp:10.10.34.35:443",
            "2026/12/21 10:00:00.300000 [Info] autoselect[proxy]: probe failed -> proxy-2 (was proxy-1)",
        )
        val out = LogPrivacy.scrub(CoreLog.merge("", core, 150, tehran)).trimEnd('\n').split('\n')
        assertEquals(
            listOf(
                "12-21 13:30:00.300 I/GoLog: [Info] autoselect[proxy]: probe failed -> proxy-2 (was proxy-1)",
                LogPrivacy.summary(3, 1, 0),
            ),
            out,
        )
    }
}
