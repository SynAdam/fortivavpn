package com.vpn.fortivavpn.util

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/**
 * Runs work for a channel call on a thread of its own, and answers on the
 * main thread.
 *
 * Flutter calls a channel's handler on the main thread, and Android counts
 * an ANR when that thread leaves a touch unanswered for 5 seconds. A
 * ConnectivityManager read (activeNetwork, getNetworkCapabilities,
 * getLinkProperties, allNetworks) is a binder call into system_server, and
 * so is an AppOps, Telephony or PowerManager read. It usually takes a
 * millisecond. On a busy phone, mostly on Android 9, it took longer than
 * those 5 seconds: Google Play's ANR reports for 2.3.0 show the main
 * thread inside getActiveNetwork, called from "otherVpn", "tunnelStats"
 * and connectivity_plus's checkConnectivity. A start waits 500 ms for the
 * old service to stop (V2RayServiceManager.startContextService), and one
 * report shows the main thread in that wait.
 *
 * Each instance has one thread, so its work runs, and its answers arrive,
 * in the order the calls came. Work that hangs holds up the work behind it
 * on that thread, never the screen.
 */
class OffMain(
    private val worker: Executor,
    private val onMain: (Runnable) -> Unit,
) {
    /**
     * Runs [work] on this instance's thread, then [then] on the main thread
     * with what it returned or what it threw.
     */
    fun <T> run(work: () -> T, then: (Result<T>) -> Unit) {
        worker.execute {
            // Throwable: an Error, such as NoSuchMethodError from an API an
            // old Android lacks, would otherwise leave the call unanswered
            // and its Dart future waiting for ever.
            val outcome = try {
                Result.success(work())
            } catch (e: Throwable) {
                Result.failure(e)
            }
            onMain(Runnable { then(outcome) })
        }
    }

    /**
     * Answers [result] with what [work] returns. Work that throws answers
     * an error, as the channel does for a handler that throws on the main
     * thread.
     */
    fun <T> answer(result: MethodChannel.Result, work: () -> T) =
        run(work) { outcome ->
            outcome.fold(
                onSuccess = { result.success(it) },
                onFailure = { result.error("error", it.message, null) },
            )
        }

    companion object {
        private val main by lazy { Handler(Looper.getMainLooper()) }

        /** An instance with a thread of its own, named [name]. */
        internal fun thread(name: String) = OffMain(
            Executors.newSingleThreadExecutor { task -> Thread(task, name).apply { isDaemon = true } },
            { main.post(it) },
        )

        /** System reads: ConnectivityManager, AppOps, Telephony, PowerManager. */
        val reads: OffMain by lazy { thread("fortiva-system-reads") }

        /**
         * The tunnel channel's starts and stops of the service. One thread
         * for both, so a "disconnect" that comes after a "connect" still
         * stops what that connect started, as it did when both ran on the
         * main thread.
         */
        val service: OffMain by lazy { thread("fortiva-service-control") }
    }
}
