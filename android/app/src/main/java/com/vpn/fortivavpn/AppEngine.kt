// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.SystemClock
import android.util.Log
import com.vpn.fortivavpn.handler.NetworkWatch
import com.vpn.fortivavpn.handler.TunnelProbe
import com.vpn.fortivavpn.service.NoticeAnswers
import com.vpn.fortivavpn.service.NoticeJobService
import com.vpn.fortivavpn.service.NoticeJobs
import com.vpn.fortivavpn.service.NoticeNotifier
import com.vpn.fortivavpn.service.TrafficQuestions
import com.vpn.fortivavpn.service.VpnSlot
import com.vpn.fortivavpn.util.OffMain
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * The app's Flutter engine, kept for as long as the main process lives, and
 * the part of the tunnel channel that has to last as long as the engine.
 *
 * Up to 2.2.0 every MainActivity started an engine and ended it in
 * onDestroy. The tunnel's process holds a foreground notification, so when
 * the user swipes the app out of recents Android keeps the main process and
 * only the activity goes. Opening the app again was then a warm start that
 * built a new engine and ran main() before anything was drawn, because
 * FlutterActivity holds the first draw for Flutter's first frame. In the 18
 * days to 2026-10-19 Google Play counted 12.6% of warm starts as slow (2 s
 * or more) against 2.9% of cold starts (5 s or more), and 27.7% of warm
 * starts on phones with 4 GB of memory. Now each activity takes this engine
 * and the Dart app carries on where the last activity left it, as it does
 * after Back (MainActivity.popSystemNavigator).
 *
 * The status stream is here, not in the activity, because Dart listens to
 * the stream once per engine. A receiver that an activity registered
 * stopped with that activity and was never registered again. The traffic
 * answers have a receiver of their own (TrafficQuestions).
 *
 * Without an activity the engine leaves the tunnel to the keeper, as when
 * it ended with the activity: see [shown].
 *
 * Main thread only.
 */
object AppEngine {
    private const val TAG = "FortivaVPN"
    private const val EVENT_CHANNEL = "fortiva/tunnel/status"

    /**
     * The check for messages in this engine ([runCheck]). Shared with
     * lib/services/app_notice_check.dart.
     */
    private const val CHECK_CHANNEL = "fortiva/notices/check"

    /**
     * The keeper's ask for one heartbeat in this engine ([beatNow]).
     * Shared with lib/services/app_keeper_beat.dart.
     */
    private const val KEEPER_CHANNEL = "fortiva/keeper/app"

    private var engine: FlutterEngine? = null
    private var app: Context? = null

    private var checks: MethodChannel? = null
    private var keeper: MethodChannel? = null

    // What runs when the Dart app takes up the check asked last (runCheck).
    private var checkTaken: (() -> Unit)? = null

    /**
     * The app's own questions on the notices channel (opened, askPermission
     * and the rest, lib/services/notice_channel.dart), answered by the
     * activity that shows the engine. MainActivity sets it in
     * configureFlutterEngine and clears it in cleanUpFlutterEngine. A
     * channel keeps only the last handler set on it, and the check for
     * messages asks on the same channel, also with no activity, so the
     * channel's handler is the engine's (get) and hands these on.
     */
    var noticeScreen: MethodChannel.MethodCallHandler? = null

    /**
     * Whether an activity shows the engine. MainActivity sets it in
     * configureFlutterEngine and clears it in cleanUpFlutterEngine.
     *
     * Without an activity, [tunnelStats] answers null without asking the
     * tunnel, and the Dart side's heartbeat and dead tunnel check skip a
     * null reading. The tunnel's process then hears nothing from the app
     * and starts the keeper (KeeperJobService), which does both, as it did
     * when the engine ended with the activity. The engine cannot do them
     * itself: Android freezes a process that has no activity and no
     * foreground service of its own. On an Android 14 emulator on
     * 2026-10-26 the engine sent no heartbeat in 13 minutes after the app
     * was swiped out of recents, and the keeper never ran, because the
     * engine's reads in the short thaws for the notice checks kept the
     * tunnel's process from seeing the app as gone.
     */
    @Volatile
    var shown = false

