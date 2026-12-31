import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../adapter/composite_adapter.dart';
import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_safety.dart';
import '../services/remote_gateway_service.dart';
import '../utils/platform_adapter.dart';
import '../utils/swallowed_error.dart';
import 'session_owner.dart';
import 'settings_store.dart';
import 'vowifi_log_store.dart';
import 'vowifi_service.dart';

/// Persisted user intent to keep a built-in OMAPI SIM slot's VoWiFi online
/// across Android reboots, APK updates, and OEM background process kills.
class VoWifiDesiredSession {
  const VoWifiDesiredSession({
    required this.readerId,
    required this.lineKey,
    required this.updatedAtMs,
  });

  final String readerId;
  final String lineKey;
  final int updatedAtMs;

  Map<String, Object> toJson() => <String, Object>{
    'enabled': true,
    'reader_id': readerId,
    'line_key': lineKey,
    'updated_at_ms': updatedAtMs,
  };

  static VoWifiDesiredSession? tryParse(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      if (decoded['enabled'] != true) return null;
      final readerId = (decoded['reader_id'] as String?)?.trim() ?? '';
      if (!readerId.startsWith('omapi:')) return null;
      final lineKey = (decoded['line_key'] as String?)?.trim() ?? readerId;
      final updatedAt = decoded['updated_at_ms'] is int
          ? decoded['updated_at_ms'] as int
          : 0;
      return VoWifiDesiredSession(
        readerId: readerId,
        lineKey: lineKey.isEmpty ? readerId : lineKey,
        updatedAtMs: updatedAt,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Single source of truth (`vowifi.auto_restore.v1` -> Android
/// `FlutterSharedPreferences` key `flutter.vowifi.auto_restore.v1`) shared with
/// `VoWiFiAutoRestorePrefs.kt` and `GatewayBootReceiver.kt`.
class VoWifiAutoRestoreStore {
  static const String prefsKey = 'vowifi.auto_restore.v1';

  static const Set<String> _hardFailureCodes = <String>{
    'peer_notify_authentication_failed',
    'eap_failure',
    'invalid_eap',
    'peer_authentication_failed',
  };

  static const List<String> _hardErrorMarkers = <String>[
    'sim status 69',
    'sim status 98',
    'sim status 6a',
    'invalid sim application',
    'incomplete sim identity',
    'did not provide an imsi',
    'sim rejected aka',
    'invalid aka key',
    'at_mac 校验失败',
    'at_checkcode validation failed',
    "aka' mac",
    'eap failure',
    'authentication_failed',
    'entitlementstatus=0',
    'entitlementstatus=2',
  ];

  static Future<void> arm({
    required String readerId,
    required String lineKey,
    DateTime? now,
  }) async {
    final cleanReader = readerId.trim();
    if (!cleanReader.startsWith('omapi:')) return;
    final cleanLine = lineKey.trim().isEmpty ? cleanReader : lineKey.trim();
    final session = VoWifiDesiredSession(
      readerId: cleanReader,
      lineKey: cleanLine,
      updatedAtMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, jsonEncode(session.toJson()));
  }

  static Future<void> disarm() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
  }

  static Future<VoWifiDesiredSession?> load() async {
    final prefs = await SharedPreferences.getInstance();
    return VoWifiDesiredSession.tryParse(prefs.getString(prefsKey));
  }

  /// Returns `true` only for terminal SIM / AKA / entitlement rejections that
  /// must trip the circuit breaker instead of retrying in the background.
  /// Transient DNS, socket, NAT-T, or timeout failures return `false`.
  static bool isHardAuthOrSimFailure(
    String? errorMessage, {
    String? failureCode,
  }) {
    final normCode = (failureCode ?? '').trim().toLowerCase();
    if (normCode.isNotEmpty && _hardFailureCodes.contains(normCode)) {
      return true;
    }
    final normErr = (errorMessage ?? '').trim().toLowerCase();
    if (normErr.isEmpty) return false;
    for (final marker in _hardErrorMarkers) {
      if (normErr.contains(marker)) return true;
    }
    return false;
  }
}

/// Coordinates unattended VoWiFi auto-restore on Android startup / Doze wakeup
/// while respecting OMAPI poison locks, 5-minute temporary OTP switches, and
/// hard auth circuit breaking.
class VoWifiAutoRestoreService {
  VoWifiAutoRestoreService({
    Adapter Function()? adapterFactory,
    VoWifiSessionOwner? sessionOwner,
    MethodChannel? channel,
    bool Function()? hasTemporarySwitchSession,
    List<Duration>? bootReaderRetryDelays,
  }) : _adapterFactory = adapterFactory ?? CompositeAdapter.new,
       _sessionOwner = sessionOwner ?? VoWifiSessionOwner.instance,
       _channel = channel ?? const MethodChannel('proletarius/vowifi'),
       _hasTemporarySwitchSession =
           hasTemporarySwitchSession ??
           (() => RemoteGatewayService.instance.hasActiveTemporarySession.value),
       _bootReaderRetryDelays =
           bootReaderRetryDelays ??
           const <Duration>[
             Duration(seconds: 2),
             Duration(seconds: 4),
           ];

  static final Logger _log = Logger('VoWifiAutoRestore');
  static final VoWifiAutoRestoreService instance = VoWifiAutoRestoreService();

  final Adapter Function() _adapterFactory;
  final VoWifiSessionOwner _sessionOwner;
  final MethodChannel _channel;
  final bool Function() _hasTemporarySwitchSession;
  final List<Duration> _bootReaderRetryDelays;
  final VoWifiSettingsStore _settingsStore = VoWifiSettingsStore();

  Future<void>? _inFlight;
  bool _haltedForPoisonThisBoot = false;

  /// Installs a fallback channel handler before any `VoWifiService` exists so
  /// native `autoRestoreTick` pulses on a cold engine still reach Dart.
  void installBootstrapListenerIfIdle() {
    if (!PlatformX.isAndroid) return;
    if (_sessionOwner.service != null) return;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'autoRestoreTick') {
        unawaited(restoreIfDesired(trigger: 'doze_pulse'));
        return true;
      }
      return null;
    });
  }

