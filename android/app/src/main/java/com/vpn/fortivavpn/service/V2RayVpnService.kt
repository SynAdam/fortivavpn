package com.vpn.fortivavpn.service

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.StrictMode
import android.os.SystemClock
import android.util.Log
import androidx.annotation.RequiresApi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.AppConfig.LOOPBACK
import com.vpn.fortivavpn.BuildConfig
import com.vpn.fortivavpn.R
import com.vpn.fortivavpn.handler.LocalSocks
import com.vpn.fortivavpn.handler.MmkvManager
import com.vpn.fortivavpn.handler.SettingsManager
import com.vpn.fortivavpn.util.MessageUtil
import com.vpn.fortivavpn.util.MyContextWrapper
import com.vpn.fortivavpn.util.Utils
import com.vpn.fortivavpn.util.running
import java.io.File
import java.lang.ref.SoftReference
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.cancellation.CancellationException

class V2RayVpnService : VpnService(), ServiceControl {
    companion object {
        private const val VPN_MTU = 1500
        private const val TUN2SOCKS = "libtun2socks.so"

        /** Where tun2socks reads the SOCKS password of the running start. */
        private const val TUN2SOCKS_PASSWORD = "tun2socks_password"

        /**
         * Why a tunnel that was up is not any more, as the app reports it.
         *
         * A `dropped` event on its own says "was connected, is not any more",
         * which is the least useful half of the story: it cannot tell a phone
         * that killed us for battery from a network that cut us, and those
         * have opposite fixes. Android knows the difference and nothing was
         * asking it.
         */
        // Android took the slot: the user turned the VPN off in system
        // settings, or another VPN app took it. The app tells the two apart
        // afterwards and files the second as "replaced" (VpnService.dart).
        const val REASON_REVOKED = "revoked"
        const val REASON_REPLACED = "replaced"    // another VPN app took the slot
        const val REASON_KILLED = "killed"        // the service died while it still meant to run
        const val REASON_NETWORK_LOST = "network_lost"  // the network underneath went away

        // The person stopped it from the notification, the quick settings
        // tile or the widget. The app's own Disconnect needs no word: the
        // app knows it asked. Before 2.9.0 these stops said nothing, and
        // the app filed each as a drop with no known cause (#581).
        const val REASON_USER_STOP = "user_stop"

        /**
         * How long after the underlying network goes away its loss still
         * explains a tunnel dying. A wifi-to-mobile handoff also loses a
         * network, but a replacement arrives within a second or two and
         * clears the mark; a gap this long with nothing to replace it is the
         * network genuinely being gone.
         */
        private const val NETWORK_LOSS_WINDOW_MS = 30_000L

        /**
         * Numbers the starts. The start runs on a worker thread, and the
         * app's button stops a tunnel that is still starting, so a stop can
         * land between its steps, and the next start can arrive before the
         * stopped one has noticed. A shared "stopped" flag was cleared by
         * that next start, and the stopped one then carried on beside it.
         *
         * Kept here and not on the instance: a stop can end the service,
         * and the next start then runs on a new instance while the stopped
         * one is still running on the old.
         */
        private val startGen = AtomicInteger()

        /** The newest start a stop has ended. Starts up to it are stopped. */
        @Volatile
        private var stoppedGen = 0

        /**
         * One start at a time. A start that was stopped or replaced takes
         * down what it brought up before the next start touches the core,
         * the VPN interface or tun2socks.
         */
        private val startLock = Mutex()

        /** The most an abandoned start waits for its core to stop. */
        private const val CORE_STOP_WAIT_MS = 2_000L

        /**
         * A startId for [stopV2Ray] that never stops the service. Android
         * numbers starts from 1, and stopSelfResult stops the service only
         * for its newest start.
         */
        private const val NO_START = 0

        /**
         * [teardownReason] from what the service knows: the reason a stop
         * set, when the network was last lost (0 for not), and the time now,
         * both on the clock that counts from boot.
         */
        fun teardownReason(stopReason: String?, networkLostAt: Long, now: Long): String {
            stopReason?.let { return it }
            if (networkLostAt != 0L && now - networkLostAt <= NETWORK_LOSS_WINDOW_MS) return REASON_NETWORK_LOST
            return ""
        }
    }

    private lateinit var mInterface: ParcelFileDescriptor
    private var isRunning = false
    private lateinit var process: Process

    /**
     * The newest start Android has handed this service (onStartCommand's
     * startId). A stop that is not one start's own stops the service only
     * while no newer start waits (see [stopV2Ray]). Written together with
     * the count of that start, under [startIds] (see [stopCounted]).
     */
    @Volatile
    private var lastStartId = 0

    /**
     * When the app asked for the newest start (StopTimes), or 0 for a start
     * from Android. Written with [lastStartId].
     */
    @Volatile
    private var lastAskedAt = 0L

    private val startIds = Any()

    /**
     * The step the running start has reached (StartFailure.STEP_*), for a
     * start that throws ([crashed]). Only the start holding startLock
     * writes it.
     */
    @Volatile
    private var startStep = StartFailure.STEP_SESSION

    /** Set when the platform told us why, before the teardown that follows. */
    private var stopReason: String? = null

    /** When the default network was last lost with nothing taking its place. */
    private var networkLostAt = 0L

    /**
     * The network under the tunnel that the backup network last heard of.
     * See PsiphonNetwork.moved.
     */
    private var psiphonNetwork: Network? = null

