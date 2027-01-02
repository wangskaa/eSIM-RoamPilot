package io.github.wangskaa.esimroampilot

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GatewayAlarmPolicyTest {
    @Test
    fun android12WithoutExactAlarmPermissionReturnsFalseAndNeverSchedulesInexact() {
        var exactCalls = 0
        var inexactCalls = 0
        var cancelCalls = 0

        val scheduled = GatewayAlarmPolicy.schedule(
            sdkInt = 31,
            canScheduleExactAlarms = false,
            scheduleExact = { exactCalls++ },
            scheduleInexact = { inexactCalls++ },
            cancelExisting = { cancelCalls++ },
        )

        assertFalse(scheduled)
        assertEquals(0, exactCalls)
        assertEquals(0, inexactCalls)
        assertEquals(1, cancelCalls)
    }

    @Test
    fun android12ExactAlarmSecurityExceptionReturnsFalseAndNeverSchedulesInexact() {
        var exactCalls = 0
        var inexactCalls = 0
        var cancelCalls = 0

        val scheduled = GatewayAlarmPolicy.schedule(
            sdkInt = 31,
            canScheduleExactAlarms = true,
            scheduleExact = {
                exactCalls++
                throw SecurityException("exact alarm revoked")
            },
            scheduleInexact = { inexactCalls++ },
            cancelExisting = { cancelCalls++ },
        )

        assertFalse(scheduled)
        assertEquals(1, exactCalls)
        assertEquals(0, inexactCalls)
        assertEquals(1, cancelCalls)
    }

    @Test
    fun android12WithExactAlarmPermissionSchedulesExactAlarm() {
        var exactCalls = 0
        var inexactCalls = 0
        var cancelCalls = 0

        val scheduled = GatewayAlarmPolicy.schedule(
            sdkInt = 33,
            canScheduleExactAlarms = true,
            scheduleExact = { exactCalls++ },
            scheduleInexact = { inexactCalls++ },
            cancelExisting = { cancelCalls++ },
        )

        assertTrue(scheduled)
        assertEquals(1, exactCalls)
        assertEquals(0, inexactCalls)
        assertEquals(0, cancelCalls)
    }

    @Test
    fun preAndroid12FallsBackToInexactWhenExactThrowsSecurityException() {
        var exactCalls = 0
        var inexactCalls = 0
        var cancelCalls = 0

        val scheduled = GatewayAlarmPolicy.schedule(
            sdkInt = 30,
            canScheduleExactAlarms = false,
            scheduleExact = {
                exactCalls++
                throw SecurityException("oem restriction")
            },
            scheduleInexact = { inexactCalls++ },
            cancelExisting = { cancelCalls++ },
        )

        assertTrue(scheduled)
        assertEquals(1, exactCalls)
        assertEquals(1, inexactCalls)
        assertEquals(0, cancelCalls)
    }

    @Test
    fun startRecoverySafelyCatchesIllegalStateAndSecurityExceptions() {
        val blocked = mutableListOf<String>()

        assertTrue(
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = {},
                onBlocked = { blocked.add(it.message.orEmpty()) },
            ),
        )
        assertFalse(
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = {
                    throw IllegalStateException("ForegroundServiceStartNotAllowedException")
                },
                onBlocked = { blocked.add(it.message.orEmpty()) },
            ),
        )
        assertFalse(
            GatewayAlarmPolicy.startRecoverySafely(
                startForegroundRecovery = {
                    throw SecurityException("fgs denied")
                },
                onBlocked = { blocked.add(it.message.orEmpty()) },
            ),
        )

        assertEquals(
            listOf("ForegroundServiceStartNotAllowedException", "fgs denied"),
            blocked,
        )
    }

    @Test
    fun isServiceConfiguredToRunRequiresExplicitlyEnabledFeature() {
        assertFalse(
            GatewayBootReceiver.isServiceConfiguredToRun(
                gatewayEnabled = false,
                smsEnabled = false,
            ),
        )
        assertTrue(
            GatewayBootReceiver.isServiceConfiguredToRun(
                gatewayEnabled = true,
                smsEnabled = false,
            ),
        )
        assertTrue(
            GatewayBootReceiver.isServiceConfiguredToRun(
                gatewayEnabled = false,
                smsEnabled = true,
            ),
        )
    }

    @Test
    fun disablingGatewayKeepsServiceWhileSmsRelayStillNeedsIt() {
        // Gateway switched off, SMS relay still on: stopping would only trigger
        // the onDestroy revival 2.5 s later, so the service must stay up.
        assertFalse(
            GatewayBootReceiver.shouldStopServiceAfterDisable(
                gatewayEnabled = false,
                smsEnabled = true,
            ),
        )
        assertTrue(
            GatewayBootReceiver.shouldStopServiceAfterDisable(
                gatewayEnabled = false,
                smsEnabled = false,
            ),
        )
    }

    @Test
    fun scheduleWatchdogCancelsAndReturnsFalseWhenServiceNotConfiguredToRun() {
        var exactCalls = 0
        var inexactCalls = 0
        var cancelCalls = 0

        val scheduled = GatewayAlarmPolicy.scheduleWatchdog(
            shouldRun = false,
            canScheduleExactAlarms = true,
            scheduleExact = { exactCalls++ },
            scheduleInexact = { inexactCalls++ },
            cancelExisting = { cancelCalls++ },
        )

        assertFalse(scheduled)
        assertEquals(0, exactCalls)
        assertEquals(0, inexactCalls)
        assertEquals(1, cancelCalls)
    }

    @Test
    fun scheduleWatchdogPrefersExactAndFallsBackToInexactWakeupWhenExactUnavailable() {
        var exactCalls = 0
        var inexactCalls = 0

        assertTrue(
            GatewayAlarmPolicy.scheduleWatchdog(
                shouldRun = true,
                canScheduleExactAlarms = true,
                scheduleExact = { exactCalls++ },
                scheduleInexact = { inexactCalls++ },
            ),
        )
        assertEquals(1, exactCalls)
        assertEquals(0, inexactCalls)

        assertTrue(
            GatewayAlarmPolicy.scheduleWatchdog(
                shouldRun = true,
                canScheduleExactAlarms = false,
                scheduleExact = { exactCalls++ },
                scheduleInexact = { inexactCalls++ },
            ),
        )
        assertEquals(1, exactCalls)
        assertEquals(1, inexactCalls)

        assertTrue(
            GatewayAlarmPolicy.scheduleWatchdog(
                shouldRun = true,
                canScheduleExactAlarms = true,
                scheduleExact = {
                    exactCalls++
                    throw SecurityException("exact alarm revoked")
                },
                scheduleInexact = { inexactCalls++ },
            ),
        )
        assertEquals(2, exactCalls)
        assertEquals(2, inexactCalls)
    }

    @Test
    fun gatewayRecoveryWakeLockPreservesBootAndRevertWhileSkippingHealthyWatchdogHeartbeats() {
        // Explicit ACTION_RECOVER (BOOT_COMPLETED or 5-min temporary card auto-revert alarm)
        // must ALWAYS acquire the 90s partial wake lock, even hours after service creation.
        assertEquals(
            RemoteGatewayForegroundService.COLD_REVIVAL_WAKE_LOCK_MS,
            RemoteGatewayForegroundService.recoveryWakeLockTimeoutMs(
                action = RemoteGatewayForegroundService.ACTION_RECOVER,
                alreadyAcquiredSinceCreate = true,
                elapsedSinceCreateMs = 5 * 60 * 60_000L,
            ),
        )
        // Watchdog heartbeat that cold-revived a killed process (arriving right after
        // MainApplication.onCreate's null-action start) acquires the 90s lock once.
        assertEquals(
            RemoteGatewayForegroundService.COLD_REVIVAL_WAKE_LOCK_MS,
            RemoteGatewayForegroundService.recoveryWakeLockTimeoutMs(
                action = RemoteGatewayForegroundService.ACTION_WATCHDOG_HEARTBEAT,
                alreadyAcquiredSinceCreate = false,
                elapsedSinceCreateMs = 25L,
            ),
        )
        // Duplicate watchdog heartbeat within the cold window or routine 15-min heartbeat
        // on an already-healthy service skips the 90s lock completely.
        assertEquals(
            0L,
            RemoteGatewayForegroundService.recoveryWakeLockTimeoutMs(
                action = RemoteGatewayForegroundService.ACTION_WATCHDOG_HEARTBEAT,
                alreadyAcquiredSinceCreate = true,
                elapsedSinceCreateMs = 500L,
            ),
        )
        assertEquals(
            0L,
            RemoteGatewayForegroundService.recoveryWakeLockTimeoutMs(
                action = RemoteGatewayForegroundService.ACTION_WATCHDOG_HEARTBEAT,
                alreadyAcquiredSinceCreate = false,
                elapsedSinceCreateMs = 15 * 60_000L,
            ),
        )
        assertEquals(
            0L,
            RemoteGatewayForegroundService.recoveryWakeLockTimeoutMs(
                action = null,
                alreadyAcquiredSinceCreate = false,
                elapsedSinceCreateMs = 5L,
            ),
        )
    }

    @Test
    fun smsInboxFallbackPollerSlowsDownWhenContentObserverIsActive() {
        assertEquals(
            60L,
            RemoteGatewayForegroundService.fallbackInboxPollIntervalSeconds(hasContentObserver = true),
        )
        assertEquals(
            15L,
            RemoteGatewayForegroundService.fallbackInboxPollIntervalSeconds(hasContentObserver = false),
        )
    }

    @Test
    fun mockLocationStandbyPolicySkipsRedundantShizukuForksAndSlowsDownScreenOff() {
        assertEquals(1_000L, MockLocationPlugin.pushIntervalMillis(isScreenInteractive = true))
        assertEquals(2_500L, MockLocationPlugin.pushIntervalMillis(isScreenInteractive = false))
        assertFalse(
            MockLocationPlugin.needsShizukuShellFallback(
                activeMode = "shizuku",
                inProcessProvidersSucceeded = setOf("gps", "network", "fused"),
            ),
        )
        assertTrue(
            MockLocationPlugin.needsShizukuShellFallback(
                activeMode = "shizuku",
                inProcessProvidersSucceeded = setOf("gps"),
            ),
        )
        assertFalse(
            MockLocationPlugin.needsShizukuShellFallback(
                activeMode = "system",
                inProcessProvidersSucceeded = emptySet(),
            ),
        )
    }

    @Test
    fun gatewayRevertAlarmUsesMonotonicClockAndStopsIdleServiceOrRecoversTempSwitchOnBoot() {
        assertEquals(
            350_000L,
            GatewayAlarm.computeTriggerElapsedRealtime(
                nowWallMs = 1_700_000_000_000L,
                deadlineWallMs = 1_700_000_300_000L,
                nowElapsedMs = 50_000L,
            ),
        )
        assertEquals(
            51_000L,
            GatewayAlarm.computeTriggerElapsedRealtime(
                nowWallMs = 1_700_000_300_000L,
                deadlineWallMs = 1_700_000_290_000L,
                nowElapsedMs = 50_000L,
            ),
        )

        assertTrue(
            GatewayBootReceiver.shouldEnsureHeadlessTempRevert(
                gatewayEnabled = false,
                smsEnabled = false,
                persistedGatewaySessionJson = """{"targetIccid":"8944100000000000002"}""",
                persistedPhysicalTempJson = null,
            ),
        )
        assertTrue(
            GatewayBootReceiver.shouldEnsureHeadlessTempRevert(
                gatewayEnabled = false,
                smsEnabled = false,
                persistedGatewaySessionJson = null,
                persistedPhysicalTempJson = """{"slotIndex":1}""",
            ),
        )
        assertFalse(
            GatewayBootReceiver.shouldEnsureHeadlessTempRevert(
                gatewayEnabled = false,
                smsEnabled = false,
                persistedGatewaySessionJson = "   ",
                persistedPhysicalTempJson = "",
            ),
        )
        assertFalse(
            GatewayBootReceiver.shouldEnsureHeadlessTempRevert(
                gatewayEnabled = true,
                smsEnabled = false,
                persistedGatewaySessionJson = """{"targetIccid":"8944100000000000002"}""",
                persistedPhysicalTempJson = null,
            ),
        )

        assertTrue(
            SmsRelayPlugin.shouldStopServiceOnCancelRevert(
                gatewayEnabled = false,
                smsEnabled = false,
            ),
        )
        assertFalse(
            SmsRelayPlugin.shouldStopServiceOnCancelRevert(
                gatewayEnabled = false,
                smsEnabled = true,
            ),
        )

        var fgsStarts = 0
        var headlessFallbacks = 0
        GatewayBootReceiver.dispatchBootTempRecovery(
            startForegroundRecovery = { fgsStarts++ },
            ensureHeadlessEngine = { headlessFallbacks++ },
        )
        assertEquals(1, fgsStarts)
        assertEquals(0, headlessFallbacks)

        GatewayBootReceiver.dispatchBootTempRecovery(
            startForegroundRecovery = {
                fgsStarts++
                throw IllegalStateException("fgs blocked")
            },
            ensureHeadlessEngine = { headlessFallbacks++ },
        )
        assertEquals(2, fgsStarts)
        assertEquals(1, headlessFallbacks)
    }

    @Test
    fun scheduleRevertWakeupFallsBackToIdleWakeupWhenExactAlarmUnavailableAndPulsesDart() {
        var exactCalls = 0
        var inexactCalls = 0

        // Exact alarm available -> uses exact wakeup.
        assertTrue(
            GatewayAlarmPolicy.scheduleRevertWakeup(
                canScheduleExactAlarms = true,
                scheduleExact = { exactCalls++ },
                scheduleInexact = { inexactCalls++ },
            ),
        )
        assertEquals(1, exactCalls)
        assertEquals(0, inexactCalls)

        // Android 12+ without SCHEDULE_EXACT_ALARM -> falls back to setAndAllowWhileIdle
        // so Doze still wakes the existing process/engine to revert the 5-min card!
        assertTrue(
            GatewayAlarmPolicy.scheduleRevertWakeup(
                canScheduleExactAlarms = false,
                scheduleExact = { exactCalls++ },
                scheduleInexact = { inexactCalls++ },
            ),
        )
        assertEquals(1, exactCalls)
        assertEquals(1, inexactCalls)

        // SecurityException on exact alarm -> falls back to idle wakeup cleanly.
        assertTrue(
            GatewayAlarmPolicy.scheduleRevertWakeup(
                canScheduleExactAlarms = true,
                scheduleExact = {
                    exactCalls++
                    throw SecurityException("revoked")
                },
                scheduleInexact = { inexactCalls++ },
            ),
        )
        assertEquals(2, exactCalls)
        assertEquals(2, inexactCalls)

        assertTrue(
            RemoteGatewayForegroundService.shouldNotifyDartRecoveryPulse(
                RemoteGatewayForegroundService.ACTION_RECOVER,
            ),
        )
        assertTrue(
            RemoteGatewayForegroundService.shouldNotifyDartRecoveryPulse(
                RemoteGatewayForegroundService.ACTION_WATCHDOG_HEARTBEAT,
            ),
        )
        assertFalse(
            RemoteGatewayForegroundService.shouldNotifyDartRecoveryPulse(null),
        )
    }
}
