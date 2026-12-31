package io.github.wangskaa.esimroampilot.vowifi

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import java.util.concurrent.atomic.AtomicReference

/**
 * Shared preference bridge for VoWiFi desired-online auto-restore state.
 *
 * Uses Flutter's `FlutterSharedPreferences` file (`flutter.vowifi.auto_restore.v1`)
 * as a single source of truth shared between Dart `VoWifiAutoRestoreStore` and
 * Android native boot / task-removed / Doze alarm receivers.
 */
object VoWiFiAutoRestorePrefs {
    private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    const val FLUTTER_KEY = "flutter.vowifi.auto_restore.v1"

    private val enabledTrueRegex = Regex(""""enabled"\s*:\s*true\b""")
    private val readerIdRegex = Regex(""""reader_id"\s*:\s*"([^"\\]+)"""")

    private val hardFailureCodes = setOf(
        "peer_notify_authentication_failed",
        "eap_failure",
        "invalid_eap",
        "peer_authentication_failed",
    )

    private val hardErrorMarkers = listOf(
        "sim status 69",
        "sim status 98",
        "sim status 6a",
        "invalid sim application",
        "incomplete sim identity",
        "did not provide an imsi",
        "sim rejected aka",
        "invalid aka key",
        "at_mac 校验失败",
        "at_checkcode validation failed",
        "aka' mac",
        "eap failure",
        "authentication_failed",
        "entitlementstatus=0",
        "entitlementstatus=2",
    )

    internal fun parseDesiredOnlineJson(rawJson: String?): Boolean {
        val trimmed = rawJson?.trim() ?: return false
        if (!trimmed.startsWith("{") || !trimmed.endsWith("}")) return false
        if (!enabledTrueRegex.containsMatchIn(trimmed)) return false
        val readerId = readerIdRegex.find(trimmed)?.groupValues?.getOrNull(1)?.trim() ?: return false
        return readerId.startsWith("omapi:")
    }

    fun isDesiredOnline(context: Context): Boolean = try {
        val prefs = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
        parseDesiredOnlineJson(prefs.getString(FLUTTER_KEY, null))
    } catch (_: Throwable) {
        false
    }

    fun disarm(context: Context) {
        try {
            context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .remove(FLUTTER_KEY)
                .apply()
        } catch (_: Throwable) {
        }
    }

    /**
     * Classifies terminal SIM / AKA / entitlement rejections that must trip the
     * circuit breaker immediately instead of retrying in the background.
     * Transient DNS, socket, NAT-T, or timeout failures return `false`.
     */
    fun isHardAuthOrSimFailure(errorMessage: String?, failureCode: String? = null): Boolean {
        val normCode = failureCode?.trim()?.lowercase().orEmpty()
        if (normCode.isNotEmpty() && normCode in hardFailureCodes) {
            return true
        }
        val normErr = errorMessage?.trim()?.lowercase().orEmpty()
        if (normErr.isEmpty()) return false
        return hardErrorMarkers.any { marker -> normErr.contains(marker) }
    }
}

/**
 * Low-power monotonic (`ELAPSED_REALTIME_WAKEUP`) Doze keepalive & self-revival
 * alarm scheduler for active VoWiFi sessions.
 */
object VoWiFiKeepaliveAlarm {
    private const val TAG = "VoWiFiKeepaliveAlarm"
    private const val REQUEST_CODE = 49129
    const val ACTION_DOZE_PULSE = "io.github.wangskaa.esimroampilot.vowifi.ACTION_DOZE_PULSE"

    /**
     * 15-minute cadence aligns with Android Doze maintenance / GatewayWatchdogAlarm
     * coalescing while periodically unfreezing OEM cgroup freezers (e.g. HyperOS Millet).
     */
    const val HEARTBEAT_INTERVAL_MS = 15 * 60 * 1000L
    const val TASK_REMOVED_REVIVE_DELAY_MS = 2_500L
    const val MIN_FAST_REVIVE_COOLDOWN_MS = 60_000L
    internal const val PULSE_WAKELOCK_TIMEOUT_MS = 5_000L

    @Volatile
    private var lastFastReviveElapsedMs: Long = 0L

    private val inProcessPulseHook = AtomicReference<((Context) -> Boolean)?>(null)
    private val coldRestoreWakeHook = AtomicReference<((Context) -> Unit)?>(null)

