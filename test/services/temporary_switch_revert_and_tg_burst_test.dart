import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/logic/profile_manager.dart';
import 'package:nlpa2/models/asn1/rsp_definitions.g.dart';
import 'package:nlpa2/services/network_status_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/services/remote_profile_controller.dart';
import 'package:nlpa2/services/sms_relay_service.dart';
import 'package:nlpa2/services/vowifi_platform_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/utils/error_codes.dart';
import 'package:nlpa2/utils/hex_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopRelay extends SmsRelayService {
  const _NoopRelay();

  @override
  Future<SmsRelayConfiguration> loadConfiguration() async =>
      const SmsRelayConfiguration(
        mode: SmsRelayMode.telegram,
        enabled: true,
        endpoint: null,
        telegramChatId: '10000001',
        cfChannelId: null,
        tokenConfigured: true,
        webhookTokenConfigured: false,
        telegramTokenConfigured: true,
        cfTokenConfigured: false,
        lastDeliveryAtMillis: null,
        lastDeliveryError: null,
      );

  @override
  Future<RemoteGatewayConfiguration> loadGatewayConfiguration() async =>
      const RemoteGatewayConfiguration(
        enabled: true,
        apiToken: 'abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG',
        telegramToken: null,
        telegramChatId: null,
        canScheduleExactAlarms: true,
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
        batteryPercent: 88,
        charging: false,
        networkType: 'Wi-Fi',
      );
}

class _SimpleProfileControl implements RemoteProfileControl {
  _SimpleProfileControl(this.profiles);

  List<RemoteProfileEntry> profiles;
  final List<String> enableHistory = <String>[];
  final StreamController<NetworkStatusUpdate> _net =
      StreamController<NetworkStatusUpdate>.broadcast();

  Future<void> dispose() => _net.close();

  @override
  String? get selectedReaderId => 'omapi:SIM1';

  @override
  int? get networkSlotIndex => 0;

  @override
  Stream<NetworkStatusUpdate> get networkUpdates => _net.stream;

  @override
  Future<void> refreshNetworkStatus() async {}

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async => profiles;

  @override
  Future<void> enableProfile(String iccid) async {
    enableHistory.add(iccid);
    profiles = profiles
        .map(
          (p) => RemoteProfileEntry(
            iccid: p.iccid,
            rawIccid: p.rawIccid,
            alias: p.alias,
            enabled: p.iccid == iccid,
          ),
        )
        .toList(growable: false);
  }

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
      const RemoteCardResourceInfo(
        eid: '89049032000001234567890123456789',
        freeNonVolatileMemoryBytes: 240 * 1024,
      );

  @override
  Future<void> renameProfile(String iccid, String nickname) async {}

  @override
  Future<List<RemoteReaderEntry>> listReaders() async => const [
    RemoteReaderEntry(id: 'omapi:SIM1', name: 'SIM 1', selected: true),
  ];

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
  Future<bool> reloadVowifi() async => false;
}

/// Simulates a real Android OMAPI eUICC slot that power-cycles the SIM card for
/// ~15 seconds immediately after returning `EnableProfileResponse(ok)`.
class _ResettingOmapiSimAdapter extends BaseAdapter {
  _ResettingOmapiSimAdapter() : super(Logger('_ResettingOmapiSimAdapter')) {
    reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: this);
  }

  late Reader reader;
  bool simResetting = false;
  int listReadersCalls = 0;
  int enableApduCount = 0;
  String activeIccid = '8937200000000000001';

  @override
  Stream<EuiccPortState> get stateStream => const Stream.empty();

  @override
  bool get requiresRefresh => true;

  @override
  String? get lastAtr => '3B9F96801FC78031E073FE211B66D0017481000090006A';

  @override
  Future<List<Reader>> listReaders({bool force = false}) async {
    listReadersCalls++;
    if (simResetting) {
      return const <Reader>[];
    }
    return <Reader>[reader];
  }

  @override
  Future<void> connect(Reader target) async {
    if (simResetting) {
      throw PlatformException(
        code: 'NO_CARD',
        message: 'Secure Element is not present',
      );
    }
    updateConnectedReader(target);
  }

  @override
  Future<void> disconnect() async {
    updateConnectedReader(null);
  }

  @override
  Future<Channel> openChannel({List<String>? aids}) async {
    if (simResetting) {
      throw PlatformException(
        code: 'CHANNEL_FAILED',
        message: 'Secure Element is resetting after REFRESH',
      );
    }
    return _ResettingOmapiChannel(this);
  }

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async {
    throw UnsupportedError('Logical channel transmit used directly');
  }
}

