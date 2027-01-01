package io.github.wangskaa.esimroampilot

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.reflect.InvocationTargetException

/**
 * Roaming data safeguard.
 *
 * A foreign keep-alive eSIM roaming in a domestic network can burn megabytes of
 * chargeable data before anything user-visible happens, so every profile switch
 * runs through here first: mobile data and data roaming are switched off for the
 * target subscription while the baseband still registers for SMS.
 *
 * Primary path is the hidden `TelephonyManager` APIs that need MODIFY_PHONE_STATE
 * (held by the privileged build). When that is unavailable the guardian falls back
 * to `svc data disable` through root, and reports exactly which path it used so the
 * caller never assumes a guarantee that was not actually enforced.
 */
class CellularDataGuardianPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    companion object {
        private const val TAG = "NexusDataGuard"
        private const val METHOD_CHANNEL = "ee.nekoko.data_guard"
        private const val SHELL_TIMEOUT_SECONDS = 5L
        private const val MAX_SHELL_OUTPUT_BYTES = 16 * 1024
    }

    @Volatile
    private var appContext: Context? = null
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private val executor = java.util.concurrent.Executors.newSingleThreadExecutor { r ->
        Thread(r, "cellular-data-guard").apply { isDaemon = true }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        appContext = null
        executor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val method = call.method
        try {
            executor.execute {
                try {
                    val value: Any? = when (method) {
                        "capabilities" -> capabilities()
                        "getStatus" -> statusSnapshot()
                        "setDataEnabled" -> {
                            val subscriptionId = requireSubId(call)
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            setDataEnabled(subscriptionId, enabled)
                        }
                        "setRoamingEnabled" -> {
                            val subscriptionId = requireSubId(call)
                            val enabled = call.argument<Boolean>("enabled") ?: false
                            setRoamingEnabled(subscriptionId, enabled)
                        }
                        "applyLockdown" -> {
                            val subscriptionId = requireSubId(call)
                            applyLockdown(subscriptionId)
                        }
                        "restore" -> {
                            val subscriptionId = requireSubId(call)
                            val dataEnabled = call.argument<Boolean>("dataEnabled")
                            val roamingEnabled = call.argument<Boolean>("roamingEnabled")
                            restore(subscriptionId, dataEnabled, roamingEnabled)
                        }
                        else -> {
                            mainHandler.post { result.notImplemented() }
                            return@execute
                        }
                    }
                    mainHandler.post { result.success(value) }
                } catch (error: SecurityException) {
                    mainHandler.post { result.error("permission_denied", error.message, null) }
                } catch (error: Throwable) {
                    val root = rootCause(error)
                    Log.w(TAG, "data guard call $method failed", root)
                    mainHandler.post {
                        result.error("data_guard_failed", root.message ?: root.javaClass.simpleName, null)
                    }
                }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            mainHandler.post { result.error("plugin_detached", "Plugin detached", null) }
        }
    }

    // --- capability probing ------------------------------------------------

    private fun hasModifyPhoneState(): Boolean =
        appContext?.checkSelfPermission(
            "android.permission.MODIFY_PHONE_STATE",
        ) == PackageManager.PERMISSION_GRANTED

    private fun probeHasRootCached(): Boolean =
        VowifiPlugin.hasRootCached(timeoutSeconds = SHELL_TIMEOUT_SECONDS)

    private fun capabilities(): Map<String, Any?> {
        val modifyPhoneState = hasModifyPhoneState()
        val hasRoot = probeHasRootCached()
        return mapOf(
            "modifyPhoneState" to modifyPhoneState,
            "root" to hasRoot,
            "telephonyApis" to modifyPhoneState,
            "sdkInt" to Build.VERSION.SDK_INT,
        )
    }

    // --- state -------------------------------------------------------------

    private fun statusSnapshot(): List<Map<String, Any?>> {
        val context = appContext ?: return emptyList()
        val manager = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
            ?: return emptyList()
        val subscriptionManager = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE)
            as? SubscriptionManager
        val active = runCatching {
            subscriptionManager?.activeSubscriptionInfoList.orEmpty()
        }.getOrDefault(emptyList())
        return active.mapNotNull { info ->
            val subId = info.subscriptionId
            val perSub = runCatching { manager.createForSubscriptionId(subId) }.getOrNull()
                ?: return@mapNotNull null
            mapOf(
                "subscriptionId" to subId,
                "slotIndex" to info.simSlotIndex,
                "dataEnabled" to readDataEnabled(perSub, subId),
                "roamingEnabled" to readRoamingEnabled(perSub, subId),
            )
        }
    }

    private fun readDataEnabled(manager: TelephonyManager, subscriptionId: Int): Boolean? =
        invokeHidden(manager, "isDataEnabled", arrayOf(subscriptionId)) as? Boolean
            ?: runCatching { manager.isDataEnabled }.getOrNull()

    private fun readRoamingEnabled(manager: TelephonyManager, subscriptionId: Int): Boolean? =
        invokeHidden(manager, "isDataRoamingEnabled", arrayOf(subscriptionId)) as? Boolean
            ?: runCatching { manager.isDataRoamingEnabled }.getOrNull()

    // --- mutations ---------------------------------------------------------

    private fun setDataEnabled(subscriptionId: Int, enabled: Boolean): Map<String, Any?> {
        val manager = telephony() ?: throw IllegalStateException("telephony_unavailable")
        val canUseApi = hasModifyPhoneState()
        val applied = if (canUseApi) {
            runCatching {
                invokeHiddenResult(
                    manager,
                    "setDataEnabled",
                    arrayOf<Any?>(subscriptionId, enabled),
                ).invoked
            }.getOrDefault(false)
        } else {
            false
        }
        val defaultDataSubId = if (!applied) {
            runCatching { SubscriptionManager.getDefaultDataSubscriptionId() }
                .getOrDefault(SubscriptionManager.INVALID_SUBSCRIPTION_ID)
        } else {
            SubscriptionManager.INVALID_SUBSCRIPTION_ID
        }
        val viaShell = if (
            !applied &&
            CellularDataGuardianPolicy.canFallbackToGlobalSvcData(
                targetSubscriptionId = subscriptionId,
                defaultDataSubscriptionId = defaultDataSubId,
                enabled = enabled,
            ) &&
            probeHasRootCached()
        ) {
            // `svc data` acts globally on the default data subscription; never run
            // it when locking down a secondary eSIM slot or it kills primary backhaul.
            runShell("svc data ${if (enabled) "enable" else "disable"}")
        } else {
            false
        }
        val verified = if (applied || viaShell) {
            val perSub = runCatching { manager.createForSubscriptionId(subscriptionId) }.getOrNull()
            perSub?.let { readDataEnabled(it, subscriptionId) }
        } else {
            null
        }
        return mapOf(
            "subscriptionId" to subscriptionId,
            "requested" to enabled,
            "applied" to (applied || viaShell),
            "viaApi" to applied,
            "viaShell" to viaShell,
            "observed" to verified,
        )
    }

    private fun setRoamingEnabled(subscriptionId: Int, enabled: Boolean): Map<String, Any?> {
        val manager = telephony() ?: throw IllegalStateException("telephony_unavailable")
        val applied = if (hasModifyPhoneState()) {
            runCatching {
                invokeHiddenResult(
                    manager,
                    "setDataRoamingEnabled",
                    arrayOf<Any?>(subscriptionId, enabled),
                ).invoked
            }.getOrDefault(false)
        } else {
            false
        }
        val verified = if (applied) {
            runCatching { manager.createForSubscriptionId(subscriptionId) }.getOrNull()
                ?.let { readRoamingEnabled(it, subscriptionId) }
        } else {
            null
        }
        return mapOf(
            "subscriptionId" to subscriptionId,
            "requested" to enabled,
            "applied" to applied,
            "viaApi" to applied,
            "viaShell" to false,
            "observed" to verified,
        )
    }

    /**
     * Captures the current data/roaming state for [subscriptionId] and turns both
     * off. The returned snapshot is what the caller persists so a revert can put
     * the phone back exactly as it was found.
     */
    private fun applyLockdown(subscriptionId: Int): Map<String, Any?> {
        val manager = telephony() ?: throw IllegalStateException("telephony_unavailable")
        val perSub = runCatching { manager.createForSubscriptionId(subscriptionId) }.getOrNull()
        val before = mapOf(
            "dataEnabled" to perSub?.let { readDataEnabled(it, subscriptionId) },
            "roamingEnabled" to perSub?.let { readRoamingEnabled(it, subscriptionId) },
        )
        val dataResult = setDataEnabled(subscriptionId, false)
        val roamingResult = setRoamingEnabled(subscriptionId, false)
        val dataApplied = dataResult["applied"] == true
        return mapOf(
            "subscriptionId" to subscriptionId,
            "before" to before,
            "data" to dataResult,
            "roaming" to roamingResult,
            // `enforced` means data is actually off; roaming-off alone does not
            // protect a domestic roaming eSIM whose home network is abroad.
            "enforced" to dataApplied,
        )
    }

    /** Puts the subscription back to a previously captured state. */
    private fun restore(
        subscriptionId: Int,
        dataEnabled: Boolean?,
        roamingEnabled: Boolean?,
    ): Map<String, Any?> {
        val results = mutableMapOf<String, Any?>()
        if (dataEnabled != null) {
            results["data"] = setDataEnabled(subscriptionId, dataEnabled)
        }
        if (roamingEnabled != null) {
            results["roaming"] = setRoamingEnabled(subscriptionId, roamingEnabled)
        }
        results["subscriptionId"] = subscriptionId
        results["restored"] = results["data"]?.let { (it as Map<*, *>)["applied"] == true } ?: true
        return results
    }

    // --- helpers -----------------------------------------------------------

    private fun telephony(): TelephonyManager? = appContext
        ?.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager

    private fun requireSubId(call: MethodCall): Int =
        call.argument<Int>("subscriptionId")
            ?: throw IllegalArgumentException("subscription_id_required")

    private class HiddenResult(val invoked: Boolean, val value: Any?)

    private fun invokeHidden(target: Any, name: String, args: Array<*>): Any? =
        invokeHiddenResult(target, name, args).value

    private fun invokeHiddenResult(target: Any, name: String, args: Array<*>): HiddenResult {
        val methods = target.javaClass.methods.filter { it.name == name }
        for (method in methods) {
            if (method.parameterCount != args.size) continue
            val compatible = method.parameterTypes.indices.all { index ->
                val type = method.parameterTypes[index]
                val arg = args[index]
                when {
                    type == Int::class.javaPrimitiveType || type == Int::class.javaObjectType ->
                        arg is Int
                    type == Boolean::class.javaPrimitiveType || type == Boolean::class.javaObjectType ->
                        arg is Boolean
                    else -> arg != null && type.isInstance(arg)
                }
            }
            if (!compatible) continue
            try {
                method.isAccessible = true
                return HiddenResult(true, method.invoke(target, *args))
            } catch (error: InvocationTargetException) {
                throw rootCause(error)
            }
        }
        return HiddenResult(false, null)
    }

    private fun runShell(command: String): Boolean = runCatching {
        val args = if (command.startsWith("svc ")) {
            listOf("su", "-c", command)
        } else {
            listOf("sh", "-c", command)
        }
        VowifiPlugin.runProcessWithTimeout(
            command = args,
            timeoutSeconds = SHELL_TIMEOUT_SECONDS,
            maxOutputBytes = MAX_SHELL_OUTPUT_BYTES,
        ).first == 0
    }.getOrDefault(false)

    private fun rootCause(error: Throwable): Throwable {
        var current = error
        while (current is InvocationTargetException && current.targetException != null) {
            current = current.targetException
        }
        return current
    }
}

internal object CellularDataGuardianPolicy {
    fun canFallbackToGlobalSvcData(
        targetSubscriptionId: Int,
        defaultDataSubscriptionId: Int,
        enabled: Boolean = false,
    ): Boolean {
        if (targetSubscriptionId < 0) return false
        if (defaultDataSubscriptionId >= 0) {
            return targetSubscriptionId == defaultDataSubscriptionId
        }
        // Immediately after _revert switches back to the home card, the slot is
        // briefly resetting (defaultDataSubscriptionId == -1). Allow restoring
        // global mobile data (`svc data enable`), never blind `svc data disable`.
        return enabled
    }
}
