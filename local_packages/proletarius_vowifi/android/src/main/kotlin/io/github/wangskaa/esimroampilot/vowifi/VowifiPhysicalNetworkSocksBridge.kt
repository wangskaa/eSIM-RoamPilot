package io.github.wangskaa.esimroampilot.vowifi

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.EOFException
import java.io.InputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.URL
import java.nio.charset.StandardCharsets
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

internal class RelayDatagram(
    val data: ByteArray,
    val offset: Int,
    val length: Int,
    val address: InetAddress,
    val port: Int,
)

internal interface RelayDatagramEndpoint : Closeable {
    val localPort: Int

    @Throws(Exception::class)
    fun receive(buffer: ByteArray): RelayDatagram

    @Throws(Exception::class)
    fun send(packet: RelayDatagram)
}

internal class SocketDatagramEndpoint(
    private val socket: DatagramSocket,
) : RelayDatagramEndpoint {
    override val localPort: Int
        get() = socket.localPort

    override fun receive(buffer: ByteArray): RelayDatagram {
        val pkt = DatagramPacket(buffer, buffer.size)
        socket.receive(pkt)
        return RelayDatagram(
            data = buffer,
            offset = pkt.offset,
            length = pkt.length,
            address = pkt.address,
            port = pkt.port,
        )
    }

    override fun send(packet: RelayDatagram) {
        socket.send(
            DatagramPacket(
                packet.data,
                packet.offset,
                packet.length,
                packet.address,
                packet.port,
            ),
        )
    }

    override fun close() {
        socket.close()
    }
}

internal interface PhysicalDatagramTransport {
    @Throws(Exception::class)
    fun resolve(host: String): InetAddress

    @Throws(Exception::class)
    fun openLocalRelayEndpoint(): RelayDatagramEndpoint {
        val loopback = InetAddress.getByName("127.0.0.1")
        val socket = DatagramSocket(InetSocketAddress(loopback, 0)).apply {
            soTimeout = 1_000
        }
        return SocketDatagramEndpoint(socket)
    }

    @Throws(Exception::class)
    fun openBoundDatagramEndpoint(): RelayDatagramEndpoint

    @Throws(Exception::class)
    fun openBoundTcpSocket(
        targetAddress: InetAddress,
        targetPort: Int,
        timeoutMs: Int = 4_000,
    ): Socket {
        val sock = Socket()
        try {
            sock.connect(InetSocketAddress(targetAddress, targetPort), timeoutMs)
            return sock
        } catch (e: Throwable) {
            runCatching { sock.close() }
            throw e
        }
    }
}

internal object Rfc8484WireDohCodec {
    private val MCC_REGEX = Regex("""\.mcc(\d{3})\.""", RegexOption.IGNORE_CASE)

    /**
     * Public carrier /16 IPv4 prefixes per 3GPP MCC for RFC 7871 EDNS0 Client Subnet.
     * Passing a country-matching /16 ECS prefix (0 user-IP bits) allows domestic
     * IP-literal DoH resolvers (such as 1.12.12.12 / 120.53.53.53) to obtain
     * authoritative Geo-DNS ePDG records (e.g. Vodafone DE 262-02 -> 139.7.117.169)
     * directly over CN physical Wi-Fi without relying on GFW-reset overseas DoH hosts.
     */
    fun ecsIpv4PrefixForHost(host: String): ByteArray? {
        val mcc = MCC_REGEX.find(host)?.groupValues?.getOrNull(1) ?: return null
        val pair: Pair<Int, Int> = when (mcc) {
            "262" -> 88 to 134 // Germany (Vodafone / Telekom DE)
            "234", "235" -> 82 to 132 // UK
            "208" -> 80 to 12 // France
            "204" -> 62 to 140 // Netherlands
            "222" -> 83 to 224 // Italy
            "214" -> 88 to 1 // Spain
            "228" -> 178 to 192 // Switzerland
            "232" -> 77 to 116 // Austria
            "206" -> 81 to 240 // Belgium
            "240" -> 90 to 224 // Sweden
            "238" -> 80 to 62 // Denmark
            "242" -> 88 to 88 // Norway
            "244" -> 91 to 152 // Finland
            "260" -> 83 to 8 // Poland
            "268" -> 85 to 240 // Portugal
            "272" -> 86 to 40 // Ireland
            "202" -> 94 to 64 // Greece
            "230" -> 89 to 24 // Czechia
            "216" -> 84 to 0 // Hungary
            "226" -> 86 to 120 // Romania
            "248" -> 90 to 190 // Estonia
            "310", "311", "312" -> 172 to 56 // USA
            "302" -> 24 to 114 // Canada
            "454" -> 14 to 136 // Hong Kong
            "455" -> 202 to 175 // Macau
            "466" -> 111 to 240 // Taiwan
            "525" -> 116 to 14 // Singapore
            "440", "441" -> 126 to 0 // Japan
            "450" -> 175 to 223 // South Korea
            "505" -> 1 to 128 // Australia
            "530" -> 122 to 56 // New Zealand
            "502" -> 121 to 120 // Malaysia
            "520" -> 49 to 228 // Thailand
            "515" -> 112 to 198 // Philippines
            "510" -> 36 to 64 // Indonesia
            else -> return null
        }
        return byteArrayOf(pair.first.toByte(), pair.second.toByte())
    }

