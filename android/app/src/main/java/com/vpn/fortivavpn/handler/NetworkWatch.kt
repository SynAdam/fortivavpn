package com.vpn.fortivavpn.handler

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.vpn.fortivavpn.util.OffMain
import io.flutter.plugin.common.EventChannel

/**
 * The network change stream of the app's engine ([CHANNEL]): what
 * connectivity_plus's onConnectivityChanged sends, in the same words
 * (NetworkTypes), with no binder call on the main thread.
 *
 * connectivity_plus 7.3.1 (ConnectivityBroadcastReceiver) registers its
 * callback and reads the network on the main thread when Dart starts
 * listening, and reads it on the main thread again 500 ms after a network
 * is lost. Dart starts listening while the app starts, and Google Play's
 * ANR reports show the main thread in that read
 * (Connectivity.getNetworkTypes), mostly on TVs on Android 9. Here the
 * registration and both reads run on the system reads thread (OffMain);
 * the network callbacks already run on Android's own thread.
 *
 * Main thread only, as AppEngine is: an event goes to Dart only while the
 * listen that asked for it is the current one.
 */
class NetworkWatch(context: Context) : EventChannel.StreamHandler {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var callback: ConnectivityManager.NetworkCallback? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        stop()
        val sink = events ?: return
        this.sink = sink
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                // A binder call, on Android's callback thread.
                val caps = try {
                    connectivity().getNetworkCapabilities(network)
                } catch (e: Exception) {
                    null
                }
                send(this, NetworkTypes.of(caps))
            }

            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                send(this, NetworkTypes.of(caps))
            }

            override fun onLost(network: Network) {
                // The lost network says nothing about the one left, so the
                // active one is read, after the plugin's 500 ms, which lets
                // Android settle on the next network first.
                val lost = this
                main.postDelayed({ readAndSend(lost) }, LOST_SETTLE_MS)
            }
        }
        this.callback = callback
        // Like the plugin: the network as it is now, without waiting for
        // the first change, which might come much later.
        OffMain.reads.run({
            connectivity().registerDefaultNetworkCallback(callback)
            NetworkTypes.read(app)
        }) { outcome ->
            outcome.fold(
                onSuccess = { deliver(callback, it) },
                onFailure = { Log.w(TAG, "network watch could not start: ${it.message}") },
            )
        }
    }

    override fun onCancel(arguments: Any?) = stop()

    /** Ends the current listen, and its callback off the main thread. */
    private fun stop() {
        val old = callback ?: return
        callback = null
        sink = null
        OffMain.reads.run({ connectivity().unregisterNetworkCallback(old) }) { }
    }

    /** From any thread: [names] to Dart, if [from] is still the current listen's. */
    private fun send(from: ConnectivityManager.NetworkCallback, names: List<String>) {
        main.post { deliver(from, names) }
    }

    private fun readAndSend(from: ConnectivityManager.NetworkCallback) {
        if (callback !== from) return
        OffMain.reads.run({ NetworkTypes.read(app) }) { outcome ->
            outcome.onSuccess { deliver(from, it) }
        }
    }

    /** On the main thread. */
    private fun deliver(from: ConnectivityManager.NetworkCallback, names: List<String>) {
        if (callback !== from) return
        sink?.success(names)
    }

    private fun connectivity() =
        app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    companion object {
        private const val TAG = "FortivaVPN"

        /** Shared with lib/services/network_types.dart. */
        const val CHANNEL = "fortiva/network/changes"

        /** connectivity_plus's wait after a lost network. */
        const val LOST_SETTLE_MS = 500L
    }
}