    /**destroy
     * Unfortunately registerDefaultNetworkCallback is going to return our VPN interface: https://android.googlesource.com/platform/frameworks/base/+/dda156ab0c5d66ad82bdcf76cda07cbc0a9c8a2e
     *
     * This makes doing a requestNetwork with REQUEST necessary so that we don't get ALL possible networks that
     * satisfies default network capabilities but only THE default network. Unfortunately we need to have
     * android.permission.CHANGE_NETWORK_STATE to be able to call requestNetwork.
     *
     * Source: https://android.googlesource.com/platform/frameworks/base/+/2df4c7d/services/core/java/com/android/server/ConnectivityService.java#887
     */
    @delegate:RequiresApi(Build.VERSION_CODES.P)
    private val defaultNetworkRequest by lazy {
        NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
            .build()
    }

    private val connectivity by lazy { getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager }

    @delegate:RequiresApi(Build.VERSION_CODES.P)
    private val defaultNetworkCallback by lazy {
        object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                networkLostAt = 0L
                setUnderlyingNetworks(arrayOf(network))
                V2RayServiceManager.networkChanged()
                // The backup network drops its tunnel and builds a new one
                // on every change it is told of. The first network heard of
                // here is the one it just connected on, so only a move to
                // another network is passed on.
                if (PsiphonNetwork.moved(psiphonNetwork, network)) PsiphonCore.networkChanged()
                psiphonNetwork = network
            }

            override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                // it's a good idea to refresh capabilities
                setUnderlyingNetworks(arrayOf(network))
            }

            override fun onLost(network: Network) {
                networkLostAt = SystemClock.elapsedRealtime()
                setUnderlyingNetworks(null)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        // The notification first. The last line here is the first use of
        // V2RayServiceManager in this process, which loads the 47 MB Go
        // core, starts the Go runtime and stages the geo databases. Up to
        // 2.5.0 the notification waited for all of that, in onStartCommand,
        // and on slow phones and TVs that took longer than Android allows a
        // service started with startForegroundService(): Google Play's ANR
        // reports for 2.4.2 show the main thread in V2RayServiceManager's
        // class initializer and in Utils.userAssetPath.
        try {
            NotificationService.showStartingNotification(this)
        } catch (e: Exception) {
            // onStartCommand shows it again, as it did before.
            Log.w(AppConfig.TAG, "[VpnService] no notification in onCreate: ${e.javaClass.simpleName}")
        }
        val policy = StrictMode.ThreadPolicy.Builder().permitAll().build()
        StrictMode.setThreadPolicy(policy)
        V2RayServiceManager.serviceControl = SoftReference(this)
    }

    override fun onRevoke() {
        // Android calls this both when the user turns our VPN off from system
        // settings and when another VPN app takes the slot. Up to 2.2.0 this
        // called prepare() to tell the two apart. That call is no question:
        // our consent survives both, so it made us the VPN again and tore
        // down the app that had just taken the slot, 1 to 7 ms after it got
        // it, and then we stopped too, leaving no VPN at all (VpnSlot). The
        // app now tells them apart by whether another VPN comes up.
        stopReason = REASON_REVOKED
        stopV2Ray(true, stopCounted())
    }

    /**
     * Marks every start counted so far as stopped, and returns the startId of
     * the newest of them for [stopV2Ray]. The two are read together because
     * Android calls [onRevoke] on another thread than [onStartCommand]: a
     * start that arrives between two reads would be marked and keep the
     * service, or run on in a service that was stopped.
     */
    private fun stopCounted(): Int = synchronized(startIds) {
        stoppedGen = startGen.get()
        lastStartId
    }

    /**
     * [stopCounted] for a stop the app asked for at [at], unless the newest
     * start was asked after it (StopTimes.endsNewest). Null then: the stop
     * reached this process after the next start, which it must not end.
     * The starts before that one are replaced already, and it takes down
     * what they left up ([start]).
     */
    private fun stopCountedBefore(at: Long): Int? = synchronized(startIds) {
        if (StopTimes.endsNewest(at, lastAskedAt)) {
            stoppedGen = startGen.get()
            lastStartId
        } else {
            null
        }
    }

    /**
     * The reason to file this teardown under, best first.
     *
     * A revocation is the platform saying so outright, so it wins, and so
     * does the person's stop from the notification, the tile or the widget.
     * Failing that, a network that went away and never came back explains
     * it. Failing all, we do not know, and saying so is better than guessing.
     */
    private fun teardownReason(): String = teardownReason(stopReason, networkLostAt, SystemClock.elapsedRealtime())

