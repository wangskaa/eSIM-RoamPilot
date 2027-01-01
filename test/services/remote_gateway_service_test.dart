import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart' show ReaderBusyException;
import 'package:nlpa2/services/card_ledger_service.dart';
import 'package:nlpa2/services/network_status_service.dart';
import 'package:nlpa2/services/physical_sim_slot_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/services/remote_profile_controller.dart';
import 'package:nlpa2/services/sms_relay_service.dart';
import 'package:nlpa2/services/vowifi_platform_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('RemoteGatewayService token generation', () {
    test('generateApiToken produces 43-char base64url string without padding', () {
      final token = RemoteGatewayService.generateApiToken();
      expect(token.length, equals(43));
      expect(RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token), isTrue);
      expect(token.contains('='), isFalse);
    });

    test('consecutive generated tokens are distinct', () {
      final t1 = RemoteGatewayService.generateApiToken();
      final t2 = RemoteGatewayService.generateApiToken();
      expect(t1, isNot(equals(t2)));
    });
  });

  group('RemoteGatewayService download & safe two-step deletion', () {
    late MockProfileControl mockProfiles;
    late RemoteGatewayService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      mockProfiles = MockProfileControl(profiles: [
        const RemoteProfileEntry(
          iccid: '8901000000000000001',
          rawIccid: '8901000000000000001',
          alias: 'Default eSIM (+86)',
          enabled: true,
        ),
        const RemoteProfileEntry(
          iccid: '8901000000000000002',
          rawIccid: '8901000000000000002',
          alias: 'Test Inactive (+1)',
          enabled: false,
        ),
      ]);
      service = RemoteGatewayService(
        smsRelay: const FakeSmsRelay(),
        profiles: mockProfiles,
        listenPort: 0,
      );
      await service.start();
      await service.setDefaultProfile();
    });

    tearDown(() async {
      await service.stop();
      await mockProfiles.dispose();
    });

    test('downloadProfile downloads and adds profile', () async {
      final result = await service.downloadProfile('LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST');
      expect(result['state'], equals('downloaded'));
      expect(result['iccid'], equals('8900000000000000999'));
      expect(mockProfiles.downloadedCodes, contains('LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST'));
    });

    test('requestDeleteProfile rejects deleting currently active profile', () async {
      expect(
        () => service.requestDeleteProfile('8901000000000000001'),
        throwsA(isA<RemoteGatewayException>().having((e) => e.code, 'code', 'cannot_delete_active_profile')),
      );
    });

    test('requestDeleteProfile generates token for inactive profile', () async {
      final res = await service.requestDeleteProfile('8901000000000000002');
      expect(res['state'], equals('confirm_required'));
      expect(res['token'], isNotNull);
      expect(res['iccid'], equals('8901000000000000002'));
    });

    test('confirmDeleteProfile rejects wrong token and succeeds with correct token', () async {
      final req = await service.requestDeleteProfile('8901000000000000002');
      final token = req['token'] as String;

      expect(
        () => service.confirmDeleteProfile('wrong_token'),
        throwsA(isA<RemoteGatewayException>().having((e) => e.code, 'code', 'invalid_delete_token')),
      );

      final confirmRes = await service.confirmDeleteProfile(token);
      expect(confirmRes['state'], equals('deleted'));
      expect(confirmRes['iccid'], equals('8901000000000000002'));
      expect(mockProfiles.deletedIccids, contains('8901000000000000002'));
    });

    test('requestDeleteProfile rejects deleting saved default profile even if inactive', () async {
      // Switch active profile to profile 2
      await service.switchProfile('8901000000000000002');
      // Profile 1 is now inactive, but it remains the saved default profile
      expect(
        () => service.requestDeleteProfile('8901000000000000001'),
        throwsA(isA<RemoteGatewayException>().having((e) => e.code, 'code', 'cannot_delete_default_profile')),
      );
    });

    test('confirmation rechecks a default changed after the delete request', () async {
      final pending = await service.requestDeleteProfile('8901000000000000002');
      await mockProfiles.enableProfile('8901000000000000002');
      await service.setDefaultProfile();
      await mockProfiles.enableProfile('8901000000000000001');

      await expectLater(
        service.confirmDeleteProfile(pending['token'] as String),
        throwsA(isA<RemoteGatewayException>().having(
          (e) => e.code, 'code', 'cannot_delete_default_profile')),
      );
      expect(mockProfiles.profiles.map((p) => p.iccid), contains('8901000000000000002'));
    });

    test('changing default profile updates session default and allows deleting the former default profile', () async {
      await service.switchProfile('8901000000000000002');
      await service.setDefaultProfile();
      final pending = await service.requestDeleteProfile('8901000000000000001');
      expect(pending['state'], 'confirm_required');
      expect(pending['iccid'], '8901000000000000001');
    });

    test('permanent profile selection survives gateway restoration without a timer', () async {
      await service.switchProfile('8901000000000000002');
      final prefs = await SharedPreferences.getInstance();
      final session = prefs.getString('remote_gateway.session.v1')!;
      // stop() is an explicit back operation; simulate process loss by restoring
      // the saved on-disk state and the card that remains enabled across death.
      await service.stop();
      await mockProfiles.enableProfile('8901000000000000002');
      await prefs.setString('remote_gateway.session.v1', session);
      service = RemoteGatewayService(
        smsRelay: const FakeSmsRelay(),
        profiles: mockProfiles,
        listenPort: 0,
      );
      await service.start();
      await Future<void>.delayed(Duration.zero);

      expect(mockProfiles.profiles.singleWhere((p) => p.enabled).iccid, '8901000000000000002');
      final status = await service.status();
      expect((status['session'] as Map)['state'], 'waiting_for_service');
      expect((status['session'] as Map)['remainingSeconds'], isNull);
    });

    test('failed enableProfile rolls back session instead of lying waiting_for_service', () async {
      mockProfiles.failNextEnable = true;
      await expectLater(
        service.switchProfile('8901000000000000002'),
        throwsA(isA<StateError>()),
      );
      final status = await service.status();
      expect(status['session'], isNull);
      expect(status['lastSwitchEpochMillis'], isNull);
    });

    test('failed revertProfile preserves active session instead of clearing it', () async {
      await service.switchProfile('8901000000000000002');
      mockProfiles.failNextEnable = true;
      await expectLater(
        service.revertProfile(),
        throwsA(isA<StateError>()),
      );
      final status = await service.status();
      expect((status['session'] as Map)['target'], 'Test Inactive (+1)');
    });

    test('external reader without slot number in readerId still transitions to ready on inService', () async {
      mockProfiles.slotIndexOverride = null;
      await service.switchProfile('8901000000000000002');
      mockProfiles.emitNetwork(
        const NetworkStatusUpdate(
          error: null,
          subscriptions: [
            NetworkStatusSubscription(
              subscriptionId: 2,
              slotIndex: 1,
              displayName: 'Roaming SIM',
              carrierName: 'Elisa',
              serviceState: 0,
              roaming: true,
              signalDbm: -79,
              signalLevel: 3,
              error: null,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final status = await service.status();
      expect((status['session'] as Map)['state'], 'ready');
      expect((status['network'] as Map)['carrier'], 'Elisa');
    });

    test('service can stop and restart cleanly', () async {
      await service.stop();
      expect(service.isRunning, isFalse);
      await service.start();
      expect(service.isRunning, isTrue);
    });

    test('Telegram callback_query cmd:download_test downloads Speedtest eSIM and returns inline keyboard actions', () async {
      const chatId = '10000001';
      final dlPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 1001,
        'callback_query': {
          'id': 'cb_1',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'cmd:download_test',
        },
      }, chatId);

      expect(dlPayload, isNotNull);
      expect(mockProfiles.downloadedCodes, contains(RemoteGatewayService.speedtestActivationCode));
      expect('${dlPayload!['text']}', contains('Speedtest 公开测试 eSIM 下载并安装成功'));
      expect('${dlPayload['text']}', contains('89****0999'));
      expect('${dlPayload['text']}', isNot(contains('8900000000000000999')));
      final markup = dlPayload['reply_markup'] as Map<String, Object?>?;
      expect(markup, isNotNull);
      final rows = markup!['inline_keyboard'] as List;
      expect(rows, isNotEmpty);

      // Now request delete via callback_query del:3 (the newly added Speedtest card at slot 3)
      final delReqPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 1002,
        'callback_query': {
          'id': 'cb_2',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'del:3',
        },
      }, chatId);
      expect(delReqPayload, isNotNull);
      expect('${delReqPayload!['text']}', contains('Speedtest Test'));
      final delMarkup = delReqPayload['reply_markup'] as Map<String, Object?>;
      final delRows = delMarkup['inline_keyboard'] as List;
      final confirmBtn = (delRows.first as List).first as Map;
      final confirmCallbackData = '${confirmBtn['callback_data']}';
      expect(confirmCallbackData, startsWith('del_ok:'));

      // Confirm deletion via callback_query del_ok:<token>
      final delConfirmPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 1003,
        'callback_query': {
          'id': 'cb_3',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': confirmCallbackData,
        },
      }, chatId);
      expect(delConfirmPayload, isNotNull);
      expect('${delConfirmPayload!['text']}', contains('已成功从物理 eUICC 芯片中彻底删除'));
      expect(mockProfiles.deletedIccids, contains('8900000000000000999'));
    });

    test('v1.1.0 features: temporary 5-min switch, /rename, /keepalive, /readers, NVRAM/EID and battery health in /status & /list', () async {
      const chatId = '10000001';

      // 1. Check /list includes Free NVRAM KB, EID, and 5-min temp switch button
      final listPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 2001,
        'message': {
          'chat': {'id': 10000001, 'type': 'private'},
          'from': {'id': 10000001, 'is_bot': false},
          'text': '/list',
        },
      }, chatId);
      expect(listPayload, isNotNull);
      expect('${listPayload!['text']}', contains('277.3 KB'));
      expect('${listPayload['text']}', contains('89049032000001234567'));

      // 2. Rename profile #2 via /rename 2 英国主力 +44
      final renamePayload = await service.handleTelegramUpdateForTesting({
        'update_id': 2002,
        'message': {
          'chat': {'id': 10000001, 'type': 'private'},
          'from': {'id': 10000001, 'is_bot': false},
          'text': '/rename 2 英国主力 +44',
        },
      }, chatId);
      expect(renamePayload, isNotNull);
      expect('${renamePayload!['text']}', contains('已成功重命名为：【英国主力 +44】'));
      expect(mockProfiles.profiles[1].alias, equals('英国主力 +44'));

      // 3. Configure keep-alive via callback_query ka_set:2:90 and trigger ka_now:2
      final kaSetPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 2003,
        'callback_query': {
          'id': 'cb_ka1',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'ka_set:2:90',
        },
      }, chatId);
      expect(kaSetPayload, isNotNull);
      expect('${kaSetPayload!['text']}', contains('每 90 天'));

      // 4. Temporary 5-minute OTP switch via use_temp:2
      final tempSwitchPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 2004,
        'callback_query': {
          'id': 'cb_temp',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'use_temp:2',
        },
      }, chatId);
      expect(tempSwitchPayload, isNotNull);
      expect('${tempSwitchPayload!['text']}', contains('5 分钟后将自动切回默认主卡'));

      // 5. Check /status includes battery health, NVRAM, and remaining countdown
      final statusPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 2005,
        'callback_query': {
          'id': 'cb_st',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'cmd:status',
        },
      }, chatId);
      expect(statusPayload, isNotNull);
      expect('${statusPayload!['text']}', contains('96%'));
      expect('${statusPayload['text']}', contains('自动回主卡'));

      // 6. Switch active reader via reader:2
      final readerSwitchPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 2006,
        'callback_query': {
          'id': 'cb_rd',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'reader:2',
        },
      }, chatId);
      expect(readerSwitchPayload, isNotNull);
      expect('${readerSwitchPayload!['text']}', contains('SIM 2'));
      expect(mockProfiles.selectedReaderId, equals('omapi:SIM2'));
    });
    test('telegram /kick command accelerates network search', () async {
      final kickPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 9991,
        'message': {
          'message_id': 9991,
          'date': 1700000000,
          'chat': {'id': 10000001, 'type': 'private'},
          'from': {'id': 10000001, 'is_bot': false},
          'text': '/kick',
        },
      }, '10000001');
      expect(kickPayload, isNotNull);
      expect(kickPayload!['text'], contains('已向基带下发快速重搜与射频复位指令'));
      expect(mockProfiles.accelerateCalls, greaterThanOrEqualTo(1));
    });

    Future<Map<String, Object?>?> sendText(String text) {
      return service.handleTelegramUpdateForTesting({
        'update_id': 9992,
        'message': {
          'message_id': 9992,
          'date': 1700000000,
          'chat': {'id': 10000001, 'type': 'private'},
          'from': {'id': 10000001, 'is_bot': false},
          'text': text,
        },
      }, '10000001');
    }

    test('telegram /location reports state without touching the GPS layer',
        () async {
      final payload = await sendText('/location');
      expect(payload, isNotNull);
      final text = '${payload!['text']}';
      expect(text, contains('虚拟定位'));
      expect(text, contains('未注入'));
      expect(text, contains('/location 22.3193 114.1694'));
    });

    test('telegram /location rejects a non-numeric coordinate', () async {
      final payload = await sendText('/location 香港 尖沙咀');
      expect(payload, isNotNull);
      expect('${payload!['text']}', contains('必须是数字'));
    });

    test('telegram /location rejects an out-of-range coordinate', () async {
      final payload = await sendText('/location 120 114');
      expect(payload, isNotNull);
      expect('${payload!['text']}', contains('纬度必须在 -90 到 90 之间'));
    });

    test('telegram /location_stop clears the injection', () async {
      final payload = await sendText('/location_stop');
      expect(payload, isNotNull);
      expect('${payload!['text']}', contains('已停止虚拟定位'));
    });

    test('dual-SIM slot 0 inService does not trigger false ready while slot 1 is resetting', () async {
      mockProfiles.slotIndexOverride = 1;
      await service.switchProfile('8901000000000000002');
      mockProfiles.emitNetwork(
        const NetworkStatusUpdate(
          error: null,
          subscriptions: [
            NetworkStatusSubscription(
              subscriptionId: 1,
              slotIndex: 0,
              displayName: 'Physical SIM 1',
              carrierName: 'China Telecom',
              serviceState: 0,
              roaming: false,
              signalDbm: -75,
              signalLevel: 4,
              error: null,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final statusWhileResetting = await service.status();
      expect((statusWhileResetting['session'] as Map)['state'], 'waiting_for_service');

      mockProfiles.emitNetwork(
        const NetworkStatusUpdate(
          error: null,
          subscriptions: [
            NetworkStatusSubscription(
              subscriptionId: 1,
              slotIndex: 0,
              displayName: 'Physical SIM 1',
              carrierName: 'China Telecom',
              serviceState: 0,
              roaming: false,
              signalDbm: -75,
              signalLevel: 4,
              error: null,
            ),
            NetworkStatusSubscription(
              subscriptionId: 2,
              slotIndex: 1,
              displayName: 'eSIM Slot 2',
              carrierName: 'Club Sim',
              serviceState: 0,
              roaming: true,
              signalDbm: -80,
              signalLevel: 3,
              error: null,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final statusWhenReady = await service.status();
      expect((statusWhenReady['session'] as Map)['state'], 'ready');
    });

    test('automatic fallback retries after a transient enableProfile failure', () async {
      await service.stop();
      service = RemoteGatewayService(
        smsRelay: const FakeSmsRelay(),
        profiles: mockProfiles,
        listenPort: 0,
        autoRevertRetryBackoffs: const [Duration(milliseconds: 25)],
      );
      await service.start();
      await service.setDefaultProfile();

      await service.switchProfile(
        '8901000000000000002',
        duration: const Duration(milliseconds: 20),
      );
      mockProfiles.failNextEnable = true;

      await Future<void>.delayed(const Duration(milliseconds: 120));
      final status = await service.status();
      expect(status['session'], isNull);
      expect(
        mockProfiles.profiles.singleWhere((p) => p.enabled).iccid,
        '8901000000000000001',
      );
    });

    test('stale switching session on disk is cleared on restart when target was not enabled', () async {
      await service.stop();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'remote_gateway.session.v1',
        '{"state":"switching","targetIccid":"8901000000000000002",'
        '"targetAlias":"Test Inactive (+1)","defaultIccid":"8901000000000000001",'
        '"defaultAlias":"Default eSIM (+86)","readerId":"reader_0","deadlineEpochMillis":0}',
      );
      service = RemoteGatewayService(
        smsRelay: const FakeSmsRelay(),
        profiles: mockProfiles,
        listenPort: 0,
      );
      await service.start();

      final status = await service.status();
      expect(status['session'], isNull);

      final res = await service.switchProfile('8901000000000000002');
      expect(res['state'], 'waiting_for_service');
    });

    test('confirmDeleteProfile invalidates token after 3 wrong attempts', () async {
      final req = await service.requestDeleteProfile('8901000000000000002');
      final token = req['token'] as String;

      for (var i = 0; i < 3; i++) {
        await expectLater(
          service.confirmDeleteProfile('000000'),
          throwsA(isA<RemoteGatewayException>().having(
            (e) => e.code,
            'code',
            'invalid_delete_token',
          )),
        );
      }

      await expectLater(
        service.confirmDeleteProfile(token),
        throwsA(isA<RemoteGatewayException>().having(
          (e) => e.code,
          'code',
          'delete_token_expired',
        )),
      );
    });

    test('V3 Telegram HTML mode, HTML escaping, native copy_text EID, single-card panel & per-card keepalive panel', () async {
      const chatId = '10000001';
      await service.renameProfile('2', 'AT&T <US> & Co');

      final listPayload = await service.handleTelegramUpdateForTesting({
        'update_id': 3100,
        'message': {
          'chat': {'id': 10000001, 'type': 'private'},
          'from': {'id': 10000001, 'is_bot': false},
          'text': '/list',
        },
      }, chatId);
      expect(listPayload, isNotNull);
      expect(listPayload!['parse_mode'], equals('HTML'));
      final listText = '${listPayload['text']}';
      expect(listText, contains('<blockquote>'));
      expect(listText, contains('<blockquote expandable>'));
      expect(listText, contains('AT&amp;T &lt;US&gt; &amp; Co'));
      expect(listText, contains('▰'));

      final listButtons = ((listPayload['reply_markup'] as Map)['inline_keyboard'] as List)
          .expand((r) => r as List)
          .cast<Map>()
          .toList();
      // Active card #1 opens single-card panel; EID has native copy_text button.
      expect(
        listButtons.any((b) => b['callback_data'] == 'card_panel:1'),
        isTrue,
      );
      final eidCopyBtn = listButtons.firstWhere(
        (b) => b['copy_text'] is Map,
      );
      expect(
        (eidCopyBtn['copy_text'] as Map)['text'],
        contains('89049032000001234567'),
      );

      // Tapping active card opens single-card panel.
      final cardPanel = await service.handleTelegramUpdateForTesting({
        'update_id': 3101,
        'callback_query': {
          'id': 'cb_cp1',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'message_id': 77,
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'card_panel:1',
        },
      }, chatId);
      expect('${cardPanel!['text']}', contains('单卡精细管理面板'));

      // /keepalive shows 3-column named card grid -> ka_panel:2 opens 90/180/360d presets.
      final kaOverview = await service.handleTelegramUpdateForTesting({
        'update_id': 3102,
        'message': {
          'chat': {'id': 10000001, 'type': 'private'},
          'from': {'id': 10000001, 'is_bot': false},
          'text': '/keepalive',
        },
      }, chatId);
      expect('${kaOverview!['text']}', isNot(contains('`/keepalive')));
      final kaOverviewCbs = ((kaOverview['reply_markup'] as Map)['inline_keyboard'] as List)
          .expand((r) => r as List)
          .map((b) => '${(b as Map)['callback_data'] ?? ''}')
          .toList();
      expect(kaOverviewCbs, contains('ka_panel:2'));

      final kaCardPanel = await service.handleTelegramUpdateForTesting({
        'update_id': 3103,
        'callback_query': {
          'id': 'cb_kap2',
          'from': {'id': 10000001, 'is_bot': false},
          'message': {
            'message_id': 78,
            'chat': {'id': 10000001, 'type': 'private'},
          },
          'data': 'ka_panel:2',
        },
      }, chatId);
      expect('${kaCardPanel!['text']}', contains('AT&amp;T &lt;US&gt; &amp; Co'));
      final kaPanelCbs = ((kaCardPanel['reply_markup'] as Map)['inline_keyboard'] as List)
          .expand((r) => r as List)
          .map((b) => '${(b as Map)['callback_data'] ?? ''}')
          .toList();
      expect(
        kaPanelCbs,
        containsAll([
          'ka_set:2:90',
          'ka_set:2:180',
          'ka_set:2:360',
          'ka_now:2',
          'ka_done:2',
          'ka_off:2',
        ]),
      );
    });

    test('Telegram full button audit: high-contrast mode selection, CF Mini App URL sanitization, and 100% callback availability', () async {
      const chatId = '10000001';
      var seq = 4000;

      Future<Map<String, Object?>> sendCmd(String text) async {
        final res = await service.handleTelegramUpdateForTesting({
          'update_id': seq++,
          'message': {
            'chat': {'id': 10000001, 'type': 'private'},
            'from': {'id': 10000001, 'is_bot': false},
            'text': text,
          },
        }, chatId);
        expect(res, isNotNull, reason: 'Command $text returned null');
        expect('${res!['text']}', isNot(contains('未识别的指令')), reason: 'Unrecognized command $text');
        return res;
      }

      Future<Map<String, Object?>> tapBtn(String data) async {
        final res = await service.handleTelegramUpdateForTesting({
          'update_id': seq++,
          'callback_query': {
            'id': 'cb_$seq',
            'from': {'id': 10000001, 'is_bot': false},
            'message': {
              'message_id': 900,
              'chat': {'id': 10000001, 'type': 'private'},
            },
            'data': data,
          },
        }, chatId);
        expect(res, isNotNull, reason: 'Callback $data returned null');
        expect('${res!['text']}', isNot(contains('未识别的指令')), reason: 'Unrecognized callback $data');
        return res;
      }

      // 1. Verify Titanium Cockpit mobile-safe hybrid layout (4-col 2-char nav + 2-col card matrix + 3-col 4-char actions + 8-seg `▰`/`▱` bars) on /list
      final listTemp = await sendCmd('/list');
      expect('${listTemp['text']}', contains('💠 <b>SimPilot · 卡片矩阵</b>'));
      expect('${listTemp['text']}', contains('⚡ <b>点卡模式：</b><code>✅ 5分临时接码</code>'));
      final tempRows = (listTemp['reply_markup'] as Map)['inline_keyboard'] as List;
      final tempDial = tempRows.first as List;
      expect('${(tempDial[0] as Map)['text']}', equals('✅ ⚡ 5分临时接码'));
      expect((tempDial[0] as Map)['style'], equals('primary'));
      expect('${(tempDial[1] as Map)['text']}', equals('📌 持久切卡'));
      expect((tempDial[1] as Map).containsKey('style'), isFalse);

      // Active card #1 gets dedicated full-width Emerald Green Hero Row (`🟢 #1 ... · 驻网中 ▸ 管理` + `style: 'success'`); standby cards sit in 2-col wide matrix below
      final tempHeroRow = (tempRows[1] as List).cast<Map>();
      expect(tempHeroRow.length, equals(1));
      expect('${tempHeroRow[0]['text']}', startsWith('🟢 #1 '));
      expect('${tempHeroRow[0]['text']}', contains('驻网中 ▸ 管理'));
      expect(tempHeroRow[0]['style'], equals('success'));
      final tempStandbyRow = (tempRows[2] as List).cast<Map>();
      expect(tempStandbyRow.length, lessThanOrEqualTo(2));
      expect(tempStandbyRow[0].containsKey('style'), isFalse);
      expect('${tempStandbyRow[0]['text']}', contains('#2 '));

      // Bottom 4-domain nav bar highlights active domain (`✅ 矩阵` with `style: 'primary'`) in concise 2-char mobile-safe pills
      final bottomNav = (tempRows.last as List).cast<Map>();
      expect(bottomNav.length, equals(4));
      expect('${bottomNav[0]['text']}', equals('✅ 矩阵'));
      expect(bottomNav[0]['style'], equals('primary'));
      expect('${bottomNav[1]['text']}', equals('🛰️ 联动'));
      expect((bottomNav[1]).containsKey('style'), isFalse);
      expect('${bottomNav[2]['text']}', equals('💬 接码'));
      expect('${bottomNav[3]['text']}', equals('🛡️ 保号'));

      // Verify HTTP 400 fallback helper strips `style` cleanly while keeping buttons intact
      final strippedPayload = RemoteGatewayService.stripTelegramButtonStyles(listTemp);
      expect(strippedPayload, isNotNull);
      final strippedBtns = ((strippedPayload!['reply_markup'] as Map)['inline_keyboard'] as List)
          .expand((r) => r as List)
          .cast<Map>();
      expect(strippedBtns.any((b) => b.containsKey('style')), isFalse);
      expect(strippedBtns.any((b) => b['callback_data'] == 'list_mode:temp'), isTrue);

      // Flip to persistent mode and verify solid blue `style: 'primary'` + `✅ 📌 持久切卡` moves to persistent button + standby grid flips
      final listPerm = await tapBtn('list_mode:perm');
      expect('${listPerm['text']}', contains('📌 <b>点卡模式：</b><code>✅ 持久切卡</code>'));
      final permRows = (listPerm['reply_markup'] as Map)['inline_keyboard'] as List;
      final permDial = permRows.first as List;
      expect('${(permDial[0] as Map)['text']}', equals('⚡ 5分临时接码'));
      expect((permDial[0] as Map).containsKey('style'), isFalse);
      expect('${(permDial[1] as Map)['text']}', equals('✅ 📌 持久切卡'));
      expect((permDial[1] as Map)['style'], equals('primary'));
      final permStandby = (permRows[2] as List).cast<Map>();
      expect('${permStandby[0]['text']}', contains('📌 #2 '));
      expect('${permStandby[0]['callback_data']}', equals('use:2'));

      // Flip back to temp mode
      final listTempAgain = await tapBtn('list_mode:temp');
      final tempStandbyAgain = (((listTempAgain['reply_markup'] as Map)['inline_keyboard'] as List)[2] as List).cast<Map>();
      expect('${tempStandbyAgain[0]['text']}', contains('#2 '));
      expect('${tempStandbyAgain[0]['text']}', isNot(contains('📌')));
      expect('${tempStandbyAgain[0]['callback_data']}', equals('use_temp:2'));

      // 2. Crawl every primary & secondary panel across all 4 domains and verify:
      //    - zero exposed sensitive/destructive buttons (`del:*`, `cmd:download_test`)
      //    - every button schema & callback handler resolves cleanly
      final panels = <Map<String, Object?>>[
        await sendCmd('/menu'),
        listTempAgain,
        listPerm,
        await tapBtn('card_panel:1'),
        await tapBtn('card_panel:2'),
        await tapBtn('ren_hint:2'),
        await sendCmd('/status'),
        await sendCmd('/keepalive'),
        await tapBtn('ka_panel:2'),
        await sendCmd('/readers'),
        await sendCmd('/guard'),
        await sendCmd('/proxy'),
        await sendCmd('/location'),
        await sendCmd('/tunnel'),
        await sendCmd('/sms_recent'),
        await sendCmd('/ledger'),
        await sendCmd('/vault'),
        await sendCmd('/bindings'),
        await sendCmd('/vowifi'),
        await sendCmd('/download'),
      ];

      int mobileButtonUnits(String label) {
        final runes = label.trim().runes.toList(growable: false);
        var units = 0;
        for (var i = 0; i < runes.length; i++) {
          final cp = runes[i];
          if (cp == 0xFE0F || cp == 0x200D) continue;
          if (cp >= 0x1F1E6 && cp <= 0x1F1FF) {
            if (i + 1 < runes.length &&
                runes[i + 1] >= 0x1F1E6 &&
                runes[i + 1] <= 0x1F1FF) {
              i++;
            }
            units += 2;
            continue;
          }
          units += (cp > 0x2E7F || (cp >= 0x1100 && cp <= 0x11FF) || cp >= 0x2300) ? 2 : 1;
        }
        return units;
      }

      final allCallbacks = <String>{};
      for (final p in panels) {
        final pText = '${p['text'] ?? ''}';
        for (final bannedGlyph in const ['◈', '▲', '▪', '█']) {
          expect(
            pText.contains(bannedGlyph),
            isFalse,
            reason: 'Found legacy monochrome/black-block glyph "$bannedGlyph" in panel:\n$pText',
          );
        }
        // Every <blockquote expandable> first summary line must fit <= 18 CN chars (<= 36 units)
        for (final m in RegExp(r'<blockquote expandable>([^\n<]+|<[^/][^>]*>)+').allMatches(pText)) {
          final firstLinePlain = m
              .group(0)!
              .replaceFirst('<blockquote expandable>', '')
              .split('\n')
              .first
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .trim();
          if (firstLinePlain.isNotEmpty) {
            expect(
              mobileButtonUnits(firstLinePlain),
              lessThanOrEqualTo(36),
              reason: 'Expandable header "$firstLinePlain" exceeds 18-CN-char mobile chevron budget',
            );
          }
        }
        final markup = p['reply_markup'] as Map<String, Object?>?;
        expect(markup, isNotNull);
        final rows = markup!['inline_keyboard'] as List;
        expect(rows, isNotEmpty);
        for (final row in rows) {
          final rowList = row as List;
          for (final rawBtn in rowList) {
            final btn = rawBtn as Map;
            final btnText = '${btn['text'] ?? ''}'.trim();
            expect(btnText, isNotEmpty);
            final units = mobileButtonUnits(btnText);
            final cbData = '${btn['callback_data'] ?? ''}';
            if (rowList.length == 4) {
              expect(
                units,
                lessThanOrEqualTo(7),
                reason: '4-column button "$btnText" ($units units) will truncate on mobile Telegram',
              );
              expect(btnText.contains(RegExp(r'[\[\]【】]')), isFalse);
            } else if (rowList.length == 3) {
              final hasBadge = btn.containsKey('web_app') || btn.containsKey('copy_text');
              final isDenseCardGrid =
                  cbData.startsWith('use:') ||
                  cbData.startsWith('use_temp:') ||
                  cbData.startsWith('ka_panel:');
              expect(
                units,
                lessThanOrEqualTo(hasBadge ? 10 : (isDenseCardGrid ? 11 : 12)),
                reason: '3-column button "$btnText" ($units units, badge=$hasBadge) will truncate on mobile Telegram',
              );
            } else if (rowList.length == 2) {
              final isMatrixBtn =
                  cbData.startsWith('use:') ||
                  cbData.startsWith('use_temp:') ||
                  cbData.startsWith('ka_panel:') ||
                  cbData.startsWith('pgrp:') ||
                  cbData.startsWith('pnode:');
              if (isMatrixBtn) {
                expect(
                  units,
                  lessThanOrEqualTo(14),
                  reason: '2-column matrix button "$btnText" ($units units) exceeds 14-unit budget',
                );
                expect(btnText.contains(RegExp(r'[\[\]【】]')), isFalse);
              }
            }
            if (btn.containsKey('style')) {
              expect(
                const {'primary', 'success', 'danger'}.contains(btn['style']),
                isTrue,
                reason: 'Invalid button style on $btn',
              );
            }
            if (btn.containsKey('callback_data')) {
              final cb = '${btn['callback_data']}';
              expect(cb.length, lessThanOrEqualTo(64));
              // Exposed keyboards must NEVER include one-tap test card write or card delete
              expect(cb.startsWith('del:'), isFalse, reason: 'Exposed delete button $cb');
              expect(cb, isNot(equals('cmd:download_test')), reason: 'Exposed test-card write button');
              allCallbacks.add(cb);
            } else if (btn.containsKey('web_app')) {
              final url = '${(btn['web_app'] as Map)['url']}';
              expect(url, startsWith('https://'));
              expect(url, isNot(contains('/api/push')));
            } else if (btn.containsKey('copy_text')) {
              expect('${(btn['copy_text'] as Map)['text']}', isNotEmpty);
            } else {
              fail('Unknown Telegram button shape: $btn');
            }
          }
        }
      }

      // Single-card panel includes native copy_text button for full ICCID
      final cp2Btns = (((await tapBtn('card_panel:2'))['reply_markup'] as Map)['inline_keyboard'] as List)
          .expand((r) => r as List)
          .cast<Map>();
      expect(
        cp2Btns.any(
          (b) =>
              b['copy_text'] is Map &&
              (b['copy_text'] as Map)['text'] == '8901000000000000002' &&
              b['style'] == 'primary',
        ),
        isTrue,
      );

      // Recent SMS panel extracts OTP and renders native emerald-green copy_text button
      final recentSms = await sendCmd('/sms_recent');
      expect('${recentSms['text']}', contains('482910'));
      final smsBtns = ((recentSms['reply_markup'] as Map)['inline_keyboard'] as List)
          .expand((r) => r as List)
          .cast<Map>();
      expect(
        smsBtns.any(
          (b) =>
              b['copy_text'] is Map &&
              (b['copy_text'] as Map)['text'] == '482910' &&
              b['style'] == 'success',
        ),
        isTrue,
      );

      // Exercise every non-connecting navigation/toggle callback discovered across all panels
      for (final cb in allCallbacks) {
        if (cb == 'cmd:vowifi_on') {
          continue;
        }
        await tapBtn(cb);
      }

      // Verify /keepalive selected cycle native emerald green + checkmark highlight (`✅ 180天` + `style: 'success'`)
      await tapBtn('ka_set:2:180');
      final ka180 = await tapBtn('ka_panel:2');
      final kaRow0 = (((ka180['reply_markup'] as Map)['inline_keyboard'] as List).first as List).cast<Map>();
      expect('${kaRow0[0]['text']}', equals('⏱️ 90天'));
      expect(kaRow0[0].containsKey('style'), isFalse);
      expect('${kaRow0[1]['text']}', equals('✅ 180天'));
      expect(kaRow0[1]['style'], equals('success'));
      expect('${kaRow0[2]['text']}', equals('⏱️ 360天'));
      expect(kaRow0[2].containsKey('style'), isFalse);
    });

    test('standby power policy subscribes to networkUpdates only while waiting_for_service and unsubscribes once ready', () async {
      // Idle standby must keep zero SignalStrengthsListener subscriptions open.
      expect(mockProfiles.hasNetworkListeners, isFalse);
      expect(service.hasActiveTemporarySession.value, isFalse);

      await service.switchProfile(
        '8901000000000000002',
        duration: const Duration(minutes: 5),
      );
      expect(mockProfiles.hasNetworkListeners, isTrue);
      expect(service.hasActiveTemporarySession.value, isTrue);

      mockProfiles.emitNetwork(
        const NetworkStatusUpdate(
          error: null,
          subscriptions: [
            NetworkStatusSubscription(
              subscriptionId: 2,
              slotIndex: 1,
              displayName: 'Roaming SIM',
              carrierName: 'Vodafone UK',
              serviceState: 0,
              roaming: true,
              signalDbm: -81,
              signalLevel: 3,
              error: null,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final readyStatus = await service.status();
      expect((readyStatus['session'] as Map)['state'], 'ready');
      // Listener must detach immediately after baseband registration completes.
      expect(mockProfiles.hasNetworkListeners, isFalse);
      expect(service.hasActiveTemporarySession.value, isTrue);

      await service.revertProfile();
      expect(mockProfiles.hasNetworkListeners, isFalse);
      expect(service.hasActiveTemporarySession.value, isFalse);
    });

    test('telegramRetryDelayForAttempt applies bounded exponential backoff on offline errors', () {
      expect(
        RemoteGatewayService.telegramRetryDelayForAttempt(1),
        const Duration(seconds: 3),
      );
      expect(
        RemoteGatewayService.telegramRetryDelayForAttempt(2),
        const Duration(seconds: 6),
      );
      expect(
        RemoteGatewayService.telegramRetryDelayForAttempt(3),
        const Duration(seconds: 12),
      );
      expect(
        RemoteGatewayService.telegramRetryDelayForAttempt(4),
        const Duration(seconds: 25),
      );
      expect(
        RemoteGatewayService.telegramRetryDelayForAttempt(5),
        const Duration(seconds: 45),
      );
      expect(
        RemoteGatewayService.telegramRetryDelayForAttempt(99),
        const Duration(seconds: 45),
      );
    });
  });

  group('Headless daily keep-alive expiry alert & multi-turn interactive USSD', () {
    int mobileButtonUnits(String label) {
      final runes = label.trim().runes.toList(growable: false);
      var units = 0;
      for (var i = 0; i < runes.length; i++) {
        final cp = runes[i];
        if (cp == 0xFE0F || cp == 0x200D) continue;
        if (cp >= 0x1F1E6 && cp <= 0x1F1FF) {
          if (i + 1 < runes.length &&
              runes[i + 1] >= 0x1F1E6 &&
              runes[i + 1] <= 0x1F1FF) {
            i++;
          }
          units += 2;
          continue;
        }
        units +=
            (cp > 0x2E7F || (cp >= 0x1100 && cp <= 0x11FF) || cp >= 0x2300)
                ? 2
                : 1;
      }
      return units;
    }

    test(
      'headless ledger expiry alert pushes V5 message with bound accounts once per calendar day',
      () async {
        SharedPreferences.setMockInitialValues({});
        final profiles = MockProfileControl(profiles: const []);
        final service = RemoteGatewayService(
          smsRelay: const FakeSmsRelay(),
          profiles: profiles,
          listenPort: 0,
        );
        await service.start();
        addTearDown(() => service.stop());

        final refDay1 = DateTime(2026, 12, 27, 10, 0);
        final ledgers = <ProfileLedgerEntry>[
          ProfileLedgerEntry(
            iccid: '89441000400316802273',
            displayLabel: 'VOXI UK 主力',
            nextExpiryMs: DateTime(2026, 12, 25).millisecondsSinceEpoch,
            updatedAtMs: refDay1.millisecondsSinceEpoch,
          ),
          ProfileLedgerEntry(
            iccid: '8985200000000000008',
            displayLabel: 'ClubSIM 港卡',
            nextExpiryMs: DateTime(2026, 12, 31).millisecondsSinceEpoch,
            updatedAtMs: refDay1.millisecondsSinceEpoch,
          ),
          ProfileLedgerEntry(
            iccid: '8901260000000000099',
            displayLabel: 'T-Mobile 远期卡',
            nextExpiryMs: DateTime(2027, 6, 1).millisecondsSinceEpoch,
            updatedAtMs: refDay1.millisecondsSinceEpoch,
          ),
        ];
        final bindings = <BoundServiceEntry>[
          BoundServiceEntry(
            iccid: '89441000400316802273F',
            serviceName: 'HSBC UK',
            createdAtMs: 1,
            updatedAtMs: 1,
          ),
          BoundServiceEntry(
            iccid: '89441000400316802273',
            serviceName: 'Telegram',
            createdAtMs: 1,
            updatedAtMs: 1,
          ),
        ];

        final sentPayloads = <Map<String, Object?>>[];
        final sentFirst = await service.checkLedgerExpiryAlertsForTesting(
          ledgersOverride: ledgers,
          bindingsOverride: bindings,
          now: refDay1,
          onSendPayload: (payload) async => sentPayloads.add(payload),
        );
        expect(sentFirst, isTrue);
        expect(sentPayloads, hasLength(1));

        final text = '${sentPayloads.single['text']}';
        expect(text, contains('保号到期预警'));
        expect(text, contains('VOXI UK 主力'));
        expect(text, contains('逾期 2d'));
        expect(text, contains('HSBC UK'));
        expect(text, contains('Telegram'));
        expect(text, contains('ClubSIM 港卡'));
        expect(text, contains('剩 4d'));
        expect(text, isNot(contains('T-Mobile 远期卡')));
        for (final banned in const ['◈', '▲', '▪', '█']) {
          expect(text.contains(banned), isFalse);
        }

        final rows =
            (sentPayloads.single['reply_markup'] as Map)['inline_keyboard']
                as List;
        for (final row in rows) {
          final rowList = row as List;
          for (final btn in rowList.cast<Map>()) {
            final u = mobileButtonUnits('${btn['text']}');
            if (rowList.length == 4) expect(u, lessThanOrEqualTo(7));
            if (rowList.length == 3) expect(u, lessThanOrEqualTo(12));
          }
        }

        // Same calendar day: deduplicated (zero spam)
        final sentSameDay = await service.checkLedgerExpiryAlertsForTesting(
          ledgersOverride: ledgers,
          bindingsOverride: bindings,
          now: DateTime(2026, 12, 27, 22, 30),
          onSendPayload: (payload) async => sentPayloads.add(payload),
        );
        expect(sentSameDay, isFalse);
        expect(sentPayloads, hasLength(1));

        // Next calendar day: sends once again
        final sentNextDay = await service.checkLedgerExpiryAlertsForTesting(
          ledgersOverride: ledgers,
          bindingsOverride: bindings,
          now: DateTime(2026, 12, 28, 9, 0),
          onSendPayload: (payload) async => sentPayloads.add(payload),
        );
        expect(sentNextDay, isTrue);
        expect(sentPayloads, hasLength(2));
      },
    );

    test(
      'supports /ussd alias, multi-turn interactive USSD menu buttons, text reply, and clean cancelUssd',
      () async {
        SharedPreferences.setMockInitialValues({});
        const allowedChat = '10000001';
        final profiles = MockProfileControl(profiles: const []);
        final sentCodes = <String>[];
        final continuedCalls = <(String, String)>[];
        final cancelledSessions = <String>[];

        final service = RemoteGatewayService(
          smsRelay: const FakeSmsRelay(),
          profiles: profiles,
          listenPort: 0,
          voWifiUssdBackendOverride: (
            isRegistered: () => true,
            sendUssd: (code) async {
              sentCodes.add(code);
              if (code == '*111#') {
                return <String, dynamic>{
                  'text': '1. Check Balance\n2. ⭐⚡国际漫游流量包\n3. Free 🇬🇧 Pack',
                  'ended': false,
                  'session_id': 'sid_menu_1',
                };
              }
              return <String, dynamic>{
                'text': 'MSISDN: +447700900123',
                'ended': true,
              };
            },
            continueUssd: (sessionId, reply) async {
              continuedCalls.add((sessionId, reply));
              if (reply == '1') {
                return <String, dynamic>{
                  'text': 'Balance: GBP 15.00\n0. Back',
                  'ended': false,
                  'session_id': sessionId,
                };
              }
              return <String, dynamic>{
                'text': 'Thank you!',
                'ended': true,
              };
            },
            cancelUssd: (sessionId) async {
              cancelledSessions.add(sessionId);
            },
          ),
        );
        await service.start();
        addTearDown(() => service.stop());

        Future<Map<String, Object?>> sendText(int id, String text) async {
          final res = await service.handleTelegramUpdateForTesting({
            'update_id': id,
            'message': {
              'message_id': id,
              'chat': {'id': int.parse(allowedChat), 'type': 'private'},
              'from': {'id': int.parse(allowedChat), 'is_bot': false},
              'text': text,
            },
          }, allowedChat);
          return res!;
        }

        Future<Map<String, Object?>> tapCallback(int id, String data) async {
          final res = await service.handleTelegramUpdateForTesting({
            'update_id': id,
            'callback_query': {
              'id': 'cb_$id',
              'from': {'id': int.parse(allowedChat), 'is_bot': false},
              'message': {
                'message_id': 900,
                'chat': {'id': int.parse(allowedChat), 'type': 'private'},
                'text': 'SimPilot USSD',
              },
              'data': data,
            },
          }, allowedChat);
          return res!;
        }

        // 1. Single-shot USSD via /ussd alias
        final single = await sendText(1, '/ussd *#100#');
        expect('${single['text']}', contains('+447700900123'));
        expect(sentCodes, ['*#100#']);

        // 2. Interactive USSD menu (*111#) renders mobile-budget-compliant buttons
        final menu = await sendText(2, '/ussd *111#');
        expect('${menu['text']}', contains('USSD 交互菜单'));
        expect('${menu['text']}', contains('1. Check Balance'));
        final rows =
            ((menu['reply_markup'] as Map)['inline_keyboard'] as List)
                .cast<List>();
        expect(rows, hasLength(3));
        String? button1Cb;
        String? button1Text;
        for (final row in rows) {
          expect(row.length, 3);
          for (final btn in row.cast<Map>()) {
            expect(mobileButtonUnits('${btn['text']}'), lessThanOrEqualTo(12));
            final cb = '${btn['callback_data']}';
            if (cb.endsWith(':1')) {
              button1Cb = cb;
              button1Text = '${btn['text']}';
            }
          }
        }
        expect(button1Cb, isNotNull);
        expect(button1Text, contains('Balance'));
        for (final row in rows) {
          for (final btn in row.cast<Map>()) {
            // Must never split a regional-indicator flag pair into a lone half-flag
            expect('${btn['text']}'.contains('🇬…'), isFalse);
          }
        }

        // 3. Tap button 1 -> continues session sid_menu_1 and returns next sub-menu
        final subMenu = await tapCallback(3, button1Cb!);
        expect(continuedCalls, [('sid_menu_1', '1')]);
        expect('${subMenu['text']}', contains('GBP 15.00'));

        // 4. Starting a brand-new *#100# query while sid_menu_1 is still open
        //    cleanly cancels sid_menu_1 via SIP BYE before sending the new USSD!
        final nextSingle = await sendText(4, '/ussd *#100#');
        expect(cancelledSessions, ['sid_menu_1']);
        expect('${nextSingle['text']}', contains('+447700900123'));
      },
    );

    test(
      'local temporary switch isolates manual switch by readerId and gateway test suites enforce explicit listenPort: 0',
      () async {
        SharedPreferences.setMockInitialValues({});
        final relay = _TrackingCancelRelay();
        final mockProfiles = MockProfileControl(
          profiles: [
            const RemoteProfileEntry(
              iccid: '8901000000000000001',
              rawIccid: '8901000000000000001',
              alias: 'Home Primary',
              enabled: true,
            ),
            const RemoteProfileEntry(
              iccid: '8901000000000000002',
              rawIccid: '8901000000000000002',
              alias: 'Temp OTP UK',
              enabled: false,
            ),
          ],
        );
        final service = RemoteGatewayService(
          smsRelay: relay,
          profiles: mockProfiles,
          listenPort: 0,
        );
        addTearDown(() async {
          await service.stop();
          await mockProfiles.dispose();
        });

        await service.startLocalTemporarySwitch('8901000000000000002');
        expect(service.hasActiveTemporarySession.value, isTrue);
        expect(relay.scheduleRevertCalls, 1);

        // Manual switch on an unrelated reader ('ble:ESTK') must NOT cancel reader_0's active temporary session!
        await service.cancelTemporarySessionForManualSwitch(
          enabledIccid: '8999900000000000099',
          enabledAlias: 'External BLE SIM',
          readerId: 'ble:ESTK',
          chipSelector: null,
        );
        expect(service.hasActiveTemporarySession.value, isTrue);
        expect(relay.cancelRevertCalls, 0);

        // Manual switch on the same reader ('reader_0') cancels the temporary session and triggers native revert alarm cancellation.
        await service.cancelTemporarySessionForManualSwitch(
          enabledIccid: '8901000000000000002',
          enabledAlias: 'Temp OTP UK',
          readerId: 'reader_0',
          chipSelector: null,
        );
        expect(service.hasActiveTemporarySession.value, isFalse);
        expect(relay.cancelRevertCalls, 1);

        // Architectural port-isolation guard: all RemoteGatewayService instantiations in gateway test suites must pass listenPort: 0
        for (final path in [
          'test/services/remote_gateway_service_test.dart',
          'test/services/estk_max_telegram_switch_test.dart',
        ]) {
          final src = File(path).readAsStringSync();
          for (final m in RegExp(r'\bRemoteGatewayService\s*\(').allMatches(src)) {
            final openIdx = m.end - 1;
            var depth = 0;
            var closeIdx = openIdx;
            for (var i = openIdx; i < src.length; i++) {
              final ch = src[i];
              if (ch == '(') {
                depth++;
              } else if (ch == ')') {
                depth--;
                if (depth == 0) {
                  closeIdx = i;
                  break;
                }
              }
            }
            final argsSlice = src.substring(openIdx + 1, closeIdx);
            expect(
              argsSlice,
              contains('listenPort:'),
              reason: '$path contains a RemoteGatewayService constructor call without explicit listenPort: 0',
            );
          }
        }
      },
    );

    test(
      'calibrates regional-indicator flag button widths (🇬🇧 #2 VOXI UK untruncated) and enforces <=52 visible units per line on /list and /keepalive',
      () async {
        SharedPreferences.setMockInitialValues({});
        const allowedChat = '10000001';
        final mockProfiles = MockProfileControl(
          profiles: [
            const RemoteProfileEntry(
              iccid: '8944100000000000001',
              rawIccid: '8944100000000000001',
              alias: 'VOXI UK 漫游主力接码保号超长名称卡',
              enabled: true,
            ),
            const RemoteProfileEntry(
              iccid: '8944100000000000002',
              rawIccid: '8944100000000000002',
              alias: 'VOXI UK',
              enabled: false,
            ),
          ],
        );
        final service = RemoteGatewayService(
          smsRelay: const FakeSmsRelay(),
          profiles: mockProfiles,
          listenPort: 0,
        );
        await service.start();
        await service.setDefaultProfile();
        addTearDown(() async {
          await service.stop();
          await mockProfiles.dispose();
        });

        Future<Map<String, Object?>> sendText(int id, String text) async {
          final res = await service.handleTelegramUpdateForTesting({
            'update_id': id,
            'message': {
              'message_id': id,
              'chat': {'id': int.parse(allowedChat), 'type': 'private'},
              'from': {'id': int.parse(allowedChat), 'is_bot': false},
              'text': text,
            },
          }, allowedChat);
          return res!;
        }

        int visibleDisplayUnits(String raw) {
          final runes = raw.runes.toList(growable: false);
          var units = 0;
          for (var i = 0; i < runes.length; i++) {
            final cp = runes[i];
            if (cp == 0xFE0F || cp == 0x200D) continue;
            if (cp >= 0x1F1E6 && cp <= 0x1F1FF) {
              if (i + 1 < runes.length &&
                  runes[i + 1] >= 0x1F1E6 &&
                  runes[i + 1] <= 0x1F1FF) {
                i++;
              }
              units += 2;
              continue;
            }
            units +=
                (cp > 0x2E7F || (cp >= 0x1100 && cp <= 0x11FF) || cp >= 0x2300)
                ? 2
                : 1;
          }
          return units;
        }

        // Enable keep-alive 180d on Card 1 so both /list and /keepalive carry full badges
        await sendText(1, '/keepalive 1 180');

        final listReply = await sendText(2, '/list');
        final listRows =
            ((listReply['reply_markup'] as Map)['inline_keyboard'] as List)
                .cast<List>();
        final standbyBtn = listRows
            .expand((r) => r.cast<Map>())
            .firstWhere((b) => b['callback_data'] == 'use_temp:2');
        expect(
          standbyBtn['text'],
          equals('🇬🇧 #2 VOXI UK'),
          reason:
              'Regional-indicator pair 🇬🇧 is 2 visual units (not 4), so "🇬🇧 #2 VOXI UK" (13 units <= 14) must not truncate to "VOXI …"',
        );

        for (final entry in [
          ('/list', '${listReply['text']}'),
          ('/keepalive', '${(await sendText(3, '/keepalive'))['text']}'),
        ]) {
          final plain = entry.$2
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>')
              .replaceAll('&amp;', '&');
          for (final line in plain.split('\n')) {
            final trimmedRight = line.trimRight();
            if (trimmedRight.trim().isEmpty) continue;
            // Skip pure 32-digit EID line inside expandable blockquote
            if (RegExp(r'^\d{20,36}$').hasMatch(trimmedRight.trim())) continue;
            expect(
              visibleDisplayUnits(trimmedRight),
              lessThanOrEqualTo(52),
              reason:
                  '${entry.$1} line "$trimmedRight" (${visibleDisplayUnits(trimmedRight)} units) exceeds 52-unit mobile Telegram bubble width',
            );
          }
        }
      },
    );

    test(
      'cold-boot expired temporary session keeps FGS alive until OMAPI revert finishes, stops FGS on terminal retry exhaustion, and stops FGS on PhysicalSimSlotService revert',
      () async {
        // 1. Seed a real persisted temporary switch via startLocalTemporarySwitch, then backdate its deadline
        //    to simulate an expired Doze wakeup while both :8787 and SMS relay are disabled.
        SharedPreferences.setMockInitialValues({});
        final seedProfiles = MockProfileControl(
          profiles: [
            const RemoteProfileEntry(
              iccid: '8901000000000000001',
              rawIccid: '8901000000000000001',
              alias: 'Home Primary',
              enabled: true,
            ),
            const RemoteProfileEntry(
              iccid: '8901000000000000002',
              rawIccid: '8901000000000000002',
              alias: 'Temp OTP UK',
              enabled: false,
            ),
          ],
        );
        final seedService = RemoteGatewayService(
          smsRelay: _TrackingCancelRelay(),
          profiles: seedProfiles,
          listenPort: 0,
        );
        await seedService.startLocalTemporarySwitch('8901000000000000002');
        final prefs = await SharedPreferences.getInstance();
        final rawPersisted = jsonDecode(
          prefs.getString('remote_gateway.session.v1')!,
        ) as Map<String, dynamic>;
        rawPersisted['deadlineEpochMillis'] =
            DateTime.now().millisecondsSinceEpoch - 5000;
        final expiredSessionJson = jsonEncode(rawPersisted);
        await seedService.stop();
        await seedProfiles.dispose();

        SharedPreferences.setMockInitialValues({
          'remote_gateway.session.v1': expiredSessionJson,
        });

        final relay1 = _TrackingCancelRelay();
        int? cancelCallsAtEnableMoment;
        final profiles1 = MockProfileControl(
          profiles: [
            const RemoteProfileEntry(
              iccid: '8901000000000000001',
              rawIccid: '8901000000000000001',
              alias: 'Home Primary',
              enabled: false,
            ),
            const RemoteProfileEntry(
              iccid: '8901000000000000002',
              rawIccid: '8901000000000000002',
              alias: 'Temp OTP UK',
              enabled: true,
            ),
          ],
        )..onEnableProfile = (_) {
          cancelCallsAtEnableMoment = relay1.cancelRevertCalls;
        };

        final svc1 = RemoteGatewayService(
          smsRelay: relay1,
          profiles: profiles1,
          listenPort: 0,
          autoRevertRetryBackoffs: const [],
        );
        addTearDown(() async {
          await svc1.stop();
          await profiles1.dispose();
        });

        await svc1.resumeIfEnabled();
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(
          cancelCallsAtEnableMoment,
          equals(0),
          reason:
              'cancelGatewayRevert (which tears down FGS & wake lock) MUST NOT fire before OMAPI enableProfile runs',
        );
        expect(
          relay1.cancelRevertCalls,
          equals(1),
          reason: 'cancelGatewayRevert must fire once after OMAPI revert completes',
        );

        // 2. Terminal retry exhaustion must still cancel the alarm/idle FGS instead of leaking it.
        SharedPreferences.setMockInitialValues({
          'remote_gateway.session.v1': expiredSessionJson,
        });
        final relay2 = _TrackingCancelRelay();
        final profiles2 = MockProfileControl(
          profiles: [
            const RemoteProfileEntry(
              iccid: '8901000000000000001',
              rawIccid: '8901000000000000001',
              alias: 'Home Primary',
              enabled: false,
            ),
            const RemoteProfileEntry(
              iccid: '8901000000000000002',
              rawIccid: '8901000000000000002',
              alias: 'Temp OTP UK',
              enabled: true,
            ),
          ],
        )..alwaysFailEnable = true;

        final svc2 = RemoteGatewayService(
          smsRelay: relay2,
          profiles: profiles2,
          listenPort: 0,
          autoRevertRetryBackoffs: const [],
        );
        addTearDown(() async {
          profiles2.alwaysFailEnable = false;
          await svc2.stop();
          await profiles2.dispose();
        });

        await svc2.resumeIfEnabled();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(
          relay2.cancelRevertCalls,
          equals(1),
          reason:
              'Terminal auto-revert give-up must call cancelGatewayRevert so idle RemoteGatewayForegroundService does not leak',
        );

        // 3. PhysicalSimSlotService temporary session completion must also trigger idle FGS cleanup AFTER setSlotEnabled.
        var nativeCancelRevertCalls = 0;
        int? cancelCallsAtPhysicalDisableMoment;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('ee.nekoko.sms_relay'),
              (call) async {
                if (call.method == 'cancelGatewayRevert') {
                  nativeCancelRevertCalls++;
                }
                return null;
              },
            );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('ee.nekoko.sms_relay'),
                null,
              );
        });

        SharedPreferences.setMockInitialValues({
          'physical_sim_temp_session_v1': jsonEncode({
            'slotIndex': 1,
            'startedAtMs': DateTime.now().millisecondsSinceEpoch - 310000,
            'expiresAtMs': DateTime.now().millisecondsSinceEpoch - 10000,
            'wasEnabledBefore': false,
          }),
        });
        final phys = PhysicalSimSlotService(
          isAndroidOverride: true,
          invoker: (method, [args]) async {
            if (method == 'setSlotEnabled') {
              cancelCallsAtPhysicalDisableMoment = nativeCancelRevertCalls;
              return <String, dynamic>{'ok': true};
            }
            return <String, dynamic>{'supported': true, 'slots': const []};
          },
        );
        addTearDown(phys.dispose);
        await phys.ensureInitialized();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(cancelCallsAtPhysicalDisableMoment, equals(0));
        expect(
          nativeCancelRevertCalls,
          equals(1),
          reason:
              'PhysicalSimSlotService temp revert must stop idle RemoteGatewayForegroundService via cancelGatewayRevert after slot power-off',
        );
      },
    );

    test(
      'Telegram command hitting ReaderBusyException surfaces actionable busy prompt instead of control_error',
      () async {
        SharedPreferences.setMockInitialValues({});
        final busyProfiles = MockProfileControl(
          profiles: const [
            RemoteProfileEntry(
              iccid: '8901000000000000001',
              rawIccid: '8901000000000000001',
              alias: 'Default eSIM (+86)',
              enabled: true,
            ),
            RemoteProfileEntry(
              iccid: '8901000000000000002',
              rawIccid: '8901000000000000002',
              alias: 'Roaming Card (+44)',
              enabled: false,
            ),
          ],
        )..failRenameWithReaderBusy = true;
        final svc = RemoteGatewayService(
          smsRelay: const FakeSmsRelay(),
          profiles: busyProfiles,
          listenPort: 0,
        );
        await svc.start();
        addTearDown(() async {
          await svc.stop();
          await busyProfiles.dispose();
        });

        int unitsOf(String label) {
          final runes = label.trim().runes.toList(growable: false);
          var units = 0;
          for (var i = 0; i < runes.length; i++) {
            final cp = runes[i];
            if (cp == 0xFE0F || cp == 0x200D) continue;
            if (cp >= 0x1F1E6 && cp <= 0x1F1FF) {
              if (i + 1 < runes.length &&
                  runes[i + 1] >= 0x1F1E6 &&
                  runes[i + 1] <= 0x1F1FF) {
                i++;
              }
              units += 2;
              continue;
            }
            units += cp <= 0x7F ? 1 : 2;
          }
          return units;
        }

        final payload = await svc.handleTelegramUpdateForTesting({
          'update_id': 9901,
          'message': {
            'message_id': 881,
            'chat': {'id': 10000001, 'type': 'private'},
            'from': {'id': 10000001, 'is_bot': false},
            'text': '/rename 2 新英国卡',
          },
        }, '10000001');

        expect(payload, isNotNull);
        final text = '${payload!['text'] ?? ''}';
        expect(text, isNot(contains('control_error')));
        expect(text, contains('BUSY'));
        final markup = payload['reply_markup'] as Map<String, Object?>?;
        expect(markup, isNotNull);
        final rows = markup!['inline_keyboard'] as List;
        expect(rows, isNotEmpty);
        final allCallbacks = <String>[];
        for (final row in rows) {
          final rowList = row as List;
          for (final rawBtn in rowList) {
            final btn = rawBtn as Map;
            final btnText = '${btn['text'] ?? ''}';
            allCallbacks.add('${btn['callback_data'] ?? ''}');
            if (rowList.length == 4) {
              expect(unitsOf(btnText), lessThanOrEqualTo(7));
            } else if (rowList.length == 3) {
              expect(unitsOf(btnText), lessThanOrEqualTo(12));
            } else if (rowList.length == 2) {
              expect(unitsOf(btnText), lessThanOrEqualTo(14));
            }
          }
        }
        expect(allCallbacks, contains('cmd:vowifi_off'));
      },
    );
  });
}

class _TrackingCancelRelay extends FakeSmsRelay {
  int scheduleRevertCalls = 0;
  int cancelRevertCalls = 0;

  @override
  Future<SmsRelayConfiguration> loadConfiguration() async =>
      const SmsRelayConfiguration(
        mode: SmsRelayMode.cfWorker,
        endpoint: null,
        telegramChatId: null,
        cfEndpoint: null,
        cfChannelId: null,
        enabled: false,
        tokenConfigured: false,
        telegramTokenConfigured: false,
        webhookTokenConfigured: false,
        cfTokenConfigured: false,
        lastDeliveryAtMillis: null,
        lastDeliveryError: null,
      );

  @override
  Future<RemoteGatewayConfiguration> loadGatewayConfiguration() async =>
      const RemoteGatewayConfiguration(
        enabled: false,
        apiToken: 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG',
        telegramToken: null,
        telegramChatId: null,
        canScheduleExactAlarms: true,
      );

  @override
  Future<void> scheduleGatewayRevert(DateTime deadline) async {
    scheduleRevertCalls++;
  }

  @override
  Future<void> cancelGatewayRevert() async {
    cancelRevertCalls++;
  }
}

class FakeSmsRelay extends SmsRelayService {
  const FakeSmsRelay() : super();
  @override
  Future<SmsRelayConfiguration> loadConfiguration() async =>
      const SmsRelayConfiguration(
        mode: SmsRelayMode.cfWorker,
        endpoint: 'https://sms-kv.758777.xyz/api/push',
        telegramChatId: '10000001',
        cfEndpoint: 'https://sms-kv.758777.xyz/api/push',
        cfChannelId: 'ch_demo_123456',
        enabled: true,
        tokenConfigured: true,
        telegramTokenConfigured: true,
        webhookTokenConfigured: false,
        cfTokenConfigured: true,
        lastDeliveryAtMillis: 1735000000000,
        lastDeliveryError: null,
      );
  @override
  Future<List<SmsHistoryEntry>> loadHistory() async => const [
    SmsHistoryEntry(
      id: 'sms_1',
      sender: 'Google',
      body: 'Your Google verification code is 482910.',
      otp: '482910',
      slotIndex: 0,
      carrierName: 'VOXI',
      receivedAtMillis: 1735000000000,
      mode: SmsRelayMode.cfWorker,
      delivered: true,
      errorCode: null,
    ),
  ];
  @override
  Future<RemoteGatewayConfiguration> loadGatewayConfiguration() async {
    return const RemoteGatewayConfiguration(
      enabled: true,
      apiToken: 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG',
      telegramToken: null,
      telegramChatId: null,
      canScheduleExactAlarms: false,
    );
  }
  @override
  Future<void> stopGateway() async {}
  @override
  Future<void> scheduleGatewayRevert(DateTime deadline) async {}
  @override
  Future<void> cancelGatewayRevert() async {}
  @override
  Future<int> retryFailedHistory({String? id}) async => 1;
  @override
  Future<DeviceHealthStatus> getDeviceHealth() async => const DeviceHealthStatus(
    batteryPercent: 96,
    charging: true,
    powerSource: 'AC',
    temperatureCelsius: 31.2,
    networkType: 'Wi-Fi',
  );
}

class MockProfileControl implements RemoteProfileControl {
  MockProfileControl({required this.profiles});
  List<RemoteProfileEntry> profiles;
  final List<String> deletedIccids = [];
  final List<String> downloadedCodes = [];
  final StreamController<NetworkStatusUpdate> _networkController =
      StreamController<NetworkStatusUpdate>.broadcast();
  bool get hasNetworkListeners => _networkController.hasListener;
  bool failNextEnable = false;
  bool alwaysFailEnable = false;
  bool failRenameWithReaderBusy = false;
  void Function(String iccid)? onEnableProfile;
  int? slotIndexOverride = 1;
  String currentReaderId = 'reader_0';

  void emitNetwork(NetworkStatusUpdate update) => _networkController.add(update);

  Future<void> dispose() => _networkController.close();

  @override
  String? get selectedReaderId => currentReaderId;
  @override
  int? get networkSlotIndex => slotIndexOverride;

  @override
  Stream<NetworkStatusUpdate> get networkUpdates => _networkController.stream;

  @override
  Future<void> refreshNetworkStatus() async {}

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async => profiles;

  @override
  Future<void> enableProfile(String iccid) async {
    onEnableProfile?.call(iccid);
    if (alwaysFailEnable) {
      throw StateError('enable_failed');
    }
    if (failNextEnable) {
      failNextEnable = false;
      throw StateError('enable_failed');
    }
    profiles = profiles.map((p) => RemoteProfileEntry(
      iccid: p.iccid,
      rawIccid: p.rawIccid,
      alias: p.alias,
      enabled: p.iccid == iccid,
    )).toList();
  }

  @override
  Future<String> downloadProfile(
    String activationCode, {
    String? confirmationCode,
    void Function(String message)? onStatus,
  }) async {
    downloadedCodes.add(activationCode);
    const newIccid = '8900000000000000999';
    profiles.add(const RemoteProfileEntry(
      iccid: newIccid,
      rawIccid: newIccid,
      alias: 'Speedtest Test',
      enabled: false,
    ));
    return newIccid;
  }

  @override
  Future<void> deleteProfile(String iccid) async {
    deletedIccids.add(iccid);
    profiles.removeWhere((p) => p.iccid == iccid);
  }

  @override
  Future<void> purgeSwitchNotifications() async {}

  @override
  Future<RemoteCardResourceInfo> getCardResourceInfo() async =>
      const RemoteCardResourceInfo(
        eid: '89049032000001234567',
        freeNonVolatileMemoryBytes: 284000,
        freeVolatileMemoryBytes: 12000,
      );

  @override
  Future<void> renameProfile(String iccid, String nickname) async {
    if (failRenameWithReaderBusy) throw const ReaderBusyException();
    final idx = profiles.indexWhere((p) => p.iccid == iccid);
    if (idx < 0) throw StateError('profile_not_found');
    final old = profiles[idx];
    profiles[idx] = RemoteProfileEntry(
      iccid: old.iccid,
      rawIccid: old.rawIccid,
      alias: nickname,
      enabled: old.enabled,
    );
  }
  int accelerateCalls = 0;
  @override
  Future<bool> accelerateNetworkSearch() async {
    accelerateCalls++;
    return true;
  }

  // The gateway exposes VoWiFi routes; this mock answers them so the route
  // tests exercise the HTTP layer rather than a null controller.
  VowifiStatus? vowifi = const VowifiStatus(
    available: true,
    subscriptionId: 1,
    enabled: false,
    mode: VowifiCallingMode.wifiOnly,
    roamingEnabled: false,
    roamingMode: VowifiCallingMode.wifiOnly,
  );

  @override
  Future<VowifiStatus?> vowifiStatus() async => vowifi;

  @override
  Future<VowifiStatus?> setVowifiEnabled(bool enabled) async {
    final current = vowifi;
    if (current == null) return null;
    return vowifi = VowifiStatus(
      available: current.available,
      subscriptionId: current.subscriptionId,
      enabled: enabled,
      mode: current.mode,
      roamingEnabled: current.roamingEnabled,
      roamingMode: current.roamingMode,
    );
  }

  @override
  Future<VowifiStatus?> setVowifiMode(VowifiCallingMode mode) async {
    final current = vowifi;
    if (current == null) return null;
    return vowifi = VowifiStatus(
      available: current.available,
      subscriptionId: current.subscriptionId,
      enabled: current.enabled,
      mode: mode,
      roamingEnabled: current.roamingEnabled,
      roamingMode: current.roamingMode,
    );
  }

  @override
  Future<VowifiStatus?> setVowifiRoamingEnabled(bool enabled) async {
    final current = vowifi;
    if (current == null) return null;
    return vowifi = VowifiStatus(
      available: current.available,
      subscriptionId: current.subscriptionId,
      enabled: current.enabled,
      mode: current.mode,
      roamingEnabled: enabled,
      roamingMode: current.roamingMode,
    );
  }

  int reloadCalls = 0;
  @override
  Future<bool> reloadVowifi() async {
    reloadCalls++;
    return true;
  }

  @override
  Future<List<RemoteReaderEntry>> listReaders() async => [
    RemoteReaderEntry(
      id: 'reader_0',
      name: 'SIM 1',
      selected: currentReaderId == 'reader_0',
    ),
    RemoteReaderEntry(
      id: 'omapi:SIM2',
      name: 'SIM 2',
      selected: currentReaderId == 'omapi:SIM2',
    ),
  ];

  @override
  Future<RemoteReaderEntry> selectReader(String selector) async {
    final all = await listReaders();
    final idx = int.tryParse(selector);
    final target = (idx != null && idx >= 1 && idx <= all.length)
        ? all[idx - 1]
        : all.firstWhere(
            (r) =>
                r.id.toLowerCase().contains(selector.toLowerCase()) ||
                r.name.toLowerCase().contains(selector.toLowerCase()),
            orElse: () => throw StateError('reader_not_found'),
          );
    currentReaderId = target.id;
    return RemoteReaderEntry(id: target.id, name: target.name, selected: true);
  }
}

