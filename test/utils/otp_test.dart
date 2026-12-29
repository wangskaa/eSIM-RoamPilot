import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/utils/otp.dart';
import 'package:nlpa2/vowifi/notifications.dart';

void main() {
  group('Unified OTP extractor (Dart / Kotlin / Web JS parity)', () {
    test('extracts Chinese, Japanese, Korean, and English verification codes', () {
      expect(extractOtpCode('【中国移动】您的验证码为 839201，5分钟内有效。'), '839201');
      expect(extractOtpCode('您的驗證碼：4920，請勿洩露。'), '4920');
      expect(extractOtpCode('【NTT docomo】認証コード: 718293'), '718293');
      expect(extractOtpCode('確認コードは 540912 です。'), '540912');
      expect(extractOtpCode('[Kakao] 인증 코드 [394810]를 입력해주세요.'), '394810');
      expect(extractOtpCode('Your VOXI verification code is 648291.'), '648291');
      expect(extractOtpCode('One-time password: 918273'), '918273');
      expect(
        extractOtpCode('Your verification code is 4821. Order #123456'),
        '4821',
      );
      expect(extractOtpCode('Security code: 2026 (valid for 10 mins)'), '2026');
    });

    test('stripOtpPrefix removes alphabetic prefixes for one-tap digit copy', () {
      expect(stripOtpPrefix('G-482910'), '482910');
      expect(stripOtpPrefix('a-123456'), '123456');
      expect(stripOtpPrefix('648291'), '648291');
    });

    test('preserves uppercase G-123456 prefixes while stripping lowercase hyphen artifacts', () {
      expect(
        extractOtpCode('G-482910 is your Google verification code.'),
        'G-482910',
      );
      expect(extractOtpCode('验证码：A-918273'), 'A-918273');
      expect(extractOtpCode('Your login code: e-123456'), '123456');
    });

    test('ignores standalone calendar years and currency amounts', () {
      expect(extractOtpCode('【2026新春活动】账单通知，祝您新年快乐！'), isNull);
      expect(extractOtpCode('您尾号8899卡消费 USD 1200，余额 5000元。'), isNull);
      expect(extractOtpCode(r'Payment of $4500 or HKD 8800 completed.'), isNull);
      expect(
        extractOtpCode('[10690] Login request token 582914 expires in 2026.'),
        '582914',
      );
      expect(
        extractOtpCode('From +447700900123: 739104'),
        '739104',
      );
    });

    test('formats split keycap OTP preview consistently', () {
      expect(formatSplitOtpPreview('648291'), '648 • 291');
      expect(formatSplitOtpPreview('G-482910'), 'G-482 • 910');
      expect(formatSplitOtpPreview('4920'), '49 • 20');
    });

    test('LocalVoWifiNotifications delegates to unified extractor', () {
      expect(
        LocalVoWifiNotifications.extractOtpCode(
          'G-554433 is your verification code',
        ),
        'G-554433',
      );
    });

    test('passes shared 4-end OTP parity corpus (otp_shared_cases.json)', () {
      final fixture = jsonDecode(
        File('test/fixtures/otp_shared_cases.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      for (final rawCase in fixture['extract'] as List<dynamic>) {
        final c = rawCase as Map<String, dynamic>;
        final body = c['body'] as String;
        final expected = c['otp'] as String?;
        expect(
          extractOtpCode(body),
          expected,
          reason: 'Dart extractOtpCode mismatch for "$body"',
        );
      }
      for (final rawCase in fixture['stripPrefix'] as List<dynamic>) {
        final c = rawCase as Map<String, dynamic>;
        expect(stripOtpPrefix(c['raw'] as String), c['digits'] as String);
      }
    });
  });
}
