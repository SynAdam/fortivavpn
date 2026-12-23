// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn.service

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.vpn.fortivavpn.handler.LocalSocks
import com.vpn.fortivavpn.handler.SettingsManager
import com.vpn.fortivavpn.util.OffMain
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executor

/**
 * What the check for messages (NoticePull) asks Android on the notices
 * channel: the tunnel's SOCKS port, the phone's country, and the
 * notification. The check runs in the app's engine when one is alive
 * (AppEngine) and in an engine of its own when not (NoticeJobService), and
 * both answer through this, so the check gets the same answers in either.
 *
 * Uses only the application context. The app's engine can be without an
 * activity while the check runs, and its notices channel then still holds
 * the handler of the last activity that showed it.
 */
class NoticeAnswers(
    private val socks: () -> Any?,
    private val country: () -> String?,
    private val show: (id: Int, title: String, body: String, channelName: String, channelDescription: String) -> Boolean,
    private val offMain: OffMain,
) {
    /**
     * Answers [call] when it is one of the check's questions, and says
     * whether it was. Leaves [result] alone for any other call.
     */
    fun answer(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            // The tunnel runs in another process, so whether it is up is
            // read by knocking on its SOCKS port. Off the main thread. With
            // it come the credentials of this start (LocalSocks).
            "localSocks" -> offMain.run({ socks() }) { result.success(it.getOrNull()) }
            "country" -> result.success(country())
            "show" -> {
                val id = call.argument<Int>("id")
                val body = call.argument<String>("body")
                if (id == null || body.isNullOrBlank()) {
                    result.success(false)
                } else {
                    result.success(
                        show(
                            id,
                            call.argument<String>("title").orEmpty(),
                            body,
                            call.argument<String>("channelName").orEmpty(),
                            call.argument<String>("channelDescription").orEmpty(),
                        ),
                    )
                }
            }
            else -> return false
        }
        return true
    }

    /**
     * The notices channel of the check's own engine (NoticeJobService):
     * these answers, and [done] once Dart says the check is over.
     */
    fun ownEngine(done: () -> Unit) = MethodChannel.MethodCallHandler { call, result ->
        if (answer(call, result)) return@MethodCallHandler
        when (call.method) {
            "done" -> {
                result.success(null)
                done()
            }
            else -> result.notImplemented()
        }
    }

    /**
     * The notices channel of the app's engine (AppEngine): these answers,
     * and the app's own questions to [screen], the activity that shows the
     * engine, or to [noScreen] while none does.
     */
    fun appEngine(
        screen: () -> MethodChannel.MethodCallHandler?,
        noScreen: MethodChannel.MethodCallHandler,
    ) = MethodChannel.MethodCallHandler { call, result ->
        if (answer(call, result)) return@MethodCallHandler
        (screen() ?: noScreen).onMethodCall(call, result)
    }

    companion object {
        private const val KNOCK_MS = 300

        private val main by lazy { Handler(Looper.getMainLooper()) }

        /**
         * The app's own questions (MainActivity) while no activity shows its
         * engine: what holds with no screen. Nothing can be asked of the
         * user or opened for them then, because Android shows nothing for
         * an app without one, and an answer that waited for it would never
         * come. [permission] and [facts] need only the application context.
         */
        fun noScreen(
            permission: () -> String,
            facts: () -> Map<String, Any?>,
            offMain: OffMain,
        ) = MethodChannel.MethodCallHandler { call, result ->
            when (call.method) {
                // A tapped notification starts an activity, which keeps the
                // message it opens for itself.
                "opened" -> result.success(null)
                "permission", "askPermission" -> result.success(permission())
                "rationale" -> result.success(false)
                "openSettings" -> result.success(false)
                // Binder calls, so off the main thread.
                "background" -> offMain.answer(result) { facts() }
                "openBackground" -> result.success(null)
                else -> result.notImplemented()
            }
        }

        /** The answers of this phone, read with [context]'s application context. */
        fun of(context: Context): NoticeAnswers {
            val app = context.applicationContext ?: context
            return NoticeAnswers(
                socks = { listeningSocksPort()?.let { LocalSocks.answer(it) } },
                country = { NoticeNotifier.country(app) },
                show = { id, title, body, channelName, channelDescription ->
                    NoticeNotifier.show(app, id, title, body, channelName, channelDescription)
                },
                // A thread for each knock, as the check's own engine always had.
                offMain = OffMain(Executor { Thread(it).start() }, { main.post(it) }),
            )
        }

        /** The core's SOCKS port when something listens on it, else null. */
        private fun listeningSocksPort(): Int? {
            val port = try {
                SettingsManager.getSocksPort()
            } catch (_: Exception) {
                return null
            }
            return try {
                Socket().use { it.connect(InetSocketAddress("127.0.0.1", port), KNOCK_MS) }
                port
            } catch (_: Exception) {
                null
            }
        }
    }
}
