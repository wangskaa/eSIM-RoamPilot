package io.github.wangskaa.esimroampilot

import android.os.SystemClock
import java.security.MessageDigest
import java.security.SecureRandom

/**
 * One-time proof that a gateway webhook bootstrap really came over ADB.
 *
 * The REST gateway listens on loopback, and every app on the phone can reach
 * loopback. A header alone therefore cannot tell `adb forward` traffic from a
 * local app. esim-hub first asks [AdbBridgeProvider] for a ticket through
 * `adb shell content call`. The provider issues one only to the `shell` (or
 * root) user, which an ordinary app cannot impersonate. The hub then quotes the
 * ticket in `X-Adb-Bootstrap`, and the Dart gateway consumes it through
 * [AdbBridgePlugin]. A ticket is single-use and short-lived, and issuing a new
 * one revokes the previous one.
 */
object GatewayBootstrapTicket {
    const val TTL_MS = 120_000L

    private val store = GatewayBootstrapTicketStore(
        clock = { SystemClock.elapsedRealtime() },
        fill = { bytes -> SecureRandom().nextBytes(bytes) },
        ttlMs = TTL_MS,
    )

    fun issue(): String = store.issue()

    fun consume(candidate: String?): Boolean = store.consume(candidate)

    /** Only the ADB shell user and root may obtain a ticket. */
    fun isTrustedCaller(uid: Int): Boolean = uid == AdbBridgeHub.SHELL_UID || uid == ROOT_UID

    private const val ROOT_UID = 0
}

/** Pure ticket logic, kept separate from Android statics so JVM tests can drive it. */
internal class GatewayBootstrapTicketStore(
    private val clock: () -> Long,
    private val fill: (ByteArray) -> Unit,
    private val ttlMs: Long,
) {
    private var ticket: String? = null
    private var expiresAt: Long = 0L

    @Synchronized
    fun issue(): String {
        val bytes = ByteArray(TICKET_BYTES).also(fill)
        val value = bytes.joinToString("") { "%02x".format(it) }
        ticket = value
        expiresAt = clock() + ttlMs
        return value
    }

    @Synchronized
    fun consume(candidate: String?): Boolean {
        val current = ticket ?: return false
        if (clock() > expiresAt) {
            ticket = null
            return false
        }
        if (candidate == null || !TICKET_PATTERN.matches(candidate)) return false
        val matches = MessageDigest.isEqual(
            current.toByteArray(Charsets.US_ASCII),
            candidate.toByteArray(Charsets.US_ASCII),
        )
        if (matches) {
            ticket = null
            expiresAt = 0L
        }
        return matches
    }

    companion object {
        const val TICKET_BYTES = 24
        val TICKET_PATTERN = Regex("^[0-9a-f]{48}$")
    }
}
