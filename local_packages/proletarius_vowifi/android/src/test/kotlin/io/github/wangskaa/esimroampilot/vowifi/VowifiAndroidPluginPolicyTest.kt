package io.github.wangskaa.esimroampilot.vowifi

import android.media.AudioDeviceInfo
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.charset.StandardCharsets
import java.util.UUID
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class VowifiAndroidPluginPolicyTest {
    @Test
    fun emergencyNumbersAreRejected() {
        assertTrue(VowifiEmergencyGuard.isEmergencyNumber("112"))
        assertTrue(VowifiEmergencyGuard.isEmergencyNumber("911"))
        assertTrue(VowifiEmergencyGuard.isEmergencyNumber("999"))
        assertTrue(VowifiEmergencyGuard.isEmergencyNumber(" 110 "))
        assertNotNull(VowifiEmergencyGuard.validateDialTarget("999"))
        assertNotNull(VowifiEmergencyGuard.validateDialTarget("   "))
        assertNull(VowifiEmergencyGuard.validateDialTarget("+447700900123"))
        assertFalse(VowifiEmergencyGuard.isEmergencyNumber("+447700900123"))
    }

    @Test
    fun recoveryPolicyIgnoresBaselineAndCoalescesForeground() {
        val policy = VowifiRecoveryPolicy()
        val runId = UUID.randomUUID()
        policy.begin(runId, cardOnly = false)
        policy.started(runId)

        // First network snapshot is baseline only.
        policy.pathUpdated(changed = true)
        assertNull(policy.ticket)

        // Subsequent path change arms a network_changed ticket.
        policy.pathUpdated(changed = true)
        val netTicket = policy.ticket
        assertNotNull(netTicket)
        assertEquals(VowifiRecoveryPolicy.Reason.NETWORK_CHANGED, netTicket!!.reason)
        assertTrue(policy.take(netTicket))
        assertNull(policy.ticket)

        // Background suppresses delivery until foreground resumes when background recovery is off.
        policy.enteredBackground()
        policy.pathUpdated(changed = true)
        assertNull(policy.ticket)

        policy.enteredForeground()
        val fgTicket = policy.ticket
        assertNotNull(fgTicket)
        assertEquals(VowifiRecoveryPolicy.Reason.FOREGROUND, fgTicket!!.reason)
    }

    @Test
    fun androidForegroundServiceAllowsBackgroundNetworkRecoveryWithoutDisruptiveForegroundRefresh() {
        val policy = VowifiRecoveryPolicy(
            allowBackgroundNetworkRecovery = true,
            emitForegroundProbe = false,
        )
        val runId = UUID.randomUUID()
        policy.begin(runId, cardOnly = false)
        policy.started(runId)

        // Establish baseline while foregrounded.
        policy.pathUpdated(changed = false)
        assertNull(policy.ticket)

        // Lock screen / app backgrounded, then Wi-Fi switches to 5G cellular:
        // Android foreground service MUST immediately emit NETWORK_CHANGED!
        policy.enteredBackground()
        policy.pathUpdated(changed = true)
        val bgNetTicket = policy.ticket
        assertNotNull(bgNetTicket)
        assertEquals(VowifiRecoveryPolicy.Reason.NETWORK_CHANGED, bgNetTicket!!.reason)
        assertTrue(policy.take(bgNetTicket))
        assertNull(policy.ticket)

        // Returning to app when network did NOT change must NOT emit an unsolicited
        // FOREGROUND REGISTER refresh (which causes SIP 400 on Vodafone UK / VOXI).
        policy.enteredForeground()
        assertNull(policy.ticket)
    }

    @Test
    fun bluetoothAndWiredHeadsetsTakePriorityOverBuiltinEarpiece() {
        val available = listOf(
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
        )
        assertEquals(
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            VowifiAndroidAudio.selectPreferredCommunicationDeviceType(available, speakerEnabled = false),
        )
        assertEquals(
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
            VowifiAndroidAudio.selectPreferredCommunicationDeviceType(available, speakerEnabled = true),
        )
        assertEquals(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            VowifiAndroidAudio.selectPreferredCommunicationDeviceType(
                listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE, AudioDeviceInfo.TYPE_WIRED_HEADSET),
                speakerEnabled = false,
            ),
        )
        assertEquals(
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE,
            VowifiAndroidAudio.selectPreferredCommunicationDeviceType(
                listOf(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE),
                speakerEnabled = false,
            ),
        )
    }

    private class InMemoryDatagramEndpoint(
        override val localPort: Int,
    ) : RelayDatagramEndpoint {
        val inbound = LinkedBlockingQueue<RelayDatagram>()
        val sent = LinkedBlockingQueue<RelayDatagram>()
        val closed = AtomicBoolean(false)

        override fun receive(buffer: ByteArray): RelayDatagram {
            if (closed.get()) throw IllegalStateException("Endpoint closed")
            val next = inbound.poll(200, TimeUnit.MILLISECONDS)
                ?: throw SocketTimeoutException("poll timed out")
            System.arraycopy(next.data, next.offset, buffer, 0, next.length)
            return RelayDatagram(
                data = buffer,
                offset = 0,
                length = next.length,
                address = next.address,
                port = next.port,
            )
        }

        override fun send(packet: RelayDatagram) {
            val copy = packet.data.copyOfRange(packet.offset, packet.offset + packet.length)
            sent.offer(
                RelayDatagram(
                    data = copy,
                    offset = 0,
                    length = copy.size,
                    address = packet.address,
                    port = packet.port,
                ),
            )
        }

        override fun close() {
            closed.set(true)
        }
    }

    @Test
    fun physicalNetworkSocksBridgeRelaysDomainAndIpv4UdpPackets() {
        val loopback = InetAddress.getByName("127.0.0.1")
        val epdgPublicIp = InetAddress.getByAddress(byteArrayOf(88, 82, 13, 40))
        val localRelay = InMemoryDatagramEndpoint(localPort = 41500)
        val outboundRelay = InMemoryDatagramEndpoint(localPort = 51500)

        val fakeTransport = object : PhysicalDatagramTransport {
            override fun resolve(host: String): InetAddress {
                assertEquals("epdg.epc.mnc015.mcc234.pub.3gppnetwork.org", host)
                return epdgPublicIp
            }

            override fun openLocalRelayEndpoint(): RelayDatagramEndpoint = localRelay

            override fun openBoundDatagramEndpoint(): RelayDatagramEndpoint = outboundRelay
        }

        val bridge = VowifiPhysicalNetworkSocksBridge.startWithTransport(fakeTransport)
        try {
            val parts = bridge.proxyAddress.split(":")
            val tcp = Socket(parts[0], parts[1].toInt()).apply { soTimeout = 3_000 }
            tcp.use { ctl ->
                val out = ctl.getOutputStream()
                val inp = ctl.getInputStream()

                out.write(byteArrayOf(0x05, 0x01, 0x00))
                out.flush()
                val greet = ByteArray(2)
                assertEquals(2, inp.read(greet))
                assertArrayEquals(byteArrayOf(0x05, 0x00), greet)

                out.write(byteArrayOf(0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0))
                out.flush()
                val assoc = ByteArray(10)
                assertEquals(10, inp.read(assoc))
                assertEquals(0x00, assoc[1].toInt())
                val relayPort = ((assoc[8].toInt() and 0xFF) shl 8) or (assoc[9].toInt() and 0xFF)
                assertEquals(41500, relayPort)

                val domain = "epdg.epc.mnc015.mcc234.pub.3gppnetwork.org".toByteArray(StandardCharsets.UTF_8)
                val payload = "IKE_SA_INIT_PING".toByteArray(StandardCharsets.UTF_8)
                val req = ByteArray(5 + domain.size + 2 + payload.size)
                req[3] = 0x03
                req[4] = domain.size.toByte()
                System.arraycopy(domain, 0, req, 5, domain.size)
                val epdgPort = 4500
                req[5 + domain.size] = ((epdgPort ushr 8) and 0xFF).toByte()
                req[5 + domain.size + 1] = (epdgPort and 0xFF).toByte()
                System.arraycopy(payload, 0, req, 7 + domain.size, payload.size)

                localRelay.inbound.offer(
                    RelayDatagram(
                        data = req,
                        offset = 0,
                        length = req.size,
                        address = loopback,
                        port = 54321,
                    ),
                )

                val forwarded = outboundRelay.sent.poll(2, TimeUnit.SECONDS)
                assertNotNull(forwarded)
                assertEquals(epdgPublicIp, forwarded!!.address)
                assertEquals(4500, forwarded.port)
                assertEquals(
                    "IKE_SA_INIT_PING",
                    String(forwarded.data, 0, forwarded.length, StandardCharsets.UTF_8),
                )

                val reply = "IKE_SA_INIT_PONG".toByteArray(StandardCharsets.UTF_8)
                outboundRelay.inbound.offer(
                    RelayDatagram(
                        data = reply,
                        offset = 0,
                        length = reply.size,
                        address = epdgPublicIp,
                        port = 4500,
                    ),
                )

                val wrappedReply = localRelay.sent.poll(2, TimeUnit.SECONDS)
                assertNotNull(wrappedReply)
                assertEquals(loopback, wrappedReply!!.address)
                assertEquals(54321, wrappedReply.port)
                assertEquals(0x01, wrappedReply.data[3].toInt())
                assertArrayEquals(
                    byteArrayOf(88, 82, 13, 40),
                    wrappedReply.data.copyOfRange(4, 8),
                )
                val body = String(
                    wrappedReply.data,
                    10,
                    wrappedReply.length - 10,
                    StandardCharsets.UTF_8,
                )
                assertEquals("IKE_SA_INIT_PONG", body)

                bridge.resetActiveSessions()
                val deadline = System.currentTimeMillis() + 2_000L
                while (!outboundRelay.closed.get() && System.currentTimeMillis() < deadline) {
                    Thread.sleep(20)
                }
                assertTrue(outboundRelay.closed.get())
            }
        } finally {
            bridge.close()
        }
    }

    @Test
    fun physicalNetworkSocksBridgeSupportsTcpConnectForPreflightProbe() {
        val loopback = InetAddress.getByName("127.0.0.1")
        val mockHttp = ServerSocket(0, 4, loopback)
        val serverThread = Thread({
            mockHttp.accept().use { s ->
                val req = ByteArray(16)
                val n = s.getInputStream().read(req)
                if (n > 0) {
                    s.getOutputStream().write("ip=171.217.40.63\nloc=CN\n".toByteArray(StandardCharsets.UTF_8))
                    s.getOutputStream().flush()
                }
            }
        }, "mock-trace-http").apply {
            isDaemon = true
            start()
        }

        val fakeTransport = object : PhysicalDatagramTransport {
            override fun resolve(host: String): InetAddress {
                assertEquals("www.cloudflare.com", host)
                return loopback
            }

            override fun openBoundDatagramEndpoint(): RelayDatagramEndpoint =
                InMemoryDatagramEndpoint(localPort = 52000)
        }

        val bridge = VowifiPhysicalNetworkSocksBridge.startWithTransport(fakeTransport)
        try {
            val parts = bridge.proxyAddress.split(":")
            Socket(parts[0], parts[1].toInt()).apply { soTimeout = 3_000 }.use { sock ->
                val out = sock.getOutputStream()
                val inp = sock.getInputStream()

                out.write(byteArrayOf(0x05, 0x01, 0x00))
                out.flush()
                val greet = ByteArray(2)
                assertEquals(2, inp.read(greet))
                assertArrayEquals(byteArrayOf(0x05, 0x00), greet)

                val hostBytes = "www.cloudflare.com".toByteArray(StandardCharsets.UTF_8)
                val targetPort = mockHttp.localPort
                val req = ByteArray(5 + hostBytes.size + 2)
                req[0] = 0x05
                req[1] = 0x01
                req[2] = 0x00
                req[3] = 0x03
                req[4] = hostBytes.size.toByte()
                System.arraycopy(hostBytes, 0, req, 5, hostBytes.size)
                req[5 + hostBytes.size] = ((targetPort ushr 8) and 0xFF).toByte()
                req[5 + hostBytes.size + 1] = (targetPort and 0xFF).toByte()
                out.write(req)
                out.flush()

                val replyHdr = ByteArray(10)
                assertEquals(10, inp.read(replyHdr))
                assertEquals(0x00, replyHdr[1].toInt())

                out.write("GET /trace\r\n".toByteArray(StandardCharsets.UTF_8))
                out.flush()
                val body = inp.readBytes().toString(StandardCharsets.UTF_8)
                assertTrue(body.contains("ip=171.217.40.63"))
                assertTrue(body.contains("loc=CN"))
            }
            serverThread.join(2_000)
        } finally {
            bridge.close()
            runCatching { mockHttp.close() }
        }
    }

    @Test
    @Suppress("DEPRECATION")
    fun wifiLockUsesPowerSaveFriendlyStandbyAndUpgradesToLowLatencyOnlyInCall() {
        assertEquals(
            android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF,
            VoWiFiEngineForegroundService.wifiLockModeForState(inCall = false, sdkInt = 34),
        )
        assertEquals(
            android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY,
            VoWiFiEngineForegroundService.wifiLockModeForState(inCall = true, sdkInt = 34),
        )
        assertEquals(
            android.net.wifi.WifiManager.WIFI_MODE_FULL_HIGH_PERF,
            VoWiFiEngineForegroundService.wifiLockModeForState(inCall = true, sdkInt = 28),
        )
    }

    @Test
    fun rfc8484WireDohCodecDecodesVodafoneDeCompressedCnameAndARecords() {
        val q = Rfc8484WireDohCodec.buildQuery("epdg.epc.mnc002.mcc262.pub.3gppnetwork.org", 1)
        assertNotNull(q)
        // ARCOUNT = 1 and trailing 2 bytes carry DE /16 ECS prefix (88.134).
        assertEquals(0x01, q!![11].toInt() and 0xFF)
        assertEquals(88, q[q.size - 2].toInt() and 0xFF)
        assertEquals(134, q[q.size - 1].toInt() and 0xFF)

        val plainQ = Rfc8484WireDohCodec.buildQuery(
            "epdg.epc.mnc002.mcc262.pub.3gppnetwork.org",
            1,
            includeEcs = false,
        )
        assertNotNull(plainQ)
        assertEquals(0x00, plainQ!![11].toInt() and 0xFF)
        assertEquals(q.size - 21, plainQ.size)

        val hex = "123481800001000300000000046570646703657063066d6e63303032066d" +
            "6363323632037075620b336770706e6574776f726b036f72670000010001" +
            "c00c000500010000001e001e0465706467036570630464727a310b766f64" +
            "61666f6e652d697002646500c048000100010000001e00048b0775a9c048" +
            "000100010000001e00048b0775a8"
        val pkt = ByteArray(hex.length / 2) { idx ->
            hex.substring(idx * 2, idx * 2 + 2).toInt(16).toByte()
        }
        val answers = Rfc8484WireDohCodec.parseAnswers(pkt, 1)
        assertEquals(2, answers.size)
        assertEquals("139.7.117.169", answers[0].hostAddress)
        assertEquals("139.7.117.168", answers[1].hostAddress)
        assertTrue(Rfc8484WireDohCodec.isUsablePublicAddress(answers[0]))
        assertFalse(Rfc8484WireDohCodec.isUsablePublicAddress(InetAddress.getByName("198.18.0.48")))
    }

    @Test
    fun autoRestorePrefsOnlyAcceptsEnabledBuiltinOmapiReaders() {
        assertTrue(
            VoWiFiAutoRestorePrefs.parseDesiredOnlineJson(
                """{"enabled":true,"reader_id":"omapi:SIM1","line_key":"8949020000000000001"}""",
            ),
        )
        assertFalse(
            VoWiFiAutoRestorePrefs.parseDesiredOnlineJson(
                """{"enabled":false,"reader_id":"omapi:SIM1","line_key":"8949020000000000001"}""",
            ),
        )
        assertFalse(
            VoWiFiAutoRestorePrefs.parseDesiredOnlineJson(
                """{"enabled":true,"reader_id":"ble:redble","line_key":"8949020000000000001"}""",
            ),
        )
        assertFalse(VoWiFiAutoRestorePrefs.parseDesiredOnlineJson(null))
        assertFalse(VoWiFiAutoRestorePrefs.parseDesiredOnlineJson("{broken"))
    }

    @Test
    fun hardAuthFailureCircuitBreakerSeparatesSimAndAccountRejectionsFromTransientNetworkErrors() {
        assertTrue(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "SIM rejected AKA challenge: SIM status 6982",
            ),
        )
        assertTrue(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "IKE_AUTH failed",
                failureCode = "peer_notify_authentication_failed",
            ),
        )
        assertTrue(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "Carrier reported EntitlementStatus=0 (disabled)",
            ),
        )
        assertTrue(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "EAP failure from ePDG",
                failureCode = "eap_failure",
            ),
        )

        // Transient DNS / NAT-T / timeout errors must NEVER trip the permanent circuit breaker.
        assertFalse(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "IKE_SA_INIT exchange timed out waiting for ePDG response",
            ),
        )
        assertFalse(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "Unable to resolve host epdg.epc.mnc002.mcc262.pub.3gppnetwork.org",
            ),
        )
        assertFalse(
            VoWiFiAutoRestorePrefs.isHardAuthOrSimFailure(
                errorMessage = "IMS incoming SIP listener ended: connection reset by peer",
            ),
        )
    }

    @Test
    fun intentionalForegroundStopDoesNotTriggerImmediateDestroyRevivalLoop() {
        // Intentional stop (e.g., transient IKE timeout teardown waiting for 15-min Doze pulse)
        // MUST NOT overwrite the 15-min heartbeat alarm with a 2.5s revival storm.
        assertFalse(
            VoWiFiEngineForegroundService.shouldReviveOnDestroy(
                desiredOnline = true,
                wasStoppedIntentionally = true,
            ),
        )
        // Unexpected OS kill while desired online MUST schedule self-revival.
        assertTrue(
            VoWiFiEngineForegroundService.shouldReviveOnDestroy(
                desiredOnline = true,
                wasStoppedIntentionally = false,
            ),
        )
        assertFalse(
            VoWiFiEngineForegroundService.shouldReviveOnDestroy(
                desiredOnline = false,
                wasStoppedIntentionally = false,
            ),
        )

        // Consecutive revivals within 60s coerce to 15-min heartbeat instead of 2.5s spin.
        val first = VoWiFiKeepaliveAlarm.resolveReviveDelayMillis(
            nowElapsedMs = 100_000L,
            previousFastReviveElapsedMs = 0L,
        )
        assertEquals(VoWiFiKeepaliveAlarm.TASK_REMOVED_REVIVE_DELAY_MS, first.first)
        assertTrue(first.second)

        val secondWithinCooldown = VoWiFiKeepaliveAlarm.resolveReviveDelayMillis(
            nowElapsedMs = 115_000L,
            previousFastReviveElapsedMs = 100_000L,
        )
        assertEquals(VoWiFiKeepaliveAlarm.HEARTBEAT_INTERVAL_MS, secondWithinCooldown.first)
        assertFalse(secondWithinCooldown.second)

        val afterCooldown = VoWiFiKeepaliveAlarm.resolveReviveDelayMillis(
            nowElapsedMs = 170_000L,
            previousFastReviveElapsedMs = 100_000L,
        )
        assertEquals(VoWiFiKeepaliveAlarm.TASK_REMOVED_REVIVE_DELAY_MS, afterCooldown.first)
        assertTrue(afterCooldown.second)
    }
}
