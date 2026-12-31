import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../services/local_notification_service.dart';
import '../utils/otp.dart' as otp_utils;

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
  static String? extractOtpCode(String? text) =>
      otp_utils.extractOtpCode(text);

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
        final rawOtp = extractOtpCode(content);
        final otp = rawOtp == null ? null : otp_utils.stripOtpPrefix(rawOtp);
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
