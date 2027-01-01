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

    @Test
    fun widgetResources_separateUrgentBadgeAndProtectColorsFromR8Shrinker() {
        val projectDir = java.io.File(System.getProperty("user.dir") ?: ".")
        val resDir = sequenceOf(
            java.io.File(projectDir, "src/main/res"),
            java.io.File(projectDir, "app/src/main/res"),
            java.io.File(projectDir, "android/app/src/main/res"),
        ).first { it.isDirectory }

        val keepXml = java.io.File(resDir, "raw/keep.xml").readText()
        assertTrue(
            "keep.xml must keep @color/pilot_widget_* so R8 resource shrinker does not strip dynamic RemoteViews.setColor IDs",
            keepXml.contains("@color/pilot_widget_*"),
        )
        assertTrue(
            "keep.xml must keep @drawable/keepalive_widget_badge_urgent_bg",
            keepXml.contains("@drawable/keepalive_widget_badge_urgent_bg"),
        )

        val lightColors = java.io.File(resDir, "values/colors.xml").readText()
        assertTrue(
            "Light pilot_widget_text_tertiary must be #FF5B6B82 (>= 4.6:1 contrast on white)",
            lightColors.contains("""<color name="pilot_widget_text_tertiary">#FF5B6B82</color>"""),
        )
        assertTrue(
            "Light widget colors must define pilot_widget_badge_urgent_bg",
            lightColors.contains("pilot_widget_badge_urgent_bg"),
        )

        val urgentDrawable = java.io.File(resDir, "drawable/keepalive_widget_badge_urgent_bg.xml")
        assertTrue("keepalive_widget_badge_urgent_bg.xml must exist", urgentDrawable.isFile)
        assertEquals(
            R.drawable.keepalive_widget_badge_bg,
            KeepAliveWidgetProvider.badgeBackgroundRes(urgent = false),
        )
        assertTrue(
            "Urgent state must switch widget badge background resource away from neutral badge bg",
            KeepAliveWidgetProvider.badgeBackgroundRes(urgent = true) != R.drawable.keepalive_widget_badge_bg,
        )
    }
}
