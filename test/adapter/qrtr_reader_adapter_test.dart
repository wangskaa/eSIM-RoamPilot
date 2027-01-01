import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/qrtr/qrtr_reader_adapter.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:nlpa2/src/rust/api/modem.dart' as rust;
import 'package:nlpa2/utils/error_codes.dart';
import 'package:nlpa2/utils/hex_utils.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _usimAtrHex = '3B9F96801FC78031E073FE211B66746B6D6500900000';
const _estkAtrHex = '3B9F96801FC78031E073FE211B6573746B6D6520900075';
const _isdrAid = 'A0000005591010FFFFFFFF8900000100';

class _FakeModemSession implements rust.ModemSession {
  final List<rust.ModemSlot> slots;
  bool stallOpenChannel;
  bool stallCloseChannel;
  Completer<int>? pendingStalledOpen;
  int openChannelCalls = 0;
  final Map<int, Set<String>> supportedAidsBySlot;
  final List<String> closedSlotChannels = <String>[];
  bool _disposed = false;

  _FakeModemSession({
    required this.slots,
    this.stallOpenChannel = false,
    this.supportedAidsBySlot = const <int, Set<String>>{},
  }) : stallCloseChannel = false;

  @override
  void dispose() {
    _disposed = true;
  }

  @override
  bool get isDisposed => _disposed;

  @override
  Future<List<rust.ModemSlot>> state() async => slots;

  @override
  Future<int> openChannel({required int slot, required List<int> aid}) {
    openChannelCalls++;
    if (stallOpenChannel) {
      final c = Completer<int>();
      pendingStalledOpen = c;
      return c.future;
    }
    final aidHex = HexUtils.bytesToHex(Uint8List.fromList(aid)).toUpperCase();
    final allowed = supportedAidsBySlot[slot];
    if (allowed != null && !allowed.contains(aidHex)) {
      return Future<int>.error(StateError('AID $aidHex not on slot $slot'));
    }
    return Future<int>.value(1);
  }

  @override
  Future<void> closeChannel({required int slot, required int channel}) {
    if (stallCloseChannel) {
      return Completer<void>().future;
    }
    closedSlotChannels.add('$slot:$channel');
    return Future<void>.value();
  }

  @override
  Future<Uint8List> reset({required int slot}) async =>
      HexUtils.hexToBytes(_estkAtrHex);

  @override
  Future<Uint8List> transmit({
    required int slot,
    required int channel,
    required List<int> apdu,
  }) async => Uint8List.fromList(<int>[0x90, 0x00]);
}

class _TestableQrtrReaderAdapter extends QrtrReaderAdapter {
  _TestableQrtrReaderAdapter(this._session);

  final _FakeModemSession _session;

  @override
  Future<ModemSessionHandle> openSession(Reader reader) async =>
      ModemSessionHandle(session: _session, close: () async {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AppSettings().init();
  });

  group('QrtrReaderAdapter dual-SIM ATR, channel map & timeouts', () {
    test(
      'connect(qrtr:2) selects Slot 2 ESTK ATR instead of Slot 1 standard USIM ATR',
      () async {
        final session = _FakeModemSession(
          slots: <rust.ModemSlot>[
            rust.ModemSlot(
              slot: 1,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_usimAtrHex),
            ),
            rust.ModemSlot(
              slot: 2,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_estkAtrHex),
            ),
          ],
        );
        final adapter = _TestableQrtrReaderAdapter(session);
        final reader2 = Reader(id: 'qrtr:2', name: 'QRTR-2', source: adapter);

        await adapter.connect(reader2);

        expect(adapter.lastAtr?.toUpperCase(), equals(_estkAtrHex));
      },
    );

    test(
      'tracks channels by slot:channelNumber so a late chSlot1.close() does not kill live chSlot2 channel 1',
      () async {
        const aidSlot1 = 'A0000005591010FFFFFFFF8900000100';
        const aidSlot2 = 'A06573746B6D65FFFF4953442D522030';
        final session = _FakeModemSession(
          slots: <rust.ModemSlot>[
            rust.ModemSlot(
              slot: 1,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_usimAtrHex),
            ),
            rust.ModemSlot(
              slot: 2,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_estkAtrHex),
            ),
          ],
          supportedAidsBySlot: <int, Set<String>>{
            1: <String>{aidSlot1},
            2: <String>{aidSlot2},
          },
        );
        final adapter = _TestableQrtrReaderAdapter(session);

        await adapter.connect(
          Reader(id: 'qrtr:modem', name: 'QRTR', source: adapter),
        );
        final chSlot1 = await adapter.openChannel(
          aids: const <String>[aidSlot1],
        );
        // Opening chSlot2 auto-cleans 1:1 and opens 2:1 (both have channelNumber == 1).
        final chSlot2 = await adapter.openChannel(
          aids: const <String>[aidSlot2],
        );
        expect(session.closedSlotChannels, equals(<String>['1:1']));

        // A late finally { await chSlot1.close(); } must NOT close live 2:1!
        await chSlot1.close();
        expect(session.closedSlotChannels, equals(<String>['1:1']));