    fun isUsablePublicAddress(addr: InetAddress): Boolean {
        if (addr.isAnyLocalAddress ||
            addr.isLoopbackAddress ||
            addr.isLinkLocalAddress ||
            addr.isSiteLocalAddress ||
            addr.isMulticastAddress
        ) {
            return false
        }
        val raw = addr.address
        if (raw.size == 4) {
            val b0 = raw[0].toInt() and 0xFF
            val b1 = raw[1].toInt() and 0xFF
            // Reject TUN Fake-IP blocks (198.18.0.0/15, 28.0.0.0/8) and CGNAT (100.64.0.0/10).
            if (b0 == 198 && (b1 == 18 || b1 == 19)) return false
            if (b0 == 28) return false
            if (b0 == 100 && (b1 in 64..127)) return false
        }
        return true
    }

    fun buildQuery(
        host: String,
        qtype: Int,
        includeEcs: Boolean = true,
    ): ByteArray? {
        val trimmed = host.trim().trimEnd('.')
        if (trimmed.isEmpty()) return null
        val ecsPrefix = if (includeEcs) ecsIpv4PrefixForHost(trimmed) else null
        val arCountByte: Byte = if (ecsPrefix != null) 0x01 else 0x00
        val out = ByteArrayOutputStream(80)
        // 12-byte header: ID=0x1234, Flags=0x0100 (RD=1), QDCOUNT=1, ARCOUNT=0/1
        out.write(byteArrayOf(0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, arCountByte))
        for (label in trimmed.split('.')) {
            val bytes = label.toByteArray(StandardCharsets.US_ASCII)
            if (bytes.isEmpty() || bytes.size > 63) return null
            out.write(bytes.size)
            out.write(bytes)
        }
        out.write(0)
        out.write((qtype ushr 8) and 0xFF)
        out.write(qtype and 0xFF)
        out.write(0x00)
        out.write(0x01) // IN
        if (ecsPrefix != null && ecsPrefix.size == 2) {
            // RFC 6891 OPT RR (type=41, UDP size=4096) + RFC 7871 ECS (option=8, IPv4 /16)
            out.write(
                byteArrayOf(
                    0x00,
                    0x00, 0x29,
                    0x10, 0x00,
                    0x00, 0x00, 0x00, 0x00,
                    0x00, 0x0A,
                    0x00, 0x08,
                    0x00, 0x06,
                    0x00, 0x01,
                    0x10,
                    0x00,
                    ecsPrefix[0],
                    ecsPrefix[1],
                ),
            )
        }
        return out.toByteArray()
    }

    private fun skipName(pkt: ByteArray, startOffset: Int): Int {
        var offset = startOffset
        for (step in 0 until 128) {
            if (offset < 0 || offset >= pkt.size) return -1
            val b = pkt[offset].toInt() and 0xFF
            if (b == 0) return offset + 1
            if ((b and 0xC0) == 0xC0) {
                return if (offset + 1 < pkt.size) offset + 2 else -1
            }
            if ((b and 0xC0) != 0) return -1
            val next = offset + 1 + b
            if (next > pkt.size) return -1
            offset = next
        }
        return -1
    }

