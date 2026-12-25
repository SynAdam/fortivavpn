package com.vpn.fortivavpn.service

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.AppEngine
import com.vpn.fortivavpn.MainActivity
import com.vpn.fortivavpn.handler.LocalSocks
import com.vpn.fortivavpn.handler.NetworkTypes
import com.vpn.fortivavpn.handler.SettingsManager
import com.vpn.fortivavpn.handler.TunnelProbe
import com.vpn.fortivavpn.util.FlutterFonts
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.TimeUnit

/**
 * One heartbeat and one dead tunnel check while the app is silent and the
 * tunnel runs on (see Keeper, which starts this from the tunnel's process
 * when the app has not read the tunnel's counters for
 * Keeper.APP_SILENT_MS).
 *
 * The work itself is Dart, so the heartbeat goes out the way the app's do:
 * the same queue, routes, relays and device id. Where it runs is [way]:
 *
 * - While an activity shows the app's engine (AppEngine.shown), the app's
 *   own 5 minute heartbeat should have read the counters. It did not, so
 *   Android has held the app's timers, most likely by freezing its
 *   process. The job thaws the process, and asks the app's Dart for one
 *   beat and one look of its dead tunnel check now (AppEngine.beatNow,
 *   lib/services/app_keeper_beat.dart). The job ends when Dart answers,
 *   or after [BUDGET_MS]. Until 2026-12-23 the job did nothing in this
 *   case, and the app sent no beat until the user came back to it
 *   (issue #582).
 * - With no engine of the app's, or when the app's engine does not take
 *   the ask (an error, or not implemented), this starts a Flutter engine
 *   with no screen, runs keeperMain (lib/services/keeper.dart) in it,
 *   answers its few questions about the tunnel, and stops it when it says
 *   it is done or after [BUDGET_MS].
 *
 * Runs in the app's main process, never in the tunnel's, so the engine
 * never takes memory from the tunnel.
 */