    internal fun resolveReviveDelayMillis(
        nowElapsedMs: Long,
        previousFastReviveElapsedMs: Long,
    ): Pair<Long, Boolean> {
        val withinCooldown = previousFastReviveElapsedMs > 0L &&
            nowElapsedMs >= previousFastReviveElapsedMs &&
            (nowElapsedMs - previousFastReviveElapsedMs) < MIN_FAST_REVIVE_COOLDOWN_MS
        return if (withinCooldown) {
            HEARTBEAT_INTERVAL_MS to false
        } else {
            TASK_REMOVED_REVIVE_DELAY_MS to true
        }
    }

    fun setInProcessPulseHook(hook: ((Context) -> Boolean)?) {
        inProcessPulseHook.set(hook)
    }

    fun setColdRestoreWakeHook(hook: ((Context) -> Unit)?) {
        coldRestoreWakeHook.set(hook)
    }

    internal fun dispatchInProcessPulse(context: Context): Boolean =
        inProcessPulseHook.get()?.invoke(context) == true

    internal fun dispatchColdRestoreWake(context: Context) {
        coldRestoreWakeHook.get()?.invoke(context)
    }

    fun scheduleHeartbeat(context: Context): Boolean =
        scheduleAfter(context, HEARTBEAT_INTERVAL_MS)

    fun scheduleTaskRemovedRevival(context: Context): Boolean {
        val now = SystemClock.elapsedRealtime()
        val (delayMs, usedFastRevive) = resolveReviveDelayMillis(now, lastFastReviveElapsedMs)
        if (usedFastRevive) {
            lastFastReviveElapsedMs = now
        }
        return scheduleAfter(context, delayMs)
    }

    fun scheduleAfter(context: Context, delayMillis: Long): Boolean {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return false
        val pending = pendingIntent(context)
        val triggerAtElapsed = SystemClock.elapsedRealtime() + delayMillis.coerceAtLeast(1_000L)
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            runCatching { manager.canScheduleExactAlarms() }.getOrDefault(false)
        if (canExact) {
            try {
                manager.setExactAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    triggerAtElapsed,
                    pending,
                )
                return true
            } catch (e: Throwable) {
                Log.w(TAG, "Exact idle alarm unavailable, falling back to inexact: ${e.message}")
            }
        }
        return try {
            manager.setAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                triggerAtElapsed,
                pending,
            )
            true
        } catch (e: Throwable) {
            Log.w(TAG, "Could not schedule VoWiFi Doze keepalive alarm: ${e.message}")
            false
        }
    }

    fun cancel(context: Context) {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        runCatching { manager.cancel(pendingIntent(context)) }
    }

    private fun pendingIntent(context: Context): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            REQUEST_CODE,
            Intent(context, VoWiFiKeepaliveAlarmReceiver::class.java).apply {
                action = ACTION_DOZE_PULSE
                setPackage(context.packageName)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
}

/**
 * Fires during deep Android Doze / OEM process freeze to briefly unfreeze Go
 * IKEv2/IMS timers, verify physical network stability, or revive an interrupted
 * OMAPI VoWiFi session that the user left online.
 */
class VoWiFiKeepaliveAlarmReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "VoWiFiDozeReceiver"
    }

    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != VoWiFiKeepaliveAlarm.ACTION_DOZE_PULSE) return
        val appCtx = context.applicationContext
        val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val pulseLock = pm?.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "eSIMRoamPilot:VoWiFiDozePulse",
        )?.apply {
            setReferenceCounted(false)
        }
        runCatching { pulseLock?.acquire(VoWiFiKeepaliveAlarm.PULSE_WAKELOCK_TIMEOUT_MS) }

        try {
            val handledInProcess = VoWiFiKeepaliveAlarm.dispatchInProcessPulse(appCtx)
            if (handledInProcess) {
                VoWiFiKeepaliveAlarm.scheduleHeartbeat(appCtx)
                return
            }
            if (VoWiFiAutoRestorePrefs.isDesiredOnline(appCtx)) {
                Log.i(TAG, "VoWiFi process was idle/reclaimed while desired online; triggering auto-restore")
                VoWiFiKeepaliveAlarm.scheduleHeartbeat(appCtx)
                VoWiFiKeepaliveAlarm.dispatchColdRestoreWake(appCtx)
            } else {
                VoWiFiKeepaliveAlarm.cancel(appCtx)
            }
        } catch (e: Throwable) {
            Log.w(TAG, "VoWiFi Doze keepalive pulse error: ${e.message}")
        }
    }
}
