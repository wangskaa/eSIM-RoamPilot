import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/network_status_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/services/remote_profile_controller.dart';
import 'package:nlpa2/services/sms_relay_service.dart';
import 'package:nlpa2/services/vowifi_platform_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _testToken = 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';

class _FakeProfiles implements RemoteProfileControl {
  final StreamController<NetworkStatusUpdate> _updates =
      StreamController<NetworkStatusUpdate>.broadcast();

  Future<void> dispose() => _updates.close();

  @override
  String? get selectedReaderId => 'omapi:SIM1';

  @override
  int? get networkSlotIndex => 0;

  @override
  Stream<NetworkStatusUpdate> get networkUpdates => _updates.stream;

  @override
  Future<void> refreshNetworkStatus() async {}

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async => const [];

  @override
  Future<void> enableProfile(String iccid) async {}

  @override
  Future<String> downloadProfile(
    String activationCode, {
    String? confirmationCode,
    void Function(String message)? onStatus,
  }) async => '';

  @override
  Future<void> deleteProfile(String iccid) async {}

  @override
  Future<void> purgeSwitchNotifications() async {}

  @override
  Future<RemoteCardResourceInfo> getCardResourceInfo() async =>
      const RemoteCardResourceInfo();

  @override
  Future<void> renameProfile(String iccid, String nickname) async {}

  @override
  Future<List<RemoteReaderEntry>> listReaders() async => const [];

  @override
  Future<RemoteReaderEntry> selectReader(String selector) async =>
      const RemoteReaderEntry(id: 'omapi:SIM1', name: 'SIM 1', selected: true);

  @override
  Future<bool> accelerateNetworkSearch() async => true;

  @override
  Future<VowifiStatus?> vowifiStatus() async => null;

  @override
  Future<VowifiStatus?> setVowifiEnabled(bool enabled) async => null;

  @override
  Future<VowifiStatus?> setVowifiMode(VowifiCallingMode mode) async => null;

  @override
  Future<VowifiStatus?> setVowifiRoamingEnabled(bool enabled) async => null;

  @override
  Future<bool> reloadVowifi() async => true;
}

class _FakeRelay extends SmsRelayService {
  const _FakeRelay();

  @override
  Future<RemoteGatewayConfiguration> loadGatewayConfiguration() async =>
      const RemoteGatewayConfiguration(
        enabled: true,
        apiToken: _testToken,
        telegramToken: null,
        telegramChatId: null,
        canScheduleExactAlarms: false,
      );

  @override
  Future<void> startGateway() async {}

  @override
  Future<void> stopGateway() async {}

  @override
  Future<void> scheduleGatewayRevert(DateTime deadline) async {}

  @override
  Future<void> cancelGatewayRevert() async {}

  @override
  Future<DeviceHealthStatus> getDeviceHealth() async =>
      const DeviceHealthStatus(
        batteryPercent: 90,
        charging: true,
        powerSource: 'AC',
        networkType: 'Wi-Fi',
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => HttpOverrides.global = null);

  group('B1-2: Telegram /vowifisms two-step confirmation', () {
    late _FakeProfiles profiles;
    late RemoteGatewayService service;
    late HttpClient client;
    late List<(String peer, String message)> sentSms;
    var messagingReady = true;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      profiles = _FakeProfiles();
      sentSms = <(String, String)>[];
      messagingReady = true;
      service = RemoteGatewayService(
        smsRelay: const _FakeRelay(),
        profiles: profiles,
        bindAddress: InternetAddress.loopbackIPv4,
        listenPort: 0,
        voWifiSmsBackendOverride: (
          isReady: () => messagingReady,
          sendSms: (peer, msg) async => sentSms.add((peer, msg)),
        ),
      );
      client = HttpClient();
      await service.start();
    });

    tearDown(() async {
      client.close(force: true);
      await service.stop();
      await profiles.dispose();
    });