class KeeperJobService : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var params: JobParameters? = null

    /** The number of the traffic question in flight (TrafficQuestions), 0 when none. */
    private var pendingStats = 0L

    /**
     * The ask to the app's engine for a beat, and its answer. The app's
     * engine failing it runs the keeper in an engine of this job's own,
     * in the same job ([startOwnEngine]).
     */
    private val appEngine = AppEngineAsk(
        askEngine = AppEngine::beatNow,
        answered = { result ->
            Log.i(TAG, "the app's engine answered ($result)")
            finish()
        },
        startOwnEngine = { why ->
            Log.w(TAG, "the app's engine sent no beat ($why)")
            startOwnEngine()
        },
    )

    private val overBudget = Runnable {
        Log.w(TAG, "the keeper ran out of time")
        finish()
    }

    override fun onStartJob(params: JobParameters): Boolean {
        val way = way(
            running = engine != null || this.params != null,
            shown = MainActivity.engineAlive,
            appEngine = appEngineRunning(),
            appEngineFailed = false,
        )
        if (way == Way.SKIP) return false
        this.params = params
        appEngine.start()
        main.postDelayed(overBudget, BUDGET_MS)
        if (way == Way.APP_ENGINE) appEngine.ask() else startOwnEngine()
        return true
    }

    /** Whether the app's engine is there and runs the Dart app. Never makes one. */
    private fun appEngineRunning(): Boolean =
        AppEngine.existing()?.dartExecutor?.isExecutingDart == true

    /**
     * Run the keeper in an engine of this job's own. After the app's
     * engine failed the ask, its Dart hears that the app does not read its
     * own ([appReadsItsOwn]), because the app just failed to.
     */
    private fun startOwnEngine() {
        if (params == null) return
        Log.i(TAG, "the keeper runs in an engine of its own")
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationCompleteAsync(applicationContext, null, main) {
                // Off the main thread until Dart can run without waiting
                // there for the fonts (FlutterFonts).
                FlutterFonts.ready { start(loader.findAppBundlePath()) }
            }
        } catch (e: Exception) {
            Log.e(TAG, "could not load Flutter", e)
            finish()
        }
    }

    /** Whether the app reads the tunnel's counters itself ([appReadsItsOwn]). */
    private fun appReadsItsOwn(): Boolean = appEngine.appReadsItsOwn(MainActivity.engineAlive)

    private fun start(bundlePath: String) {
        if (params == null || engine != null) return
        // The app came back while Flutter was loading: it does the work.
        if (appReadsItsOwn()) {
            finish()
            return
        }
        try {
            val started = FlutterEngine(applicationContext)
            engine = started
            MethodChannel(started.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler(::handle)
            // The network type its events are reported with, read off the
            // main thread (NetworkTypes.onlyNetworkTypes).
            MethodChannel(started.dartExecutor.binaryMessenger, NetworkTypes.TUNNEL_CHANNEL)
                .setMethodCallHandler(NetworkTypes.onlyNetworkTypes(applicationContext))
            started.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(bundlePath, ENTRY_LIBRARY, ENTRY_FUNCTION),
            )
        } catch (e: Exception) {
            Log.e(TAG, "could not start the keeper", e)
            finish()
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "appRunning" -> result.success(appReadsItsOwn())
            "tunnelStats" -> askStats(result)
            "testConnection" -> Thread {
                val works = TunnelProbe.tunnelCarries()
                main.post { result.success(works) }
            }.start()
            "localSocks" -> Thread {
                // The port and the credentials of this start of the core
                // (LocalSocks), when something listens on the port.
                val answer = listeningSocksPort()?.let { LocalSocks.answer(it) }
                main.post { result.success(answer) }
            }.start()
            "showStalled" -> result.success(
                NoticeNotifier.showStalled(
                    applicationContext,
                    call.argument<String>("title").orEmpty(),
                    call.argument<String>("body").orEmpty(),
                    call.argument<String>("channelName").orEmpty(),
                    call.argument<String>("channelDescription").orEmpty(),
                ),
            )
            "clearStalled" -> {
                NoticeNotifier.clearStalled(applicationContext)
                result.success(null)
            }
            "done" -> {
                result.success(null)
                main.post { finish() }
            }
            else -> result.notImplemented()
        }
    }

    /**
     * The tunnel's counters since they were last read, as MainActivity's
     * tunnelStats gives them, or null. Asked as the keeper, which reads them
     * as a heartbeat does and does not count as the app being there. The
     * question is numbered and paired with its own answer, as the app's
     * are, and it gets what the app's questions left kept (TrafficPairing).
     *
     * The answer names the tunnel twice: `tunnel`, the VPN network, which
     * marks a dead tunnel, and `tunnel_run`, its start (TunnelEnds.runId).
     * The keeper uses the session the app saved only for that run. It reads
     * the run without the process test of TunnelEnds.liveRunId, which is a
     * binder call and this answer comes on the main thread. The keeper
     * takes a run it cannot name as the saved one, so a dead run and none
     * give the same beat.
     */
    private fun askStats(result: MethodChannel.Result) {
        // Dart stops waiting 5 s after about now (TrafficQuestions).
        val askedAt = SystemClock.elapsedRealtime()
        if (!TunnelProbe.vpnUp(applicationContext)) {
            result.success(null)
            return
        }
        // Dart asks one at a time, so it gave up on an earlier question
        // still waiting. Its answer, when it comes, is kept.
        TrafficQuestions.drop(pendingStats)
        pendingStats = TrafficQuestions.ask(applicationContext, AppConfig.TRAFFIC_KEEPER, askedAt) { stats ->
            result.success(
                stats?.plus(TunnelProbe.networkFacts(applicationContext))
                    ?.plus("tunnel" to TunnelProbe.vpnId(applicationContext))
                    ?.plus("tunnel_run" to TunnelEnds.runId()),
            )
        }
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

    private fun stopEngine() {
        main.removeCallbacks(overBudget)
        TrafficQuestions.drop(pendingStats)
        pendingStats = 0L
        try {
            engine?.destroy()
        } catch (e: Exception) {
            Log.e(TAG, "could not stop the engine", e)
        }
        engine = null
    }

    private fun finish() {
        appEngine.stop()
        stopEngine()
        val done = params ?: return
        params = null
        // Never rescheduled from here: the tunnel's process asks again on its
        // next look while the app stays away.
        jobFinished(done, false)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        // A beat the app's engine took up runs on there to its end.
        appEngine.stop()
        stopEngine()
        this.params = null
        return false
    }

    override fun onDestroy() {
        appEngine.stop()
        stopEngine()
        params = null
        super.onDestroy()
    }

    /** Where a job sends its heartbeat. */
    enum class Way {
        /** Nowhere: a job runs already, or the app is starting and reads its own. */
        SKIP,

        /** In the app's engine, which an activity shows (AppEngine.beatNow). */
        APP_ENGINE,

        /** In an engine of the job's own (keeperMain). */
        OWN_ENGINE,
    }

    companion object {
        private const val TAG = "FortivaKeeper"

        /** Shared with lib/services/keeper.dart. */
        const val CHANNEL = "fortiva/keeper"

        const val ENTRY_LIBRARY = "package:fortiva_vpn/services/keeper.dart"
        const val ENTRY_FUNCTION = "keeperMain"

        /**
         * The longest one run may take. The Dart side gives up on its own
         * after 75 s (three checks through the tunnel ten seconds apart fit
         * in that); this is the backstop for an engine that hangs.
         */
        private val BUDGET_MS = TimeUnit.SECONDS.toMillis(100)

        private const val KNOCK_MS = 300

        /**
         * Where a job sends its heartbeat. Nowhere while another job
         * [running]. In the app's engine while an activity shows it
         * ([shown]) and it runs the Dart app ([appEngine]), unless it
         * failed to take this job's ask ([appEngineFailed]). Nowhere while
         * an activity shows an engine that does not run the Dart app yet:
         * the app is starting, and reads its own. Otherwise in an engine of
         * the job's own: when the app has no engine, when its engine lives
         * without an activity (it cannot read the counters then, see
         * AppEngine.shown), or when it failed.
         */
        fun way(running: Boolean, shown: Boolean, appEngine: Boolean, appEngineFailed: Boolean): Way = when {
            running -> Way.SKIP
            shown && appEngineFailed -> Way.OWN_ENGINE
            shown && appEngine -> Way.APP_ENGINE
            shown -> Way.SKIP
            else -> Way.OWN_ENGINE
        }

        /**
         * What the keeper's Dart hears when it asks whether the app runs
         * (appRunning in lib/services/keeper.dart): whether the app reads
         * the tunnel's counters itself. It does while an activity shows its
         * engine ([shown]), unless it just failed to take this job's ask for
         * a beat ([appEngineFailed]).
         */
        fun appReadsItsOwn(shown: Boolean, appEngineFailed: Boolean): Boolean = shown && !appEngineFailed
    }
}
