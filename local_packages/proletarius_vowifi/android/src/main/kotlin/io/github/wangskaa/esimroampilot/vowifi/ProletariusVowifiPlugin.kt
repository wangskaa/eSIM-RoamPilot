package io.github.wangskaa.esimroampilot.vowifi

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

private class PendingRequest {
    private val latch = CountDownLatch(1)
    private val lock = Any()
    private var outcome: Result<String>? = null

    fun complete(result: Result<String>) {
        synchronized(lock) {
            if (outcome != null) return
            outcome = result
        }
        latch.countDown()
    }

    @Throws(Exception::class)
    fun await(seconds: Long, timeoutMessage: String): String {
        if (!latch.await(seconds, TimeUnit.SECONDS)) {
            complete(Result.failure(IllegalStateException(timeoutMessage)))
        }
        val res = synchronized(lock) { outcome }
            ?: Result.failure(IllegalStateException("SIM request was cancelled."))
        return res.getOrThrow()
    }
}

private class AndroidVowifiHost(
    private val mainHandler: Handler,
    private val onExchange: (String, (Result<String>) -> Unit) -> Unit,
    private val onStore: (String, (Result<String>) -> Unit) -> Unit,
    private val onEventCallback: (String) -> Unit,
) : MobilecoreHostCallbacks {
    private val cancelled = AtomicBoolean(false)
    private val pendingApdus = ConcurrentHashMap<UUID, PendingRequest>()
    private val pendingStorage = ConcurrentHashMap<UUID, PendingRequest>()

    @Throws(Exception::class)
    override fun exchangeAPDUs(requestJson: String): String {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            throw IllegalStateException("SIM exchange cannot block the UI thread.")
        }
        if (cancelled.get() || pendingApdus.size >= 4) {
            throw IllegalStateException("SIM session cancelled or request limit reached.")
        }
        val token = UUID.randomUUID()
        val req = PendingRequest()
        pendingApdus[token] = req
        try {
            mainHandler.post {
                if (cancelled.get() || !pendingApdus.containsKey(token)) {
                    req.complete(Result.failure(IllegalStateException("SIM session was cancelled.")))
                    return@post
                }
                onExchange(requestJson) { result ->
                    if (pendingApdus.containsKey(token)) {
                        req.complete(result)
                    }
                }
            }
            return req.await(30, "The SIM reader did not answer within 30 seconds.")
        } finally {
            pendingApdus.remove(token)
        }
    }

    @Throws(Exception::class)
    override fun storeSMS(eventJson: String) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            throw IllegalStateException("SMS storage cannot block the UI thread.")
        }
        if (cancelled.get() || pendingStorage.size >= 8) {
            throw IllegalStateException("SMS session cancelled or storage request limit reached.")
        }
        val token = UUID.randomUUID()
        val req = PendingRequest()
        pendingStorage[token] = req
        try {
            mainHandler.post {
                if (cancelled.get() || !pendingStorage.containsKey(token)) {
                    req.complete(Result.failure(IllegalStateException("SMS session was cancelled.")))
                    return@post
                }
                onStore(eventJson) { result ->
                    if (pendingStorage.containsKey(token)) {
                        req.complete(result)
                    }
                }
            }
            req.await(5, "SMS storage did not commit within 5 seconds.")
        } finally {
            pendingStorage.remove(token)
        }
    }

    override fun onEvent(eventJson: String) {
        if (cancelled.get()) return
        mainHandler.post {
            if (!cancelled.get()) {
                onEventCallback(eventJson)
            }
        }
    }

    fun cancel() {
        cancelled.set(true)
        val err = Result.failure<String>(IllegalStateException("SIM session was cancelled."))
        pendingApdus.values.forEach { it.complete(err) }
        pendingApdus.clear()
        pendingStorage.values.forEach { it.complete(err) }
        pendingStorage.clear()
    }
}

private class VowifiRun(
    val generation: Long,
    val cardOnly: Boolean,
    val host: AndroidVowifiHost,
) {
    val recoveryId: UUID = UUID.randomUUID()
    private val lock = Any()
    private var stopped = false
    private var engine: MobilecoreEngineHandle? = null
    private val inFlight = AtomicInteger(0)
    private val drainLock = Object()
    private var playbackActive = false
    private var playbackGeneration = 0L
    private var lastNotificationState: Triple<String, String, Boolean>? = null
    @Volatile
    var bypassVpnBridge: VowifiPhysicalNetworkSocksBridge? = null

    val isCancelled: Boolean
        get() = synchronized(lock) { stopped }

    fun shouldUpdateForegroundNotification(
        title: String,
        subtitle: String,
        inCall: Boolean,
    ): Boolean = synchronized(lock) {
        val next = Triple(title, subtitle, inCall)
        if (lastNotificationState == next) return false
        lastNotificationState = next
        true
    }

    fun syncPlaybackLoop(wanted: Boolean, audio: VowifiAndroidAudio?) {
        val activeEngine: MobilecoreEngineHandle
        val gen: Long
        synchronized(lock) {
            if (stopped || !wanted) {
                if (playbackActive) {
                    playbackActive = false
                    playbackGeneration += 1L
                }
                return
            }
            val handle = engine ?: return
            if (playbackActive) return
            playbackActive = true
            playbackGeneration += 1L
            gen = playbackGeneration
            activeEngine = handle
        }
        Thread({
            while (isPlaybackCurrent(gen)) {
                val frame = activeEngine.readPCM()
                if (frame != null && isPlaybackCurrent(gen)) {
                    audio?.receive(frame)
                }
            }
        }, "vowifi-pcm-playback").apply {
            priority = Thread.MAX_PRIORITY
            isDaemon = true
            start()
        }
    }

    private fun isPlaybackCurrent(expectedGen: Long): Boolean = synchronized(lock) {
        !stopped && playbackActive && playbackGeneration == expectedGen
    }

    fun attach(handle: MobilecoreEngineHandle): Boolean = synchronized(lock) {
        if (stopped) return false
        engine = handle
        true
    }

    fun snapshot(): MobilecoreEngineHandle? = synchronized(lock) { engine }

    fun enterOp() {
        inFlight.incrementAndGet()
    }

    fun leaveOp() {
        if (inFlight.decrementAndGet() <= 0) {
            synchronized(drainLock) { drainLock.notifyAll() }
        }
    }

    fun awaitOps(timeoutMs: Long = 10_000L) {
        val deadline = System.currentTimeMillis() + timeoutMs
        synchronized(drainLock) {
            while (inFlight.get() > 0) {
                val remaining = deadline - System.currentTimeMillis()
                if (remaining <= 0) break
                runCatching { drainLock.wait(remaining) }
            }
        }
    }

    fun cancel() {
        synchronized(lock) {
            stopped = true
            playbackActive = false
            playbackGeneration += 1L
        }
        runCatching { bypassVpnBridge?.close() }
        bypassVpnBridge = null
        host.cancel()
    }
}

