package io.github.wangskaa.esimroampilot

import org.json.JSONObject
import java.io.InputStream
import java.io.InputStreamReader
import java.net.URL
import java.nio.charset.StandardCharsets
import javax.net.ssl.HttpsURLConnection

internal data class TelegramPrivateChat(
    val chatId: String,
    val displayName: String,
)

internal class TelegramBotException(val errorCode: String) : Exception(errorCode)

internal object TelegramBotClient {
    private const val MAX_TOKEN_BYTES = 4096
    private const val MAX_RESPONSE_CHARS = 64 * 1024
    private const val MAX_MESSAGE_UTF16_UNITS = 4000
    private const val CONNECT_TIMEOUT_MILLIS = 5000
    private const val READ_TIMEOUT_MILLIS = 5000
    private const val UPDATES_METHOD =
        "getUpdates?limit=50&timeout=0&allowed_updates=%5B%22message%22%5D"
    private val tokenPattern = Regex("^[0-9]+:[A-Za-z0-9_-]+$")
    private val startCommandPattern = Regex("^/start(?:@[A-Za-z0-9_]+)?(?:\\s|$)")
    private val keywordOtpPattern = Regex(
        "(?:验证码|驗證碼|动态码|校验码|安全码|认证码|認証コード|確認コード|코드|(?<![A-Za-z])(?:verification\\s*code|security\\s*code|auth(?:entication)?\\s*code|confirmation\\s*code|login\\s*code|passcode|one-time\\s*password|otp|pin|code)\\b)[^\\d\\r\\n]{0,20}?((?:(?<![A-Za-z])[A-Z]-)?[0-9]{4,8})(?![0-9])",
        RegexOption.IGNORE_CASE,
    )
    private val prefixOtpPattern = Regex("\\b([A-Z]-[0-9]{4,8})\\b")
    private val standaloneDigitsPattern = Regex("(?<![0-9+¥￥$€£₩#.-])([0-9]{4,8})(?![0-9%元圆块角分]|\\.[0-9])")
    private val currencyPrefixGuard = Regex("(?:[¥￥$€£₩#]|尾号|尾號|ending\\s+in|(?:\\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD|NT\\$)))\\s*$", RegexOption.IGNORE_CASE)
    private val currencySuffixGuard = Regex("^\\s*(?:元|圆|块|角|分|\\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD)\\b)", RegexOption.IGNORE_CASE)
    fun discoverPrivateChat(rawToken: String): TelegramPrivateChat {
        val token = normalizeToken(rawToken)
        val response = execute(token, UPDATES_METHOD, null)
        return parsePrivateStartChat(response.toString())
            ?: throw TelegramBotException("private_chat_not_found")
    }

    fun sendSms(
        rawToken: String,
        rawChatId: String,
        sender: String,
        body: String,
        origin: SmsRelayOrigin = SmsRelayOrigin(),
    ) {
        val token = normalizeToken(rawToken)
        val chatId = TelegramChatIdValidator.normalize(rawChatId).toLong()
        val otp = extractOtp(body)
        val chunks = htmlSmsMessages(sender, body, origin, otp)
        chunks.forEachIndexed { index, htmlText ->
            val isLast = index == chunks.lastIndex
            sendHtmlText(
                token = token,
                chatId = chatId,
                htmlText = htmlText,
                replyMarkup = if (isLast) buildQuickActionMarkup(otp = otp) else null,
            )
        }
    }

    fun sendCallAlert(
        rawToken: String,
        rawChatId: String,
        caller: String,
        origin: SmsRelayOrigin = SmsRelayOrigin(),
    ) {
        val token = normalizeToken(rawToken)
        val chatId = TelegramChatIdValidator.normalize(rawChatId).toLong()
        val cleanCaller = caller.replace('\n', ' ').replace('\r', ' ').trim()
        val copyableCaller = cleanCaller
            .substring(0, safeChunkEnd(cleanCaller, 0, 64))
            .takeIf { it.isNotEmpty() }
        val html = formatCallAlertHtml(caller, origin)
        sendHtmlText(
            token = token,
            chatId = chatId,
            htmlText = html,
            replyMarkup = buildCallAlertMarkup(copyableCaller),
        )
    }

    private fun clipDisplay(value: String, maxChars: Int = 44): String {
        if (value.length <= maxChars) return value
        val end = safeChunkEnd(value, 0, (maxChars - 1).coerceAtLeast(1))
        return value.substring(0, end) + "…"
    }

