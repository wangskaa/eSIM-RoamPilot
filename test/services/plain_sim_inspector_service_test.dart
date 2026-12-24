import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:nlpa2/adapter/euicc_adapter.dart';
import 'package:nlpa2/adapter/omapi/omapi_adapter.dart';
import 'package:nlpa2/services/plain_sim_inspector_service.dart';

void main() {
  group('PlainSimInspectorService binary decoders', () {
    test('decodes ICCID, IMSI, MCC/MNC (2-digit UK and 3-digit US), SPN, and MSISDN', () {
      // ICCID 8944151234567890123F
      final iccidBytes = Uint8List.fromList([
        0x98, 0x44, 0x51, 0x21, 0x43, 0x65, 0x87, 0x09, 0x21, 0xF3,
      ]);
      expect(
        PlainSimInspectorService.decodeBcdSwapped(iccidBytes),
        '8944151234567890123',
      );

      // UK VOXI IMSI: 234150123456789 (length=8, first byte=0x29 -> first digit 2)
      final ukImsiBytes = Uint8List.fromList([
        0x08, 0x29, 0x43, 0x51, 0x10, 0x32, 0x54, 0x76, 0x98,
      ]);
      final ukImsi = PlainSimInspectorService.decodeImsi(ukImsiBytes);
      expect(ukImsi, '234150123456789');
      final ukPlmn = PlainSimInspectorService.extractMccMncFromImsi(ukImsi!);
      expect(ukPlmn?.mcc, '234');
      expect(ukPlmn?.mnc, '15');

      // US T-Mobile IMSI: 310260123456789 (3-digit MNC 260)
      final usPlmn = PlainSimInspectorService.extractMccMncFromImsi(
        '310260123456789',
      );
      expect(usPlmn?.mcc, '310');
      expect(usPlmn?.mnc, '260');

      // EF_SPN: display byte 0x00 + "VOXI" + 0xFF padding
      final spnBytes = Uint8List.fromList([
        0x00, 0x56, 0x4F, 0x58, 0x49, 0xFF, 0xFF, 0xFF,
      ]);
      expect(PlainSimInspectorService.decodeSpn(spnBytes), 'VOXI');

      // EF_MSISDN (28-byte record, last 14 bytes hold +447700900123)
      final msisdnRec = Uint8List(28)..fillRange(0, 28, 0xFF);
      final tail = [0x07, 0x91, 0x44, 0x77, 0x00, 0x09, 0x10, 0x32];
      for (var i = 0; i < tail.length; i++) {
        msisdnRec[14 + i] = tail[i];
      }
      expect(
        PlainSimInspectorService.decodeMsisdnRecord(msisdnRec),
        '+447700900123',
      );
    });

    test('parses ETSI FCP template and decodes GSM-7 & UCS-2 EF_SMS records', () {
      // FCP with 0x82 record length 176 (0x00B0) and 25 records (0x19)
      final fcp = Uint8List.fromList([
        0x62, 0x0B,
        0x82, 0x05, 0x42, 0x21, 0x00, 0xB0, 0x19,
        0x80, 0x02, 0x11, 0x30,
      ]);
      final meta = PlainSimInspectorService.parseSelectMeta(fcp);
      expect(meta.recordLength, 176);
      expect(meta.recordCount, 25);
      expect(meta.fileSize, 0x1130);

      // GSM 7-bit SMS-DELIVER:
      // status=0x01 (read incoming), smscLen=0x00, MTI=0x04,
      // OA: 4 digits (2 bytes) +91 -> "+4477", PID=0x00, DCS=0x00 (GSM-7),
      // SCTS: 2026-12-23 18:30:00, UDL=5 ("Hello" = C8 32 9B FD 06)
      final gsm7Record = Uint8List(176)..fillRange(0, 176, 0xFF);
      final gsm7Pdu = [
        0x01, // status: read received
        0x00, // SMSC length 0
        0x04, // SMS-DELIVER
        0x04, 0x91, 0x44, 0x77, // OA: +4477
        0x00, // PID
        0x00, // DCS: GSM 7-bit
        0x62, 0x21, 0x32, 0x81, 0x03, 0x00, 0x00, // SCTS: 26-12-23 18:30:00
        0x05, // UDL: 5 septets
        0xC8, 0x32, 0x9B, 0xFD, 0x06, // "Hello"
      ];
      gsm7Record.setRange(0, gsm7Pdu.length, gsm7Pdu);
      final decoded7 = PlainSimInspectorService.decodeEfSmsRecord(1, gsm7Record);
      expect(decoded7, isNotNull);
      expect(decoded7!.peer, '+4477');
      expect(decoded7.body, 'Hello');
      expect(decoded7.isRead, isTrue);
      expect(decoded7.timestamp, DateTime(2026, 12, 23, 18, 30, 0));

      // UCS-2 SMS-DELIVER ("你好" = 0x4F60 0x597D)
      final ucs2Record = Uint8List(176)..fillRange(0, 176, 0xFF);
      final ucs2Pdu = [
        0x03, // unread incoming
        0x00,
        0x04,
        0x04, 0x91, 0x68, 0x31, // +8613
        0x00,
        0x08, // UCS-2
        0x62, 0x21, 0x32, 0x81, 0x03, 0x00, 0x00,
        0x04, // 4 bytes
        0x4F, 0x60, 0x59, 0x7D,
      ];
      ucs2Record.setRange(0, ucs2Pdu.length, ucs2Pdu);
      final decodedUcs2 = PlainSimInspectorService.decodeEfSmsRecord(2, ucs2Record);
      expect(decodedUcs2, isNotNull);
      expect(decodedUcs2!.peer, '+8613');
      expect(decodedUcs2.body, '你好');
      expect(decodedUcs2.isRead, isFalse);

      // Free slot returns null
      final freeRecord = Uint8List(176)..fillRange(0, 176, 0xFF);
      freeRecord[0] = 0x00;
      expect(PlainSimInspectorService.decodeEfSmsRecord(3, freeRecord), isNull);
    });
  });

  group('PlainSimInspectorService reader inspection', () {
    test('rejects OMAPI and inspects mocked VOXI USIM + EF_SMS + delete', () async {
      final omapi = _FakeOmapi();
      final omapiReader = Reader(id: 'omapi:1', name: 'OMAPI', source: omapi);
      const service = PlainSimInspectorService();
      await expectLater(
        service.inspect(omapi, omapiReader),
        throwsUnsupportedError,
      );

      final adapter = _MockSimAdapter();
      final reader = Reader(id: 'ccid:1', name: 'USB CCID', source: adapter);
      final details = await service.inspect(adapter, reader);
      expect(details.iccid, '8944151234567890123');
      expect(details.imsi, '234150123456789');
      expect(details.mcc, '234');
      expect(details.mnc, '15');
      expect(details.spn, 'VOXI');
      expect(details.msisdn, '+447700900123');
      expect(details.hasUsim, isTrue);
      expect(details.hasIsim, isTrue);
      expect(details.matchedCarrier?.carrierName, 'Vodafone UK');
      expect(details.storedSms, hasLength(1));
      expect(details.storedSms.first.body, 'Hello');

      final deleted = await service.deleteStoredSms(adapter, reader, 1);
      expect(deleted, isTrue);
      expect(adapter.deletedRecords, [1]);
    });
  });
}

