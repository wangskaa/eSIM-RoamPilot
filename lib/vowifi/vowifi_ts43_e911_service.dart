import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:xml/xml.dart';

import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../services/ts43_entitlement_http.dart';
import '../ts43/constants.dart';
import '../ts43/entitlement.dart';
import '../ts43/sim/aka.dart';
import '../ts43/sim/identity.dart';
import '../ts43/source_sim_channel.dart';
import '../ts43/types.dart';
import '../utils/swallowed_error.dart';
import 'omapi_apdu_bridge.dart';
import 'reader_lease.dart';
import 'settings_store.dart';
import 'vowifi_log_store.dart';
import 'vowifi_preflight_service.dart';

final Logger _log = Logger('VoWifiTs43E911Service');

/// Parsed GSMA TS.43 `ap2004` (Wi-Fi Calling / E911) entitlement status.
class VoWifiTs43Status {
  const VoWifiTs43Status({
    required this.serverUrl,
    required this.mccMnc,
    required this.entitlementStatus,
    required this.provStatus,
    required this.tcStatus,
    required this.addrStatus,
    this.addrExpiry = '',
    this.serviceFlowUrl = '',
    this.serviceFlowUserData = '',
    this.token = '',
  });

  final String serverUrl;
  final String mccMnc;
  final int entitlementStatus; // 0=Disabled, 1=Enabled, 2=Incompatible, 3=Provisioning
  final int provStatus; // 0=Not Provisioned, 1=Provisioned, 2=Not Required, 3=In Progress
  final int tcStatus; // 0=Not Available, 1=Available, 2=Not Required, 3=In Progress
  final int addrStatus; // 0=Missing E911, 1=Available, 2=Not Required, 3=In Progress
  final String addrExpiry;
  final String serviceFlowUrl;
  final String serviceFlowUserData;
  final String token;

  bool get isReady =>
      entitlementStatus == 1 &&
      (provStatus == 1 || provStatus == 2) &&
      (tcStatus == 1 || tcStatus == 2) &&
      (addrStatus == 1 || addrStatus == 2);

  bool get needsWebsheet => !isReady && serviceFlowUrl.trim().isNotEmpty;

  String get entitlementLabel => switch (entitlementStatus) {
    1 => '已开通 (Enabled)',
    0 => '未开通 (Disabled)',
    2 => '不兼容 (Incompatible)',
    3 => '开通处理中 (Provisioning)',
    _ => '未知 ($entitlementStatus)',
  };

  String get addrLabel => switch (addrStatus) {
    1 => '已登记有效 (Available)',
    2 => '无需登记 (Not Required)',
    3 => '审核中 (Pending)',
    0 => '未登记 E911 紧急地址 (Missing)',
    _ => '未知 ($addrStatus)',
  };

  String get tcLabel => switch (tcStatus) {
    1 => '已同意 (Accepted)',
    2 => '无需条款 (Not Required)',
    3 => '待确认 (Pending)',
    0 => '未签署服务条款 (Missing)',
    _ => '未知 ($tcStatus)',
  };
}

/// GSMA TS.43 `ap2004` VoWiFi Entitlement & E911 WebSheet client reusing
/// SimPilot's `lib/ts43` EAP-AKA engine across OMAPI SIM slots, USB CCID,
/// and BLE readers without modifying `mobilecore.aar`.
class VoWifiTs43E911Service {
  const VoWifiTs43E911Service({this.transportOverride});

  final Ts43Transport? transportOverride;

  /// Known public GSMA TS.43 `ap2004` VoWiFi Entitlement endpoints for
  /// US/North American carriers that gate Wi-Fi Calling behind E911 address setup.
  static const Map<String, String> knownWfcEndpointsByPlmn = <String, String>{
    // T-Mobile US / Ultra Mobile / Mint Mobile / Tello / Metro
    '310260': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310240': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310160': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310200': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310210': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310220': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310230': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310250': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310270': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310310': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310490': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310660': 'https://eas3.msg.t-mobile.com/generic_devices',
    '310800': 'https://eas3.msg.t-mobile.com/generic_devices',
    // AT&T / FirstNet / Cricket
    '310410': 'https://sentitlement2.mobile.att.net/WFC',
    '310280': 'https://sentitlement2.mobile.att.net/WFC',
    '310150': 'https://sentitlement2.mobile.att.net/WFC',
    // Rogers / Fido CA
    '302720': 'https://entitlement.rogers.com/entitlement',
    '302370': 'https://entitlement.fido.ca/entitlement',
    // Bell / Telus CA
    '302610': 'https://entitlement.bell.ca/entitlement',
    '302220': 'https://entitlement.telus.com/entitlement',
  };

