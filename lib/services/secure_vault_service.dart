import 'dart:convert';

import 'package:flutter/services.dart';

import '../utils/platform_adapter.dart';

/// Platform-backed AES-256-GCM encryption bridge using Android KeyStore
/// (`ee.nekoko.secure_vault`), with safe backwards-compatible passthrough on
/// desktop/test environments or legacy plaintext entries.
class SecureVaultService {
  const SecureVaultService({
    MethodChannel? channel,
    bool? forceNative,
  }) : _channel = channel ?? const MethodChannel('ee.nekoko.secure_vault'),
       _forceNative = forceNative;

  static const String encryptedPrefix = 'enc:v1:';

  final MethodChannel _channel;
  final bool? _forceNative;

  bool get _useNative => _forceNative ?? PlatformX.isAndroid;

  static bool isEncrypted(String? value) =>
      value != null && value.startsWith(encryptedPrefix);

  /// Encrypts [plaintext] using Android KeyStore AES-256-GCM when available.
  /// Returns [plaintext] unchanged on non-Android platforms or if unavailable.
  Future<String> protect(String plaintext) async {
    if (plaintext.isEmpty || isEncrypted(plaintext) || !_useNative) {
      return plaintext;
    }
    try {
      final encrypted = await _channel.invokeMethod<String>('encrypt', {
        'plaintext': plaintext,
      });
      if (encrypted != null && encrypted.isNotEmpty) {
        return encrypted;
      }
    } catch (_) {
      // Fall back safely so storage never fails in headless/test environments.
    }
    return plaintext;
  }

  /// Decrypts an `enc:v1:` ciphertext; returns legacy plaintext untouched.
  Future<String> unprotect(String value) async {
    if (!isEncrypted(value)) return value;
    try {
      final plain = await _channel.invokeMethod<String>('decrypt', {
        'ciphertext': value,
      });
      if (plain != null) return plain;
    } catch (_) {
      // Return empty/unreadable indicator only if needed; caller handles cleanly.
    }
    return value;
  }

  /// Pushes a Keep-Alive summary snapshot to the Android Home Screen AppWidget.
  Future<bool> updateKeepAliveWidget(Map<String, Object?> payload) async {
    if (!_useNative) return false;
    try {
      return await _channel.invokeMethod<bool>('updateKeepAliveWidget', {
            'summaryJson': jsonEncode(payload),
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
