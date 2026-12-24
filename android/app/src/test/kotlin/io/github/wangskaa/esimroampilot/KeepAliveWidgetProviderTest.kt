package io.github.wangskaa.esimroampilot

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KeepAliveWidgetProviderTest {
    @Test
    fun parseState_emptyInputShowsOnboardingPrompt() {
        val state = KeepAliveWidgetProvider.parseState(null)
        assertEquals("待录入", state.badge)
        assertFalse(state.urgent)
        assertEquals(1, state.lines.size)
    }

    @Test
    fun parseState_rendersUrgentCardsAndBalances() {
        val json = """
            {
              "totalCards": 2,
              "expiredCount": 1,
              "expiring7DaysCount": 1,
              "dormantCount": 3,
              "updatedAtMs": 1798000000000,
              "items": [
                {"iccid": "89441501", "label": "UK VOXI", "daysLeft": -2, "balanceText": "GBP 10.00"},
                {"iccid": "89442002", "label": "Three UK", "daysLeft": 5, "balanceText": "GBP 5.00"}
              ]
            }
        """.trimIndent()
        val state = KeepAliveWidgetProvider.parseState(json)
        assertTrue(state.urgent)
        assertTrue(state.badge.contains("已过期 1"))
        assertEquals(2, state.lines.size)
        assertTrue(state.lines[0].contains("UK VOXI"))
        assertTrue(state.lines[0].contains("已过期 2天"))
        assertTrue(state.lines[0].contains("GBP 10.00"))
        assertTrue(state.footer.contains("待激活库 3 张"))
    }
}
