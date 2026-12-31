package io.github.wangskaa.esimroampilot.vowifi

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import android.widget.Toast
import androidx.core.content.ContextCompat
import java.util.concurrent.atomic.AtomicReference

/**
 * Keeps the Android process and IKEv2/IMS network path alive while a SIM
 * VoWiFi session is active, and handles quick-action buttons on status,
 * incoming-call, and incoming-SMS notifications (Disconnect, Answer/Reject,
 * and background one-tap OTP copy).
 */
class VoWiFiEngineForegroundService : Service() {
    companion object {
        @Suppress("DEPRECATION")
        internal fun wifiLockModeForState(inCall: Boolean, sdkInt: Int): Int =
            if (inCall && sdkInt >= Build.VERSION_CODES.Q) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }

        private fun resolveBrandSmallIcon(context: Context, fallbackResId: Int): Int {
            val brandRes = runCatching {
                context.resources.getIdentifier(
                    "ic_launcher_mono_vec",
                    "drawable",
                    context.packageName,
                )
            }.getOrDefault(0)
            return if (brandRes != 0) brandRes else fallbackResId
        }

        private const val TAG = "VoWiFiForegroundSvc"
        private const val CHANNEL_STATUS = "esim_roampilot_vowifi_status"
        private const val CHANNEL_CALL = "esim_roampilot_vowifi_call"
        private const val CHANNEL_SMS = "vowifi_sms_channel"
        private const val NOTIFICATION_ID = 49101
        private const val INCOMING_CALL_NOTIFICATION_ID = 49102
        private const val CIRCUIT_BREAKER_NOTIFICATION_ID = 49108

        const val ACTION_START = "io.github.wangskaa.esimroampilot.vowifi.ACTION_START"
        const val ACTION_UPDATE = "io.github.wangskaa.esimroampilot.vowifi.ACTION_UPDATE"
        const val ACTION_STOP = "io.github.wangskaa.esimroampilot.vowifi.ACTION_STOP"
        const val ACTION_DISCONNECT_REQUEST = "io.github.wangskaa.esimroampilot.vowifi.ACTION_DISCONNECT_REQUEST"
        const val ACTION_CALL_ANSWER = "io.github.wangskaa.esimroampilot.vowifi.ACTION_CALL_ANSWER"
        const val ACTION_CALL_REJECT = "io.github.wangskaa.esimroampilot.vowifi.ACTION_CALL_REJECT"
        const val ACTION_CALL_HANGUP = "io.github.wangskaa.esimroampilot.vowifi.ACTION_CALL_HANGUP"
        const val ACTION_COPY_OTP = "io.github.wangskaa.esimroampilot.vowifi.ACTION_COPY_OTP"

        const val EXTRA_TITLE = "title"
        const val EXTRA_TEXT = "text"
        const val EXTRA_IN_CALL = "in_call"
        const val EXTRA_OTP_CODE = "otp_code"
        const val EXTRA_NOTIFICATION_ID = "notification_id"

        private val userActionHandler = AtomicReference<((String) -> Unit)?>(null)

        @Volatile
        internal var stoppingIntentionally: Boolean = false

        internal fun shouldReviveOnDestroy(
            desiredOnline: Boolean,
            wasStoppedIntentionally: Boolean,
        ): Boolean = desiredOnline && !wasStoppedIntentionally

        fun setUserActionHandler(handler: ((String) -> Unit)?) {
            userActionHandler.set(handler)
        }

