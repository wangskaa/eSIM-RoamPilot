package io.github.wangskaa.esimroampilot

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.telephony.SubscriptionManager
import android.util.Log
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal class RemoteGatewayForegroundService : Service() {
    companion object {
        private const val TAG = "NexusGatewayService"
        private const val CHANNEL_ID = "remote_gateway"
        private const val NOTIFICATION_ID = 49021
        const val ACTION_RECOVER = "io.github.wangskaa.esimroampilot.action.RECOVER_GATEWAY"
        const val ACTION_WATCHDOG_HEARTBEAT = "io.github.wangskaa.esimroampilot.action.WATCHDOG_HEARTBEAT"
        internal const val COLD_REVIVAL_WAKE_LOCK_MS = 90_000L
        internal const val COLD_REVIVAL_WINDOW_MS = 60_000L
        internal const val OBSERVER_ACTIVE_POLL_SECONDS = 60L
        internal const val OBSERVER_MISSING_POLL_SECONDS = 15L
        internal const val INBOX_SCAN_LOOKBACK_MS = 180_000L
        internal const val INBOX_DEDUP_WINDOW_MS = 60_000L
        private val SMS_URI: Uri
            get() = Uri.parse("content://sms")
        private val SMS_INBOX_URI: Uri
            get() = Uri.parse("content://sms/inbox")

        internal fun recoveryWakeLockTimeoutMs(
            action: String?,
            alreadyAcquiredSinceCreate: Boolean,
            elapsedSinceCreateMs: Long,
        ): Long = when (action) {
            ACTION_RECOVER -> COLD_REVIVAL_WAKE_LOCK_MS
            ACTION_WATCHDOG_HEARTBEAT ->
                if (!alreadyAcquiredSinceCreate && elapsedSinceCreateMs in 0L..COLD_REVIVAL_WINDOW_MS) {
                    COLD_REVIVAL_WAKE_LOCK_MS
                } else {
                    0L
                }
            else -> 0L
        }

        internal fun fallbackInboxPollIntervalSeconds(hasContentObserver: Boolean): Long =
            if (hasContentObserver) OBSERVER_ACTIVE_POLL_SECONDS else OBSERVER_MISSING_POLL_SECONDS

        fun start(context: Context, action: String? = null) {
            val intent = Intent(context, RemoteGatewayForegroundService::class.java).apply {
                this.action = action
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            GatewayWatchdogAlarm.cancel(context)
            context.stopService(Intent(context, RemoteGatewayForegroundService::class.java))
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val inboxScanner = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "sms-inbox-observer").apply { isDaemon = true }
    }
    @Volatile private var lastObservedSmsId: Long = -1L
    private var smsObserver: ContentObserver? = null
    private var inboxPollTask: java.util.concurrent.ScheduledFuture<*>? = null
    private var recoverWakeLock: PowerManager.WakeLock? = null
    private var createdAtElapsedMs: Long = 0L
    private var coldRevivalWakeLockAcquired: Boolean = false

    override fun onCreate() {
        super.onCreate()
        if (BuildConfig.FLAVOR == "m") {
            MainApplication.ensureFlutterEngine(applicationContext)
        }
        createdAtElapsedMs = SystemClock.elapsedRealtime()
        coldRevivalWakeLockAcquired = false
        createNotificationChannel()
        startForeground(NOTIFICATION_ID, buildNotification())
        initSmsInboxObserver()
        GatewayWatchdogAlarm.scheduleHeartbeat(applicationContext)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        if (GatewayBootReceiver.shouldStartBackgroundService(applicationContext)) {
            val scheduled = GatewayWatchdogAlarm.scheduleTaskRemovedRevival(applicationContext)
            Log.i(TAG, "Task removed from Recents; scheduled gateway self-revival=$scheduled")
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        smsObserver?.let {
            runCatching { contentResolver.unregisterContentObserver(it) }
        }
        smsObserver = null
        inboxScanner.shutdownNow()
        runCatching {
            if (recoverWakeLock?.isHeld == true) {
                recoverWakeLock?.release()
            }
        }
        recoverWakeLock = null
        if (GatewayBootReceiver.shouldStartBackgroundService(applicationContext)) {
            GatewayWatchdogAlarm.scheduleTaskRemovedRevival(applicationContext)
        }
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (BuildConfig.FLAVOR == "m") {
            MainApplication.ensureFlutterEngine(applicationContext)
        }
        if (smsObserver == null) {
            initSmsInboxObserver()
        }
        GatewayWatchdogAlarm.scheduleHeartbeat(applicationContext)
        val elapsedSinceCreateMs = (SystemClock.elapsedRealtime() - createdAtElapsedMs).coerceAtLeast(0L)
        val lockTimeoutMs = recoveryWakeLockTimeoutMs(
            action = intent?.action,
            alreadyAcquiredSinceCreate = coldRevivalWakeLockAcquired,
            elapsedSinceCreateMs = elapsedSinceCreateMs,
        )
        if (lockTimeoutMs > 0L) {
            runCatching {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                val lock = recoverWakeLock ?: pm?.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "esimroampilot:gateway_recover",
                )?.apply {
                    setReferenceCounted(false)
                    recoverWakeLock = this
                }
                if (lock != null) {
                    lock.acquire(lockTimeoutMs)
                    if (intent?.action == ACTION_WATCHDOG_HEARTBEAT) {
                        coldRevivalWakeLockAcquired = true
                    }
                }
            }
        }
        return START_STICKY
    }

    private fun initSmsInboxObserver() {
        if (!inboxScanner.isShutdown) {
            runCatching { inboxScanner.execute { seedLatestSmsId() } }
        }
        val observer = object : ContentObserver(mainHandler) {
            override fun onChange(selfChange: Boolean) {
                // Delay 700ms so normal SMS_RECEIVED broadcasts record first without racing.
                if (!inboxScanner.isShutdown) {
                    runCatching {
                        inboxScanner.schedule({ scanNewInboxSms() }, 700L, TimeUnit.MILLISECONDS)
                    }
                }
            }
        }
        try {
            contentResolver.registerContentObserver(SMS_URI, true, observer)
            smsObserver = observer
        } catch (e: Exception) {
            Log.w(TAG, "SMS ContentObserver registration deferred: ${e.message}")
        }
        // Every onStartCommand retries registration while smsObserver is null, so
        // this may run repeatedly; replace the fallback poller instead of adding
        // another scan each time. When ContentObserver is registered, a 60s low-rate
        // sweep preserves MIUI/OEM anti-interception coverage while cutting SQLite
        // IPC wakeups by 95%.
        inboxPollTask?.cancel(false)
        if (!inboxScanner.isShutdown) {
            val pollSeconds = fallbackInboxPollIntervalSeconds(smsObserver != null)
            inboxPollTask = runCatching {
                inboxScanner.scheduleWithFixedDelay(
                    { scanNewInboxSms() },
                    pollSeconds,
                    pollSeconds,
                    TimeUnit.SECONDS,
                )
            }.getOrNull()
        }
    }

    private fun hasReadSmsPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            checkSelfPermission(Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED

    private fun seedLatestSmsId() {
        if (!hasReadSmsPermission()) return
        try {
            val cursor = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val args = Bundle().apply {
                    putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "_id DESC")
                    putInt(ContentResolver.QUERY_ARG_LIMIT, 1)
                }
                contentResolver.query(SMS_INBOX_URI, arrayOf("_id"), args, null)
            } else {
                contentResolver.query(
                    SMS_INBOX_URI,
                    arrayOf("_id"),
                    null,
                    null,
                    "_id DESC",
                )
            }
            cursor?.use {
                lastObservedSmsId = if (it.moveToFirst()) it.getLong(0) else 0L
            }
        } catch (_: Exception) {
            runCatching {
                contentResolver.query(
                    SMS_INBOX_URI,
                    arrayOf("_id"),
                    null,
                    null,
                    "_id DESC",
                )?.use {
                    lastObservedSmsId = if (it.moveToFirst()) it.getLong(0) else 0L
                }
            }
        }
    }

    private fun scanNewInboxSms() {
        if (!hasReadSmsPermission()) return
        if (lastObservedSmsId < 0L) {
            seedLatestSmsId()
            if (lastObservedSmsId < 0L) lastObservedSmsId = 0L
        }
        try {
            val cutoffMillis = System.currentTimeMillis() - INBOX_SCAN_LOOKBACK_MS
            contentResolver.query(
                SMS_INBOX_URI,
                arrayOf("_id", "address", "body", "date", "sub_id"),
                "_id > ? AND date >= ?",
                arrayOf(lastObservedSmsId.toString(), cutoffMillis.toString()),
                "_id ASC",
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(0)
                    val address = cursor.getString(1)?.trim().orEmpty()
                    val body = cursor.getString(2).orEmpty()
                    val date = cursor.getLong(3).takeIf { it > 0L } ?: System.currentTimeMillis()
                    val subId = if (!cursor.isNull(4)) cursor.getInt(4).takeIf { it >= 0 } else null
                    if (id > lastObservedSmsId) {
                        lastObservedSmsId = id
                    }
                    if (address.isNotEmpty() && body.isNotEmpty()) {
                        val origin = resolveOriginFromSubId(subId)
                        SmsRelayReceiver.enqueueIncomingSms(
                            context = applicationContext,
                            sender = address,
                            body = body,
                            origin = origin,
                            receivedAtMillis = date,
                            dedupWindowMillis = INBOX_DEDUP_WINDOW_MS,
                        )
                    }
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "scanNewInboxSms failed: ${e.message}")
        }
    }

    private fun resolveOriginFromSubId(subId: Int?): SmsRelayOrigin {
        if (subId == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.LOLLIPOP_MR1) {
            return SmsRelayOrigin(subId, null, null)
        }
        return try {
            val manager = getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager
            val info = manager?.getActiveSubscriptionInfo(subId)
            SmsRelayOrigin(
                subscriptionId = subId,
                slotIndex = info?.simSlotIndex?.takeIf { it >= 0 },
                carrierName = info?.carrierName?.toString()?.takeIf { it.isNotBlank() },
            )
        } catch (_: Exception) {
            SmsRelayOrigin(subId, null, null)
        }
    }
    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "SimPilot 常驻服务",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "保持私有 eSIM 远程切卡与短信转发服务常驻"
            },
        )
    }

    private fun buildNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            NOTIFICATION_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_launcher_mono_vec)
            .setColor(0xFF4F46E5.toInt())
            .setContentTitle("SimPilot · 远控接码座舱常驻中")
            .setContentText("短信实时转发与 Telegram / Web 远程切卡网关已就绪")
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setContentIntent(pendingIntent)
            .build()
    }
}
