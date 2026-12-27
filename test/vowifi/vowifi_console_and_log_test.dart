import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/utils/error_codes.dart';
import 'package:nlpa2/vowifi/call_store.dart';
import 'package:nlpa2/vowifi/message_store.dart';
import 'package:nlpa2/vowifi/omapi_apdu_bridge.dart';
import 'package:nlpa2/vowifi/settings_store.dart';
import 'package:nlpa2/vowifi/vowifi_console_page.dart';
import 'package:nlpa2/vowifi/vowifi_log_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyAdapter extends OmapiAdapter {
  _EmptyAdapter();

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => const [];
}

class _FakeMessageStore extends VoWifiMessageStore {
  _FakeMessageStore(this.rows);
  final List<Map<String, Object?>> rows;

  @override
  Future<List<Map<String, Object?>>> list([String? lineKey]) async => rows;
}

class _FakeCallStore extends VoWifiCallStore {
  _FakeCallStore(this.rows);
  final List<Map<String, Object?>> rows;

  @override
  Future<List<Map<String, Object?>>> list([String? lineKey]) async => rows;
}

class _FakeOmapiChannel extends BaseChannel {
  _FakeOmapiChannel(
    this.owner, {
    required this.onSelectAid,
    required this.onRawApdu,
  }) : super(owner, 1);

  final _FakeOmapiAdapter owner;
  final Future<Uint8List> Function(String aidHex) onSelectAid;
  final Future<Uint8List> Function(Uint8List apdu) onRawApdu;
  bool closed = false;

  @override
  Future<Uint8List> transmit(
    int cla,
    int ins,
    int p1,
    int p2, [
    Uint8List? data,
    int? le,
  ]) async {
    if (ins == 0xA4 && p1 == 0x04 && data != null) {
      final aidHex = data
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase();
      return onSelectAid(aidHex);
    }
    return super.transmit(cla, ins, p1, p2, data, le);
  }

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) => onRawApdu(apdu);

  @override
  Future<void> close() async {
    closed = true;
  }
}

class _FakeOmapiAdapter extends OmapiAdapter {
  _FakeOmapiAdapter({
    required this.onSelectAid,
    required this.onRawApdu,
  });

  final Future<Uint8List> Function(String aidHex) onSelectAid;
  final Future<Uint8List> Function(Uint8List apdu) onRawApdu;
  _FakeOmapiChannel? lastChannel;