class _FakeOmapi extends OmapiAdapter {
  @override
  bool get supportsRawApdu => true;
}

class _MockSimAdapter extends BaseAdapter {
  _MockSimAdapter() : super(Logger('MockSimAdapter'));

  String _selected = '';
  final List<int> deletedRecords = [];

  @override
  String? get lastAtr => '3B9F96801FC78031E073FE211B64';

  @override
  Future<List<Reader>> listReaders({bool force = false}) async => [];

  @override
  Future<void> connect(Reader reader) async => updateConnectedReader(reader);

  @override
  Future<void> disconnect() async => updateConnectedReader(null);

  @override
  Future<Channel> openChannel({List<String>? aids}) =>
      throw UnimplementedError();

  @override
  Stream<EuiccPortState> get stateStream => const Stream.empty();

  @override
  bool get requiresRefresh => false;

  @override
  Future<Uint8List> sendRawApdu(Uint8List apdu) async {
    final ins = apdu[1];
    // SELECT
    if (ins == 0xA4) {
      if (apdu[2] == 0x04) {
        // AID select (USIM or ISIM)
        _selected = apdu[11] == 0x04 ? 'ISIM' : 'USIM';
        return Uint8List.fromList([0x90, 0x00]);
      }
      final fid = (apdu[5] << 8) | apdu[6];
      _selected = fid.toRadixString(16).toUpperCase().padLeft(4, '0');
      if (_selected == '6F3C') {
        // FCP: recordLength=176, recordCount=2
        return Uint8List.fromList([
          0x62, 0x07, 0x82, 0x05, 0x42, 0x21, 0x00, 0xB0, 0x02,
          0x90, 0x00,
        ]);
      }
      if (_selected == '6F40') {
        return Uint8List.fromList([
          0x62, 0x07, 0x82, 0x05, 0x42, 0x21, 0x00, 0x1C, 0x01,
          0x90, 0x00,
        ]);
      }
      return Uint8List.fromList([0x90, 0x00]);
    }
    // READ BINARY
    if (ins == 0xB0) {
      if (_selected == '2FE2') {
        return Uint8List.fromList([
          0x98, 0x44, 0x51, 0x21, 0x43, 0x65, 0x87, 0x09, 0x21, 0xF3,
          0x90, 0x00,
        ]);
      }
      if (_selected == '6F07') {
        return Uint8List.fromList([
          0x08, 0x29, 0x43, 0x51, 0x10, 0x32, 0x54, 0x76, 0x98,
          0x90, 0x00,
        ]);
      }
      if (_selected == '6F46') {
        return Uint8List.fromList([
          0x00, 0x56, 0x4F, 0x58, 0x49, ...List.filled(12, 0xFF),
          0x90, 0x00,
        ]);
      }
    }
    // READ RECORD
    if (ins == 0xB2) {
      final recIdx = apdu[2];
      if (_selected == '6F40') {
        final rec = Uint8List(28)..fillRange(0, 28, 0xFF);
        final tail = [0x07, 0x91, 0x44, 0x77, 0x00, 0x09, 0x10, 0x32];
        rec.setRange(14, 14 + tail.length, tail);
        return Uint8List.fromList([...rec, 0x90, 0x00]);
      }
      if (_selected == '6F3C') {
        final rec = Uint8List(176)..fillRange(0, 176, 0xFF);
        if (recIdx == 1) {
          final pdu = [
            0x01, 0x00, 0x04, 0x04, 0x91, 0x44, 0x77, 0x00, 0x00,
            0x62, 0x21, 0x32, 0x81, 0x03, 0x00, 0x00,
            0x05, 0xC8, 0x32, 0x9B, 0xFD, 0x06,
          ];
          rec.setRange(0, pdu.length, pdu);
        } else {
          rec[0] = 0x00;
        }
        return Uint8List.fromList([...rec, 0x90, 0x00]);
      }
    }
    // UPDATE RECORD
    if (ins == 0xDC && _selected == '6F3C') {
      deletedRecords.add(apdu[2]);
      return Uint8List.fromList([0x90, 0x00]);
    }
    return Uint8List.fromList([0x6A, 0x82]);
  }
}
