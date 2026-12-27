package io.github.wangskaa.esimroampilot

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmsWatchdogCursorAndDedupTest {
    @Test
    fun resolveRestoredSmsCursorSeedsLatestOnFirstEnableAndPreservesGapOnRevival() {
        // First enable (no persisted cursor): seed to latest _id so historic SMS are not replayed
        assertEquals(
            500L,
            RemoteGatewayForegroundService.resolveRestoredSmsCursor(
                persistedCursorId = -1L,
                currentLatestInboxId = 500L,
            ),
        )
        // Watchdog cold revival after OEM kill: keep 500L so _id 501..503 are scanned and recovered
        assertEquals(
            500L,
            RemoteGatewayForegroundService.resolveRestoredSmsCursor(
                persistedCursorId = 500L,
                currentLatestInboxId = 503L,
            ),
        )
        // Inbox wiped/restored to lower _id: clamp cursor back to currentLatestInboxId
        assertEquals(
            12L,
            RemoteGatewayForegroundService.resolveRestoredSmsCursor(
                persistedCursorId = 500L,
                currentLatestInboxId = 12L,
            ),
        )
    }

    @Test
    fun recoveryAndHeartbeatActionsTriggerImmediateInboxScanWith20MinuteLookback() {
        assertTrue(
            RemoteGatewayForegroundService.shouldTriggerImmediateInboxScan(
                RemoteGatewayForegroundService.ACTION_RECOVER,
            ),
        )
        assertTrue(
            RemoteGatewayForegroundService.shouldTriggerImmediateInboxScan(
                RemoteGatewayForegroundService.ACTION_WATCHDOG_HEARTBEAT,
            ),
        )
        assertFalse(RemoteGatewayForegroundService.shouldTriggerImmediateInboxScan(null))
        assertTrue(
            RemoteGatewayForegroundService.INBOX_SCAN_LOOKBACK_MS >
                GatewayWatchdogAlarm.HEARTBEAT_INTERVAL_MS,
        )
    }

    @Test
    fun oneToOneInboxIdClaimPreventsBroadcastDuplicateWithoutSwallowingResentIdenticalOtp() {
        var history = JSONArray()
        val t0 = 1_760_000_000_000L

        // 1. SMS_RECEIVED broadcast arrives first (no inboxId yet)
        val firstBroadcast = SmsRelayStore.evaluateAndRecordIncomingJson(
            existingArr = history,
            sender = "Google",
            body = "G-482910 is your Google verification code.",
            receivedAtMillis = t0,
            dedupWindowMillis = 1_500L,
            inboxId = null,
        )
        assertNotNull(firstBroadcast.newEntryId)
        history = firstBroadcast.updatedHistory!!

        // 2. ContentObserver scans inbox _id = 501 700ms later -> claims firstBroadcast 1-to-1 (no duplicate)
        val firstInboxScan = SmsRelayStore.evaluateAndRecordIncomingJson(
            existingArr = history,
            sender = "Google",
            body = "G-482910 is your Google verification code.",
            receivedAtMillis = t0 + 700L,
            dedupWindowMillis = RemoteGatewayForegroundService.INBOX_DEDUP_WINDOW_MS,
            inboxId = 501L,
        )
        assertNull(firstInboxScan.newEntryId)
        assertNotNull(firstInboxScan.updatedHistory)
        history = firstInboxScan.updatedHistory!!
        assertEquals(501L, history.getJSONObject(0).getLong("inboxId"))

        // 3. Re-scanning the same _id = 501 after watchdog revival is strictly ignored
        val duplicateRevivalScan = SmsRelayStore.evaluateAndRecordIncomingJson(
            existingArr = history,
            sender = "Google",
            body = "G-482910 is your Google verification code.",
            receivedAtMillis = t0 + 700L,
            dedupWindowMillis = RemoteGatewayForegroundService.INBOX_DEDUP_WINDOW_MS,
            inboxId = 501L,
        )
        assertNull(duplicateRevivalScan.newEntryId)

        // 4. User clicks "Resend Code" 20s later (still within 60s!) and OEM blocks broadcast;
        //    inbox receives a genuinely new row _id = 502 with the identical OTP text -> MUST deliver!
        val secondResendInboxScan = SmsRelayStore.evaluateAndRecordIncomingJson(
            existingArr = history,
            sender = "Google",
            body = "G-482910 is your Google verification code.",
            receivedAtMillis = t0 + 20_000L,
            dedupWindowMillis = RemoteGatewayForegroundService.INBOX_DEDUP_WINDOW_MS,
            inboxId = 502L,
        )
        assertNotNull(secondResendInboxScan.newEntryId)
        history = secondResendInboxScan.updatedHistory!!
        assertEquals(2, history.length())

        // 5. If a delayed SMS_RECEIVED broadcast for _id = 502 arrives 500ms after the inbox scan,
        //    it claims broadcastClaimed=true on _id = 502 instead of sending a duplicate.
        val lateBroadcastFor502 = SmsRelayStore.evaluateAndRecordIncomingJson(
            existingArr = history,
            sender = "Google",
            body = "G-482910 is your Google verification code.",
            receivedAtMillis = t0 + 20_500L,
            dedupWindowMillis = 1_500L,
            inboxId = null,
        )
        assertNull(lateBroadcastFor502.newEntryId)
    }

    @Test
    fun certificateAndExitDiagnosticsSummariesStayCompactAndSafeFromIdRedactor() {
        assertEquals(
            "0 signers",
            CertificatePlugin.summarizeSha1HashesForDiagnostics(emptyList()),
        )
        assertEquals(
            "3 signer(s) [8901ABCD…8902EF01, 11223344…AABBCCDD, 55667788…EEFF0011]",
            CertificatePlugin.summarizeSha1HashesForDiagnostics(
                listOf(
                    "8901abcd0000000000000000000000008902ef01",
                    "11:22:33:44:55:66:77:88:99:00:aa:bb:cc:dd:ee:ff:aa:bb:cc:dd",
                    "55667788990011223344556677889900EEFF0011",
                ),
            ),
        )
        val exitLine = formatApplicationExitSummary(
            reason = 10,
            status = 0,
            timestampMillis = 1_760_000_000_000L,
            description = "killed by OEM\ntask manager",
        )
        assertTrue(exitLine.contains("reason=USER_REQUESTED(10)"))
        assertTrue(exitLine.contains("note=\"killed by OEM task manager\""))
    }
}
