package io.github.wangskaa.esimroampilot

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class TelegramBotClientTest {
    @Test
    fun discoversOnlyPrivateStartFromThatSameUser() {
        val response = """
            {
              "ok": true,
              "result": [
                {"message":{"chat":{"id":-1001,"type":"supergroup"},"from":{"id":91},"text":"/start"}},
                {"message":{"chat":{"id":42,"type":"private"},"from":{"id":41,"is_bot":false},"text":"/start"}},
                {"message":{"chat":{"id":42,"type":"private"},"from":{"id":42,"is_bot":false,"username":"nexus_owner"},"text":"/start"}}
              ]
            }
        """.trimIndent()

        val chat = TelegramBotClient.parsePrivateStartChat(response)

        assertNotNull(chat)
        assertEquals("42", chat!!.chatId)
        assertEquals("@nexus_owner", chat.displayName)
    }

    @Test
    fun ignoresPrivateUpdatesWithoutStartCommand() {
        val response = """
            {"ok":true,"result":[
              {"message":{"chat":{"id":42,"type":"private"},"from":{"id":42,"is_bot":false},"text":"hello"}},
              {"message":{"chat":{"id":43,"type":"private"},"from":{"id":43,"is_bot":true},"text":"/start"}}
            ]}
        """.trimIndent()

        assertNull(TelegramBotClient.parsePrivateStartChat(response))
    }


    @Test
    fun longSmsIsSplitWithoutLossOrBrokenSurrogatePairs() {
        val body = "A".repeat(3990) + "😀" + "B".repeat(100)

        val messages = TelegramBotClient.smsMessages("+3725550100", body)

        assertTrue(messages.size > 1)
        assertTrue(messages.all { it.length <= 4000 })
        val bodies = messages.map { it.substringAfter("\n\n") }
        assertFalse(bodies.any { it.isNotEmpty() && Character.isHighSurrogate(it.last()) })
        assertFalse(bodies.any { it.isNotEmpty() && Character.isLowSurrogate(it.first()) })
        assertEquals(body, bodies.joinToString(""))
    }

    @Test
    fun acceptsExplicitPrivateGroupAndChannelDestinations() {
        listOf("123456", "-123456", "-1001234567890").forEach { id ->
            assertEquals(id, TelegramChatIdValidator.normalize(" $id "))
        }
    }

    @Test
    fun rejectsMalformedZeroAndOverflowDestinations() {
        listOf("", "0", "-0", "+123", "01", "-01", "12 34", "9223372036854775808", "-9223372036854775809").forEach { id ->
            assertThrows(IllegalArgumentException::class.java) { TelegramChatIdValidator.normalize(id) }
        }
    }

    @Test
    fun smsAboveOldReceiverLimitPreservesEveryCharacterAndOrigin() {
        val body = "验证码 😀 123456 ".repeat(800)
        val origin = SmsRelayOrigin(subscriptionId = 7, slotIndex = 1, carrierName = "Test Carrier")
        val parts = TelegramBotClient.smsMessages("10086", body, origin)
        assertEquals(body, parts.joinToString("") { it.substringAfter("\n\n") })
        assertTrue(parts.all { it.length <= 4000 && it.startsWith(origin.label + "\n") })
    }

    @Test
    fun missingSimMetadataDoesNotPretendToBeSimOne() {
        assertEquals("[SIM unknown]", SmsRelayOrigin().label)
        assertEquals("[SIM 1 · subId 7]", SmsRelayOrigin(7, 0).label)
        assertEquals("[SIM 2 · subId 8 · Carrier name]", SmsRelayOrigin(8, 1, "Carrier\nname").label)
    }

    @Test
    fun senderTruncationDoesNotBreakSurrogatePair() {
        val part = TelegramBotClient.smsMessages("A".repeat(255) + "😀", "123456").single()
        assertFalse(part.any { Character.isSurrogate(it) })
        assertTrue(part.endsWith("\n\n123456"))
    }

    @Test
    fun extractsOtpAndFormatsHtmlClickToCopyCode() {
        assertEquals("G-482910", TelegramBotClient.extractOtp("Your Google verification code is G-482910. Do not share."))
        assertEquals("4821", TelegramBotClient.extractOtp("Your code is 4821. Order #123456"))
        assertEquals("4821", TelegramBotClient.extractOtp("Your verification code for Telegram is 4821. Order #123456"))
        assertEquals("5829", TelegramBotClient.extractOtp("Shipping postcode 10001, login code is 5829"))
        assertEquals("839204", TelegramBotClient.extractOtp("[106901] Your verification code is 839204."))
        assertEquals("4829", TelegramBotClient.extractOtp("[10086] Your login code is 4829."))
        assertEquals("123456", TelegramBotClient.extractOtp("OTP: e-123456"))
        assertNull(TelegramBotClient.extractOtp("您的信用卡消费 ¥1288 元，余额 5600.00 元"))
        assertEquals("482910", TelegramBotClient.stripOtpPrefix("G-482910"))
        assertEquals("839201", TelegramBotClient.extractOtp("【招商银行】您的动态验证码为：839201，5分钟内有效。"))
        assertEquals("7482", TelegramBotClient.extractOtp("2026年11月登录PIN码 7482"))
        assertNull(TelegramBotClient.extractOtp("Hello world in 2026!"))

        val origin = SmsRelayOrigin(8, 1, "Elisa <EE>")
        val html = TelegramBotClient.htmlSmsMessages("Google&Co", "Code: 654321 <fast>", origin).single()
        assertTrue(html.contains("<blockquote>"))
        assertTrue(html.contains("<code>654321</code>"))
        assertTrue(html.contains("Elisa &lt;EE&gt;"))
        assertTrue(html.contains("Google&amp;Co"))
        assertTrue(html.contains("&lt;fast&gt;"))

        val prefixedHtml = TelegramBotClient.htmlSmsMessages(
            "Google",
            "Your Google verification code is G-482910.",
            origin,
        ).single()
        assertTrue(prefixedHtml.contains("[ G-482 • 910 ]"))
        assertTrue(prefixedHtml.contains("<code>482910</code>"))
    }

    @Test
    fun buildsNativeZeroLatencyCopyTextButtonAndTwoColumnActionRow() {
        val otpMarkup = TelegramBotClient.buildQuickActionMarkup("482910")
        val rows = otpMarkup.getJSONArray("inline_keyboard")
        assertEquals(2, rows.length())

        val firstRow = rows.getJSONArray(0)
        assertEquals(1, firstRow.length())
        val copyBtn = firstRow.getJSONObject(0)
        assertTrue(copyBtn.getString("text").contains("482910"))
        assertEquals("success", copyBtn.getString("style"))
        assertEquals("482910", copyBtn.getJSONObject("copy_text").getString("text"))

        val stripped = TelegramBotClient.stripButtonStyles(otpMarkup)
        assertNotNull(stripped)
        assertFalse(
            stripped!!.getJSONArray("inline_keyboard").getJSONArray(0).getJSONObject(0).has("style"),
        )

        val secondRow = rows.getJSONArray(1)
        assertEquals(2, secondRow.length())
        assertEquals("cmd:back", secondRow.getJSONObject(0).getString("callback_data"))
        assertEquals("cmd:list", secondRow.getJSONObject(1).getString("callback_data"))

        val plainMarkup = TelegramBotClient.buildQuickActionMarkup(null)
        assertEquals(1, plainMarkup.getJSONArray("inline_keyboard").length())

        val callHtml = TelegramBotClient.formatCallAlertHtml("+447835389244", SmsRelayOrigin(7, 0, "VOXI"))
        assertTrue(callHtml.contains("SimPilot · 呼入来电提醒"))
        assertTrue(callHtml.contains("<blockquote>"))
        assertTrue(callHtml.contains("<code>+447835389244</code>"))
    }

    @Test
    fun matchesSharedFourEndOtpCorpus() {
        val candidates = listOf(
            java.io.File("../../test/fixtures/otp_shared_cases.json"),
            java.io.File("../test/fixtures/otp_shared_cases.json"),
            java.io.File("test/fixtures/otp_shared_cases.json"),
        )
        val fixtureFile = candidates.firstOrNull { it.isFile }
        assertNotNull("otp_shared_cases.json must exist", fixtureFile)
        val root = JSONObject(fixtureFile!!.readText(Charsets.UTF_8))

        val extractArr = root.getJSONArray("extract")
        for (i in 0 until extractArr.length()) {
            val obj = extractArr.getJSONObject(i)
            val body = obj.getString("body")
            val expected = if (obj.isNull("otp")) null else obj.getString("otp")
            assertEquals("Kotlin extractOtp mismatch for: $body", expected, TelegramBotClient.extractOtp(body))
        }

        val stripArr = root.getJSONArray("stripPrefix")
        for (i in 0 until stripArr.length()) {
            val obj = stripArr.getJSONObject(i)
            assertEquals(obj.getString("digits"), TelegramBotClient.stripOtpPrefix(obj.getString("raw")))
        }
    }
}
