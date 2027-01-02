part of 'remote_gateway_service.dart';

class RemoteCardStateChange {
  const RemoteCardStateChange({
    required this.version,
    this.readerId,
    this.estkAid,
  });

  final int version;
  final String? readerId;
  final String? estkAid;
}

class RemoteGatewayException implements Exception {
  const RemoteGatewayException(this.code);

  final String code;

  @override
  String toString() => code;
}

class _RemoteDefault {
  const _RemoteDefault({
    required this.iccid,
    required this.alias,
    required this.readerId,
    this.chipSelector,
    this.explicit = true,
  });

  final String iccid;
  final String alias;
  final String readerId;
  final String? chipSelector;
  final bool explicit;

  Map<String, Object?> toJson() => {
    'iccid': iccid,
    'alias': alias,
    'readerId': readerId,
    if (chipSelector != null) 'chipSelector': chipSelector,
    'explicit': explicit,
  };

  factory _RemoteDefault.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('invalid default profile');
    final map = Map<String, Object?>.from(value);
    if (map['iccid'] is! String || map['alias'] is! String || map['readerId'] is! String) {
      throw const FormatException('invalid default profile');
    }
    return _RemoteDefault(
      iccid: map['iccid']! as String,
      alias: map['alias']! as String,
      readerId: map['readerId']! as String,
      chipSelector: map['chipSelector'] is String ? map['chipSelector']! as String : null,
      explicit: map['explicit'] != false,
    );
  }
}

class _RemoteSession {
  const _RemoteSession({
    required this.state,
    required this.targetIccid,
    required this.targetAlias,
    required this.defaultIccid,
    required this.defaultAlias,
    this.defaultReaderId,
    this.defaultChipSelector,
    required this.readerId,
    required this.deadlineEpochMillis,
    this.guardSubscriptionId,
    this.guardDataEnabledBefore,
    this.guardRoamingEnabledBefore,
    this.guardEnforced = false,
  });

  final String state;
  final String targetIccid;
  final String targetAlias;
  final String defaultIccid;
  final String defaultAlias;
  final String? defaultReaderId;
  final String? defaultChipSelector;
  final String readerId;
  final int deadlineEpochMillis;

  /// Subscription the data safeguard locked down for this session, and the
  /// state it found first, so a revert restores the phone exactly as it was.
  final int? guardSubscriptionId;
  final bool? guardDataEnabledBefore;
  final bool? guardRoamingEnabledBefore;
  final bool guardEnforced;

  _RemoteSession copyWith({
    String? state,
    String? targetAlias,
    String? defaultIccid,
    String? defaultAlias,
    Object? defaultReaderId = _absent,
    Object? defaultChipSelector = _absent,
    Object? guardSubscriptionId = _absent,
    Object? guardDataEnabledBefore = _absent,
    Object? guardRoamingEnabledBefore = _absent,
    bool? guardEnforced,
  }) => _RemoteSession(
    state: state ?? this.state,
    targetIccid: targetIccid,
    targetAlias: targetAlias ?? this.targetAlias,
    defaultIccid: defaultIccid ?? this.defaultIccid,
    defaultAlias: defaultAlias ?? this.defaultAlias,
    defaultReaderId: defaultReaderId == _absent
        ? this.defaultReaderId
        : defaultReaderId as String?,
    defaultChipSelector: defaultChipSelector == _absent
        ? this.defaultChipSelector
        : defaultChipSelector as String?,
    readerId: readerId,
    deadlineEpochMillis: deadlineEpochMillis,
    guardSubscriptionId: guardSubscriptionId == _absent
        ? this.guardSubscriptionId
        : guardSubscriptionId as int?,
    guardDataEnabledBefore: guardDataEnabledBefore == _absent
        ? this.guardDataEnabledBefore
        : guardDataEnabledBefore as bool?,
    guardRoamingEnabledBefore: guardRoamingEnabledBefore == _absent
        ? this.guardRoamingEnabledBefore
        : guardRoamingEnabledBefore as bool?,
    guardEnforced: guardEnforced ?? this.guardEnforced,
  );

