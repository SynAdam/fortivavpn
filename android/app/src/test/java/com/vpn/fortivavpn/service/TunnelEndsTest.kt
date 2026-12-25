package com.vpn.fortivavpn.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The ends of tunnels kept for the app to file (TunnelEnds). A tunnel that
 * stopped while the app's process was gone never got a session end row.
 */
class TunnelEndsTest {
    private val start = 1_700_000_000_000L
    private val minute = 60_000L
    private val pid = 4242

    @Test
    fun aRunThatEndsKeepsWhenWhyAndHowLong() {
        val (run, _) = TunnelEnds.began(null, emptyList(), emptySet(), start, pid, bootMs = 0L, updatedMs = 0L)
        val ends = TunnelEnds.ended(run, emptyList(), emptySet(), start + 10 * minute, V2RayVpnService.REASON_USER_STOP)
        assertEquals(listOf(TunnelEnds.End(start, start + 10 * minute, 600, "user_stop")), ends)
    }

    @Test
    fun anEndTheAppHasFiledIsNotGivenAgain() {
        val end = TunnelEnds.End(start, start + minute, 60, "")
        val filed = TunnelEnds.filedFromJson(TunnelEnds.filed(emptySet(), listOf(start)).toString())
        assertEquals(emptyList<TunnelEnds.End>(), TunnelEnds.unfiled(null, listOf(end), filed, bootMs = 0L, updatedMs = 0L) { true })
    }

    @Test
    fun theTunnelProcessDropsFiledEndsWhenItKeepsTheNext() {
        val first = TunnelEnds.End(start, start + minute, 60, "")
        val run = TunnelEnds.Run(start + 2 * minute, start + 2 * minute, pid)
        val ends = TunnelEnds.ended(run, listOf(first), setOf(start), start + 3 * minute, "revoked")
        assertEquals(listOf(start + 2 * minute), ends.map { it.id })
    }

    @Test
    fun aRunWhoseProcessIsGoneEndedKilledAtItsLastSignOfLife() {
        // A force stop or Android taking the process's memory: no stop ran,
        // and the phone and the app are the same as when the run began.
        val run = TunnelEnds.Run(start, start + 7 * minute, pid)
        val ends = TunnelEnds.unfiled(run, emptyList(), emptySet(), bootMs = start - 60 * minute, updatedMs = start - minute) { false }
        assertEquals(listOf(TunnelEnds.End(start, start + 7 * minute, 420, "killed")), ends)
    }

    @Test
    fun aRunWhoseProcessStillRunsIsNotAnEnd() {
        // The app opened over a tunnel that is up.
        val run = TunnelEnds.Run(start, start + 7 * minute, pid)
        val ends = TunnelEnds.unfiled(run, emptyList(), emptySet(), bootMs = 0L, updatedMs = 0L) { it == pid }
        assertEquals(emptyList<TunnelEnds.End>(), ends)
    }

    @Test
    fun aRunFromBeforeTheRestartEndedThereThoughItsPidRunsAgain() {
        // After a reboot another process can have the same pid. The phone
        // went off with the tunnel up: no failure, so not killed.
        val run = TunnelEnds.Run(start, start + 7 * minute, pid)
        val ends = TunnelEnds.unfiled(run, emptyList(), emptySet(), bootMs = start + 8 * minute, updatedMs = 0L) { true }
        assertEquals(listOf(TunnelEnds.End(start, start + 7 * minute, 420, "phone_restart")), ends)
    }

    @Test
    fun aRunBegunBeforeTheAppWasUpdatedEndedThereThoughItsPidRunsAgain() {
        // An update ends every process of the app, as Google Play does
        // overnight. No failure, so not killed.
        val run = TunnelEnds.Run(start, start + 7 * minute, pid)
        val ends = TunnelEnds.unfiled(run, emptyList(), emptySet(), bootMs = 0L, updatedMs = start + 8 * minute) { true }
        assertEquals(listOf(TunnelEnds.End(start, start + 7 * minute, 420, "app_update")), ends)
    }

