import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// VoWiFi-specific settings; does not change the LPA's device identity.
class VoWifiSettingsStore {
  static const String defaultScope = '__vowifi_default__';
  static const List<String> _persistedKeys = <String>[
    'epdg',
    'epdg_port',
    'proxy',
    'bypass_vpn',
    'imei',
    'smsc',
    'carrier_overrides_yaml',
  ];

  Future<Map<String, String>> load(
    String scope, {
    Map<String, String> defaults = const {},
  }) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_key(scope));
    var values = <String, String>{
      'bypass_vpn': 'true',
      ...defaults,
    };
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          values = {
            ...values,
            for (final key in _persistedKeys)
              if (key != 'bypass_vpn' && decoded[key] is String)
                key: decoded[key] as String,
            if (decoded['bypass_vpn_v2'] is String)
              'bypass_vpn': decoded['bypass_vpn_v2'] as String,
          };
        }
      } catch (_) {
        // Ignore corrupt persisted JSON and fall back to defaults.
      }
    }
    if (!isValidImei(values['imei'] ?? '')) {
      values['imei'] = generateRandomImei();
      await _write(preferences, scope, values);
    }
    return values;
  }

  Future<Map<String, String>> resetOverrides(String scope) async {
    final current = await load(scope);
    final reset = <String, String>{
      'epdg': '',
      'epdg_port': '',
      'proxy': '',
      'bypass_vpn': 'true',
      'imei': isValidImei(current['imei'] ?? '')
          ? current['imei']!
          : generateRandomImei(),
      'smsc': '',
      'carrier_overrides_yaml': '',
    };
    await _write(await SharedPreferences.getInstance(), scope, reset);
    return reset;
  }

  Future<Map<String, String>> save(
    String scope,
    Map<String, dynamic> changes, {
    Map<String, String> defaults = const {},
  }) async {
    final values = await load(scope, defaults: defaults);
    for (final key in _persistedKeys) {
      final incoming = changes[key];
      if (incoming is bool && key == 'bypass_vpn') {
        values[key] = incoming ? 'true' : 'false';
        continue;
      }
      if (incoming is int && key == 'epdg_port') {
        values[key] = incoming > 0 ? incoming.toString() : '';
        continue;
      }
      if (incoming is String) {
        final value = key == 'carrier_overrides_yaml'
            ? incoming.trimRight()
            : incoming.trim();
        if (key == 'imei') {
          if (value.isEmpty) continue;
          if (!isValidImei(value)) {
            throw StateError(
              'IMEI must have 15 digits and a valid check digit',
            );
          }
        }
        if (key == 'epdg_port' && value.isNotEmpty) {
          final parsed = int.tryParse(value);
          if (parsed == null || parsed < 1 || parsed > 65535) {
            throw StateError('ePDG port must be between 1 and 65535');
          }
        }
        values[key] = value;
      }
    }
    await _write(await SharedPreferences.getInstance(), scope, values);
    return values;
  }

  Future<void> _write(
    SharedPreferences preferences,
    String scope,
    Map<String, String> values,
  ) async {
    final payload = <String, String>{
      ...values,
      'bypass_vpn_v2': values['bypass_vpn'] ?? 'true',
    };
    if (!await preferences.setString(_key(scope), jsonEncode(payload))) {
      throw StateError('Could not save Wi-Fi calling settings');
    }
  }

  String _key(String scope) =>
      'vowifi.settings.${sha256.convert(utf8.encode(scope))}';

  static bool isValidImei(String value) =>
      RegExp(r'^\d{15}$').hasMatch(value) &&
      _checkDigit(value.substring(0, 14)) == int.parse(value[14]);

  static String generateRandomImei() {
    final random = Random.secure();
    final digits = '35${List.generate(12, (_) => random.nextInt(10)).join()}';
    return '$digits${_checkDigit(digits)}';
  }

  static int _checkDigit(String digits) {
    var sum = 0;
    for (var index = 0; index < digits.length; index++) {
      var digit = int.parse(digits[index]);
      if (index.isOdd) digit *= 2;
      sum += digit > 9 ? digit - 9 : digit;
    }
    return (10 - sum % 10) % 10;
  }
}