    /**
     * Whether the Dart app's pages can go back, as Flutter last told an
     * activity (FlutterActivity.setFrameworkHandlesBack). Flutter says it
     * only when it changes, so MainActivity gives the last answer to the
     * next activity that takes the engine. Without it, Back on Android 16
     * left the app from a page an activity reopened over.
     */
    var frameworkHandlesBack = false

    private var eventSink: EventChannel.EventSink? = null
    private var receiverRegistered = false

    // Goes up with every state sent on the status stream and every tunnel
    // command from Dart (tunnelCommand). The first state, read off the main
    // thread when Dart starts listening, is sent only if it has not changed
    // while the state was read (see statusStream).
    private var statusTurn = 0

    // The number of the traffic question in flight (TrafficQuestions), 0
    // when none. The counters live in the daemon process, so the answer
    // arrives as a broadcast rather than as a return value, and the Flutter
    // result waits for it until it comes or the wait ends.
    private var pendingStats = 0L

    // Broadcast receiver for service status updates
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val code = intent?.getIntExtra("key", 0)
            when (code) {
                AppConfig.MSG_STATE_RUNNING -> send("connected")
                AppConfig.MSG_STATE_NOT_RUNNING -> send("disconnected")
                AppConfig.MSG_STATE_START -> send("connecting")
                AppConfig.MSG_STATE_STOP -> send("disconnected")
                AppConfig.MSG_STATE_START_SUCCESS -> send("connected")
                // "failed:slot_taken" when another VPN app holds the slot
                // (VpnSlot.SLOT_TAKEN); any other failure says where and why
                // ("failed:core:port_in_use", see StartFailure).
                AppConfig.MSG_STATE_START_FAILURE -> send(withReason("failed", intent))
                AppConfig.MSG_STATE_STOP_SUCCESS -> send(withReason("disconnected", intent))
            }
        }
    }

    private fun send(state: String) {
        statusTurn++
        eventSink?.success(state)
    }

    /**
     * Dart asked to connect, to disconnect or to end the backup network.
     * Call on the main thread before acting on it. A first state still being
     * read (statusStream) is then dropped, so a "connected" read before the
     * command cannot pass for the result of a connect the command starts.
     */
    fun tunnelCommand() {
        statusTurn++
    }

    private val statusStream = object : EventChannel.StreamHandler {
        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            val context = app ?: return
            eventSink = events
            register(context)
            // The first state comes from ConnectivityManager, which knows the
            // tunnel even after this process died and came back. That read is
            // a binder call. Dart listens while the app starts, and on slow TVs
            // the read held the main thread past Android's 5 s limit, so it is
            // made off it (OffMain). A state the service sent in the meantime
            // is newer, and a tunnel command Dart sent in the meantime makes
            // it stale (tunnelCommand), so the read is then dropped.
            val turn = statusTurn
            OffMain.reads.run({ vpnActive(context) }) { up ->
                if (eventSink === events && statusTurn == turn) {
                    send(if (up.getOrDefault(false)) "connected" else "disconnected")
                }
            }
        }

        override fun onCancel(arguments: Any?) {
            eventSink = null
            unregister()
        }
    }

    /**
     * The engine, made the first time an activity asks for it. Plugins
     * register in the engine's constructor, and FlutterActivity runs main()
     * on it the first time it is shown.
     */
    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        val appContext = context.applicationContext
        app = appContext
        val started = FlutterEngine(appContext)
        started.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() = Unit

            override fun onEngineWillDestroy() = ended()
        })
        EventChannel(started.dartExecutor.binaryMessenger, EVENT_CHANNEL).setStreamHandler(statusStream)
        // In place of connectivity_plus's onConnectivityChanged, which reads
        // on the main thread (NetworkWatch).
        EventChannel(started.dartExecutor.binaryMessenger, NetworkWatch.CHANNEL)
            .setStreamHandler(NetworkWatch(appContext))
        // The check's questions get the same answers as in the check's own
        // engine, with or without an activity (NoticeAnswers).
        MethodChannel(started.dartExecutor.binaryMessenger, NoticeJobService.CHANNEL).setMethodCallHandler(
            NoticeAnswers.of(appContext).appEngine(
                screen = { noticeScreen },
                noScreen = NoticeAnswers.noScreen(
                    permission = { NoticeNotifier.permission(appContext) },
                    facts = { NoticeJobs.backgroundFacts(appContext) },
                    offMain = OffMain.reads,
                ),
            ),
        )
        checks = MethodChannel(started.dartExecutor.binaryMessenger, CHECK_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "checking") {
                    checkTaken?.invoke()
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        }
        // Asked on (beatNow), and Dart asks on it only for the keeper's dead
        // tunnel notification: to post it when a look during a keeper job
        // found the tunnel dead, and to take it away when that tunnel
        // carries again while the app is away (VpnService,
        // lib/services/app_keeper_beat.dart).
        keeper = MethodChannel(started.dartExecutor.binaryMessenger, KEEPER_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "showStalled" -> result.success(
                        NoticeNotifier.showStalled(
                            appContext,
                            call.argument<String>("title").orEmpty(),
                            call.argument<String>("body").orEmpty(),
                            call.argument<String>("channelName").orEmpty(),
                            call.argument<String>("channelDescription").orEmpty(),
                        ),
                    )
                    "clearStalled" -> {
                        NoticeNotifier.clearStalled(appContext)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        engine = started
        return started
    }

    /**
     * The engine if there is one, else null. Never makes one: the check for
     * messages (NoticeJobService) runs in it while it lives, and the keeper
     * (KeeperJobService) asks it for a heartbeat while an activity shows
     * it, rather than building a second engine beside it.
     */
    fun existing(): FlutterEngine? = engine

    /**
     * Ask the Dart app to run one check for messages (NoticeJobService), on
     * [CHECK_CHANNEL]. Dart says "checking" when it takes the check up, which
     * runs [taken], and answers [answer] once the check is over. It answers
     * NoticeJobService.LATE, and runs nothing, when it got the ask after
     * [startBy] (milliseconds since the epoch). False when there is no
     * engine to ask.
     *
     * Asks nothing of the tunnel: its process must keep hearing nothing from
     * the app while no activity shows the engine (see [shown]).
     */
    fun runCheck(startBy: Long, taken: () -> Unit, answer: MethodChannel.Result): Boolean {
        val channel = checks ?: return false
        checkTaken = taken
        channel.invokeMethod("runCheck", mapOf("startBy" to startBy), answer)
        return true
    }

    /**
     * Ask the Dart app for one heartbeat and one look of its dead tunnel
     * check now (KeeperJobService), on [KEEPER_CHANNEL]. Dart answers
     * [answer] once, when both are done and the beat has gone out or
     * failed to: "sent", "recent" when the app's own beat went out less
     * than 4 minutes ago, "stalled" when this look or an earlier one found
     * the tunnel dead (Dart tells the user in the keeper's notification as
     * part of that finding, whatever the job hears, and once the app is in
     * front moves to another door unless the tunnel carries again), or a
     * word for why there was nothing to send. False when there is no
     * engine to ask.
     *
     * The beat reads the tunnel's counters as the app's heartbeat does,
     * through [tunnelStats], so it needs an activity that shows the engine
     * ([shown]), and the tunnel's process counts it as the app being there.
     */
    fun beatNow(answer: MethodChannel.Result): Boolean {
        val channel = keeper ?: return false
        channel.invokeMethod("beatNow", null, answer)
        return true
    }

    /** A status only the activity knows, such as "awaiting_permission". */
    fun status(status: String) = send(status)

    /**
     * Whether this app's tunnel is up: whether this app's own VPN network
     * exists. Up to 2.2.0 any VPN counted, so the app opened while Psiphon
     * was up showed Connected, and its check of that "tunnel" then searched
     * for a door without a tap.
     *
     * A binder call (VpnSlot): call it off the main thread.
     *
     * Up to 2.4.2 this asked V2RayServiceManager.isRunning first. The core
     * runs only in the tunnel's process (:RunSoLibV2RayDaemon), so in this
     * process the answer was always false, and the first ask loaded the 47 MB
     * Go library and started the Go runtime on the main thread while the app
     * started. Google Play's ANR reports for 2.4.2 show it on TVs.
     */
    fun vpnActive(context: Context): Boolean = VpnSlot.ownUp(context)

    /**
     * Bytes the tunnel has carried since this was last asked.
     *
     * The core's counters are in the daemon process, so this broadcasts the
     * question and parks the Flutter result until MSG_STATS_UPDATE comes back
     * (TrafficQuestions). The counters reset on every read, which is exactly
     * what a heartbeat wants and why nothing else may ask. [beat] says the
     * heartbeat asks: while the session readings run, only its answer
     * carries the session block. [verify] says a verify that gave up asks,
     * which is told 0 bytes when nothing came back (CounterReads). The
     * answer gets the network facts read with the question.
     *
     * Each question has a number, and only its own answer is handed to it.
     * One that comes late is kept, and its bytes and its session block go
     * with a later answer (TrafficPairing).
     *
     * Answers null when there is no tunnel, when the service does not reply
     * and nothing is kept, when the core is not counting, or when no
     * activity shows the engine ([shown]). Null means "no reading", never
     * "no bytes": the difference is the whole point of the call. A malformed
     * answer never becomes zero bytes either: a beat that reports zero says
     * the tunnel carried nothing, which is a finding, and it must never be
     * manufactured out of a lost message.
     */
    fun tunnelStats(context: Context, result: MethodChannel.Result, beat: Boolean, verify: Boolean) {
        if (!shown) {
            result.success(null)
            return
        }
        // Dart stops waiting 5 s after about now, so the wait for the answer
        // ends before that, however long the reads below take.
        val askedAt = SystemClock.elapsedRealtime()
        // Whether the tunnel is up, and the network facts the answer carries,
        // are binder calls (VpnSlot.ownUp, TunnelProbe.networkFacts), which
        // have taken longer than Android's 5 s limit on the main thread. So
        // they are read off it, before the counters are read and reset, and
        // the rest runs back on it (OffMain). Nothing then waits between the
        // reset and the answer. The reads thread keeps the questions in order.
        // The tunnel is named as the keeper's own reads name it
        // (KeeperJobService.askStats), so a mark the app writes for the
        // keeper names it too (VpnService._markForKeeper, Keeper.stalledTunnelKey).
        OffMain.reads.run({
            if (vpnActive(context)) {
                TunnelProbe.networkFacts(context) + ("tunnel" to TunnelProbe.vpnId(context))
            } else {
                null
            }
        }) { read ->
            val facts = read.getOrNull()
            if (!shown || facts == null) {
                result.success(null)
            } else {
                // An earlier question still waiting. Dart asks one at a time,
                // so it already gave up on that one. Its Dart future resolves
                // with null. Its answer, when it comes, is kept: the tunnel
                // may have read and reset the counters for it already.
                TrafficQuestions.drop(pendingStats)
                val kind = when {
                    beat -> AppConfig.TRAFFIC_BEAT
                    verify -> AppConfig.TRAFFIC_VERIFY
                    else -> ""
                }
                pendingStats = TrafficQuestions.ask(context, kind, askedAt) { stats ->
                    // The facts were read with the question, off the main
                    // thread, because they are binder calls.
                    result.success(stats?.plus(facts))
                }
            }
        }
    }

    /**
     * "disconnected", or "disconnected:killed" when the service said why,
     * "failed:slot_taken" for a start another VPN app's slot stopped, and
     * "failed:<step>:<reason>" for any other failed start.
     *
     * The status stream has always been a bare word, and the app on the other
     * end still reads one when there is no reason to add. See the REASON_
     * constants on V2RayVpnService, VpnSlot.SLOT_TAKEN and StartFailure for
     * what the second half can be.
     */
    private fun withReason(status: String, intent: Intent?): String {
        val reason = intent?.getStringExtra("content")?.takeIf { it.isNotBlank() }
        return if (reason == null) status else "$status:$reason"
    }

    private fun register(context: Context) {
        if (receiverRegistered) return
        val filter = IntentFilter(AppConfig.BROADCAST_ACTION_ACTIVITY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        receiverRegistered = true
    }

    private fun unregister() {
        if (!receiverRegistered) return
        try {
            app?.unregisterReceiver(receiver)
        } catch (e: Exception) {
            Log.e(TAG, "❌ Error unregistering receiver: ${e.message}")
        }
        receiverRegistered = false
    }

    private fun ended() {
        TrafficQuestions.drop(pendingStats)
        pendingStats = 0L
        eventSink = null
        unregister()
        engine = null
        checks = null
        keeper = null
        checkTaken = null
        noticeScreen = null
        shown = false
        frameworkHandlesBack = false
    }
}