class _ResettingOmapiChannel implements Channel {
  _ResettingOmapiChannel(this._owner);

  final _ResettingOmapiSimAdapter _owner;

  @override
  Adapter get adapter => _owner;

  @override
  int get channelNumber => 1;

  @override
  String? get aid => 'A0000005591010FFFFFFFF8900000100';

  @override
  Future<void> close() async {}

  static Uint8List _withSw9000(Uint8List payload) =>
      Uint8List.fromList(<int>[...payload, 0x90, 0x00]);

  static String _bcdHex(String iccid) {
    var padded = iccid;
    if (padded.length.isOdd) padded += 'F';
    return HexUtils.swapNibbles(padded).toUpperCase();
  }

  @override
  Future<Uint8List> transmit(
    int cla,
    int ins,
    int p1,
    int p2, [
    Uint8List? data,
    int? le,
  ]) async {
    if (ins == 0xE2 && data != null && data.length >= 2) {
      // BF2D: ProfileInfoListRequest
      if (data[0] == 0xBF && data[1] == 0x2D) {
        final cards = <({String iccid, String name})>[
          (iccid: '8937200000000000001', name: 'Estonia Main'),
          (iccid: '8944000000000000002', name: 'UK Temp OTP'),
        ];
        final payload = ProfileInfoListResponse(
          profileInfoListOk: <ProfileInfo>[
            for (final c in cards)
              ProfileInfo(
                iccid: HexUtils.hexToBytes(_bcdHex(c.iccid)),
                profileState: _owner.activeIccid == c.iccid
                    ? ProfileState.enabled
                    : ProfileState.disabled,
                profileNickname: c.name,
                serviceProviderName: 'Carrier',
                profileName: c.name,
                profileClass: ProfileClass.operational,
              ),
          ],
        ).encode();
        return _withSw9000(payload);
      }
      // BF31: EnableProfileRequest
      if (data[0] == 0xBF && data[1] == 0x31) {
        _owner.enableApduCount++;
        final req = EnableProfileRequest.decode(data);
        final targetHex = HexUtils.bytesToHex(
          req.profileIdentifier!.iccid!,
        ).toUpperCase();
        if (targetHex == _bcdHex('8944000000000000002')) {
          _owner.activeIccid = '8944000000000000002';
        } else if (targetHex == _bcdHex('8937200000000000001')) {
          _owner.activeIccid = '8937200000000000001';
        }
        // Physical eUICC commits the switch and raises REFRESH: modem starts
        // power-cycling the SIM immediately after returning ok!
        _owner.simResetting = true;
        final payload = const EnableProfileResponse(
          enableResult: EnableProfileResponse_enableResult.ok,
        ).encode();
        return _withSw9000(payload);
      }
      // BF3E: GetEuiccDataRequest (EID)
      if (data[0] == 0xBF && data[1] == 0x3E) {
        final payload = GetEuiccDataResponse(
          eidValue: HexUtils.hexToBytes('89049032000001234567890123456789'),
        ).encode();
        return _withSw9000(payload);
      }
    }
    return Uint8List.fromList(const <int>[0x6A, 0x88]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('5-Minute Temporary Switch Auto-Revert & TG Burst Resilience', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await AppSettings().initEssential();
      LpaRemoteProfileControl.clearAllLiveReaderSnapshots();
    });

    test(
      'Doze wakeup recovery pulse immediately reverts overdue 5-min session when Dart monotonic Timer froze',
      () async {
        var fakeNow = DateTime.utc(2027, 1, 3, 0, 0, 0);
        final profiles = _SimpleProfileControl(const <RemoteProfileEntry>[
          RemoteProfileEntry(
            iccid: '8937200000000000001',
            rawIccid: '8937200000000000001',
            alias: '乌龟主卡',
            enabled: true,
          ),
          RemoteProfileEntry(
            iccid: '8944000000000000002',
            rawIccid: '8944000000000000002',
            alias: '英国接码卡',
            enabled: false,
          ),
        ]);
        final service = RemoteGatewayService(
          smsRelay: const _NoopRelay(),
          profiles: profiles,
          bindAddress: InternetAddress.loopbackIPv4,
          listenPort: 0,
          clock: () => fakeNow,
        );
        addTearDown(() async {
          await service.stop();
          await profiles.dispose();
        });
        await service.start();

        // Start a 5-minute temporary switch to Card #2.
        await service.switchProfile(
          '8944000000000000002',
          duration: const Duration(minutes: 5),
        );
        expect(
          profiles.profiles.singleWhere((p) => p.enabled).iccid,
          '8944000000000000002',
        );
        expect(service.hasActiveTemporarySession.value, isTrue);

        // Simulate 5m10s of wall-clock time passing during Android Doze deep
        // sleep WITHOUT Dart's 5-minute monotonic Timer firing!
        fakeNow = fakeNow.add(const Duration(minutes: 5, seconds: 10));
        expect(
          profiles.profiles.singleWhere((p) => p.enabled).iccid,
          '8944000000000000002',
          reason: 'Dart Timer is frozen in Doze before wakeup pulse arrives',
        );

        // Simulate Android AlarmManager waking RemoteGatewayForegroundService
        // and sending onGatewayRecoveryPulse over MethodChannel.
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        await messenger.handlePlatformMessage(
          'ee.nekoko.sms_relay',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onGatewayRecoveryPulse', <String, Object?>{
              'action': 'io.github.wangskaa.esimroampilot.action.RECOVER_GATEWAY',
            }),
          ),
          (_) {},
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(
          profiles.profiles.singleWhere((p) => p.enabled).iccid,
          '8937200000000000001',
          reason: 'Overdue temporary session must revert immediately on Doze wakeup pulse',
        );
        expect(service.hasActiveTemporarySession.value, isFalse);
      },
    );

    test(
      'Manual permanent switch in Phone App UI updates auto-captured default card so later 5-min temp switch reverts to the actual active primary card',
      () async {
        var fakeNow = DateTime.utc(2027, 1, 3, 1, 0, 0);
        final profiles = _SimpleProfileControl(const <RemoteProfileEntry>[
          RemoteProfileEntry(
            iccid: '8985200000000000001',
            rawIccid: '8985200000000000001',
            alias: '旧香港卡',
            enabled: true,
          ),
          RemoteProfileEntry(
            iccid: '8944000000000000002',
            rawIccid: '8944000000000000002',
            alias: '英国接码卡',
            enabled: false,
          ),
          RemoteProfileEntry(
            iccid: '8937200000000000003',
            rawIccid: '8937200000000000003',
            alias: '乌龟新主卡',
            enabled: false,
          ),
        ]);
        final service = RemoteGatewayService(
          smsRelay: const _NoopRelay(),
          profiles: profiles,
          bindAddress: InternetAddress.loopbackIPv4,
          listenPort: 0,
          clock: () => fakeNow,
        );
        addTearDown(() async {
          await service.stop();
          await profiles.dispose();
        });
        await service.start();

        // 1. Earlier 5-min temp switch auto-captured Card 1 (旧香港卡) and reverted.
        await service.switchProfile(
          '8944000000000000002',
          duration: const Duration(minutes: 5),
        );
        await service.revertProfile(auto: true);
        expect(
          profiles.profiles.singleWhere((p) => p.enabled).iccid,
          '8985200000000000001',
        );

        // 2. Days later (while NO temporary session is active), user manually
        // enables Card 3 (乌龟新主卡) in the Phone App UI.
        fakeNow = fakeNow.add(const Duration(hours: 1));
        await profiles.enableProfile('8937200000000000003');
        await service.cancelTemporarySessionForManualSwitch(
          enabledIccid: '8937200000000000003',
          enabledAlias: '乌龟新主卡',
          readerId: 'omapi:SIM1',
        );

        // 3. User now starts a 5-min temporary switch to Card 2 (英国接码卡).
        fakeNow = fakeNow.add(const Duration(minutes: 10));
        await service.switchProfile(
          '8944000000000000002',
          duration: const Duration(minutes: 5),
        );
        expect(service.activeTemporarySession?['returnTo'], '乌龟新主卡');

        // 4. When 5 minutes expire, it MUST revert back to 乌龟新主卡 (NOT 旧香港卡!).
        final reverted = await service.revertProfile(auto: true);
        expect(reverted['profile'], '乌龟新主卡');
        expect(
          profiles.profiles.singleWhere((p) => p.enabled).iccid,
          '8937200000000000003',
        );
      },
    );

    test(
      'OMAPI SIM reset right after EnableProfileResponse.ok does NOT wipe 5-min revert session and immediate /list serves post-switch snapshot instead of control_error',
      () async {
        final adapter = _ResettingOmapiSimAdapter();
        await AppSettings().setLastSelectedReader('omapi:SIM1');

        // Configure _handleEs10Command via ProfileInfoListResponse + EnableProfileResponse.
        final control = LpaRemoteProfileControl(adapter: adapter);
        final service = RemoteGatewayService(
          smsRelay: const _NoopRelay(),
          profiles: control,
          bindAddress: InternetAddress.loopbackIPv4,
          listenPort: 0,
        );
        addTearDown(service.stop);
        await service.start();

        adapter.listReadersCalls = 0;
        final preListReply = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9000,
            'message': <String, Object?>{
              'message_id': 54,
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              'text': '/list',
            },
          },
          '10000001',
        );
        expect('${preListReply!['text']}', contains('Estonia Main'));
        // Short-TTL reader scan cache prevents /list from scanning hardware 3x.
        expect(adapter.listReadersCalls, lessThanOrEqualTo(1));

        // Now trigger Telegram use_temp:2: as soon as EnableProfileResponse(ok)
        // is returned by the eUICC, the modem cuts UICC power (simResetting = true).
        final reply = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9001,
            'callback_query': <String, Object?>{
              'id': 'cb_use_temp_2',
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'message': <String, Object?>{
                'message_id': 55,
                'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              },
              'data': 'use_temp:2',
            },
          },
          '10000001',
        );

        expect(reply, isNotNull);
        expect('${reply!['text']}', contains('临时接码切卡执行中'));
        expect(service.hasActiveTemporarySession.value, isTrue);
        expect(adapter.enableApduCount, 1);
        expect(adapter.simResetting, isTrue);

        // Immediately (<1s later, while SIM is STILL resetting and throwing NO_CARD!),
        // user taps /list on Telegram: must NOT return control_error!
        final immediateList = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9002,
            'message': <String, Object?>{
              'message_id': 56,
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              'text': '/list',
            },
          },
          '10000001',
        );
        expect(immediateList, isNotNull);
        expect('${immediateList!['text']}', isNot(contains('control_error')));
        expect('${immediateList['text']}', contains('UK Temp OTP'));
        expect('${immediateList['text']}', contains('接码倒计时'));

        // Once the modem finishes UICC power-cycle, 5-minute auto-revert cleanly
        // switches back to Estonia Main.
        adapter.simResetting = false;
        final reverted = await service.revertProfile(auto: true);
        expect(reverted['profile'], 'Estonia Main');
        expect(adapter.activeIccid, '8937200000000000001');
        expect(service.hasActiveTemporarySession.value, isFalse);
      },
    );

    test(
      'Telegram switch cooldown reports dynamic remaining seconds (not hardcoded 5s) and coalesces duplicate read-only panel bursts',
      () async {
        var fakeNow = DateTime.utc(2027, 1, 3, 2, 0, 0);
        final profiles = _SimpleProfileControl(const <RemoteProfileEntry>[
          RemoteProfileEntry(
            iccid: '8937200000000000001',
            rawIccid: '8937200000000000001',
            alias: '乌龟主卡',
            enabled: true,
          ),
          RemoteProfileEntry(
            iccid: '8944000000000000002',
            rawIccid: '8944000000000000002',
            alias: '英国接码卡',
            enabled: false,
          ),
          RemoteProfileEntry(
            iccid: '8901000000000000003',
            rawIccid: '8901000000000000003',
            alias: '美国备用卡',
            enabled: false,
          ),
        ]);
        final service = RemoteGatewayService(
          smsRelay: const _NoopRelay(),
          profiles: profiles,
          bindAddress: InternetAddress.loopbackIPv4,
          listenPort: 0,
          clock: () => fakeNow,
        );
        addTearDown(() async {
          await service.stop();
          await profiles.dispose();
        });
        await service.start();

        await service.switchProfile(
          '8944000000000000002',
          duration: const Duration(minutes: 5),
        );

        // 3 seconds later (12 seconds remaining in 15s switchCooldown), user
        // immediately tries switching to Card 3 on Telegram.
        fakeNow = fakeNow.add(const Duration(seconds: 3));
        final cooldownReply = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9100,
            'callback_query': <String, Object?>{
              'id': 'cb_fast_2',
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'message': <String, Object?>{
                'message_id': 77,
                'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              },
              'data': 'use_temp:3',
            },
          },
          '10000001',
        );
        expect(cooldownReply, isNotNull);
        expect('${cooldownReply!['text']}', contains('12 秒'));
        expect('${cooldownReply['text']}', isNot(contains('约 5 秒')));

        // Verify Telegram burst queue coalescing keeps mutating commands intact
        // while dropping superseded consecutive read-only panel taps on same bubble.
        final coalesced = RemoteGatewayService.coalesceTelegramUpdateBatch(<Map<String, Object?>>[
          <String, Object?>{
            'update_id': 1,
            'callback_query': <String, Object?>{
              'id': 'c1',
              'data': 'cmd:list',
              'message': <String, Object?>{'message_id': 10},
            },
          },
          <String, Object?>{
            'update_id': 2,
            'callback_query': <String, Object?>{
              'id': 'c2',
              'data': 'cmd:status',
              'message': <String, Object?>{'message_id': 10},
            },
          },
          <String, Object?>{
            'update_id': 3,
            'callback_query': <String, Object?>{
              'id': 'c3',
              'data': 'use_temp:2',
              'message': <String, Object?>{'message_id': 10},
            },
          },
          <String, Object?>{
            'update_id': 4,
            'callback_query': <String, Object?>{
              'id': 'c4',
              'data': 'cmd:keepalive',
              'message': <String, Object?>{'message_id': 10},
            },
          },
        ]);
        expect(
          coalesced.map((u) => u['update_id']).toList(),
          equals(<int>[2, 3, 4]),
        );
      },
    );

    test(
      'Dual-SIM transient eUICC reset on SIM2 never hijacks lastSelectedReader onto non-eUICC SIM1 and /list serves known snapshot instead of control_error',
      () async {
        final adapter = _DualSlotNonEuiccSim1AndResettingSim2Adapter();
        await AppSettings().setLastSelectedReader('omapi:SIM2');

        final control = LpaRemoteProfileControl(adapter: adapter);
        final service = RemoteGatewayService(
          smsRelay: const _NoopRelay(),
          profiles: control,
          bindAddress: InternetAddress.loopbackIPv4,
          listenPort: 0,
        );
        addTearDown(service.stop);
        await service.start();

        // Warm up initial snapshot on SIM2.
        final initial = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9200,
            'message': <String, Object?>{
              'message_id': 80,
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              'text': '/list',
            },
          },
          '10000001',
        );
        expect('${initial!['text']}', contains('Estonia Main'));
        expect(AppSettings().lastSelectedReader, 'omapi:SIM2');

        // Simulate SIM2 resetting outside the 15s post-switch shield (e.g. a
        // spontaneous modem UICC refresh or slow 25s carrier registration)
        // while SIM1 (a regular physical China Mobile non-eUICC SIM that denies
        // ARA-M) stays online!
        await Future<void>.delayed(const Duration(milliseconds: 1600));
        adapter.sim2Resetting = true;

        final duringReset = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9201,
            'message': <String, Object?>{
              'message_id': 81,
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              'text': '/list',
            },
          },
          '10000001',
        );
        expect(
          AppSettings().lastSelectedReader,
          'omapi:SIM2',
          reason:
              'Must NEVER overwrite selected eUICC slot omapi:SIM2 with non-eUICC omapi:SIM1',
        );
        expect(
          '${duringReset!['text']}',
          isNot(contains('control_error')),
          reason: '/list must serve known SIM2 snapshot during transient SIM2 reset',
        );
        expect('${duringReset['text']}', contains('Estonia Main'));
        expect(adapter.sim1ConnectAttempts, 0);
      },
    );

    test(
      'ProfileManager.enableProfile clears setProfileSwitchInProgress BEFORE post-commit _handleRefresh so 6881 refresh probes never run under switchInProgress',
      () async {
        final adapter = _SwitchMarkerTrackingRefreshAdapter();
        await adapter.connect(adapter.reader);
        final manager = ProfileManager(adapter);

        final ok = await manager.enableProfile('8944000000000000002');
        expect(ok, isTrue);
        expect(
          adapter.busyProbeSawSwitchInProgress,
          isFalse,
          reason:
              'Post-BF31 _handleRefresh reopen probes must run AFTER setProfileSwitchInProgress(false) so native OMAPI never mistakes 6881/6D00 refresh status for an interrupted switch',
        );
        expect(adapter.switchInProgressNow, isFalse);
      },
    );

    test(
      'Telegram /list surfaces actionable diagnostics and 2-step OMAPI lock recovery instead of opaque control_error when hardware is genuinely locked or absent',
      () async {
        final throwingProfiles = _ConfigurableFailureProfileControl(
          AppException(
            AppErrorCode.ERROR_OMAPI_SESSION_CORRUPTED,
            message: 'OMAPI safety guard survived an unclean process exit',
          ),
        );
        final service = RemoteGatewayService(
          smsRelay: const _NoopRelay(),
          profiles: throwingProfiles,
          bindAddress: InternetAddress.loopbackIPv4,
          listenPort: 0,
        );
        addTearDown(() async {
          await service.stop();
          await throwingProfiles.dispose();
        });
        await service.start();

        final lockedReply = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9300,
            'message': <String, Object?>{
              'message_id': 90,
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              'text': '/list',
            },
          },
          '10000001',
        );
        final lockedText = '${lockedReply!['text']}';
        expect(lockedText, isNot(contains('control_error')));
        expect(lockedText, contains('omapi_session_corrupted'));
        expect(lockedText, contains('OMAPI'));

        // Tapping 🔓 解锁保护 opens an explicit 2-step confirmation panel.
        final askReply = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9302,
            'callback_query': <String, Object?>{
              'id': 'cb_unlock_ask',
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'message': <String, Object?>{
                'message_id': 92,
                'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              },
              'data': 'cmd:omapi_unlock_ask',
            },
          },
          '10000001',
        );
        expect('${askReply!['text']}', contains('CONFIRM'));
        expect('${askReply['text']}', contains('重置 OMAPI 安全保护锁'));

        // Also check non-eUICC / ARA-M permission denied error mapping.
        throwingProfiles.failure = AppException(
          AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED,
          message: 'ARA-M permissions not allowed',
        );
        final deniedReply = await service.handleTelegramUpdateForTesting(
          <String, Object?>{
            'update_id': 9301,
            'message': <String, Object?>{
              'message_id': 91,
              'from': <String, Object?>{'id': 10000001, 'is_bot': false},
              'chat': <String, Object?>{'id': 10000001, 'type': 'private'},
              'text': '/list',
            },
          },
          '10000001',
        );
        final deniedText = '${deniedReply!['text']}';
        expect(deniedText, isNot(contains('control_error')));
        expect(deniedText, contains('omapi_permission_denied'));
      },
    );
  });
}