        // Now closing chSlot2 closes 2:1 cleanly.
        await chSlot2.close();
        expect(session.closedSlotChannels, equals(<String>['1:1', '2:1']));
      },
    );

    testWidgets(
      'openChannel and channel.close enforce commandTimeout without deadlocking runExclusive',
      (tester) async {
        final session = _FakeModemSession(
          slots: <rust.ModemSlot>[
            rust.ModemSlot(
              slot: 2,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_estkAtrHex),
            ),
          ],
          stallOpenChannel: true,
        );
        final adapter = _TestableQrtrReaderAdapter(session);
        final reader2 = Reader(id: 'qrtr:2', name: 'QRTR-2', source: adapter);

        await adapter.connect(reader2);

        Object? openError;
        unawaited(
          adapter
              .openChannel(aids: const <String>[_isdrAid])
              .then<void>((_) {}, onError: (Object e) => openError = e),
        );
        await tester.pump(const Duration(seconds: 41));
        expect(openError, isA<AppException>());

        // After openChannel times out, runExclusive must not remain deadlocked:
        session.stallOpenChannel = false;
        session.stallCloseChannel = true;
        final opened = await adapter.openChannel(
          aids: const <String>[_isdrAid],
        );

        var closeFinished = false;
        unawaited(opened.close().then((_) => closeFinished = true));
        await tester.pump(const Duration(seconds: 41));
        expect(closeFinished, isTrue);
      },
    );

    testWidgets(
      'same-slot channel reuse ignores stale close(), missing slot returns null ATR, and openChannel timeout fails fast with ERROR_CHANNEL_OPEN_FAILED & closes late QMI handle',
      (tester) async {
        // 1. Missing requested slot (qrtr:2 when modem reports only slot 1) must NOT borrow Slot 1's ATR.
        final missingSlotSession = _FakeModemSession(
          slots: <rust.ModemSlot>[
            rust.ModemSlot(
              slot: 1,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_usimAtrHex),
            ),
          ],
        );
        final missingSlotAdapter = _TestableQrtrReaderAdapter(
          missingSlotSession,
        );
        await missingSlotAdapter.connect(
          Reader(id: 'qrtr:2', name: 'QRTR-2', source: missingSlotAdapter),
        );
        expect(
          missingSlotAdapter.lastAtr,
          isNull,
          reason: 'qrtr:2 must not copy Slot 1 ATR when Slot 2 is absent',
        );

        // 2. Same-slot channel reuse: late chA.close() after chB reuses slot 2 channel 1 must NOT close chB.
        final reuseSession = _FakeModemSession(
          slots: <rust.ModemSlot>[
            rust.ModemSlot(
              slot: 2,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_estkAtrHex),
            ),
          ],
        );
        final reuseAdapter = _TestableQrtrReaderAdapter(reuseSession);
        await reuseAdapter.connect(
          Reader(id: 'qrtr:2', name: 'QRTR-2', source: reuseAdapter),
        );
        final chA = await reuseAdapter.openChannel(
          aids: const <String>[_isdrAid],
        );
        // Opening chB under ensureSingleChannel closes chA ('2:1') and opens chB ('2:1').
        final chB = await reuseAdapter.openChannel(
          aids: const <String>[_isdrAid],
        );
        expect(reuseSession.closedSlotChannels, equals(<String>['2:1']));

        // Stale finally { await chA.close(); } must be a no-op because '2:1' now belongs to chB!
        await chA.close();
        expect(reuseSession.closedSlotChannels, equals(<String>['2:1']));

        await chB.close();
        expect(reuseSession.closedSlotChannels, equals(<String>['2:1', '2:1']));

        // 3. Multi-AID openChannel timeout fails fast after 1 timeout (not 3 x 40s) with ERROR_CHANNEL_OPEN_FAILED,
        //    and auto-closes a late QMI channel response!
        final timeoutSession = _FakeModemSession(
          slots: <rust.ModemSlot>[
            rust.ModemSlot(
              slot: 2,
              present: true,
              ready: true,
              atr: HexUtils.hexToBytes(_estkAtrHex),
            ),
          ],
          stallOpenChannel: true,
        );
        final timeoutAdapter = _TestableQrtrReaderAdapter(timeoutSession);
        await timeoutAdapter.connect(
          Reader(id: 'qrtr:2', name: 'QRTR-2', source: timeoutAdapter),
        );

        Object? err;
        unawaited(
          timeoutAdapter
              .openChannel() // Uses multi-AID AppSettings().aids list
              .then<void>((_) {}, onError: (Object e) => err = e),
        );
        await tester.pump(const Duration(seconds: 41));
        expect(timeoutSession.openChannelCalls, equals(1));
        expect(
          err,
          isA<AppException>().having(
            (e) => e.code,
            'code',
            equals(AppErrorCode.ERROR_CHANNEL_OPEN_FAILED),
          ),
        );

        // Modem belatedly answers openChannel with channel 7 -> adapter must auto-close 2:7!
        timeoutSession.pendingStalledOpen!.complete(7);
        await tester.pump();
        expect(timeoutSession.closedSlotChannels, contains('2:7'));
      },
    );
  });
}
