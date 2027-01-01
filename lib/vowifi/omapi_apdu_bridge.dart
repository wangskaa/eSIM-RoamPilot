import '../utils/swallowed_error.dart';
import 'package:logging/logging.dart';
import 'dart:typed_data';

import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../utils/error_codes.dart';
import '../utils/hex_utils.dart';
import 'apdu_exchange.dart';
import 'vowifi_log_store.dart';

/// Translates `mobilecore` basic-channel USIM/ISIM APDU batches onto Android
/// OMAPI logical channels (`Session.openLogicalChannel(USIM/ISIM AID)`).
///
/// Android OMAPI forbids `openBasicChannel()` and raw `SELECT by DF name`
/// (`00 A4 04 ...`) inside `Channel.transmit()`, while permitting logical
/// channels to USIM (`A0000000871002...`) and ISIM (`A0000000871004...`) when
/// the card's ARA-M rules authorize this app's signing certificate.
class OmapiVoWifiApduBridge {
  static final Logger _log = Logger('OmapiVoWifiApduBridge');
  OmapiVoWifiApduBridge(
    this._adapter, {
    this.fallbackIccid,
    this.onLog,
  });

  static const String usimPartialAid = 'A0000000871002';
  static const String isimPartialAid = 'A0000000871004';

  final OmapiAdapter _adapter;
  final String? fallbackIccid;
  final void Function(String message, {VoWifiLogLevel level})? onLog;

  Channel? _channel;
  String? _selectedAid;
  Uint8List? _lastSelectResponse;
  int? _lastSelectedEfSize;
  bool _dirProbed = false;
  final List<String> _discoveredAids = <String>[];

  Future<List<String>> exchange(
    List<String> commands, {
    bool Function()? isCurrent,
  }) async {
    if (commands.isEmpty || commands.length > 64) {
      throw const FormatException('Invalid SIM command batch size');
    }
    final parsed = commands.map(_decodeHex).toList(growable: false);

    // Pattern 1: MF -> EF_DIR (2F00) -> READ RECORD r
    if (_isMfFileReadBatch(parsed, 0x2F, 0x00)) {
      final recordNo = parsed[2][2];
      return _handleEfDirRead(recordNo);
    }

    // Pattern 2: MF -> EF_ICCID (2FE2) -> READ BINARY
    if (_isMfFileReadBatch(parsed, 0x2F, 0xE2)) {
      return _handleEfIccidRead(isCurrent: isCurrent);
    }

    // Pattern 3: SELECT AID (00 A4 04 ...) followed by EF reads or AKA AUTH
    if (_isSelectAid(parsed.first)) {
      final hasAuth = parsed.any((apdu) => apdu.length >= 2 && apdu[1] == 0x88);
      var closeChannel = hasAuth;
      try {
        final aidHex = _extractSelectAid(parsed.first);
        final selectResp = await _selectAid(aidHex);
        final results = <String>[_encodeHex(selectResp)];
        if (parsed.length == 1) return results;

        final remainingHex = commands.sublist(1);
        final exchange = VoWifiApduExchange(
          _transmitOnCurrentChannel,
          isCurrent: isCurrent,
        );
        results.addAll(await exchange.exchange(remainingHex));
        return results;
      } catch (e) {
        // Normal ISO 7816 file/record-not-found status words (e.g. optional
        // EF_PSISMSC 6A82) leave the USIM logical channel healthy at ADF_USIM;
        // only transport/stale exceptions require tearing down the channel.
        final isNormalSimSw =
            e is StateError && e.message.startsWith('SIM status ');
        if (!isNormalSimSw) {
          closeChannel = true;
        }
        rethrow;
      } finally {
        // Release the OMAPI logical channel right after AKA authentication (or
        // on any batch failure) so zero idle/stale channels stay open on the SIM.
        if (closeChannel) {
          await close();
        }
      }
    }

    // Fallback: transmit remaining commands directly on the active logical channel
    if (_channel == null) {
      await _selectAid(_discoveredAids.isNotEmpty ? _discoveredAids.first : usimPartialAid);
    }
    final exchange = VoWifiApduExchange(
      _transmitOnCurrentChannel,
      isCurrent: isCurrent,
    );
    return exchange.exchange(commands);
  }

