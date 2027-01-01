package io.github.wangskaa.esimroampilot

import android.Manifest
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import android.provider.Telephony
import android.telephony.SubscriptionManager
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import rikka.shizuku.Shizuku
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Rootless Built-in Physical SIM Slot (`SIM 1` / `SIM 2`) bridge.
 *
 * Combines three 100% rootless tiers automatically:
 * 1. Unprivileged platform & `gsm.sim.*` radio properties (works on every device,
 *    even when a physical SIM slot is powered off in system settings).
 * 2. Shizuku `UserService` ([SimSlotShizukuService], `com.android.shell` UID 2000)
 *    for full ICCID/IMSI/MSISDN inspection and direct in-app slot power toggling.
 * 3. Active `AdbBridge` session ([AdbBridgeHub]) when paired over `esim-hub`.
 */
class PhysicalSimSlotPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object {
        private const val TAG = "PhysicalSimSlotPlugin"
        private const val METHOD_CHANNEL = "ee.nekoko.physical_sim_slot"
        private const val EVENT_CHANNEL = "ee.nekoko.physical_sim_slot/events"
        private const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
        private const val SHIZUKU_REQUEST_CODE = 0x514D
    }

    @Volatile
    private var appContext: Context? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "physical-sim-slot").apply { isDaemon = true }
    }

    @Volatile
    private var shizukuService: ISimSlotShizukuService? = null

    @Volatile
    private var bindLatch: CountDownLatch? = null

    @Volatile
    private var pendingShizukuPermResult: MethodChannel.Result? = null

    private var simReceiverRegistered = false
    private var subListener: SubscriptionManager.OnSubscriptionsChangedListener? = null

    private val serviceArgs by lazy {
        Shizuku.UserServiceArgs(
            ComponentName(BuildConfig.APPLICATION_ID, SimSlotShizukuService::class.java.name),
        )
            .daemon(false)
            .processNameSuffix("simslot")
            .debuggable(BuildConfig.DEBUG)
            .version(BuildConfig.VERSION_CODE)
    }

    private val serviceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            shizukuService = if (binder != null && binder.pingBinder()) {
                ISimSlotShizukuService.Stub.asInterface(binder)
            } else {
                null
            }
            bindLatch?.countDown()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            shizukuService = null
        }
    }

    private val shizukuPermissionListener =
        Shizuku.OnRequestPermissionResultListener { requestCode, grantResult ->
            if (requestCode != SHIZUKU_REQUEST_CODE) return@OnRequestPermissionResultListener
            val granted = grantResult == PackageManager.PERMISSION_GRANTED
            val pending = pendingShizukuPermResult
            pendingShizukuPermResult = null
            if (pending != null) {
                mainHandler.post { pending.success(granted) }
            }
            emitSlotChangedEvent("shizuku_permission")
        }

    private val shizukuBinderReceivedListener = Shizuku.OnBinderReceivedListener {
        emitSlotChangedEvent("shizuku_binder_received")
    }

    private val shizukuBinderDeadListener = Shizuku.OnBinderDeadListener {
        shizukuService = null
        emitSlotChangedEvent("shizuku_binder_dead")
    }

    private val simChangeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            emitSlotChangedEvent(intent?.action ?: "sim_broadcast")
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val ctx = binding.applicationContext
        appContext = ctx
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also {
            it.setStreamHandler(this)
        }
        runCatching { Shizuku.addRequestPermissionResultListener(shizukuPermissionListener) }
        runCatching { Shizuku.addBinderReceivedListener(shizukuBinderReceivedListener) }
        runCatching { Shizuku.addBinderDeadListener(shizukuBinderDeadListener) }
        registerSimListeners(ctx)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val ctx = appContext
        if (ctx != null) {
            unregisterSimListeners(ctx)
        }
        runCatching { Shizuku.removeRequestPermissionResultListener(shizukuPermissionListener) }
        runCatching { Shizuku.removeBinderReceivedListener(shizukuBinderReceivedListener) }
        runCatching { Shizuku.removeBinderDeadListener(shizukuBinderDeadListener) }
        runCatching { Shizuku.unbindUserService(serviceArgs, serviceConnection, true) }
        pendingShizukuPermResult?.let { pending ->
            pendingShizukuPermResult = null
            mainHandler.post { pending.success(false) }
        }
        shizukuService = null
        bindLatch?.countDown()
        bindLatch = null
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        methodChannel = null
        eventChannel = null
        eventSink = null
        appContext = null
        worker.shutdown()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emitSlotChangedEvent(reason: String) {
        val sink = eventSink ?: return
        mainHandler.post {
            runCatching {
                sink.success(mapOf("type" to "slots_changed", "reason" to reason))
            }
        }
    }

    private fun registerSimListeners(ctx: Context) {
        if (!simReceiverRegistered) {
            val filter = IntentFilter().apply {
                addAction("android.intent.action.SIM_STATE_CHANGED")
                addAction("android.telephony.action.SIM_CARD_STATE_CHANGED")
                addAction("android.telephony.action.SIM_APPLICATION_STATE_CHANGED")
                addAction(SubscriptionManager.ACTION_DEFAULT_SUBSCRIPTION_CHANGED)
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    ctx.registerReceiver(simChangeReceiver, filter, Context.RECEIVER_EXPORTED)
                } else {
                    ctx.registerReceiver(simChangeReceiver, filter)
                }
                simReceiverRegistered = true
            }
        }
        runCatching {
            val sm = ctx.getSystemService(SubscriptionManager::class.java)
            if (sm != null && subListener == null) {
                val listener = object : SubscriptionManager.OnSubscriptionsChangedListener() {
                    override fun onSubscriptionsChanged() {
                        emitSlotChangedEvent("subscriptions_changed")
                    }
                }
                sm.addOnSubscriptionsChangedListener(ctx.mainExecutor, listener)
                subListener = listener
            }
        }
    }

    private fun unregisterSimListeners(ctx: Context) {
        if (simReceiverRegistered) {
            runCatching { ctx.unregisterReceiver(simChangeReceiver) }
            simReceiverRegistered = false
        }
        val listener = subListener
        subListener = null
        if (listener != null) {
            runCatching {
                ctx.getSystemService(SubscriptionManager::class.java)
                    ?.removeOnSubscriptionsChangedListener(listener)
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getCapabilities" -> result.success(buildCapabilitiesMap())
            "requestShizukuPermission" -> handleRequestShizukuPermission(result)
            "openShizukuApp" -> result.success(openShizukuApp())
            "openSystemSimSettings" -> result.success(openSystemSimSettings())
            "inspectSlots" -> {
                submitToWorker(result) { inspectSlotsInternal() }
            }
            "setSlotEnabled" -> {
                val slotIndex = (call.argument<Number>("slotIndex")?.toInt()) ?: 0
                val subId = (call.argument<Number>("subscriptionId")?.toInt()) ?: -1
                val enabled = call.argument<Boolean>("enabled") ?: false
                val lockRoaming = call.argument<Boolean>("lockRoamingData") ?: true
                submitToWorker(result) {
                    setSlotEnabledInternal(slotIndex, subId, enabled, lockRoaming)
                }
            }
            "getSlotSms" -> {
                val slotIndex = (call.argument<Number>("slotIndex")?.toInt()) ?: 0
                val subId = (call.argument<Number>("subscriptionId")?.toInt()) ?: -1
                val limit = ((call.argument<Number>("limit")?.toInt()) ?: 20).coerceIn(1, 50)
                submitToWorker(result) {
                    querySlotSmsInternal(slotIndex, subId, limit)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun submitToWorker(
        result: MethodChannel.Result,
        block: () -> Map<String, Any?>,
    ) {
        try {
            worker.execute {
                val payload = try {
                    block()
                } catch (e: Throwable) {
                    Log.w(TAG, "PhysicalSimSlot worker failed", e)
                    mapOf(
                        "ok" to false,
                        "errorCode" to e.javaClass.simpleName,
                        "errorMessage" to (e.message ?: "Physical SIM operation failed"),
                    )
                }
                mainHandler.post { result.success(payload) }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            mainHandler.post {
                result.success(
                    mapOf(
                        "ok" to false,
                        "errorCode" to "NO_CONTEXT",
                        "errorMessage" to "Plugin detached",
                    ),
                )
            }
        }
    }

    private fun isShizukuInstalled(ctx: Context): Boolean = runCatching {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ctx.packageManager.getPackageInfo(
                SHIZUKU_PACKAGE,
                PackageManager.PackageInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            ctx.packageManager.getPackageInfo(SHIZUKU_PACKAGE, 0)
        }
        true
    }.getOrDefault(false)

    private fun isShizukuRunning(): Boolean =
        runCatching { Shizuku.pingBinder() }.getOrDefault(false)

    private fun hasShizukuPermission(): Boolean {
        if (!isShizukuRunning()) return false
        return runCatching {
            !Shizuku.isPreV11() &&
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        }.getOrDefault(false)
    }

    private fun hasRuntimePerm(ctx: Context, perm: String): Boolean =
        ctx.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED

    private fun buildCapabilitiesMap(): Map<String, Any?> {
        val ctx = appContext
        val installed = ctx != null && isShizukuInstalled(ctx)
        val running = isShizukuRunning()
        val granted = hasShizukuPermission()
        val adbConnected = AdbBridgeHub.isConnected()
        return mapOf(
            "shizukuInstalled" to installed,
            "shizukuRunning" to running,
            "shizukuPermissionGranted" to granted,
            "adbBridgeConnected" to adbConnected,
            "canDirectToggle" to ((running && granted) || adbConnected),
            "hasReadPhoneState" to (ctx != null && hasRuntimePerm(ctx, Manifest.permission.READ_PHONE_STATE)),
            "hasReadPhoneNumbers" to (
                ctx != null && (
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        hasRuntimePerm(ctx, Manifest.permission.READ_PHONE_NUMBERS)
                    )
                ),
            "hasReadSms" to (ctx != null && hasRuntimePerm(ctx, Manifest.permission.READ_SMS)),
        )
    }

    private fun handleRequestShizukuPermission(result: MethodChannel.Result) {
        if (!isShizukuRunning()) {
            result.success(false)
            return
        }
        if (hasShizukuPermission()) {
            result.success(true)
            return
        }
        try {
            if (Shizuku.shouldShowRequestPermissionRationale()) {
                // Still trigger standard prompt if user hasn't permanently denied,
                // otherwise return false so UI can offer opening Shizuku app.
            }
            pendingShizukuPermResult?.success(false)
            pendingShizukuPermResult = result
            Shizuku.requestPermission(SHIZUKU_REQUEST_CODE)
        } catch (e: Throwable) {
            Log.w(TAG, "requestShizukuPermission failed", e)
            pendingShizukuPermResult = null
            result.success(false)
        }
    }

    private fun openShizukuApp(): Boolean {
        val ctx = appContext ?: return false
        return runCatching {
            val launch = ctx.packageManager.getLaunchIntentForPackage(SHIZUKU_PACKAGE)
                ?: return false
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            ctx.startActivity(launch)
            true
        }.getOrDefault(false)
    }

    private fun openSystemSimSettings(): Boolean {
        val ctx = appContext ?: return false
        val candidates = listOf(
            // Xiaomi HyperOS / MIUI Dual-SIM Settings
            Intent().setClassName(
                "com.android.phone",
                "com.android.phone.settings.MobileNetworkSettings",
            ),
            Intent("android.settings.SIM_CARD_SETTINGS"),
            Intent(Settings.ACTION_NETWORK_OPERATOR_SETTINGS),
            Intent(Settings.ACTION_DATA_ROAMING_SETTINGS),
            Intent(Settings.ACTION_WIRELESS_SETTINGS),
        )
        for (intent in candidates) {
            val launched = runCatching {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                ctx.startActivity(intent)
                true
            }.getOrDefault(false)
            if (launched) return true
        }
        return false
    }

    private fun connectShizukuService(timeoutMs: Long = 4_000L): ISimSlotShizukuService? {
        if (!hasShizukuPermission()) return null
        shizukuService?.takeIf { it.asBinder().pingBinder() }?.let { return it }

        val latch = synchronized(this) {
            shizukuService?.takeIf { it.asBinder().pingBinder() }?.let { return it }
            if (shizukuService != null) {
                shizukuService = null
                runCatching { Shizuku.unbindUserService(serviceArgs, serviceConnection, false) }
            }
            bindLatch ?: CountDownLatch(1).also { newLatch ->
                bindLatch = newLatch
                try {
                    Shizuku.bindUserService(serviceArgs, serviceConnection)
                } catch (e: Throwable) {
                    Log.w(TAG, "bindUserService failed", e)
                    bindLatch = null
                    newLatch.countDown()
                }
            }
        }
        runCatching { latch.await(timeoutMs, TimeUnit.MILLISECONDS) }
        synchronized(this) {
            if (bindLatch === latch) bindLatch = null
        }
        return shizukuService?.takeIf { it.asBinder().pingBinder() }
    }

    private fun inspectSlotsInternal(): Map<String, Any?> {
        val ctx = appContext ?: return mapOf(
            "ok" to false,
            "errorCode" to "NO_CONTEXT",
            "errorMessage" to "Plugin detached",
            "capabilities" to buildCapabilitiesMap(),
            "slots" to emptyList<Map<String, Any?>>(),
        )
        val caps = buildCapabilitiesMap()

        // 1. Try Shizuku privileged helper when authorized.
        if (hasShizukuPermission()) {
            val raw = runCatching { connectShizukuService()?.inspectSlotsJson() }.getOrNull()
            if (!raw.isNullOrBlank()) {
                val parsed = parseSlotsPayload(raw, caps)
                if (parsed["ok"] == true) return parsed
            }
        }

        // 2. Fallback to active AdbBridge helper when paired.
        if (AdbBridgeHub.isConnected()) {
            val raw = runCatching {
                val binder = AdbBridgeHub.bridge()
                if (binder != null && binder.isBinderAlive) {
                    IAdbBridge.Stub.asInterface(binder).inspectPhysicalSlots()
                } else {
                    null
                }
            }.getOrNull()
            if (!raw.isNullOrBlank()) {
                val parsed = parseSlotsPayload(raw, caps)
                if (parsed["ok"] == true) return parsed
            }
        }

        // 3. Always-available unprivileged platform + gsm.sim.* inspection.
        val unprivRaw = PrivilegedSimSlotHelper.inspectSlotsJson(ctx, "unprivileged")
        return parseSlotsPayload(unprivRaw, caps)
    }

    private fun setSlotEnabledInternal(
        slotIndex: Int,
        subscriptionId: Int,
        enabled: Boolean,
        lockRoamingData: Boolean,
    ): Map<String, Any?> {
        if (hasShizukuPermission()) {
            val raw = runCatching {
                connectShizukuService()?.setSlotEnabledJson(
                    slotIndex,
                    subscriptionId,
                    enabled,
                    lockRoamingData,
                )
            }.getOrNull()
            if (!raw.isNullOrBlank()) {
                return jsonObjectToMap(JSONObject(raw))
            }
        }

        if (AdbBridgeHub.isConnected()) {
            val raw = runCatching {
                val binder = AdbBridgeHub.bridge()
                if (binder != null && binder.isBinderAlive) {
                    IAdbBridge.Stub.asInterface(binder).setPhysicalSlotEnabled(
                        slotIndex,
                        subscriptionId,
                        enabled,
                        lockRoamingData,
                    )
                } else {
                    null
                }
            }.getOrNull()
            if (!raw.isNullOrBlank()) {
                return jsonObjectToMap(JSONObject(raw))
            }
        }

        return mapOf(
            "ok" to false,
            "errorCode" to "SHIZUKU_REQUIRED",
            "errorMessage" to "需要启动并授权 Shizuku（免 Root）才能在应用内直接开关物理卡槽。",
        )
    }

    private fun querySlotSmsInternal(
        slotIndex: Int,
        subscriptionId: Int,
        limit: Int,
    ): Map<String, Any?> {
        val ctx = appContext ?: return mapOf("ok" to false, "errorCode" to "NO_CONTEXT")
        if (!hasRuntimePerm(ctx, Manifest.permission.READ_SMS)) {
            return mapOf(
                "ok" to false,
                "errorCode" to "SMS_PERMISSION_REQUIRED",
                "errorMessage" to "尚未授予短信读取权限（READ_SMS）。",
                "messages" to emptyList<Map<String, Any?>>(),
            )
        }
        return try {
            val list = mutableListOf<Map<String, Any?>>()
            ctx.contentResolver.query(
                Uri.parse("content://sms"),
                null,
                null,
                null,
                "${Telephony.Sms.DATE} DESC",
            )?.use { cursor ->
                val idIdx = cursor.getColumnIndex(Telephony.Sms._ID)
                val addrIdx = cursor.getColumnIndex(Telephony.Sms.ADDRESS)
                val bodyIdx = cursor.getColumnIndex(Telephony.Sms.BODY)
                val dateIdx = cursor.getColumnIndex(Telephony.Sms.DATE)
                val typeIdx = cursor.getColumnIndex(Telephony.Sms.TYPE)
                val subIdIdx = cursor.getColumnIndex("sub_id")
                val simIdIdx = cursor.getColumnIndex("sim_id")
                val slotIdIdx = cursor.getColumnIndex("slot_id")

                while (cursor.moveToNext() && list.size < limit) {
                    val rowSub = when {
                        subIdIdx >= 0 && !cursor.isNull(subIdIdx) -> cursor.getInt(subIdIdx)
                        simIdIdx >= 0 && !cursor.isNull(simIdIdx) -> cursor.getInt(simIdIdx)
                        else -> null
                    }
                    val rowSlot = if (slotIdIdx >= 0 && !cursor.isNull(slotIdIdx)) {
                        cursor.getInt(slotIdIdx)
                    } else {
                        null
                    }
                    val matches = when {
                        subscriptionId > 0 && rowSub != null && rowSub > 0 -> rowSub == subscriptionId
                        rowSlot != null && rowSlot >= 0 -> rowSlot == slotIndex
                        subscriptionId > 0 && rowSub == null -> false
                        else -> false
                    }
                    if (!matches) continue

                    val body = if (bodyIdx >= 0) cursor.getString(bodyIdx) ?: "" else ""
                    if (body.isBlank()) continue
                    list.add(
                        mapOf(
                            "id" to (if (idIdx >= 0) cursor.getLong(idIdx) else 0L),
                            "address" to (if (addrIdx >= 0) cursor.getString(addrIdx) ?: "" else ""),
                            "body" to body,
                            "dateMs" to (if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L),
                            "type" to (if (typeIdx >= 0) cursor.getInt(typeIdx) else 1),
                        ),
                    )
                }
            }
            mapOf(
                "ok" to true,
                "messages" to list,
            )
        } catch (e: Throwable) {
            Log.w(TAG, "querySlotSmsInternal failed", e)
            mapOf(
                "ok" to false,
                "errorCode" to e.javaClass.simpleName,
                "errorMessage" to (e.message ?: "读取系统短信失败"),
                "messages" to emptyList<Map<String, Any?>>(),
            )
        }
    }

    private fun parseSlotsPayload(raw: String, capabilities: Map<String, Any?>): Map<String, Any?> {
        return try {
            val obj = JSONObject(raw)
            val base = jsonObjectToMap(obj).toMutableMap()
            base["capabilities"] = capabilities
            base
        } catch (e: Throwable) {
            mapOf(
                "ok" to false,
                "errorCode" to "INVALID_JSON",
                "errorMessage" to (e.message ?: "Invalid response"),
                "capabilities" to capabilities,
                "slots" to emptyList<Map<String, Any?>>(),
            )
        }
    }

    private fun jsonObjectToMap(obj: JSONObject): Map<String, Any?> {
        val out = LinkedHashMap<String, Any?>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            val v = obj.opt(key)
            out[key] = jsonValueToKotlin(v)
        }
        return out
    }

    private fun jsonArrayToList(arr: JSONArray): List<Any?> {
        val out = ArrayList<Any?>(arr.length())
        for (i in 0 until arr.length()) {
            out.add(jsonValueToKotlin(arr.opt(i)))
        }
        return out
    }

    private fun jsonValueToKotlin(v: Any?): Any? = when (v) {
        null, JSONObject.NULL -> null
        is JSONObject -> jsonObjectToMap(v)
        is JSONArray -> jsonArrayToList(v)
        else -> v
    }
}
