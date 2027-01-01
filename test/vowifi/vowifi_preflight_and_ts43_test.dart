import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nlpa2/theme/app_theme.dart';
import 'package:nlpa2/vowifi/settings_store.dart';
import 'package:nlpa2/vowifi/vowifi_diagnostics_dialogs.dart';
import 'package:nlpa2/vowifi/vowifi_preflight_net_io.dart' as preflight_net_io;
import 'package:nlpa2/vowifi/vowifi_preflight_service.dart';
import 'package:nlpa2/vowifi/vowifi_ts43_e911_service.dart';
import 'package:nlpa2/widgets/common/pilot_visuals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('VoWifiPreflightService protocol helpers', () {
    test('derives 3GPP standard ePDG FQDN with 3-digit MNC padding', () {
      expect(
        VoWifiPreflightService.deriveStandardEpdg('234', '15'),
        'epdg.epc.mnc015.mcc234.pub.3gppnetwork.org',
      );
      expect(
        VoWifiPreflightService.deriveStandardEpdg('310', '260'),
        'epdg.epc.mnc260.mcc310.pub.3gppnetwork.org',
      );
      expect(VoWifiPreflightService.deriveStandardEpdg('', '15'), isEmpty);
    });

    test('identifies Fake-IP and filters non-public ePDG addresses', () {
      expect(VoWifiPreflightService.isFakeIpAddress('198.18.0.42'), isTrue);
      expect(VoWifiPreflightService.isFakeIpAddress('198.19.255.1'), isTrue);
      expect(VoWifiPreflightService.isFakeIpAddress('28.0.1.9'), isTrue);
      expect(VoWifiPreflightService.isFakeIpAddress('88.82.13.40'), isFalse);

      expect(VoWifiPreflightService.isUsablePublicIp('88.82.13.40'), isTrue);
      expect(VoWifiPreflightService.isUsablePublicIp('198.18.0.42'), isFalse);
      expect(VoWifiPreflightService.isUsablePublicIp('127.0.0.1'), isFalse);
      expect(VoWifiPreflightService.isUsablePublicIp('10.0.0.8'), isFalse);
      expect(VoWifiPreflightService.isUsablePublicIp('192.168.1.1'), isFalse);
    });

    test('builds 40-byte harmless 3GPP USIM AKA AUTHENTICATE command and extracts SW=9862', () {
      final apdu = VoWifiPreflightService.buildHarmlessFakeAkaApduHex();
      expect(apdu.length, 80); // 40 bytes = 80 hex chars
      expect(apdu.startsWith('008800812210'), isTrue);
      expect(apdu.endsWith('00'), isTrue);
      expect(
        VoWifiPreflightService.extractSimStatusWordFromError(
          StateError('SIM status 9862'),
        ),
        '9862',
      );
      expect(
        VoWifiPreflightService.extractSimStatusWordFromError(
          StateError('SIM status 6982'),
        ),
        '6982',
      );
    });

    test('parses RFC 5389 STUN XOR-MAPPED-ADDRESS IPv4 reply', () {
      final req = VoWifiPreflightService.buildStunBindingRequest();
      expect(req.length, 20);

      // Build synthetic STUN Binding Success Response (0x0101) for 88.82.13.40
      final reply = Uint8List(32);
      final bd = ByteData.sublistView(reply);
      bd.setUint16(0, 0x0101, Endian.big);
      bd.setUint16(2, 12, Endian.big);
      bd.setUint32(4, 0x2112A442, Endian.big);
      reply.setRange(8, 20, req.sublist(8, 20));
      // XOR-MAPPED-ADDRESS (0x0020), len=8, family=0x01 (IPv4)
      bd.setUint16(20, 0x0020, Endian.big);
      bd.setUint16(22, 8, Endian.big);
      reply[24] = 0x00;
      reply[25] = 0x01;
      bd.setUint16(26, 4500 ^ 0x2112, Endian.big);
      final rawIp = (88 << 24) | (82 << 16) | (13 << 8) | 40;
      bd.setUint32(28, rawIp ^ 0x2112A442, Endian.big);

      expect(VoWifiPreflightService.parseStunMappedIp(reply), '88.82.13.40');
    });

    test('parses SOCKS5 host and port', () {
      final p1 = VoWifiPreflightService.parseSocks5HostPort(
        'socks5://127.0.0.1:7890',
      );
      expect(p1?.host, '127.0.0.1');
      expect(p1?.port, 7890);

      final p2 = VoWifiPreflightService.parseSocks5HostPort('192.168.1.2:1080');
      expect(p2?.host, '192.168.1.2');
      expect(p2?.port, 1080);

      expect(VoWifiPreflightService.parseSocks5HostPort(''), isNull);
      expect(VoWifiPreflightService.parseSocks5HostPort('invalid'), isNull);
    });
  });

  group('VoWifiTs43E911Service ap2004 parser & SSRF guard', () {
    test('extracts EAP relay challenge from JSON and XML', () {
      final jsonBytes = utf8.encode('{"eap-relay-packet":"AQIDBA=="}');
      expect(VoWifiTs43E911Service.extractEapRelayPacket(jsonBytes), 'AQIDBA==');

      final xmlBytes = utf8.encode(
        '<wap-provisioningdoc><characteristic type="EAP_RELAY">'
        '<parm name="eap-relay-packet" value="BQYHCA=="/>'
        '</characteristic></wap-provisioningdoc>',
      );
      expect(VoWifiTs43E911Service.extractEapRelayPacket(xmlBytes), 'BQYHCA==');
    });

    test('parses WAP-provisioning XML ap2004 status and E911 WebSheet', () {
      const xml = '''
<?xml version="1.0"?>
<wap-provisioningdoc version="1.1">
  <characteristic type="TOKEN">
    <parm name="token" value="tok-123"/>
  </characteristic>
  <characteristic type="APPLICATION">
    <parm name="AppID" value="ap2004"/>
    <parm name="EntitlementStatus" value="0"/>
    <parm name="ProvStatus" value="0"/>
    <parm name="TC_Status" value="0"/>
    <parm name="AddrStatus" value="0"/>
    <parm name="ServiceFlow_URL" value="https://e911.msg.t-mobile.com/websheet"/>
    <parm name="ServiceFlow_UserData" value="req=abc%26imsi%3D1"/>
  </characteristic>
</wap-provisioningdoc>
''';
      final parsed = VoWifiTs43E911Service.parseAp2004Payload(
        utf8.encode(xml),
        serverUrl: 'https://eas3.msg.t-mobile.com/generic_devices',
        mccMnc: '310260',
      );
      expect(parsed.isReady, isFalse);
      expect(parsed.needsWebsheet, isTrue);
      expect(parsed.serviceFlowUrl, 'https://e911.msg.t-mobile.com/websheet');
      expect(parsed.serviceFlowUserData, 'req=abc%26imsi%3D1');
      expect(parsed.token, 'tok-123');
    });

    test('parses JSON ap2004 enabled and E911 available status', () {
      final body = utf8.encode(
        jsonEncode({
          'ap2004': {
            'EntitlementStatus': 1,
            'ProvStatus': 1,
            'TC_Status': 1,
            'AddrStatus': 1,
          },
          'Token': {'token': 'ok-tok'},
        }),
      );
      final parsed = VoWifiTs43E911Service.parseAp2004Payload(
        body,
        serverUrl: 'https://eas3.msg.t-mobile.com/generic_devices',
        mccMnc: '310260',
      );
      expect(parsed.isReady, isTrue);
      expect(parsed.needsWebsheet, isFalse);
      expect(parsed.token, 'ok-tok');
    });

    test('rejects non-HTTPS or private/Fake-IP WebSheet URLs', () {
      expect(
        () => VoWifiTs43E911Service.validatePublicHttpsWebsheetUrl(
          'http://e911.example.com/flow',
        ),
        throwsFormatException,
      );
      expect(
        () => VoWifiTs43E911Service.validatePublicHttpsWebsheetUrl(
          'https://127.0.0.1/flow',
        ),
        throwsFormatException,
      );
      expect(
        () => VoWifiTs43E911Service.validatePublicHttpsWebsheetUrl(
          'https://198.18.0.5/flow',
        ),
        throwsFormatException,
      );
    });
  });

  group('VoWifiSettingsStore & VoWifiBypassVpnTile', () {
    test('defaults bypass_vpn to true, persists false, and resets to true', () async {
      SharedPreferences.setMockInitialValues({});
      final store = VoWifiSettingsStore();
      final initial = await store.load('8944100000000000012');
      expect(initial['bypass_vpn'], 'true');

      final savedOff = await store.save('8944100000000000012', {
        'bypass_vpn': false,
        'epdg': 'epdg.example.org',
      });
      expect(savedOff['bypass_vpn'], 'false');

      final loadedOff = await store.load('8944100000000000012');
      expect(loadedOff['bypass_vpn'], 'false');
      expect(loadedOff['epdg'], 'epdg.example.org');

      final reset = await store.resetOverrides('8944100000000000012');
      expect(reset['bypass_vpn'], 'true');
    });

    testWidgets(
      'VoWifiBypassVpnTile renders without overflow at 360dp @ 1.35x and locks when SOCKS5 is set',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var current = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.35)),
              child: child!,
            ),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => VoWifiBypassVpnTile(
                  value: current,
                  hasExplicitProxy: false,
                  enabled: true,
                  onChanged: (next) => setState(() => current = next),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        await tester.tap(find.byType(PilotSwitch));
        await tester.pumpAndSettle();
        expect(current, isTrue);

        // When explicit SOCKS5 proxy is configured, switch shows disabled/off.
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme(true),
            home: Scaffold(
              body: VoWifiBypassVpnTile(
                value: true,
                hasExplicitProxy: true,
                enabled: true,
                onChanged: (_) {},
              ),
            ),
          ),
        );
        final sw = tester.widget<PilotSwitch>(find.byType(PilotSwitch));
        expect(sw.value, isFalse);
        expect(sw.onChanged, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    test('decodes RFC 8484 wire DNS CNAME + A records and embeds RFC 7871 /16 ECS for Vodafone DE ePDG', () {
      final q = VoWifiPreflightService.buildRfc8484WireQuery(
        'epdg.epc.mnc002.mcc262.pub.3gppnetwork.org',
        1,
      );
      expect(q, isNotNull);
      expect(q![11], 0x01);
      expect(q[q.length - 2], 88);
      expect(q[q.length - 1], 134);

      final plain = VoWifiPreflightService.buildRfc8484WireQuery(
        'epdg.epc.mnc002.mcc262.pub.3gppnetwork.org',
        1,
        includeEcs: false,
      );
      expect(plain, isNotNull);
      expect(plain![11], 0x00);
      expect(plain.length, q.length - 21);

      const hex =
          '123481800001000300000000046570646703657063066d6e63303032066d'
          '6363323632037075620b336770706e6574776f726b036f72670000010001'
          'c00c000500010000001e001e0465706467036570630464727a310b766f64'
          '61666f6e652d697002646500c048000100010000001e00048b0775a9c048'
          '000100010000001e00048b0775a8';
      final bytes = Uint8List.fromList(<int>[
        for (var i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
      final ips = VoWifiPreflightService.parseRfc8484WireAnswers(bytes, 1);
      expect(ips, <String>['139.7.117.169', '139.7.117.168']);
    });

    test('defaultHttpExitProbeUrls strictly use HTTPS 443 and parseHttpExitResponse handles trace and fallbacks', () {
      expect(preflight_net_io.defaultHttpExitProbeUrls, isNotEmpty);
      for (final url in preflight_net_io.defaultHttpExitProbeUrls) {
        final uri = Uri.parse(url);
        expect(uri.scheme, 'https');
        expect(uri.port, 443);
      }

      final cf = preflight_net_io.parseHttpExitResponse(
        'fl=21f\nip=171.216.137.247\nloc=CN\n',
      );
      expect(cf.ip, '171.216.137.247');
      expect(cf.country, 'CN');

      final aws = preflight_net_io.parseHttpExitResponse('171.216.137.247\n');
      expect(aws.ip, '171.216.137.247');
      expect(aws.error, isNull);

      final ipip = preflight_net_io.parseHttpExitResponse(
        '当前 IP：171.216.137.247  来自于：中国 四川 成都  电信\n',
      );
      expect(ipip.ip, '171.216.137.247');
      expect(ipip.country, 'CN');

      final empty301 = preflight_net_io.parseHttpExitResponse('');
      expect(empty301.ip, isNull);
    });

    test('probeHttpExitWithUrls tunnels through SOCKS5 CONNECT and falls back past HTTP 301', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      origin.listen((HttpRequest req) async {
        if (req.uri.path == '/redirect') {
          req.response.statusCode = HttpStatus.movedPermanently;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.write('ip=171.216.137.247\nloc=CN\n');
        await req.response.close();
      });

      final socksServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final connectedPorts = <int>[];
      final firstPayloadBytes = <int>[];
      socksServer.listen((Socket client) async {
        final buf = <int>[];
        late StreamSubscription<Uint8List> sub;
        Socket? remote;
        var stage = 0;
        var recordedFirstByte = false;
        sub = client.listen(
          (chunk) async {
            if (stage == 2) {
              if (!recordedFirstByte && chunk.isNotEmpty) {
                recordedFirstByte = true;
                firstPayloadBytes.add(chunk.first);
              }
              if (remote == null) {
                client.destroy();
                return;
              }
              remote!.add(chunk);
              return;
            }
            buf.addAll(chunk);
            if (stage == 0 && buf.length >= 3) {
              final nMethods = buf[1];
              if (buf.length >= 2 + nMethods) {
                buf.removeRange(0, 2 + nMethods);
                client.add(const [0x05, 0x00]);
                stage = 1;
              }
            }
            if (stage == 1 && buf.length >= 4) {
              final atyp = buf[3];
              int needed = 0;
              String host = '127.0.0.1';
              int port = 0;
              if (atyp == 0x01 && buf.length >= 10) {
                needed = 10;
                host = '${buf[4]}.${buf[5]}.${buf[6]}.${buf[7]}';
                port = (buf[8] << 8) | buf[9];
              } else if (atyp == 0x03 && buf.length >= 5 && buf.length >= 5 + buf[4] + 2) {
                final l = buf[4];
                needed = 5 + l + 2;
                host = utf8.decode(buf.sublist(5, 5 + l));
                port = (buf[5 + l] << 8) | buf[5 + l + 1];
              }
              if (needed > 0) {
                final trailing = buf.sublist(needed);
                buf.clear();
                connectedPorts.add(port);
                if (port == 443) {
                  stage = 2;
                  client.add(const [0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
                  if (trailing.isNotEmpty) {
                    recordedFirstByte = true;
                    firstPayloadBytes.add(trailing.first);
                    client.destroy();
                    return;
                  }
                  Future<void>.delayed(const Duration(milliseconds: 1500), () {
                    client.destroy();
                  });
                  return;
                }
                remote = await Socket.connect(host, port);
                stage = 2;
                client.add(const [0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
                if (trailing.isNotEmpty) {
                  recordedFirstByte = true;
                  firstPayloadBytes.add(trailing.first);
                  remote!.add(trailing);
                }
                remote!.listen(
                  client.add,
                  onDone: () => unawaited(client.close()),
                  onError: (_) => client.destroy(),
                );
              }
            }
          },
          onDone: () {
            unawaited(sub.cancel());
            unawaited(remote?.close());
          },
          onError: (_) {
            remote?.destroy();
            client.destroy();
          },
        );
      });

      addTearDown(() async {
        HttpOverrides.global = previousOverrides;
        await socksServer.close();
        await origin.close(force: true);
      });

      final res = await preflight_net_io.probeHttpExitWithUrls(
        (host: '127.0.0.1', port: socksServer.port),
        <String>[
          'https://www.cloudflare.com/cdn-cgi/trace',
          'http://127.0.0.1:${origin.port}/redirect',
          'http://127.0.0.1:${origin.port}/cdn-cgi/trace',
        ],
      );
      expect(res.ip, '171.216.137.247');
      expect(res.country, 'CN');
      expect(connectedPorts, <int>[443, origin.port, origin.port]);
      // First byte on port 443 MUST be 0x16 (TLS Handshake ClientHello), never 0x47 ('G' plain HTTP).
      expect(firstPayloadBytes.first, 0x16);
    });
  });
}
