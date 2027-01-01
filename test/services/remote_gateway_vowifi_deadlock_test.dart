import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/models/euicc_profile.dart';
import 'package:nlpa2/services/network_status_service.dart';
import 'package:nlpa2/services/profile_metadata_service.dart';
import 'package:nlpa2/services/remote_gateway_service.dart';
import 'package:nlpa2/services/remote_profile_controller.dart';
import 'package:nlpa2/services/sms_relay_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/vowifi/reader_lease.dart';
import 'package:nlpa2/vowifi/session_owner.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopSmsRelay extends SmsRelayService {
  const _NoopSmsRelay();

  @override
  Future<RemoteGatewayConfiguration> loadGatewayConfiguration() async =>
      const RemoteGatewayConfiguration(
        enabled: true,
        apiToken: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        telegramToken: null,
        telegramChatId: null,
        webhookEndpoint: null,
        webhookToken: null,
        canScheduleExactAlarms: false,
      );

  @override
  Future<void> startGateway() async {}

  @override
  Future<void> stopGateway({bool clearSession = false}) async {}

  @override
  Future<void> scheduleGatewayRevert(DateTime deadline) async {}

  @override
  Future<void> cancelGatewayRevert() async {}
}

class _StubLeaseAdapter extends BaseAdapter {
  _StubLeaseAdapter(String name) : super(Logger(name));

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
  Future<Channel> openChannel({List<String>? aids}) =>
      throw UnimplementedError('openChannel should not be reached while leased');

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async =>
      Uint8List.fromList([0x90, 0x00]);
}

class _LeaseAwareFakeProfileControl implements RemoteProfileControl {
  _LeaseAwareFakeProfileControl({
    required this.composite,
    required this.reader,
  });

  final _StubLeaseAdapter composite;
  final Reader reader;

  List<RemoteProfileEntry> entries = [
    const RemoteProfileEntry(
      iccid: '8985200000000000001',
      rawIccid: '8985200000000000001',
      alias: 'Home Primary',
      enabled: true,
    ),
    const RemoteProfileEntry(
      iccid: '8985200000000000002',
      rawIccid: '8985200000000000002',
      alias: 'Temp Roam OTP',
      enabled: false,
    ),
  ];

  @override
  String? get selectedReaderId => reader.id;

  @override
  int? get networkSlotIndex => 0;

  @override
  Stream<NetworkStatusUpdate> get networkUpdates => const Stream.empty();

  @override
  Future<void> refreshNetworkStatus() async {}

  @override
  Future<List<RemoteProfileEntry>> listProfiles() async {
    // Reproduces real LpaRemoteProfileControl._readProfiles waiting on
    // CompositeAdapter.runExclusive(wait: true).
    return composite.runExclusive(() async => List<RemoteProfileEntry>.of(entries));
  }