        fun startOrUpdate(
            context: Context,
            title: String,
            text: String,
            inCall: Boolean = false,
            action: String = ACTION_START,
        ) {
            stoppingIntentionally = false
            val intent = Intent(context, VoWiFiEngineForegroundService::class.java).apply {
                this.action = action
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_TEXT, text)
                putExtra(EXTRA_IN_CALL, inCall)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Throwable) {
                Log.w(TAG, "Could not start VoWiFi foreground service: ${e.message}")
            }
        }

        fun stop(context: Context, cancelKeepaliveAlarm: Boolean = true) {
            stoppingIntentionally = true
            if (cancelKeepaliveAlarm) {
                VoWiFiKeepaliveAlarm.cancel(context)
            }
            try {
                context.stopService(Intent(context, VoWiFiEngineForegroundService::class.java))
            } catch (_: Throwable) {
            }
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(INCOMING_CALL_NOTIFICATION_ID)
        }

        fun showTerminalCircuitBreakerNotification(context: Context, reason: String) {
            ensureChannels(context)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val contentIntent = launchIntent?.let {
                PendingIntent.getActivity(
                    context,
                    49109,
                    it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            }
            val cleanReason = reason.trim().ifBlank { "SIM 卡鉴权失败或卡片不可用" }
            val body = "检测到卡片或鉴权终端拒绝，已自动停止后台重试以保护 SIM 卡：$cleanReason"
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_SMS)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            builder
                .setSmallIcon(resolveBrandSmallIcon(context, android.R.drawable.stat_notify_error))
                .setColor(0xFFDC2626.toInt())
                .setContentTitle("SimPilot · Wi-Fi 通话已熔断暂停")
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
            if (contentIntent != null) {
                builder.setContentIntent(contentIntent)
            }
            runCatching { nm.notify(CIRCUIT_BREAKER_NOTIFICATION_ID, builder.build()) }
        }

        fun showIncomingCallNotification(context: Context, peer: String) {
            ensureChannels(context)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pendingIntent = launchIntent?.let {
                PendingIntent.getActivity(
                    context,
                    49103,
                    it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            }
            val answerIntent = PendingIntent.getService(
                context,
                49104,
                Intent(context, VoWiFiEngineForegroundService::class.java).apply {
                    action = ACTION_CALL_ANSWER
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val rejectIntent = PendingIntent.getService(
                context,
                49105,
                Intent(context, VoWiFiEngineForegroundService::class.java).apply {
                    action = ACTION_CALL_REJECT
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_CALL)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            builder
                .setSmallIcon(resolveBrandSmallIcon(context, android.R.drawable.sym_call_incoming))
                .setColor(0xFF4F46E5.toInt())
                .setContentTitle("SimPilot · Wi-Fi 通话来电")
                .setContentText(peer.ifBlank { "未知号码" })
                .setOngoing(true)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_CALL)
                .addAction(
                    Notification.Action.Builder(
                        null,
                        "拒接",
                        rejectIntent,
                    ).build(),
                )
                .addAction(
                    Notification.Action.Builder(
                        null,
                        "接听",
                        answerIntent,
                    ).build(),
                )
            if (pendingIntent != null) {
                builder.setContentIntent(pendingIntent)
                builder.setFullScreenIntent(pendingIntent, true)
            }
            runCatching { nm.notify(INCOMING_CALL_NOTIFICATION_ID, builder.build()) }
        }

        fun clearIncomingCallNotification(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(INCOMING_CALL_NOTIFICATION_ID)
        }

        fun showIncomingSmsNotification(
            context: Context,
            messageId: Int,
            sender: String,
            content: String,
            otpCode: String?,
        ) {
            ensureChannels(context)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val notifId = 0x40000000 or (messageId and 0x3fffffff)
            val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val contentIntent = launchIntent?.let {
                PendingIntent.getActivity(
                    context,
                    49200 + (messageId and 0xfff),
                    it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
            }

            val title = if (sender.isNotBlank()) "SimPilot · Wi-Fi 通话短信 ($sender)" else "SimPilot · Wi-Fi 通话新短信"
            val body = content.ifBlank { "点按打开查看短信内容" }

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_SMS)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            builder
                .setSmallIcon(resolveBrandSmallIcon(context, android.R.drawable.stat_notify_chat))
                .setColor(0xFF4F46E5.toInt())
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_MESSAGE)

            if (contentIntent != null) {
                builder.setContentIntent(contentIntent)
            }

            val trimmedOtp = otpCode?.trim().orEmpty()
            if (trimmedOtp.isNotEmpty()) {
                val copyIntent = PendingIntent.getService(
                    context,
                    49600 + (messageId and 0xfff),
                    Intent(context, VoWiFiEngineForegroundService::class.java).apply {
                        action = ACTION_COPY_OTP
                        putExtra(EXTRA_OTP_CODE, trimmedOtp)
                        putExtra(EXTRA_NOTIFICATION_ID, notifId)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                builder.addAction(
                    Notification.Action.Builder(
                        null,
                        "复制验证码 $trimmedOtp",
                        copyIntent,
                    ).build(),
                )
            }

            runCatching { nm.notify(notifId, builder.build()) }
        }

        private fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            if (nm.getNotificationChannel(CHANNEL_STATUS) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_STATUS,
                        "Wi-Fi 通话常驻状态",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply {
                        description = "保持 Wi-Fi 通话后台 IKEv2/IMS 长连在线"
                        setShowBadge(false)
                    },
                )
            }
            if (nm.getNotificationChannel(CHANNEL_CALL) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_CALL,
                        "Wi-Fi 通话来电提醒",
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply {
                        description = "Wi-Fi 通话实时语音来电提醒"
                    },
                )
            }
            if (nm.getNotificationChannel(CHANNEL_SMS) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_SMS,
                        "Wi-Fi 通话短信提醒",
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply {
                        description = "Wi-Fi 通话新短信与验证码提醒"
                    },
                )
            }
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var currentWifiLockMode: Int? = null
    private var foregroundStarted: Boolean = false
    private var lastTitle: String? = null
    private var lastText: String? = null
    private var lastInCall: Boolean? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stoppingIntentionally = true
                if (!VoWiFiAutoRestorePrefs.isDesiredOnline(applicationContext)) {
                    VoWiFiKeepaliveAlarm.cancel(applicationContext)
                }
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_DISCONNECT_REQUEST -> {
                stoppingIntentionally = true
                VoWiFiAutoRestorePrefs.disarm(applicationContext)
                VoWiFiKeepaliveAlarm.cancel(applicationContext)
                userActionHandler.get()?.invoke("disconnect") ?: stopSelf()
                return START_NOT_STICKY
            }
            ACTION_CALL_ANSWER -> {
                clearIncomingCallNotification(this)
                userActionHandler.get()?.invoke("answer")
                return START_NOT_STICKY
            }
            ACTION_CALL_REJECT -> {
                clearIncomingCallNotification(this)
                userActionHandler.get()?.invoke("reject")
                return START_NOT_STICKY
            }
            ACTION_CALL_HANGUP -> {
                userActionHandler.get()?.invoke("hangup")
                return START_NOT_STICKY
            }
            ACTION_COPY_OTP -> {
                val otp = intent.getStringExtra(EXTRA_OTP_CODE)?.trim().orEmpty()
                val notifId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0)
                if (otp.isNotEmpty()) {
                    val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                    cm?.setPrimaryClip(ClipData.newPlainText("OTP", otp))
                    runCatching {
                        Toast.makeText(applicationContext, "已复制验证码 $otp", Toast.LENGTH_SHORT).show()
                    }
                }
                if (notifId != 0) {
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    nm?.cancel(notifId)
                }
                if (wakeLock?.isHeld != true) {
                    stopSelf()
                }
                return START_NOT_STICKY
            }
        }

        stoppingIntentionally = false
        ensureChannels(this)
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Wi-Fi 通话运行中"
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "IMS 会话后台保持在线"
        val inCall = intent?.getBooleanExtra(EXTRA_IN_CALL, false) ?: false

        acquireLocks(inCall)
        VoWiFiKeepaliveAlarm.scheduleHeartbeat(applicationContext)
        if (foregroundStarted &&
            intent?.action == ACTION_UPDATE &&
            title == lastTitle &&
            text == lastText &&
            inCall == lastInCall
        ) {
            return START_NOT_STICKY
        }
        lastTitle = title
        lastText = text
        lastInCall = inCall
        val notification = buildNotification(title, text, inCall)
        val hasMicPerm = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val fgsType = if (inCall && hasMicPerm) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                }
                startForeground(NOTIFICATION_ID, notification, fgsType)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            foregroundStarted = true
        } catch (e: Throwable) {
            Log.w(TAG, "startForeground fallback: ${e.message}")
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
                foregroundStarted = true
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (foregroundStarted && VoWiFiAutoRestorePrefs.isDesiredOnline(applicationContext)) {
            val scheduled = VoWiFiKeepaliveAlarm.scheduleTaskRemovedRevival(applicationContext)
            Log.i(TAG, "Task removed while VoWiFi desired online; scheduled self-revival=$scheduled")
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        val desiredOnline = VoWiFiAutoRestorePrefs.isDesiredOnline(applicationContext)
        val wasIntentionalStop = stoppingIntentionally
        stoppingIntentionally = false
        foregroundStarted = false
        lastTitle = null
        lastText = null
        lastInCall = null
        releaseLocks()
        clearIncomingCallNotification(this)
        if (shouldReviveOnDestroy(desiredOnline, wasIntentionalStop)) {
            VoWiFiKeepaliveAlarm.scheduleTaskRemovedRevival(applicationContext)
        } else if (!desiredOnline) {
            VoWiFiKeepaliveAlarm.cancel(applicationContext)
        }
        super.onDestroy()
    }

    private fun buildNotification(title: String, text: String, inCall: Boolean): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pendingIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                49100,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val actionIntent = PendingIntent.getService(
            this,
            if (inCall) 49106 else 49107,
            Intent(this, VoWiFiEngineForegroundService::class.java).apply {
                action = if (inCall) ACTION_CALL_HANGUP else ACTION_DISCONNECT_REQUEST
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_STATUS)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(resolveBrandSmallIcon(this, android.R.drawable.stat_sys_phone_call))
            .setColor(0xFF4F46E5.toInt())
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(
                    null,
                    if (inCall) "挂断通话" else "关闭 Wi-Fi 通话",
                    actionIntent,
                ).build(),
            )
        if (pendingIntent != null) {
            builder.setContentIntent(pendingIntent)
        }
        return builder.build()
    }

    @Suppress("WakelockTimeout")
    private fun acquireLocks(inCall: Boolean) {
        if (wakeLock?.isHeld != true) {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            val lock = wakeLock ?: pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "eSIMRoamPilot:VoWiFi")?.apply {
                setReferenceCounted(false)
            }
            wakeLock = lock
            runCatching { lock?.acquire() }
        }
        val desiredWifiMode = wifiLockModeForState(inCall, Build.VERSION.SDK_INT)
        if (currentWifiLockMode != desiredWifiMode || wifiLock?.isHeld != true) {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            val previousLock = wifiLock
            val nextLock = wm?.createWifiLock(desiredWifiMode, "eSIMRoamPilot:VoWiFi")?.apply {
                setReferenceCounted(false)
            }
            // Acquire replacement lock before releasing previous lock (make-before-break)
            // so Wi-Fi connectivity is never unguarded during standby <-> active call transitions.
            runCatching { nextLock?.acquire() }
            if (previousLock != null && previousLock !== nextLock) {
                runCatching {
                    if (previousLock.isHeld) previousLock.release()
                }
            }
            wifiLock = nextLock
            currentWifiLockMode = desiredWifiMode
        }
    }

    private fun releaseLocks() {
        runCatching {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        }
        wakeLock = null
        runCatching {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        }
        wifiLock = null
        currentWifiLockMode = null
    }
}