    fun parseAnswers(pkt: ByteArray, wantType: Int): List<InetAddress> {
        if (pkt.size < 12 || (pkt[3].toInt() and 0x0F) != 0) return emptyList()
        val qdCount = ((pkt[4].toInt() and 0xFF) shl 8) or (pkt[5].toInt() and 0xFF)
        val anCount = ((pkt[6].toInt() and 0xFF) shl 8) or (pkt[7].toInt() and 0xFF)
        var offset = 12
        for (i in 0 until qdCount) {
            offset = skipName(pkt, offset)
            if (offset < 0 || offset + 4 > pkt.size) return emptyList()
            offset += 4
        }
        val result = ArrayList<InetAddress>(anCount.coerceAtMost(8))
        for (i in 0 until anCount) {
            offset = skipName(pkt, offset)
            if (offset < 0 || offset + 10 > pkt.size) break
            val rrType = ((pkt[offset].toInt() and 0xFF) shl 8) or (pkt[offset + 1].toInt() and 0xFF)
            val rrClass = ((pkt[offset + 2].toInt() and 0xFF) shl 8) or (pkt[offset + 3].toInt() and 0xFF)
            val rdLen = ((pkt[offset + 8].toInt() and 0xFF) shl 8) or (pkt[offset + 9].toInt() and 0xFF)
            offset += 10
            if (offset + rdLen > pkt.size) break
            if (rrClass == 1 && rrType == wantType) {
                if ((wantType == 1 && rdLen == 4) || (wantType == 28 && rdLen == 16)) {
                    val addrBytes = pkt.copyOfRange(offset, offset + rdLen)
                    runCatching { InetAddress.getByAddress(addrBytes) }.getOrNull()?.let {
                        result.add(it)
                    }
                }
            }
            offset += rdLen
        }
        return result
    }
}

