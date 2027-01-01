/// Unified one-time passcode (OTP) extractor and formatter shared across SMS
/// relay, Telegram gateway replies, VoWiFi notifications, and the VoWiFi inbox.
///
/// Kept in behavioral parity with `TelegramBotClient.extractOtp` (Kotlin) and
/// `extractOtp` in `cloudflare-tunnel/worker.js` (Web Console).
library;

final RegExp _keywordAdjacentOtpPattern = RegExp(
  r'(?:验证码|驗證碼|动态码|校验码|安全码|认证码|認証コード|確認コード|코드|(?<![A-Za-z])(?:verification\s*code|security\s*code|auth(?:entication)?\s*code|confirmation\s*code|login\s*code|passcode|one-time\s*password|otp|pin|code)\b)[^\d\r\n]{0,20}?((?:(?<![A-Za-z])[A-Z]-)?[0-9]{4,8})(?![0-9])',
  caseSensitive: false,
);

final RegExp _prefixedOtpPattern = RegExp(r'\b([A-Z]-[0-9]{4,8})\b');

final RegExp _standaloneOtpPattern = RegExp(
  r'(?<![0-9+¥￥$€£₩#.-])([0-9]{4,8})(?![0-9%元圆块角分]|\.[0-9])',
);

final RegExp _currencyPrefixGuard = RegExp(
  r'(?:[¥￥$€£₩#]|尾号|尾號|ending\s+in|(?:\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD|NT\$)))\s*$',
  caseSensitive: false,
);

final RegExp _currencySuffixGuard = RegExp(
  r'^\s*(?:元|圆|块|角|分|\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD)\b)',
  caseSensitive: false,
);

String _normalizeMatchedOtp(String raw) {
  if (raw.length > 2 && raw[1] == '-') {
    final code = raw.codeUnitAt(0);
    // Case-insensitive matching allows lowercase `[a-z]-`; only uppercase `A-Z`
    // prefixes (e.g. Google `G-123456`) are real prefixed OTPs.
    if (code < 0x41 || code > 0x5A) {
      return raw.substring(2);
    }
  }
  return raw;
}

/// Extracts a 4–8 digit (or `[A-Z]-` prefixed, such as `G-123456`) verification
/// code from [text], or returns `null` when none is found.
String? extractOtpCode(String? text) {
  if (text == null) return null;
  final body = text.trim();
  if (body.isEmpty) return null;

  final kw = _keywordAdjacentOtpPattern.firstMatch(body);
  final kwGroup = kw?.group(1);
  if (kwGroup != null && kwGroup.isNotEmpty) {
    return _normalizeMatchedOtp(kwGroup);
  }

  final prefixed = _prefixedOtpPattern.firstMatch(body);
  final prefGroup = prefixed?.group(1);
  if (prefGroup != null && prefGroup.isNotEmpty) {
    return prefGroup;
  }

  final candidates = <String>[];
  for (final match in _standaloneOtpPattern.allMatches(body)) {
    final before = body.substring(0, match.start);
    final after = body.substring(match.end);
    if (_currencyPrefixGuard.hasMatch(before) ||
        _currencySuffixGuard.hasMatch(after)) {
      continue;
    }
    final token = match.group(1)!;
    if (token.length == 4) {
      final year = int.tryParse(token);
      if (year != null && year >= 1990 && year <= 2035) {
        continue;
      }
    }
    candidates.add(token);
  }
  if (candidates.isEmpty) return null;
  for (final candidate in candidates) {
    if (candidate.length == 6) return candidate;
  }
  return candidates.first;
}

/// Strips an alphabetic `X-` prefix (e.g. `G-482910` -> `482910`) so one-tap
/// copy actions copy pure digits while the UI keycap cabin still displays `G-`.
String stripOtpPrefix(String raw) {
  final clean = raw.trim();
  if (clean.length > 2 && clean[1] == '-') {
    final code = clean.codeUnitAt(0);
    if ((code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A)) {
      return clean.substring(2);
    }
  }
  return clean;
}

/// Formats an OTP into a split keycap preview (`123 • 456` or `G-123 • 456`).
String formatSplitOtpPreview(String rawOtp) {
  final clean = rawOtp.trim();
  if (clean.length < 4) return clean;
  final dashIdx = clean.indexOf('-');
  if (dashIdx > 0 && dashIdx < clean.length - 1) {
    final prefix = clean.substring(0, dashIdx + 1);
    final digits = clean.substring(dashIdx + 1);
    if (digits.length >= 4) {
      final mid = (digits.length + 1) ~/ 2;
      return '$prefix${digits.substring(0, mid)} • ${digits.substring(mid)}';
    }
  }
  final mid = (clean.length + 1) ~/ 2;
  return '${clean.substring(0, mid)} • ${clean.substring(mid)}';
}
