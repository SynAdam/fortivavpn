package com.vpn.fortivavpn.util

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.util.Log
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.service.V2RayTestService
import java.io.Serializable

object MessageUtil {


    /**
     * Sends a message to the service.
     *
     * @param ctx The context.
     * @param what The message identifier.
     * @param content The message content.
     * @param extras Whole numbers sent with it, such as a traffic question's
     * number (AppConfig.TRAFFIC_NUMBER).
     */
    fun sendMsg2Service(ctx: Context, what: Int, content: Serializable, extras: Map<String, Long> = emptyMap()) {
        sendMsg(ctx, AppConfig.BROADCAST_ACTION_SERVICE, what, content, extras)
    }

    /**
     * Sends a message to the UI.
     *
     * @param ctx The context.
     * @param what The message identifier.
     * @param content The message content.
     * @param extras Whole numbers sent with it, such as the number of the
     * traffic question an answer is for (AppConfig.TRAFFIC_NUMBER).
     */
    fun sendMsg2UI(ctx: Context, what: Int, content: Serializable, extras: Map<String, Long> = emptyMap()) {
        sendMsg(ctx, AppConfig.BROADCAST_ACTION_ACTIVITY, what, content, extras)
    }

    /**
     * Sends a message to the test service.
     *
     * @param ctx The context.
     * @param what The message identifier.
     * @param content The message content.
     */
    fun sendMsg2TestService(ctx: Context, what: Int, content: Serializable) {
        try {
            val intent = Intent()
            intent.component = ComponentName(ctx, V2RayTestService::class.java)
            intent.putExtra("key", what)
            intent.putExtra("content", content)
            ctx.startService(intent)
        } catch (e: Exception) {
            Log.e(AppConfig.TAG, "Failed to send message to test service", e)
        }
    }

    /**
     * Sends a message with the specified action.
     *
     * @param ctx The context.
     * @param action The action string.
     * @param what The message identifier.
     * @param content The message content.
     * @param extras Whole numbers sent with it.
     */
    private fun sendMsg(ctx: Context, action: String, what: Int, content: Serializable, extras: Map<String, Long>) {
        try {
            val intent = Intent()
            intent.action = action
            intent.`package` = AppConfig.ANG_PACKAGE
            intent.putExtra("key", what)
            intent.putExtra("content", content)
            for ((name, value) in extras) intent.putExtra(name, value)
            // From Android 14 a broadcast to an app that is not on screen
            // waits 500 ms, unless it is marked like this. A connect starts
            // the service 500 ms after its stop
            // (V2RayServiceManager.startContextService), so the two arrived
            // together: the start found the old core still closing, or the
            // stop ended the start. Measured on Android 16: 503 ms, and none
            // with the mark.
            // The mark lets a broadcast pass unmarked ones. The tunnel's
            // traffic answers and its start and stop messages must keep
            // their order (TrafficQuestions), so mark all of them or none.
            if (what == AppConfig.MSG_STATE_STOP) intent.addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
            ctx.sendBroadcast(intent)
        } catch (e: Exception) {
            Log.e(AppConfig.TAG, "Failed to send message with action: $action", e)
        }
    }
}
