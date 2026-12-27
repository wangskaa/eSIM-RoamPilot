import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nlpa2/services/secure_vault_service.dart';
import 'package:nlpa2/settings/app_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const vaultChannel = MethodChannel('ee.nekoko.secure_vault');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(vaultChannel, (call) async {
      final args = call.arguments as Map<Object?, Object?>?;
      switch (call.method) {
        case 'encrypt':
          final plain = args?['plaintext'] as String;
          return 'enc:v1:${base64.encode(utf8.encode(plain))}';
        case 'decrypt':
          final cipher = args?['ciphertext'] as String;
          final raw = cipher.substring('enc:v1:'.length);
          return utf8.decode(base64.decode(raw));
        default:
          return null;
      }
    });
  });

  tearDown(() {
    AppSettings().debugSetSecureVault(const SecureVaultService());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(vaultChannel, null);
  });

  test('migrates legacy plaintext remoCardPassword and proxySecret into encrypted vault storage on init', () async {
    SharedPreferences.setMockInitialValues({
      'remoCardPassword': 'legacy_remote_pass_123',
      'proxySecret': 'legacy_clash_secret_456',
    });

    final settings = AppSettings();
    settings.debugSetSecureVault(
      const SecureVaultService(channel: vaultChannel, forceNative: true),
    );
    await settings.init();

    // In-memory getters expose decrypted plaintext synchronously.
    expect(settings.remoCardPassword, 'legacy_remote_pass_123');
    expect(settings.proxySecret, 'legacy_clash_secret_456');

    // On-disk SharedPreferences values were transparently upgraded to enc:v1: ciphertext.
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('remoCardPassword'),
      startsWith(SecureVaultService.encryptedPrefix),
    );
    expect(
      prefs.getString('remoCardPassword'),
      isNot(contains('legacy_remote_pass_123')),
    );
    expect(
      prefs.getString('proxySecret'),
      startsWith(SecureVaultService.encryptedPrefix),
    );
    expect(
      prefs.getString('proxySecret'),
      isNot(contains('legacy_clash_secret_456')),
    );

    // Updating secrets writes encrypted ciphertext and suppresses duplicate notifyListeners().
    var notifyCount = 0;
    void listener() => notifyCount++;
    settings.addListener(listener);
    addTearDown(() => settings.removeListener(listener));

    await settings.setProxySecret('new_secret_789');
    expect(notifyCount, 1);
    expect(settings.proxySecret, 'new_secret_789');
    expect(
      prefs.getString('proxySecret'),
      startsWith(SecureVaultService.encryptedPrefix),
    );

    // Setting the identical value again does not spam listeners.
    await settings.setProxySecret('new_secret_789');
    expect(notifyCount, 1);
  });

  test('treats undecryptable enc:v1: ciphertext as null instead of leaking ciphertext and prevents clear race', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(vaultChannel, (call) async {
      if (call.method == 'decrypt') {
        throw PlatformException(code: 'KEYSTORE_INVALIDATED');
      }
      final args = call.arguments as Map<Object?, Object?>?;
      final plain = args?['plaintext'] as String;
      return 'enc:v1:${base64.encode(utf8.encode(plain))}';
    });

    SharedPreferences.setMockInitialValues({
      'remoCardPassword': 'enc:v1:corrupted_payload',
      'proxySecret': 'enc:v1:corrupted_secret',
    });

    final settings = AppSettings();
    settings.debugSetSecureVault(
      const SecureVaultService(channel: vaultChannel, forceNative: true),
    );
    await settings.init();

    expect(settings.remoCardPassword, isNull);
    expect(settings.proxySecret, isNull);

    // Simulate slow async encrypt suspended when setProxySecret(null) runs.
    final encryptGate = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(vaultChannel, (call) async {
      if (call.method == 'encrypt') {
        await encryptGate.future;
        final args = call.arguments as Map<Object?, Object?>?;
        final plain = args?['plaintext'] as String;
        return 'enc:v1:${base64.encode(utf8.encode(plain))}';
      }
      return null;
    });

    final firstWrite = settings.setProxySecret('stale_in_flight_secret');
    await settings.setProxySecret(null);
    encryptGate.complete();
    await firstWrite;

    final prefs = await SharedPreferences.getInstance();
    expect(settings.proxySecret, isNull);
    expect(prefs.getString('proxySecret'), isNull);

    // Empty or whitespace-only values normalize cleanly without storing empty ciphertext.
    await settings.setProxySecret('   ');
    expect(settings.proxySecret, isNull);
    expect(prefs.getString('proxySecret'), isNull);
    await settings.setRemoCardPassword('');
    expect(settings.remoCardPassword, '');

    // If KeyStore encrypt fails transiently, plaintext fallback is preserved and
    // upgraded transparently to enc:v1: on the next healthy init().
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(vaultChannel, (call) async {
      throw PlatformException(code: 'KEYSTORE_BUSY');
    });
    await settings.setProxySecret('fallback_plain_secret');
    expect(settings.proxySecret, 'fallback_plain_secret');
    expect(prefs.getString('proxySecret'), 'fallback_plain_secret');

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(vaultChannel, (call) async {
      final args = call.arguments as Map<Object?, Object?>?;
      if (call.method == 'encrypt') {
        final plain = args?['plaintext'] as String;
        return 'enc:v1:${base64.encode(utf8.encode(plain))}';
      }
      final cipher = args?['ciphertext'] as String;
      return utf8.decode(base64.decode(cipher.substring('enc:v1:'.length)));
    });
    await settings.init();
    expect(settings.proxySecret, 'fallback_plain_secret');
    expect(
      prefs.getString('proxySecret'),
      startsWith(SecureVaultService.encryptedPrefix),
    );
  });
}