  static String deriveStandardAesEndpoint(String mcc, String mnc) {
    final cleanMcc = mcc.trim();
    var cleanMnc = mnc.trim();
    if (cleanMcc.length != 3 || (cleanMnc.length != 2 && cleanMnc.length != 3)) {
      return '';
    }
    if (cleanMnc.length == 2) cleanMnc = '0$cleanMnc';
    return 'https://aes.mnc$cleanMnc.mcc$cleanMcc.pub.3gppnetwork.org/';
  }

  static void validatePublicHttpsWebsheetUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      throw const FormatException('运营商返回的 E911 WebSheet 链接不是合法的 HTTPS 地址');
    }
    final host = uri.host.toLowerCase();
    if (host == 'localhost' || host.endsWith('.local')) {
      throw const FormatException('拒绝打开本地回环 WebSheet 链接');
    }
    if (VoWifiPreflightService.isIpLiteral(host) &&
        !VoWifiPreflightService.isUsablePublicIp(host)) {
      throw const FormatException('拒绝打开非公网 IP 的 WebSheet 链接');
    }
  }

  static Future<String> resolveEntitlementServer({
    required String mcc,
    required String mnc,
    String customUrl = '',
  }) async {
    final trimmed = customUrl.trim();
    if (trimmed.isNotEmpty) {
      validatePublicHttpsWebsheetUrl(trimmed);
      return trimmed;
    }
    final plmn = '${mcc.trim()}${mnc.trim()}';
    final known = knownWfcEndpointsByPlmn[plmn];
    if (known != null) return known;
    try {
      final records = await Ts43EntitlementDb.load();
      for (final rec in records) {
        if (rec.mccMnc == plmn && rec.entitlementServer.trim().isNotEmpty) {
          return rec.entitlementServer.trim();
        }
      }
    } catch (e, st) {
      logSwallowed(_log, 'loadTs43EntitlementDb', e, st);
    }
    return deriveStandardAesEndpoint(mcc, mnc);
  }

  Future<VoWifiTs43Status> checkStatus({
    required Adapter adapter,
    required Reader reader,
    String customServerUrl = '',
    String imei = '',
    String? fallbackIccid,
    VoWifiLogStore? logStore,
  }) async {
    final logs = logStore ?? VoWifiLogStore.instance;
    final effectiveImei = VoWifiSettingsStore.isValidImei(imei.trim())
        ? imei.trim()
        : VoWifiSettingsStore.generateRandomImei();

    VoWifiReaderLease? lease;
    _OmapiTs43Channel? omapiChannel;
    SourceSimChannel? rawSimChannel;
    final transport =
        transportOverride ?? createTs43Transport(timeout: const Duration(seconds: 20));
    final ownsTransport = transportOverride == null;

    try {
      if (adapter.connectedReader?.id != reader.id) {
        await adapter.connect(reader).timeout(const Duration(seconds: 5));
      }
      lease = await VoWifiReaderLease.acquire(adapter, reader);

      final SourceChannel simChannel;
      if (reader.source is OmapiAdapter) {
        omapiChannel = _OmapiTs43Channel(
          lease: lease,
          adapter: reader.source as OmapiAdapter,
          fallbackIccid: fallbackIccid,
        );
        simChannel = omapiChannel;
      } else {
        rawSimChannel = SourceSimChannel(lease.source);
        simChannel = rawSimChannel;
      }

      final identity = await lease.runBatch(() => simChannel.identity());
      final serverUrl = await resolveEntitlementServer(
        mcc: identity.mcc,
        mnc: identity.mnc,
        customUrl: customServerUrl,
      );
      if (serverUrl.isEmpty) {
        throw StateError('无法为 PLMN ${identity.mccMnc} 确定 TS.43 Entitlement 地址，请手动填写');
      }
      validatePublicHttpsWebsheetUrl(serverUrl);

      final eapId = imsiEapIdentity(
        identity.mccMnc,
        identity.imsi,
        Ts43Constants.defaultEapAkaRealm,
      );
      logs.add(
        'TS43',
        '发起 GSMA TS.43 (ap2004) VoWiFi 开通与 E911 检测 -> $serverUrl',
        level: VoWifiLogLevel.stage,
      );

      final baseUri = Uri.parse(serverUrl);
      final queryParams = <String, String>{
        ...baseUri.queryParameters,
        'vers': '0',
        'entitlement_version': '2.0',
        'terminal_id': effectiveImei,
        'terminal_vendor': 'Google',
        'terminal_model': 'Pixel 8',
        'terminal_sw_version': '14',
        'app': Ts43Constants.appVoWiFi,
        'EAP_ID': eapId,
      };
      final initialUri = baseUri.replace(queryParameters: queryParams);
      const acceptHeader =
          '${Ts43Constants.eapRelayContentType}, application/json, ${Ts43Constants.wfcResponseAccept}';

      var cookies = <String>[];
      var resp = await transport.doRaw(
        Ts43HttpRequest(
          method: Ts43Method.get,
          url: initialUri.toString(),
          headers: const {
            'Accept': acceptHeader,
            'User-Agent':
                'PRD-TS43/2.0 ${Ts43Constants.defaultWfcClientTs43}/1.0 OS/14',
          },
        ),
      );
      cookies = mergeCookieHeaders(cookies, resp.cookies);

      for (var round = 0; round < 5; round++) {
        final eapPacketB64 = extractEapRelayPacket(resp.body);
        if (eapPacketB64 == null || eapPacketB64.isEmpty) {
          final parsed = parseAp2004Payload(
            resp.body,
            serverUrl: serverUrl,
            mccMnc: identity.mccMnc,
          );
          logs.add(
            'TS43',
            'TS.43 检测完成 · VoWiFi=${parsed.entitlementLabel} · E911=${parsed.addrLabel} · 条款=${parsed.tcLabel}',
            level: parsed.isReady ? VoWifiLogLevel.success : VoWifiLogLevel.warn,
          );
          return parsed;
        }

        final challenge = AkaChallenge.fromBase64(eapPacketB64);
        final akaResp = await lease.runBatch(
          () => simChannel.authenticateAka(
            challenge.authenticationRequest(),
          ),
        );
        final answerB64 = respondToChallengeBase64(challenge, akaResp, eapId);
        final bodyBytes = utf8.encode(
          jsonEncode(<String, String>{'eap-relay-packet': answerB64}),
        );

        resp = await transport.doRaw(
          Ts43HttpRequest(
            method: Ts43Method.post,
            url: serverUrl,
            headers: const {
              'Content-Type': Ts43Constants.eapRelayContentType,
              'Accept': acceptHeader,
              'User-Agent':
                  'PRD-TS43/2.0 ${Ts43Constants.defaultWfcClientTs43}/1.0 OS/14',
            },
            body: bodyBytes,
            cookies: cookies,
          ),
        );
        cookies = mergeCookieHeaders(cookies, resp.cookies);
      }

      throw StateError('运营商 TS.43 EAP-AKA 鉴权轮次超限');
    } finally {
      if (ownsTransport) {
        transport.close();
      }
      if (omapiChannel != null) {
        await omapiChannel.dispose();
      }
      if (rawSimChannel != null && lease != null) {
        await lease.runBatch(() => rawSimChannel!.dispose());
      }
      try {
        await lease?.close();
      } catch (e, st) {
        logSwallowed(_log, 'closeTs43ReaderLease', e, st);
      }
    }
  }

  static String? extractEapRelayPacket(List<int> bodyBytes) {
    final text = utf8.decode(bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    if (text.startsWith('{')) {
      try {
        final obj = jsonDecode(text);
        if (obj is Map) {
          final pkt = obj['eap-relay-packet'] ?? obj['eap_relay_packet'];
          if (pkt is String && pkt.trim().isNotEmpty) return pkt.trim();
        }
      } catch (e, st) {
        logSwallowed(_log, 'parseEapRelayJson', e, st);
      }
      return null;
    }
    if (text.startsWith('<')) {
      try {
        final doc = XmlDocument.parse(text);
        for (final parm in doc.findAllElements('parm')) {
          final name = (parm.getAttribute('name') ?? '').toLowerCase();
          if (name == 'eap-relay-packet' || name == 'eap_relay_packet') {
            final val = parm.getAttribute('value')?.trim() ?? '';
            if (val.isNotEmpty) return val;
          }
        }
      } catch (e, st) {
        logSwallowed(_log, 'parseEapRelayXml', e, st);
      }
    }
    return null;
  }

  static VoWifiTs43Status parseAp2004Payload(
    List<int> bodyBytes, {
    required String serverUrl,
    required String mccMnc,
  }) {
    final text = utf8.decode(bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) {
      throw const FormatException('运营商返回了空的 TS.43 响应');
    }

    String normKey(String raw) =>
        raw.toLowerCase().replaceAll(RegExp(r'[_\-\s]'), '');

    final params = <String, String>{};
    var token = '';

    if (text.startsWith('{')) {
      final root = jsonDecode(text);
      if (root is! Map) {
        throw const FormatException('无效的 TS.43 JSON 响应');
      }
      final appNode = root['ap2004'] ??
          root['AP2004'] ??
          (root['APPLICATION'] is Map ? root['APPLICATION'] : null);
      if (appNode is! Map || appNode.isEmpty) {
        throw const FormatException('运营商响应中未包含 ap2004 (VoWiFi) 签约数据');
      }
      appNode.forEach((k, v) {
        if (v != null) params[normKey(k.toString())] = v.toString().trim();
      });
      final tokNode = root['Token'] ?? root['TOKEN'];
      if (tokNode is Map && tokNode['token'] != null) {
        token = tokNode['token'].toString().trim();
      } else if (tokNode is String) {
        token = tokNode.trim();
      }
    } else {
      final doc = XmlDocument.parse(text);
      Map<String, String>? matchedApp;
      for (final ch in doc.findAllElements('characteristic')) {
        final type = (ch.getAttribute('type') ?? '').toUpperCase();
        if (type == 'TOKEN') {
          for (final p in ch.findElements('parm')) {
            if (normKey(p.getAttribute('name') ?? '') == 'token') {
              token = (p.getAttribute('value') ?? '').trim();
            }
          }
        } else if (type == 'APPLICATION') {
          final map = <String, String>{};
          for (final p in ch.findElements('parm')) {
            final k = normKey(p.getAttribute('name') ?? '');
            final v = (p.getAttribute('value') ?? '').trim();
            if (k.isNotEmpty) map[k] = v;
          }
          if ((map['appid'] ?? '').toLowerCase() == 'ap2004') {
            matchedApp = map;
          }
        }
      }
      if (matchedApp == null || matchedApp.isEmpty) {
        throw const FormatException('运营商 XML 响应中未包含 ap2004 (VoWiFi) 节点');
      }
      params.addAll(matchedApp);
    }

    int intParam(List<String> keys, int fallback) {
      for (final k in keys) {
        final v = params[k];
        if (v != null && v.isNotEmpty) {
          final parsed = int.tryParse(v);
          if (parsed != null) return parsed;
        }
      }
      return fallback;
    }

    String strParam(List<String> keys) {
      for (final k in keys) {
        final v = params[k];
        if (v != null && v.isNotEmpty) return v;
      }
      return '';
    }

    final flowUrl = strParam(['serviceflowurl', 'serverflowurl']);
    if (flowUrl.isNotEmpty) {
      validatePublicHttpsWebsheetUrl(flowUrl);
    }

    return VoWifiTs43Status(
      serverUrl: serverUrl,
      mccMnc: mccMnc,
      entitlementStatus: intParam(['entitlementstatus'], 0),
      provStatus: intParam(['provstatus', 'provisioningstatus'], 2),
      tcStatus: intParam(['tcstatus'], 2),
      addrStatus: intParam(['addrstatus', 'addressstatus'], 2),
      addrExpiry: strParam(['addrexpiry']),
      serviceFlowUrl: flowUrl,
      serviceFlowUserData: strParam(['serviceflowuserdata', 'serverflowuserdata']),
      token: token,
    );
  }
}