  Future<void> restoreIfDesired({String trigger = 'startup'}) {
    final existing = _inFlight;
    if (existing != null) return existing;
    final run = _restoreInternal(trigger: trigger);
    _inFlight = run;
    return run.whenComplete(() {
      if (identical(_inFlight, run)) {
        _inFlight = null;
      }
    });
  }

  Future<void> _restoreInternal({required String trigger}) async {
    if (!PlatformX.isAndroid || _haltedForPoisonThisBoot) return;
    installBootstrapListenerIfIdle();

    final desired = await VoWifiAutoRestoreStore.load();
    if (desired == null) return;

    final active = _sessionOwner.activeService;
    if (active != null) {
      final isDeadTerminal =
          active.phase == 'failed' &&
          active.status['terminal'] == true &&
          active.status['retrying'] != true;
      if (!isDeadTerminal) return;
      try {
        await active.stopPreservingAutoRestore();
      } catch (e, st) {
        logSwallowed(_log, 'stopDeadTerminalBeforeAutoRestore', e, st);
        return;
      }
    }

    if (_hasTemporarySwitchSession()) {
      VoWifiLogStore.instance.add(
        'CONN',
        '检测到正在执行临时接码切卡，延后 Wi-Fi 通话自动恢复 ($trigger)',
        level: VoWifiLogLevel.info,
      );
      return;
    }

    VoWifiLogStore.instance.add(
      'CONN',
      '检测到在线保持意图 (${desired.readerId})，开始自动恢复 Wi-Fi 通话 ($trigger)…',
      level: VoWifiLogLevel.stage,
    );

    final adapter = _adapterFactory();
    Reader? targetReader;
    Object? lastReaderError;

    for (var attempt = 0; attempt <= _bootReaderRetryDelays.length; attempt++) {
      // Re-check user intent before every retry in case user cancelled meanwhile.
      if (await VoWifiAutoRestoreStore.load() == null) {
        await _stopNativeRecoveryForegroundQuietly();
        return;
      }
      try {
        final readers = await adapter.listReaders();
        for (final r in readers) {
          if (r.id == desired.readerId && VoWifiService.supports(r)) {
            targetReader = r;
            break;
          }
        }
        targetReader ??= readers
            .where((r) => r.id.startsWith('omapi:') && VoWifiService.supports(r))
            .firstOrNull;
        if (targetReader != null) {
          if (adapter.connectedReader?.id != targetReader.id) {
            await adapter.connect(targetReader);
          }
          break;
        }
      } catch (e, st) {
        lastReaderError = e;
        if (isOmapiSessionCorruptedError(e)) {
          _haltedForPoisonThisBoot = true;
          logSwallowed(_log, 'autoRestoreOmapiPoisoned', e, st);
          VoWifiLogStore.instance.add(
            'OMAPI',
            'OMAPI 处于待重启保护锁状态，本次开机暂停自动恢复 Wi-Fi 通话',
            level: VoWifiLogLevel.warn,
          );
          await _stopNativeRecoveryForegroundQuietly();
          return;
        }
      }
      targetReader = null;
      if (attempt < _bootReaderRetryDelays.length) {
        await Future<void>.delayed(_bootReaderRetryDelays[attempt]);
      }
    }

    if (targetReader == null) {
      final errText = lastReaderError != null
          ? VoWifiService.describeError(lastReaderError)
          : '未检测到可用的本机 OMAPI 卡槽';
      if (VoWifiAutoRestoreStore.isHardAuthOrSimFailure(errText)) {
        await VoWifiAutoRestoreStore.disarm();
      }
      VoWifiLogStore.instance.add(
        'CONN',
        '自动恢复暂未就绪：$errText',
        level: VoWifiLogLevel.warn,
      );
      await _stopNativeRecoveryForegroundQuietly();
      return;
    }

    if (_sessionOwner.activeService != null) return;
    if (await VoWifiAutoRestoreStore.load() == null) {
      await _stopNativeRecoveryForegroundQuietly();
      return;
    }

    final savedSettings = await _settingsStore.load(desired.lineKey);
    final startConfig = <String, dynamic>{
      if ((savedSettings['epdg'] ?? '').trim().isNotEmpty)
        'epdg': savedSettings['epdg']!.trim(),
      if ((savedSettings['epdg_port'] ?? '').trim().isNotEmpty)
        'epdg_port': savedSettings['epdg_port']!.trim(),
      if ((savedSettings['proxy'] ?? '').trim().isNotEmpty)
        'proxy': savedSettings['proxy']!.trim(),
      'bypass_vpn': savedSettings['bypass_vpn'] != 'false',
      if ((savedSettings['imei'] ?? '').trim().isNotEmpty)
        'imei': savedSettings['imei']!.trim(),
      if ((savedSettings['smsc'] ?? '').trim().isNotEmpty)
        'smsc': savedSettings['smsc']!.trim(),
      if ((savedSettings['carrier_overrides_yaml'] ?? '').trim().isNotEmpty)
        'carrier_overrides_yaml':
            savedSettings['carrier_overrides_yaml']!.trimRight(),
    };

    final service = _sessionOwner.obtain(
      adapter,
      targetReader,
      desired.lineKey,
    );
    try {
      await service.startForAutoRestore(startConfig);
      if (service.active && await VoWifiAutoRestoreStore.load() == null) {
        await service.stop();
      }
    } catch (e, st) {
      if (isOmapiSessionCorruptedError(e)) {
        _haltedForPoisonThisBoot = true;
        logSwallowed(_log, 'autoRestoreStartOmapiPoisoned', e, st);
        await _stopNativeRecoveryForegroundQuietly();
        return;
      }
      final errMsg = VoWifiService.describeError(e);
      if (VoWifiAutoRestoreStore.isHardAuthOrSimFailure(errMsg)) {
        await VoWifiAutoRestoreStore.disarm();
        VoWifiLogStore.instance.add(
          'CONN',
          '检测到卡片或鉴权硬拒绝，已熔断自动恢复：$errMsg',
          level: VoWifiLogLevel.error,
        );
      } else {
        logSwallowed(_log, 'autoRestoreTransientStartFailure', e, st);
      }
      await _stopNativeRecoveryForegroundQuietly();
    }
  }

  Future<void> _stopNativeRecoveryForegroundQuietly() async {
    if (_sessionOwner.activeService != null) return;
    try {
      await _channel.invokeMethod<dynamic>('stop');
    } catch (e, st) {
      logSwallowed(_log, 'stopNativeRecoveryForegroundQuietly', e, st);
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _haltedForPoisonThisBoot = false;
  }
}