  Future<void> close() async {
    final ch = _channel;
    _channel = null;
    _selectedAid = null;
    _lastSelectResponse = null;
    _lastSelectedEfSize = null;
    if (ch != null) {
      try {
        if (ch is BaseChannel) {
          await ch.closeImmediate();
        } else {
          await ch.close();
        }
      } catch (e, st) {
        logSwallowed(_log, 'closeChannel', e, st);
      }
    }
  }

  Future<List<String>> _handleEfDirRead(int recordNo) async {
    if (!_dirProbed) {
      _dirProbed = true;
      _discoveredAids.clear();
      onLog?.call('OMAPI 本机卡槽：探测 USIM 逻辑通道 ($usimPartialAid)…');
      try {
        final usimResp = await _selectAid(usimPartialAid);
        final fullUsim = extractDfNameFromFcp(usimResp) ?? usimPartialAid;
        _discoveredAids.add(fullUsim);
        onLog?.call(
          'OMAPI USIM 逻辑通道已打开（AID=$fullUsim）',
          level: VoWifiLogLevel.success,
        );
      } catch (e) {
        if (_isAraMDenied(e)) {
          throw StateError(
            '本机 SIM 卡槽的 ARA-M 白名单未放行 USIM 访问，无法在本机卡槽拉起 Wi-Fi 通话（请确认使用支持 USIM ARA-M 的可写 eSIM，或改用外接 USB / 蓝牙读卡器）。',
          );
        }
        rethrow;
      }

      // Optionally probe ISIM; failure is non-fatal (many UK/EU SIMs use USIM-only).
      // Use fast single-shot probe so USIM-only cards do not waste ~1.4s in
      // 6x OMAPI session reset retries on a non-existent ISIM applet.
      await close();
      final isimResp = await _adapter.probeOptionalAid(isimPartialAid);
      if (isimResp != null) {
        final fullIsim = extractDfNameFromFcp(isimResp) ?? isimPartialAid;
        _discoveredAids.add(fullIsim);
        onLog?.call('OMAPI ISIM 逻辑通道可用（AID=$fullIsim）');
      } else {
        onLog?.call('当前卡未暴露 ISIM 应用或未放行，将使用 USIM 鉴权');
      }
    }

    if (recordNo >= 1 && recordNo <= _discoveredAids.length) {
      final aidBytes = _decodeHex(_discoveredAids[recordNo - 1]);
      final record = buildEfDirRecord(aidBytes);
      return ['9000', '9000', _encodeHex(record)];
    }
    // End of EF_DIR records (mobilecore stops scanning when record > 1 fails).
    return ['9000', '9000', '6A83'];
  }