/**
 * Android MethodChannel bridge for `proletarius/vowifi`, matching iOS
 * ProletariusVowifiPlugin.swift so Flutter `lib/vowifi/` works identically on Android.
 */
class ProletariusVowifiPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler {
    companion object {
        private const val TAG = "ProletariusVowifi"
        private const val CHANNEL_NAME = "proletarius/vowifi"
        private const val REQ_AUDIO_PERMISSION = 49150
    }

    private lateinit var appContext: Context
    private lateinit var channel: MethodChannel
    private val mainHandler = Handler(Looper.getMainLooper())

    private val controlExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "vowifi-control").apply { isDaemon = true }
    }
    private val callEndingExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "vowifi-call-end").apply { isDaemon = true }
    }
    private val cancelExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "vowifi-cancel").apply { isDaemon = true }
    }

    private val sessionLock = Any()
    @Volatile
    private var detached = false
    private var run: VowifiRun? = null
    private var retiringRun: VowifiRun? = null
    private var stopping = false
    private var pendingCommands = 0
    private val stopWaiters = mutableListOf<MethodChannel.Result>()

    private var cachedStatus: String = JSONObject()
        .put("type", "status")
        .put("phase", "idle")
        .put("registered", false)
        .put("messaging_ready", false)
        .put("call_ready", false)
        .toString()

    private var audio: VowifiAndroidAudio? = null
    // Android keeps the Go IKEv2/SIP engine continuously alive in the background via
    // VoWiFiEngineForegroundService (PARTIAL_WAKE_LOCK + WifiLock). Suppressing
    // unsolicited FOREGROUND REGISTER refreshes avoids SIP 400 disconnects on
    // passive-SIP carriers (e.g. Vodafone UK / VOXI) whenever the user switches
    // back to the app, while real network changes still recover immediately.
    private val recovery = VowifiRecoveryPolicy(
        allowBackgroundNetworkRecovery = true,
        emitForegroundProbe = false,
    )
    private var recoveryScheduledTicket: VowifiRecoveryPolicy.Ticket? = null
    private var recoveryRunnable: Runnable? = null
    private var startedActivityCount = 0
    private var lifecycleRegistered = false
    private val activityLifecycleCallbacks = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
        override fun onActivityStarted(activity: Activity) {
            mainHandler.post {
                if (detached) return@post
                val wasBackground = startedActivityCount == 0
                startedActivityCount += 1
                if (wasBackground) {
                    recovery.enteredForeground()
                    scheduleRecovery()
                }
            }
        }
        override fun onActivityResumed(activity: Activity) {}
        override fun onActivityPaused(activity: Activity) {}
        override fun onActivityStopped(activity: Activity) {
            mainHandler.post {
                if (detached) return@post
                startedActivityCount = (startedActivityCount - 1).coerceAtLeast(0)
                if (startedActivityCount == 0) {
                    recovery.enteredBackground()
                }
            }
        }
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
        override fun onActivityDestroyed(activity: Activity) {}
    }

    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var lastNetworkHandle: Long? = null
    private var lastPhysicalNetworkHandle: Long? = null
    private var sawNetworkLoss: Boolean = false
    private var sawPhysicalNetworkLoss: Boolean = false
    private var probeNotVpnBridge: VowifiPhysicalNetworkSocksBridge? = null
    private var probeNotVpnExpiryRunnable: Runnable? = null

    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingDialAfterPermission: Pair<JSONObject, MethodChannel.Result>? = null

    private val permissionListener = PluginRegistry.RequestPermissionsResultListener { code, _, results ->
        if (code != REQ_AUDIO_PERMISSION) return@RequestPermissionsResultListener false
        val pending = pendingDialAfterPermission
        pendingDialAfterPermission = null
        val granted = results.isNotEmpty() && results[0] == PackageManager.PERMISSION_GRANTED
        if (pending != null) {
            if (granted) {
                executeCommand(pending.first, pending.second)
            } else {
                pending.second.error(
                    "VOWIFI_ERROR",
                    "Microphone permission is required to make a VoWiFi call.",
                    null,
                )
            }
        }
        true
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        detached = false
        (appContext as? Application)?.let { app ->
            if (!lifecycleRegistered) {
                app.registerActivityLifecycleCallbacks(activityLifecycleCallbacks)
                lifecycleRegistered = true
            }
        }
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME)
        channel.setMethodCallHandler(this)
        audio = VowifiAndroidAudio(appContext) { err ->
            mainHandler.post {
                emit(
                    JSONObject()
                        .put("type", "native_error")
                        .put("source", "audio")
                        .put("error", err.message ?: "VoWiFi audio error"),
                )
            }
        }
        VowifiTelecomManager.setActionListener(object : VowifiTelecomManager.ActionListener {
            override fun onSystemCallAction(action: String) {
                val activeRun = currentRun() ?: return
                val engine = activeRun.snapshot() ?: return
                val exec = if (action == "hangup" || action == "reject") callEndingExecutor else controlExecutor
                safeExecute(exec) {
                    runCatching {
                        val payload = JSONObject()
                            .put("action", action)
                            .put("generation", activeRun.generation)
                            .toString()
                        engine.command(payload)
                    }
                }
            }

            override fun onSystemAudioHint(muted: Boolean, speaker: Boolean) {
                runCatching { audio?.setMuted(muted) }
                runCatching { audio?.setSpeaker(speaker) }
            }

            override fun onSystemDtmf(digit: String) {
                if (digit.isEmpty()) return
                val activeRun = currentRun() ?: return
                val engine = activeRun.snapshot() ?: return
                safeExecute(controlExecutor) {
                    runCatching {
                        val payload = JSONObject()
                            .put("action", "dtmf")
                            .put("digit", digit)
                            .put("generation", activeRun.generation)
                            .toString()
                        engine.command(payload)
                    }
                }
            }
        })
        VoWiFiEngineForegroundService.setUserActionHandler { action ->
            mainHandler.post {
                if (detached) return@post
                when (action) {
                    "disconnect" -> stopSession("stopped", null)
                    "answer", "reject", "hangup" -> {
                        val activeRun = currentRun() ?: return@post
                        val engine = activeRun.snapshot() ?: return@post
                        if (action == "answer") {
                            audio?.setMuted(false)
                            val hasMic = ContextCompat.checkSelfPermission(
                                appContext,
                                Manifest.permission.RECORD_AUDIO,
                            ) == PackageManager.PERMISSION_GRANTED
                            if (!hasMic) {
                                appContext.packageManager
                                    .getLaunchIntentForPackage(appContext.packageName)
                                    ?.apply {
                                        addFlags(
                                            android.content.Intent.FLAG_ACTIVITY_NEW_TASK or
                                                android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP,
                                        )
                                    }
                                    ?.let { runCatching { appContext.startActivity(it) } }
                                return@post
                            }
                        }
                        val exec = if (action == "hangup" || action == "reject") callEndingExecutor else controlExecutor
                        safeExecute(exec) {
                            runCatching {
                                val payload = JSONObject()
                                    .put("action", action)
                                    .put("generation", activeRun.generation)
                                    .toString()
                                engine.command(payload)
                            }
                        }
                    }
                }
            }
        }
        VoWiFiKeepaliveAlarm.setInProcessPulseHook {
            val activeRun = currentRun()
            val cachedObj = parseJsonObject(cachedStatus)
            val isDeadTerminal = cachedObj?.optString("phase") == "failed" &&
                cachedObj.optBoolean("terminal", false) &&
                !cachedObj.optBoolean("retrying", false)
            if (activeRun != null && !activeRun.cardOnly && !activeRun.isCancelled && !isDeadTerminal) {
                mainHandler.post {
                    if (detached || !isCurrentRun(activeRun)) return@post
                    probePhysicalNetworkShiftOnPulse(activeRun)
                }
                val engine = activeRun.snapshot()
                if (engine != null) {
                    activeRun.enterOp()
                    safeExecute(
                        controlExecutor,
                        onRejected = { activeRun.leaveOp() },
                    ) {
                        try {
                            val snapshot = engine.status()
                            mainHandler.post {
                                if (!isCurrentRun(activeRun)) return@post
                                val obj = parseJsonObject(snapshot) ?: return@post
                                enrichAndCacheStatus(obj)
                                handleStatusSideEffects(obj)
                            }
                        } catch (_: Throwable) {
                        } finally {
                            activeRun.leaveOp()
                        }
                    }
                }
                true
            } else if (VoWiFiAutoRestorePrefs.isDesiredOnline(appContext)) {
                mainHandler.post {
                    if (!detached) {
                        channel.invokeMethod("autoRestoreTick", null)
                    }
                }
                true
            } else {
                false
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detached = true
        clearPendingDialPermission("VoWiFi plugin detached.")
        if (lifecycleRegistered) {
            (appContext as? Application)?.unregisterActivityLifecycleCallbacks(activityLifecycleCallbacks)
            lifecycleRegistered = false
        }
        VoWiFiKeepaliveAlarm.setInProcessPulseHook(null)
        VoWiFiEngineForegroundService.setUserActionHandler(null)
        VowifiTelecomManager.setActionListener(null)
        VowifiTelecomManager.clearActiveCall()
        unregisterNetworkMonitor()
        closeProbeNotVpnBridge()
        recoveryRunnable?.let { mainHandler.removeCallbacks(it) }
        stopSession("stopped", null)
        channel.setMethodCallHandler(null)
        controlExecutor.shutdown()
        callEndingExecutor.shutdown()
        cancelExecutor.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(permissionListener)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activityBinding?.removeRequestPermissionsResultListener(permissionListener)
        activityBinding = null
        activity = null
        clearPendingDialPermission("Activity changed while waiting for microphone permission.")
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(permissionListener)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeRequestPermissionsResultListener(permissionListener)
        activityBinding = null
        activity = null
        clearPendingDialPermission("Activity closed while waiting for microphone permission.")
    }

    private fun clearPendingDialPermission(message: String) {
        val pending = pendingDialAfterPermission ?: return
        pendingDialAfterPermission = null
        mainHandler.post {
            runCatching { pending.second.error("VOWIFI_ERROR", message, null) }
        }
    }

    private fun safeExecute(
        executor: java.util.concurrent.ExecutorService,
        onRejected: (() -> Unit)? = null,
        task: () -> Unit,
    ) {
        try {
            executor.execute(task)
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            onRejected?.invoke()
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "reduceTransparency" -> result.success(false)
            "probeNotVpn" -> {
                val info = AndroidNotVpnDatagramTransport.inspectEnvironment(appContext)
                result.success(JSONObject(info).toString())
            }
            "startNotVpnProbe" -> {
                val info = HashMap(AndroidNotVpnDatagramTransport.inspectEnvironment(appContext))
                if (info["physical_ready"] == true) {
                    closeProbeNotVpnBridge()
                    try {
                        val bridge = VowifiPhysicalNetworkSocksBridge.startAndroidNotVpn(appContext)
                        probeNotVpnBridge = bridge
                        info["proxy"] = bridge.proxyAddress
                        val expiry = Runnable { closeProbeNotVpnBridge() }
                        probeNotVpnExpiryRunnable = expiry
                        mainHandler.postDelayed(expiry, 15_000L)
                    } catch (e: Throwable) {
                        info["probe_error"] = e.message ?: "NOT_VPN bridge unavailable"
                    }
                }
                result.success(JSONObject(info).toString())
            }
            "stopNotVpnProbe" -> {
                closeProbeNotVpnBridge()
                result.success("{}")
            }
            "status" -> refreshStatus(result)
            "stop" -> {
                val payload = (call.arguments as? String)?.let(::parseJsonObject)
                if (payload?.optBoolean("disarm_auto_restore", false) == true) {
                    VoWiFiAutoRestorePrefs.disarm(appContext)
                }
                stopSession("stopped", result)
            }
            "notifySms" -> {
                val json = call.arguments as? String
                val payload = json?.let(::parseJsonObject)
                if (payload != null) {
                    VoWiFiEngineForegroundService.showIncomingSmsNotification(
                        context = appContext,
                        messageId = payload.optInt("message_id", 1),
                        sender = payload.optString("sender", ""),
                        content = payload.optString("content", ""),
                        otpCode = payload.optString("otp_code", "").takeIf { it.isNotBlank() },
                    )
                }
                result.success("{}")
            }
            "start" -> {
                val json = call.arguments as? String
                val config = json?.let(::parseJsonObject)
                if (json == null || config == null) {
                    result.error("VOWIFI_ERROR", "start requires a JSON object string.", null)
                    return
                }
                startSession(json, config, result)
            }
            "command" -> {
                val json = call.arguments as? String
                val command = json?.let(::parseJsonObject)
                val action = command?.optString("action", "") ?: ""
                if (command == null || action.isEmpty()) {
                    result.error("VOWIFI_ERROR", "command requires a JSON action object string.", null)
                    return
                }
                if (action == "readCard" && currentRun() == null) {
                    readCard(command, result)
                    return
                }
                if (!command.has("generation")) {
                    currentRun()?.let { command.put("generation", it.generation) }
                }
                when (action) {
                    "speaker" -> {
                        audio?.setSpeaker(command.optBoolean("enabled", false))
                        result.success("{}")
                    }
                    "mute" -> {
                        audio?.setMuted(command.optBoolean("enabled", false))
                        result.success("{}")
                    }
                    "dial" -> handleDial(command, result)
                    "answer" -> handleAnswer(command, result)
                    else -> executeCommand(command, result)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handleDial(command: JSONObject, result: MethodChannel.Result) {
        val current = currentRun()
        if (current == null || current.cardOnly || current.isCancelled) {
            result.error("VOWIFI_ERROR", "Connect VoWiFi before calling.", null)
            return
        }
        val peer = command.optString("peer", "")
        val validationError = VowifiEmergencyGuard.validateDialTarget(peer)
        if (validationError != null) {
            result.error("VOWIFI_ERROR", validationError, null)
            return
        }
        audio?.setMuted(false)
        val hasMic = ContextCompat.checkSelfPermission(
            appContext,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasMic) {
            val act = activity
            if (act != null && pendingDialAfterPermission == null) {
                pendingDialAfterPermission = command to result
                ActivityCompat.requestPermissions(
                    act,
                    arrayOf(Manifest.permission.RECORD_AUDIO),
                    REQ_AUDIO_PERMISSION,
                )
            } else {
                result.error(
                    "VOWIFI_ERROR",
                    "Microphone permission is required to make a VoWiFi call.",
                    null,
                )
            }
            return
        }
        executeCommand(command, result)
    }

    private fun handleAnswer(command: JSONObject, result: MethodChannel.Result) {
        val current = currentRun()
        if (current == null || current.cardOnly || current.isCancelled) {
            result.error("VOWIFI_ERROR", "VoWiFi is not connected.", null)
            return
        }
        audio?.setMuted(false)
        val hasMic = ContextCompat.checkSelfPermission(
            appContext,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasMic) {
            val act = activity
            if (act != null && pendingDialAfterPermission == null) {
                pendingDialAfterPermission = command to result
                ActivityCompat.requestPermissions(
                    act,
                    arrayOf(Manifest.permission.RECORD_AUDIO),
                    REQ_AUDIO_PERMISSION,
                )
                return
            }
            result.error(
                "VOWIFI_ERROR",
                "Microphone permission is required to answer a VoWiFi call.",
                null,
            )
            return
        }
        executeCommand(command, result)
    }

    private fun currentRun(): VowifiRun? = synchronized(sessionLock) { run }

    private fun setRun(value: VowifiRun?) {
        synchronized(sessionLock) { run = value }
    }

    private fun isCurrentRun(expected: VowifiRun): Boolean = synchronized(sessionLock) {
        !detached && run === expected && !expected.isCancelled
    }

    private fun makeRun(generation: Long, cardOnly: Boolean): VowifiRun {
        lateinit var created: VowifiRun
        val host = AndroidVowifiHost(
            mainHandler = mainHandler,
            onExchange = { requestJson, reply ->
                if (!isCurrentRun(created)) {
                    reply(Result.failure(IllegalStateException("SIM session changed.")))
                    return@AndroidVowifiHost
                }
                val parsed = parseJsonObject(requestJson)
                if (parsed == null || parsed.optLong("generation", -1L) != created.generation) {
                    reply(Result.failure(IllegalStateException("SIM reader generation changed.")))
                    return@AndroidVowifiHost
                }
                channel.invokeMethod("exchangeAPDUs", requestJson, object : MethodChannel.Result {
                    override fun success(res: Any?) {
                        if (res is String) {
                            reply(Result.success(res))
                        } else {
                            reply(Result.failure(IllegalStateException("The SIM bridge returned an invalid reply.")))
                        }
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        reply(Result.failure(IllegalStateException(message ?: code)))
                    }

                    override fun notImplemented() {
                        reply(Result.failure(IllegalStateException("SIM bridge handler unavailable.")))
                    }
                })
            },
            onStore = { eventJson, reply ->
                if (!isCurrentRun(created)) {
                    reply(Result.failure(IllegalStateException("SMS session changed.")))
                    return@AndroidVowifiHost
                }
                val parsed = parseJsonObject(eventJson)
                if (parsed == null || parsed.optLong("generation", -1L) != created.generation) {
                    reply(Result.failure(IllegalStateException("SMS session changed.")))
                    return@AndroidVowifiHost
                }
                channel.invokeMethod("storeSMS", eventJson, object : MethodChannel.Result {
                    override fun success(res: Any?) {
                        if (res == true) {
                            reply(Result.success("{}"))
                        } else {
                            reply(Result.failure(IllegalStateException("SMS was not confirmed saved.")))
                        }
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        reply(Result.failure(IllegalStateException(message ?: code)))
                    }

                    override fun notImplemented() {
                        reply(Result.failure(IllegalStateException("SMS storage handler unavailable.")))
                    }
                })
            },
            onEventCallback = { eventJson ->
                if (!isCurrentRun(created)) return@AndroidVowifiHost
                val event = parseJsonObject(eventJson) ?: return@AndroidVowifiHost
                if (event.optString("type") == "status") {
                    enrichAndCacheStatus(event)
                    handleStatusSideEffects(event)
                }
                if (!isCurrentRun(created)) return@AndroidVowifiHost
                channel.invokeMethod("event", event.toString())
            },
        )
        created = VowifiRun(generation = generation, cardOnly = cardOnly, host = host)
        setRun(created)
        recovery.begin(created.recoveryId, cardOnly)
        scheduleRecovery()
        return created
    }

    private fun enrichAndCacheStatus(status: JSONObject) {
        val audioState = audio?.controlState()
        if (audioState != null) {
            status.put("audio", JSONObject(audioState))
        }
        cachedStatus = status.toString()
    }

    private fun handleStatusSideEffects(status: JSONObject) {
        val phase = status.optString("phase", "idle")
        val callObj = status.optJSONObject("call")
        val callState = callObj?.optString("state", "idle") ?: "idle"
        val callDirection = callObj?.optString("direction", "") ?: ""
        val mediaReady = callObj?.optBoolean("media_ready", false) ?: false

        if (phase == "failed" || phase == "stopped") {
            currentRun()?.syncPlaybackLoop(false, audio)
            audio?.setMediaReady(false)
            VowifiTelecomManager.clearActiveCall()
            VoWiFiEngineForegroundService.clearIncomingCallNotification(appContext)
            if (phase == "stopped") {
                unregisterNetworkMonitor()
                VoWiFiEngineForegroundService.stop(
                    appContext,
                    cancelKeepaliveAlarm = !VoWiFiAutoRestorePrefs.isDesiredOnline(appContext),
                )
                return
            }
            val retrying = status.optBoolean("retrying", false)
            val terminal = status.optBoolean("terminal", false)
            val errText = status.optString("error", "")
            val failureCode = status.optJSONObject("ike_auth_diagnostic")
                ?.optString("failure_code", "")
            if (retrying && !terminal) {
                val retryTitle = "SimPilot · Wi-Fi 通话重连中"
                val retrySubtitle = "连接中断，正在后台自动恢复…"
                if (currentRun()?.shouldUpdateForegroundNotification(retryTitle, retrySubtitle, false) != false) {
                    VoWiFiEngineForegroundService.startOrUpdate(
                        appContext,
                        title = retryTitle,
                        text = retrySubtitle,
                        inCall = false,
                        action = VoWiFiEngineForegroundService.ACTION_UPDATE,
                    )
                }
                return
            }
            if (terminal || !retrying) {
                val hardFailure = VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(errText, failureCode)
                val wasDesired = VoWiFiAutoRestorePrefs.isDesiredOnline(appContext)
                if (hardFailure) {
                    VoWiFiAutoRestorePrefs.disarm(appContext)
                    if (wasDesired) {
                        VoWiFiEngineForegroundService.showTerminalCircuitBreakerNotification(
                            appContext,
                            errText,
                        )
                    }
                }
                val keepAlarmForTransientBootRetry = wasDesired && !hardFailure
                unregisterNetworkMonitor()
                VoWiFiEngineForegroundService.stop(
                    appContext,
                    cancelKeepaliveAlarm = !keepAlarmForTransientBootRetry,
                )
                if (keepAlarmForTransientBootRetry) {
                    VoWiFiKeepaliveAlarm.scheduleHeartbeat(appContext)
                }
            }
            return
        }

        val activeAudioState = callState in setOf("early", "connecting", "active")
        val playReady = mediaReady && activeAudioState
        audio?.setMediaReady(playReady)
        currentRun()?.syncPlaybackLoop(playReady, audio)
        VowifiTelecomManager.syncCallState(
            context = appContext,
            direction = callDirection,
            state = callState,
            peer = callObj?.optString("peer", "") ?: "",
        )

        val incoming = callDirection == "incoming" && callState in setOf("incoming", "ringing")
        if (incoming) {
            VoWiFiEngineForegroundService.showIncomingCallNotification(
                appContext,
                callObj?.optString("peer", "") ?: "",
            )
        } else {
            VoWiFiEngineForegroundService.clearIncomingCallNotification(appContext)
        }

        val carrier = status.optString("carrier", "")
        val registered = status.optBoolean("registered", false)
        val inCall = callState in setOf("incoming", "ringing", "dialing", "calling", "early", "active", "connecting", "outgoing")
        val callStateZh = when (callState) {
            "incoming", "ringing" -> "振铃中"
            "dialing", "calling", "outgoing", "connecting", "early" -> "呼叫中"
            "active" -> "通话中"
            "ending" -> "正在挂断"
            else -> callState
        }
        val phaseZh = when (phase) {
            "sim", "reading_sim" -> "读取卡片"
            "epdg", "ike", "authenticating", "tunnel" -> "建立加密隧道"
            "ims", "registering" -> "注册 IMS"
            "reconnecting", "checking" -> "检查连接"
            "starting", "connecting" -> "初始化"
            "idle" -> "准备就绪"
            else -> phase
        }
        val title = when {
            inCall -> "SimPilot · Wi-Fi 通话 ($callStateZh)"
            registered -> "SimPilot · Wi-Fi 通话已就绪"
            else -> "SimPilot · Wi-Fi 通话连接中 ($phaseZh)"
        }
        val subtitle = when {
            inCall -> callObj?.optString("peer", "")?.ifBlank { "语音通话进行中" } ?: "语音通话进行中"
            carrier.isNotBlank() -> "$carrier · 短信与语音在线"
            else -> "IMS 会话后台保持在线"
        }
        if (currentRun()?.shouldUpdateForegroundNotification(title, subtitle, inCall) != false) {
            VoWiFiEngineForegroundService.startOrUpdate(
                appContext,
                title = title,
                text = subtitle,
                inCall = inCall,
                action = VoWiFiEngineForegroundService.ACTION_UPDATE,
            )
        }
    }

    private fun refreshStatus(result: MethodChannel.Result) {
        val current = currentRun()
        val engine = current?.snapshot()
        if (current == null || current.isCancelled || engine == null) {
            result.success(cachedStatus)
            return
        }
        current.enterOp()
        safeExecute(
            controlExecutor,
            onRejected = {
                current.leaveOp()
                mainHandler.post { result.success(cachedStatus) }
            },
        ) {
            try {
                val snapshot = engine.status()
                mainHandler.post {
                    if (!isCurrentRun(current)) {
                        result.success(cachedStatus)
                        return@post
                    }
                    val obj = parseJsonObject(snapshot) ?: JSONObject()
                    enrichAndCacheStatus(obj)
                    result.success(cachedStatus)
                }
            } catch (_: Throwable) {
                mainHandler.post { result.success(cachedStatus) }
            } finally {
                current.leaveOp()
            }
        }
    }

    private fun startSession(json: String, config: JSONObject, result: MethodChannel.Result) {
        if (currentRun() != null || retiringRun != null || stopping) {
            result.error("VOWIFI_ERROR", "Stop the current VoWiFi session before connecting.", null)
            return
        }
        val generation = config.optLong("generation", 0L)
        ensureNetworkMonitorRegistered()
        val current = makeRun(generation, cardOnly = false)
        VoWiFiEngineForegroundService.startOrUpdate(
            appContext,
            title = "SimPilot · Wi-Fi 通话连接中",
            text = "正在读取 SIM 并建立 IKEv2 加密隧道…",
            action = VoWiFiEngineForegroundService.ACTION_START,
        )
        emitStatus("sim", generation)
        current.enterOp()
        safeExecute(
            controlExecutor,
            onRejected = {
                current.cancel()
                current.leaveOp()
                mainHandler.post {
                    if (currentRun() === current) {
                        recovery.stop()
                        setRun(null)
                        unregisterNetworkMonitor()
                        VoWiFiEngineForegroundService.stop(appContext)
                    }
                    result.error("VOWIFI_ERROR", "VoWiFi plugin detached.", null)
                }
            },
        ) {
            try {
                var effectiveJson = json
                val wantsBypassVpn = config.optBoolean("bypass_vpn", true) &&
                    config.optString("proxy", "").isBlank()
                if (wantsBypassVpn) {
                    val env = AndroidNotVpnDatagramTransport.inspectEnvironment(appContext)
                    // Always bind to the underlying NOT_VPN physical network when
                    // bypass_vpn is enabled (even if VPN is currently OFF at start
                    // time) so turning a TUN VPN ON or OFF mid-session never hijacks
                    // UDP 500/4500 packets or drops the live VoWiFi tunnel.
                    if (env["physical_ready"] == true) {
                        val bridge = VowifiPhysicalNetworkSocksBridge.startAndroidNotVpn(appContext)
                        current.bypassVpnBridge = bridge
                        val patched = JSONObject(json)
                        patched.put("proxy", bridge.proxyAddress)
                        effectiveJson = patched.toString()
                    }
                }
                val engine = MobilecoreEngineHandle.create(current.host)
                if (!current.attach(engine)) {
                    runCatching { engine.stop() }
                    throw IllegalStateException("Connection cancelled.")
                }
                engine.start(effectiveJson)
                if (current.isCancelled) {
                    throw IllegalStateException("Connection cancelled.")
                }
                val initialStatus = engine.status()
                mainHandler.post {
                    if (!isCurrentRun(current)) {
                        result.error("VOWIFI_ERROR", "Connection cancelled.", null)
                        return@post
                    }
                    audio?.attach { frame ->
                        if (!current.isCancelled) {
                            engine.writePCM(frame)
                        }
                    }
                    recovery.started(current.recoveryId)
                    scheduleRecovery()
                    val obj = parseJsonObject(initialStatus) ?: JSONObject()
                    enrichAndCacheStatus(obj)
                    handleStatusSideEffects(obj)
                    result.success(cachedStatus)
                }
            } catch (e: Throwable) {
                current.cancel()
                runCatching { current.snapshot()?.stop() }
                mainHandler.post {
                    if (currentRun() === current) {
                        recovery.stop()
                        scheduleRecovery()
                        setRun(null)
                        unregisterNetworkMonitor()
                        VoWiFiEngineForegroundService.stop(appContext)
                        emitStatus("failed", generation, e.message ?: "VoWiFi start failed")
                    }
                    result.error("VOWIFI_ERROR", e.message ?: "VoWiFi start failed", null)
                }
            } finally {
                current.leaveOp()
            }
        }
    }

    private fun readCard(command: JSONObject, result: MethodChannel.Result) {
        if (stopping || retiringRun != null) {
            result.error("VOWIFI_ERROR", "VoWiFi teardown must finish before reading the SIM.", null)
            return
        }
        val generation = command.optLong("generation", 0L)
        val current = makeRun(generation, cardOnly = true)
        current.enterOp()
        safeExecute(
            controlExecutor,
            onRejected = {
                current.cancel()
                current.leaveOp()
                mainHandler.post {
                    if (currentRun() === current) setRun(null)
                    result.error("VOWIFI_ERROR", "VoWiFi plugin detached.", null)
                }
            },
        ) {
            val outcome: Result<String> = try {
                val engine = MobilecoreEngineHandle.create(current.host)
                if (!current.attach(engine)) {
                    runCatching { engine.stop() }
                    throw IllegalStateException("SIM session was cancelled.")
                }
                Result.success(engine.command(command.toString()))
            } catch (e: Throwable) {
                Result.failure(e)
            } finally {
                current.cancel()
                runCatching { current.snapshot()?.stop() }
                current.leaveOp()
            }
            mainHandler.post {
                if (currentRun() !== current) {
                    result.error("VOWIFI_ERROR", "SIM session changed.", null)
                    return@post
                }
                setRun(null)
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("VOWIFI_ERROR", it.message ?: "readCard failed", null) },
                )
            }
        }
    }

    private fun executeCommand(command: JSONObject, result: MethodChannel.Result) {
        val current = currentRun()
        if (current == null || current.isCancelled) {
            result.error("VOWIFI_ERROR", "VoWiFi is not connected.", null)
            return
        }
        if (pendingCommands >= 8) {
            result.error("VOWIFI_ERROR", "Too many pending VoWiFi actions.", null)
            return
        }
        pendingCommands += 1
        if (!command.has("generation")) {
            command.put("generation", current.generation)
        }
        val action = command.optString("action", "")
        val executor = if (action == "hangup" || action == "reject") callEndingExecutor else controlExecutor
        val payload = command.toString()
        current.enterOp()
        safeExecute(
            executor,
            onRejected = {
                current.leaveOp()
                mainHandler.post {
                    pendingCommands = (pendingCommands - 1).coerceAtLeast(0)
                    result.error("VOWIFI_ERROR", "VoWiFi plugin detached.", null)
                }
            },
        ) {
            val outcome: Result<String> = try {
                val engine = current.snapshot()
                if (current.isCancelled || engine == null) {
                    throw IllegalStateException("VoWiFi session was cancelled.")
                }
                Result.success(engine.command(payload))
            } catch (e: Throwable) {
                Result.failure(e)
            } finally {
                current.leaveOp()
            }
            mainHandler.post {
                pendingCommands = (pendingCommands - 1).coerceAtLeast(0)
                if (!isCurrentRun(current)) {
                    result.error("VOWIFI_ERROR", "VoWiFi session changed.", null)
                    return@post
                }
                outcome.fold(
                    onSuccess = { result.success(it) },
                    onFailure = { result.error("VOWIFI_ERROR", it.message ?: "VoWiFi command failed", null) },
                )
            }
        }
    }

    private fun stopSession(phase: String, result: MethodChannel.Result?) {
        recovery.stop()
        scheduleRecovery()
        if (result != null) stopWaiters.add(result)
        if (stopping) return

        val current = currentRun() ?: retiringRun
        setRun(null)
        retiringRun = current
        stopping = current != null
        current?.cancel()
        audio?.stop()
        unregisterNetworkMonitor()
        VoWiFiEngineForegroundService.stop(
            appContext,
            cancelKeepaliveAlarm = !VoWiFiAutoRestorePrefs.isDesiredOnline(appContext),
        )
        emitStatus(phase, current?.generation ?: 0L)

        if (current == null) {
            val waiters = stopWaiters.toList()
            stopWaiters.clear()
            waiters.forEach { it.success(cachedStatus) }
            return
        }

        safeExecute(
            cancelExecutor,
            onRejected = {
                mainHandler.post {
                    stopping = false
                    retiringRun = null
                    val waiters = stopWaiters.toList()
                    stopWaiters.clear()
                    waiters.forEach { it.success(cachedStatus) }
                }
            },
        ) {
            runCatching { current.snapshot()?.stop() }
            current.awaitOps(10_000L)
            var failure: Throwable? = null
            try {
                current.snapshot()?.stop()
            } catch (e: Throwable) {
                failure = e
            }
            mainHandler.post {
                stopping = false
                if (failure == null) retiringRun = null
                if (failure != null) {
                    emit(
                        JSONObject()
                            .put("type", "native_error")
                            .put("source", "stop")
                            .put("generation", current.generation)
                            .put("error", failure.message ?: "VoWiFi stop failed"),
                    )
                }
                val waiters = stopWaiters.toList()
                stopWaiters.clear()
                for (waiter in waiters) {
                    if (failure != null) {
                        waiter.error("VOWIFI_ERROR", failure.message ?: "VoWiFi stop failed", null)
                    } else {
                        waiter.success(cachedStatus)
                    }
                }
            }
        }
    }

    private fun emitStatus(phase: String, generation: Long, error: String? = null) {
        val status = JSONObject()
            .put("type", "status")
            .put("phase", phase)
            .put("generation", generation)
            .put("registered", false)
            .put("messaging_ready", false)
            .put("call_ready", false)
            .put("call", JSONObject().put("state", "idle").put("media_ready", false))
        if (error != null) status.put("error", error)
        enrichAndCacheStatus(status)
        emit(status)
    }

    private fun emit(payload: JSONObject) {
        if (detached) return
        if (!payload.has("generation")) {
            payload.put("generation", currentRun()?.generation ?: 0L)
        }
        channel.invokeMethod("event", payload.toString())
    }

    private fun closeProbeNotVpnBridge() {
        probeNotVpnExpiryRunnable?.let { mainHandler.removeCallbacks(it) }
        probeNotVpnExpiryRunnable = null
        runCatching { probeNotVpnBridge?.close() }
        probeNotVpnBridge = null
    }

    private fun ensureNetworkMonitorRegistered() {
        if (networkCallback != null) return
        val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return
        connectivityManager = cm
        sawNetworkLoss = false
        sawPhysicalNetworkLoss = false
        val initialHandle = runCatching { cm.activeNetwork?.networkHandle }.getOrNull()
        val initialPhysHandle = runCatching {
            AndroidNotVpnDatagramTransport.selectBestPhysicalNetwork(cm)?.networkHandle
        }.getOrNull()
        lastNetworkHandle = initialHandle
        lastPhysicalNetworkHandle = initialPhysHandle
        if (initialHandle != null || initialPhysHandle != null) {
            recovery.pathUpdated(changed = false)
        }
        val evaluatePhysicalNetworkShift = {
            val nextPhys = runCatching {
                AndroidNotVpnDatagramTransport.selectBestPhysicalNetwork(cm)?.networkHandle
            }.getOrNull()
            val prevPhys = lastPhysicalNetworkHandle
            if (nextPhys == null) {
                if (prevPhys != null) {
                    sawPhysicalNetworkLoss = true
                }
            } else if ((prevPhys != null && nextPhys != prevPhys) || sawPhysicalNetworkLoss) {
                lastPhysicalNetworkHandle = nextPhys
                sawPhysicalNetworkLoss = false
                currentRun()?.bypassVpnBridge?.resetActiveSessions()
                recovery.pathUpdated(changed = true)
                scheduleRecovery()
            } else if (prevPhys == null) {
                lastPhysicalNetworkHandle = nextPhys
            }
        }
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val handle = network.networkHandle
                mainHandler.post {
                    if (detached) return@post
                    val prev = lastNetworkHandle
                    val nextPhys = runCatching {
                        AndroidNotVpnDatagramTransport.selectBestPhysicalNetwork(cm)?.networkHandle
                    }.getOrNull()
                    val prevPhys = lastPhysicalNetworkHandle
                    val physChanged = nextPhys != null &&
                        ((prevPhys != null && nextPhys != prevPhys) || sawPhysicalNetworkLoss)
                    val pinnedToPhysical = currentRun()?.bypassVpnBridge != null
                    val changed = if (pinnedToPhysical) {
                        physChanged
                    } else {
                        (prev != null && prev != handle) || sawNetworkLoss || physChanged
                    }
                    lastNetworkHandle = handle
                    if (nextPhys != null) {
                        lastPhysicalNetworkHandle = nextPhys
                        sawPhysicalNetworkLoss = false
                    }
                    sawNetworkLoss = false
                    if (physChanged) {
                        currentRun()?.bypassVpnBridge?.resetActiveSessions()
                    }
                    if (changed || prev == null) {
                        recovery.pathUpdated(changed = changed)
                        scheduleRecovery()
                    }
                }
            }

            override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                mainHandler.post {
                    if (detached) return@post
                    evaluatePhysicalNetworkShift()
                }
            }

            override fun onLost(network: Network) {
                val handle = network.networkHandle
                mainHandler.post {
                    if (detached) return@post
                    // Wait for replacement network onAvailable instead of probing
                    // while offline during brief Wi-Fi AP roaming or handoff.
                    if (lastNetworkHandle == null || lastNetworkHandle == handle) {
                        sawNetworkLoss = true
                    }
                    evaluatePhysicalNetworkShift()
                }
            }
        }
        networkCallback = cb
        runCatching { cm.registerDefaultNetworkCallback(cb) }
            .onFailure { Log.w(TAG, "registerDefaultNetworkCallback failed: ${it.message}") }
    }

    private fun probePhysicalNetworkShiftOnPulse(activeRun: VowifiRun) {
        val cm = connectivityManager
            ?: (appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager)
            ?: return
        val nextPhys = runCatching {
            AndroidNotVpnDatagramTransport.selectBestPhysicalNetwork(cm)?.networkHandle
        }.getOrNull()
        val prevPhys = lastPhysicalNetworkHandle
        if (nextPhys == null) {
            if (prevPhys != null) {
                sawPhysicalNetworkLoss = true
            }
        } else if ((prevPhys != null && nextPhys != prevPhys) || sawPhysicalNetworkLoss) {
            lastPhysicalNetworkHandle = nextPhys
            sawPhysicalNetworkLoss = false
            activeRun.bypassVpnBridge?.resetActiveSessions()
            recovery.pathUpdated(changed = true)
            scheduleRecovery()
        } else if (prevPhys == null) {
            lastPhysicalNetworkHandle = nextPhys
        }
    }

    private fun unregisterNetworkMonitor() {
        val cm = connectivityManager
        val cb = networkCallback
        if (cm != null && cb != null) {
            runCatching { cm.unregisterNetworkCallback(cb) }
        }
        networkCallback = null
        connectivityManager = null
        lastNetworkHandle = null
        lastPhysicalNetworkHandle = null
        sawNetworkLoss = false
        sawPhysicalNetworkLoss = false
    }

    private fun scheduleRecovery() {
        val ticket = recovery.ticket
        if (ticket == recoveryScheduledTicket) return
        recoveryRunnable?.let { mainHandler.removeCallbacks(it) }
        recoveryRunnable = null
        recoveryScheduledTicket = ticket
        val current = currentRun()
        if (ticket == null || current == null || current.cardOnly || current.recoveryId != ticket.runId) {
            return
        }
        val work = Runnable {
            if (recoveryScheduledTicket != ticket) return@Runnable
            recoveryRunnable = null
            recoveryScheduledTicket = null
            if (!isCurrentRun(current) || !recovery.take(ticket)) return@Runnable
            requestConnectionCheck(current, ticket.reason)
        }
        recoveryRunnable = work
        if (ticket.reason == VowifiRecoveryPolicy.Reason.FOREGROUND) {
            work.run()
        } else {
            mainHandler.postDelayed(work, 750L)
        }
    }

    private fun requestConnectionCheck(current: VowifiRun, reason: VowifiRecoveryPolicy.Reason) {
        val request = JSONObject()
            .put("action", "check_connection")
            .put("generation", current.generation)
            .put("reason", reason.wireName)
            .toString()
        current.enterOp()
        safeExecute(
            controlExecutor,
            onRejected = { current.leaveOp() },
        ) {
            try {
                if (isCurrentRun(current)) {
                    current.snapshot()?.command(request)
                }
            } catch (_: Throwable) {
            } finally {
                current.leaveOp()
            }
        }
    }

    private fun parseJsonObject(raw: String): JSONObject? =
        runCatching { JSONObject(raw) }.getOrNull()
}
