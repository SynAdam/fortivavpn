// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn.service

import io.flutter.plugin.common.MethodChannel

/**
 * A keeper job's ask to the app's engine for one beat (AppEngine.beatNow),
 * and what its answer does. KeeperJobService keeps one. Plain Kotlin, so
 * the unit tests run it without Android (AppEngineAskTest).
 *
 * Every answer to the ask it waits for ends the job ([answered]). An error,
 * a method the app's Dart does not take, or no engine to ask runs the
 * keeper in an engine of the job's own ([startOwnEngine]), and the
 * keeper's Dart then hears that the app does not read its own
 * ([appReadsItsOwn]), because it just failed to. An answer to an older ask,
 * or one that comes after [stop], changes nothing: the job it was for has
 * moved on.
 */
class AppEngineAsk(
    /** Ask the app's engine. False when there is no engine to ask. */
    private val askEngine: (MethodChannel.Result) -> Boolean,
    /** The app's engine answered: the job ends. */
    private val answered: (Any?) -> Unit,
    /** The app's engine did not take the ask, for the reason given. */
    private val startOwnEngine: (String) -> Unit,
) {
    // The number of the ask that waits for its answer, 0 when none.
    private var asks = 0
    private var asking = 0

    /** This job asked the app's engine for a beat, and it did not take the ask. */
    var appEngineFailed = false
        private set

    /** A new job: nothing asked yet, and nothing failed. */
    fun start() {
        asking = 0
        appEngineFailed = false
    }

    /** Ask the app's engine for one beat. */
    fun ask() {
        val ask = ++asks
        asking = ask
        val asked = askEngine(
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (asking != ask) return
                    asking = 0
                    answered(result)
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    if (asking == ask) fallBack("error $errorCode")
                }

                override fun notImplemented() {
                    if (asking == ask) fallBack("not implemented")
                }
            },
        )
        if (!asked && asking == ask) fallBack("no engine")
    }

    /** The job ended or was stopped: an answer that comes later changes nothing. */
    fun stop() {
        asking = 0
    }

    /**
     * What the keeper's Dart hears when it asks whether the app runs
     * (KeeperJobService.appReadsItsOwn), while an activity shows the app's
     * engine ([shown]) or not.
     */
    fun appReadsItsOwn(shown: Boolean): Boolean = KeeperJobService.appReadsItsOwn(shown, appEngineFailed)

    private fun fallBack(why: String) {
        asking = 0
        appEngineFailed = true
        startOwnEngine(why)
    }
}