  @override
  Future<void> enableProfile(String iccid) async {
    await composite.runExclusive(() async {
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
    });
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
      const RemoteCardResourceInfo(eid: '89049032000001234567890123456789');

  @override
  Future<void> renameProfile(String iccid, String nickname) =>
      throw UnimplementedError();

  @override
  Future<List<RemoteReaderEntry>> listReaders() async => [
    RemoteReaderEntry(id: reader.id, name: reader.name, selected: true),
  ];

  @override
  Future<RemoteReaderEntry> selectReader(String selector) async =>
      RemoteReaderEntry(id: reader.id, name: reader.name, selected: true);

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
    SharedPreferences.setMockInitialValues({});
    await AppSettings().init();
    LpaRemoteProfileControl.clearAllLiveReaderSnapshots();
  });

  test(
    'LpaRemoteProfileControl read-only queries do not deadlock when VoWifiReaderLease holds adapter lock',
    () async {
      final composite = _StubLeaseAdapter('Composite');
      final source = _StubLeaseAdapter('OmapiSource');
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: source);
      composite.readers = [reader];
      source.readers = [reader];
      composite.updateConnectedReader(reader);
      source.updateConnectedReader(reader);
      await AppSettings().setLastSelectedReader('omapi:SIM1');

      final lease = await VoWifiReaderLease.acquire(composite, reader);
      try {
        final control = LpaRemoteProfileControl(adapter: composite);

        // Must complete fast instead of deadlocking forever on runExclusive!
        final resource = await control.getCardResourceInfo().timeout(
          const Duration(milliseconds: 800),
        );
        expect(resource.eid, isNull);

        final readers = await control.listReaders().timeout(
          const Duration(milliseconds: 800),
        );
        expect(readers.any((r) => r.id == 'omapi:SIM1'), isTrue);

        await expectLater(
          control.listProfiles().timeout(const Duration(milliseconds: 800)),
          throwsA(isA<ReaderBusyException>()),
        );

        await expectLater(
          control
              .selectReader('estk:SE1')
              .timeout(const Duration(milliseconds: 800)),
          throwsA(isA<ReaderBusyException>()),
        );
      } finally {
        await lease.close();
      }
    },
  );

  test(
    'RemoteGatewayService runKeepAliveNow releases active VoWiFi lease before querying profiles',
    () async {
      final composite = _StubLeaseAdapter('Composite');
      final source = _StubLeaseAdapter('OmapiSource');
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: source);
      composite.readers = [reader];
      source.readers = [reader];
      composite.updateConnectedReader(reader);
      source.updateConnectedReader(reader);

      VoWifiReaderLease? activeLease = await VoWifiReaderLease.acquire(
        composite,
        reader,
      );
      final releaseCalls = <bool>[];
      final profiles = _LeaseAwareFakeProfileControl(
        composite: composite,
        reader: reader,
      );
      final gateway = RemoteGatewayService(
        smsRelay: const _NoopSmsRelay(),
        profiles: profiles,
        listenPort: 0,
        voWifiLeaseReleaserOverride: ({
          required bool preserveAutoRestore,
          String? targetReaderId,
        }) async {
          releaseCalls.add(preserveAutoRestore);
          final lease = activeLease;
          activeLease = null;
          await lease?.close();
        },
      );

      try {
        await gateway.start();
        final res = await gateway
            .runKeepAliveNow('8985200000000000002')
            .timeout(const Duration(seconds: 2));
        expect(res['keepAlive'], isTrue);
        expect(res['state'], 'waiting_for_service');
        expect(releaseCalls, isNotEmpty);
        expect(releaseCalls.first, isTrue);
      } finally {
        await activeLease?.close();
        await gateway.stop();
      }
    },
  );

  test(
    'RemoteGatewayService temporary switch and 5-min revert release active VoWiFi lease before querying profiles',
    () async {
      final composite = _StubLeaseAdapter('Composite');
      final source = _StubLeaseAdapter('OmapiSource');
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: source);
      composite.readers = [reader];
      source.readers = [reader];
      composite.updateConnectedReader(reader);
      source.updateConnectedReader(reader);

      VoWifiReaderLease? activeLease = await VoWifiReaderLease.acquire(
        composite,
        reader,
      );
      final releaseCalls = <bool>[];

      final profiles = _LeaseAwareFakeProfileControl(
        composite: composite,
        reader: reader,
      );
      final gateway = RemoteGatewayService(
        smsRelay: const _NoopSmsRelay(),
        profiles: profiles,
        listenPort: 0,
        voWifiLeaseReleaserOverride: ({
          required bool preserveAutoRestore,
          String? targetReaderId,
        }) async {
          releaseCalls.add(preserveAutoRestore);
          final lease = activeLease;
          activeLease = null;
          await lease?.close();
        },
      );

      try {
        final switched = await gateway
            .startLocalTemporarySwitch(
              '8985200000000000002',
              duration: const Duration(minutes: 5),
            )
            .timeout(const Duration(seconds: 2));
        expect(switched['target'], 'Temp Roam OTP');
        expect(releaseCalls, [true]);

        // Simulate user turning VoWiFi back on during the 5-min temp window,
        // then 5-min revert firing while lease is held again!
        activeLease = await VoWifiReaderLease.acquire(composite, reader);
        final reverted = await gateway
            .revertProfile()
            .timeout(const Duration(seconds: 2));
        expect(reverted['state'], 'reverted');
        expect(releaseCalls, [true, true]);
      } finally {
        await activeLease?.close();
        await gateway.stop();
      }
    },
  );

  test(
    'Telegram /list and LpaRemoteProfileControl.listProfiles succeed without control_error while VoWifiReaderLease is active and UI synced profiles',
    () async {
      final composite = _StubLeaseAdapter('Composite');
      final source = _StubLeaseAdapter('OmapiSource');
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: source);
      composite.readers = [reader];
      source.readers = [reader];
      composite.updateConnectedReader(reader);
      source.updateConnectedReader(reader);
      await AppSettings().setLastSelectedReader('omapi:SIM1');
      await AppSettings().savePersistedEid(
        'omapi:SIM1',
        '89049032005008882600033148712345',
      );

      // Simulate ProfilesScreen having loaded the reader's profiles into
      // VoWifiSessionOwner before user enabled Wi-Fi Calling.
      VoWifiSessionOwner.instance.syncReaderProfiles('omapi:SIM1', const [
        (
          iccid: '8937200000000000001',
          alias: '乌龟 (+372)',
          enabled: true,
        ),
        (
          iccid: '8944200000000000002',
          alias: 'UK VOXI (+44)',
          enabled: false,
        ),
      ]);
      addTearDown(() {
        VoWifiSessionOwner.instance.syncReaderProfiles('omapi:SIM1', const []);
      });

      final lease = await VoWifiReaderLease.acquire(composite, reader);
      final control = LpaRemoteProfileControl(adapter: composite);
      final gateway = RemoteGatewayService(
        smsRelay: const _NoopSmsRelay(),
        profiles: control,
        listenPort: 0,
      );
      try {
        await gateway.start();
        final listed = await control.listProfiles().timeout(
          const Duration(milliseconds: 800),
        );
        expect(listed, hasLength(2));
        expect(listed.first.alias, '乌龟 (+372)');
        expect(listed.first.enabled, isTrue);

        final resource = await control.getCardResourceInfo().timeout(
          const Duration(milliseconds: 800),
        );
        expect(resource.eid, '89049032005008882600033148712345');

        final reply = await gateway.handleTelegramUpdateForTesting({
          'update_id': 9101,
          'message': {
            'message_id': 501,
            'chat': {'id': 10000001, 'type': 'private'},
            'from': {'id': 10000001, 'is_bot': false},
            'text': '/list',
          },
        }, '10000001');
        expect(reply, isNotNull);
        final text = '${reply!['text'] ?? ''}';
        expect(text, contains('卡片矩阵'));
        expect(text, contains('乌龟'));
        expect(text, isNot(contains('control_error')));
      } finally {
        await gateway.stop();
        await lease.close();
      }
    },
  );

  test(
    'primeLiveReaderSnapshot isolates SE0 and SE1 chips and preserves NVRAM telemetry under VoWifiReaderLease',
    () async {
      const se0Aid = 'A06573746B6D65FFFF4953442D522030';
      const se1Aid = 'A06573746B6D65FFFF4953442D522031';
      final composite = _StubLeaseAdapter('Composite');
      final source = _StubLeaseAdapter('OmapiSource');
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: source);
      composite.readers = [reader];
      source.readers = [reader];
      composite.updateConnectedReader(reader);
      source.updateConnectedReader(reader);
      await AppSettings().setLastSelectedReader('omapi:SIM1');

      LpaRemoteProfileControl.primeLiveReaderSnapshot(
        readerId: 'omapi:SIM1',
        workingAid: null, // Standard ISD-R opens SE0
        eid: '89049032005008882600033148710000',
        freeNonVolatileMemoryBytes: 312000,
        freeVolatileMemoryBytes: 16000,
        isEstkMax: true,
        profiles: [
          EuiccProfile(
            iccid: '8937200000000000001',
            rawIccid: '8937200000000000001F',
            enabled: true,
            serviceProviderName: 'Elisa EE',
            name: 'Elisa',
            nickname: 'SE0 乌龟',
          ),
        ],
      );
      LpaRemoteProfileControl.primeLiveReaderSnapshot(
        readerId: 'omapi:SIM1',
        workingAid: se1Aid,
        eid: '89049032005008882600033148710001',
        freeNonVolatileMemoryBytes: 420000,
        freeVolatileMemoryBytes: 18000,
        isEstkMax: true,
        profiles: [
          EuiccProfile(
            iccid: '8944200000000000009',
            rawIccid: '8944200000000000009F',
            enabled: false,
            serviceProviderName: 'VOXI',
            name: 'VOXI UK',
            nickname: 'SE1 英国备份',
          ),
        ],
      );

      final lease = await VoWifiReaderLease.acquire(composite, reader);
      try {
        final control = LpaRemoteProfileControl(adapter: composite);

        // Default / SE0 selection reads SE0 snapshot even if preferredEstkAid is explicit SE0
        await AppSettings().setPreferredEstkAid(
          'omapi:SIM1',
          composite.lastAtr!,
          se0Aid,
        );
        final se0Profiles = await control.listProfiles();
        expect(se0Profiles.single.alias, 'SE0 乌龟');
        expect(se0Profiles.single.rawIccid, '8937200000000000001F');
        final se0Res = await control.getCardResourceInfo();
        expect(se0Res.eid, '89049032005008882600033148710000');
        expect(se0Res.freeNonVolatileMemoryBytes, 312000);

        // Switching persisted preference to SE1 reads SE1 snapshot without mixing SE0
        await AppSettings().setPreferredEstkAid(
          'omapi:SIM1',
          composite.lastAtr!,
          se1Aid,
        );
        final se1Profiles = await control.listProfiles();
        expect(se1Profiles.single.alias, 'SE1 英国备份');
        final se1Res = await control.getCardResourceInfo();
        expect(se1Res.eid, '89049032005008882600033148710001');
        expect(se1Res.freeNonVolatileMemoryBytes, 420000);
      } finally {
        await lease.close();
      }
    },
  );

  test(
    'cold-boot headless VoWiFi auto-restore falls back to persisted ProfileMetadata by EID when UI never opened',
    () async {
      const persistedEid = '89049032005008882600033148799999';
      final composite = _StubLeaseAdapter('Composite');
      final source = _StubLeaseAdapter('OmapiSource');
      final reader = Reader(id: 'omapi:SIM1', name: 'SIM 1', source: source);
      composite.readers = [reader];
      source.readers = [reader];
      composite.updateConnectedReader(reader);
      source.updateConnectedReader(reader);
      await AppSettings().setLastSelectedReader('omapi:SIM1');
      await AppSettings().savePersistedEid('omapi:SIM1', persistedEid);

      // VoWifiService verified the active SIM ICCID during cold-boot readCard:
      VoWifiSessionOwner.instance.reportVerifiedSimActiveIccid(
        'omapi:SIM1',
        '8985200000000000777',
      );
      addTearDown(() {
        VoWifiSessionOwner.instance.syncReaderProfiles('omapi:SIM1', const []);
      });

      final lease = await VoWifiReaderLease.acquire(composite, reader);
      try {
        final control = LpaRemoteProfileControl(
          adapter: composite,
          metadataLoader: () async => [
            ProfileMetadata(
              iccid: '8985200000000000666',
              nickname: 'ClubSim 历史激活',
              enabled: true, // stale DB flag before switch
              lastSeen: DateTime(2027, 1, 1, 10),
              eid: persistedEid,
            ),
            ProfileMetadata(
              iccid: '8985200000000000777',
              nickname: 'CSL 当前驻网',
              enabled: false, // VoWiFi verified this one is actually active!
              lastSeen: DateTime(2027, 1, 1, 11),
              eid: persistedEid,
            ),
            ProfileMetadata(
              iccid: '8944000000000000888',
              nickname: 'Other Card Chip',
              enabled: true,
              lastSeen: DateTime(2027, 1, 1, 12),
              eid: '89049032000000000000000000000000',
            ),
          ],
        );

        final profiles = await control.listProfiles();
        expect(profiles, hasLength(2));
        final active = profiles.singleWhere((p) => p.enabled);
        expect(active.iccid, '8985200000000000777');
        expect(active.alias, 'CSL 当前驻网');
      } finally {
        await lease.close();
      }
    },
  );
}
