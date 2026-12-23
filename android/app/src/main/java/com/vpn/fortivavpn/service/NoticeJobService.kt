package com.vpn.fortivavpn.service

import android.app.job.JobParameters
import android.app.job.JobService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.vpn.fortivavpn.AppEngine
import com.vpn.fortivavpn.MainActivity
import com.vpn.fortivavpn.handler.CoreLog
import com.vpn.fortivavpn.handler.NetworkTypes
import com.vpn.fortivavpn.util.FlutterFonts
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

/**
 * One check for messages from the Fortiva team, with the app off screen.
 *
 * The check itself is Dart (NoticePull in lib/services/notice_pull.dart),
 * because everything it needs is already there: the routes to the backend
 * through the tunnel and the relays, the public file and its signature
 * check, the device id and the receipts.
 *
 * When the app's engine is alive without a screen (AppEngine), the check
 * runs in it (AppEngine.runCheck, lib/services/app_notice_check.dart), and
 * the job ends when Dart answers or after [BUDGET_MS]. Otherwise this
 * starts a Flutter engine with no screen, runs noticePullMain in it, and
 * stops the engine when it says it is done or after [BUDGET_MS]. Up to
 * 2.9.0 every check built that second engine, also beside the app's own,
 * and built and destroyed it on the main thread: Google Play's ANR reports
 * for 2.4.2 show the main thread in FlutterEngine's constructor and in
 * destroy, called from here. An ask the app's engine does not take up
 * falls back to an engine of its own in the same job ([way]).
 *
 * Runs in the app's main process, never in the tunnel's, so the engine
 * never takes memory from the tunnel. Skipped while the app is on screen,
 * because the app checks for itself then.
 */