class _DualSlotNonEuiccSim1AndResettingSim2Adapter extends BaseAdapter {
  _DualSlotNonEuiccSim1AndResettingSim2Adapter()
    : super(Logger('_DualSlotNonEuiccSim1AndResettingSim2Adapter')) {
    sim1 = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: this);
    sim2 = Reader(id: 'omapi:SIM2', name: 'SIM 2', source: this);
    _sim2Backing.reader = sim2;
  }

  late final Reader sim1;
  late final Reader sim2;
  final _ResettingOmapiSimAdapterWithAssignedReader _sim2Backing =
      _ResettingOmapiSimAdapterWithAssignedReader();
  bool sim2Resetting = false;
  int sim1ConnectAttempts = 0;

  @override
  Stream<EuiccPortState> get stateStream => const Stream.empty();

  @override
  bool get requiresRefresh => true;

  @override
  String? get lastAtr => '3B9F96801FC78031E073FE211B66D0017481000090006A';

  @override
  Future<List<Reader>> listReaders({bool force = false}) async {
    if (sim2Resetting) {
      return <Reader>[sim1];
    }
    return <Reader>[sim1, sim2];
  }

  @override
  Future<void> connect(Reader target) async {
    if (target.id == 'omapi:SIM1') {
      sim1ConnectAttempts++;
      updateConnectedReader(target);
      return;
    }
    if (sim2Resetting) {
      throw PlatformException(
        code: 'CONNECTION_FAILED',
        message: 'Secure Element is not present',
      );
    }
    updateConnectedReader(target);
  }

  @override
  Future<void> disconnect() async {
    updateConnectedReader(null);
  }

  @override
  Future<Channel> openChannel({List<String>? aids}) async {
    if (connectedReader?.id == 'omapi:SIM1') {
      throw AppException(
        AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED,
        message: 'ARA-M permissions not allowed',
      );
    }
    if (sim2Resetting) {
      throw AppException(
        AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
        message: 'SIM2 still resetting',
      );
    }
    return _ResettingOmapiChannel(_sim2Backing);
  }

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) =>
      throw UnsupportedError('Logical channel transmit used directly');
}

