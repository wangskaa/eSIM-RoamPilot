package io.github.wangskaa.esimroampilot

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.util.Log

internal class GatewayAlarmReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "GatewayAlarmReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (BuildConfig.FLAVOR != "m") return
        val isWatchdog = intent.action == GatewayWatchdogAlarm.ACTION_WATCHDOG
        val shouldRun = GatewayBootReceiver.shouldStartBackgroundService(context)
        if (isWatchdog && !shouldRun) {
            GatewayWatchdogAlarm.cancel(context)
            return
        }
        val recoveryAction = if (isWatchdog) {
            RemoteGatewayForegroundService.ACTION_WATCHDOG_HEARTBEAT
        } else {
            RemoteGatewayForegroundService.ACTION_RECOVER
        }
        GatewayAlarmPolicy.startRecoverySafely(
            startForegroundRecovery = {
                RemoteGatewayForegroundService.start(
                    context,
                    recoveryAction,
                )
            },
            onBlocked = { error ->
                Log.w(
                    TAG,
                    "Background recovery foreground service start not allowed; pulsing cached/headless engine",
                    error,
                )
                runCatching {
                    MainApplication.ensureFlutterEngine(context.applicationContext)
                    SmsRelayPlugin.notifyRecoveryPulse(recoveryAction)
                }
            },
        )
        if (shouldRun) {
            GatewayWatchdogAlarm.scheduleHeartbeat(context)
        }
    }
}

