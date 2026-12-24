package com.vpn.fortivavpn.service

import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A keeper job's ask to the app's engine for a beat, and what its answers
 * do (AppEngineAsk), as KeeperJobService runs it: start and ask in
 * onStartJob, stop in finish, onStopJob and onDestroy.
 */
class AppEngineAskTest {
    /** The asks sent to the app's engine, oldest first. */
    private val sent = mutableListOf<MethodChannel.Result>()

    /** What the job did: "finish:<answer>" or "own:<why>". */
    private val done = mutableListOf<String>()

    private var engine = true

    private val ask = AppEngineAsk(
        askEngine = { result ->
            if (engine) sent += result
            engine
        },
        answered = { done += "finish:$it" },
        startOwnEngine = { done += "own:$it" },
    )

    /** onStartJob on the app's engine. */
    private fun job() {
        ask.start()
        ask.ask()
    }

    @Test
    fun theAnswerEndsTheJob() {
        job()
        sent.single().success("sent")
        assertEquals(listOf("finish:sent"), done)
        assertTrue(ask.appReadsItsOwn(shown = true))
    }

    @Test
    fun anAnswerToAnOlderAskIsIgnored() {
        // The first job's ask is still out when Android stops that job and
        // starts the next.
        job()
        ask.stop()
        job()
        val (first, second) = sent
        first.success("sent")
        first.error("late", null, null)
        first.notImplemented()
        assertEquals(emptyList<String>(), done)
        assertTrue(ask.appReadsItsOwn(shown = true))

        second.success("recent")
        assertEquals(listOf("finish:recent"), done)
    }

    @Test
    fun anErrorRunsTheKeeperInTheJobsOwnEngineAndTheAppDoesNotRun() {
        job()
        sent.single().error("boom", "broken", null)
        assertEquals(listOf("own:error boom"), done)
        assertTrue(ask.appEngineFailed)
        // The keeper's Dart sends the beat: it must not hear that the app
        // reads its own.
        assertFalse(ask.appReadsItsOwn(shown = true))
    }

    @Test
    fun notImplementedOrNoEngineRunsTheKeeperInTheJobsOwnEngine() {
        job()
        sent.single().notImplemented()
        assertEquals(listOf("own:not implemented"), done)
        assertFalse(ask.appReadsItsOwn(shown = true))

        done.clear()
        engine = false
        job()
        assertEquals(listOf("own:no engine"), done)
        assertFalse(ask.appReadsItsOwn(shown = true))
    }

    @Test
    fun aSecondAnswerToOneAskChangesNothing() {
        job()
        val result = sent.single()
        result.error("boom", null, null)
        result.success("sent")
        result.error("again", null, null)
        assertEquals(listOf("own:error boom"), done)
    }

    @Test
    fun anAnswerAfterOnStopJobChangesNothing() {
        job()
        // onStopJob: Android took the job away.
        ask.stop()
        val result = sent.single()
        result.success("sent")
        result.error("boom", null, null)
        result.notImplemented()
        assertEquals(emptyList<String>(), done)
        assertFalse(ask.appEngineFailed)
        assertTrue(ask.appReadsItsOwn(shown = true))
    }

    @Test
    fun aNewJobForgetsThatTheAppsEngineFailed() {
        job()
        sent.single().error("boom", null, null)
        assertFalse(ask.appReadsItsOwn(shown = true))
        job()
        assertFalse(ask.appEngineFailed)
        assertTrue(ask.appReadsItsOwn(shown = true))
    }
}
