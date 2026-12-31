import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../utils/platform_adapter.dart';
import '../utils/swallowed_error.dart';
import 'apdu_exchange.dart';
import 'omapi_apdu_bridge.dart';
import 'reader_lease.dart';
import 'vowifi_log_store.dart';
import 'vowifi_preflight_net_stub.dart'
    if (dart.library.io) 'vowifi_preflight_net_io.dart' as preflight_net;

final Logger _log = Logger('VoWifiPreflightService');

enum VoWifiCheckStatus { pass, warn, fail, skipped }

class VoWifiCheckItem {
  const VoWifiCheckItem({
    required this.title,
    required this.status,
    required this.detail,
  });

  final String title;
  final VoWifiCheckStatus status;
  final String detail;
}

class VoWifiPreflightReport {
  const VoWifiPreflightReport({
    required this.items,
    required this.advice,
    this.mcc,
    this.mnc,
    this.derivedEpdg,
    this.httpExitIp,
    this.httpCountry,
    this.udpExitIp,
    this.udpReachable = false,
    this.fakeIpDetected = false,
    this.realEpdgIps = const [],
    this.usimAkaReady = false,
  });

  final List<VoWifiCheckItem> items;
  final List<String> advice;
  final String? mcc;
  final String? mnc;
  final String? derivedEpdg;
  final String? httpExitIp;
  final String? httpCountry;
  final String? udpExitIp;
  final bool udpReachable;
  final bool fakeIpDetected;
  final List<String> realEpdgIps;
  final bool usimAkaReady;

  bool get allHealthy =>
      items.every(
        (item) =>
            item.status == VoWifiCheckStatus.pass ||
            item.status == VoWifiCheckStatus.skipped,
      );
}

/// Read-only 3-second pre-flight checker for Wi-Fi Calling:
/// 1. SIM / OMAPI USIM logical-channel & harmless dummy AKA `AUTHENTICATE` probe
///    (strictly single-channel via `VoWifiReaderLease` + `OmapiVoWifiApduBridge`;
///    never calls `Session.closeChannels()`, never alters SIM state or PIN retries).
/// 2. HTTP egress IP / country probe (direct or via configured SOCKS5 proxy).
/// 3. Real STUN UDP reachability & UDP egress IP probe (direct or via SOCKS5
///    `UDP ASSOCIATE`), verifying `HTTP Exit IP == UDP Exit IP`.
/// 4. ePDG DNS Fake-IP detection + DoH (`223.5.5.5` / `1.1.1.1` / `dns.google`)
///    public ePDG existence check.
class VoWifiPreflightService {
  const VoWifiPreflightService({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('proletarius/vowifi');

  final MethodChannel _channel;

  static String deriveStandardEpdg(String mcc, String mnc) {
    final cleanMcc = mcc.trim();
    var cleanMnc = mnc.trim();
    if (cleanMcc.length != 3 || (cleanMnc.length != 2 && cleanMnc.length != 3)) {
      return '';
    }
    if (cleanMnc.length == 2) {
      cleanMnc = '0$cleanMnc';
    }
    return 'epdg.epc.mnc$cleanMnc.mcc$cleanMcc.pub.3gppnetwork.org';
  }

  static List<int>? _tryParseIpv4(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.contains('.')) return null;
    try {
      final b = Uri.parseIPv4Address(trimmed);
      return b.length == 4 ? b : null;
    } on FormatException {
      return null;
    }
  }

  static List<int>? _tryParseIpv6(String raw) {
    var trimmed = raw.trim();
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      trimmed = trimmed.substring(1, trimmed.length - 1);
    }
    if (!trimmed.contains(':')) return null;
    try {
      final b = Uri.parseIPv6Address(trimmed);
      return b.length == 16 ? b : null;
    } on FormatException {
      return null;
    }
  }

  static String _formatIpv6Bytes(Uint8List raw) {
    final words = List<int>.generate(
      8,
      (i) => (raw[i * 2] << 8) | raw[i * 2 + 1],
    );
    var bestStart = -1;
    var bestLen = 0;
    var curStart = -1;
    var curLen = 0;
    for (var i = 0; i < 8; i++) {
      if (words[i] == 0) {
        if (curStart < 0) curStart = i;
        curLen++;
        if (curLen > bestLen && curLen >= 2) {
          bestStart = curStart;
          bestLen = curLen;
        }
      } else {
        curStart = -1;
        curLen = 0;
      }
    }
    if (bestStart < 0) {
      return words.map((w) => w.toRadixString(16)).join(':');
    }
    final left = words
        .sublist(0, bestStart)
        .map((w) => w.toRadixString(16))
        .join(':');
    final right = words
        .sublist(bestStart + bestLen)
        .map((w) => w.toRadixString(16))
        .join(':');
    return '$left::$right';
  }

  static bool isIpLiteral(String rawIp) =>
      _tryParseIpv4(rawIp) != null || _tryParseIpv6(rawIp) != null;

