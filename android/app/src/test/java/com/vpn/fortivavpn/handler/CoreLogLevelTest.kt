package com.vpn.fortivavpn.handler

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import com.vpn.fortivavpn.dto.V2rayConfig
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The core's log in every config the tunnel runs: info, for the log tail of
 * connection reports, and in a release build to the private file
 * (CoreLog), never to logcat, with no access log.
 */
class CoreLogLevelTest {
    private lateinit var rig: ConfigRig

    @Before
    fun setUp() {
        rig = ConfigRig()
    }

    @After
    fun tearDown() {
        rig.close()
    }

    private fun logs(): List<JsonObject> {
        rig.door("door-0", DoorConfigsTest.XHTTP_REALITY)
        rig.door("door-1", DoorConfigsTest.TCP_REALITY)
        val one = V2rayConfigManager.getV2rayConfig(rig.context, "door-0")
        val group = V2rayConfigManager.getV2rayAutoSelectConfig(rig.context, listOf("door-0", "door-1"))
        assertTrue(one.status)
        assertTrue(group.status)
        return listOf(one.content, group.content).map { JsonParser.parseString(it).asJsonObject.getAsJsonObject("log") }
    }

    @Test
    fun theOneDoorAndTheDoorGroupBothLogAtInfo() {
        for (log in logs()) assertEquals("info", log.get("loglevel").asString)
    }

    @Test
    fun aDebugBuildLeavesTheLogInLogcat() {
        // The tests run as a debug build.
        for (log in logs()) {
            assertFalse(log.has("access"))
            assertFalse(log.has("error"))
        }
    }

    @Test
    fun aReleaseBuildWritesTheErrorLogToTheFileAndNoAccessLog() {
        val log = V2rayConfig.LogBean(loglevel = "debug", access = "/cache/core.log")
        V2rayConfigManager.infoLog(log, "/cache/core.log")
        assertEquals("info", log.loglevel)
        // The core's word for no access log, as on Windows. Unset would
        // send it to logcat.
        assertEquals("none", log.access)
        assertEquals("/cache/core.log", log.error)
    }
}
