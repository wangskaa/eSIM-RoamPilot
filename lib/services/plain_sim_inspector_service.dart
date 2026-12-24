import 'dart:typed_data';

import '../adapter/euicc_adapter.dart';
import '../data/carrier_directory.dart';
import 'sim_pin_service.dart';

/// A single decoded SMS record stored inside the SIM chip's `EF_SMS` (`6F3C`).
class SimStoredSms {
  const SimStoredSms({
    required this.recordIndex,
    required this.statusByte,
    required this.direction,
    required this.isRead,
    required this.peer,
    required this.body,
    this.timestamp,
    required this.rawHex,
  });

  final int recordIndex;
  final int statusByte;
  final String direction; // 'incoming' | 'outgoing' | 'unknown'
  final bool isRead;
  final String peer;
  final String body;
  final DateTime? timestamp;
  final String rawHex;
}

/// Diagnostic snapshot read from a physical USIM/SIM card over an external reader.
class PlainSimDetails {
  const PlainSimDetails({
    this.iccid,
    this.imsi,
    this.mcc,
    this.mnc,
    this.spn,
    this.msisdn,
    this.hasUsim = false,
    this.hasIsim = false,
    this.atr,
    this.matchedCarrier,
    this.smsSlotsTotal = 0,
    this.storedSms = const [],
    this.pinRequired = false,
    this.warnings = const [],
  });

  final String? iccid;
  final String? imsi;
  final String? mcc;
  final String? mnc;
  final String? spn;
  final String? msisdn;
  final bool hasUsim;
  final bool hasIsim;
  final String? atr;
  final CarrierReferenceEntry? matchedCarrier;
  final int smsSlotsTotal;
  final List<SimStoredSms> storedSms;
  final bool pinRequired;
  final List<String> warnings;

  String? get plmn =>
      (mcc != null && mnc != null) ? '$mcc$mnc' : null;
}

/// Pure ISO 7816-4 / ETSI TS 102.221 / 3GPP TS 31.102 / TS 23.040 inspector for
/// plain physical SIM / USIM cards inserted in external USB CCID or BLE readers.
class PlainSimInspectorService {
  const PlainSimInspectorService();

  static const _usimAidPrefix = [0xA0, 0x00, 0x00, 0x00, 0x87, 0x10, 0x02];
  static const _isimAidPrefix = [0xA0, 0x00, 0x00, 0x00, 0x87, 0x10, 0x04];

  static const String _gsm7Basic =
      '@£\$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ\u001BÆæßÉ !"#¤%&\'()*+,-./0123456789:;<=>?¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà';

  static const Map<int, String> _gsm7Ext = {
    0x0A: '\f',
    0x14: '^',
    0x28: '{',
    0x29: '}',
    0x2F: '\\',
    0x3C: '[',
    0x3D: '~',
    0x3E: ']',
    0x40: '|',
    0x65: '€',
  };

