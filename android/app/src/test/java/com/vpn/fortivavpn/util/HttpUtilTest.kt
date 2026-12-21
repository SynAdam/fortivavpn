package com.vpn.fortivavpn.util

import android.util.Log
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.mockito.MockedStatic
import org.mockito.Mockito

/**
 * What HttpUtil.resolveHostToIP writes to logcat about a door's host. A
 * release build names neither the host nor its addresses.
 */
class HttpUtilTest {
    private val lines = mutableListOf<String>()
    private lateinit var log: MockedStatic<Log>

    @Before
    fun setUp() {
        log = Mockito.mockStatic(Log::class.java) { inv ->
            // The message, and the exception's text when one is logged.
            lines.add(inv.arguments.drop(1).joinToString(" "))
            0
        }
    }

    @After
    fun tearDown() {
        log.close()
    }

    @Test
    fun aReleaseBuildLogsOnlyHowManyAddressesCameBack() {
        val ips = HttpUtil.resolveHostToIP("localhost", debugBuild = false)
        assertTrue(!ips.isNullOrEmpty())
        val line = lines.single()
        assertEquals("Resolved a host to ${ips!!.size} IP${if (ips.size == 1) "" else "s"}", line)
        assertFalse(line.contains("localhost"))
        for (ip in ips) assertFalse(line.contains(ip))
    }

    @Test
    fun aDebugBuildLogsTheHostAndItsAddresses() {
        val ips = HttpUtil.resolveHostToIP("localhost", debugBuild = true)
        val line = lines.single()
        assertTrue(line.contains("localhost"))
        for (ip in ips!!) assertTrue(line.contains(ip))
    }

    @Test
    fun aReleaseBuildLogsAFailureWithoutTheHost() {
        // Refused at once, with no lookup: the bracket is never closed.
        // The exception's message names the host.
        assertNull(HttpUtil.resolveHostToIP("[door.example.com", debugBuild = false))
        val line = lines.single()
        assertEquals("Failed to resolve host to IP: UnknownHostException", line)
        assertFalse(line.contains("example"))
    }

    @Test
    fun aDebugBuildLogsTheFailureWithItsException() {
        assertNull(HttpUtil.resolveHostToIP("[door.example.com", debugBuild = true))
        assertTrue(lines.single().contains("door.example.com"))
    }
}