internal object GatewayAlarmPolicy {
    /**
     * Schedules an alarm whose receiver starts [RemoteGatewayForegroundService].
     *
     * On Android 12+ (API 31+), only exact alarms grant the background
     * foreground-service start exemption. Falling back to an inexact alarm
     * (`setAndAllowWhileIdle`) would report success while causing the receiver
     * to throw `ForegroundServiceStartNotAllowedException` in the background.
     */
    fun schedule(
        sdkInt: Int,
        canScheduleExactAlarms: Boolean,
        scheduleExact: () -> Unit,
        scheduleInexact: () -> Unit,
        cancelExisting: () -> Unit = {},
    ): Boolean {
        val requiresExactForFgs = sdkInt >= Build.VERSION_CODES.S
        if (requiresExactForFgs && !canScheduleExactAlarms) {
            cancelExisting()
            return false
        }
        try {
            scheduleExact()
            return true
        } catch (_: SecurityException) {
            if (requiresExactForFgs) {
                cancelExisting()
                return false
            }
        } catch (_: Exception) {
            return false
        }
        return try {
            scheduleInexact()
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Schedules the 5-minute temporary switch revert wakeup alarm.
     *
     * Prefers [AlarmManager.setExactAndAllowWhileIdle] when exact alarms are
     * permitted, and falls back to [AlarmManager.setAndAllowWhileIdle] when
     * `SCHEDULE_EXACT_ALARM` is not granted so Doze still wakes the existing
     * foreground service / cached FlutterEngine to execute the overdue revert.
     */
    fun scheduleRevertWakeup(
        canScheduleExactAlarms: Boolean,
        scheduleExact: () -> Unit,
        scheduleInexact: () -> Unit,
    ): Boolean {
        if (canScheduleExactAlarms) {
            try {
                scheduleExact()
                return true
            } catch (_: Exception) {
                // Fall back to idle-allowed wakeup alarm if exact scheduling fails.
            }
        }
        return try {
            scheduleInexact()
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Schedules the periodic/self-revival watchdog alarm while background gateway
     * keep-alive is configured. Prefers an exact alarm (which grants background
     * FGS-start exemption on Android 12+) and gracefully falls back to an
     * idle-allowed wakeup alarm (which still cold-boots [MainApplication] and its
     * headless Flutter engine to drain pending Telegram Bot updates).
     */
    fun scheduleWatchdog(
        shouldRun: Boolean,
        canScheduleExactAlarms: Boolean,
        scheduleExact: () -> Unit,
        scheduleInexact: () -> Unit,
        cancelExisting: () -> Unit = {},
    ): Boolean {
        if (!shouldRun) {
            cancelExisting()
            return false
        }
        if (canScheduleExactAlarms) {
            try {
                scheduleExact()
                return true
            } catch (_: Exception) {
                // Fall back to inexact idle wakeup if exact alarm scheduling fails.
            }
        }
        return try {
            scheduleInexact()
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Guards background foreground-service recovery against OS background-start
     * restrictions (including `ForegroundServiceStartNotAllowedException`, which
     * extends [IllegalStateException] on Android 12+) if exact-alarm permission
     * was revoked after scheduling.
     */
    fun startRecoverySafely(
        startForegroundRecovery: () -> Unit,
        onBlocked: (Exception) -> Unit = {},
    ): Boolean = try {
        startForegroundRecovery()
        true
    } catch (error: IllegalStateException) {
        onBlocked(error)
        false
    } catch (error: SecurityException) {
        onBlocked(error)
        false
    }
}

internal object GatewayWatchdogAlarm {
    private const val REQUEST_CODE = 49023
    const val ACTION_WATCHDOG = "io.github.wangskaa.esimroampilot.action.WATCHDOG_GATEWAY"
    const val HEARTBEAT_INTERVAL_MS = 15 * 60 * 1000L
    const val TASK_REMOVED_REVIVE_DELAY_MS = 2_500L

    fun scheduleHeartbeat(context: Context): Boolean =
        scheduleAfter(context, HEARTBEAT_INTERVAL_MS)

    fun scheduleTaskRemovedRevival(context: Context): Boolean =
        scheduleAfter(context, TASK_REMOVED_REVIVE_DELAY_MS)

    fun scheduleAfter(context: Context, delayMillis: Long): Boolean {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return false
        val pendingIntent = pendingIntent(context)
        val shouldRun = GatewayBootReceiver.shouldStartBackgroundService(context)
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            manager.canScheduleExactAlarms()
        // A relative delay belongs on the monotonic clock: with RTC_WAKEUP a
        // NITZ/NTP or manual time change shifted (or skipped) the watchdog.
        val triggerAtElapsed = SystemClock.elapsedRealtime() + delayMillis.coerceAtLeast(1_000L)
        return GatewayAlarmPolicy.scheduleWatchdog(
            shouldRun = shouldRun,
            canScheduleExactAlarms = canExact,
            scheduleExact = {
                manager.setExactAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    triggerAtElapsed,
                    pendingIntent,
                )
            },
            scheduleInexact = {
                manager.setAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    triggerAtElapsed,
                    pendingIntent,
                )
            },
            cancelExisting = {
                runCatching { manager.cancel(pendingIntent) }
            },
        )
    }

    fun cancel(context: Context) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        runCatching { manager.cancel(pendingIntent(context)) }
    }

    private fun pendingIntent(context: Context): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            REQUEST_CODE,
            Intent(context, GatewayAlarmReceiver::class.java).apply {
                action = ACTION_WATCHDOG
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
}

internal object GatewayAlarm {
    private const val REQUEST_CODE = 49022

    internal fun computeTriggerElapsedRealtime(
        nowWallMs: Long,
        deadlineWallMs: Long,
        nowElapsedMs: Long,
    ): Long = nowElapsedMs + (deadlineWallMs - nowWallMs).coerceAtLeast(1_000L)

    fun schedule(context: Context, deadlineEpochMillis: Long): Boolean {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return false
        val pendingIntent = pendingIntent(context)
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            manager.canScheduleExactAlarms()
        val triggerAtElapsed = computeTriggerElapsedRealtime(
            nowWallMs = System.currentTimeMillis(),
            deadlineWallMs = deadlineEpochMillis,
            nowElapsedMs = SystemClock.elapsedRealtime(),
        )
        return GatewayAlarmPolicy.scheduleRevertWakeup(
            canScheduleExactAlarms = canExact,
            scheduleExact = {
                manager.setExactAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    triggerAtElapsed,
                    pendingIntent,
                )
            },
            scheduleInexact = {
                manager.setAndAllowWhileIdle(
                    AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    triggerAtElapsed,
                    pendingIntent,
                )
            },
        )
    }

    fun cancel(context: Context) {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        manager.cancel(pendingIntent(context))
    }

    private fun pendingIntent(context: Context): PendingIntent =
        PendingIntent.getBroadcast(
            context,
            REQUEST_CODE,
            Intent(context, GatewayAlarmReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
}