  /// Decodes nibble-swapped BCD digits (used by `EF_ICCID`, `EF_IMSI`, BCD numbers).
  static String decodeBcdSwapped(Uint8List bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      final low = b & 0x0F;
      final high = (b >> 4) & 0x0F;
      if (low <= 9) {
        buf.write(low);
      } else if (low == 0x0A) {
        buf.write('*');
      } else if (low == 0x0B) {
        buf.write('#');
      } else if (low == 0x0F) {
        break;
      }
      if (high <= 9) {
        buf.write(high);
      } else if (high == 0x0A) {
        buf.write('*');
      } else if (high == 0x0B) {
        buf.write('#');
      } else if (high == 0x0F) {
        break;
      }
    }
    return buf.toString();
  }

  /// Decodes `EF_IMSI` (`6F07`) binary content into a 14-15 digit IMSI string.
  static String? decodeImsi(Uint8List data) {
    if (data.length < 2) return null;
    final byteLen = data[0];
    if (byteLen < 1 || byteLen + 1 > data.length) return null;
    final buf = StringBuffer();
    // Byte 1: high nibble is first IMSI digit, low nibble is parity/identity bits.
    final firstDigit = (data[1] >> 4) & 0x0F;
    if (firstDigit > 9) return null;
    buf.write(firstDigit);
    for (var i = 2; i <= byteLen; i++) {
      final b = data[i];
      final low = b & 0x0F;
      final high = (b >> 4) & 0x0F;
      if (low <= 9) buf.write(low);
      if (high <= 9) buf.write(high);
    }
    final imsi = buf.toString();
    return imsi.length >= 5 ? imsi : null;
  }

  /// Extracts `(mcc, mnc)` from an IMSI, using `CarrierDirectory` to recognize
  /// 3-digit MNCs (e.g., US 310/260, CA 302/490) accurately.
  static ({String mcc, String mnc})? extractMccMncFromImsi(String imsi) {
    if (imsi.length < 5 || !RegExp(r'^\d+$').hasMatch(imsi)) return null;
    final mcc = imsi.substring(0, 3);
    if (imsi.length >= 6) {
      final mnc3 = imsi.substring(3, 6);
      if (CarrierDirectory.entries.any(
        (e) => e.mcc == mcc && e.mnc == mnc3,
      )) {
        return (mcc: mcc, mnc: mnc3);
      }
    }
    // North American MCCs (310-316, 302) conventionally use 3-digit MNCs.
    final mccInt = int.tryParse(mcc) ?? 0;
    if ((mccInt >= 310 && mccInt <= 316 || mccInt == 302) && imsi.length >= 6) {
      return (mcc: mcc, mnc: imsi.substring(3, 6));
    }
    return (mcc: mcc, mnc: imsi.substring(3, 5));
  }

  /// Decodes `EF_SPN` (`6F46`) per 3GPP TS 31.102 (1 display byte + 16-byte name).
  static String? decodeSpn(Uint8List data) {
    if (data.length < 2) return null;
    var end = data.length;
    while (end > 1 && data[end - 1] == 0xFF) {
      end--;
    }
    if (end <= 1) return null;
    final nameBytes = data.sublist(1, end);
    if (nameBytes.isEmpty) return null;
    if (nameBytes[0] == 0x80 && nameBytes.length >= 3) {
      return _decodeUcs2(nameBytes.sublist(1)).trim();
    }
    return String.fromCharCodes(
      nameBytes.where((b) => b >= 0x20 && b <= 0x7E),
    ).trim();
  }

  /// Decodes a single linear-fixed record from `EF_MSISDN` (`6F40`).
  static String? decodeMsisdnRecord(Uint8List record) {
    if (record.length < 14) return null;
    final offset = record.length - 14;
    final bcdLen = record[offset];
    if (bcdLen < 2 || bcdLen == 0xFF || bcdLen > 11) return null;
    final tonNpi = record[offset + 1];
    final digits = decodeBcdSwapped(
      record.sublist(offset + 2, offset + 1 + bcdLen),
    );
    if (digits.isEmpty) return null;
    final isInternational = (tonNpi & 0x70) == 0x10;
    return isInternational ? '+$digits' : digits;
  }

  /// Parses FCP (`0x62 ...`) or legacy GSM 11.11 SELECT response to extract
  /// file byte length, linear record length, and record count.
  static ({int? fileSize, int? recordLength, int? recordCount}) parseSelectMeta(
    Uint8List fcp,
  ) {
    if (fcp.isEmpty) {
      return (fileSize: null, recordLength: null, recordCount: null);
    }
    if (fcp[0] == 0x62 && fcp.length >= 4) {
      int? fileSize;
      int? recLen;
      int? recCount;
      var i = 2;
      final totalLen = fcp[1];
      final end = (2 + totalLen).clamp(0, fcp.length);
      while (i + 2 <= end) {
        final tag = fcp[i];
        final len = fcp[i + 1];
        i += 2;
        if (i + len > end) break;
        final val = fcp.sublist(i, i + len);
        if (tag == 0x80 && len >= 2) {
          fileSize = (val[0] << 8) | val[1];
        } else if (tag == 0x82 && len >= 5) {
          recLen = (val[2] << 8) | val[3];
          recCount = val[4];
        }
        i += len;
      }
      return (fileSize: fileSize, recordLength: recLen, recordCount: recCount);
    }
    // Classic GSM 11.11 header (at least 15 bytes).
    if (fcp.length >= 15) {
      final fileSize = (fcp[2] << 8) | fcp[3];
      final recLen = fcp[14];
      final recCount = recLen > 0 ? fileSize ~/ recLen : null;
      return (fileSize: fileSize, recordLength: recLen, recordCount: recCount);
    }
    return (fileSize: null, recordLength: null, recordCount: null);
  }

  /// Decodes a single 176-byte `EF_SMS` (`6F3C`) record per 3GPP TS 31.102 & TS 23.040.
  static SimStoredSms? decodeEfSmsRecord(int recordIndex, Uint8List record) {
    if (record.length < 16) return null;
    final status = record[0];
    // Bit 0 == 0 means free/deleted record (e.g., 0x00 or 0xFF).
    if (status == 0x00 || status == 0xFF || (status & 0x01) == 0) {
      return null;
    }

    final direction = switch (status & 0x07) {
      0x01 || 0x03 => 'incoming',
      0x05 || 0x07 => 'outgoing',
      _ => 'unknown',
    };
    final isRead = (status & 0x07) == 0x01;
    final rawHex = _toHex(record);

    try {
      var pos = 1;
      final smscLen = record[pos++];
      if (smscLen > 0 && pos + smscLen <= record.length) {
        pos += smscLen;
      }
      if (pos >= record.length) return null;

      final firstOctet = record[pos++];
      final mti = firstOctet & 0x03;
      final hasUdh = (firstOctet & 0x40) != 0;

      // SMS-SUBMIT (mti == 1) carries a 1-byte TP-MR before TP-DA.
      if (mti == 1) {
        if (pos >= record.length) return null;
        pos++;
      }

      if (pos + 2 > record.length) return null;
      final addrLenDigits = record[pos++];
      final addrType = record[pos++];
      final addrBytesLen = (addrLenDigits + 1) ~/ 2;
      if (pos + addrBytesLen > record.length) return null;
      final addrBytes = record.sublist(pos, pos + addrBytesLen);
      pos += addrBytesLen;

      final String peer;
      if ((addrType & 0x70) == 0x50) {
        // Alphanumeric sender (GSM 7-bit packed, e.g., "VOXI", "Google").
        final septetCount = (addrLenDigits * 4) ~/ 7;
        peer = decodeGsm7Bit(addrBytes, septetCount).trim();
      } else {
        final digits = decodeBcdSwapped(addrBytes);
        peer = (addrType & 0x70) == 0x10 ? '+$digits' : digits;
      }

      if (pos + 2 > record.length) return null;
      pos++; // TP-PID
      final dcs = record[pos++];

      DateTime? timestamp;
      if (mti == 0) {
        // SMS-DELIVER: 7-byte SCTS
        if (pos + 7 > record.length) return null;
        timestamp = _decodeScts(record.sublist(pos, pos + 7));
        pos += 7;
      } else if (mti == 1) {
        // SMS-SUBMIT: optional TP-VP
        final vpf = (firstOctet >> 3) & 0x03;
        if (vpf == 2) {
          pos += 1;
        } else if (vpf == 1 || vpf == 3) {
          pos += 7;
        }
      }

      if (pos >= record.length) return null;
      final udl = record[pos++];
      final ud = record.sublist(pos);

      var udhBytes = 0;
      if (hasUdh && ud.isNotEmpty) {
        udhBytes = 1 + ud[0];
        if (udhBytes > ud.length) udhBytes = 0;
      }

      final String body;
      final codingGroup = dcs & 0x0C;
      if (codingGroup == 0x08) {
        // UCS-2 (UTF-16BE)
        final byteCount = udl.clamp(0, ud.length);
        final payload = ud.sublist(udhBytes.clamp(0, byteCount), byteCount);
        body = _decodeUcs2(payload);
      } else if (codingGroup == 0x04) {
        // 8-bit binary / Latin1
        final byteCount = udl.clamp(0, ud.length);
        final payload = ud.sublist(udhBytes.clamp(0, byteCount), byteCount);
        body = String.fromCharCodes(payload);
      } else {
        // Default GSM 7-bit packed alphabet
        final skipSeptets = udhBytes > 0 ? ((udhBytes * 8) + 6) ~/ 7 : 0;
        body = decodeGsm7Bit(ud, udl, skipSeptets: skipSeptets);
      }

      return SimStoredSms(
        recordIndex: recordIndex,
        statusByte: status,
        direction: direction,
        isRead: isRead,
        peer: peer.isEmpty ? '未知发件人' : peer,
        body: body,
        timestamp: timestamp,
        rawHex: rawHex,
      );
    } catch (_) {
      return SimStoredSms(
        recordIndex: recordIndex,
        statusByte: status,
        direction: direction,
        isRead: isRead,
        peer: '未解析短信 #$recordIndex',
        body: rawHex,
        rawHex: rawHex,
      );
    }
  }

  /// Unpacks GSM 7-bit packed bytes into a Dart String.
  static String decodeGsm7Bit(
    Uint8List bytes,
    int totalSeptets, {
    int skipSeptets = 0,
  }) {
    final buf = StringBuffer();
    var escapeNext = false;
    for (var i = skipSeptets; i < totalSeptets; i++) {
      final bitPos = i * 7;
      final byteIdx = bitPos ~/ 8;
      final bitOffset = bitPos % 8;
      if (byteIdx >= bytes.length) break;
      var code = (bytes[byteIdx] >> bitOffset) & 0x7F;
      if (bitOffset > 1 && byteIdx + 1 < bytes.length) {
        code |= (bytes[byteIdx + 1] << (8 - bitOffset)) & 0x7F;
      }
      if (escapeNext) {
        buf.write(_gsm7Ext[code] ?? ' ');
        escapeNext = false;
      } else if (code == 0x1B) {
        escapeNext = true;
      } else if (code < _gsm7Basic.length) {
        buf.write(_gsm7Basic[code]);
      }
    }
    return buf.toString();
  }

  static String _decodeUcs2(Uint8List bytes) {
    final codeUnits = <int>[];
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      codeUnits.add((bytes[i] << 8) | bytes[i + 1]);
    }
    return String.fromCharCodes(codeUnits);
  }

  static DateTime? _decodeScts(Uint8List scts) {
    if (scts.length < 7) return null;
    int bcd(int b) => (b & 0x0F) * 10 + ((b >> 4) & 0x0F);
    final year = 2000 + bcd(scts[0]);
    final month = bcd(scts[1]);
    final day = bcd(scts[2]);
    final hour = bcd(scts[3]);
    final minute = bcd(scts[4]);
    final second = bcd(scts[5]);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    return DateTime(year, month, day, hour, minute, second);
  }

  /// Inspects an external-reader SIM/USIM card and optionally reads `EF_SMS`.
  Future<PlainSimDetails> inspect(
    Adapter adapter,
    Reader reader, {
    bool includeSms = true,
  }) async {
    if (!SimPinService.supportsReader(reader, adapter: adapter)) {
      throw UnsupportedError(
        'SIM inspection requires an external USB CCID or BLE raw-APDU reader.',
      );
    }

    return adapter.runExclusive(() async {
      await adapter.connect(reader);
      final source = reader.source;
      final warnings = <String>[];
      var pinRequired = false;

      // 1. Read EF_ICCID (3F00 -> 2FE2)
      String? iccid;
      await _selectByFileId(source, 0x3F, 0x00, isUsim: true);
      final iccidSelect = await _selectByFileId(source, 0x2F, 0xE2, isUsim: true);
      if (_isSuccess(iccidSelect)) {
        final bin = await _readBinary(source, 10);
        if (_isSuccess(bin) && bin.length >= 12) {
          iccid = decodeBcdSwapped(bin.sublist(0, bin.length - 2));
        }
      }

      // 2. Probe ISIM (VoWiFi IMS credentials) and select USIM / GSM DF
      final isimSel = await _selectByAidPrefix(source, _isimAidPrefix);
      final hasIsim = _isSuccess(isimSel);

      final usimSel = await _selectByAidPrefix(source, _usimAidPrefix);
      final hasUsim = _isSuccess(usimSel);
      if (!hasUsim) {
        // Fallback to classic GSM 11.11 DF_GSM (7F20)
        await _selectByFileId(source, 0x3F, 0x00, isUsim: false);
        await _selectByFileId(source, 0x7F, 0x20, isUsim: false);
      }

      // 3. Read EF_IMSI (6F07)
      String? imsi;
      final imsiSel = await _selectByFileId(source, 0x6F, 0x07, isUsim: hasUsim);
      if (_isSuccess(imsiSel)) {
        final imsiBin = await _readBinary(source, 9, cla: hasUsim ? 0x00 : 0xA0);
        if (_isPinBlocked(imsiBin)) {
          pinRequired = true;
        } else if (_isSuccess(imsiBin) && imsiBin.length >= 4) {
          imsi = decodeImsi(imsiBin.sublist(0, imsiBin.length - 2));
        }
      } else if (_isPinBlocked(imsiSel)) {
        pinRequired = true;
      }

      final mccMnc = imsi == null ? null : extractMccMncFromImsi(imsi);
      CarrierReferenceEntry? matchedCarrier;
      if (mccMnc != null) {
        for (final entry in CarrierDirectory.entries) {
          if (entry.mcc == mccMnc.mcc && entry.mnc == mccMnc.mnc) {
            matchedCarrier = entry;
            break;
          }
        }
      }

      // 4. Read EF_SPN (6F46)
      String? spn;
      final spnSel = await _selectByFileId(source, 0x6F, 0x46, isUsim: hasUsim);
      if (_isSuccess(spnSel)) {
        final spnBin = await _readBinary(source, 17, cla: hasUsim ? 0x00 : 0xA0);
        if (_isSuccess(spnBin) && spnBin.length >= 4) {
          spn = decodeSpn(spnBin.sublist(0, spnBin.length - 2));
        }
      }

      // 5. Read EF_MSISDN (6F40)
      String? msisdn;
      final msisdnSel = await _selectByFileId(source, 0x6F, 0x40, isUsim: hasUsim);
      if (_isSuccess(msisdnSel)) {
        final meta = parseSelectMeta(_stripSw(msisdnSel));
        final recLen = meta.recordLength ?? 28;
        final rec1 = await _readRecord(source, 1, recLen, cla: hasUsim ? 0x00 : 0xA0);
        if (_isSuccess(rec1) && rec1.length >= 16) {
          msisdn = decodeMsisdnRecord(rec1.sublist(0, rec1.length - 2));
        }
      }

      // 6. Read EF_SMS (6F3C)
      final storedSms = <SimStoredSms>[];
      var smsSlotsTotal = 0;
      if (includeSms && !pinRequired) {
        // EF_SMS lives under USIM ADF or DF_TELECOM (7F10) on classic SIMs.
        var smsSel = await _selectByFileId(source, 0x6F, 0x3C, isUsim: hasUsim);
        if (!_isSuccess(smsSel)) {
          await _selectByFileId(source, 0x3F, 0x00, isUsim: hasUsim);
          await _selectByFileId(source, 0x7F, 0x10, isUsim: hasUsim);
          smsSel = await _selectByFileId(source, 0x6F, 0x3C, isUsim: hasUsim);
        }
        if (_isSuccess(smsSel)) {
          final meta = parseSelectMeta(_stripSw(smsSel));
          final recLen = meta.recordLength ?? 176;
          smsSlotsTotal = (meta.recordCount ?? 20).clamp(0, 60);
          for (var idx = 1; idx <= smsSlotsTotal; idx++) {
            final rec = await _readRecord(
              source,
              idx,
              recLen,
              cla: hasUsim ? 0x00 : 0xA0,
            );
            if (_isPinBlocked(rec)) {
              pinRequired = true;
              break;
            }
            if (!_isSuccess(rec)) break;
            final decoded = decodeEfSmsRecord(idx, _stripSw(rec));
            if (decoded != null) {
              storedSms.add(decoded);
            }
          }
        } else if (_isPinBlocked(smsSel)) {
          pinRequired = true;
        }
      }

      if (pinRequired) {
        warnings.add('SIM 卡已开启 PIN 锁，请先解锁 SIM PIN 后再重新读取 IMSI 与芯片短信。');
      }

      return PlainSimDetails(
        iccid: iccid,
        imsi: imsi,
        mcc: mccMnc?.mcc,
        mnc: mccMnc?.mnc,
        spn: spn,
        msisdn: msisdn,
        hasUsim: hasUsim,
        hasIsim: hasIsim,
        atr: adapter.lastAtr ?? source.lastAtr,
        matchedCarrier: matchedCarrier,
        smsSlotsTotal: smsSlotsTotal,
        storedSms: storedSms,
        pinRequired: pinRequired,
        warnings: warnings,
      );
    });
  }

  /// Clears a single `EF_SMS` record slot (1-based) on the SIM chip by writing
  /// status `0x00` + `0xFF` padding (`UPDATE RECORD` INS `0xDC`).
  Future<bool> deleteStoredSms(
    Adapter adapter,
    Reader reader,
    int recordIndex,
  ) async {
    if (!SimPinService.supportsReader(reader, adapter: adapter)) {
      throw UnsupportedError('External raw-APDU reader required.');
    }
    if (recordIndex < 1 || recordIndex > 254) {
      throw ArgumentError.value(recordIndex, 'recordIndex');
    }
    return adapter.runExclusive(() async {
      await adapter.connect(reader);
      final source = reader.source;
      final usimSel = await _selectByAidPrefix(source, _usimAidPrefix);
      final hasUsim = _isSuccess(usimSel);
      var smsSel = await _selectByFileId(source, 0x6F, 0x3C, isUsim: hasUsim);
      if (!_isSuccess(smsSel)) {
        await _selectByFileId(source, 0x3F, 0x00, isUsim: hasUsim);
        await _selectByFileId(source, 0x7F, 0x10, isUsim: hasUsim);
        smsSel = await _selectByFileId(source, 0x6F, 0x3C, isUsim: hasUsim);
      }
      if (!_isSuccess(smsSel)) return false;
      final meta = parseSelectMeta(_stripSw(smsSel));
      final recLen = meta.recordLength ?? 176;
      final payload = Uint8List(recLen)..fillRange(0, recLen, 0xFF);
      payload[0] = 0x00;
      final cla = hasUsim ? 0x00 : 0xA0;
      final apdu = Uint8List.fromList([
        cla,
        0xDC,
        recordIndex,
        0x04,
        recLen,
        ...payload,
      ]);
      final resp = await _transmit(source, apdu);
      return _isSuccess(resp);
    });
  }

  Future<Uint8List> _selectByAidPrefix(Adapter source, List<int> aid) =>
      _transmit(
        source,
        Uint8List.fromList([0x00, 0xA4, 0x04, 0x04, aid.length, ...aid]),
      );

  Future<Uint8List> _selectByFileId(
    Adapter source,
    int hi,
    int lo, {
    required bool isUsim,
  }) => _transmit(
    source,
    Uint8List.fromList([
      isUsim ? 0x00 : 0xA0,
      0xA4,
      0x00,
      isUsim ? 0x04 : 0x00,
      0x02,
      hi,
      lo,
    ]),
  );

  Future<Uint8List> _readBinary(Adapter source, int le, {int cla = 0x00}) =>
      _transmit(source, Uint8List.fromList([cla, 0xB0, 0x00, 0x00, le]));

  Future<Uint8List> _readRecord(
    Adapter source,
    int index,
    int le, {
    int cla = 0x00,
  }) => _transmit(source, Uint8List.fromList([cla, 0xB2, index, 0x04, le]));

  Future<Uint8List> _transmit(Adapter source, Uint8List apdu) async {
    var resp = await source.sendRawApdu(apdu);
    if (resp.length < 2) return resp;
    final sw1 = resp[resp.length - 2];
    final sw2 = resp[resp.length - 1];
    if (sw1 == 0x61 || sw1 == 0x9F) {
      final getRespCla = sw1 == 0x9F ? 0xA0 : 0x00;
      resp = await source.sendRawApdu(
        Uint8List.fromList([getRespCla, 0xC0, 0x00, 0x00, sw2]),
      );
    } else if (sw1 == 0x6C && apdu.length >= 5) {
      final retry = Uint8List.fromList(apdu);
      retry[retry.length - 1] = sw2;
      resp = await source.sendRawApdu(retry);
    }
    return resp;
  }

  static bool _isSuccess(Uint8List resp) =>
      resp.length >= 2 &&
      resp[resp.length - 2] == 0x90 &&
      resp[resp.length - 1] == 0x00;

  static bool _isPinBlocked(Uint8List resp) =>
      resp.length >= 2 &&
      resp[resp.length - 2] == 0x69 &&
      (resp[resp.length - 1] == 0x82 || resp[resp.length - 1] == 0x83);

  static Uint8List _stripSw(Uint8List resp) =>
      resp.length <= 2 ? Uint8List(0) : resp.sublist(0, resp.length - 2);

  static String _toHex(Uint8List bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
      .join();
}
