package io.github.wangskaa.esimroampilot

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun getCachedEngineId(): String? {
        if (BuildConfig.FLAVOR != "m") return null
        MainApplication.ensureFlutterEngine(applicationContext)
        return MainApplication.FLUTTER_ENGINE_ID
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        if (BuildConfig.FLAVOR == "m") return
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(NBridgePlugin())
        flutterEngine.plugins.add(OmapiPlugin())
        flutterEngine.plugins.add(TelephonyPlugin())
        flutterEngine.plugins.add(NetworkStatusPlugin())
        flutterEngine.plugins.add(VowifiPlugin())
        flutterEngine.plugins.add(SmsRelayPlugin())
        flutterEngine.plugins.add(CertificatePlugin())
        flutterEngine.plugins.add(QrtrPlugin())
        flutterEngine.plugins.add(AdbBridgePlugin())
        flutterEngine.plugins.add(ShizukuInstallerPlugin())
        flutterEngine.plugins.add(MockLocationPlugin())
        flutterEngine.plugins.add(PhysicalSimSlotPlugin())
        flutterEngine.plugins.add(SecureVaultPlugin())
    }
}