    Future<Map<String, dynamic>> postBot({
      String? text,
      String? callbackData,
    }) async {
      final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:${service.boundPort}/api/v1/bot'),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_testToken');
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'text': ?text,
          'callbackData': ?callbackData,
        }),
      );
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      final raw = await resp.transform(utf8.decoder).join();
      return jsonDecode(raw) as Map<String, dynamic>;
    }

    test('/vowifisms requires inline confirmation, rejects replay, and supports cancel', () async {
      // Step 1: Issuing /vowifisms does NOT send immediately; returns confirm keyboard.
      final step1 = await postBot(
        text: '/vowifisms +447700900123 Hello RoamPilot',
      );
      expect(sentSms, isEmpty);
      expect(step1['text'] as String, contains('VoWiFi 短信发送确认'));

      final markup = step1['reply_markup'] as Map<String, dynamic>;
      final rows = markup['inline_keyboard'] as List<dynamic>;
      final firstRow = rows.first as List<dynamic>;
      final confirmBtn = firstRow[0] as Map<String, dynamic>;
      final cancelBtn = firstRow[1] as Map<String, dynamic>;
      final confirmCb = confirmBtn['callback_data'] as String;
      expect(confirmCb, startsWith('vwsms_ok:'));
      expect(cancelBtn['callback_data'], 'vwsms_no');

      // Wrong nonce is rejected without burning the pending confirmation.
      final wrong = await postBot(callbackData: 'vwsms_ok:000000000000');
      expect(wrong['text'] as String, contains('不匹配'));
      expect(sentSms, isEmpty);

      // Confirming sends the SMS exactly once.
      final confirmed = await postBot(callbackData: confirmCb);
      expect(confirmed['text'] as String, contains('已通过 VoWiFi 提交短信'));
      expect(sentSms, [('+447700900123', 'Hello RoamPilot')]);

      // Replaying the same confirmation callback does NOT send a duplicate SMS.
      final replay = await postBot(callbackData: confirmCb);
      expect(replay['text'] as String, contains('已过期或已处理'));
      expect(sentSms.length, 1);

      // Cancel flow discards pending SMS cleanly.
      await postBot(text: '/vowifisms +447700900999 Second Test');
      final cancelled = await postBot(callbackData: 'vwsms_no');
      expect(cancelled['text'] as String, contains('已取消'));
      expect(sentSms.length, 1);
    });

    test('VoWiFi panel and :8787 dashboard expose two-step SMS guide and network telemetry', () async {
      final vowifiPanel = await postBot(callbackData: 'cmd:vowifi');
      expect(vowifiPanel['text'] as String, contains('/vowifisms'));
      expect(vowifiPanel['text'] as String, contains('二步发信'));

      final st = await service.status();
      expect(st['allowLanHttp'], isFalse);
      expect(st['heartbeatIntervalSeconds'], 60);

      final dashReq = await client.getUrl(
        Uri.parse('http://127.0.0.1:${service.boundPort}/'),
      );
      final dashResp = await dashReq.close();
      expect(dashResp.statusCode, HttpStatus.ok);
      final html = await dashResp.transform(utf8.decoder).join();
      expect(html, contains('仅本机 / Tailscale'));
      expect(html, contains('蜂窝省流 5m'));
    });
  });

  group('B2-2: Gateway LAN HTTP binding policy', () {
    final lanAndTailscale = <({String name, List<InternetAddress> addresses})>[
      (
        name: 'wlan0',
        addresses: [InternetAddress('192.168.1.25')],
      ),
      (
        name: 'tailscale0',
        addresses: [InternetAddress('100.90.12.34')],
      ),
    ];

    final publicWifiOnly = <({String name, List<InternetAddress> addresses})>[
      (
        name: 'wlan0',
        addresses: [InternetAddress('192.168.88.42')],
      ),
      (
        name: 'rmnet_data0',
        addresses: [InternetAddress('100.68.1.9')], // Carrier CGNAT, not tailnet
      ),
    ];

    test('defaults to loopback on Wi-Fi when Tailscale is absent and LAN HTTP is off', () {
      expect(
        RemoteGatewayService.selectGatewayBindAddress(
          publicWifiOnly,
          allowLanHttp: false,
        ),
        InternetAddress.loopbackIPv4,
      );
    });

    test('binds private LAN IPv4 when user explicitly enables allowLanHttp', () {
      expect(
        RemoteGatewayService.selectGatewayBindAddress(
          publicWifiOnly,
          allowLanHttp: true,
        ).address,
        '192.168.88.42',
      );
    });

    test('always prefers Tailscale WireGuard interface regardless of allowLanHttp', () {
      expect(
        RemoteGatewayService.selectGatewayBindAddress(
          lanAndTailscale,
          allowLanHttp: false,
        ).address,
        '100.90.12.34',
      );
      expect(
        RemoteGatewayService.selectGatewayBindAddress(
          lanAndTailscale,
          allowLanHttp: true,
        ).address,
        '100.90.12.34',
      );
    });
  });

  group('B3-2: Adaptive webhook heartbeat cadence', () {
    final t0 = DateTime.utc(2026, 12, 27, 12, 0, 0);

    test('identifies cellular-only vs Wi-Fi/Ethernet backhaul accurately', () {
      expect(RemoteGatewayService.isCellularOnlyBackhaul('Cellular'), isTrue);
      expect(
        RemoteGatewayService.isCellularOnlyBackhaul('Cellular+VPN'),
        isTrue,
      );
      expect(RemoteGatewayService.isCellularOnlyBackhaul('Wi-Fi'), isFalse);
      expect(RemoteGatewayService.isCellularOnlyBackhaul('Wi-Fi+VPN'), isFalse);
      expect(
        RemoteGatewayService.isCellularOnlyBackhaul('Wi-Fi+Cellular'),
        isFalse,
      );
      expect(RemoteGatewayService.isCellularOnlyBackhaul('Ethernet'), isFalse);
      expect(RemoteGatewayService.isCellularOnlyBackhaul(null), isFalse);
    });

    test('keeps 60s cadence on Wi-Fi and throttles to 5 minutes on cellular standby', () {
      // First heartbeat always sends immediately.
      expect(
        RemoteGatewayService.shouldSendAdaptiveWebhookHeartbeat(
          lastSentAt: null,
          now: t0,
          networkType: 'Cellular',
        ),
        isTrue,
      );

      // On Wi-Fi (+VPN), a 60s tick triggers the next heartbeat.
      expect(
        RemoteGatewayService.shouldSendAdaptiveWebhookHeartbeat(
          lastSentAt: t0,
          now: t0.add(const Duration(seconds: 60)),
          networkType: 'Wi-Fi+VPN',
        ),
        isTrue,
      );

      // On Cellular (+VPN), 60s and 240s ticks are suppressed; 300s (5 min) fires.
      expect(
        RemoteGatewayService.shouldSendAdaptiveWebhookHeartbeat(
          lastSentAt: t0,
          now: t0.add(const Duration(seconds: 60)),
          networkType: 'Cellular+VPN',
        ),
        isFalse,
      );
      expect(
        RemoteGatewayService.shouldSendAdaptiveWebhookHeartbeat(
          lastSentAt: t0,
          now: t0.add(const Duration(minutes: 4)),
          networkType: 'Cellular',
        ),
        isFalse,
      );
      expect(
        RemoteGatewayService.shouldSendAdaptiveWebhookHeartbeat(
          lastSentAt: t0,
          now: t0.add(const Duration(minutes: 5)),
          networkType: 'Cellular',
        ),
        isTrue,
      );
    });
  });
}