    internal fun formatCallAlertHtml(
        caller: String,
        origin: SmsRelayOrigin = SmsRelayOrigin(),
    ): String {
        val singleLineCaller = caller.replace('\n', ' ').replace('\r', ' ').trim().ifEmpty { "未知号码" }
        val safeCaller = escapeHtml(clipDisplay(singleLineCaller, 44))
        val safeOrigin = escapeHtml(clipDisplay(origin.label, 44))
        return buildString {
            append("📞 <b>SimPilot · 呼入来电提醒</b>  <code>🟢 RINGING</code>\n")
            append("<blockquote>")
            append("💳 <b>来源通道：</b><code>").append(safeOrigin).append("</code>\n")
            append("📱 <b>主叫号码：</b><code>").append(safeCaller).append("</code>")
            append("</blockquote>")
        }
    }

    private fun normalizeMatchedOtp(raw: String): String {
        if (raw.length > 2 && raw[1] == '-' && (raw[0] < 'A' || raw[0] > 'Z')) {
            return raw.substring(2)
        }
        return raw
    }

    internal fun stripOtpPrefix(raw: String): String {
        val clean = raw.trim()
        if (clean.length > 2 && clean[1] == '-' &&
            ((clean[0] in 'A'..'Z') || (clean[0] in 'a'..'z'))
        ) {
            return clean.substring(2)
        }
        return clean
    }

    internal fun extractOtp(body: String): String? {
        keywordOtpPattern.find(body)?.groupValues?.getOrNull(1)?.takeIf { it.isNotEmpty() }?.let {
            return normalizeMatchedOtp(it)
        }
        prefixOtpPattern.find(body)?.groupValues?.getOrNull(1)?.takeIf { it.isNotEmpty() }?.let {
            return it
        }
        val candidates = standaloneDigitsPattern.findAll(body)
            .filterNot { match ->
                val before = body.substring(0, match.range.first)
                val after = body.substring(match.range.last + 1)
                currencyPrefixGuard.containsMatchIn(before) || currencySuffixGuard.containsMatchIn(after)
            }
            .map { it.groupValues[1] }
            .filterNot { token ->
                token.length == 4 && token.toIntOrNull()?.let { it in 1990..2035 } == true
            }
            .toList()
        if (candidates.isEmpty()) return null
        return candidates.firstOrNull { it.length == 6 } ?: candidates.first()
    }

    internal fun escapeHtml(value: String): String = buildString(value.length + 16) {
        for (ch in value) {
            when (ch) {
                '&' -> append("&amp;")
                '<' -> append("&lt;")
                '>' -> append("&gt;")
                else -> append(ch)
            }
        }
    }

    internal fun formatSplitOtpCabin(rawOtp: String): String {
        val clean = rawOtp.trim()
        if (clean.length < 4) return clean
        val dashIdx = clean.indexOf('-')
        if (dashIdx > 0 && dashIdx < clean.length - 1) {
            val prefix = clean.substring(0, dashIdx + 1)
            val digits = clean.substring(dashIdx + 1)
            if (digits.length >= 4) {
                val mid = (digits.length + 1) / 2
                return "$prefix${digits.substring(0, mid)} • ${digits.substring(mid)}"
            }
        }
        val mid = (clean.length + 1) / 2
        return "${clean.substring(0, mid)} • ${clean.substring(mid)}"
    }

