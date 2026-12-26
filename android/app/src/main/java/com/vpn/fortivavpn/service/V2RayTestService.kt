package com.vpn.fortivavpn.service

import android.app.Service
import android.content.Intent
import android.os.IBinder
import com.vpn.fortivavpn.AppConfig.MSG_MEASURE_CONFIG
import com.vpn.fortivavpn.AppConfig.MSG_MEASURE_CONFIG_CANCEL
import com.vpn.fortivavpn.AppConfig.MSG_MEASURE_CONFIG_SUCCESS
import com.vpn.fortivavpn.dto.EConfigType
import com.vpn.fortivavpn.extension.serializable
import com.vpn.fortivavpn.handler.CoreCrash
import com.vpn.fortivavpn.handler.MmkvManager
import com.vpn.fortivavpn.handler.SpeedtestManager
import com.vpn.fortivavpn.handler.V2rayConfigManager
import com.vpn.fortivavpn.util.MessageUtil
import com.vpn.fortivavpn.util.PluginUtil
import com.vpn.fortivavpn.handler.SettingsManager
import com.vpn.fortivavpn.util.Utils
import go.Seq
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch
import libv2ray.Libv2ray
import java.util.concurrent.Executors

class V2RayTestService : Service() {
    private val realTestScope by lazy { CoroutineScope(Executors.newFixedThreadPool(Runtime.getRuntime().availableProcessors()).asCoroutineDispatcher()) }

    /**
     * Initializes the V2Ray environment.
     */
    override fun onCreate() {
        super.onCreate()
        Seq.setContext(this)
        SettingsManager.initAssets(this, assets)
        Libv2ray.initCoreEnv(Utils.userAssetPath(this), Utils.getDeviceIdForXUDPBaseKey())
        // This runs in the tunnel's process too, and may be its first use
        // of the core: a crash of a real ping leaves its trace (CoreCrash).
        CoreCrash.keep(filesDir)
    }

    /**
     * Handles the start command for the service.
     * @param intent The intent.
     * @param flags The flags.
     * @param startId The start ID.
     * @return The start mode.
     */
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.getIntExtra("key", 0)) {
            MSG_MEASURE_CONFIG -> {
                val guid = intent.serializable<String>("content") ?: ""
                realTestScope.launch {
                    val result = startRealPing(guid)
                    MessageUtil.sendMsg2UI(this@V2RayTestService, MSG_MEASURE_CONFIG_SUCCESS, Pair(guid, result))
                }
            }

            MSG_MEASURE_CONFIG_CANCEL -> {
                realTestScope.coroutineContext[Job]?.cancelChildren()
            }
        }
        return super.onStartCommand(intent, flags, startId)
    }

    /**
     * Binds the service.
     * @param intent The intent.
     * @return The binder.
     */
    override fun onBind(intent: Intent?): IBinder? {
        return null
    }

    /**
     * Starts the real ping test.
     * @param guid The GUID of the configuration.
     * @return The ping result.
     */
    private fun startRealPing(guid: String): Long {
        val retFailure = -1L

        val config = MmkvManager.decodeServerConfig(guid) ?: return retFailure
        if (config.configType == EConfigType.HYSTERIA2) {
            val delay = PluginUtil.realPingHy2(this, config)
            return delay
        } else {
            val configResult = V2rayConfigManager.getV2rayConfig4Speedtest(this, guid)
            if (!configResult.status) {
                return retFailure
            }
            return SpeedtestManager.realPing(configResult.content)
        }
    }
}