internal class AndroidNotVpnDatagramTransport(
    context: Context,
) : PhysicalDatagramTransport {
    private val appContext = context.applicationContext

    private fun requirePhysicalNetwork(): Network {
        val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: throw IllegalStateException("系统网络服务不可用，无法绕过本机 VPN")
        return selectBestPhysicalNetwork(cm)
            ?: throw IllegalStateException("未检测到可用的底层物理网络（Wi-Fi / 移动数据），无法绕过本机 VPN 直连")
    }

    override fun resolve(host: String): InetAddress {
        val trimmed = host.trim().trim('[', ']')
        if (trimmed.isEmpty()) throw IllegalArgumentException("ePDG 主机名为空")
        // Numeric IP literals do not require DNS queries.
        if (isNumericIpLiteral(trimmed)) {
            return InetAddress.getByName(trimmed)
        }
        val network = requirePhysicalNetwork()
        val lower = trimmed.lowercase()
        val cacheKey = "${network.networkHandle}|$lower"
        val now = android.os.SystemClock.elapsedRealtime()
        resolvedDohCache[cacheKey]?.let { cached ->
            if (now < cached.second) return cached.first
            resolvedDohCache.remove(cacheKey, cached)
        }

        // German carriers (mcc262, e.g. Vodafone DE) strictly drop non-German DNS
        // resolver queries via Geo-DNS (NODATA); skip the doomed ~500ms CN ISP
        // DNS wait and race regional RFC 8484 DoH resolvers immediately.
        val skipSystemDnsForGermanGeo = lower.contains(".mcc262.")
        if (!skipSystemDnsForGermanGeo) {
            val systemAddrs = runCatching { network.getAllByName(trimmed) }.getOrNull()
            val usableSystem = systemAddrs
                ?.filter { Rfc8484WireDohCodec.isUsablePublicAddress(it) }
                .orEmpty()
            if (usableSystem.isNotEmpty()) {
                val chosen = usableSystem.firstOrNull { it is Inet4Address } ?: usableSystem.first()
                resolvedDohCache[cacheKey] = chosen to (now + DOH_CACHE_TTL_MS)
                return chosen
            }
        }

        resolveViaPhysicalDoh(network, trimmed)?.let { resolved ->
            resolvedDohCache[cacheKey] = resolved to (android.os.SystemClock.elapsedRealtime() + DOH_CACHE_TTL_MS)
            return resolved
        }

        if (skipSystemDnsForGermanGeo) {
            val systemAddrs = runCatching { network.getAllByName(trimmed) }.getOrNull()
            val usableSystem = systemAddrs
                ?.filter { Rfc8484WireDohCodec.isUsablePublicAddress(it) }
                .orEmpty()
            if (usableSystem.isNotEmpty()) {
                val chosen = usableSystem.firstOrNull { it is Inet4Address } ?: usableSystem.first()
                resolvedDohCache[cacheKey] = chosen to (android.os.SystemClock.elapsedRealtime() + DOH_CACHE_TTL_MS)
                return chosen
            }
        }
        throw IllegalStateException("底层物理网络 DNS 未能解析 $trimmed")
    }

    private fun querySingleWireDoh(
        network: Network?,
        endpoint: String,
        b64: String,
        qtype: Int,
    ): InetAddress? {
        var conn: HttpURLConnection? = null
        return try {
            val url = URL("$endpoint?dns=$b64")
            val opened = if (network != null) network.openConnection(url) else url.openConnection()
            conn = (opened as? HttpURLConnection) ?: return null
            conn.requestMethod = "GET"
            conn.connectTimeout = 2_400
            conn.readTimeout = 2_400
            conn.setRequestProperty("Accept", "application/dns-message")
            if (conn.responseCode != 200) return null
            val raw = conn.inputStream.use { inp ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(1024)
                var total = 0
                while (total < 4096) {
                    val n = inp.read(buf, 0, minOf(buf.size, 4096 - total))
                    if (n <= 0) break
                    out.write(buf, 0, n)
                    total += n
                }
                out.toByteArray()
            }
            val answers = Rfc8484WireDohCodec.parseAnswers(raw, qtype)
            answers.firstOrNull { Rfc8484WireDohCodec.isUsablePublicAddress(it) }
        } catch (_: Throwable) {
            null
        } finally {
            runCatching { conn?.disconnect() }
        }
    }

    private fun raceWireDohEndpoints(
        network: Network?,
        endpoints: List<String>,
        b64: String,
        qtype: Int,
        timeoutMs: Long = 2_600L,
    ): InetAddress? {
        if (endpoints.isEmpty()) return null
        if (endpoints.size == 1) {
            return querySingleWireDoh(network, endpoints[0], b64, qtype)
        }
        val winner = java.util.concurrent.LinkedBlockingQueue<Any>(endpoints.size)
        for (endpoint in endpoints) {
            Thread({
                val addr = querySingleWireDoh(network, endpoint, b64, qtype)
                winner.offer(addr ?: NO_DOH_ANSWER)
            }, "vowifi-doh-race").apply {
                isDaemon = true
                start()
            }
        }
        var remaining = endpoints.size
        val deadline = android.os.SystemClock.elapsedRealtime() + timeoutMs
        while (remaining > 0) {
            val waitMs = (deadline - android.os.SystemClock.elapsedRealtime()).coerceAtLeast(1L)
            val item = winner.poll(waitMs, java.util.concurrent.TimeUnit.MILLISECONDS) ?: break
            remaining -= 1
            if (item is InetAddress) return item
        }
        return null
    }

    private fun resolveViaPhysicalDoh(network: Network, host: String): InetAddress? {
        val lower = host.lowercase()
        val isGermanGeo = lower.contains(".mcc262.")
        // Domestic IP-literal DoH endpoints (1.12.12.12 / 120.53.53.53) require
        // zero DNS bootstrap, never hit GFW TLS SNI resets on physical CN Wi-Fi,
        // and honor RFC 7871 EDNS0 Client Subnet to resolve Geo-DNS carriers
        // such as Vodafone DE (262-02 -> 139.7.117.169/170) in ~200ms.
        val primaryEndpoints = if (isGermanGeo) {
            listOf(
                "https://1.12.12.12/dns-query",
                "https://120.53.53.53/dns-query",
                "https://doh.ffmuc.net/dns-query",
            )
        } else {
            listOf(
                "https://1.12.12.12/dns-query",
                "https://223.5.5.5/dns-query",
            )
        }
        val secondaryEndpoints = if (isGermanGeo) {
            listOf(
                "https://dnsforge.de/dns-query",
                "https://223.5.5.5/dns-query",
            )
        } else {
            listOf(
                "https://120.53.53.53/dns-query",
                "https://doh.ffmuc.net/dns-query",
                "https://dnsforge.de/dns-query",
            )
        }
        for (qtype in intArrayOf(1, 28)) {
            val queryWithEcs = Rfc8484WireDohCodec.buildQuery(host, qtype, includeEcs = true) ?: continue
            val b64Ecs = Base64.getUrlEncoder().withoutPadding().encodeToString(queryWithEcs)
            raceWireDohEndpoints(network, primaryEndpoints, b64Ecs, qtype)?.let { return it }
            raceWireDohEndpoints(network, secondaryEndpoints, b64Ecs, qtype)?.let { return it }

            // Fallback without OPT ECS in case an upstream network middlebox dislikes EDNS0.
            if (Rfc8484WireDohCodec.ecsIpv4PrefixForHost(host) != null) {
                val plainQuery = Rfc8484WireDohCodec.buildQuery(host, qtype, includeEcs = false)
                if (plainQuery != null) {
                    val b64Plain = Base64.getUrlEncoder().withoutPadding().encodeToString(plainQuery)
                    raceWireDohEndpoints(network, secondaryEndpoints, b64Plain, qtype, 2_000L)?.let { return it }
                }
            }

            // Last-resort read-only DNS fallback via default process network (e.g. active VPN
            // tunnel when captive/campus Wi-Fi blocks direct port 443 to public DoH IPs).
            // All IKEv2/ESP UDP sockets still remain strictly bound to physical NOT_VPN Wi-Fi.
            raceWireDohEndpoints(
                null,
                listOf(
                    "https://1.12.12.12/dns-query",
                    "https://doh.ffmuc.net/dns-query",
                    "https://dnsforge.de/dns-query",
                ),
                b64Ecs,
                qtype,
                2_400L,
            )?.let { return it }
        }
        return null
    }

    override fun openBoundDatagramEndpoint(): RelayDatagramEndpoint {
        val network = requirePhysicalNetwork()
        val socket = DatagramSocket(0)
        try {
            socket.soTimeout = 1_000
            network.bindSocket(socket)
            return SocketDatagramEndpoint(socket)
        } catch (e: Throwable) {
            runCatching { socket.close() }
            throw e
        }
    }

    override fun openBoundTcpSocket(
        targetAddress: InetAddress,
        targetPort: Int,
        timeoutMs: Int,
    ): Socket {
        val network = requirePhysicalNetwork()
        val socket = Socket()
        try {
            network.bindSocket(socket)
            socket.connect(InetSocketAddress(targetAddress, targetPort), timeoutMs)
            return socket
        } catch (e: Throwable) {
            runCatching { socket.close() }
            throw e
        }
    }

    companion object {
        private const val DOH_CACHE_TTL_MS = 5 * 60 * 1_000L
        private val NO_DOH_ANSWER = Any()
        private val resolvedDohCache = ConcurrentHashMap<String, Pair<InetAddress, Long>>()

        @Suppress("DEPRECATION")
        fun inspectEnvironment(context: Context): Map<String, Any> {
            val cm = context.applicationContext
                .getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return mapOf(
                    "vpn_active" to false,
                    "physical_ready" to false,
                    "physical_transport" to "none",
                )
            var vpnActive = false
            for (net in cm.allNetworks) {
                val caps = runCatching { cm.getNetworkCapabilities(net) }.getOrNull() ?: continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) {
                    vpnActive = true
                    break
                }
            }
            val best = selectBestPhysicalNetwork(cm)
            val bestCaps = best?.let { runCatching { cm.getNetworkCapabilities(it) }.getOrNull() }
            val transport = when {
                bestCaps == null -> "none"
                bestCaps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                bestCaps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                bestCaps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                else -> "other"
            }
            return mapOf(
                "vpn_active" to vpnActive,
                "physical_ready" to (best != null),
                "physical_transport" to transport,
            )
        }

        @Suppress("DEPRECATION")
        internal fun selectBestPhysicalNetwork(cm: ConnectivityManager): Network? {
            var bestNetwork: Network? = null
            var bestScore = -1
            for (net in cm.allNetworks) {
                val caps = runCatching { cm.getNetworkCapabilities(net) }.getOrNull() ?: continue
                if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) continue
                if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
                var score = 10
                if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) score += 100
                score += when {
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> 40
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> 35
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> 20
                    else -> 0
                }
                if (score > bestScore) {
                    bestScore = score
                    bestNetwork = net
                }
            }
            return bestNetwork
        }

        internal fun isNumericIpLiteral(value: String): Boolean {
            if (':' in value) return true
            val parts = value.split('.')
            if (parts.size != 4) return false
            return parts.all { part ->
                val n = part.toIntOrNull()
                n != null && n in 0..255
            }
        }
    }
}