  Map<String, Object?> toJson() => {
    'state': state,
    'targetIccid': targetIccid,
    'targetAlias': targetAlias,
    'defaultIccid': defaultIccid,
    'defaultAlias': defaultAlias,
    if (defaultReaderId != null) 'defaultReaderId': defaultReaderId,
    if (defaultChipSelector != null) 'defaultChipSelector': defaultChipSelector,
    'readerId': readerId,
    'deadlineEpochMillis': deadlineEpochMillis,
    'guardSubscriptionId': guardSubscriptionId,
    'guardDataEnabledBefore': guardDataEnabledBefore,
    'guardRoamingEnabledBefore': guardRoamingEnabledBefore,
    'guardEnforced': guardEnforced,
  };

  factory _RemoteSession.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('invalid session');
    final map = Map<String, Object?>.from(value);
    if (map['state'] is! String ||
        map['targetIccid'] is! String ||
        map['targetAlias'] is! String ||
        map['defaultIccid'] is! String ||
        map['defaultAlias'] is! String ||
        map['readerId'] is! String ||
        map['deadlineEpochMillis'] is! int) {
      throw const FormatException('invalid session');
    }
    return _RemoteSession(
      state: map['state']! as String,
      targetIccid: map['targetIccid']! as String,
      targetAlias: map['targetAlias']! as String,
      defaultIccid: map['defaultIccid']! as String,
      defaultAlias: map['defaultAlias']! as String,
      defaultReaderId: map['defaultReaderId'] is String
          ? map['defaultReaderId']! as String
          : null,
      defaultChipSelector: map['defaultChipSelector'] is String
          ? map['defaultChipSelector']! as String
          : null,
      readerId: map['readerId']! as String,
      deadlineEpochMillis: map['deadlineEpochMillis']! as int,
      guardSubscriptionId: map['guardSubscriptionId'] is int
          ? map['guardSubscriptionId'] as int
          : null,
      guardDataEnabledBefore: map['guardDataEnabledBefore'] is bool
          ? map['guardDataEnabledBefore'] as bool
          : null,
      guardRoamingEnabledBefore: map['guardRoamingEnabledBefore'] is bool
          ? map['guardRoamingEnabledBefore'] as bool
          : null,
      guardEnforced: map['guardEnforced'] == true,
    );
  }
}

class _PendingDeletion {
  _PendingDeletion({
    required this.token,
    required this.iccid,
    required this.alias,
    required this.expiresAt,
  });