//    override fun onLowMemory() {
//        stopV2Ray()
//        super.onLowMemory()
//    }

    override fun onDestroy() {
        // Reaching here with isRunning still set means nothing in this class
        // asked for the teardown: stopV2Ray clears the flag before it does
        // anything else. That is Android taking the service away under us,
        // for memory, for a battery restriction, or because the user swiped
        // the task off the recents screen. Best effort by nature: a process
        // killed outright never runs this at all.
        if (isRunning) {
            isRunning = false
            TunnelEnds.ended(REASON_KILLED)
            MessageUtil.sendMsg2UI(this, AppConfig.MSG_STATE_STOP_SUCCESS, REASON_KILLED)
        }
        // No tunnel, so no backup network either. Android makes the next
        // instance only after this one is gone, so this stop is queued
        // ahead of any start the next one makes (PsiphonCore).
        PsiphonCore.stop()
        // No tunnel, so no checks for messages through it.
        NoticeJobs.stopTicking()
        // Nor a dead one for the keeper's notification to be about: a
        // service Android takes away never reaches stopCoreLoop.
        NoticeNotifier.clearStalled(this)
        super.onDestroy()
        NotificationService.cancelNotification(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(AppConfig.TAG, "[VpnService] onStartCommand called")
        // Must call startForeground() quickly after startForegroundService().
        // A start of a service that already runs gets no onCreate.
        NotificationService.showStartingNotification(this)

        // Only a start the user tapped for may take the slot, because
        // prepare() takes it from any other VPN app (VpnSlot). A restart by
        // Android (a null intent), always-on and the app's own retries leave
        // it to establish(), which fails while another app holds the slot.
        val takeSlot = intent?.getBooleanExtra(VpnSlot.EXTRA_TAKE_SLOT, false) == true
        // If VPN permission is not granted, we cannot proceed from a Service context.
        if (takeSlot && prepare(this) != null) {
            Log.e(AppConfig.TAG, "[VpnService] ABORT: VPN permission not granted")
            MessageUtil.sendMsg2UI(
                this,
                AppConfig.MSG_STATE_START_FAILURE,
                StartFailure.message(StartFailure.STEP_CONSENT, StartFailure.NOT_PREPARED),
            )
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        Log.d(AppConfig.TAG, "[VpnService] VPN permission OK (tap: $takeSlot)")

        val askedAt = intent?.getLongExtra(StopTimes.EXTRA_ASKED_AT, 0L) ?: 0L
        val gen = synchronized(startIds) {
            lastStartId = startId
            lastAskedAt = askedAt
            startGen.incrementAndGet()
        }
        CoroutineScope(Dispatchers.Default).launch {
            startLock.withLock {
                try {
                    start(gen, startId)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    crashed(gen, startId, e)
                }
            }
        }
        return START_STICKY
    }

    /**
     * Start [gen] threw instead of failing a step. That takes an Error, such
     * as a method this Android does not have (#444), because every step
     * catches only Exception. Before this the app heard nothing until its
     * watchdog gave up, and the core stayed up, so every later tap failed as
     * [StartFailure.ALREADY_RUNNING] until the app was closed.
     *
     * It is reported as [StartFailure.CRASHED] at the step the start had
     * reached, and what the start brought up is taken down.
     */
    private suspend fun crashed(gen: Int, startId: Int, error: Throwable) {
        // The connect report's log tail drops every line with a dotted
        // name (LogPrivacy), so the stack trace never reaches the backend.
        // This line names the Error and the app's method without dots.
        val at = error.stackTrace.firstOrNull { it.className.startsWith(BuildConfig.APPLICATION_ID) }
            ?: error.stackTrace.firstOrNull()
        val where = at?.let { "${it.className.substringAfterLast('.')} ${it.methodName}" } ?: "unknown"
        Log.e(
            AppConfig.TAG,
            "[VpnService] start $gen threw ${error.javaClass.simpleName} in $where at step $startStep",
            error,
        )
        if (abandoned(gen, startId)) return
        failed(startStep, StartFailure.CRASHED)
        stopV2Ray(true, startId)
    }

    /**
     * The steps of start [gen]. After each step, and after each failure, it
     * checks whether it was stopped or replaced. A failure the stop caused
     * is not a failure: the stop has already told the app, and a "failed"
     * from here would land on the attempt the user makes next.
     */
    private suspend fun start(gen: Int, startId: Int) {
        // Stopped or replaced while it waited for the start before it. It
        // has brought nothing up, so there is nothing to take down. A stop
        // this process heard has told the app and stopped the service. One
        // it never heard (StopTimes) has done neither, so this start does
        // both, or the service and its Connecting notification stay up.
        if (stoppedOrReplaced(gen)) {
            if (stoppedUnheard(gen)) {
                Log.i(AppConfig.TAG, "[VpnService] start $gen was stopped before its receiver was up")
                MessageUtil.sendMsg2UI(this, AppConfig.MSG_STATE_STOP_SUCCESS, "")
            }
            stopSelfResult(startId)
            return
        }

        // A tunnel of an earlier start is still up. The app asks for a start
        // only after its stop (V2RayServiceManager.startContextService), so
        // that stop has not reached this process yet. When it comes it is
        // for the starts before this one and does nothing (stopAsked), so
        // its work is done here, or this start's core would find the old
        // one running.
        if (askedByApp(gen) && (isRunning || V2RayServiceManager.isRunning())) {
            Log.i(AppConfig.TAG, "[VpnService] start $gen: an earlier tunnel is still up; taking it down first")
            stopV2Ray(true, NO_START)
            awaitCoreStopped()
            if (abandoned(gen, startId)) return
        }
        startStep = StartFailure.STEP_SESSION

        // A backup network proxy whose session is gone: a normal connect
        // cleared it and has not selected its own profile yet, or the
        // stored session no longer reads. Nothing would listen on its port,
        // so it is not started, and it is removed so no later start tries
        // again.
        PsiphonSession.orphan()?.let { orphan ->
            Log.e(AppConfig.TAG, "[VpnService] ABORT: the backup network profile has no session")
            PsiphonSession.forgetOrphan(orphan)
            if (stoppedOrReplaced(gen)) return
            failed(StartFailure.STEP_SESSION, StartFailure.ORPHAN_PROFILE)
            stopSelfResult(startId)
            return
        }

        // A backup network session (PsiphonSession), when the selected
        // profile is its proxy. Read before the core starts, because its
        // port can move and the core's config is built from the profile.
        val active = PsiphonSession.active()
        val psiphon = if (active == null) {
            null
        } else {
            val prepared = try {
                PsiphonSession.prepare()
            } catch (e: Exception) {
                Log.e(AppConfig.TAG, "[VpnService] backup network session could not be prepared", e)
                null
            }
            if (prepared == null) {
                if (stoppedOrReplaced(gen)) return
                PsiphonSession.forget(active.guid)
                failed(StartFailure.STEP_SESSION, StartFailure.SESSION_ERROR)
                stopSelfResult(startId)
                return
            }
            prepared
        }

        Log.d(AppConfig.TAG, "[VpnService] Step 1: Starting core loop...")
        startStep = StartFailure.STEP_CORE
        val coreFailure = V2RayServiceManager.startCore()
        if (coreFailure != null) {
            Log.e(AppConfig.TAG, "[VpnService] FAILED at Step 1: the core did not start ($coreFailure)")
            // Nothing to take down: the core did not start.
            if (stoppedOrReplaced(gen)) return
            psiphon?.let { PsiphonSession.forget(it.guid) }
            failed(StartFailure.STEP_CORE, coreFailure)
            stopSelfResult(startId)
            return
        }
        Log.d(AppConfig.TAG, "[VpnService] Step 1 OK: core started")
        if (abandoned(gen, startId)) return

        // After the core, so the receiver that handles a stop is already
        // registered while the backup network looks for a tunnel, which can
        // take a minute. Before the VPN interface, so the phone's traffic
        // is not sent into a proxy that has no tunnel yet.
        if (psiphon != null) {
            Log.d(AppConfig.TAG, "[VpnService] Step 1b: Starting the backup network...")
            startStep = StartFailure.STEP_PSIPHON
            if (!startPsiphon(psiphon, gen, startId)) return
            Log.d(AppConfig.TAG, "[VpnService] Step 1b OK: backup network tunnel up")
        }

        Log.d(AppConfig.TAG, "[VpnService] Step 2: Setting up VPN...")
        startStep = StartFailure.STEP_INTERFACE
        val setup = setupVpnService(startId)
        if (setup == Setup.SLOT_TAKEN) {
            // Another app has the slot, and nobody tapped to take it back.
            // Not a failure of the door: the app ends its search there.
            Log.w(AppConfig.TAG, "[VpnService] Step 2: another VPN app holds the slot; leaving it")
            if (abandoned(gen, startId)) return
            psiphon?.let { PsiphonSession.forget(it.guid) }
            MessageUtil.sendMsg2UI(this@V2RayVpnService, AppConfig.MSG_STATE_START_FAILURE, VpnSlot.SLOT_TAKEN)
            stopV2Ray(true, startId)
            return
        }
        if (setup != Setup.OK) {
            Log.e(AppConfig.TAG, "[VpnService] FAILED at Step 2: setupVpnService returned false")
            if (abandoned(gen, startId)) return
            psiphon?.let { PsiphonSession.forget(it.guid) }
            failed(StartFailure.STEP_INTERFACE, StartFailure.ESTABLISH_ERROR)
            stopV2Ray(true, startId)
            return
        }
        Log.d(AppConfig.TAG, "[VpnService] Step 2 OK: VPN interface established")
        if (abandoned(gen, startId)) return

        Log.d(AppConfig.TAG, "[VpnService] Step 3: Starting tun2socks...")
        startStep = StartFailure.STEP_TUN2SOCKS
        val tunFailure = startTun2socks()
        if (tunFailure != null) {
            Log.e(AppConfig.TAG, "[VpnService] FAILED at Step 3: tun2socks did not start ($tunFailure)")
            if (abandoned(gen, startId)) return
            psiphon?.let { PsiphonSession.forget(it.guid) }
            failed(StartFailure.STEP_TUN2SOCKS, tunFailure)
            stopV2Ray(true, startId)
            return
        }
        Log.d(AppConfig.TAG, "[VpnService] Step 3 OK: tun2socks running")
        if (abandoned(gen, startId)) return

        // The backup network can end between its tunnel and this point.
        startStep = StartFailure.STEP_FINISH
        if (psiphon != null) {
            PsiphonCore.failure()?.let { failure ->
                psiphonFailed(psiphon, failure.word, startId, StartFailure.STEP_FINISH)
                return
            }
        }

        Log.d(AppConfig.TAG, "[VpnService] SUCCESS: sending MSG_STATE_START_SUCCESS")
        // Kept until it ends, for an app that is not there to see the end.
        // Not when a stop has already taken it down (stopV2Ray clears
        // isRunning before it ends the run).
        TunnelEnds.began(this@V2RayVpnService) { isRunning }
        MessageUtil.sendMsg2UI(this@V2RayVpnService, AppConfig.MSG_STATE_START_SUCCESS, "")
    }

    /**
     * Starts the backup network for [session] and waits for its first
     * tunnel, up to the session's wait. True once a tunnel is up. When the
     * library is handed the server list, the start's own time counts
     * toward that wait (PsiphonSession.tunnelWaitMs).
     *
     * False when start [gen] was stopped or replaced meanwhile, and then
     * what it brought up is taken down ([abandoned]). False too when the
     * library did not start, reported a failure (no tunnel within its own
     * wait, the SOCKS port taken, the library exiting) or the wait ran out.
     * That is reported as a failed start, the way a failed step of a normal
     * connect is, and the core and the library are stopped.
     */
    private suspend fun startPsiphon(session: PsiphonSession, gen: Int, startId: Int): Boolean {
        // Decided once, so the start and the waits agree on it.
        val entries = PsiphonSession.embeddedList(session.entriesFile)
        val askedAt = SystemClock.elapsedRealtime()
        val started = PsiphonCore.start(applicationContext, session, entries) { stoppedOrReplaced(gen) }
        if (abandoned(gen, startId)) return false
        val outcome = if (started) {
            val waitMs = PsiphonSession.tunnelWaitMs(
                entries.isNotEmpty(),
                session.timeoutMs,
                SystemClock.elapsedRealtime() - askedAt,
            )
            PsiphonCore.awaitTunnel(waitMs) { stoppedOrReplaced(gen) }
        } else {
            PsiphonWait.Failed(PsiphonCore.failure() ?: PsiphonFailure.START)
        }
        if (abandoned(gen, startId)) return false
        when (outcome) {
            PsiphonWait.Connected -> return true
            PsiphonWait.TimedOut -> psiphonFailed(session, PsiphonFailure.TIMEOUT.word, startId)
            is PsiphonWait.Failed -> psiphonFailed(session, outcome.failure.word, startId)
            // Covered by abandoned() above.
            PsiphonWait.Cancelled -> Unit
        }
        return false
    }

    /**
     * A backup network start that failed, reported like any failed start.
     * The session ends with it, so the tile, the widget or always-on cannot
     * start it again later without the app's checks.
     *
     * [why] is the PsiphonFailure word, sent as the reason at [step].
     */
    private fun psiphonFailed(
        session: PsiphonSession,
        why: String,
        startId: Int,
        step: String = StartFailure.STEP_PSIPHON,
    ) {
        Log.e(AppConfig.TAG, "[VpnService] FAILED: the backup network did not connect ($why)")
        PsiphonSession.forget(session.guid)
        failed(step, why)
        stopV2Ray(true, startId)
    }

    /**
     * Tells the app this start failed at [step] for [reason] (StartFailure).
     * The caller takes down what the start brought up.
     */
    private fun failed(step: String, reason: String) {
        MessageUtil.sendMsg2UI(
            this@V2RayVpnService,
            AppConfig.MSG_STATE_START_FAILURE,
            StartFailure.message(step, reason),
        )
    }

    /**
     * Whether start [gen] was stopped, or replaced by a newer start. Either
     * way it reports nothing: the app has already shown the user the stop,
     * and a newer start reports for itself. Stopped also by a stop the app
     * asked for after it that this process never heard (StopTimes).
     */
    private fun stoppedOrReplaced(gen: Int): Boolean =
        stoppedGen >= gen || startGen.get() != gen || StopTimes.stoppedSince(askedAt(gen))

    /**
     * When the app asked for start [gen], or 0 when Android started it or a
     * newer start has replaced it.
     */
    private fun askedAt(gen: Int): Long = synchronized(startIds) {
        if (startGen.get() == gen) lastAskedAt else 0L
    }

    private fun askedByApp(gen: Int): Boolean = askedAt(gen) > 0

    /**
     * Start [gen] is stopped only by a stop this process has not heard: the
     * app asked for it before the receiver was up (StopTimes).
     */
    private fun stoppedUnheard(gen: Int): Boolean =
        stoppedGen < gen && StopTimes.stoppedSince(askedAt(gen))

    /**
     * [stoppedOrReplaced], and if so, what start [gen] brought up is taken
     * down. The teardown stops the service only while [startId] is its
     * newest start, so it cannot end the start that replaced this one. It
     * leaves [stoppedGen] alone for the same reason.
     */
    private suspend fun abandoned(gen: Int, startId: Int): Boolean {
        if (!stoppedOrReplaced(gen)) return false
        Log.i(AppConfig.TAG, "[VpnService] start $gen stopped or replaced; taking down what it brought up")
        stopV2Ray(true, startId)
        awaitCoreStopped()
        return true
    }

    /**
     * The core stops on another thread. The next start finds it still
     * running and fails unless this waits for it, up to [CORE_STOP_WAIT_MS].
     */
    private suspend fun awaitCoreStopped() {
        val until = SystemClock.elapsedRealtime() + CORE_STOP_WAIT_MS
        while (V2RayServiceManager.isRunning() && SystemClock.elapsedRealtime() < until) {
            delay(50)
        }
    }

    override fun getService(): Service {
        return this
    }

    override fun startService() {
        setup()
    }

    override fun stopService() {
        stopV2Ray(true, stopCounted())
    }

    override fun stopAsked(at: Long, reason: String) {
        val startId = stopCountedBefore(at)
        if (startId == null) {
            Log.i(AppConfig.TAG, "[VpnService] a stop asked before the newest start came late; that start stays")
            return
        }
        // Only the one word: the broadcast is the only thing that says it.
        if (reason == REASON_USER_STOP) stopReason = REASON_USER_STOP
        stopV2Ray(true, startId)
    }

    /**
     * The core's shutdown callback. It is not a stop of its own: the core
     * reports a shutdown only from its stop call, and here that call only
     * runs inside [stopV2Ray], so the teardown is already done.
     *
     * It used to run [stopService] again. That marked every start counted
     * so far as stopped, and stopped the service. When a stopped start
     * took its core down after the next start had arrived, the next start
     * was ended before it began. The user's connect then showed
     * "Connecting" for 20 seconds and failed with a wrong diagnosis. Seen
     * on 2026-10-07 on an emulator with this process slowed down.
     */
    override fun coreStopped() {
        Log.d(AppConfig.TAG, "[VpnService] core stopped")
    }

    override fun vpnProtect(socket: Int): Boolean {
        return protect(socket)
    }

    @RequiresApi(Build.VERSION_CODES.N)
    override fun attachBaseContext(newBase: Context?) {
        val context = newBase?.let {
            MyContextWrapper.wrap(newBase, SettingsManager.getLocale())
        }
        super.attachBaseContext(context)
    }

    /**
     * Sets up the VPN service.
     * Prepares the VPN and configures it if preparation is successful.
     */
    private fun setup() {
        // Kept for compatibility with the ServiceControl interface.
        // Main entrypoint is onStartCommand().
        if (setupVpnService() == Setup.OK) {
            runTun2socks()
        }
    }

    /** How [setupVpnService] went. */
    private enum class Setup {
        OK,
        FAILED,

        /** establish() gave no interface: this app does not hold the slot. */
        SLOT_TAKEN,
    }

    /**
     * Configures the VPN service.
     * @return [Setup.OK] once the interface is up.
     */
    private fun setupVpnService(startId: Int? = null): Setup {
        // If the old interface has exactly the same parameters, use it!
        // Configure a builder while parsing the parameters.
        val builder = Builder()
        val vpnConfig = SettingsManager.getCurrentVpnInterfaceAddressConfig()
        //val enableLocalDns = defaultDPreference.getPrefBoolean(AppConfig.PREF_LOCAL_DNS_ENABLED, false)

        builder.setMtu(VPN_MTU)
        builder.addAddress(vpnConfig.ipv4Client, 30)
        //builder.addDnsServer(PRIVATE_VLAN4_ROUTER)
        val bypassLan = SettingsManager.routingRulesetsBypassLan()
        if (bypassLan) {
            AppConfig.ROUTED_IP_LIST.forEach {
                val addr = it.split('/')
                builder.addRoute(addr[0], addr[1].toInt())
            }
        } else {
            builder.addRoute("0.0.0.0", 0)
        }

        if (MmkvManager.decodeSettingsBool(AppConfig.PREF_PREFER_IPV6) == true) {
            builder.addAddress(vpnConfig.ipv6Client, 126)
            if (bypassLan) {
                builder.addRoute("2000::", 3) //currently only 1/8 of total ipV6 is in use
                builder.addRoute("fc00::", 18) //Xray-core default FakeIPv6 Pool
            } else {
                builder.addRoute("::", 0)
            }
        }

//        if (MmkvManager.decodeSettingsBool(AppConfig.PREF_LOCAL_DNS_ENABLED) == true) {
//            builder.addDnsServer(PRIVATE_VLAN4_ROUTER)
//        } else {
        SettingsManager.getVpnDnsServers()
            .forEach {
                if (Utils.isPureIpAddress(it)) {
                    builder.addDnsServer(it)
                }
            }
//        }

        // Shown in Android's own VPN dialogs; the app's name, not the
        // label of whoever posted a community link.
        builder.setSession(getString(R.string.app_name))

        configurePerAppProxy(builder)

        // Close the old interface since the parameters have been changed.
        if (::mInterface.isInitialized) {
            try {
                mInterface.close()
            } catch (ignored: Exception) {
                // ignored
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            psiphonNetwork = null
            try {
                connectivity.requestNetwork(defaultNetworkRequest, defaultNetworkCallback)
            } catch (e: Exception) {
                Log.e(AppConfig.TAG, "Failed to request default network", e)
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        // Create a new interface using the builder and save the parameters.
        val established = try {
            builder.establish()
        } catch (e: Exception) {
            Log.e(AppConfig.TAG, "Failed to establish VPN interface", e)
            stopV2Ray(true, startId)
            return Setup.FAILED
        }
        // Null when this app is not the one Android has prepared: another app
        // took the slot since this one last held it, the user turned the VPN
        // off in system settings, or the consent is gone. Nearly always a
        // start without a tap: a start with one took the slot moments ago.
        if (established == null) return Setup.SLOT_TAKEN
        mInterface = established
        isRunning = true
        return Setup.OK
    }

    /**
     * Configures per-app proxy rules for the VPN builder.
     *
     * - If per-app proxy is not enabled, disallow the VPN service's own package.
     * - If no apps are selected, disallow the VPN service's own package.
     * - If bypass mode is enabled, disallow all selected apps (including self).
     * - If proxy mode is enabled, only allow the selected apps (excluding self).
     *
     * @param builder The VPN Builder to configure.
     */
    private fun configurePerAppProxy(builder: Builder) {
        val selfPackageName = BuildConfig.APPLICATION_ID

        // CRITICAL: The app MUST be excluded from the VPN tunnel.
        // libv2ray's CoreCallbackHandler has no protect(fd) callback, so V2Ray
        // cannot protect its outbound sockets. Without this exclusion, outbound
        // connections loop back through TUN → SOCKS → outbound → TUN (infinite loop).
        // Traffic verification uses the native SOCKS proxy instead of TUN.
        if (MmkvManager.decodeSettingsBool(AppConfig.PREF_PER_APP_PROXY) == false) {
            builder.addDisallowedApplication(selfPackageName)
            return
        }

        // If no apps are selected, allow all (default behavior)
        val apps = MmkvManager.decodeSettingsStringSet(AppConfig.PREF_PER_APP_PROXY_SET)
        if (apps.isNullOrEmpty()) {
            builder.addDisallowedApplication(selfPackageName)
            return
        }

        val bypassApps = MmkvManager.decodeSettingsBool(AppConfig.PREF_BYPASS_APPS)
        // Handle the VPN service's own package according to the mode
        if (bypassApps) apps.add(selfPackageName) else apps.remove(selfPackageName)

        apps.forEach {
            try {
                if (bypassApps) {
                    // In bypass mode, disallow the selected apps
                    builder.addDisallowedApplication(it)
                } else {
                    // In proxy mode, only allow the selected apps
                    builder.addAllowedApplication(it)
                }
            } catch (_: PackageManager.NameNotFoundException) {
                // The exception names the app, and this log is sent with
                // connection reports, so neither goes into the line.
                Log.e(AppConfig.TAG, "An app chosen for per-app routing is not installed; skipped")
            }
        }
    }

    /**
     * Runs the tun2socks process.
     * Starts the tun2socks process with the appropriate parameters.
     */
    private fun runTun2socks(): Boolean = startTun2socks() == null

    /**
     * [runTun2socks], with the reason when it fails: null once the
     * interface is handed to tun2socks, else StartFailure.PROCESS_ERROR or
     * StartFailure.FD_NOT_SENT. The output monitor's restart calls
     * [runTun2socks] as before.
     */
    private fun startTun2socks(): String? {
        Log.i(AppConfig.TAG, "🚀 ========== STARTING TUN2SOCKS ==========")
        val socksPort = SettingsManager.getSocksPort()
        val vpnConfig = SettingsManager.getCurrentVpnInterfaceAddressConfig()
        val sockPath = File(applicationContext.filesDir, "sock_path").absolutePath

        Log.i(AppConfig.TAG, "🔧 TUN2SOCKS Config:")
        Log.i(AppConfig.TAG, "   - SOCKS Port: $socksPort")
        Log.i(AppConfig.TAG, "   - IPv4 Router: ${vpnConfig.ipv4Router}")
        Log.i(AppConfig.TAG, "   - Socket Path: $sockPath")
        Log.i(AppConfig.TAG, "   - UDP Relay: ENABLED")

        // On fast reconnects, a stale unix socket file can remain and break the next startup.
        try {
            File(sockPath).delete()
            Log.d(AppConfig.TAG, "🗑️ Deleted stale socket file")
        } catch (ignored: Exception) {
            // ignored
        }

        // The credentials the core's SOCKS port asks for at this start
        // (LocalSocks). The password goes in a file, not on the command
        // line, where other processes could read it. With none, tun2socks
        // gets none, as the core's port then asks for none.
        // A file that cannot be written is no reason to start without them:
        // the core would then refuse every connection. The password goes on
        // the command line instead, which Android shows to no other app.
        val auth = LocalSocks.current()
        val passwordFile = File(applicationContext.noBackupFilesDir, TUN2SOCKS_PASSWORD)
        val passwordPath = if (auth != null && writePassword(passwordFile, auth.pass)) passwordFile.absolutePath else null
        val cmd = Tun2socksArgs.build(
            binary = File(applicationContext.applicationInfo.nativeLibraryDir, TUN2SOCKS).absolutePath,
            routerAddress = vpnConfig.ipv4Router,
            socksAddress = "$LOOPBACK:${socksPort}",
            mtu = VPN_MTU,
            sockPath = sockPath,
            auth = auth,
            passwordPath = passwordPath,
            debugBuild = BuildConfig.DEBUG,
        )

        if (MmkvManager.decodeSettingsBool(AppConfig.PREF_PREFER_IPV6)) {
            cmd.add("--netif-ip6addr")
            cmd.add(vpnConfig.ipv6Router)
            Log.i(AppConfig.TAG, "   - IPv6 Router: ${vpnConfig.ipv6Router}")
        }
        if (MmkvManager.decodeSettingsBool(AppConfig.PREF_LOCAL_DNS_ENABLED)) {
            val localDnsPort = SettingsManager.getLocalDnsPort()
            cmd.add("--dnsgw")
            cmd.add("$LOOPBACK:${localDnsPort}")
            Log.i(AppConfig.TAG, "   - DNS Gateway: $LOOPBACK:$localDnsPort")
        }
        
        Log.i(AppConfig.TAG, "📋 TUN2SOCKS Command: ${Tun2socksArgs.forLog(cmd)}")

        try {
            val proBuilder = ProcessBuilder(cmd)
            proBuilder.redirectErrorStream(true)
            val started = proBuilder
                .directory(applicationContext.filesDir)
                .start()
            process = started

            // Log tun2socks output in a separate thread. It watches the
            // process it was started for, never the field: a new start
            // replaces the field while this one is still draining the old
            // process. Up to 2.5.0 it read the field, so after the old
            // process ended it could ask the new one, still running, for its
            // exit code: IllegalThreadStateException on this thread, which
            // ended the tunnel's process. Google Play shows it for 2.4.2. It
            // also started a third tun2socks beside the new one.
            Thread {
                Log.i(AppConfig.TAG, "📡 TUN2SOCKS output monitor started")
                try {
                    started.inputStream.bufferedReader().useLines { lines ->
                        lines.forEach { line ->
                            // Log all tun2socks output with UDP marker if relevant
                            if (line.contains("udp", ignoreCase = true)) {
                                Log.i(AppConfig.TAG, "🔵 TUN2SOCKS UDP: $line")
                            } else {
                                Log.d(AppConfig.TAG, "📡 TUN2SOCKS: $line")
                            }
                        }
                    }
                } catch (e: Exception) {
                    Log.e(AppConfig.TAG, "TUN2SOCKS output read error: ${e.message}")
                }

                try {
                    val exitCode = started.waitFor()
                    Log.i(AppConfig.TAG, "🛑 TUN2SOCKS exited with code: $exitCode")
                    if (Tun2socksWatch.restart(tunnelUp = isRunning, ended = started, current = process)) {
                        Log.i(AppConfig.TAG, "🔄 TUN2SOCKS restart triggered")
                        runTun2socks()
                    }
                } catch (e: Exception) {
                    Log.e(AppConfig.TAG, "TUN2SOCKS monitor failed: ${e.javaClass.simpleName}")
                }
            }.start()
            
            Log.i(AppConfig.TAG, "✅ TUN2SOCKS process started: ${process.toString()}")

            val fdSent = sendFd(sockPath)
            if (fdSent) {
                Log.i(AppConfig.TAG, "✅ TUN FD sent successfully - VPN is fully active!")
                Log.i(AppConfig.TAG, "🎉 UDP traffic should now be forwarded via SOCKS5")
            } else {
                Log.e(AppConfig.TAG, "❌ Failed to send TUN FD to tun2socks")
            }
            return if (fdSent) null else StartFailure.FD_NOT_SENT
        } catch (e: Exception) {
            Log.e(AppConfig.TAG, "❌ Failed to start $TUN2SOCKS process", e)
        }
        return StartFailure.PROCESS_ERROR
    }

    /**
     * Writes [pass] to [file] with no newline, readable by this app only.
     * False when it could not, and tun2socks then starts with no
     * credentials (see [startTun2socks]).
     */
    private fun writePassword(file: File, pass: String): Boolean =
        try {
            file.writeText(pass, Charsets.UTF_8)
            file.setReadable(false, false)
            file.setReadable(true, true)
            true
        } catch (e: Exception) {
            Log.e(AppConfig.TAG, "Could not write the SOCKS password for tun2socks", e)
            false
        }

    /**
     * Sends the file descriptor to the tun2socks process.
     * Attempts to send the file descriptor multiple times if necessary.
     */
    private fun sendFd(sockPath: String): Boolean {
        if (!::mInterface.isInitialized) return false
        if (!::process.isInitialized) return false

        val fd = mInterface.fileDescriptor
        Log.i(AppConfig.TAG, "LocalSocket path : $sockPath")

        var tries = 0
        val maxTries = 12
        while (true) {
            try {
                if (!process.running()) {
                    Log.e(AppConfig.TAG, "$TUN2SOCKS is not alive; cannot send FD")
                    return false
                }

                // Wait a bit for tun2socks to create/bind the unix socket.
                val backoffMs = (50L shl tries).coerceAtMost(1000L)
                Thread.sleep(backoffMs)

                Log.i(AppConfig.TAG, "LocalSocket sendFd tries: $tries")
                LocalSocket().use { localSocket ->
                    localSocket.connect(LocalSocketAddress(sockPath, LocalSocketAddress.Namespace.FILESYSTEM))
                    localSocket.setFileDescriptorsForSend(arrayOf(fd))
                    localSocket.outputStream.write(42)
                }
                return true
            } catch (e: Exception) {
                Log.e(AppConfig.TAG, "Failed to send file descriptor, try: $tries", e)
                if (tries >= maxTries) return false
                tries += 1
            }
        }
    }

    /**
     * Stops the V2Ray service.
     * @param isForced Whether to force stop the service.
     * @param startId When set, the service stops only if this is still its
     *   newest start. See [abandoned]. When not, the newest start this
     *   service has had takes its place, for the same reason: Android
     *   ends the app when a service it was asked to start in the
     *   foreground is stopped before it calls startForeground()
     *   (RemoteServiceException, "did not then call
     *   Service.startForeground()", and from Android 12
     *   ForegroundServiceDidNotStartInTimeException). That happened when a
     *   stop arrived after the next start was asked for and before that
     *   start reached onStartCommand. The app's connect asks for a stop,
     *   waits 500 ms and starts (V2RayServiceManager.startContextService),
     *   and on a slow phone the stop can come later than that. Up to 2.5.0
     *   stopSelf() stopped the service whatever waited. Google Play shows
     *   the crash for 2.4.2, mostly on Android 8.1. Now the start that
     *   waits keeps the service, and runs.
     */
    private fun stopV2Ray(isForced: Boolean = true, startId: Int? = null) {
//        val configName = defaultDPreference.getPrefString(PREF_CURR_CONFIG_GUID, "")
//        val emptyInfo = VpnNetworkInfo()
//        val info = loadVpnNetworkInfo(configName, emptyInfo)!! + (lastNetworkInfo ?: emptyInfo)
//        saveVpnNetworkInfo(configName, info)
        isRunning = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                connectivity.unregisterNetworkCallback(defaultNetworkCallback)
            } catch (ignored: Exception) {
                // ignored
            }
        }

        try {
            Log.i(AppConfig.TAG, "$TUN2SOCKS destroy")
            if (::process.isInitialized) {
                process.destroy()
            }
        } catch (e: Exception) {
            Log.e(AppConfig.TAG, "Failed to destroy $TUN2SOCKS process", e)
        }
        try {
            File(applicationContext.noBackupFilesDir, TUN2SOCKS_PASSWORD).delete()
        } catch (_: Exception) {
        }

        val reason = teardownReason()
        // Kept before the app is told, so an app that is not there files
        // it at its next launch (TunnelEnds).
        TunnelEnds.ended(reason)
        V2RayServiceManager.stopCoreLoop(reason)
        stopReason = null
        networkLostAt = 0L

        if (isForced) {
            //stopSelf has to be called ahead of mInterface.close(). otherwise v2ray core cannot be stooped
            //It's strage but true.
            //This can be verified by putting stopself() behind and call stopLoop and startLoop
            //in a row for several times. You will find that later created v2ray core report port in use
            //which means the first v2ray core somehow failed to stop and release the port.
            stopSelfResult(startId ?: lastStartId)

            try {
                if (::mInterface.isInitialized) {
                    mInterface.close()
                }
            } catch (e: Exception) {
                Log.e(AppConfig.TAG, "Failed to close VPN interface", e)
            }
        }
    }
}