class NoticeJobService : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var params: JobParameters? = null
    private val answers by lazy { NoticeAnswers.of(applicationContext) }
    private val overBudget = Runnable {
        Log.w(TAG, "the check ran out of time")
        finish()
    }

    // The number of the ask to the app's engine that waits for its answer,
    // 0 when none. An answer to an older ask comes after this job moved on,
    // and changes nothing.
    private var asking = 0
    private var asks = 0

    // The app's engine said nothing in time: its Dart is not running, or
    // is held up.
    private val noWord = Runnable { fallBack("no word in ${ANSWER_WAIT_MS / 1000} s") }

    override fun onStartJob(params: JobParameters): Boolean {
        // An alarm empties the core's log a few minutes after a stop. This
        // is one more chance, if that alarm never fired (CoreLog).
        Thread { CoreLog.expire(CoreLog.file(this)) }.start()
        if (engine != null || this.params != null) return false
        val way = way(MainActivity.inFront, appEngineRunning(), appEngineFailed = false)
        if (way == Way.SKIP) return false
        // The alarm, the periodic job and the tunnel's tick can land close
        // together. One check covers them all.
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val now = System.currentTimeMillis()
        val last = prefs.getLong(LAST_START_KEY, 0L)
        if (last in (now - MIN_GAP_MS)..now) return false
        prefs.edit().putLong(LAST_START_KEY, now).apply()
        this.params = params
        main.postDelayed(overBudget, BUDGET_MS)
        if (way == Way.APP_ENGINE) askAppEngine() else startOwnEngine()
        return true
    }

    /** Whether the app's engine is there and runs the Dart app. Never makes one. */
    private fun appEngineRunning(): Boolean =
        AppEngine.existing()?.dartExecutor?.isExecutingDart == true

    /**
     * Ask the app's engine to run the check. Its Dart says when it takes
     * the check up, and answers when the check is over.
     */
    private fun askAppEngine() {
        val ask = ++asks
        asking = ask
        main.postDelayed(noWord, ANSWER_WAIT_MS)
        val asked = AppEngine.runCheck(
            startBy = System.currentTimeMillis() + START_BY_MS,
            taken = {
                if (asking == ask) {
                    main.removeCallbacks(noWord)
                    Log.i(TAG, "the check runs in the app's engine")
                }
            },
            answer = object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (asking != ask) return
                    if (result == LATE) {
                        fallBack("taken up too late")
                        return
                    }
                    Log.i(TAG, "the check in the app's engine ended ($result)")
                    finish()
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                    if (asking == ask) fallBack("error $errorCode")
                }

                override fun notImplemented() {
                    if (asking == ask) fallBack("not implemented")
                }
            },
        )
        if (!asked) fallBack("no engine")
    }

    /**
     * The app's engine did not run the check: run it in an engine of this
     * job's own, as when the app's engine is not there, unless the app came
     * on screen meanwhile.
     */
    private fun fallBack(why: String) {
        if (asking == 0) return
        asking = 0
        main.removeCallbacks(noWord)
        if (params == null) return
        Log.w(TAG, "the app's engine did not run the check ($why)")
        if (way(MainActivity.inFront, appEngineRunning(), appEngineFailed = true) == Way.SKIP) {
            finish()
        } else {
            startOwnEngine()
        }
    }

    private fun startOwnEngine() {
        Log.i(TAG, "the check runs in an engine of its own")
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

    private fun start(bundlePath: String) {
        // A job stopped and another started while Flutter was loading: both
        // callbacks land here, and only the first may start an engine.
        if (params == null || engine != null) return
        try {
            val started = FlutterEngine(applicationContext)
            engine = started
            MethodChannel(started.dartExecutor.binaryMessenger, CHANNEL)
                .setMethodCallHandler(answers.ownEngine { main.post { finish() } })
            // The network type its events are reported with, read off the
            // main thread (NetworkTypes.onlyNetworkTypes).
            MethodChannel(started.dartExecutor.binaryMessenger, NetworkTypes.TUNNEL_CHANNEL)
                .setMethodCallHandler(NetworkTypes.onlyNetworkTypes(applicationContext))
            started.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(bundlePath, ENTRY_LIBRARY, ENTRY_FUNCTION),
            )
        } catch (e: Exception) {
            Log.e(TAG, "could not start the check", e)
            finish()
        }
    }

    private fun finish() {
        main.removeCallbacks(overBudget)
        main.removeCallbacks(noWord)
        asking = 0
        try {
            engine?.destroy()
        } catch (e: Exception) {
            Log.e(TAG, "could not stop the engine", e)
        }
        engine = null
        val done = params ?: return
        params = null
        // Never rescheduled from here: a failed check waits for the next
        // period or tick, which keeps a phone with no way out from trying
        // over and over.
        jobFinished(done, false)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        main.removeCallbacks(overBudget)
        // A check the app's engine took up runs on there to its end.
        main.removeCallbacks(noWord)
        asking = 0
        try {
            engine?.destroy()
        } catch (_: Exception) {
        }
        engine = null
        this.params = null
        // A check cut off because the phone went back to sleep, lost its
        // network or had to make room is tried again in the next window,
        // rather than a whole period later. One that ran out of time or
        // quota is not.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Let the next try start at once.
            getSharedPreferences(PREFS, MODE_PRIVATE).edit().remove(LAST_START_KEY).apply()
            return when (params.stopReason) {
                JobParameters.STOP_REASON_PREEMPT,
                JobParameters.STOP_REASON_DEVICE_STATE,
                JobParameters.STOP_REASON_CONSTRAINT_CONNECTIVITY,
                JobParameters.STOP_REASON_CONSTRAINT_DEVICE_IDLE,
                -> true
                else -> false
            }
        }
        return false
    }

    override fun onDestroy() {
        main.removeCallbacks(overBudget)
        main.removeCallbacks(noWord)
        asking = 0
        try {
            engine?.destroy()
        } catch (_: Exception) {
        }
        engine = null
        params = null
        super.onDestroy()
    }

    /** Where a job runs its check. */
    enum class Way {
        /** Nowhere: the app is on screen and checks for itself. */
        SKIP,

        /** In the app's engine, alive without a screen (AppEngine). */
        APP_ENGINE,

        /** In an engine of the job's own. */
        OWN_ENGINE,
    }

    companion object {
        private const val TAG = "FortivaNotices"

        /** Shared with lib/services/notice_channel.dart. */
        const val CHANNEL = "fortiva/notices"

        const val ENTRY_LIBRARY = "package:fortiva_vpn/services/notice_pull.dart"
        const val ENTRY_FUNCTION = "noticePullMain"

        /**
         * The longest one check may take. The Dart side gives up on its own
         * after 60 s; this is the backstop for an engine that hangs.
         */
        private val BUDGET_MS = TimeUnit.SECONDS.toMillis(90)

        /**
         * How long the app's engine has to say it took the check up before
         * the job runs it in an engine of its own.
         */
        private val ANSWER_WAIT_MS = TimeUnit.SECONDS.toMillis(10)

        /**
         * The app's Dart runs nothing it gets after this long, and answers
         * [LATE]. Shorter than [ANSWER_WAIT_MS], so its word that it took
         * the check up has time to arrive, and the check never runs in both
         * engines at once.
         */
        private val START_BY_MS = TimeUnit.SECONDS.toMillis(8)

        /** The app's Dart got the ask after its start-by time and ran nothing. */
        const val LATE = "late"

        private const val PREFS = "fortiva_notice_jobs"
        private const val LAST_START_KEY = "last_start"

        /** No second check within this long of one that started. */
        private val MIN_GAP_MS = TimeUnit.MINUTES.toMillis(4)

        /**
         * Where a job runs its check: nowhere while the app is [onScreen],
         * in the app's engine while one runs the Dart app, and in an engine
         * of its own when there is none or [appEngineFailed] to take it up.
         */
        fun way(onScreen: Boolean, appEngine: Boolean, appEngineFailed: Boolean): Way = when {
            onScreen -> Way.SKIP
            appEngine && !appEngineFailed -> Way.APP_ENGINE
            else -> Way.OWN_ENGINE
        }
    }
}
