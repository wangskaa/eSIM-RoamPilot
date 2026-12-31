import 'dart:collection';

import 'package:flutter/foundation.dart';

enum VoWifiLogLevel { info, stage, success, warn, error }

class VoWifiLogEntry {
  const VoWifiLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
  });

  final DateTime timestamp;
  final VoWifiLogLevel level;
  final String tag;
  final String message;

  String get formattedTime {
    final t = timestamp.toLocal();
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    final s = t.second.toString().padLeft(2, '0');
    final ms = t.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  String get levelLabel => switch (level) {
    VoWifiLogLevel.info => 'INFO',
    VoWifiLogLevel.stage => 'STAGE',
    VoWifiLogLevel.success => 'OK',
    VoWifiLogLevel.warn => 'WARN',
    VoWifiLogLevel.error => 'ERR',
  };

  String get formattedLine => '[$formattedTime] [$levelLabel/$tag] $message';
}

/// Live, privacy-safe ring buffer of Wi-Fi Calling connection and operation
/// events displayed in the VoWiFi console log viewer.
class VoWifiLogStore extends ChangeNotifier {
  VoWifiLogStore._({this.maxEntries = 400});

  @visibleForTesting
  factory VoWifiLogStore.isolated({int maxEntries = 400}) =>
      VoWifiLogStore._(maxEntries: maxEntries);

  static final VoWifiLogStore instance = VoWifiLogStore._();

  final int maxEntries;
  final List<VoWifiLogEntry> _entries = <VoWifiLogEntry>[];
  late final UnmodifiableListView<VoWifiLogEntry> _entriesView =
      UnmodifiableListView<VoWifiLogEntry>(_entries);
  int _errorCount = 0;

  static final RegExp _hexBlobPattern = RegExp(r'\b[0-9a-fA-F]{32,}\b');
  static final RegExp _rawIdentifierPattern = RegExp(r'(?<!\*)\b\d{15,20}\b');

  List<VoWifiLogEntry> get entries => _entriesView;

  int get errorCount => _errorCount;

  void add(
    String tag,
    String message, {
    VoWifiLogLevel level = VoWifiLogLevel.info,
    DateTime? timestamp,
  }) {
    final sanitized = redact(message).trim();
    if (sanitized.isEmpty) return;
    _entries.add(
      VoWifiLogEntry(
        timestamp: timestamp ?? DateTime.now(),
        level: level,
        tag: tag.toUpperCase(),
        message: sanitized,
      ),
    );
    if (level == VoWifiLogLevel.error) {
      _errorCount++;
    }
    if (_entries.length > maxEntries) {
      final removeCount = _entries.length - maxEntries;
      for (var i = 0; i < removeCount; i++) {
        if (_entries[i].level == VoWifiLogLevel.error && _errorCount > 0) {
          _errorCount--;
        }
      }
      _entries.removeRange(0, removeCount);
    }
    notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    _errorCount = 0;
    notifyListeners();
  }

  String exportText() => _entries.map((e) => e.formattedLine).join('\n');

  /// Masks sensitive SIM authentication material (32+ hex blobs, raw 15-digit
  /// IMSI/IMEI sequences) while keeping ePDG FQDNs, PLMN codes, SIP codes,
  /// APDU status words, and diagnostic codes readable.
  static String redact(String raw) {
    var out = raw;
    // Redact long hex blobs (e.g. accidental RAND/AUTN/RES/CK/IK/Ki dumps).
    out = out.replaceAllMapped(
      _hexBlobPattern,
      (m) => '<hex:${m.group(0)!.length ~/ 2}B>',
    );
    // Redact raw 15..20 digit identifiers when not preceded by mask asterisks.
    out = out.replaceAllMapped(_rawIdentifierPattern, (m) {
      final s = m.group(0)!;
      return '${s.substring(0, 4)}***${s.substring(s.length - 4)}';
    });
    return out;
  }

  static final RegExp _bcdTrailingFillerPattern = RegExp(r'^([0-9]+)[Ff]+$');

  static String maskTail(String value, {int keep = 4}) {
    final rawTrimmed = value.trim();
    if (rawTrimmed.isEmpty) return '—';
    final bcdMatch = _bcdTrailingFillerPattern.firstMatch(rawTrimmed);
    final trimmed = bcdMatch != null ? bcdMatch.group(1)! : rawTrimmed;
    if (trimmed.length <= keep) return trimmed;
    return '…${trimmed.substring(trimmed.length - keep)}';
  }

  /// Summarizes an APDU batch without ever exposing challenge/key payloads.
  static String summarizeApduBatch(List<String> commands) {
    final labels = <String>[];
    for (final hex in commands) {
      final upper = hex.trim().toUpperCase();
      if (upper.length < 8) {
        labels.add('APDU');
        continue;
      }
      final ins = upper.substring(2, 4);
      final p1 = upper.substring(4, 6);
      if (ins == 'A4' && p1 == '04') {
        final aidPrefix = upper.length >= 24 ? upper.substring(10, 24) : '';
        if (aidPrefix.startsWith('A0000000871002')) {
          labels.add('SELECT_USIM');
        } else if (aidPrefix.startsWith('A0000000871004')) {
          labels.add('SELECT_ISIM');
        } else {
          labels.add('SELECT_AID');
        }
      } else if (ins == 'A4') {
        final fid = upper.length >= 14 ? upper.substring(10, 14) : '';
        labels.add(fid.isNotEmpty ? 'SELECT_EF($fid)' : 'SELECT_EF');
      } else if (ins == 'B0') {
        labels.add('READ_BINARY');
      } else if (ins == 'B2') {
        labels.add('READ_RECORD');
      } else if (ins == '88') {
        labels.add('AUTHENTICATE(AKA)');
      } else if (ins == 'C0') {
        labels.add('GET_RESPONSE');
      } else {
        labels.add('INS=$ins');
      }
    }
    return labels.join(' -> ');
  }

  static String describePhase(String phase) => switch (phase) {
    'idle' => '空闲',
    'sim' => '正在读取 SIM / USIM 身份信息',
    'ike' => '正在建立 IKEv2 / IPsec 安全隧道',
    'ims' => '正在向运营商 IMS 注册',
    'ready' => 'Wi-Fi 通话已就绪（短信 / 语音可用）',
    'failed' => '连接失败',
    'stopped' => '已断开连接',
    'suspended' => '后台已挂起',
    _ => phase,
  };

  static String describeIkeStage(String stage) => switch (stage) {
    'transport' => '准备 ePDG 传输通道（DNS / UDP 500·4500）',
    'ike_sa_init' => 'IKE_SA_INIT 密钥协商',
    'ike_auth' => 'IKE_AUTH 身份认证启动',
    'eap_identity' => 'EAP-Identity 上报（IMSI NAI）',
    'eap_aka' => 'EAP-AKA 卡片鉴权计算（USIM）',
    'eap_response' => '提交 EAP-AKA 响应向量',
    'eap_success' => 'EAP-AKA 鉴权通过',
    'final_auth' => 'IKEv2 最终 AUTH 校验',
    'tunnel_setup' => '配置 IPsec 隧道 IP 与 P-CSCF',
    _ => stage,
  };
}