  @override
  Future<Channel> openChannel({List<String>? aids}) async {
    lastChannel = _FakeOmapiChannel(
      this,
      onSelectAid: onSelectAid,
      onRawApdu: onRawApdu,
    );
    return lastChannel!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VoWifiLogStore', () {
    test('enforces ring buffer, redacts secrets, and summarizes APDUs', () {
      final store = VoWifiLogStore.isolated(maxEntries: 3);
      store.add('sim', 'IMSI 234150123456789 key 00112233445566778899aabbccddeeff');
      store.add('ikev2', 'ePDG epdg.epc.mnc015.mcc234.pub.3gppnetwork.org', level: VoWifiLogLevel.stage);
      store.add('ims', 'REGISTER 200 OK', level: VoWifiLogLevel.success);
      store.add('err', 'Timeout', level: VoWifiLogLevel.error);

      expect(store.entries.length, 3);
      expect(store.errorCount, 1);
      expect(store.entries.first.tag, 'IKEV2');

      final redacted = VoWifiLogStore.redact(
        'IMSI 234150123456789 secret 00112233445566778899aabbccddeeff',
      );
      expect(redacted, isNot(contains('234150123456789')));
      expect(redacted, contains('2341***6789'));
      expect(redacted, contains('<hex:16B>'));

      final batchSummary = VoWifiLogStore.summarizeApduBatch([
        '00A4040410A0000000871002FF86FFFF89FFFFFFFF00',
        '00880081221000112233445566778899AABBCCDDEEFF10FFEEDDCCBBAA9988776655443322110000',
      ]);
      expect(batchSummary, 'SELECT_USIM -> AUTHENTICATE(AKA)');
      expect(batchSummary, isNot(contains('00112233')));
    });
  });

  group('OmapiVoWifiApduBridge', () {
    test('parses FCP DF Name, builds EF_DIR record, and encodes ICCID BCD', () {
      // FCP 62 16 80 02 00 09 82 02 78 21 84 0C A0 00 00 00 87 10 02 FF 86 FF FF 89 90 00
      final fcp = Uint8List.fromList([
        0x62, 0x16, 0x80, 0x02, 0x00, 0x09, 0x82, 0x02, 0x78, 0x21, 0x84, 0x0C,
        0xA0, 0x00, 0x00, 0x00, 0x87, 0x10, 0x02, 0xFF, 0x86, 0xFF, 0xFF, 0x89,
        0x90, 0x00,
      ]);
      expect(
        OmapiVoWifiApduBridge.extractDfNameFromFcp(fcp),
        'A0000000871002FF86FFFF89',
      );
      expect(OmapiVoWifiApduBridge.extractFileSizeFromFcp(fcp), 9);

      final dirRecord = OmapiVoWifiApduBridge.buildEfDirRecord(
        Uint8List.fromList([0xA0, 0x00, 0x00, 0x00, 0x87, 0x10, 0x02]),
      );
      expect(dirRecord.sublist(0, 4), [0x61, 0x09, 0x4F, 0x07]);
      expect(dirRecord.sublist(dirRecord.length - 2), [0x90, 0x00]);

      final bcd = OmapiVoWifiApduBridge.encodeIccidToSwappedBcd(
        '8944150123456789012',
      );
      expect(bcd, isNotNull);
      expect(bcd!.length, 10);
      expect(bcd[0], 0x98);
      expect(bcd[9], 0xF2);
    });

    test('probes USIM/ISIM, falls back to ICCID, runs AKA, and closes cleanly', () async {
      final selectedAids = <String>[];
      final omapi = _FakeOmapiAdapter(
        onSelectAid: (aid) async {
          selectedAids.add(aid);
          if (aid.startsWith('A0000000871002')) {
            return Uint8List.fromList([
              0x62, 0x0E, 0x84, 0x0C,
              0xA0, 0x00, 0x00, 0x00, 0x87, 0x10, 0x02, 0xFF, 0x86, 0xFF, 0xFF, 0x89,
              0x90, 0x00,
            ]);
          }
          throw AppException(
            AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
            message: 'No ISIM',
          );
        },
        onRawApdu: (apdu) async {
          // Reject MF/2FE2 reads to verify fallback ICCID BCD synthesis.
          if (apdu[1] == 0xA4 && (apdu[2] == 0x08 || (apdu.length >= 7 && apdu[5] == 0x3F))) {
            return Uint8List.fromList([0x6A, 0x82]);
          }
          // AUTHENTICATE -> return synthetic DB 08 <RES> 10 <CK> 10 <IK> 90 00
          if (apdu[1] == 0x88) {
            return Uint8List.fromList([
              0xDB, 0x04, 1, 2, 3, 4,
              0x10, ...List.filled(16, 0xAA),
              0x10, ...List.filled(16, 0xBB),
              0x90, 0x00,
            ]);
          }
          return Uint8List.fromList([0x90, 0x00]);
        },
      );

      final bridge = OmapiVoWifiApduBridge(
        omapi,
        fallbackIccid: '8944150123456789012',
      );

      // 1. EF_DIR record 1 returns discovered USIM AID
      final dir1 = await bridge.exchange([
        '00A40004023F0000',
        '00A40004022F0000',
        '00B2010400',
      ]);
      expect(dir1.length, 3);
      expect(dir1[2].toUpperCase(), contains('A0000000871002FF86FFFF89'));

      // 2. EF_DIR record 2 returns 6A83 (end of directory)
      final dir2 = await bridge.exchange([
        '00A40004023F0000',
        '00A40004022F0000',
        '00B2020400',
      ]);
      expect(dir2[2].toUpperCase(), '6A83');

      // 3. EF_ICCID falls back to active profile ICCID BCD
      final iccidRes = await bridge.exchange([
        '00A40004023F0000',
        '00A40004022FE200',
        '00B0000000',
      ]);
      expect(iccidRes[2].toUpperCase(), '984451103254769810F29000');

      // 4. USIM AKA AUTHENTICATE
      final authCmd =
          '008800812210${'11' * 16}10${'22' * 16}00';
      final akaRes = await bridge.exchange([
        '00A404040CA0000000871002FF86FFFF8900',
        authCmd,
      ]);
      expect(akaRes.length, 2);
      expect(akaRes[1].toUpperCase(), startsWith('DB0401020304'));
      expect(akaRes[1].toUpperCase(), endsWith('9000'));

      await bridge.close();
      expect(omapi.lastChannel?.closed, isTrue);
      expect(selectedAids, isNotEmpty);
    });

    test('reports clear Chinese error when ARA-M denies USIM access', () async {
      final omapi = _FakeOmapiAdapter(
        onSelectAid: (_) async => throw AppException(
          AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED,
          message: 'ARA-M permissions not allowed',
        ),
        onRawApdu: (_) async => Uint8List.fromList([0x90, 0x00]),
      );
      final bridge = OmapiVoWifiApduBridge(omapi);
      await expectLater(
        bridge.exchange([
          '00A40004023F0000',
          '00A40004022F0000',
          '00B2010400',
        ]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('ARA-M'),
          ),
        ),
      );
    });
  });

  group('VoWifiSettingsStore per-card isolation & IMEI', () {
    test('isolates per-card config across scopes and persists port & YAML', () async {
      SharedPreferences.setMockInitialValues({});
      final store = VoWifiSettingsStore();
      final imei = VoWifiSettingsStore.generateRandomImei();
      expect(VoWifiSettingsStore.isValidImei(imei), isTrue);

      await store.save('8901260000000000001', {
        'epdg': 'ss.epdg.epc.mnc260.mcc310.pub.3gppnetwork.org',
        'epdg_port': '4500',
        'proxy': 'socks5://127.0.0.1:7890',
        'imei': imei,
        'smsc': '+12063130004',
        'carrier_overrides_yaml': 'carrier_overrides:\n  "310/260":\n    ims_transport: tcp',
      });

      // Another SIM card scope starts clean with its own unique IMEI.
      final otherCard = await store.load('8944150000000000001');
      expect(otherCard['epdg'] ?? '', isEmpty);
      expect(otherCard['proxy'] ?? '', isEmpty);
      expect(otherCard['smsc'] ?? '', isEmpty);
      expect(VoWifiSettingsStore.isValidImei(otherCard['imei']!), isTrue);

      // Saved card retains all fields including port and YAML overrides.
      final savedCard = await store.load('8901260000000000001');
      expect(savedCard['epdg'], 'ss.epdg.epc.mnc260.mcc310.pub.3gppnetwork.org');
      expect(savedCard['epdg_port'], '4500');
      expect(savedCard['proxy'], 'socks5://127.0.0.1:7890');
      expect(savedCard['smsc'], '+12063130004');
      expect(savedCard['imei'], imei);
      expect(savedCard['carrier_overrides_yaml'], contains('"310/260"'));

      final reset = await store.resetOverrides('8901260000000000001');
      expect(reset['epdg'], '');
      expect(reset['epdg_port'], '');
      expect(reset['proxy'], '');
      expect(reset['smsc'], '');
      expect(reset['carrier_overrides_yaml'], '');
      expect(reset['imei'], imei);
    });
  });

  group('VoWifiConsolePage widget', () {
    testWidgets(
      'renders all 4 menu tabs offline (connect+logs, messages, dialpad, config)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        await AppSettings().setProxyNodeForIccid(
          '8944150123456789012',
          '🇬🇧 UK-London-UDP-01',
        );
        addTearDown(
          () => AppSettings().setProxyNodeForIccid('8944150123456789012', null),
        );
        // Simulate the default out-of-the-box Home EID/ICCID compact masking
        // state (`isSensitiveDataMasked == true`): VoWifiConsolePage must
        // STILL display dialpad input, SMS OTPs, and call numbers in plaintext!
        await AppSettings().setRedactEidMiddle(false);
        AppSettings().setRevealSensitiveProfileData(false);
        expect(AppSettings().isSensitiveDataMasked, isTrue);
        final logStore = VoWifiLogStore.isolated();
        logStore.add('IKEv2', '模拟日志：准备直连 VOXI ePDG', level: VoWifiLogLevel.stage);

        final msgStore = _FakeMessageStore([
          {
            'id': 1,
            'line_key': '8944150123456789012',
            'peer': 'VOXI',
            'content': 'Your VOXI verification code is 648291',
            'direction': 'incoming',
            'state': 'received',
            'at': '2026-12-23T12:00:00Z',
            'is_read': 0,
          },
        ]);
        final callStore = _FakeCallStore([
          {
            'id': 1,
            'line_key': '8944150123456789012',
            'peer': '+447700900123',
            'direction': 'outgoing',
            'outcome': 'completed',
            'duration_seconds': 32,
          },
        ]);

        await tester.pumpWidget(
          MaterialApp(
            home: VoWifiConsolePage(
              adapter: _EmptyAdapter(),
              profileIccid: '8944150123456789012F',
              messagesStore: msgStore,
              callsStore: callStore,
              logStore: logStore,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tab 0: Connect & Logs
        expect(find.byKey(const ValueKey('vowifi-console-launch-btn')), findsOneWidget);
        expect(find.text('拉起 Wi-Fi 通话'), findsOneWidget);
        expect(find.byKey(const ValueKey('vowifi-console-logs-card')), findsOneWidget);
        expect(find.textContaining('模拟日志：准备直连 VOXI ePDG'), findsOneWidget);

        // Switch to Tab 1: Messages
        await tester.tap(find.text('信息'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('vowifi-console-sms-composer')), findsOneWidget);
        expect(find.text('VOXI'), findsOneWidget);
        expect(find.text('复制验证码 648291'), findsOneWidget);

        // Switch to Tab 2: 12-key Dialpad
        await tester.tap(find.text('拨号键盘'));
        await tester.pumpAndSettle();
        final dialpad = find.byKey(const ValueKey('vowifi-console-dialpad'));
        expect(dialpad, findsOneWidget);
        for (final key in ['*', '#', '1', '0', '0', '#']) {
          await tester.tap(
            find.descendant(of: dialpad, matching: find.text(key)),
          );
        }
        await tester.pump();
        expect(find.text('*#100#'), findsOneWidget);

        // Switch to Tab 3: Config view/edit
        await tester.tap(find.text('配置'));
        await tester.pumpAndSettle();
        final cfgList = find.byKey(const ValueKey('vowifi-console-config-view'));
        expect(cfgList, findsOneWidget);
        expect(find.text('当前生效配置查看'), findsOneWidget);
        final cfgScrollable = find
            .descendant(of: cfgList, matching: find.byType(Scrollable))
            .first;
        final epdgField = find.byKey(const ValueKey('vowifi-console-cfg-epdg'));
        await tester.scrollUntilVisible(
          epdgField,
          200,
          scrollable: cfgScrollable,
        );
        await tester.enterText(
          epdgField,
          'epdg.epc.mnc015.mcc234.pub.3gppnetwork.org',
        );
        await tester.pump();
        final boundChip = find.byKey(
          const ValueKey('vowifi-console-cfg-bound-node'),
        );
        await tester.scrollUntilVisible(
          boundChip,
          200,
          scrollable: cfgScrollable,
        );
        expect(
          find.text('使用该卡绑定节点 (🇬🇧 UK-London-UDP-01)'),
          findsOneWidget,
        );
        final saveBtn = find.byKey(const ValueKey('vowifi-console-cfg-save'));
        await tester.scrollUntilVisible(
          saveBtn,
          200,
          scrollable: cfgScrollable,
        );
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('VoWiFi 配置已保存'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