class _ResettingOmapiSimAdapterWithAssignedReader
    extends _ResettingOmapiSimAdapter {
  _ResettingOmapiSimAdapterWithAssignedReader();
}

class _SwitchMarkerTrackingRefreshAdapter extends BaseAdapter {
  _SwitchMarkerTrackingRefreshAdapter()
    : super(Logger('_SwitchMarkerTrackingRefreshAdapter')) {
    reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: this);
  }

  late final Reader reader;
  bool switchInProgressNow = false;
  bool enableCommitted = false;
  bool threwBusyOnceAfterCommit = false;
  bool busyProbeSawSwitchInProgress = false;

  @override
  Stream<EuiccPortState> get stateStream => const Stream.empty();

  @override
  bool get requiresRefresh => true;

  @override
  String? get lastAtr => '3B9F96801FC78031E073FE211B66D0017481000090006A';

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => <Reader>[
    reader,
  ];

  @override
  Future<void> connect(Reader target) async {
    updateConnectedReader(target);
  }

  @override
  Future<void> disconnect() async {
    updateConnectedReader(null);
  }

  @override
  Future<void> proactiveRefresh() async {}

  @override
  Future<void> setProfileSwitchInProgress(bool value) async {
    switchInProgressNow = value;
  }

  @override
  Future<Channel> openChannel({List<String>? aids}) async {
    if (enableCommitted && !threwBusyOnceAfterCommit) {
      threwBusyOnceAfterCommit = true;
      busyProbeSawSwitchInProgress = switchInProgressNow;
      // Return a channel quickly on next retry so test finishes without 2s backoff
    }
    return _SwitchMarkerChannel(this);
  }

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) =>
      throw UnsupportedError('Logical channel transmit used directly');
}

class _SwitchMarkerChannel implements Channel {
  _SwitchMarkerChannel(this._owner);

  final _SwitchMarkerTrackingRefreshAdapter _owner;

  @override
  Adapter get adapter => _owner;

  @override
  int get channelNumber => 1;

  @override
  String? get aid => 'A0000005591010FFFFFFFF8900000100';

  @override
  Future<void> close() async {}

  @override
  Future<Uint8List> transmit(
    int cla,
    int ins,
    int p1,
    int p2, [
    Uint8List? data,
    int? le,
  ]) async {
    if (ins == 0xE2 &&
        data != null &&
        data.length >= 2 &&
        data[0] == 0xBF &&
        data[1] == 0x31) {
      _owner.enableCommitted = true;
      final payload = const EnableProfileResponse(
        enableResult: EnableProfileResponse_enableResult.ok,
      ).encode();
      return Uint8List.fromList(<int>[...payload, 0x90, 0x00]);
    }
    return Uint8List.fromList(const <int>[0x90, 0x00]);
  }
}

class _ConfigurableFailureProfileControl extends _SimpleProfileControl {
  _ConfigurableFailureProfileControl(this.failure) : super(const []);

  Object failure;

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async {
    throw failure;
  }
}