  static bool isFakeIpAddress(String rawIp) {
    final b = _tryParseIpv4(rawIp);
    if (b == null) return false;
    if (b[0] == 198 && (b[1] == 18 || b[1] == 19)) return true;
    if (b[0] == 28) return true;
    return false;
  }

  static bool isUsablePublicIp(String rawIp) {
    final v4 = _tryParseIpv4(rawIp);
    if (v4 != null) {
      if (v4[0] == 0 || v4[0] == 10 || v4[0] == 127) return false;
      if (v4[0] == 169 && v4[1] == 254) return false;
      if (v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31) return false;
      if (v4[0] == 192 && v4[1] == 168) return false;
      if (v4[0] >= 224) return false;
      if (isFakeIpAddress(rawIp)) return false;
      return true;
    }
    final v6 = _tryParseIpv6(rawIp);
    if (v6 != null) {
      final allZeroExceptLast = v6.sublist(0, 15).every((b) => b == 0);
      if (allZeroExceptLast && (v6[15] == 0 || v6[15] == 1)) return false;
      if (v6[0] == 0xFF) return false;
      if (v6[0] == 0xFE && (v6[1] & 0xC0) == 0x80) return false;
      if ((v6[0] & 0xFE) == 0xFC) return false;
      return true;
    }
    return false;
  }

  /// Builds a harmless 3GPP TS 31.102 3G/AKA `AUTHENTICATE` command (`00 88 00 81`)
  /// with synthetic 16-byte RAND/AUTN. A real USIM rejects the MAC with `SW=9862`
  /// without decrementing PIN counters or mutating card state, proving ARA-M
  /// permits USIM AKA authentication.
  static String buildHarmlessFakeAkaApduHex() {
    final rand = List<int>.filled(16, 0x11);
    final autn = List<int>.filled(16, 0x22);
    final bytes = <int>[0x00, 0x88, 0x00, 0x81, 0x22, 0x10, ...rand, 0x10, ...autn, 0x00];
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join();
  }

  static String? extractSimStatusWordFromError(Object error) {
    final match = RegExp(
      r'SIM status\s+([0-9A-Fa-f]{4})',
      caseSensitive: false,
    ).firstMatch(error.toString());
    return match?.group(1)?.toUpperCase();
  }

  /// Builds a 20-byte RFC 5389 STUN Binding Request (`0x0001`, cookie `0x2112A442`).
  static Uint8List buildStunBindingRequest([Random? rng]) {
    final random = rng ?? Random.secure();
    final pkt = Uint8List(20);
    final bd = ByteData.sublistView(pkt);
    bd.setUint16(0, 0x0001, Endian.big);
    bd.setUint16(2, 0x0000, Endian.big);
    bd.setUint32(4, 0x2112A442, Endian.big);
    for (var i = 8; i < 20; i++) {
      pkt[i] = random.nextInt(256);
    }
    return pkt;
  }

  /// Parses `XOR-MAPPED-ADDRESS (0x0020)` or `MAPPED-ADDRESS (0x0001)` from a STUN reply.
  static String? parseStunMappedIp(Uint8List packet) {
    if (packet.length < 20) return null;
    final bd = ByteData.sublistView(packet);
    final msgType = bd.getUint16(0, Endian.big);
    final msgLen = bd.getUint16(2, Endian.big);
    final cookie = bd.getUint32(4, Endian.big);
    if (msgType != 0x0101 || cookie != 0x2112A442 || 20 + msgLen > packet.length) {
      return null;
    }
    var pos = 20;
    final limit = 20 + msgLen;
    while (pos + 4 <= limit) {
      final attrType = bd.getUint16(pos, Endian.big);
      final attrLen = bd.getUint16(pos + 2, Endian.big);
      if (pos + 4 + attrLen > limit) break;
      final valPos = pos + 4;
      if (attrType == 0x0020 && attrLen >= 8) {
        final family = packet[valPos + 1];
        if (family == 0x01) {
          final xIp = bd.getUint32(valPos + 4, Endian.big) ^ 0x2112A442;
          return '${(xIp >> 24) & 0xFF}.${(xIp >> 16) & 0xFF}.${(xIp >> 8) & 0xFF}.${xIp & 0xFF}';
        } else if (family == 0x02 && attrLen >= 20) {
          final raw = Uint8List(16);
          final mask = Uint8List(16);
          ByteData.sublistView(mask).setUint32(0, 0x2112A442, Endian.big);
          mask.setRange(4, 16, packet.sublist(8, 20));
          for (var i = 0; i < 16; i++) {
            raw[i] = packet[valPos + 4 + i] ^ mask[i];
          }
          return _formatIpv6Bytes(raw);
        }
      } else if (attrType == 0x0001 && attrLen >= 8 && packet[valPos + 1] == 0x01) {
        return '${packet[valPos + 4]}.${packet[valPos + 5]}.${packet[valPos + 6]}.${packet[valPos + 7]}';
      }
      pos += 4 + ((attrLen + 3) & ~3);
    }
    return null;
  }

