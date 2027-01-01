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
        MainApplication.registerAppPlugins(flutterEngine)
    }
}