    @Test
    fun aRunBegunAfterTheUpdateIsStillUp() {
        val run = TunnelEnds.Run(start, start + 7 * minute, pid)
        val ends = TunnelEnds.unfiled(run, emptyList(), emptySet(), bootMs = 0L, updatedMs = start - minute) { it == pid }
        assertEquals(emptyList<TunnelEnds.End>(), ends)
    }

    @Test
    fun theFirstOfARestartAndAnUpdateEndedTheRun() {
        val run = TunnelEnds.Run(start, start + 7 * minute, pid)
        val updateFirst = TunnelEnds.deadReason(run, bootMs = start + 20 * minute, updatedMs = start + 10 * minute)
        val restartFirst = TunnelEnds.deadReason(run, bootMs = start + 10 * minute, updatedMs = start + 20 * minute)
        assertEquals("app_update", updateFirst)
        assertEquals("phone_restart", restartFirst)
    }

    @Test
    fun theNextRunTurnsADeadRunIntoItsEnd() {
        val dead = TunnelEnds.Run(start, start + 3 * minute, pid)
        val (run, ends) = TunnelEnds.began(dead, emptyList(), emptySet(), start + 60 * minute, pid + 1, bootMs = 0L, updatedMs = 0L)
        assertEquals(TunnelEnds.Run(start + 60 * minute, start + 60 * minute, pid + 1), run)
        assertEquals(listOf(TunnelEnds.End(start, start + 3 * minute, 180, "killed")), ends)
    }

    @Test
    fun theNextRunAfterARestartOrAnUpdateKeepsWhatEndedTheDeadRun() {
        // Always-on starts the tunnel again before anyone opens the app.
        val dead = TunnelEnds.Run(start, start + 3 * minute, pid)
        val now = start + 60 * minute
        val (_, afterRestart) = TunnelEnds.began(dead, emptyList(), emptySet(), now, pid + 1, bootMs = now - minute, updatedMs = 0L)
        val (_, afterUpdate) = TunnelEnds.began(dead, emptyList(), emptySet(), now, pid + 1, bootMs = 0L, updatedMs = now - minute)
        assertEquals(listOf("phone_restart"), afterRestart.map { it.reason })
        assertEquals(listOf("app_update"), afterUpdate.map { it.reason })
    }

    @Test
    fun aDeadRunTheAppFiledAtLaunchIsNotKeptByTheNextRun() {
        val dead = TunnelEnds.Run(start, start + 3 * minute, pid)
        val (_, ends) = TunnelEnds.began(dead, emptyList(), setOf(start), start + 60 * minute, pid + 1, bootMs = 0L, updatedMs = 0L)
        assertEquals(emptyList<TunnelEnds.End>(), ends)
    }

    @Test
    fun aRunWithItsEndKeptIsGivenOnce() {
        val run = TunnelEnds.Run(start, start + minute, pid)
        val end = TunnelEnds.End(start, start + 2 * minute, 120, "user_stop")
        val ends = TunnelEnds.unfiled(run, listOf(end), emptySet(), bootMs = 0L, updatedMs = 0L) { false }
        assertEquals(listOf(end), ends)
    }

    @Test
    fun onlyTheNewestEndsAreKept() {
        var ends = emptyList<TunnelEnds.End>()
        for (i in 0 until TunnelEnds.LIMIT + 3) {
            val at = start + i * minute
            ends = TunnelEnds.ended(TunnelEnds.Run(at, at, pid), ends, emptySet(), at + 1000, "")
        }
        assertEquals(TunnelEnds.LIMIT, ends.size)
        assertEquals(start + 3 * minute, ends.first().id)
    }

    @Test
    fun theEndsAreGivenOldestFirst() {
        val later = TunnelEnds.End(start + 5 * minute, start + 6 * minute, 60, "")
        val earlier = TunnelEnds.End(start, start + minute, 60, "revoked")
        val dead = TunnelEnds.Run(start + 2 * minute, start + 3 * minute, pid)
        val ends = TunnelEnds.unfiled(dead, listOf(later, earlier), emptySet(), bootMs = 0L, updatedMs = 0L) { false }
        assertEquals(listOf(start, start + 2 * minute, start + 5 * minute), ends.map { it.id })
    }

