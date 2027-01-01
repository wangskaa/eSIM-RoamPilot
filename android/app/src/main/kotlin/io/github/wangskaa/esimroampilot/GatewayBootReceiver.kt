package io.github.wangskaa.esimroampilot

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import io.github.wangskaa.esimroampilot.vowifi.VoWiFiAutoRestorePrefs

internal class GatewayBootReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "GatewayBootReceiver"
        private const val ACTION_QUICKBOOT_POWERON = "android.intent.action.QUICKBOOT_POWERON"
        private const val ACTION_HTC_QUICKBOOT_POWERON = "com.htc.intent.action.QUICKBOOT_POWERON"
        private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
        private const val KEY_PERSISTED_GATEWAY_SESSION = "flutter.remote_gateway.session.v1"
        private const val KEY_PERSISTED_PHYSICAL_TEMP_SESSION = "flutter.physical_sim_temp_session_v1"

        internal fun isServiceConfiguredToRun(
            gatewayEnabled: Boolean,
            smsEnabled: Boolean,
        ): Boolean = gatewayEnabled || smsEnabled

        internal fun shouldEnsureHeadlessTempRevert(
            gatewayEnabled: Boolean,
            smsEnabled: Boolean,
            persistedGatewaySessionJson: String?,
            persistedPhysicalTempJson: String?,
        ): Boolean {
            if (isServiceConfiguredToRun(gatewayEnabled, smsEnabled)) return false
            return !persistedGatewaySessionJson.isNullOrBlank() ||
                !persistedPhysicalTempJson.isNullOrBlank()
        }

        internal fun dispatchBootTempRecovery(
            startForegroundRecovery: () -> Unit,
            ensureHeadlessEngine: () -> Unit,
        ) {
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = startForegroundRecovery,
                onBlocked = { ensureHeadlessEngine() },
            )
        }

        fun hasPendingTemporarySwitch(context: Context): Boolean = runCatching {
            val gateway = SmsRelayStore.loadGateway(context)
            val sms = SmsRelayStore.load(context)
            val prefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            shouldEnsureHeadlessTempRevert(
                gatewayEnabled = gateway.enabled,
                smsEnabled = sms.enabled,
                persistedGatewaySessionJson = prefs.getString(KEY_PERSISTED_GATEWAY_SESSION, null),
                persistedPhysicalTempJson = prefs.getString(KEY_PERSISTED_PHYSICAL_TEMP_SESSION, null),
            )
        }.getOrDefault(false)

        /**
         * The foreground service hosts both the REST gateway and SMS relay. When
         * only one of them is switched off, stopping the service just makes
         * `onDestroy` schedule a revival 2.5 s later (the other feature still
         * wants it), so a "stop" turned into stop/start churn. Keep it running
         * while anything still needs it.
         */
        fun shouldStopServiceAfterDisable(
            gatewayEnabled: Boolean,
            smsEnabled: Boolean,
        ): Boolean = !isServiceConfiguredToRun(gatewayEnabled, smsEnabled)

        fun shouldStartBackgroundService(context: Context): Boolean = runCatching {
            val gateway = SmsRelayStore.loadGateway(context)
            val sms = SmsRelayStore.load(context)
            isServiceConfiguredToRun(
                gatewayEnabled = gateway.enabled,
                smsEnabled = sms.enabled,
            )
        }.getOrDefault(false)
    }

    override fun onReceive(context: Context, intent: Intent?) {
        if (BuildConfig.FLAVOR != "m") return
        val action = intent?.action ?: return
        val isBoot = action == Intent.ACTION_BOOT_COMPLETED ||
            action == Intent.ACTION_LOCKED_BOOT_COMPLETED ||
            action == Intent.ACTION_MY_PACKAGE_REPLACED ||
            action == ACTION_QUICKBOOT_POWERON ||
            action == ACTION_HTC_QUICKBOOT_POWERON
        if (!isBoot) return

        Log.i(TAG, "Boot/restart broadcast received: $action")
        if (action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            runCatching {
                val updateCacheDir = java.io.File(context.cacheDir, "app_updates")
                updateCacheDir.listFiles()?.forEach { file ->
                    file.setWritable(true)
                    file.delete()
                }
            }
        }
        if (shouldStartBackgroundService(context)) {
            Log.i(TAG, "Initiating RemoteGatewayForegroundService recovery")
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = {
                    RemoteGatewayForegroundService.start(
                        context,
                        RemoteGatewayForegroundService.ACTION_RECOVER,
                    )
                },
                onBlocked = { error ->
                    Log.w(
                        TAG,
                        "Boot/replace foreground service start not allowed",
                        error,
                    )
                },
            )
        } else if (hasPendingTemporarySwitch(context)) {
            Log.i(TAG, "Starting temporary-switch recovery service after $action")
            dispatchBootTempRecovery(
                startForegroundRecovery = {
                    RemoteGatewayForegroundService.start(
                        context,
                        RemoteGatewayForegroundService.ACTION_RECOVER,
                    )
                },
                ensureHeadlessEngine = {
                    MainApplication.ensureFlutterEngine(context)
                },
            )
        }
        if (VoWiFiAutoRestorePrefs.isDesiredOnline(context)) {
            Log.i(TAG, "Initiating VoWiFi auto-restore after $action")
            MainApplication.ensureFlutterEngine(context)
            MainApplication.startVoWiFiAutoRestoreForegroundSafely(context)
        }
    }
}