  final String token;
  final String iccid;
  final String alias;
  final DateTime expiresAt;
  int failedAttempts = 0;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class _PendingVoWifiSms {
  const _PendingVoWifiSms({
    required this.nonce,
    required this.peer,
    required this.text,
    required this.expiresAt,
  });

  final String nonce;
  final String peer;
  final String text;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class _ActiveVoWifiUssdSession {
  const _ActiveVoWifiUssdSession({
    required this.nonce,
    required this.sessionId,
    required this.initialCode,
    required this.expiresAt,
  });

  final String nonce;
  final String sessionId;
  final String initialCode;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class _TelegramButton {
  const _TelegramButton(
    this.text,
    this.callbackData, {
    this.style,
  }) : copyText = null,
       webAppUrl = null;

  const _TelegramButton.copy(
    this.text,
    String this.copyText, {
    // ignore: unused_element_parameter
    this.style,
  }) : callbackData = '',
       webAppUrl = null;

  const _TelegramButton.webApp(
    this.text,
    String this.webAppUrl, {
    // ignore: unused_element_parameter
    this.style,
  }) : callbackData = '',
       copyText = null;

  static const Set<String> validStyles = <String>{
    'primary',
    'success',
    'danger',
  };

  final String text;
  final String callbackData;
  final String? copyText;
  final String? webAppUrl;
  final String? style;

  bool get isValid {
    if (style != null && !validStyles.contains(style)) return false;
    if (copyText != null) {
      return copyText!.isNotEmpty && copyText!.length <= 256;
    }
    if (webAppUrl != null) {
      final uri = Uri.tryParse(webAppUrl!);
      return uri != null &&
          uri.scheme.toLowerCase() == 'https' &&
          uri.host.isNotEmpty;
    }
    final cbBytes = utf8.encode(callbackData).length;
    return cbBytes >= 1 && cbBytes <= _TelegramReply.maxCallbackDataBytes;
  }

  Map<String, Object?> toJson() {
    if (copyText != null) {
      return {
        'text': text,
        'copy_text': {'text': copyText!},
        if (style != null) 'style': style,
      };
    }
    if (webAppUrl != null) {
      return {
        'text': text,
        'web_app': {'url': webAppUrl!},
        if (style != null) 'style': style,
      };
    }
    return {
      'text': text,
      'callback_data': callbackData,
      if (style != null) 'style': style,
    };
  }
}

class _TelegramReply {
  const _TelegramReply(
    this.text, {
    this.keyboard = const <List<_TelegramButton>>[],
    this.editMessageId,
  });

  static const int _maxTelegramTextLength = 4000;
  static const int _maxTelegramButtons = 96;
  static const int maxCallbackDataBytes = 64;

  final String text;
  final List<List<_TelegramButton>> keyboard;
  final int? editMessageId;

  _TelegramReply withEditMessageId(int messageId) => _TelegramReply(
    text,
    keyboard: keyboard,
    editMessageId: messageId,
  );

  static String _safeTruncateHtml(String html) {
    if (html.length <= _maxTelegramTextLength) return html;
    const suffix = '\n…（内容过长已截断）';
    final plain = html
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
    final chars = plain.characters;
    var limit = min(chars.length, _maxTelegramTextLength - 64);
    var escaped = const HtmlEscape(
      HtmlEscapeMode.element,
    ).convert(chars.take(limit).toString());
    while (escaped.length + suffix.length > _maxTelegramTextLength && limit > 32) {
      limit = (limit * 0.85).floor();
      escaped = const HtmlEscape(
        HtmlEscapeMode.element,
      ).convert(chars.take(limit).toString());
    }
    return '$escaped$suffix';
  }

  Map<String, Object?> toPayload(String chatId, {bool forEdit = false}) {
    final safeText = _safeTruncateHtml(text);
    final safeKeyboard = <List<Map<String, Object?>>>[];
    var buttonCount = 0;
    for (final row in keyboard) {
      if (row.isEmpty) continue;
      final validRow = <Map<String, Object?>>[];
      for (final btn in row) {
        if (buttonCount + validRow.length >= _maxTelegramButtons) break;
        if (!btn.isValid) continue;
        validRow.add(btn.toJson());
      }
      if (validRow.isEmpty) continue;
      safeKeyboard.add(validRow);
      buttonCount += validRow.length;
      if (buttonCount >= _maxTelegramButtons) break;
    }
    return {
      'chat_id': chatId,
      if (forEdit && editMessageId != null) 'message_id': editMessageId,
      'text': safeText,
      'parse_mode': 'HTML',
      if (safeKeyboard.isNotEmpty)
        'reply_markup': {
          'inline_keyboard': safeKeyboard,
        },
    };
  }
}

/// Public immutable snapshot of a scheduled auto-switch Cron Keep-Alive rule,
/// shared between Telegram `/keepalive` and the in-app Keep-Alive Ledger.
class KeepAliveCronRule {
  const KeepAliveCronRule({
    required this.iccid,
    required this.alias,
    required this.intervalDays,
    required this.dwellSeconds,
    required this.lastRunEpochMillis,
    this.readerId,
    this.chipSelector,
  });

  final String iccid;
  final String alias;
  final int intervalDays;
  final int dwellSeconds;
  final int lastRunEpochMillis;
  final String? readerId;
  final String? chipSelector;

  int get nextRunEpochMillis =>
      lastRunEpochMillis + intervalDays * 24 * 60 * 60 * 1000;
}

class _KeepAliveRule {
  const _KeepAliveRule({
    required this.iccid,
    required this.alias,
    required this.intervalDays,
    required this.dwellSeconds,
    required this.lastRunEpochMillis,
    this.readerId,
    this.chipSelector,
  });

  final String iccid;
  final String alias;
  final int intervalDays;
  final int dwellSeconds;
  final int lastRunEpochMillis;
  final String? readerId;
  final String? chipSelector;

  int get nextRunEpochMillis =>
      lastRunEpochMillis + intervalDays * 24 * 60 * 60 * 1000;

  _KeepAliveRule copyWith({
    String? alias,
    int? intervalDays,
    int? dwellSeconds,
    int? lastRunEpochMillis,
    String? readerId,
    Object? chipSelector = _absent,
  }) => _KeepAliveRule(
    iccid: iccid,
    alias: alias ?? this.alias,
    intervalDays: intervalDays ?? this.intervalDays,
    dwellSeconds: dwellSeconds ?? this.dwellSeconds,
    lastRunEpochMillis: lastRunEpochMillis ?? this.lastRunEpochMillis,
    readerId: readerId ?? this.readerId,
    chipSelector: chipSelector == _absent
        ? this.chipSelector
        : chipSelector as String?,
  );

  Map<String, Object?> toJson() => {
    'iccid': iccid,
    'alias': alias,
    'intervalDays': intervalDays,
    'dwellSeconds': dwellSeconds,
    'lastRunEpochMillis': lastRunEpochMillis,
    'nextRunEpochMillis': nextRunEpochMillis,
    if (readerId != null) 'readerId': readerId,
    if (chipSelector != null) 'chipSelector': chipSelector,
  };

  factory _KeepAliveRule.fromJson(Map value) {
    final map = Map<Object?, Object?>.from(value);
    return _KeepAliveRule(
      iccid: '${map['iccid'] ?? ''}',
      alias: '${map['alias'] ?? ''}',
      intervalDays: (map['intervalDays'] as num?)?.toInt() ?? 90,
      dwellSeconds: (map['dwellSeconds'] as num?)?.toInt() ?? 180,
      lastRunEpochMillis: (map['lastRunEpochMillis'] as num?)?.toInt() ?? 0,
      readerId: map['readerId'] is String ? map['readerId']! as String : null,
      chipSelector: map['chipSelector'] is String
          ? map['chipSelector']! as String
          : null,
    );
  }
}

class _PendingKeepAliveRestore {
  const _PendingKeepAliveRestore({
    this.readerId,
    this.chipSelector,
  });

  final String? readerId;
  final String? chipSelector;

  bool get hasTarget =>
      (readerId != null && readerId!.isNotEmpty) ||
      (chipSelector != null && chipSelector!.isNotEmpty);

  Map<String, Object?> toJson() => {
    if (readerId != null && readerId!.isNotEmpty) 'readerId': readerId,
    if (chipSelector != null && chipSelector!.isNotEmpty)
      'chipSelector': chipSelector,
  };

  factory _PendingKeepAliveRestore.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('invalid pending keep-alive restore');
    }
    final map = Map<Object?, Object?>.from(value);
    final rawReader =
        map['readerId'] is String ? map['readerId']! as String : null;
    final rawChip =
        map['chipSelector'] is String ? map['chipSelector']! as String : null;
    return _PendingKeepAliveRestore(
      readerId: (rawReader != null && rawReader.isNotEmpty) ? rawReader : null,
      chipSelector: (rawChip != null && rawChip.isNotEmpty) ? rawChip : null,
    );
  }
}