    internal fun htmlSmsMessages(
        sender: String,
        body: String,
        origin: SmsRelayOrigin = SmsRelayOrigin(),
        preExtractedOtp: String? = null,
    ): List<String> {
        val otp = preExtractedOtp ?: extractOtp(body)
        val singleLineSender = sender.replace('\n', ' ').replace('\r', ' ')
        val escapedLabel = escapeHtml(clipDisplay(origin.label, 44))
        val escapedSender = escapeHtml(clipDisplay(singleLineSender, 44))
        val firstHeader = buildString {
            append("📩 <b>SimPilot · 收到新短信</b>")
            if (otp != null) {
                append("  <code>🔑 OTP</code>")
            } else {
                append("  <code>🟢 NEW SMS</code>")
            }
            append("\n<blockquote>")
            append("💳 <b>来源通道：</b><code>").append(escapedLabel).append("</code>\n")
            append("👤 <b>发件号码：</b><code>").append(escapedSender).append("</code>")
            if (otp != null) {
                val pureDigits = stripOtpPrefix(otp)
                append("\n🔑 <b>验证码舱：[ ")
                    .append(escapeHtml(formatSplitOtpCabin(otp)))
                    .append(" ]</b>  <code>")
                    .append(escapeHtml(pureDigits))
                    .append("</code>")
            }
            append("</blockquote>\n\n")
        }
        val contHeader = buildString {
            append("📩 <b>SimPilot · 收到新短信</b> <i>(续)</i>\n")
            append("<blockquote>")
            append("💳 <b>来源通道：</b><code>").append(escapedLabel).append("</code>\n")
            append("👤 <b>发件号码：</b><code>").append(escapedSender).append("</code>")
            append("</blockquote>\n\n")
        }
        if (body.isEmpty()) return listOf(firstHeader)

        val messages = mutableListOf<String>()
        var offset = 0
        while (offset < body.length) {
            val header = if (messages.isEmpty()) firstHeader else contHeader
            val budget = MAX_MESSAGE_UTF16_UNITS - header.length
            if (budget <= 0) throw TelegramBotException("message_too_large")
            val chunk = StringBuilder(minOf(budget, (body.length - offset) + 16))
            val startOffset = offset
            while (offset < body.length) {
                val ch = body[offset]
                val nextIndex = if (Character.isHighSurrogate(ch) &&
                    offset + 1 < body.length &&
                    Character.isLowSurrogate(body[offset + 1])
                ) {
                    offset + 2
                } else {
                    offset + 1
                }
                val piece = when {
                    nextIndex - offset == 2 -> body.substring(offset, nextIndex)
                    ch == '&' -> "&amp;"
                    ch == '<' -> "&lt;"
                    ch == '>' -> "&gt;"
                    else -> ch.toString()
                }
                if (chunk.length + piece.length > budget) {
                    if (offset == startOffset) throw TelegramBotException("message_too_large")
                    break
                }
                chunk.append(piece)
                offset = nextIndex
            }
            messages += header + chunk.toString()
        }
        return messages
    }
    fun sendTestMessage(rawToken: String, rawChatId: String) {
        val token = normalizeToken(rawToken)
        val chatId = TelegramChatIdValidator.normalize(rawChatId).toLong()
        val html = buildString {
            append("💠 <b>SimPilot · 接码通道连通性测试</b>  <code>🟢 TEST · OK</code>\n")
            append("<blockquote>")
            append("🟢 <b>链路状态：</b><code>Telegram 加密推送通道已连通</code>\n")
            append("🔑 <b>验证码舱：</b><code>[ 849 • 204 ]</code>  <code>849204</code>")
            append("</blockquote>")
        }
        sendHtmlText(
            token = token,
            chatId = chatId,
            htmlText = html,
            replyMarkup = buildQuickActionMarkup(otp = "849204"),
        )
    }

    internal fun parsePrivateStartChat(responseJson: String): TelegramPrivateChat? {
        val response = runCatching { JSONObject(responseJson) }.getOrNull() ?: return null
        if (!response.optBoolean("ok", false)) return null
        val updates = response.optJSONArray("result") ?: return null
        var latestMatch: TelegramPrivateChat? = null

        for (index in 0 until updates.length()) {
            val message = updates.optJSONObject(index)?.optJSONObject("message") ?: continue
            val chat = message.optJSONObject("chat") ?: continue
            val sender = message.optJSONObject("from") ?: continue
            val chatId = chat.optLong("id", 0L)
            if (chat.optString("type") != "private" ||
                chatId <= 0L ||
                sender.optLong("id", 0L) != chatId ||
                sender.optBoolean("is_bot", false)
            ) {
                continue
            }

            val text = message.optString("text", "").trimStart()
            if (!startCommandPattern.containsMatchIn(text)) continue

            val username = sender.optString("username", "").takeIf(String::isNotBlank)
            val firstName = sender.optString("first_name", "").takeIf(String::isNotBlank)
            val lastName = sender.optString("last_name", "").takeIf(String::isNotBlank)
            val name = listOfNotNull(firstName, lastName).joinToString(" ")
            latestMatch = TelegramPrivateChat(
                chatId = chatId.toString(),
                displayName = username?.let { "@$it" }
                    ?: name.takeIf(String::isNotBlank)
                    ?: "Telegram user $chatId",
            )
        }
        return latestMatch
    }

