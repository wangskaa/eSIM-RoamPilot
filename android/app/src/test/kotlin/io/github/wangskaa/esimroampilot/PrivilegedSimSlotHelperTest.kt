package io.github.wangskaa.esimroampilot

import android.telephony.TelephonyManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PrivilegedSimSlotHelperTest {
    @Test
    fun splitSlotPropertyReadsPerSlotRadioValues() {
        assertEquals("vodafone.de", PrivilegedSimSlotHelper.splitSlotProperty("vodafone.de,Skinny", 0))
        assertEquals("Skinny", PrivilegedSimSlotHelper.splitSlotProperty("vodafone.de,Skinny", 1))
        assertNull(PrivilegedSimSlotHelper.splitSlotProperty("vodafone.de,", 1))
        assertNull(PrivilegedSimSlotHelper.splitSlotProperty("vodafone.de,Skinny", 2))
    }

    @Test
    fun parsePlmnHandles2And3DigitMnc() {
        assertEquals("530" to "05", PrivilegedSimSlotHelper.parsePlmn("53005"))
        assertEquals("310" to "260", PrivilegedSimSlotHelper.parsePlmn("310260"))
        assertNull(PrivilegedSimSlotHelper.parsePlmn(""))
        assertNull(PrivilegedSimSlotHelper.parsePlmn("530"))
    }

    @Test
    fun stripTrailingBcdPaddingRemovesFWithoutAlteringDigits() {
        assertEquals(
            "8964052040000001234",
            PrivilegedSimSlotHelper.stripTrailingBcdPadding("8964052040000001234F"),
        )
        assertEquals(
            "89441000400316802273",
            PrivilegedSimSlotHelper.stripTrailingBcdPadding("89441000400316802273"),
        )
        assertNull(PrivilegedSimSlotHelper.stripTrailingBcdPadding("   "))
    }

    @Test
    fun isCardPhysicallyPresentDistinguishesPoweredOffCardFromEmptyTray() {
        // Powered-off physical SIM in slot 2 reports NOT_READY in gsm.sim.state
        assertTrue(
            PrivilegedSimSlotHelper.isCardPhysicallyPresent(
                TelephonyManager.SIM_STATE_UNKNOWN,
                "NOT_READY",
            ),
        )
        assertTrue(
            PrivilegedSimSlotHelper.isCardPhysicallyPresent(
                TelephonyManager.SIM_STATE_READY,
                "LOADED",
            ),
        )
        // Empty SIM tray reports ABSENT
        assertFalse(
            PrivilegedSimSlotHelper.isCardPhysicallyPresent(
                TelephonyManager.SIM_STATE_ABSENT,
                "ABSENT",
            ),
        )
        assertFalse(
            PrivilegedSimSlotHelper.isCardPhysicallyPresent(
                TelephonyManager.SIM_STATE_ABSENT,
                null,
            ),
        )
    }
}
