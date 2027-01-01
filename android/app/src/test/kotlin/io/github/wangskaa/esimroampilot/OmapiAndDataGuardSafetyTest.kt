package io.github.wangskaa.esimroampilot

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OmapiAndDataGuardSafetyTest {
    @Test
    fun simStatePolicy_ignoresSteadyStateBroadcastsAndActiveProfileSwitch() {
        for (steady in listOf("READY", "IMSI", "LOADED", "UNKNOWN", "", "PIN_REQUIRED")) {
            assertEquals(
                "Steady state $steady must not tear down open ISD-R/USIM channels",
                OmapiSimStateCleanupDecision.None,
                OmapiSimStateCleanupPolicy.decideCleanupTarget(
                    state = steady,
                    slotIndex = 0,
                    profileSwitchInProgress = false,
                ),
            )
        }

        // Even ABSENT/NOT_READY during an explicit profileSwitchInProgress window
        // must not race cleanup against the active switch transaction.
        assertEquals(
            OmapiSimStateCleanupDecision.None,
            OmapiSimStateCleanupPolicy.decideCleanupTarget(
                state = "NOT_READY",
                slotIndex = 0,
                profileSwitchInProgress = true,
            ),
        )
    }

    @Test
    fun simStatePolicy_scopesCardLossCleanupStrictlyToAffectedSlot() {
        // SIM 2 (slotIndex = 1) resetting or absent must ONLY clean SIM2,
        // leaving SIM 1's active ES8+ download or VoWiFi EAP-AKA channel intact.
        assertEquals(
            OmapiSimStateCleanupDecision.SingleReader("SIM2"),
            OmapiSimStateCleanupPolicy.decideCleanupTarget(
                state = "ABSENT",
                slotIndex = 1,
                profileSwitchInProgress = false,
            ),
        )
        assertEquals(
            OmapiSimStateCleanupDecision.SingleReader("SIM1"),
            OmapiSimStateCleanupPolicy.decideCleanupTarget(
                state = "CARD_IO_ERROR",
                slotIndex = 0,
                profileSwitchInProgress = false,
            ),
        )
        assertEquals(
            OmapiSimStateCleanupDecision.AllReaders,
            OmapiSimStateCleanupPolicy.decideCleanupTarget(
                state = "NOT_READY",
                slotIndex = null,
                profileSwitchInProgress = false,
            ),
        )
    }

    @Test
    fun dataGuardRootFallback_refusesToKillDefaultDataBackhaulOnSecondarySlot() {
        // SIM 1 (subId=1) is Default Data carrying remote Telegram/Tailscale internet;
        // SIM 2 (subId=2) is the secondary eSIM slot being temporarily switched.
        assertFalse(
            CellularDataGuardianPolicy.canFallbackToGlobalSvcData(
                targetSubscriptionId = 2,
                defaultDataSubscriptionId = 1,
            ),
        )
        assertFalse(
            CellularDataGuardianPolicy.canFallbackToGlobalSvcData(
                targetSubscriptionId = 2,
                defaultDataSubscriptionId = -1,
            ),
        )
        assertTrue(
            CellularDataGuardianPolicy.canFallbackToGlobalSvcData(
                targetSubscriptionId = 1,
                defaultDataSubscriptionId = 1,
                enabled = false,
            ),
        )
        // Post-revert SIM REFRESH window: defaultDataSubscriptionId is briefly -1,
        // so `svc data enable` must be permitted to restore connectivity, while
        // secondary slot restore when defaultDataSubId == 1 must stay blocked.
        assertTrue(
            CellularDataGuardianPolicy.canFallbackToGlobalSvcData(
                targetSubscriptionId = 1,
                defaultDataSubscriptionId = -1,
                enabled = true,
            ),
        )
        assertFalse(
            CellularDataGuardianPolicy.canFallbackToGlobalSvcData(
                targetSubscriptionId = 2,
                defaultDataSubscriptionId = 1,
                enabled = true,
            ),
        )
    }
}
