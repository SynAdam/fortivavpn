package com.vpn.fortivavpn.service

import com.vpn.fortivavpn.service.NoticeJobService.Way
import org.junit.Assert.assertEquals
import org.junit.Test

/** Where a background check for messages runs (NoticeJobService.way). */
class NoticeCheckWayTest {
    private fun way(onScreen: Boolean, appEngine: Boolean, appEngineFailed: Boolean = false) =
        NoticeJobService.way(onScreen, appEngine, appEngineFailed)

    @Test
    fun onScreenTheJobSkipsItsTurn() {
        // The app checks for itself then, whatever engine is there.
        for (appEngine in listOf(true, false)) {
            for (failed in listOf(true, false)) {
                assertEquals(Way.SKIP, way(onScreen = true, appEngine = appEngine, appEngineFailed = failed))
            }
        }
    }

    @Test
    fun withTheAppsEngineTheCheckRunsThere() {
        assertEquals(Way.APP_ENGINE, way(onScreen = false, appEngine = true))
    }

    @Test
    fun withoutTheAppsEngineTheCheckRunsInAnEngineOfItsOwn() {
        assertEquals(Way.OWN_ENGINE, way(onScreen = false, appEngine = false))
        assertEquals(Way.OWN_ENGINE, way(onScreen = false, appEngine = false, appEngineFailed = true))
    }

    @Test
    fun whenTheAppsEngineFailsTheCheckRunsInAnEngineOfItsOwn() {
        // No answer, an error or not implemented: the same job runs it.
        assertEquals(Way.OWN_ENGINE, way(onScreen = false, appEngine = true, appEngineFailed = true))
    }
}
