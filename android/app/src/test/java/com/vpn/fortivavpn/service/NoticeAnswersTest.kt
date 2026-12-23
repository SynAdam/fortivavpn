package com.vpn.fortivavpn.service

import com.vpn.fortivavpn.util.OffMain
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The notices channel of both engines that run the check for messages: the
 * app's (AppEngine) and the check's own (NoticeJobService).
 */
class NoticeAnswersTest {
    /** What a channel call was answered with. */
    private class Answers : MethodChannel.Result {
        val got = mutableListOf<String>()
        override fun success(result: Any?) { got += "success:$result" }
        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            got += "error:$errorCode"
        }
        override fun notImplemented() { got += "notImplemented" }
    }

    /** Runs the work and its answer where it is called. */
    private val here = OffMain({ it.run() }, { it.run() })

    private val posted = mutableListOf<List<Any>>()

    private fun shared() = NoticeAnswers(
        socks = { mapOf("port" to 10808, "user" to "u1", "pass" to "p1") },
        country = { "DE" },
        show = { id, title, body, channelName, channelDescription ->
            posted += listOf(id, title, body, channelName, channelDescription)
            true
        },
        offMain = here,
    )

    private fun ask(handler: MethodChannel.MethodCallHandler, call: MethodCall): List<String> {
        val answers = Answers()
        handler.onMethodCall(call, answers)
        return answers.got
    }

    /** Any call it gets is a mistake: the check's questions never reach it. */
    private val heardByScreen = mutableListOf<String>()
    private val screen = MethodChannel.MethodCallHandler { call, result ->
        heardByScreen += call.method
        result.success("screen")
    }

    private val noScreen = NoticeAnswers.noScreen(
        permission = { "ask" },
        facts = { mapOf("brand" to "maker") },
        offMain = here,
    )

    private val checksQuestions = listOf(
        MethodCall("localSocks", null),
        MethodCall("country", null),
        MethodCall(
            "show",
            mapOf("id" to 7, "title" to "T", "body" to "B", "channelName" to "N", "channelDescription" to "D"),
        ),
        // Nothing to post.
        MethodCall("show", mapOf("id" to 7, "body" to " ")),
        MethodCall("show", mapOf("body" to "B")),
    )

    @Test
    fun theChecksQuestionsGetTheSameAnswersInBothEngines() {
        val answers = shared()
        var done = 0
        val own = answers.ownEngine { done++ }
        val appWithActivity = answers.appEngine(screen = { screen }, noScreen = noScreen)
        val appAlone = answers.appEngine(screen = { null }, noScreen = noScreen)

        val inOwn = checksQuestions.map { ask(own, it) }
        assertEquals(
            listOf(
                listOf("success:{port=10808, user=u1, pass=p1}"),
                listOf("success:DE"),
                listOf("success:true"),
                listOf("success:false"),
                listOf("success:false"),
            ),
            inOwn,
        )
        assertEquals(inOwn, checksQuestions.map { ask(appWithActivity, it) })
        assertEquals(inOwn, checksQuestions.map { ask(appAlone, it) })
        // One post in each engine, with the same words.
        assertEquals(List(3) { listOf(7, "T", "B", "N", "D") }, posted)
        // The activity never answers them, so its going changes nothing.
        assertEquals(emptyList<String>(), heardByScreen)
        assertEquals(0, done)
    }

    @Test
    fun onlyTheChecksOwnEngineHearsDone() {
        val answers = shared()
        var done = 0
        assertEquals(listOf("success:null"), ask(answers.ownEngine { done++ }, MethodCall("done", null)))
        assertEquals(1, done)
        assertEquals(
            listOf("notImplemented"),
            ask(answers.appEngine(screen = { null }, noScreen = noScreen), MethodCall("done", null)),
        )
    }

    private val appsQuestions = listOf(
        "opened",
        "permission",
        "askPermission",
        "rationale",
        "openSettings",
        "background",
        "openBackground",
    )

    @Test
    fun theAppsQuestionsGoToTheActivityThatShowsTheEngine() {
        val app = shared().appEngine(screen = { screen }, noScreen = noScreen)
        for (method in appsQuestions) {
            assertEquals(listOf("success:screen"), ask(app, MethodCall(method, null)))
        }
        assertEquals(appsQuestions, heardByScreen)
    }

    @Test
    fun theAppsQuestionsAreAnsweredOnceWithNoActivity() {
        var activity: MethodChannel.MethodCallHandler? = screen
        val app = shared().appEngine(screen = { activity }, noScreen = noScreen)
        // The activity went (MainActivity.cleanUpFlutterEngine).
        activity = null
        assertEquals(
            listOf(
                listOf("success:null"),
                listOf("success:ask"),
                // No dialog can show, so what holds now.
                listOf("success:ask"),
                listOf("success:false"),
                listOf("success:false"),
                listOf("success:{brand=maker}"),
                listOf("success:null"),
            ),
            appsQuestions.map { ask(app, MethodCall(it, null)) },
        )
        assertEquals(emptyList<String>(), heardByScreen)
        // And the check's own engine never had them.
        val own = shared().ownEngine {}
        for (method in appsQuestions) {
            assertEquals(listOf("notImplemented"), ask(own, MethodCall(method, null)))
        }
    }
}