  static ({String host, int port})? parseSocks5HostPort(String rawProxy) {
    var trimmed = rawProxy.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase().startsWith('socks5://')) {
      trimmed = trimmed.substring('socks5://'.length);
    } else if (trimmed.toLowerCase().startsWith('socks5h://')) {
      trimmed = trimmed.substring('socks5h://'.length);
    }
    final colon = trimmed.lastIndexOf(':');
    if (colon <= 0 || colon == trimmed.length - 1) return null;
    final host = trimmed.substring(0, colon).trim().replaceAll('[', '').replaceAll(']', '');
    final port = int.tryParse(trimmed.substring(colon + 1).trim());
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return (host: host, port: port);
  }

  Future<VoWifiPreflightReport> run({
    required Adapter adapter,
    required Reader? reader,
    required bool sessionActive,
    String customEpdg = '',
    String proxy = '',
    bool bypassVpn = false,
    String? fallbackIccid,
    VoWifiLogStore? logStore,
  }) async {
    final logs = logStore ?? VoWifiLogStore.instance;
    final items = <VoWifiCheckItem>[];
    final advice = <String>[];

    logs.add('DIAG', '开始执行 Wi-Fi Calling 3 秒连接前链路与鉴权体检…', level: VoWifiLogLevel.stage);

    String? mcc;
    String? mnc;
    var usimAkaReady = false;

    // 1. SIM / USIM AKA authentication probe (only when reader is selected & idle)
    if (sessionActive) {
      items.add(
        const VoWifiCheckItem(
          title: 'SIM / USIM AKA 鉴权通道',
          status: VoWifiCheckStatus.skipped,
          detail: '当前已有运行中的 VoWiFi 会话独占读卡器，已跳过 APDU 探测。',
        ),
      );
    } else if (reader == null) {
      items.add(
        const VoWifiCheckItem(
          title: 'SIM / USIM AKA 鉴权通道',
          status: VoWifiCheckStatus.warn,
          detail: '尚未选择读卡器或本机卡槽，仅执行网络与代理链路检测。',
        ),
      );
    } else {
      final simResult = await _probeSimUsimAka(
        adapter: adapter,
        reader: reader,
        fallbackIccid: fallbackIccid,
      );
      mcc = simResult.mcc;
      mnc = simResult.mnc;
      usimAkaReady = simResult.akaReady;
      items.add(simResult.item);
      if (simResult.advice != null) {
        advice.add(simResult.advice!);
      }
      logs.add(
        'DIAG',
        'SIM 鉴权体检：${simResult.item.detail}',
        level: simResult.item.status == VoWifiCheckStatus.pass
            ? VoWifiLogLevel.success
            : (simResult.item.status == VoWifiCheckStatus.fail
                  ? VoWifiLogLevel.error
                  : VoWifiLogLevel.warn),
      );
    }

    // 2. Android VPN / NOT_VPN physical network check when bypassVpn is toggled
    final userSocks = parseSocks5HostPort(proxy);
    var effectiveSocks = userSocks;
    var usingNotVpnProbeBridge = false;
    if (PlatformX.isAndroid && userSocks == null) {
      try {
        final methodName = bypassVpn ? 'startNotVpnProbe' : 'probeNotVpn';
        final rawEnv = await _channel
            .invokeMethod<String>(methodName)
            .timeout(const Duration(seconds: 2));
        if (rawEnv != null && rawEnv.isNotEmpty) {
          final env = jsonDecode(rawEnv);
          if (env is Map) {
            final vpnActive = env['vpn_active'] == true;
            final physicalReady = env['physical_ready'] == true;
            final transport = env['physical_transport']?.toString() ?? 'none';
            final bridgeProxy = env['proxy']?.toString() ?? '';
            if (bypassVpn && physicalReady && bridgeProxy.isNotEmpty) {
              final parsedBridge = parseSocks5HostPort(bridgeProxy);
              if (parsedBridge != null) {
                effectiveSocks = parsedBridge;
                usingNotVpnProbeBridge = true;
              }
            }
            if (bypassVpn && !physicalReady) {
              items.add(
                const VoWifiCheckItem(
                  title: '绕过本机 VPN 物理通道',
                  status: VoWifiCheckStatus.fail,
                  detail: '已开启「绕过本机 VPN 直连」，但当前未检测到可用的底层 Wi-Fi / 蜂窝网络。',
                ),
              );
            } else if (bypassVpn && physicalReady) {
              items.add(
                VoWifiCheckItem(
                  title: '绕过本机 VPN 物理通道',
                  status: VoWifiCheckStatus.pass,
                  detail: vpnActive
                      ? '检测到系统 VPN 开启，已直接绑定底层物理网络 ($transport) 实测绕过通道。'
                      : '当前未开启系统 VPN，底层物理网络 ($transport) 直连就绪。',
                ),
              );
            }
          }
        }
      } catch (e, st) {
        logSwallowed(_log, 'probeNotVpn', e, st);
      }
    }

    // 3. HTTP egress & STUN UDP reachability check (in parallel for <3s speed)
    var epdgHost = customEpdg.trim();
    if (epdgHost.contains(':')) {
      epdgHost = epdgHost.split(':').first.trim();
    }
    if (epdgHost.isEmpty && mcc != null && mnc != null) {
      epdgHost = deriveStandardEpdg(mcc, mnc);
    }

    late final ({String? ip, String? country, String? error}) httpRes;
    late final ({String? ip, String? error}) stunRes;
    late final ({List<String> localIps, List<String> realIps, bool fakeIp}) dnsRes;
    try {
      final httpFuture = preflight_net.probeHttpExit(effectiveSocks);
      final stunFuture = preflight_net.probeStunUdp(
        effectiveSocks,
        buildStunBindingRequest(),
        parseStunMappedIp,
      );
      final dnsFuture = epdgHost.isNotEmpty
          ? preflight_net.probeEpdgDnsAndDoh(
              epdgHost: epdgHost,
              socks: effectiveSocks,
              isIpLiteral: isIpLiteral,
              isUsablePublicIp: isUsablePublicIp,
              isFakeIpAddress: isFakeIpAddress,
              buildWireQuery: buildRfc8484WireQuery,
              parseWireAnswers: parseRfc8484WireAnswers,
            )
          : Future.value(
              (
                localIps: const <String>[],
                realIps: const <String>[],
                fakeIp: false,
              ),
            );

      httpRes = await httpFuture;
      stunRes = await stunFuture;
      dnsRes = await dnsFuture;
    } finally {
      if (usingNotVpnProbeBridge) {
        try {
          await _channel
              .invokeMethod<String>('stopNotVpnProbe')
              .timeout(const Duration(seconds: 1));
        } catch (e, st) {
          logSwallowed(_log, 'stopNotVpnProbe', e, st);
        }
      }
    }

    final httpTitle = userSocks != null
        ? 'SOCKS5 HTTP 出口检测'
        : (usingNotVpnProbeBridge ? '物理网卡直连 HTTP 出口' : '当前网络 HTTP 出口');
    if (httpRes.ip != null) {
      final loc = (httpRes.country ?? '').isNotEmpty ? ' (${httpRes.country})' : '';
      items.add(
        VoWifiCheckItem(
          title: httpTitle,
          status: VoWifiCheckStatus.pass,
          detail: '出口 IP: ${httpRes.ip}$loc',
        ),
      );
    } else {
      items.add(
        VoWifiCheckItem(
          title: httpTitle,
          status: VoWifiCheckStatus.warn,
          detail: '未能读取 HTTP 出口信息：${httpRes.error ?? '连接超时'}',
        ),
      );
    }

    if (stunRes.ip != null) {
      final mismatch =
          httpRes.ip != null &&
          stunRes.ip != null &&
          httpRes.ip != stunRes.ip;
      items.add(
        VoWifiCheckItem(
          title: 'UDP 隧道连通性 (STUN 实测)',
          status: mismatch ? VoWifiCheckStatus.warn : VoWifiCheckStatus.pass,
          detail: mismatch
              ? 'UDP 可达 (出口 ${stunRes.ip})，但与 HTTP 出口 (${httpRes.ip}) 不一致'
              : (usingNotVpnProbeBridge
                    ? '物理网卡 UDP 通路正常（出口 IP: ${stunRes.ip}）'
                    : 'UDP 通路正常（出口 IP: ${stunRes.ip}）'),
        ),
      );
      if (mismatch) {
        advice.add(
          '检测到 HTTP 出口 (${httpRes.ip}) 与 UDP 出口 (${stunRes.ip}) 不一致：若目标运营商锁归属地 IP，请确认代理节点已开启 UDP 转发并在配置中显式填写本地 SOCKS5 端口。',
        );
      }
      logs.add(
        'DIAG',
        'UDP STUN 体检通过 · 出口 IP=${stunRes.ip}${httpRes.country != null ? ' · HTTP 地区=${httpRes.country}' : ''}',
        level: mismatch ? VoWifiLogLevel.warn : VoWifiLogLevel.success,
      );
    } else {
      items.add(
        VoWifiCheckItem(
          title: 'UDP 隧道连通性 (STUN 实测)',
          status: VoWifiCheckStatus.fail,
          detail: userSocks != null
              ? '经 SOCKS5 (${userSocks.host}:${userSocks.port}) 的 UDP Associate 不通：${stunRes.error ?? '超时'}'
              : '当前网络 UDP 直连不通：${stunRes.error ?? '超时'}',
        ),
      );
      advice.add(
        userSocks != null
            ? '当前 SOCKS5 代理节点的 UDP Associate 无法转发数据包（IKEv2 必须走 UDP 500/4500），请更换带「UDP 可用」标记的节点；若使用 VOXI / giffgaff / 3HK 等不锁 IP 卡，可清空代理改用直连并开启「绕过本机 VPN」。'
            : '当前网络阻止了出站 UDP 数据包（常见于校园网/酒店 Wi-Fi 或不支持 UDP 的全局 TUN 代理），请切换支持 UDP 的网络或启用「绕过本机 VPN 直连」。',
      );
      logs.add(
        'DIAG',
        'UDP STUN 体检失败：${stunRes.error ?? '超时'}',
        level: VoWifiLogLevel.error,
      );
    }

    // 4. ePDG DNS & DoH check
    if (epdgHost.isNotEmpty) {
      if (!usingNotVpnProbeBridge && dnsRes.realIps.isNotEmpty) {
        final fakeNote = dnsRes.fakeIp
            ? '（检测到系统 DNS 返回 Fake-IP ${dnsRes.localIps.join(',')}，拉起时将自动绕过）'
            : '';
        items.add(
          VoWifiCheckItem(
            title: '运营商 ePDG 网关解析',
            status: VoWifiCheckStatus.pass,
            detail: '$epdgHost -> ${dnsRes.realIps.take(2).join(', ')}$fakeNote',
          ),
        );
        logs.add(
          'DIAG',
          'ePDG 解析就绪：$epdgHost -> ${dnsRes.realIps.take(2).join(', ')}$fakeNote',
          level: VoWifiLogLevel.success,
        );
      } else if (usingNotVpnProbeBridge && dnsRes.realIps.isNotEmpty) {
        items.add(
          VoWifiCheckItem(
            title: '运营商 ePDG 网关解析',
            status: VoWifiCheckStatus.pass,
            detail: '$epdgHost -> ${dnsRes.realIps.take(2).join(', ')}（物理网卡直连免受 Fake-IP 干扰）',
          ),
        );
        logs.add(
          'DIAG',
          'ePDG 解析就绪：$epdgHost -> ${dnsRes.realIps.take(2).join(', ')}（物理网卡直连）',
          level: VoWifiLogLevel.success,
        );
      } else if (dnsRes.localIps.any(isUsablePublicIp)) {
        final usable = dnsRes.localIps.where(isUsablePublicIp).take(2).join(', ');
        items.add(
          VoWifiCheckItem(
            title: '运营商 ePDG 网关解析',
            status: VoWifiCheckStatus.pass,
            detail: '$epdgHost -> $usable',
          ),
        );
      } else {
        items.add(
          VoWifiCheckItem(
            title: '运营商 ePDG 网关解析',
            status: VoWifiCheckStatus.fail,
            detail: '公网 DNS 未查到 $epdgHost 的有效记录',
          ),
        );
        advice.add(
          '公网 DoH 未查到 $epdgHost：说明该运营商可能未开放公网 Wi-Fi Calling（例如中国内地三大运营商），或使用了非标准自定义 ePDG 域名。',
        );
        logs.add(
          'DIAG',
          '未查到公网 ePDG 记录 ($epdgHost)，该运营商可能未开放公网 VoWiFi 或需自定义 ePDG',
          level: VoWifiLogLevel.error,
        );
      }
    }

    final hasFailure = items.any((i) => i.status == VoWifiCheckStatus.fail);
    if (advice.isEmpty && stunRes.ip != null && !hasFailure) {
      advice.add('网络 UDP 通路、ePDG 解析与鉴权前置条件正常，可直接点击「拉起 Wi-Fi 通话」。');
    }

    return VoWifiPreflightReport(
      items: items,
      advice: advice,
      mcc: mcc,
      mnc: mnc,
      derivedEpdg: epdgHost.isEmpty ? null : epdgHost,
      httpExitIp: httpRes.ip,
      httpCountry: httpRes.country,
      udpExitIp: stunRes.ip,
      udpReachable: stunRes.ip != null,
      fakeIpDetected: dnsRes.fakeIp,
      realEpdgIps: dnsRes.realIps,
      usimAkaReady: usimAkaReady,
    );
  }

  Future<
    ({
      VoWifiCheckItem item,
      String? mcc,
      String? mnc,
      bool akaReady,
      String? advice,
    })
  > _probeSimUsimAka({
    required Adapter adapter,
    required Reader reader,
    String? fallbackIccid,
  }) async {
    VoWifiReaderLease? lease;
    OmapiVoWifiApduBridge? omapiBridge;
    Channel? rawChannel;
    try {
      if (adapter.connectedReader?.id != reader.id) {
        await adapter.connect(reader).timeout(const Duration(seconds: 5));
      }
      try {
        lease = await VoWifiReaderLease.acquire(adapter, reader);
      } on StateError catch (e) {
        if (!e.message.contains('The SIM reader is busy')) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        lease = await VoWifiReaderLease.acquire(adapter, reader);
      }
      final fakeAkaHex = buildHarmlessFakeAkaApduHex();

      Future<List<String>> runBatch(List<String> cmds) async {
        if (reader.source is OmapiAdapter) {
          omapiBridge ??= OmapiVoWifiApduBridge(
            reader.source as OmapiAdapter,
            fallbackIccid: fallbackIccid,
          );
          return lease!.runBatch(() => omapiBridge!.exchange(cmds));
        }
        rawChannel ??= await lease!.runBatch(() => lease!.source.openChannel());
        final ch = rawChannel!;
        final exchange = VoWifiApduExchange((apdu) {
          if (ch is BaseChannel) return ch.sendRawApdu(apdu);
          final cla = apdu[0], ins = apdu[1], p1 = apdu[2], p2 = apdu[3];
          if (apdu.length == 4) return ch.transmit(cla, ins, p1, p2);
          if (apdu.length == 5) return ch.transmit(cla, ins, p1, p2, null, apdu[4]);
          final lc = apdu[4];
          final data = apdu.sublist(5, 5 + lc);
          final le = apdu.length > 5 + lc ? apdu[5 + lc] : null;
          return ch.transmit(cla, ins, p1, p2, data, le);
        });
        return lease!.runBatch(() => exchange.exchange(cmds));
      }

      // 1. Discover USIM AID via EF_DIR record 1
      var usimAid = OmapiVoWifiApduBridge.usimPartialAid;
      try {
        final dir = await runBatch(['00A40004023F00', '00A40004022F00', '00B2010400']);
        if (dir.length == 3 && dir[2].length > 8) {
          final extracted = _extractUsimAidHex(dir[2]);
          if (extracted != null) usimAid = extracted;
        }
      } catch (e) {
        final msg = e.toString();
        if (msg.contains('ARA-M') || msg.contains('SecurityException')) {
          return (
            item: VoWifiCheckItem(
              title: 'SIM / USIM AKA 鉴权通道',
              status: VoWifiCheckStatus.fail,
              detail: '本机卡槽 ARA-M 未放行 USIM 访问，无法免 Root 鉴权。',
            ),
            mcc: null,
            mnc: null,
            akaReady: false,
            advice: '当前 SIM 卡的 ARA-M 访问规则未放行本应用访问 USIM（或仅放行了 ISD-R 写卡）：请将卡片放入 USB CCID / 蓝牙读卡器，或使用写入了社区 ARA-M 白名单的可插拔 eUICC。',
          );
        }
      }

      final aidLenHex = (usimAid.length ~/ 2).toRadixString(16).padLeft(2, '0').toUpperCase();
      final selectUsim = '00A40404$aidLenHex$usimAid';

      // 2. Read EF_IMSI (6F07) & EF_AD (6FAD) for MCC/MNC
      String? mcc;
      String? mnc;
      try {
        final imsiBatch = await runBatch([selectUsim, '00A40004026F07', '00B0000009']);
        final adBatch = await runBatch([selectUsim, '00A40004026FAD', '00B0000004']);
        final parsed = _parsePlmnFromImsiAndAd(imsiBatch.last, adBatch.last);
        mcc = parsed?.mcc;
        mnc = parsed?.mnc;
      } catch (e, st) {
        logSwallowed(_log, 'readPlmnFromUsim', e, st);
      }

      // 3. Send harmless dummy AKA AUTHENTICATE (expecting SW=9862 MAC mismatch).
      // VoWifiApduExchange throws StateError('SIM status 9862') on non-9000 SW,
      // which proves ARA-M allowed the command to reach the USIM AKA engine.
      String sw;
      try {
        final authResp = await runBatch([selectUsim, fakeAkaHex]);
        final lastHex = authResp.last.toUpperCase();
        sw = lastHex.length >= 4 ? lastHex.substring(lastHex.length - 4) : lastHex;
      } catch (e) {
        final extractedSw = extractSimStatusWordFromError(e);
        if (extractedSw == null) rethrow;
        sw = extractedSw;
      }
      final plmnTag = (mcc != null && mnc != null) ? ' (PLMN $mcc-$mnc)' : '';

      if (sw == '9862' || sw == '9000' || sw.startsWith('61')) {
        return (
          item: VoWifiCheckItem(
            title: 'SIM / USIM AKA 鉴权通道',
            status: VoWifiCheckStatus.pass,
            detail: 'USIM 硬件 AKA 引擎正常响应 (SW=$sw)$plmnTag',
          ),
          mcc: mcc,
          mnc: mnc,
          akaReady: true,
          advice: null,
        );
      }
      return (
        item: VoWifiCheckItem(
          title: 'SIM / USIM AKA 鉴权通道',
          status: VoWifiCheckStatus.warn,
          detail: 'USIM 通道可打开，测试鉴权返回 SW=$sw$plmnTag',
        ),
        mcc: mcc,
        mnc: mnc,
        akaReady: false,
        advice: sw == '6982'
            ? '卡片返回 SW=6982（安全状态不满足）：该卡可能开启了 SIM PIN 锁，请先解锁 PIN 后再拉起 VoWiFi。'
            : null,
      );
    } catch (e) {
      final text = e.toString();
      final isAram = text.contains('ARA-M') || text.contains('SecurityException');
      final isBusy = text.contains('The SIM reader is busy');
      return (
        item: VoWifiCheckItem(
          title: 'SIM / USIM AKA 鉴权通道',
          status: VoWifiCheckStatus.fail,
          detail: isAram
              ? '本机卡槽 ARA-M 未放行 USIM 鉴权通道'
              : isBusy
              ? '读卡器正忙（后台卡片刷新尚未释放通道），请稍候 1–2 秒点击「重新检测」'
              : '读卡器 USIM 探测异常：$text',
        ),
        mcc: null,
        mnc: null,
        akaReady: false,
        advice: isAram
            ? '当前卡内 ARA-M 规则未授权 USIM AKA 鉴权：请改用外接 USB / 蓝牙读卡器或支持 USIM ARA-M 的可写 eSIM。'
            : null,
      );
    } finally {
      if (omapiBridge != null && lease != null) {
        try {
          await lease.runBatch(() => omapiBridge!.close());
        } catch (e, st) {
          logSwallowed(_log, 'closeOmapiBridge', e, st);
        }
      }
      if (rawChannel != null && lease != null) {
        try {
          await lease.runBatch(() => rawChannel!.close());
        } catch (e, st) {
          logSwallowed(_log, 'closeRawChannel', e, st);
        }
      }
      try {
        await lease?.close();
      } catch (e, st) {
        logSwallowed(_log, 'closeReaderLease', e, st);
      }
    }
  }

  static String? _extractUsimAidHex(String respHex) {
    final clean = respHex.toUpperCase();
    final idx = clean.indexOf('A0000000871002');
    if (idx < 0) return null;
    final end = (idx + 32 <= clean.length - 4) ? idx + 32 : clean.length - 4;
    if (end <= idx) return null;
    final sub = clean.substring(idx, end);
    return sub.length.isEven ? sub : null;
  }

  static ({String mcc, String mnc})? _parsePlmnFromImsiAndAd(
    String imsiHex,
    String adHex,
  ) {
    if (imsiHex.length < 22 || adHex.length < 12) return null;
    final imsiBody = imsiHex.substring(0, imsiHex.length - 4);
    final adBody = adHex.substring(0, adHex.length - 4);
    final lenByte = int.tryParse(imsiBody.substring(0, 2), radix: 16) ?? 0;
    if (lenByte < 4 || imsiBody.length < (1 + lenByte) * 2) return null;
    final digits = StringBuffer();
    for (var i = 2; i < (1 + lenByte) * 2; i += 2) {
      final b = int.tryParse(imsiBody.substring(i, i + 2), radix: 16) ?? 0xFF;
      final lo = b & 0x0F;
      final hi = (b >> 4) & 0x0F;
      if (lo <= 9) digits.write(lo);
      if (hi <= 9) digits.write(hi);
    }
    final allDigits = digits.toString();
    if (allDigits.length < 7) return null;
    final imsi = allDigits.substring(1);
    final adByte3 = int.tryParse(adBody.substring(6, 8), radix: 16) ?? 2;
    var mncLen = adByte3 & 0x0F;
    if (mncLen != 2 && mncLen != 3) mncLen = 2;
    if (imsi.length < 3 + mncLen) return null;
    return (mcc: imsi.substring(0, 3), mnc: imsi.substring(3, 3 + mncLen));
  }

  static List<int>? ecsIpv4PrefixForHost(String host) {
    final match = RegExp(
      r'\.mcc(\d{3})\.',
      caseSensitive: false,
    ).firstMatch(host);
    final mcc = match?.group(1);
    if (mcc == null) return null;
    switch (mcc) {
      case '262':
        return const <int>[88, 134]; // Germany
      case '234':
      case '235':
        return const <int>[82, 132]; // UK
      case '208':
        return const <int>[80, 12]; // France
      case '204':
        return const <int>[62, 140]; // Netherlands
      case '222':
        return const <int>[83, 224]; // Italy
      case '214':
        return const <int>[88, 1]; // Spain
      case '228':
        return const <int>[178, 192]; // Switzerland
      case '232':
        return const <int>[77, 116]; // Austria
      case '206':
        return const <int>[81, 240]; // Belgium
      case '240':
        return const <int>[90, 224]; // Sweden
      case '238':
        return const <int>[80, 62]; // Denmark
      case '242':
        return const <int>[88, 88]; // Norway
      case '244':
        return const <int>[91, 152]; // Finland
      case '260':
        return const <int>[83, 8]; // Poland
      case '268':
        return const <int>[85, 240]; // Portugal
      case '272':
        return const <int>[86, 40]; // Ireland
      case '202':
        return const <int>[94, 64]; // Greece
      case '230':
        return const <int>[89, 24]; // Czechia
      case '216':
        return const <int>[84, 0]; // Hungary
      case '226':
        return const <int>[86, 120]; // Romania
      case '248':
        return const <int>[90, 190]; // Estonia
      case '310':
      case '311':
      case '312':
        return const <int>[172, 56]; // USA
      case '302':
        return const <int>[24, 114]; // Canada
      case '454':
        return const <int>[14, 136]; // Hong Kong
      case '455':
        return const <int>[202, 175]; // Macau
      case '466':
        return const <int>[111, 240]; // Taiwan
      case '525':
        return const <int>[116, 14]; // Singapore
      case '440':
      case '441':
        return const <int>[126, 0]; // Japan
      case '450':
        return const <int>[175, 223]; // South Korea
      case '505':
        return const <int>[1, 128]; // Australia
      case '530':
        return const <int>[122, 56]; // New Zealand
      case '502':
        return const <int>[121, 120]; // Malaysia
      case '520':
        return const <int>[49, 228]; // Thailand
      case '515':
        return const <int>[112, 198]; // Philippines
      case '510':
        return const <int>[36, 64]; // Indonesia
      default:
        return null;
    }
  }

  static Uint8List? buildRfc8484WireQuery(
    String host,
    int qtype, {
    bool includeEcs = true,
  }) {
    final trimmed = host.trim().replaceAll(RegExp(r'\.+$'), '');
    if (trimmed.isEmpty) return null;
    final ecsPrefix = includeEcs ? ecsIpv4PrefixForHost(trimmed) : null;
    final arCount = ecsPrefix != null ? 0x01 : 0x00;
    final bytes = <int>[
      0x12,
      0x34,
      0x01,
      0x00,
      0x00,
      0x01,
      0x00,
      0x00,
      0x00,
      0x00,
      0x00,
      arCount,
    ];
    for (final label in trimmed.split('.')) {
      final ascii = utf8.encode(label);
      if (ascii.isEmpty || ascii.length > 63) return null;
      bytes.add(ascii.length);
      bytes.addAll(ascii);
    }
    bytes.addAll(<int>[0x00, (qtype >> 8) & 0xFF, qtype & 0xFF, 0x00, 0x01]);
    if (ecsPrefix != null && ecsPrefix.length == 2) {
      bytes.addAll(<int>[
        0x00,
        0x00,
        0x29,
        0x10,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x0A,
        0x00,
        0x08,
        0x00,
        0x06,
        0x00,
        0x01,
        0x10,
        0x00,
        ecsPrefix[0],
        ecsPrefix[1],
      ]);
    }
    return Uint8List.fromList(bytes);
  }

  static int _skipDnsWireName(Uint8List pkt, int startOffset) {
    var offset = startOffset;
    for (var step = 0; step < 128; step++) {
      if (offset < 0 || offset >= pkt.length) return -1;
      final b = pkt[offset];
      if (b == 0) return offset + 1;
      if ((b & 0xC0) == 0xC0) {
        return offset + 1 < pkt.length ? offset + 2 : -1;
      }
      if ((b & 0xC0) != 0) return -1;
      final next = offset + 1 + b;
      if (next > pkt.length) return -1;
      offset = next;
    }
    return -1;
  }

  static List<String> parseRfc8484WireAnswers(Uint8List pkt, int wantType) {
    if (pkt.length < 12 || (pkt[3] & 0x0F) != 0) return const <String>[];
    final qdCount = (pkt[4] << 8) | pkt[5];
    final anCount = (pkt[6] << 8) | pkt[7];
    var offset = 12;
    for (var i = 0; i < qdCount; i++) {
      offset = _skipDnsWireName(pkt, offset);
      if (offset < 0 || offset + 4 > pkt.length) return const <String>[];
      offset += 4;
    }
    final out = <String>[];
    for (var i = 0; i < anCount; i++) {
      offset = _skipDnsWireName(pkt, offset);
      if (offset < 0 || offset + 10 > pkt.length) break;
      final rrType = (pkt[offset] << 8) | pkt[offset + 1];
      final rrClass = (pkt[offset + 2] << 8) | pkt[offset + 3];
      final rdLen = (pkt[offset + 8] << 8) | pkt[offset + 9];
      offset += 10;
      if (offset + rdLen > pkt.length) break;
      if (rrClass == 1 && rrType == wantType) {
        if (wantType == 1 && rdLen == 4) {
          out.add(
            '${pkt[offset]}.${pkt[offset + 1]}.${pkt[offset + 2]}.${pkt[offset + 3]}',
          );
        } else if (wantType == 28 && rdLen == 16) {
          final raw = Uint8List.sublistView(pkt, offset, offset + 16);
          out.add(_formatIpv6Bytes(raw));
        }
      }
      offset += rdLen;
    }
    return out;
  }
}
