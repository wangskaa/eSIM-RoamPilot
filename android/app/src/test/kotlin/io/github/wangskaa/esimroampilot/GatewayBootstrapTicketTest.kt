package io.github.wangskaa.esimroampilot

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class GatewayBootstrapTicketTest {
    private var now = 1_000L
    // 0x1a renders as "1a…", so the ticket contains hex letters and the
    // uppercase variant below is genuinely different.
    private var seed: Byte = 0x1a

    private fun store() = GatewayBootstrapTicketStore(
        clock = { now },
        fill = { bytes -> bytes.fill(seed++) },
        ttlMs = 120_000L,
    )

    @Test fun issuedTicketIsHexAndConsumableExactlyOnce() {
        val store = store()
        val ticket = store.issue()
        assertEquals(48, ticket.length)
        assertTrue(GatewayBootstrapTicketStore.TICKET_PATTERN.matches(ticket))
        assertTrue(store.consume(ticket))
        assertFalse("replay must fail", store.consume(ticket))
    }

    @Test fun nothingIsAcceptedBeforeATicketIsIssued() {
        val store = store()
        assertFalse(store.consume(null))
        assertFalse(store.consume("1"))
        assertFalse(store.consume("0".repeat(48)))
    }

    @Test fun legacyHeaderValueAndWrongTicketAreRejectedWithoutBurningTheTicket() {
        val store = store()
        val ticket = store.issue()
        assertFalse(store.consume("1"))
        assertFalse(store.consume("f".repeat(48)))
        assertFalse(store.consume(ticket.uppercase()))
        assertTrue(store.consume(ticket))
    }

    @Test fun expiredTicketIsRejected() {
        val store = store()
        val ticket = store.issue()
        now += 120_001L
        assertFalse(store.consume(ticket))
    }

    @Test fun issuingAgainRevokesThePreviousTicket() {
        val store = store()
        val first = store.issue()
        val second = store.issue()
        assertNotEquals(first, second)
        assertFalse(store.consume(first))
        assertTrue(store.consume(second))
    }

    @Test fun onlyShellAndRootAreTrustedCallers() {
        assertTrue(GatewayBootstrapTicket.isTrustedCaller(2000))
        assertTrue(GatewayBootstrapTicket.isTrustedCaller(0))
        assertFalse(GatewayBootstrapTicket.isTrustedCaller(10_123))
        assertFalse(GatewayBootstrapTicket.isTrustedCaller(1000))
    }
}
