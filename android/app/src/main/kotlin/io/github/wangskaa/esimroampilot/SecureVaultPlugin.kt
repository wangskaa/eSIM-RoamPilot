package io.github.wangskaa.esimroampilot

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed Android KeyStore AES-256-GCM helper for encrypting sensitive
 * local secrets (remembered SIM PINs and dormant LPA activation codes), plus
 * syncing summary data to the Keep-Alive Home Screen AppWidget.
 */
class SecureVaultPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        private const val CHANNEL = "ee.nekoko.secure_vault"
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "esim_roampilot_vault_aes_gcm_v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val PREFIX = "enc:v1:"
        private const val IV_LEN = 12
        private const val TAG_BITS = 128

        internal const val WIDGET_PREFS = "esim_roampilot_keepalive_widget"
        internal const val WIDGET_SUMMARY_KEY = "summary_json"
    }

    @Volatile
    private var appContext: Context? = null
    private var methodChannel: MethodChannel? = null
    private var backgroundThread: HandlerThread? = null
    private var backgroundHandler: Handler? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        val thread = HandlerThread("SecureVaultPlugin").apply { start() }
        backgroundThread = thread
        backgroundHandler = Handler(thread.looper)
        methodChannel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        backgroundThread?.quitSafely()
        backgroundThread = null
        backgroundHandler = null
        appContext = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isAvailable" -> result.success(true)
            "encrypt" -> {
                val plain = call.argument<String>("plaintext")
                if (plain == null) {
                    result.error("INVALID_ARG", "plaintext is required", null)
                    return
                }
                val handler = backgroundHandler
                if (handler == null) {
                    result.error("UNAVAILABLE", "Background vault worker stopped", null)
                    return
                }
                handler.post {
                    try {
                        val encrypted = encryptString(plain)
                        mainHandler.post { result.success(encrypted) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("ENCRYPT_FAILED", e.message, null) }
                    }
                }
            }
            "decrypt" -> {
                val cipherText = call.argument<String>("ciphertext")
                if (cipherText == null) {
                    result.error("INVALID_ARG", "ciphertext is required", null)
                    return
                }
                if (!cipherText.startsWith(PREFIX)) {
                    result.success(cipherText)
                    return
                }
                val handler = backgroundHandler
                if (handler == null) {
                    result.error("UNAVAILABLE", "Background vault worker stopped", null)
                    return
                }
                handler.post {
                    try {
                        val decrypted = decryptString(cipherText)
                        mainHandler.post { result.success(decrypted) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("DECRYPT_FAILED", e.message, null) }
                    }
                }
            }
            "updateKeepAliveWidget" -> {
                val summaryJson = call.argument<String>("summaryJson") ?: "{}"
                val ctx = appContext
                if (ctx == null) {
                    result.success(false)
                    return
                }
                val handler = backgroundHandler
                if (handler == null) {
                    result.success(false)
                    return
                }
                handler.post {
                    val ok = try {
                        ctx.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
                            .edit()
                            .putString(WIDGET_SUMMARY_KEY, summaryJson)
                            .apply()
                        // Invoke KeepAliveWidgetProvider via reflection if present so
                        // this plugin compiles independently of flavor/build order.
                        runCatching {
                            val cls = Class.forName("io.github.wangskaa.esimroampilot.KeepAliveWidgetProvider")
                            cls.getMethod("requestUpdate", Context::class.java).invoke(null, ctx)
                        }
                        true
                    } catch (_: Exception) {
                        false
                    }
                    mainHandler.post { result.success(ok) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        val existing = ks.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey

        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun encryptString(plaintext: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val encrypted = cipher.doFinal(plaintext.toByteArray(StandardCharsets.UTF_8))
        val combined = ByteArray(iv.size + encrypted.size)
        System.arraycopy(iv, 0, combined, 0, iv.size)
        System.arraycopy(encrypted, 0, combined, iv.size, encrypted.size)
        return PREFIX + Base64.encodeToString(combined, Base64.NO_WRAP)
    }

    private fun decryptString(ciphertext: String): String {
        val payload = Base64.decode(ciphertext.removePrefix(PREFIX), Base64.NO_WRAP)
        require(payload.size > IV_LEN) { "Ciphertext truncated" }
        val iv = payload.copyOfRange(0, IV_LEN)
        val body = payload.copyOfRange(IV_LEN, payload.size)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(TAG_BITS, iv))
        val plain = cipher.doFinal(body)
        return String(plain, StandardCharsets.UTF_8)
    }
}