  Future<List<String>> _handleEfIccidRead({bool Function()? isCurrent}) async {
    if (_channel == null || _selectedAid == null) {
      await _selectAid(
        _discoveredAids.isNotEmpty ? _discoveredAids.first : usimPartialAid,
      );
    }

    final exchange = VoWifiApduExchange(
      _transmitOnCurrentChannel,
      isCurrent: isCurrent,
    );

    try {
      // Attempt 1: 3GPP TS 31.102 SELECT by path from MF (00 A4 08 04 02 2F E2).
      try {
        final res = await exchange.exchange([
          '00A40804022FE2',
          '00B000000A',
        ]);
        if (res.length == 2 && res[1].toUpperCase().endsWith('9000')) {
          return ['9000', '9000', res[1]];
        }
      } catch (e, st) {
        logSwallowed(_log, '_handleEfIccidRead.selectPath', e, st);
      }

      // Attempt 2: SELECT MF (3F00) -> SELECT 2FE2 -> READ BINARY on logical channel.
      try {
        final res = await exchange.exchange([
          '00A40004023F00',
          '00A40004022FE2',
          '00B000000A',
        ]);
        if (res.length == 3 && res[2].toUpperCase().endsWith('9000')) {
          return res;
        }
      } catch (e, st) {
        logSwallowed(_log, '_handleEfIccidRead.selectMf', e, st);
      }
    } finally {
      // Selecting MF / 2FE2 moves the UICC logical channel's current DF out of
      // ADF_USIM; close it so the next SELECT AID re-opens rooted at ADF_USIM
      // instead of failing EF_IMSI (6F07) with 6A82 under MF.
      await close();
    }

    // Attempt 3: Synthesize standard swapped-BCD EF_ICCID from active profile ICCID.
    final fallback = fallbackIccid?.trim() ?? '';
    final bcd = encodeIccidToSwappedBcd(fallback);
    if (bcd != null) {
      onLog?.call(
        'OMAPI 逻辑通道无法直接读取 EF_ICCID，已使用当前激活卡 ICCID (${VoWifiLogStore.maskTail(fallback)})',
      );
      return ['9000', '9000', _encodeHex(Uint8List.fromList([...bcd, 0x90, 0x00]))];
    }

    throw StateError('OMAPI 逻辑通道无法读取 EF_ICCID，且未获取到当前卡 ICCID');
  }

  Future<Uint8List> _selectAid(String aidHex) async {
    final normalized = aidHex.toUpperCase();
    if (_channel != null &&
        _selectedAid != null &&
        (_selectedAid == normalized ||
            _selectedAid!.startsWith(normalized) ||
            normalized.startsWith(_selectedAid!))) {
      return _ensureOkStatus(_lastSelectResponse);
    }

    // Never reuse one logical channel handle across different AIDs: when an
    // optional ISIM probe (A0000000871004) fails on a USIM-only SIM, OMAPI
    // retry cleanup invalidates existing handle ownership tokens ("is stale").
    if (_channel != null) {
      await close();
    }

    final channel = await _adapter.openChannel();
    _channel = channel;
    final aidBytes = _decodeHex(normalized);
    try {
      final resp = await channel.transmit(
        0x00,
        0xA4,
        0x04,
        0x04,
        aidBytes,
      );
      _selectedAid = normalized;
      _lastSelectResponse = _ensureOkStatus(resp);
      return _lastSelectResponse!;
    } catch (e) {
      await close();
      if (_isAraMDenied(e)) {
        throw StateError(
          '本机 SIM 卡槽的 ARA-M 白名单未放行 USIM/ISIM 访问（$normalized），无法在本机卡槽拉起 Wi-Fi 通话。',
        );
      }
      rethrow;
    }
  }

