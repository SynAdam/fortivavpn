package com.vpn.fortivavpn.service

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream

/**
 * When the output monitor of a tun2socks process starts tun2socks again
 * (V2RayVpnService.startTun2socks). Up to 2.5.0 the monitor asked the
 * service's current process, not its own, and Google Play shows the
 * IllegalThreadStateException that ended the tunnel's process for 2.4.2.
 */
class Tun2socksWatchTest {
    /** A process that has [exited], or still runs. */
    private class FakeProcess(private val exited: Boolean) : Process() {
        override fun getOutputStream(): OutputStream = ByteArrayOutputStream()
        override fun getInputStream(): InputStream = ByteArrayInputStream(ByteArray(0))
        override fun getErrorStream(): InputStream = ByteArrayInputStream(ByteArray(0))
        override fun waitFor(): Int = 0
        override fun destroy() = Unit
        override fun exitValue(): Int =
            if (exited) 0 else throw IllegalThreadStateException("process hasn't exited")
    }

    @Test
    fun theCurrentProcessEndingWhileTheTunnelIsUpStartsItAgain() {
        val current = FakeProcess(exited = true)
        assertTrue(Tun2socksWatch.restart(tunnelUp = true, ended = current, current = current))
    }

    @Test
    fun aProcessANewStartReplacedIsNotStartedAgain() {
        val old = FakeProcess(exited = true)
        val new = FakeProcess(exited = false)
        assertFalse(Tun2socksWatch.restart(tunnelUp = true, ended = old, current = new))
    }

    @Test
    fun nothingStartsAgainOnceTheTunnelIsDown() {
        val current = FakeProcess(exited = true)
        assertFalse(Tun2socksWatch.restart(tunnelUp = false, ended = current, current = current))
    }
}
