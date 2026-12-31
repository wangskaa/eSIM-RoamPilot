import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/ble/red_ble_adapter.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_safety.dart';
import 'package:nlpa2/utils/platform_adapter.dart';
import 'package:nlpa2/vowifi/call_store.dart';
import 'package:nlpa2/vowifi/message_store.dart';
import 'package:nlpa2/vowifi/notifications.dart';
import 'package:nlpa2/vowifi/session_owner.dart';
import 'package:nlpa2/vowifi/vowifi_auto_restore.dart';
import 'package:nlpa2/vowifi/vowifi_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopMessages extends VoWifiMessageStore {
  @override
  Future<List<Map<String, Object?>>> list([String? lineKey]) async => const [];
}

class _NoopNotifications implements VoWifiNotifications {
  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> showIncoming({
    required int messageId,
    required String lineKey,
    String? sender,
    String? content,
  }) async {}
}

class _NoopCalls extends VoWifiCallStore {
  @override
  Future<void> record({
    required String lineKey,
    required Map<String, dynamic> call,
  }) async {}

  @override
  Future<void> finishActive({required String lineKey}) async {}
}

class _FakeCompositeAdapter extends RedBleAdapter {
  _FakeCompositeAdapter({required this.readersToReturn});

  final List<Reader> readersToReturn;
  Object? listError;
  int connectCalls = 0;

  @override
  Future<List<Reader>> listReaders({bool force = false}) async {
    if (listError != null) throw listError!;
    return readersToReturn;
  }

  @override
  Future<void> connect(Reader reader) async {
    connectCalls++;
    updateConnectedReader(reader);
  }

  @override
  Future<void> disconnect() async {
    updateConnectedReader(null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const vowifiChannel = MethodChannel('test/vowifi_auto_restore');
  const omapiChannel = MethodChannel('ee.nekoko.omapi_plugin');
  const codec = StandardMethodCodec();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late OmapiAdapter omapiSource;
  late Reader omapiReader;
  late int lastGeneration;
  late List<Map<String, dynamic>> startPayloads;
  late int stopCalls;
  Future<String> Function()? startHandler;
  Future<String> Function()? readCardHandler;

  Future<void> emitToChannel(Map<String, Object?> payload) async {
    final complete = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      vowifiChannel.name,
      codec.encodeMethodCall(MethodCall('event', jsonEncode(payload))),
      complete.complete,
    );
    await complete.future;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    PlatformX.debugIsAndroidOverride = true;
    lastGeneration = 0;
    startPayloads = <Map<String, dynamic>>[];
    stopCalls = 0;
    startHandler = null;
    readCardHandler = null;

    messenger.setMockMethodCallHandler(omapiChannel, (call) async {
      switch (call.method) {
        case 'listReaders':
          return <String>['SIM1'];
        case 'openChannel':
          return <String, Object>{
            'channelId': 1,
            'selectResponse': Uint8List.fromList(const [0x90, 0x00]),
          };
        case 'closeChannel':
          return true;
        case 'disconnect':
          return true;
        default:
          return Uint8List.fromList(const [0x90, 0x00]);
      }
    });

    messenger.setMockMethodCallHandler(vowifiChannel, (call) async {
      final args = call.arguments == null
          ? <String, dynamic>{}
          : jsonDecode(call.arguments as String) as Map<String, dynamic>;
      if (call.method == 'command' && args['action'] == 'readCard') {
        lastGeneration = args['generation'] as int;
        if (readCardHandler != null) {
          return await readCardHandler!();
        }
        return jsonEncode(<String, Object>{
          'imsi': '262021234567890',
          'iccid': '8949020000123456789',
          'mcc': '262',
          'mnc': '02',
        });
      }
      if (call.method == 'start') {
        startPayloads.add(args);
        if (startHandler != null) {
          return await startHandler!();
        }
        return jsonEncode(<String, Object>{
          'type': 'status',
          'generation': lastGeneration,
          'phase': 'ike',
          'registered': false,
        });
      }
      if (call.method == 'stop') {
        stopCalls++;
        return '{}';
      }
      return '{}';
    });

    omapiSource = OmapiAdapter();
    omapiReader = Reader(
      id: 'omapi:SIM1',
      name: 'SIM 1',
      source: omapiSource,
    );
    omapiSource.updateConnectedReader(omapiReader);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    PlatformX.debugIsAndroidOverride = null;
    messenger.setMockMethodCallHandler(vowifiChannel, null);
    messenger.setMockMethodCallHandler(omapiChannel, null);
  });