  Future<Uint8List> _transmitOnCurrentChannel(Uint8List apdu) async {
    final ch = _channel;
    if (ch == null) {
      throw StateError('OMAPI logical channel is not open');
    }
    Future<Uint8List> send(Uint8List raw) {
      if (ch is BaseChannel) {
        return ch.sendRawApdu(raw);
      }
      // Fallback for non-BaseChannel test doubles.
      final cla = raw[0];
      final ins = raw[1];
      final p1 = raw[2];
      final p2 = raw[3];
      if (raw.length == 4) return ch.transmit(cla, ins, p1, p2);
      if (raw.length == 5) return ch.transmit(cla, ins, p1, p2, null, raw[4]);
      final lc = raw[4];
      final data = raw.sublist(5, 5 + lc);
      final le = raw.length > 5 + lc ? raw[5 + lc] : null;
      return ch.transmit(cla, ins, p1, p2, data, le);
    }

    final response = await send(apdu);
    final isSelectEf =
        (apdu.length == 7 || apdu.length == 8) &&
        apdu[1] == 0xA4 &&
        apdu[2] != 0x04 &&
        apdu[4] == 0x02;
    if (isSelectEf) {
      if (response.length >= 2 &&
          response[response.length - 2] == 0x90 &&
          response.last == 0x00) {
        _lastSelectedEfSize = extractFileSizeFromFcp(response);
        return response;
      }
      final sw1 = response.length >= 2 ? response[response.length - 2] : 0;
      final sw2 = response.isNotEmpty ? response.last : 0;
      // Case 1: UICC rejects trailing Le=00 on Case 4 SELECT EF with 6700.
      if (apdu.length == 8 && apdu[7] == 0x00 && sw1 == 0x67 && sw2 == 0x00) {
        final retry = await send(apdu.sublist(0, 7));
        if (retry.length >= 2 &&
            retry[retry.length - 2] == 0x90 &&
            retry.last == 0x00) {
          _lastSelectedEfSize = extractFileSizeFromFcp(retry);
          return retry;
        }
      }
      // Case 2: Qualcomm/OMAPI rejects P2=0x04 (FCP request) with 6A86 or 6700;
      // retry with 3GPP TS 31.102 P2=0x0C (No FCP data returned).
      if ((sw1 == 0x6A && sw2 == 0x86) || (sw1 == 0x67 && sw2 == 0x00)) {
        _lastSelectedEfSize = null;
        return send(
          Uint8List.fromList([
            apdu[0],
            0xA4,
            apdu[2],
            0x0C,
            0x02,
            apdu[5],
            apdu[6],
          ]),
        );
      }
    }

    // Some OMAPI modems return 6700 instead of 6Cxx on READ BINARY Le=00 (256B)
    // when the selected EF is smaller; retry with the FCP-reported file size.
    if (apdu.length == 5 &&
        apdu[1] == 0xB0 &&
        apdu[4] == 0x00 &&
        response.length >= 2 &&
        response[response.length - 2] == 0x67 &&
        response.last == 0x00 &&
        _lastSelectedEfSize != null &&
        _lastSelectedEfSize! > 0 &&
        _lastSelectedEfSize! <= 255) {
      return send(
        Uint8List.fromList([
          apdu[0],
          0xB0,
          apdu[2],
          apdu[3],
          _lastSelectedEfSize!,
        ]),
      );
    }
    return response;
  }

  static bool _isSelectAid(Uint8List cmd) =>
      cmd.length >= 6 && cmd[1] == 0xA4 && cmd[2] == 0x04;

  static String _extractSelectAid(Uint8List cmd) {
    final lc = cmd[4];
    if (cmd.length < 5 + lc || lc < 5 || lc > 16) {
      throw const FormatException('Invalid SELECT AID APDU');
    }
    return HexUtils.bytesToHexUpper(cmd.sublist(5, 5 + lc));
  }

  static bool _isMfFileReadBatch(List<Uint8List> cmds, int fidHi, int fidLo) {
    if (cmds.length != 3) return false;
    final c0 = cmds[0];
    final c1 = cmds[1];
    final isSelect3f00 =
        c0.length >= 7 &&
        c0[1] == 0xA4 &&
        c0[2] == 0x00 &&
        c0[4] == 0x02 &&
        c0[5] == 0x3F &&
        c0[6] == 0x00;
    final isSelectTarget =
        c1.length >= 7 &&
        c1[1] == 0xA4 &&
        c1[2] == 0x00 &&
        c1[4] == 0x02 &&
        c1[5] == fidHi &&
        c1[6] == fidLo;
    return isSelect3f00 && isSelectTarget;
  }

  static Uint8List _ensureOkStatus(Uint8List? resp) {
    if (resp == null || resp.isEmpty) {
      return Uint8List.fromList([0x90, 0x00]);
    }
    if (resp.length >= 2 &&
        resp[resp.length - 2] == 0x90 &&
        resp.last == 0x00) {
      return resp;
    }
    return Uint8List.fromList([...resp, 0x90, 0x00]);
  }

  static bool _isAraMDenied(Object error) {
    if (error is AppException &&
        (error.code == AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED ||
            error.code == AppErrorCode.ERROR_OMAPI_SECURITYEXCEPTION)) {
      return true;
    }
    final text = error.toString().toLowerCase();
    return text.contains('ara-m') ||
        text.contains('accesscontrolexception') ||
        text.contains('securityexception') ||
        text.contains('not allowed') ||
        text.contains('permission_denied');
  }

