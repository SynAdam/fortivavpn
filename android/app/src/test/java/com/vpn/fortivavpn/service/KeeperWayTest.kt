package com.vpn.fortivavpn.service

import com.vpn.fortivavpn.service.KeeperJobService.Way
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Where a keeper job sends its heartbeat (KeeperJobService.way), and what
 * the keeper's Dart hears when it asks whether the app runs
 * (KeeperJobService.appReadsItsOwn).
 */
class KeeperWayTest {
    private val both = listOf(true, false)

    private fun way(
        running: Boolean = false,
        shown: Boolean,
        appEngine: Boolean,
        appEngineFailed: Boolean = false,
    ) = KeeperJobService.way(running, shown, appEngine, appEngineFailed)

    @Test
    fun shownAndSilentTheAppsEngineSendsTheBeat() {
        // The job starts only after the app was silent for 7 minutes. With
        // an activity showing the engine, its timer is held: the app's own
        // Dart sends the beat, and no second engine is built.
        assertEquals(Way.APP_ENGINE, way(shown = true, appEngine = true))
    }

    @Test
    fun withNoEngineTheKeeperRunsInItsOwn() {
        assertEquals(Way.OWN_ENGINE, way(shown = false, appEngine = false))
    }

    @Test
    fun anEngineWithoutAnActivityLeavesItToTheKeepersOwn() {
        // The app's engine reads no counters without an activity
        // (AppEngine.shown), so it could not send the beat.
        assertEquals(Way.OWN_ENGINE, way(shown = false, appEngine = true))
    }

    @Test
    fun whenTheAppsEngineFailsTheKeeperRunsInItsOwn() {
        // An error or not implemented: the same job runs the keeper.
        for (appEngine in both) {
            assertEquals(Way.OWN_ENGINE, way(shown = true, appEngine = appEngine, appEngineFailed = true))
            assertEquals(Way.OWN_ENGINE, way(shown = false, appEngine = appEngine, appEngineFailed = true))
        }
    }

    @Test
    fun aJobAlreadyRunningMakesTheNextOneSkip() {
        for (shown in both) {
            for (appEngine in both) {
                for (failed in both) {
                    assertEquals(
                        Way.SKIP,
                        way(running = true, shown = shown, appEngine = appEngine, appEngineFailed = failed),
                    )
                }
            }
        }
    }

    @Test
    fun anActivityWhoseEngineHasNotStartedDartSkips() {
        // The app is starting and reads its own. Its Dart could not answer,
        // and an engine of the job's own would find the app running.
        assertEquals(Way.SKIP, way(shown = true, appEngine = false))
    }

    @Test
    fun theAppReadsItsOwnOnlyWhileShownAndNotFailed() {
        assertTrue(KeeperJobService.appReadsItsOwn(shown = true, appEngineFailed = false))
        // The fallback after a failed ask: the keeper's own Dart must send
        // the beat, so it must not hear that the app runs.
        assertFalse(KeeperJobService.appReadsItsOwn(shown = true, appEngineFailed = true))
        assertFalse(KeeperJobService.appReadsItsOwn(shown = false, appEngineFailed = false))
        assertFalse(KeeperJobService.appReadsItsOwn(shown = false, appEngineFailed = true))
    }
}
