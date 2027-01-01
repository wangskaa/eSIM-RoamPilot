package io.github.wangskaa.esimroampilot

import android.app.Application
import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.github.wangskaa.esimroampilot.vowifi.VoWiFiAutoRestorePrefs
import io.github.wangskaa.esimroampilot.vowifi.VoWiFiEngineForegroundService
import io.github.wangskaa.esimroampilot.vowifi.VoWiFiKeepaliveAlarm

class MainApplication : Application() {
    companion object {
        const val FLUTTER_ENGINE_ID = "nlpa2_multi_engine"
        private val engineLock = Any()

        internal fun startVoWiFiAutoRestoreForegroundSafely(context: Context) {
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = {
                    VoWiFiEngineForegroundService.startOrUpdate(
                        context,
                        title = "SimPilot · Wi-Fi 通话恢复中",
                        text = "正在自动恢复后台会话…",
                        inCall = false,
                        action = VoWiFiEngineForegroundService.ACTION_START,
                    )
                },
            )
            VoWiFiKeepaliveAlarm.scheduleHeartbeat(context)
        }

        /**
         * Lazily creates and caches the shared [FlutterEngine] for the `m` flavor.
         *
         * When neither Remote Gateway nor SMS Relay is enabled, ordinary system
         * broadcasts (`PHONE_STATE`, `APPWIDGET_UPDATE`, `SMS_RECEIVED`) stay pure
         * lightweight Kotlin without booting Dart VM / SQLite / OMAPI in standby.
         */
        fun registerAppPlugins(engine: FlutterEngine) {
            engine.plugins.add(NBridgePlugin())
            engine.plugins.add(OmapiPlugin())
            engine.plugins.add(TelephonyPlugin())
            engine.plugins.add(NetworkStatusPlugin())
            engine.plugins.add(CellularDataGuardianPlugin())
            engine.plugins.add(SmsRelayPlugin())
            engine.plugins.add(CertificatePlugin())
            engine.plugins.add(QrtrPlugin())
            engine.plugins.add(AdbBridgePlugin())
            engine.plugins.add(ShizukuInstallerPlugin())
            engine.plugins.add(MockLocationPlugin())
            engine.plugins.add(PhysicalSimSlotPlugin())
            engine.plugins.add(VowifiPlugin())
            engine.plugins.add(SecureVaultPlugin())
        }

        fun ensureFlutterEngine(context: Context): FlutterEngine {
            FlutterEngineCache.getInstance().get(FLUTTER_ENGINE_ID)?.let { return it }
            synchronized(engineLock) {
                FlutterEngineCache.getInstance().get(FLUTTER_ENGINE_ID)?.let { return it }
                val appCtx = context.applicationContext
                val engine = FlutterEngine(appCtx)
                registerAppPlugins(engine)
                FlutterEngineCache.getInstance().put(FLUTTER_ENGINE_ID, engine)
                engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
                return engine
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        if (BuildConfig.FLAVOR != "m") return

        VoWiFiKeepaliveAlarm.setColdRestoreWakeHook { ctx ->
            ensureFlutterEngine(ctx)
            startVoWiFiAutoRestoreForegroundSafely(ctx)
        }

        val shouldStartGateway = GatewayBootReceiver.shouldStartBackgroundService(this)
        val shouldRestoreVoWiFi = VoWiFiAutoRestorePrefs.isDesiredOnline(this)

        if (shouldStartGateway) {
            ensureFlutterEngine(this)
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = {
                    RemoteGatewayForegroundService.start(this)
                },
            )
        }
        if (shouldRestoreVoWiFi) {
            ensureFlutterEngine(this)
            startVoWiFiAutoRestoreForegroundSafely(this)
        }
    }
}