    internal fun smsMessages(sender: String, body: String, origin: SmsRelayOrigin = SmsRelayOrigin()): List<String> {
        val singleLineSender = sender.replace('\n', ' ').replace('\r', ' ')
        val safeSender = singleLineSender.substring(0, safeChunkEnd(singleLineSender, 0, 256))
        val firstHeader = "${origin.label}\nSMS from: $safeSender\n\n"
        val continuationHeader = "${origin.label}\nSMS from: $safeSender (continued)\n\n"
        val messages = mutableListOf<String>()
        var bodyOffset = 0

        while (bodyOffset < body.length) {
            val header = if (messages.isEmpty()) firstHeader else continuationHeader
            val capacity = MAX_MESSAGE_UTF16_UNITS - header.length
            val end = safeChunkEnd(body, bodyOffset, capacity)
            if (end <= bodyOffset) throw TelegramBotException("message_too_large")
            messages += header + body.substring(bodyOffset, end)
            bodyOffset = end
        }

        if (messages.isEmpty()) messages += firstHeader
        return messages
    }

    private fun safeChunkEnd(value: String, start: Int, maxUtf16Units: Int): Int {
        var end = minOf(value.length, start + maxUtf16Units)
        if (end < value.length && end > start &&
            Character.isHighSurrogate(value[end - 1]) && Character.isLowSurrogate(value[end])
        ) {
            end--
        }
        return end
    }

    private fun sendText(token: String, chatId: Long, text: String) {
        val payload = JSONObject()
            .put("chat_id", chatId)
            .put("text", text)
            .toString()
        execute(token, "sendMessage", payload)
    }

    internal fun buildQuickActionMarkup(
        otp: String? = null,
        includeStyles: Boolean = true,
    ): JSONObject {
        val keyboard = org.json.JSONArray()
        val safeOtp = otp?.trim()?.takeIf { it.isNotEmpty() && it.length <= 256 }
        if (safeOtp != null) {
            val copyDigits = stripOtpPrefix(safeOtp)
            val copyBtn = JSONObject()
                .put("text", "🔑 一键复制验证码 · $copyDigits")
                .put("copy_text", JSONObject().put("text", copyDigits))
            if (includeStyles) {
                copyBtn.put("style", "success")
            }
            keyboard.put(org.json.JSONArray().put(copyBtn))
        }
        val listBtn = JSONObject().put("text", "💠 卡片矩阵").put("callback_data", "cmd:list")
        if (includeStyles) {
            listBtn.put("style", "primary")
        }
        val actionRow = org.json.JSONArray()
            .put(JSONObject().put("text", "🏠 切回主卡").put("callback_data", "cmd:back"))
            .put(listBtn)
        keyboard.put(actionRow)
        return JSONObject().put("inline_keyboard", keyboard)
    }

    internal fun buildCallAlertMarkup(
        caller: String? = null,
        includeStyles: Boolean = true,
    ): JSONObject {
        val keyboard = org.json.JSONArray()
        val safeCaller = caller
            ?.trim()
            ?.takeIf { it.isNotEmpty() && it.length <= 256 && it.any(Char::isDigit) }
        if (safeCaller != null) {
            val shortCaller = if (safeCaller.length > 14) {
                "${safeCaller.take(6)}…${safeCaller.takeLast(4)}"
            } else {
                safeCaller
            }
            val copyBtn = JSONObject()
                .put("text", "📋 复制主叫 · $shortCaller")
                .put("copy_text", JSONObject().put("text", safeCaller))
            if (includeStyles) {
                copyBtn.put("style", "success")
            }
            keyboard.put(org.json.JSONArray().put(copyBtn))
        }
        val statusBtn = JSONObject().put("text", "🛰️ 基带态势").put("callback_data", "cmd:status")
        if (includeStyles) {
            statusBtn.put("style", "primary")
        }
        val actionRow = org.json.JSONArray()
            .put(JSONObject().put("text", "🏠 切回主卡").put("callback_data", "cmd:back"))
            .put(statusBtn)
        keyboard.put(actionRow)
        return JSONObject().put("inline_keyboard", keyboard)
    }

