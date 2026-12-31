import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/utils/error_codes.dart';
import 'package:nlpa2/utils/hex_utils.dart';
import 'package:nlpa2/vowifi/apdu_exchange.dart';
import 'package:nlpa2/vowifi/omapi_apdu_bridge.dart';

void main() {
  test('preserves exact commands and reassembles GET RESPONSE data', () async {
    final sent = <List<int>>[];
    final replies = [
      [1, 2, 0x61, 2],
      [3, 0x61, 1],
      [4, 0x90, 0],
    ];
    final exchange = VoWifiApduExchange((command) async {
      sent.add(command.toList());
      return Uint8List.fromList(replies.removeAt(0));
    });
    expect(await exchange.exchange(['00b0000009']), ['010203049000']);
    expect(sent, [
      [0, 0xb0, 0, 0, 9],
      [0, 0xc0, 0, 0, 2],
      [0, 0xc0, 0, 0, 1],
    ]);
  });

  test('corrects Le on 6C without changing case 4 command data', () async {
    final sent = <List<int>>[];
    final exchange = VoWifiApduExchange((command) async {
      sent.add(command.toList());
      return Uint8List.fromList(sent.length == 1 ? [0x6c, 3] : [0x90, 0]);
    });
    await exchange.exchange(['00a40000023f0000']);
    expect(sent.last, [0, 0xa4, 0, 0, 2, 0x3f, 0, 3]);
  });

  test('bounds continuation loops', () async {
    var count = 0;
    final exchange = VoWifiApduExchange((_) async {
      count++;
      return Uint8List.fromList([0x61, 0]);
    });
    await expectLater(exchange.exchange(['00b0000009']), throwsStateError);
    expect(count, 32);
  });

  test('aborts the batch after a failed status word', () async {
    var count = 0;
    final exchange = VoWifiApduExchange((_) async {
      count++;
      return Uint8List.fromList([0x69, 0x82]);
    });
    await expectLater(
      exchange.exchange(['00a40000023f00', '00b0000009']),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'SIM status 6982',
        ),
      ),
    );
    expect(count, 1);
  });

  test('rejects malformed commands before sending any APDU', () async {
    var count = 0;
    final exchange = VoWifiApduExchange((_) async {
      count++;
      return Uint8List.fromList([0x90, 0]);
    });
    await expectLater(
      exchange.exchange(['00b0000009', 'bad']),
      throwsFormatException,
    );
    expect(count, 0);
  });

  test('rejects stale reader generations', () async {
    var count = 0;
    final exchange = VoWifiApduExchange((_) async {
      count++;
      return Uint8List.fromList([0x90, 0]);
    }, isCurrent: () => false);
    await expectLater(exchange.exchange(['00b0000009']), throwsStateError);
    expect(count, 0);
  });

  test(
    'OmapiVoWifiApduBridge opens fresh handle after USIM-only ISIM probe failure',
    () async {
      final adapter = _FakeUsimOnlyOmapiAdapter();
      final bridge = OmapiVoWifiApduBridge(
        adapter,
        fallbackIccid: '894920200000001057',
      );

      // 1. EF_DIR record 1 probes USIM (succeeds) and ISIM (fails & invalidates handle).
      final dir1 = await bridge.exchange([
        '00A40004023F00',
        '00A40004022F00',
        '00B2010426',
      ]);
      expect(dir1.last.toUpperCase(), endsWith('9000'));

      // 2. EF_ICCID read navigates logical channel to MF (2FE2) and succeeds.
      final iccid = await bridge.exchange([
        '00A40004023F00',
        '00A40004022FE2',
        '00B000000A',
      ]);
      expect(iccid.last.toUpperCase(), '989402020000000175F09000');

      // 3. Subsequent USIM EF_IMSI read must re-enter ADF_USIM (not stay in MF -> 6A82).
      final imsi = await bridge.exchange([
        '00A4040407A0000000871002',
        '00A40004026F07',
        '00B0000009',
      ]);
      expect(imsi.last.toUpperCase(), '0829262010203040509000');
    },
  );
}

class _FakeUsimOnlyOmapiAdapter extends OmapiAdapter {
  int _nextId = 0;
  int fastIsimProbeCount = 0;
  final Set<int> _invalidatedHandles = <int>{};

  @override
  Future<Uint8List?> probeOptionalAid(String aidHex) async {
    if (aidHex.toUpperCase().startsWith('A0000000871004')) {
      fastIsimProbeCount += 1;
      return null;
    }
    return Uint8List.fromList([0x90, 0x00]);
  }

  @override
  Future<Channel> openChannel({List<String>? aids}) async {
    final id = ++_nextId;
    return _FakeUsimOnlyChannel(this, id);
  }
}

class _FakeUsimOnlyChannel extends BaseChannel {
  _FakeUsimOnlyChannel(this._fakeAdapter, int id) : super(_fakeAdapter, id);

  final _FakeUsimOnlyOmapiAdapter _fakeAdapter;
  bool _closed = false;
  String _currentDf = 'NONE';
  int _selectedEf = 0;

  @override
  Future<void> close() async {
    _closed = true;
  }

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async {
    if (_closed || _fakeAdapter._invalidatedHandles.contains(channelNumber)) {
      throw AppException(
        AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
        message: 'OMAPI channel handle $channelNumber is stale',
      );
    }
    // 00 A4 08 04 02 2F E2 (SELECT by path from MF -> moves current DF to MF)
    if (apdu.length >= 7 &&
        apdu[1] == 0xA4 &&
        apdu[2] == 0x08 &&
        apdu[5] == 0x2F &&
        apdu[6] == 0xE2) {
      _currentDf = 'MF';
      _selectedEf = 0x2FE2;
      return Uint8List.fromList([0x90, 0x00]);
    }
    if (apdu.length >= 7 &&
        apdu[1] == 0xA4 &&
        apdu[5] == 0x6F &&
        apdu[6] == 0x07) {
      if (_currentDf != 'ADF_USIM') {
        return Uint8List.fromList([0x6A, 0x82]);
      }
      _selectedEf = 0x6F07;
      return Uint8List.fromList([0x90, 0x00]);
    }
    if (apdu.length == 5 && apdu[1] == 0xB0) {
      if (_selectedEf == 0x2FE2) {
        return HexUtils.hexToBytes('989402020000000175F09000');
      }
      return HexUtils.hexToBytes('0829262010203040509000');
    }
    return Uint8List.fromList([0x90, 0x00]);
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
    if (_closed || _fakeAdapter._invalidatedHandles.contains(channelNumber)) {
      throw AppException(
        AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
        message: 'OMAPI channel handle $channelNumber is stale',
      );
    }
    if (ins == 0xA4 && p1 == 0x04 && data != null) {
      final aid = HexUtils.bytesToHexUpper(data);
      if (aid.startsWith('A0000000871004')) {
        // Simulate OmapiAdapter retry cleanup invalidating active handle tokens.
        for (var i = 1; i <= _fakeAdapter._nextId; i++) {
          _fakeAdapter._invalidatedHandles.add(i);
        }
        throw AppException(
          AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED,
          message: 'ISIM AID not found',
        );
      }
      _currentDf = 'ADF_USIM';
      return Uint8List.fromList([0x90, 0x00]);
    }
    return super.transmit(cla, ins, p1, p2, data, le);
  }
}
