package com.vpn.fortivavpn.util

import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class OffMainTest {
    /** What a channel call was answered with. */
    private class Answers : MethodChannel.Result {
        val got = mutableListOf<String>()
        override fun success(result: Any?) { got += "success:$result" }
        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            got += "error:$errorCode:$errorMessage"
        }
        override fun notImplemented() { got += "notImplemented" }
    }

    /** The main thread: runs what is posted only when the test says. */
    private val posted = mutableListOf<Runnable>()
    private fun drainMain() { while (posted.isNotEmpty()) posted.removeAt(0).run() }

    @Test
    fun theWorkRunsOnTheWorkerAndTheAnswerComesOnTheMainThread() {
        val worker = mutableListOf<Runnable>()
        val off = OffMain({ worker += it }, { posted += it })
        val answers = Answers()
        var ran = false
        off.answer(answers) { ran = true; 42 }
        // Nothing has run where the call came in.
        assertEquals(false, ran)
        assertEquals(emptyList<String>(), answers.got)
        worker.removeAt(0).run()
        assertTrue(ran)
        // The answer waits for the main thread.
        assertEquals(emptyList<String>(), answers.got)
        drainMain()
        assertEquals(listOf("success:42"), answers.got)
    }

    @Test
    fun workThatThrowsAnswersAnErrorInsteadOfNothing() {
        val off = OffMain({ it.run() }, { posted += it })
        val answers = Answers()
        off.answer(answers) { throw IllegalStateException("no network") }
        // An Error, as an API an old Android lacks throws, is answered too.
        off.answer(answers) { throw NoSuchMethodError("getOwnerUid") }
        drainMain()
        assertEquals(listOf("error:error:no network", "error:error:getOwnerUid"), answers.got)
    }

    @Test
    fun answersArriveInTheOrderTheCallsCame() {
        val single = Executors.newSingleThreadExecutor()
        val order = mutableListOf<Int>()
        val done = CountDownLatch(20)
        val off = OffMain(single) { r -> synchronized(order) { r.run() }; done.countDown() }
        for (i in 0 until 20) {
            // The early ones take longest; they still answer first.
            off.run({ Thread.sleep((20 - i).toLong()); i }) { order += it.getOrThrow() }
        }
        assertTrue(done.await(5, TimeUnit.SECONDS))
        single.shutdown()
        assertEquals((0 until 20).toList(), order)
    }
}