  /// Extracts DF Name (tag `0x84`) from an ISO 7816-4 FCP template (`0x62 ...`).
  static String? extractDfNameFromFcp(Uint8List fcp) {
    if (fcp.length < 4) return null;
    // Strip trailing SW1 SW2 if present.
    var end = fcp.length;
    if (end >= 2 && fcp[end - 2] == 0x90 && fcp[end - 1] == 0x00) {
      end -= 2;
    }
    var offset = 0;
    if (offset < end && fcp[offset] == 0x62) {
      offset++;
      if (offset >= end) return null;
      final lenByte = fcp[offset++];
      if ((lenByte & 0x80) != 0) {
        final count = lenByte & 0x7F;
        if (offset + count > end) return null;
        offset += count;
      }
    }
    while (offset + 2 <= end) {
      final tag = fcp[offset++];
      if (tag == 0xFF || tag == 0x00) break;
      final len = fcp[offset++];
      if (offset + len > end) break;
      if (tag == 0x84 && len >= 5 && len <= 16) {
        return HexUtils.bytesToHexUpper(fcp.sublist(offset, offset + len));
      }
      offset += len;
    }
    return null;
  }

  /// Extracts EF file size (tag `0x80`) from an ISO 7816-4 / TS 102 221 FCP.
  static int? extractFileSizeFromFcp(Uint8List fcp) {
    if (fcp.length < 4) return null;
    var end = fcp.length;
    if (end >= 2 && fcp[end - 2] == 0x90 && fcp[end - 1] == 0x00) {
      end -= 2;
    }
    var offset = 0;
    if (offset < end && fcp[offset] == 0x62) {
      offset++;
      if (offset >= end) return null;
      final lenByte = fcp[offset++];
      if ((lenByte & 0x80) != 0) {
        final count = lenByte & 0x7F;
        if (offset + count > end) return null;
        offset += count;
      }
    }
    while (offset + 2 <= end) {
      final tag = fcp[offset++];
      if (tag == 0xFF || tag == 0x00) break;
      final len = fcp[offset++];
      if (offset + len > end) break;
      if (tag == 0x80 && len >= 2) {
        var size = 0;
        for (var i = 0; i < len; i++) {
          size = (size << 8) | fcp[offset + i];
        }
        return size;
      }
      offset += len;
    }
    return null;
  }

  /// Builds an ETSI TS 102 221 `EF_DIR` record (`61 <len> 4F <aidLen> <aid> 9000`).
  static Uint8List buildEfDirRecord(Uint8List aid) {
    final innerLen = 2 + aid.length;
    return Uint8List.fromList([
      0x61,
      innerLen,
      0x4F,
      aid.length,
      ...aid,
      0x90,
      0x00,
    ]);
  }

  /// Encodes a decimal ICCID string (18..20 digits, optional trailing F) into
  /// 10-byte swapped-nibble BCD as stored in `EF_ICCID` (`2FE2`).
  static Uint8List? encodeIccidToSwappedBcd(String iccid) {
    final clean = iccid.replaceAll(RegExp(r'[^0-9fF]'), '').toUpperCase();
    if (clean.length < 18 || clean.length > 20) return null;
    final padded = clean.padRight(20, 'F');
    final out = Uint8List(10);
    for (var i = 0; i < 10; i++) {
      final lo = int.parse(padded[i * 2], radix: 16);
      final hi = int.parse(padded[i * 2 + 1], radix: 16);
      out[i] = ((hi & 0x0F) << 4) | (lo & 0x0F);
    }
    return out;
  }

  static Uint8List _decodeHex(String hex) {
    final clean = hex.trim();
    if (clean.length < 4 || clean.length.isOdd) {
      throw const FormatException('Invalid hex APDU');
    }
    return Uint8List.fromList([
      for (var i = 0; i < clean.length; i += 2)
        int.parse(clean.substring(i, i + 2), radix: 16),
    ]);
  }

  static String _encodeHex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