    internal fun stripButtonStyles(replyMarkup: JSONObject): JSONObject? {
        val rows = replyMarkup.optJSONArray("inline_keyboard") ?: return null
        var strippedAny = false
        val cleanRows = org.json.JSONArray()
        for (r in 0 until rows.length()) {
            val row = rows.optJSONArray(r) ?: continue
            val cleanRow = org.json.JSONArray()
            for (c in 0 until row.length()) {
                val btn = row.optJSONObject(c) ?: continue
                val copy = JSONObject(btn.toString())
                if (copy.has("style")) {
                    copy.remove("style")
                    strippedAny = true
                }
                cleanRow.put(copy)
            }
            cleanRows.put(cleanRow)
        }
        return if (strippedAny) JSONObject().put("inline_keyboard", cleanRows) else null
    }

    private fun sendHtmlText(
        token: String,
        chatId: Long,
        htmlText: String,
        replyMarkup: JSONObject? = null,
    ) {
        val payload = JSONObject()
            .put("chat_id", chatId)
            .put("text", htmlText)
            .put("parse_mode", "HTML")
        if (replyMarkup != null) {
            payload.put("reply_markup", replyMarkup)
        }
        try {
            execute(token, "sendMessage", payload.toString())
        } catch (error: TelegramBotException) {
            val stripped = if (error.errorCode == "telegram_api_error" && replyMarkup != null) {
                stripButtonStyles(replyMarkup)
            } else {
                null
            }
            if (stripped == null) throw error
            val fallbackPayload = JSONObject()
                .put("chat_id", chatId)
                .put("text", htmlText)
                .put("parse_mode", "HTML")
                .put("reply_markup", stripped)
            execute(token, "sendMessage", fallbackPayload.toString())
        }
    }

    private fun normalizeToken(rawValue: String): String {
        val token = rawValue.trim()
        if (token.toByteArray(StandardCharsets.UTF_8).size > MAX_TOKEN_BYTES ||
            !tokenPattern.matches(token)
        ) {
            throw TelegramBotException("invalid_bot_token")
        }
        return token
    }

    private fun execute(token: String, method: String, payload: String?): JSONObject {
        val connection = try {
            URL("https://api.telegram.org/bot$token/$method")
                .openConnection() as? HttpsURLConnection
                ?: throw TelegramBotException("telegram_transport_error")
        } catch (error: TelegramBotException) {
            throw error
        } catch (_: Exception) {
            throw TelegramBotException("telegram_network_error")
        }

        try {
            connection.connectTimeout = CONNECT_TIMEOUT_MILLIS
            connection.readTimeout = READ_TIMEOUT_MILLIS
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            if (payload != null) {
                val bytes = payload.toByteArray(StandardCharsets.UTF_8)
                connection.requestMethod = "POST"
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { output -> output.write(bytes) }
            } else {
                connection.requestMethod = "GET"
            }

            val responseCode = connection.responseCode
            val stream = if (responseCode in 200..299) connection.inputStream else connection.errorStream
            val responseBody = readBounded(stream)
            if (responseCode == 429) {
                val retryAfterSec = runCatching {
                    JSONObject(responseBody)
                        .optJSONObject("parameters")
                        ?.optInt("retry_after", 2)
                        ?.coerceIn(1, 10)
                }.getOrNull() ?: 2
                try {
                    Thread.sleep(retryAfterSec * 1000L)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
                throw TelegramBotException("telegram_rate_limited")
            }
            if (responseCode !in 200..299) {
                throw TelegramBotException("telegram_api_error")
            }
            val response = try {
                JSONObject(responseBody)
            } catch (_: Exception) {
                throw TelegramBotException("telegram_invalid_response")
            }
            if (!response.optBoolean("ok", false)) {
                throw TelegramBotException("telegram_api_rejected")
            }
            return response
        } catch (error: TelegramBotException) {
            throw error
        } catch (_: Exception) {
            throw TelegramBotException("telegram_network_error")
        } finally {
            connection.disconnect()
        }
    }

    private fun readBounded(stream: InputStream?): String {
        if (stream == null) return ""
        InputStreamReader(stream, StandardCharsets.UTF_8).use { reader ->
            val buffer = CharArray(2048)
            val result = StringBuilder()
            while (true) {
                val count = reader.read(buffer)
                if (count < 0) break
                if (result.length + count > MAX_RESPONSE_CHARS) {
                    throw TelegramBotException("telegram_response_too_large")
                }
                result.append(buffer, 0, count)
            }
            return result.toString()
        }
    }
}