  test(
    'arms auto-restore only after OMAPI registration succeeds and disarms immediately on manual stop',
    () async {
      final service = VoWifiService(
        adapter: omapiSource,
        reader: omapiReader,
        channel: vowifiChannel,
        messages: _NoopMessages(),
        notifications: _NoopNotifications(),
        calls: _NoopCalls(),
      );
      addTearDown(() async {
        await service.stop();
        service.dispose();
      });

      await service.start({});
      // Still in IKE negotiation: must NOT be armed before proving valid registration.
      expect(await VoWifiAutoRestoreStore.load(), isNull);

      await emitToChannel(<String, Object?>{
        'type': 'status',
        'generation': lastGeneration,
        'phase': 'ready',
        'registered': true,
        'messaging_ready': true,
        'call_ready': true,
      });
      await Future<void>.delayed(Duration.zero);

      final armed = await VoWifiAutoRestoreStore.load();
      expect(armed, isNotNull);
      expect(armed!.readerId, 'omapi:SIM1');
      expect(armed.lineKey, '8949020000123456789');

      // Manual stop MUST disarm auto-restore so VoWiFi never zombie-revives.
      await service.stop();
      await Future<void>.delayed(Duration.zero);
      expect(await VoWifiAutoRestoreStore.load(), isNull);
    },
  );

  test(
    'never arms auto-restore on external BLE readers even after registration',
    () async {
      final ble = RedBleAdapter();
      final bleReader = Reader(id: 'ble:1', name: 'BLE Reader', source: ble);
      ble.updateConnectedReader(bleReader);
      final service = VoWifiService(
        adapter: ble,
        reader: bleReader,
        channel: vowifiChannel,
        messages: _NoopMessages(),
        notifications: _NoopNotifications(),
        calls: _NoopCalls(),
      );
      addTearDown(() async {
        await service.stop();
        service.dispose();
      });

      await service.start({});
      await emitToChannel(<String, Object?>{
        'type': 'status',
        'generation': lastGeneration,
        'phase': 'ready',
        'registered': true,
      });
      await Future<void>.delayed(Duration.zero);
      expect(await VoWifiAutoRestoreStore.load(), isNull);
    },
  );

  test(
    'terminal hard SIM/AKA rejection trips circuit breaker while transient timeout preserves auto-restore',
    () async {
      final service = VoWifiService(
        adapter: omapiSource,
        reader: omapiReader,
        channel: vowifiChannel,
        messages: _NoopMessages(),
        notifications: _NoopNotifications(),
        calls: _NoopCalls(),
      );
      addTearDown(() async {
        await service.stop();
        service.dispose();
      });

      await service.start({});
      await emitToChannel(<String, Object?>{
        'type': 'status',
        'generation': lastGeneration,
        'phase': 'ready',
        'registered': true,
      });
      await Future<void>.delayed(Duration.zero);
      expect(await VoWifiAutoRestoreStore.load(), isNotNull);

      // Transient network timeout (even terminal) must NOT wipe desired-online intent.
      await emitToChannel(<String, Object?>{
        'type': 'status',
        'generation': lastGeneration,
        'phase': 'failed',
        'registered': false,
        'retrying': false,
        'terminal': true,
        'error': 'IKE_SA_INIT exchange timed out waiting for ePDG response',
      });
      await Future<void>.delayed(Duration.zero);
      expect(await VoWifiAutoRestoreStore.load(), isNotNull);

      // Hard EAP/AKA failure MUST immediately disarm desired-online intent.
      await emitToChannel(<String, Object?>{
        'type': 'status',
        'generation': lastGeneration,
        'phase': 'failed',
        'registered': false,
        'retrying': false,
        'terminal': true,
        'ike_auth_diagnostic': <String, Object>{
          'failure_code': 'peer_notify_authentication_failed',
        },
        'error': 'Peer rejected EAP-AKA authentication',
      });
      await Future<void>.delayed(Duration.zero);
      expect(await VoWifiAutoRestoreStore.load(), isNull);
    },
  );