/**
 * Local loopback (`127.0.0.1:0`) SOCKS5 UDP-Associate micro-bridge that forwards
 * a single VoWiFi session's IKEv2/ESP UDP 500/4500 packets directly through an
 * Android `NET_CAPABILITY_NOT_VPN` physical interface without touching global
 * process routing or `MobilecoreBridge` JNI reflection signatures.
 */
internal class VowifiPhysicalNetworkSocksBridge private constructor(
    private val serverSocket: ServerSocket,
    private val transport: PhysicalDatagramTransport,
) : Closeable {
    private val closed = AtomicBoolean(false)
    private val activeSessions = ConcurrentHashMap.newKeySet<Closeable>()
    private val acceptThread: Thread

    val proxyAddress: String = "127.0.0.1:${serverSocket.localPort}"

    init {
        acceptThread = Thread({ acceptLoop() }, "vowifi-notvpn-socks").apply {
            isDaemon = true
            start()
        }
    }

    private fun acceptLoop() {
        while (!closed.get()) {
            val client = try {
                serverSocket.accept()
            } catch (_: Throwable) {
                if (closed.get()) break else continue
            }
            val session = UdpAssociateSession(client, transport) { finished ->
                activeSessions.remove(finished)
            }
            activeSessions.add(session)
            session.start()
        }
    }

    override fun close() {
        if (!closed.compareAndSet(false, true)) return
        runCatching { serverSocket.close() }
        resetActiveSessions()
        acceptThread.interrupt()
    }

    fun resetActiveSessions() {
        activeSessions.toList().forEach { runCatching { it.close() } }
        activeSessions.clear()
    }

    private class UdpAssociateSession(
        private val controlSocket: Socket,
        private val transport: PhysicalDatagramTransport,
        private val onClosed: (Closeable) -> Unit,
    ) : Closeable {
        private val closed = AtomicBoolean(false)
        private var localRelaySocket: RelayDatagramEndpoint? = null
        private var outboundSocket: RelayDatagramEndpoint? = null
        private var outboundTcpSocket: Socket? = null
        @Volatile
        private var clientUdpEndpoint: InetSocketAddress? = null

        fun start() {
            Thread({ runSession() }, "vowifi-notvpn-udp-ctl").apply {
                isDaemon = true
                start()
            }
        }

        private fun runSession() {
            try {
                controlSocket.soTimeout = 8_000
                val input = controlSocket.getInputStream()
                val output = controlSocket.getOutputStream()

                val ver = input.read()
                val nMethods = input.read()
                if (ver != 0x05 || nMethods <= 0) return
                val methods = readExact(input, nMethods)
                if (methods.none { it.toInt() == 0x00 }) {
                    output.write(byteArrayOf(0x05, 0xFF.toByte()))
                    output.flush()
                    return
                }
                output.write(byteArrayOf(0x05, 0x00))
                output.flush()

                val hdr = readExact(input, 4)
                val cmd = hdr[1].toInt() and 0xFF
                if (hdr[0].toInt() != 0x05 || (cmd != 0x03 && cmd != 0x01)) {
                    output.write(byteArrayOf(0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0))
                    output.flush()
                    return
                }
                val reqHost: String
                val reqPort: Int
                when (hdr[3].toInt() and 0xFF) {
                    0x01 -> {
                        val addrPort = readExact(input, 4 + 2)
                        reqHost = InetAddress.getByAddress(addrPort.copyOfRange(0, 4)).hostAddress ?: "0.0.0.0"
                        reqPort = ((addrPort[4].toInt() and 0xFF) shl 8) or (addrPort[5].toInt() and 0xFF)
                    }
                    0x03 -> {
                        val len = input.read()
                        if (len < 0) return
                        val domainPort = readExact(input, len + 2)
                        reqHost = String(domainPort, 0, len, StandardCharsets.UTF_8)
                        reqPort = ((domainPort[len].toInt() and 0xFF) shl 8) or (domainPort[len + 1].toInt() and 0xFF)
                    }
                    0x04 -> {
                        val addrPort = readExact(input, 16 + 2)
                        reqHost = InetAddress.getByAddress(addrPort.copyOfRange(0, 16)).hostAddress ?: "::"
                        reqPort = ((addrPort[16].toInt() and 0xFF) shl 8) or (addrPort[17].toInt() and 0xFF)
                    }
                    else -> return
                }

                if (cmd == 0x01) {
                    val targetIp = try {
                        transport.resolve(reqHost)
                    } catch (_: Throwable) {
                        output.write(byteArrayOf(0x05, 0x04, 0x00, 0x01, 0, 0, 0, 0, 0, 0))
                        output.flush()
                        return
                    }
                    val remoteTcp = try {
                        transport.openBoundTcpSocket(targetIp, reqPort, 4_000)
                    } catch (_: Throwable) {
                        output.write(byteArrayOf(0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0))
                        output.flush()
                        return
                    }
                    outboundTcpSocket = remoteTcp
                    output.write(byteArrayOf(0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0))
                    output.flush()
                    controlSocket.soTimeout = 15_000
                    remoteTcp.soTimeout = 15_000
                    val remoteIn = remoteTcp.getInputStream()
                    val remoteOut = remoteTcp.getOutputStream()
                    val up = Thread({
                        val buf = ByteArray(16384)
                        try {
                            while (!closed.get()) {
                                val n = input.read(buf)
                                if (n < 0) break
                                remoteOut.write(buf, 0, n)
                                remoteOut.flush()
                            }
                        } catch (_: Throwable) {
                        } finally {
                            runCatching { remoteTcp.shutdownOutput() }
                        }
                    }, "vowifi-notvpn-tcp-up").apply {
                        isDaemon = true
                        start()
                    }
                    val buf = ByteArray(16384)
                    try {
                        while (!closed.get()) {
                            val n = remoteIn.read(buf)
                            if (n < 0) break
                            output.write(buf, 0, n)
                            output.flush()
                        }
                    } catch (_: Throwable) {
                    }
                    up.interrupt()
                    return
                }

                val localUdp = transport.openLocalRelayEndpoint()
                val remoteUdp = transport.openBoundDatagramEndpoint()
                localRelaySocket = localUdp
                outboundSocket = remoteUdp

                val port = localUdp.localPort
                output.write(
                    byteArrayOf(
                        0x05,
                        0x00,
                        0x00,
                        0x01,
                        127,
                        0,
                        0,
                        1,
                        ((port ushr 8) and 0xFF).toByte(),
                        (port and 0xFF).toByte(),
                    ),
                )
                output.flush()
                controlSocket.soTimeout = 0

                val tx = Thread({ pumpClientToPhysical(localUdp, remoteUdp) }, "vowifi-notvpn-tx").apply {
                    isDaemon = true
                    start()
                }
                val rx = Thread({ pumpPhysicalToClient(remoteUdp, localUdp) }, "vowifi-notvpn-rx").apply {
                    isDaemon = true
                    start()
                }

                // RFC 1928: UDP association stays alive until the TCP control stream closes.
                while (!closed.get()) {
                    if (input.read() < 0) break
                }
                tx.interrupt()
                rx.interrupt()
            } catch (_: Throwable) {
            } finally {
                close()
            }
        }

        private fun pumpClientToPhysical(
            localUdp: RelayDatagramEndpoint,
            remoteUdp: RelayDatagramEndpoint,
        ) {
            val buf = ByteArray(65535)
            val dnsCache = HashMap<String, InetAddress>()
            var consecutiveSendErrors = 0
            while (!closed.get()) {
                val pkt = try {
                    localUdp.receive(buf)
                } catch (_: SocketTimeoutException) {
                    continue
                } catch (_: Throwable) {
                    if (closed.get()) break else continue
                }
                if (!pkt.address.isLoopbackAddress) continue
                clientUdpEndpoint = InetSocketAddress(pkt.address, pkt.port)
                val src = if (pkt.offset == 0) pkt.data else pkt.data.copyOfRange(pkt.offset, pkt.offset + pkt.length)
                val parsed = unwrapSocks5Udp(src, pkt.length, dnsCache) ?: continue
                try {
                    remoteUdp.send(
                        RelayDatagram(
                            data = parsed.payload,
                            offset = parsed.payloadOffset,
                            length = parsed.payloadLength,
                            address = parsed.targetAddress,
                            port = parsed.targetPort,
                        ),
                    )
                    consecutiveSendErrors = 0
                } catch (_: Throwable) {
                    consecutiveSendErrors += 1
                    if (consecutiveSendErrors >= 3) {
                        // Underlying bound physical interface went down (e.g. Wi-Fi lost);
                        // close session so the caller immediately re-associates on active link.
                        close()
                        break
                    }
                }
            }
        }

        private fun pumpPhysicalToClient(
            remoteUdp: RelayDatagramEndpoint,
            localUdp: RelayDatagramEndpoint,
        ) {
            val buf = ByteArray(65535)
            while (!closed.get()) {
                val pkt = try {
                    remoteUdp.receive(buf)
                } catch (_: SocketTimeoutException) {
                    continue
                } catch (_: Throwable) {
                    if (closed.get()) break else continue
                }
                val clientAddr = clientUdpEndpoint ?: continue
                val src = if (pkt.offset == 0) pkt.data else pkt.data.copyOfRange(pkt.offset, pkt.offset + pkt.length)
                val wrapped = wrapSocks5Udp(pkt.address, pkt.port, src, pkt.length) ?: continue
                runCatching {
                    localUdp.send(
                        RelayDatagram(
                            data = wrapped,
                            offset = 0,
                            length = wrapped.size,
                            address = clientAddr.address,
                            port = clientAddr.port,
                        ),
                    )
                }
            }
        }

        private class UnwrappedDatagram(
            val targetAddress: InetAddress,
            val targetPort: Int,
            val payload: ByteArray,
            val payloadOffset: Int,
            val payloadLength: Int,
        )

        private fun unwrapSocks5Udp(
            buf: ByteArray,
            len: Int,
            dnsCache: MutableMap<String, InetAddress>,
        ): UnwrappedDatagram? {
            if (len < 10 || buf[2].toInt() != 0) return null
            val atyp = buf[3].toInt() and 0xFF
            val targetAddr: InetAddress
            val portOffset: Int
            when (atyp) {
                0x01 -> {
                    if (len < 10) return null
                    targetAddr = InetAddress.getByAddress(buf.copyOfRange(4, 8))
                    portOffset = 8
                }
                0x03 -> {
                    val hostLen = buf[4].toInt() and 0xFF
                    if (hostLen == 0 || len < 5 + hostLen + 2) return null
                    val host = String(buf, 5, hostLen, StandardCharsets.UTF_8)
                    targetAddr = dnsCache[host] ?: runCatching {
                        transport.resolve(host).also { dnsCache[host] = it }
                    }.onFailure { err ->
                        runCatching {
                            android.util.Log.w(
                                "VowifiNotVpnBridge",
                                "Physical DNS resolve failed for $host: ${err.message}",
                            )
                        }
                    }.getOrNull() ?: return null
                    portOffset = 5 + hostLen
                }
                0x04 -> {
                    if (len < 22) return null
                    targetAddr = InetAddress.getByAddress(buf.copyOfRange(4, 20))
                    portOffset = 20
                }
                else -> return null
            }
            val port = ((buf[portOffset].toInt() and 0xFF) shl 8) or (buf[portOffset + 1].toInt() and 0xFF)
            val dataOffset = portOffset + 2
            if (port <= 0 || dataOffset > len) return null
            return UnwrappedDatagram(
                targetAddress = targetAddr,
                targetPort = port,
                payload = buf,
                payloadOffset = dataOffset,
                payloadLength = len - dataOffset,
            )
        }

        private fun wrapSocks5Udp(
            srcAddr: InetAddress,
            srcPort: Int,
            payload: ByteArray,
            payloadLen: Int,
        ): ByteArray? {
            var rawAddr = srcAddr.address
            // Normalize IPv4-mapped IPv6 addresses (::ffff:a.b.c.d) to canonical 4-byte IPv4.
            if (rawAddr.size == 16 &&
                (0 until 10).all { rawAddr[it].toInt() == 0 } &&
                (rawAddr[10].toInt() and 0xFF) == 0xFF &&
                (rawAddr[11].toInt() and 0xFF) == 0xFF
            ) {
                rawAddr = rawAddr.copyOfRange(12, 16)
            }
            val atyp: Byte = when (rawAddr.size) {
                4 -> 0x01
                16 -> 0x04
                else -> return null
            }
            val out = ByteArray(4 + rawAddr.size + 2 + payloadLen)
            out[0] = 0x00
            out[1] = 0x00
            out[2] = 0x00
            out[3] = atyp
            System.arraycopy(rawAddr, 0, out, 4, rawAddr.size)
            val portPos = 4 + rawAddr.size
            out[portPos] = ((srcPort ushr 8) and 0xFF).toByte()
            out[portPos + 1] = (srcPort and 0xFF).toByte()
            System.arraycopy(payload, 0, out, portPos + 2, payloadLen)
            return out
        }

        private fun readExact(input: InputStream, count: Int): ByteArray {
            val out = ByteArray(count)
            var off = 0
            while (off < count) {
                val n = input.read(out, off, count - off)
                if (n < 0) throw EOFException("Unexpected EOF during SOCKS5 handshake")
                off += n
            }
            return out
        }

        override fun close() {
            if (!closed.compareAndSet(false, true)) return
            runCatching { controlSocket.close() }
            runCatching { localRelaySocket?.close() }
            runCatching { outboundSocket?.close() }
            runCatching { outboundTcpSocket?.close() }
            onClosed(this)
        }
    }

    companion object {
        @Throws(Exception::class)
        fun startAndroidNotVpn(context: Context): VowifiPhysicalNetworkSocksBridge {
            // Fail fast before opening listeners if no non-VPN network is online.
            val env = AndroidNotVpnDatagramTransport.inspectEnvironment(context)
            if (env["physical_ready"] != true) {
                throw IllegalStateException("未检测到可用的底层物理网络（Wi-Fi / 移动数据），无法绕过本机 VPN 直连")
            }
            return startWithTransport(AndroidNotVpnDatagramTransport(context))
        }

        @Throws(Exception::class)
        internal fun startWithTransport(
            transport: PhysicalDatagramTransport,
        ): VowifiPhysicalNetworkSocksBridge {
            val loopback = InetAddress.getByName("127.0.0.1")
            val server = ServerSocket(0, 8, loopback)
            return VowifiPhysicalNetworkSocksBridge(server, transport)
        }
    }
}
