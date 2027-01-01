import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/services/network_status_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/services/remote_profile_controller.dart';
import 'package:nlpa2/services/sms_relay_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/utils/foreground_card_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopRelay extends SmsRelayService {
  const _NoopRelay();

  @override
  Future<void> stopGateway({bool clearSession = false}) async {}

  @override
  Future<void> scheduleGatewayRevert(DateTime deadline) async {}

  @override
  Future<void> cancelGatewayRevert() async {}
}

class _CountingAdapter extends BaseAdapter {
  _CountingAdapter() : super(Logger('CountingAdapter'));

  int openChannelCalls = 0;
  List<Reader> readers = const [];

  @override
  Stream<EuiccPortState> get stateStream => const Stream.empty();

  @override
  bool get requiresRefresh => false;

  @override
  String? get lastAtr => '3B9F96801FC78031E073FE211B6573746B';

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => readers;

  @override
  Future<void> connect(Reader reader) async => updateConnectedReader(reader);

  @override
  Future<void> disconnect() async => updateConnectedReader(null);

  @override
  Future<Channel> openChannel({List<String>? aids}) async {
    openChannelCalls++;
    throw StateError('Should not open ISD-R channel while UI holds session');
  }

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async =>
      Uint8List.fromList([0x90, 0x00]);
}

class _SpyProfileControl implements RemoteProfileControl {
  _SpyProfileControl({required this.currentReaderId});

  String currentReaderId;
  int listReadersCalls = 0;

  List<RemoteProfileEntry> entries = [
    const RemoteProfileEntry(
      iccid: '8901000000000000001',
      rawIccid: '8901000000000000001',
      alias: 'SIM1 Primary',
      enabled: true,
    ),
    const RemoteProfileEntry(
      iccid: '8901000000000000002',
      rawIccid: '8901000000000000002',
      alias: 'SIM1 Temp OTP',
      enabled: false,
    ),
  ];

  @override
  String? get selectedReaderId => currentReaderId;

  @override
  int? get networkSlotIndex => 0;

  @override
  Stream<NetworkStatusUpdate> get networkUpdates => const Stream.empty();

  @override
  Future<void> refreshNetworkStatus() async {}

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async => entries;

  @override
  Future<void> enableProfile(String iccid) async {
    entries = entries
        .map(
          (e) => RemoteProfileEntry(
            iccid: e.iccid,
            rawIccid: e.rawIccid,
            alias: e.alias,
            enabled: e.iccid == iccid,
          ),
        )
        .toList();
  }

  @override
  Future<String> downloadProfile(
    String activationCode, {
    String? confirmationCode,
    void Function(String message)? onStatus,
  }) => throw UnimplementedError();

  @override
  Future<void> deleteProfile(String iccid) => throw UnimplementedError();

  @override
  Future<void> purgeSwitchNotifications() async {}

  @override
  Future<RemoteCardResourceInfo> getCardResourceInfo() async =>
      const RemoteCardResourceInfo();

  @override
  Future<void> renameProfile(String iccid, String nickname) =>
      throw UnimplementedError();

  @override
  Future<List<RemoteReaderEntry>> listReaders() async {
    listReadersCalls++;
    return [
      RemoteReaderEntry(
        id: currentReaderId,
        name: currentReaderId,
        selected: true,
      ),
    ];
  }

  @override
  Future<RemoteReaderEntry> selectReader(String selector) async {
    currentReaderId = selector;
    return RemoteReaderEntry(id: selector, name: selector, selected: true);
  }

  @override
  Future<bool> accelerateNetworkSearch() async => false;

  @override
  Future<Never?> vowifiStatus() async => null;

  @override
  Future<Never?> setVowifiEnabled(bool enabled) async => null;

  @override
  Future<Never?> setVowifiMode(dynamic mode) async => null;

  @override
  Future<Never?> setVowifiRoamingEnabled(bool enabled) async => null;

  @override
  Future<bool> reloadVowifi() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    while (ForegroundCardSession.isOpen) {
      ForegroundCardSession.end();
    }
    SharedPreferences.setMockInitialValues({});
    await AppSettings().init();
  });

  tearDown(() {
    while (ForegroundCardSession.isOpen) {
      ForegroundCardSession.end();
    }
  });

  test(
    'LpaRemoteProfileControl stands down and never opens competing ISD-R channel when UI holds ForegroundCardSession',
    () async {
      final adapter = _CountingAdapter();
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: adapter);
      adapter.readers = [reader];
      await AppSettings().setLastSelectedReader('omapi:SIM1');
      final control = LpaRemoteProfileControl(adapter: adapter);

      ForegroundCardSession.begin();
      try {
        final info = await control.getCardResourceInfo();
        expect(info.eid, isNull);
        await expectLater(
          control.listProfiles(),
          throwsA(isA<ReaderBusyException>()),
        );
        await expectLater(
          control.enableProfile('8901000000000000001'),
          throwsA(isA<ReaderBusyException>()),
        );
        expect(adapter.openChannelCalls, 0);
      } finally {
        ForegroundCardSession.end();
      }
    },
  );

  test(
    'cancelTemporarySessionForManualSwitch ignores manual switches on another reader and avoids probing chip mid-REFRESH',
    () async {
      final spyProfiles = _SpyProfileControl(currentReaderId: 'omapi:SIM1');
      final gateway = RemoteGatewayService(
        smsRelay: const _NoopRelay(),
        profiles: spyProfiles,
        listenPort: 0,
      );
      addTearDown(gateway.stop);

      await gateway.startLocalTemporarySwitch(
        '8901000000000000002',
        duration: const Duration(minutes: 5),
      );
      expect(gateway.hasActiveTemporarySession.value, isTrue);

      // Toggling a profile on SIM2 or a BLE reader must NOT cancel SIM1's temp session!
      final readsBeforeOtherReader = spyProfiles.listReadersCalls;
      await gateway.cancelTemporarySessionForManualSwitch(
        enabledIccid: '8999999999999999999',
        enabledAlias: 'BLE External Card',
        readerId: 'ble:ESTKme-Red',
        chipSelector: null,
      );
      expect(gateway.hasActiveTemporarySession.value, isTrue);
      expect(spyProfiles.listReadersCalls, readsBeforeOtherReader);

      // Manual switch on the SAME reader ('omapi:SIM1') with explicit chipSelector
      // cancels the temp session WITHOUT calling listReaders() mid-REFRESH!
      await gateway.cancelTemporarySessionForManualSwitch(
        enabledIccid: '8901000000000000002',
        enabledAlias: 'SIM1 Temp OTP',
        readerId: 'omapi:SIM1',
        chipSelector: 'estk:SE0',
      );
      expect(gateway.hasActiveTemporarySession.value, isFalse);
      expect(spyProfiles.listReadersCalls, readsBeforeOtherReader);
    },
  );
}