  test(
    'VoWifiAutoRestoreService restores desired OMAPI session and recovers from dead transient terminal state',
    () async {
      await VoWifiAutoRestoreStore.arm(
        readerId: 'omapi:SIM1',
        lineKey: '8949020000123456789',
      );
      final fakeComposite = _FakeCompositeAdapter(
        readersToReturn: <Reader>[omapiReader],
      );
      final owner = VoWifiSessionOwner.forTesting(
        createService: (adapter, reader, iccid) => VoWifiService(
          adapter: adapter,
          reader: reader,
          profileIccid: iccid,
          channel: vowifiChannel,
          messages: _NoopMessages(),
          notifications: _NoopNotifications(),
          calls: _NoopCalls(),
        ),
      );
      addTearDown(() async {
        await owner.service?.stop();
        owner.dispose();
      });

      var tempSwitchActive = true;
      final restoreSvc = VoWifiAutoRestoreService(
        adapterFactory: () => fakeComposite,
        sessionOwner: owner,
        channel: vowifiChannel,
        hasTemporarySwitchSession: () => tempSwitchActive,
        bootReaderRetryDelays: const <Duration>[Duration(milliseconds: 10)],
      );

      // Deferred while 5-minute temporary OTP switch is active.
      await restoreSvc.restoreIfDesired(trigger: 'startup');
      expect(startPayloads, isEmpty);

      // Proceeds once temporary switch finishes.
      tempSwitchActive = false;
      await restoreSvc.restoreIfDesired(trigger: 'startup');
      expect(startPayloads, hasLength(1));
      expect(startPayloads.single['bypass_vpn'], isTrue);

      // Simulate boot-time offline Wi-Fi ending in dead transient terminal failure.
      await emitToChannel(<String, Object?>{
        'type': 'status',
        'generation': lastGeneration,
        'phase': 'failed',
        'registered': false,
        'retrying': false,
        'terminal': true,
        'error': 'IKE_SA_INIT timed out',
      });
      await Future<void>.delayed(Duration.zero);
      expect(await VoWifiAutoRestoreStore.load(), isNotNull);

      // Next Doze pulse (`autoRestoreTick`) tears down the dead terminal lease and reconnects!
      await restoreSvc.restoreIfDesired(trigger: 'doze_pulse');
      expect(startPayloads, hasLength(2));
      expect(stopCalls, greaterThanOrEqualTo(1));
    },
  );

  test(
    'VoWifiAutoRestoreService halts cleanly for current boot when OMAPI_SESSION_CORRUPTED poison lock is active',
    () async {
      await VoWifiAutoRestoreStore.arm(
        readerId: 'omapi:SIM1',
        lineKey: '8949020000123456789',
      );
      final poisonedComposite = _FakeCompositeAdapter(
        readersToReturn: <Reader>[omapiReader],
      )
        ..listError = PlatformException(
          code: omapiSessionCorruptedCode,
          message: omapiRebootRequiredMessage,
        );
      final owner = VoWifiSessionOwner.forTesting(
        createService: (adapter, reader, iccid) => VoWifiService(
          adapter: adapter,
          reader: reader,
          profileIccid: iccid,
          channel: vowifiChannel,
          messages: _NoopMessages(),
          notifications: _NoopNotifications(),
          calls: _NoopCalls(),
        ),
      );
      addTearDown(owner.dispose);

      final restoreSvc = VoWifiAutoRestoreService(
        adapterFactory: () => poisonedComposite,
        sessionOwner: owner,
        channel: vowifiChannel,
        hasTemporarySwitchSession: () => false,
        bootReaderRetryDelays: const <Duration>[Duration(milliseconds: 5)],
      );

      await restoreSvc.restoreIfDesired(trigger: 'startup');
      expect(startPayloads, isEmpty);
      expect(stopCalls, 1);
    },
  );

  test(
    'aborts auto-restore and disarms without leaking settings when physical slot active ICCID changed',
    () async {
      await VoWifiAutoRestoreStore.arm(
        readerId: 'omapi:SIM1',
        lineKey: '8944100000111111111',
      );
      // Physical SIM slot now holds a different enabled profile (e.g. user switched cards).
      readCardHandler = () async => jsonEncode(<String, Object>{
        'imsi': '262021234567890',
        'iccid': '8949020000999999999',
        'mcc': '262',
        'mnc': '02',
      });

      final fakeComposite = _FakeCompositeAdapter(
        readersToReturn: <Reader>[omapiReader],
      );
      final owner = VoWifiSessionOwner.forTesting(
        createService: (adapter, reader, iccid) => VoWifiService(
          adapter: adapter,
          reader: reader,
          profileIccid: iccid,
          channel: vowifiChannel,
          messages: _NoopMessages(),
          notifications: _NoopNotifications(),
          calls: _NoopCalls(),
        ),
      );
      addTearDown(owner.dispose);

      final restoreSvc = VoWifiAutoRestoreService(
        adapterFactory: () => fakeComposite,
        sessionOwner: owner,
        channel: vowifiChannel,
        hasTemporarySwitchSession: () => false,
        bootReaderRetryDelays: const <Duration>[Duration(milliseconds: 5)],
      );

      await restoreSvc.restoreIfDesired(trigger: 'doze_pulse');
      // Must NOT launch native IKEv2 on the wrong card and must disarm stale auto-restore.
      expect(startPayloads, isEmpty);
      expect(await VoWifiAutoRestoreStore.load(), isNull);
    },
  );
}