    @Test
    fun theFiledIdsKeepTheNewest() {
        val ids = (0L until TunnelEnds.FILED_LIMIT + 5L).map { start + it }
        val filed = TunnelEnds.filedFromJson(TunnelEnds.filed(emptySet(), ids).toString())
        assertEquals(TunnelEnds.FILED_LIMIT, filed.size)
        assertTrue(ids.last() in filed)
        assertTrue(ids.first() !in filed)
    }

    @Test
    fun whatIsKeptReadsBack() {
        val run = TunnelEnds.Run(start, start + minute, pid)
        assertEquals(run, TunnelEnds.runFromJson(TunnelEnds.runToJson(run).toString()))
        val ends = listOf(TunnelEnds.End(start, start + minute, 60, "network_lost"))
        assertEquals(ends, TunnelEnds.endsFromJson(TunnelEnds.endsToJson(ends).toString()))
    }

    @Test
    fun nothingOrSomethingBrokenReadsAsNothing() {
        assertNull(TunnelEnds.runFromJson(null))
        assertNull(TunnelEnds.runFromJson("{"))
        assertEquals(emptyList<TunnelEnds.End>(), TunnelEnds.endsFromJson("not json"))
        assertEquals(emptySet<Long>(), TunnelEnds.filedFromJson(""))
    }

    @Test
    fun theChannelGivesTheIdAsText() {
        val map = TunnelEnds.endToMap(TunnelEnds.End(start, start + minute, 60, "user_stop"))
        assertEquals(start.toString(), map["id"])
        assertEquals(start + minute, map["ended_ms"])
        assertEquals(60L, map["ran_s"])
        assertEquals("user_stop", map["reason"])
    }

    @Test
    fun eachStartOfTheTunnelIsNamedByWhenItBegan() {
        // The app connects, then the tunnel stops while the app is gone and
        // starts again from the quick settings tile a day later.
        val (first, ends) = TunnelEnds.began(null, emptyList(), emptySet(), start, pid, bootMs = 0L, updatedMs = 0L)
        val stopped = TunnelEnds.ended(first, ends, emptySet(), start + 10 * minute, V2RayVpnService.REASON_USER_STOP)
        val (again, _) = TunnelEnds.began(null, stopped, emptySet(), start + 36 * 60 * minute, pid, bootMs = 0L, updatedMs = 0L)
        assertEquals(start.toString(), TunnelEnds.runId(first))
        assertEquals((start + 36 * 60 * minute).toString(), TunnelEnds.runId(again))
        // The keeper and a reopened app put back the app's session only for
        // the same run.
        assertTrue(TunnelEnds.runId(first) != TunnelEnds.runId(again))
    }

    @Test
    fun noRunKeptNamesNoTunnel() {
        assertNull(TunnelEnds.runId(null))
        assertNull(TunnelEnds.runId(TunnelEnds.runFromJson("{")))
    }

    @Test
    fun aRunWhoseProcessIsGoneNamesNoTunnelToTheApp() {
        val run = TunnelEnds.Run(start, start + 30 * minute, pid)
        val before = start - minute
        // Up, in its own process.
        assertEquals(start.toString(), TunnelEnds.liveRunId(run, bootMs = before, updatedMs = before) { it == pid })
        // Kept before the phone restarted. Always-on starts the next tunnel
        // at boot, and an app opened before that tunnel keeps its own run
        // must not take this one for it.
        assertNull(TunnelEnds.liveRunId(run, bootMs = start + 40 * minute, updatedMs = before) { true })
        // Begun before the app was updated.
        assertNull(TunnelEnds.liveRunId(run, bootMs = before, updatedMs = start + minute) { true })
        // Its process was killed.
        assertNull(TunnelEnds.liveRunId(run, bootMs = before, updatedMs = before) { false })
        assertNull(TunnelEnds.liveRunId(null, bootMs = 0L, updatedMs = 0L) { true })
    }
}