class _OmapiTs43Channel implements SourceChannel {
  _OmapiTs43Channel({
    required this.lease,
    required OmapiAdapter adapter,
    this.fallbackIccid,
  }) : _bridge = OmapiVoWifiApduBridge(adapter, fallbackIccid: fallbackIccid);

  final VoWifiReaderLease lease;
  final String? fallbackIccid;
  final OmapiVoWifiApduBridge _bridge;
  String? _usimAid;
  Identity? _cached;

  Future<void> dispose() async {
    try {
      await lease.runBatch(() => _bridge.close());
    } catch (e, st) {
      logSwallowed(_log, 'disposeOmapiTs43Channel', e, st);
    }
  }

  String _selectUsimCmd() {
    final aid = _usimAid ?? OmapiVoWifiApduBridge.usimPartialAid;
    final lenHex = (aid.length ~/ 2).toRadixString(16).padLeft(2, '0').toUpperCase();
    return '00A40404$lenHex$aid';
  }

  Uint8List _stripOk(String respHex) {
    final clean = respHex.trim().toUpperCase();
    if (clean.length < 4) {
      throw const SourceSimUnavailable('APDU 响应过短');
    }
    final sw = clean.substring(clean.length - 4);
    if (sw != '9000' && !sw.startsWith('91')) {
      throw SourceSimUnavailable('SIM 返回状态字 $sw');
    }
    final dataHex = clean.substring(0, clean.length - 4);
    final bytes = Uint8List(dataHex.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = int.parse(dataHex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return bytes;
  }

  @override
  Future<Identity> identity() async {
    if (_cached != null) return _cached!;
    final dir = await lease.runBatch(
      () => _bridge.exchange(['00A40004023F00', '00A40004022F00', '00B2010400']),
    );
    if (dir.length == 3 && dir[2].length > 8) {
      final upper = dir[2].toUpperCase();
      final idx = upper.indexOf('A0000000871002');
      if (idx >= 0) {
        final end = (idx + 32 <= upper.length - 4) ? idx + 32 : upper.length - 4;
        if (end > idx && (end - idx).isEven) {
          _usimAid = upper.substring(idx, end);
        }
      }
    }

    String iccid = fallbackIccid?.trim() ?? '';
    try {
      final iccidBatch = await lease.runBatch(
        () => _bridge.exchange(['00A40004023F00', '00A40004022FE2', '00B000000A']),
      );
      final rawIccid = _stripOk(iccidBatch.last);
      final sb = StringBuffer();
      for (final b in rawIccid) {
        final d1 = b & 0x0F;
        final d2 = (b >> 4) & 0x0F;
        if (d1 <= 9) sb.write(d1);
        if (d2 <= 9) sb.write(d2);
      }
      if (sb.isNotEmpty) iccid = sb.toString();
    } catch (e, st) {
      logSwallowed(_log, 'readEfIccidForTs43', e, st);
    }

    final selectCmd = _selectUsimCmd();
    final imsiBatch = await lease.runBatch(
      () => _bridge.exchange([selectCmd, '00A40004026F07', '00B0000009']),
    );
    final adBatch = await lease.runBatch(
      () => _bridge.exchange([selectCmd, '00A40004026FAD', '00B0000004']),
    );
    String gid1 = '';
    try {
      final gidBatch = await lease.runBatch(
        () => _bridge.exchange([selectCmd, '00A40004026F3E', '00B0000000']),
      );
      final rawGid = _stripOk(gidBatch.last);
      gid1 = rawGid
          .takeWhile((b) => b != 0xFF)
          .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
          .join();
    } catch (e, st) {
      logSwallowed(_log, 'readEfGid1ForTs43', e, st);
    }

    final rawImsi = _stripOk(imsiBatch.last);
    final lenByte = rawImsi.isNotEmpty ? rawImsi[0] : 0;
    if (lenByte < 4 || rawImsi.length < 1 + lenByte) {
      throw const SourceSimUnavailable('EF_IMSI 格式无效');
    }
    final digits = StringBuffer();
    for (var i = 1; i <= lenByte; i++) {
      final lo = rawImsi[i] & 0x0F;
      final hi = (rawImsi[i] >> 4) & 0x0F;
      if (lo <= 9) digits.write(lo);
      if (hi <= 9) digits.write(hi);
    }
    final allDigits = digits.toString();
    if (allDigits.length < 7) {
      throw const SourceSimUnavailable('IMSI 长度不足');
    }
    final imsi = allDigits.substring(1);
    final adBytes = _stripOk(adBatch.last);

    _cached = Identity.derive(
      iccid: iccid,
      imsi: imsi,
      gid1: gid1,
      administrativeData: adBytes,
    );
    return _cached!;
  }

  @override
  Future<AkaResponse> authenticateAka(AkaRequest request) async {
    final selectCmd = _selectUsimCmd();
    final payload = request.marshal();
    final apdu = <int>[
      0x00,
      0x88,
      0x00,
      0x81,
      payload.length,
      ...payload,
      0x00,
    ];
    final hex = apdu
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join();
    final batch = await lease.runBatch(() => _bridge.exchange([selectCmd, hex]));
    return AkaResponse.fromBytes(_stripOk(batch.last));
  }
}
