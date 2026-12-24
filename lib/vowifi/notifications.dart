import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/local_notification_service.dart';

abstract interface class VoWifiNotifications {
  Future<bool> requestPermission();

  Future<void> showIncoming({
    required int messageId,
    required String lineKey,
    String? sender,
    String? content,
  });
}

class LocalVoWifiNotifications implements VoWifiNotifications {
  const LocalVoWifiNotifications();

  static const MethodChannel _vowifiChannel = MethodChannel(
    'proletarius/vowifi',
  );

  /// Extracts a 4–8 digit OTP verification code from an SMS body, prioritizing
  /// codes adjacent to common verification keywords.
  static String? extractOtpCode(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final keywordAdjacent = RegExp(
      r'(?:验证码|校验码|动态码|安全码|认证码|code|OTP|passcode|PIN|verification)[^\d]{0,16}(\d{4,8})\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (keywordAdjacent != null) {
      return keywordAdjacent.group(1);
    }
    final standalone = RegExp(r'(?<!\d)(\d{4,8})(?!\d)').allMatches(text);
    for (final m in standalone) {
      final candidate = m.group(1)!;
      // Skip obvious 4-digit years like 2024..2035 unless no other code exists.
      if (candidate.length == 4) {
        final year = int.tryParse(candidate);
        if (year != null && year >= 2020 && year <= 2035) continue;
      }
      return candidate;
    }
    return standalone.isNotEmpty ? standalone.first.group(1) : null;
  }

  @override
  Future<bool> requestPermission() =>
      LocalNotificationService().requestVoWifiSmsPermission();

  @override
  Future<void> showIncoming({
    required int messageId,
    required String lineKey,
    String? sender,
    String? content,
  }) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final otp = extractOtpCode(content);
        await _vowifiChannel.invokeMethod<dynamic>(
          'notifySms',
          jsonEncode({
            'message_id': messageId,
            'line_key': lineKey,
            'sender': sender ?? '',
            'content': content ?? '',
            'otp_code': ?otp,
          }),
        );
        return;
      } catch (_) {
        // Fall through to LocalNotificationService if native plugin is absent.
      }
    }
    await LocalNotificationService().showVoWifiSms(
      messageId: messageId,
      lineKey: lineKey,
    );
  }
}
