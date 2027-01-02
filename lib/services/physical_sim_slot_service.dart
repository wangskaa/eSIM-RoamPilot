import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/carrier_directory.dart';
import '../utils/mcc_mapper.dart';
import '../utils/otp.dart';
import '../utils/platform_adapter.dart';
import '../utils/swallowed_error.dart';
import 'sms_relay_service.dart';

/// Rootless runtime capabilities reported by `PhysicalSimSlotPlugin`.
@immutable
class PhysicalSimCapabilities {
  const PhysicalSimCapabilities({
    this.shizukuInstalled = false,
    this.shizukuRunning = false,
    this.shizukuPermissionGranted = false,
    this.adbBridgeConnected = false,
    this.canDirectToggle = false,
    this.hasReadPhoneState = false,
    this.hasReadPhoneNumbers = false,
    this.hasReadSms = false,
  });

  final bool shizukuInstalled;
  final bool shizukuRunning;
  final bool shizukuPermissionGranted;
  final bool adbBridgeConnected;
  final bool canDirectToggle;
  final bool hasReadPhoneState;
  final bool hasReadPhoneNumbers;
  final bool hasReadSms;

  factory PhysicalSimCapabilities.fromMap(Map<dynamic, dynamic>? raw) {
    if (raw == null) return const PhysicalSimCapabilities();
    return PhysicalSimCapabilities(
      shizukuInstalled: raw['shizukuInstalled'] == true,
      shizukuRunning: raw['shizukuRunning'] == true,
      shizukuPermissionGranted: raw['shizukuPermissionGranted'] == true,
      adbBridgeConnected: raw['adbBridgeConnected'] == true,
      canDirectToggle: raw['canDirectToggle'] == true,
      hasReadPhoneState: raw['hasReadPhoneState'] == true,
      hasReadPhoneNumbers: raw['hasReadPhoneNumbers'] == true,
      hasReadSms: raw['hasReadSms'] == true,
    );
  }
}

/// Snapshot of a single built-in physical SIM slot (`SIM 1` = 0, `SIM 2` = 1).
@immutable
class PhysicalSimSlotInfo {
  const PhysicalSimSlotInfo({
    required this.slotIndex,
    required this.cardPresent,
    required this.enabled,
    this.simState = 'UNKNOWN',
    this.subscriptionId,
    this.cardId,
    this.isEmbedded = false,
    this.isEuicc = false,
    this.displayName,
    this.simOperatorName,
    this.networkOperatorName,
    this.mcc,
    this.mnc,
    this.countryIso,
    this.iccid,
    this.imsi,
    this.phoneNumber,
    this.serviceState,
    this.roaming = false,
    this.signalDbm,
    this.signalLevel,
    this.networkType,
    this.dataEnabled,
    this.dataRoamingEnabled,
    this.privilegeSource = 'unprivileged',
  });

  final int slotIndex;
  final bool cardPresent;
  final bool enabled;
  final String simState;
  final int? subscriptionId;
  final int? cardId;
  final bool isEmbedded;
  final bool isEuicc;
  final String? displayName;
  final String? simOperatorName;
  final String? networkOperatorName;
  final String? mcc;
  final String? mnc;
  final String? countryIso;
  final String? iccid;
  final String? imsi;
  final String? phoneNumber;
  /// Android `ServiceState`: `0` IN_SERVICE, `1` OUT_OF_SERVICE, `2` EMERGENCY_ONLY, `3` POWER_OFF.
  final int? serviceState;
  final bool roaming;
  final int? signalDbm;
  final int? signalLevel;
  final String? networkType;
  final bool? dataEnabled;
  final bool? dataRoamingEnabled;
  final String privilegeSource;

  String get slotLabel => 'SIM ${slotIndex + 1}';

  String? get plmnLabel =>
      (mcc != null && mcc!.isNotEmpty && mnc != null && mnc!.isNotEmpty)
          ? '$mcc-$mnc'
          : null;

  String? get normalizedIccid {
    final raw = iccid?.trim();
    if (raw == null || raw.isEmpty) return null;
    final clean = raw.replaceAll(RegExp(r'[Ff]+$'), '');
    return clean.isEmpty ? null : clean;
  }

  /// Resolves a Titanium-compliant ISO-3166 country badge code (never `GL`).
  String get resolvedCountryIso {
    final direct = countryIso?.trim().toUpperCase() ?? '';
    if (direct.length == 2 && direct != 'GL' && direct != 'UN' && direct != 'XX') {
      return direct;
    }
    if (mcc != null && mcc!.isNotEmpty) {
      final mapped = MccMapper.mccToCountryCode(
        mcc!,
        mnc: mnc,
        iccid: normalizedIccid,
      ).toUpperCase();
      if (mapped.length == 2 && mapped != 'GL' && mapped != 'UN') {
        return mapped;
      }
    }
    final carrier = matchedCarrier;
    if (carrier != null && carrier.countryCode.length == 2) {
      return carrier.countryCode.toUpperCase();
    }
    return 'GLB';
  }

  CarrierReferenceEntry? get matchedCarrier => CarrierDirectory.findMatch(
        mcc: mcc,
        mnc: mnc,
        carrierName: displayName ?? simOperatorName,
      );

  String get effectiveCarrierTitle {
    for (final candidate in [
      displayName,
      simOperatorName,
      matchedCarrier?.carrierName,
    ]) {
      final trimmed = candidate?.trim() ?? '';
      if (trimmed.isNotEmpty && !_isPlaceholderLabel(trimmed)) {
        return trimmed;
      }
    }
    return plmnLabel != null ? '实体 SIM ($plmnLabel)' : '内置实体 SIM';
  }

  bool get isInService => enabled && serviceState == 0;

  bool get isDomesticCn =>
      mcc == '460' || mcc == '461' || resolvedCountryIso == 'CN';

  /// Stable key for Keep-Alive Ledger & Account Binding Registry.
  /// Uses clean 18-20 digit ICCID when available, or a deterministic slot+PLMN+subId key.
  String get ledgerKey {
    final clean = normalizedIccid;
    if (clean != null && clean.length >= 15) return clean;
    final plmn = '${mcc ?? '000'}${mnc ?? '00'}';
    final sub = subscriptionId ?? 0;
    return 'phys_slot_${slotIndex}_${plmn}_$sub';
  }

  String get defaultCurrency {
    switch (resolvedCountryIso) {
      case 'NZ':
        return 'NZD';
      case 'GB':
        return 'GBP';
      case 'HK':
        return 'HKD';
      case 'DE':
      case 'FR':
      case 'NL':
      case 'EE':
        return 'EUR';
      case 'AU':
        return 'AUD';
      case 'CA':
        return 'CAD';
      case 'SG':
        return 'SGD';
      case 'JP':
        return 'JPY';
      case 'CN':
        return 'CNY';
      default:
        return 'USD';
    }
  }

  int get suggestedKeepAliveDays {
    switch (resolvedCountryIso) {
      case 'NZ':
      case 'PH':
      case 'AU':
        return 365;
      case 'CN':
        return 30;
      default:
        return 180;
    }
  }

  static bool _isPlaceholderLabel(String raw) {
    final lower = raw.toLowerCase();
    return lower == 'no service' ||
        lower == 'emergency calls only' ||
        raw.contains('无服务') ||
        raw.contains('仅限紧急') ||
        raw.contains('只能拨打紧急');
  }

  factory PhysicalSimSlotInfo.fromMap(Map<dynamic, dynamic> raw) {
    String? nonEmptyStr(dynamic v) {
      final s = v?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    int? optInt(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

    return PhysicalSimSlotInfo(
      slotIndex: optInt(raw['slotIndex']) ?? 0,
      cardPresent: raw['cardPresent'] == true,
      enabled: raw['enabled'] == true,
      simState: nonEmptyStr(raw['simState']) ?? 'UNKNOWN',
      subscriptionId: optInt(raw['subscriptionId']),
      cardId: optInt(raw['cardId']),
      isEmbedded: raw['isEmbedded'] == true,
      isEuicc: raw['isEuicc'] == true,
      displayName: nonEmptyStr(raw['displayName']),
      simOperatorName: nonEmptyStr(raw['simOperatorName']),
      networkOperatorName: nonEmptyStr(raw['networkOperatorName']),
      mcc: nonEmptyStr(raw['mcc']),
      mnc: nonEmptyStr(raw['mnc']),
      countryIso: nonEmptyStr(raw['countryIso']),
      iccid: nonEmptyStr(raw['iccid']),
      imsi: nonEmptyStr(raw['imsi']),
      phoneNumber: nonEmptyStr(raw['phoneNumber']),
      serviceState: optInt(raw['serviceState']),
      roaming: raw['roaming'] == true,
      signalDbm: optInt(raw['signalDbm']),
      signalLevel: optInt(raw['signalLevel']),
      networkType: nonEmptyStr(raw['networkType']),
      dataEnabled: raw['dataEnabled'] is bool ? raw['dataEnabled'] as bool : null,
      dataRoamingEnabled: raw['dataRoamingEnabled'] is bool
          ? raw['dataRoamingEnabled'] as bool
          : null,
      privilegeSource: nonEmptyStr(raw['privilegeSource']) ?? 'unprivileged',
    );
  }
}

/// System SMS message matched to a built-in physical SIM slot (`sub_id` / `slot_id`).
@immutable
class PhysicalSlotSmsItem {
  const PhysicalSlotSmsItem({
    required this.id,
    required this.address,
    required this.body,
    required this.dateMs,
    required this.type,
    this.extractedOtp,
  });

  final int id;
  final String address;
  final String body;
  final int dateMs;
  final int type;
  final String? extractedOtp;

  factory PhysicalSlotSmsItem.fromMap(Map<dynamic, dynamic> raw) {
    final body = raw['body']?.toString() ?? '';
    return PhysicalSlotSmsItem(
      id: (raw['id'] as num?)?.toInt() ?? 0,
      address: raw['address']?.toString() ?? '',
      body: body,
      dateMs: (raw['dateMs'] as num?)?.toInt() ?? 0,
      type: (raw['type'] as num?)?.toInt() ?? 1,
      extractedOtp: extractOtpCode(body),
    );
  }
}

/// Active 5-minute temporary slot power-on session for receiving OTPs on a
/// normally powered-off standby physical SIM card.
@immutable
class TempPhysicalSlotSession {
  const TempPhysicalSlotSession({
    required this.slotIndex,
    required this.subscriptionId,
    required this.carrierTitle,
    required this.startedAtMs,
    required this.expiresAtMs,
    this.roamingDataLocked = true,
  });

  final int slotIndex;
  final int subscriptionId;
  final String carrierTitle;
  final int startedAtMs;
  final int expiresAtMs;
  final bool roamingDataLocked;

  Duration remainingAt(DateTime now) {
    final diff = expiresAtMs - now.millisecondsSinceEpoch;
    return diff <= 0 ? Duration.zero : Duration(milliseconds: diff);
  }

  Map<String, dynamic> toJson() => {
        'slotIndex': slotIndex,
        'subscriptionId': subscriptionId,
        'carrierTitle': carrierTitle,
        'startedAtMs': startedAtMs,
        'expiresAtMs': expiresAtMs,
        'roamingDataLocked': roamingDataLocked,
      };

  factory TempPhysicalSlotSession.fromJson(Map<String, dynamic> json) {
    return TempPhysicalSlotSession(
      slotIndex: (json['slotIndex'] as num?)?.toInt() ?? 0,
      subscriptionId: (json['subscriptionId'] as num?)?.toInt() ?? -1,
      carrierTitle: json['carrierTitle']?.toString() ?? 'SIM',
      startedAtMs: (json['startedAtMs'] as num?)?.toInt() ?? 0,
      expiresAtMs: (json['expiresAtMs'] as num?)?.toInt() ?? 0,
      roamingDataLocked: json['roamingDataLocked'] != false,
    );
  }
}

/// Result of toggling a built-in physical SIM slot.
@immutable
class PhysicalSlotToggleResult {
  const PhysicalSlotToggleResult({
    required this.ok,
    this.slotIndex,
    this.subscriptionId,
    this.enabled,
    this.roamingDataLocked = false,
    this.errorCode,
    this.errorMessage,
  });

  final bool ok;
  final int? slotIndex;
  final int? subscriptionId;
  final bool? enabled;
  final bool roamingDataLocked;
  final String? errorCode;
  final String? errorMessage;

  bool get needsShizuku => errorCode == 'SHIZUKU_REQUIRED';
}

typedef PhysicalSimMethodInvoker = Future<dynamic> Function(
  String method, [
  Map<String, dynamic>? arguments,
]);

/// Coordinates rootless built-in physical SIM slot discovery, direct Shizuku/ADB
/// power toggling, and 5-minute temporary OTP auto-shutdown sessions.
class PhysicalSimSlotService extends ChangeNotifier {
  PhysicalSimSlotService({
    PhysicalSimMethodInvoker? invoker,
    DateTime Function()? clock,
    bool? isAndroidOverride,
  })  : _invoker = invoker ?? _defaultInvoke,
        _clock = clock ?? DateTime.now,
        _isAndroidOverride = isAndroidOverride;

  static final Logger _log = Logger('PhysicalSimSlotService');
  static const MethodChannel _channel = MethodChannel('ee.nekoko.physical_sim_slot');
  static const EventChannel _events = EventChannel('ee.nekoko.physical_sim_slot/events');
  static const String _tempSessionPrefsKey = 'physical_sim_temp_session_v1';
  static const String _persistedKnownEuiccSlotsKey =
      'physical_sim_known_euicc_slots_v1';

  static final PhysicalSimSlotService instance = PhysicalSimSlotService();

  final PhysicalSimMethodInvoker _invoker;
  final DateTime Function() _clock;
  final bool? _isAndroidOverride;

  PhysicalSimCapabilities _capabilities = const PhysicalSimCapabilities();
  Map<int, PhysicalSimSlotInfo> _slotsByIndex = const <int, PhysicalSimSlotInfo>{};
  TempPhysicalSlotSession? _tempSession;
  final Set<int> _busySlots = <int>{};
  final Set<int> _knownEuiccSlots = <int>{};
  bool _initialized = false;
  bool _refreshInFlight = false;
  StreamSubscription<dynamic>? _eventSub;
  Timer? _debounceRefreshTimer;
  Timer? _tempExpiryTimer;

  PhysicalSimCapabilities get capabilities => _capabilities;
  List<PhysicalSimSlotInfo> get slots =>
      _slotsByIndex.values.toList()..sort((a, b) => a.slotIndex.compareTo(b.slotIndex));
  TempPhysicalSlotSession? get tempSession => _tempSession;

  bool get _isSupportedPlatform => _isAndroidOverride ?? PlatformX.isAndroid;

  bool isSlotBusy(int slotIndex) => _busySlots.contains(slotIndex);

  /// Returns `true` when OMAPI has confirmed an active removable eUICC card
  /// (e.g. 9eSIM / ESTK / SakuraSIM) inside [slotIndex], so we do not duplicate
  /// that slot as a plain physical SIM card.
  bool isKnownEuiccSlot(int slotIndex) => _knownEuiccSlots.contains(slotIndex);

  /// Records whether OMAPI probing confirmed or refuted an eUICC in [readerId].
  Future<void> markReaderEuiccState(
    String? readerId, {
    required bool isEuicc,
  }) async {
    final idx = parseOmapiSlotIndex(readerId);
    if (idx == null) return;
    final changed = isEuicc
        ? _knownEuiccSlots.add(idx)
        : _knownEuiccSlots.remove(idx);
    if (!changed) return;
    await _persistKnownEuiccSlots();
    notifyListeners();
  }

  Future<void> _restoreKnownEuiccSlots() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_persistedKnownEuiccSlotsKey);
      if (list != null) {
        for (final raw in list) {
          final parsed = int.tryParse(raw);
          if (parsed != null && parsed >= 0) {
            _knownEuiccSlots.add(parsed);
          }
        }
      }
    } catch (e, st) {
      logSwallowed(_log, 'restoreKnownEuiccSlots', e, st);
    }
  }

  Future<void> _persistKnownEuiccSlots() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sorted = _knownEuiccSlots.toList()..sort();
      await prefs.setStringList(
        _persistedKnownEuiccSlotsKey,
        sorted.map((i) => i.toString()).toList(),
      );
    } catch (e, st) {
      logSwallowed(_log, 'persistKnownEuiccSlots', e, st);
    }
  }

  /// Parses an OMAPI reader ID (`omapi:SIM1` -> `0`, `omapi:SIM2` -> `1`).
  static int? parseOmapiSlotIndex(String? readerId) {
    if (readerId == null) return null;
    final m = RegExp(r'^omapi:sim(\d+)$', caseSensitive: false).firstMatch(readerId.trim());
    if (m == null) return null;
    final oneBased = int.tryParse(m.group(1) ?? '');
    if (oneBased == null || oneBased < 1) return null;
    return oneBased - 1;
  }

  PhysicalSimSlotInfo? slotAt(int slotIndex) => _slotsByIndex[slotIndex];

  PhysicalSimSlotInfo? slotForReaderId(String? readerId) {
    final idx = parseOmapiSlotIndex(readerId);
    return idx == null ? null : _slotsByIndex[idx];
  }

  static Future<dynamic> _defaultInvoke(
    String method, [
    Map<String, dynamic>? arguments,
  ]) =>
      _channel.invokeMethod<dynamic>(method, arguments);

  Future<void> ensureInitialized() async {
    if (_initialized || !_isSupportedPlatform) return;
    _initialized = true;
    SmsRelayService.addRecoveryPulseListener(_onNativeRecoveryPulse);
    if (_isAndroidOverride == null) {
      try {
        _eventSub = _events.receiveBroadcastStream().listen(
          (_) => _scheduleDebouncedRefresh(),
          onError: (Object e, StackTrace st) {
            logSwallowed(_log, 'physicalSimEventStream', e, st);
          },
        );
      } catch (e, st) {
        logSwallowed(_log, 'subscribePhysicalSimEvents', e, st);
      }
    }
    await _restoreKnownEuiccSlots();
    await _restorePersistedTempSession();
    await refresh(silent: true);
  }

  void _scheduleDebouncedRefresh() {
    _debounceRefreshTimer?.cancel();
    _debounceRefreshTimer = Timer(const Duration(milliseconds: 450), () {
      unawaited(refresh(silent: true));
    });
  }

  Future<void> refresh({bool silent = false}) async {
    if (!_isSupportedPlatform) return;
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    try {
      final raw = await _invoker('inspectSlots');
      if (raw is Map) {
        final nextCaps = PhysicalSimCapabilities.fromMap(
          raw['capabilities'] as Map<dynamic, dynamic>?,
        );
        final nextSlots = <int, PhysicalSimSlotInfo>{};
        final list = raw['slots'];
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              final info = PhysicalSimSlotInfo.fromMap(item);
              nextSlots[info.slotIndex] = info;
            }
          }
        }
        _capabilities = nextCaps;
        _slotsByIndex = Map<int, PhysicalSimSlotInfo>.unmodifiable(nextSlots);
        var removedStaleEuicc = false;
        for (final entry in nextSlots.entries) {
          if (!entry.value.cardPresent &&
              _knownEuiccSlots.remove(entry.key)) {
            removedStaleEuicc = true;
          }
        }
        if (removedStaleEuicc) {
          unawaited(_persistKnownEuiccSlots());
        }
        notifyListeners();
      }
    } catch (e, st) {
      if (!silent) {
        logSwallowed(_log, 'refreshPhysicalSimSlots', e, st);
      }
    } finally {
      _refreshInFlight = false;
    }
  }

  Future<bool> requestShizukuPermission() async {
    if (!_isSupportedPlatform) return false;
    try {
      final granted = await _invoker('requestShizukuPermission') == true;
      await refresh(silent: true);
      return granted;
    } catch (e, st) {
      logSwallowed(_log, 'requestShizukuPermission', e, st);
      return false;
    }
  }

  Future<bool> openShizukuApp() async {
    if (!_isSupportedPlatform) return false;
    try {
      return await _invoker('openShizukuApp') == true;
    } catch (e, st) {
      logSwallowed(_log, 'openShizukuApp', e, st);
      return false;
    }
  }

  Future<bool> openSystemSimSettings() async {
    if (!_isSupportedPlatform) return false;
    try {
      return await _invoker('openSystemSimSettings') == true;
    } catch (e, st) {
      logSwallowed(_log, 'openSystemSimSettings', e, st);
      return false;
    }
  }

  Future<PhysicalSlotToggleResult> setSlotEnabled(
    int slotIndex, {
    required bool enabled,
    int? subscriptionId,
    bool? lockRoamingData,
    bool preserveTempSession = false,
  }) async {
    if (!_isSupportedPlatform) {
      return const PhysicalSlotToggleResult(
        ok: false,
        errorCode: 'UNSUPPORTED_PLATFORM',
        errorMessage: '仅 Android 设备支持内置物理卡槽控制',
      );
    }
    final current = _slotsByIndex[slotIndex];
    final targetSubId = subscriptionId ?? current?.subscriptionId ?? -1;
    final shouldLockRoaming =
        lockRoamingData ?? (enabled && !(current?.isDomesticCn ?? false));

    _busySlots.add(slotIndex);
    notifyListeners();
    try {
      final raw = await _invoker('setSlotEnabled', <String, dynamic>{
        'slotIndex': slotIndex,
        'subscriptionId': targetSubId,
        'enabled': enabled,
        'lockRoamingData': shouldLockRoaming,
      });
      if (raw is! Map) {
        return const PhysicalSlotToggleResult(
          ok: false,
          errorCode: 'EMPTY_RESPONSE',
          errorMessage: '未收到原生卡槽切换响应',
        );
      }
      final ok = raw['ok'] == true;
      if (ok && !preserveTempSession && _tempSession?.slotIndex == slotIndex) {
        await _clearTempSession();
      }
      // Refresh immediately and schedule a follow-up refresh once modem radio settles.
      await refresh(silent: true);
      if (ok) {
        _scheduleDebouncedRefresh();
      }
      return PhysicalSlotToggleResult(
        ok: ok,
        slotIndex: (raw['slotIndex'] as num?)?.toInt() ?? slotIndex,
        subscriptionId: (raw['subscriptionId'] as num?)?.toInt() ?? targetSubId,
        enabled: raw['enabled'] as bool? ?? enabled,
        roamingDataLocked: raw['roamingDataLocked'] == true,
        errorCode: raw['errorCode']?.toString(),
        errorMessage: raw['errorMessage']?.toString(),
      );
    } catch (e, st) {
      logSwallowed(_log, 'setSlotEnabled($slotIndex, $enabled)', e, st);
      return PhysicalSlotToggleResult(
        ok: false,
        slotIndex: slotIndex,
        errorCode: 'CHANNEL_EXCEPTION',
        errorMessage: e.toString(),
      );
    } finally {
      _busySlots.remove(slotIndex);
      notifyListeners();
    }
  }

  /// Temporarily powers ON a disabled physical SIM slot for [duration] (default 5 min)
  /// with Roaming Data Protection enabled, then automatically powers it back OFF.
  Future<PhysicalSlotToggleResult> startTemporaryEnable(
    int slotIndex, {
    Duration duration = const Duration(minutes: 5),
  }) async {
    final slot = _slotsByIndex[slotIndex];
    final res = await setSlotEnabled(
      slotIndex,
      enabled: true,
      subscriptionId: slot?.subscriptionId,
      lockRoamingData: !(slot?.isDomesticCn ?? false),
      preserveTempSession: true,
    );
    if (!res.ok) return res;

    final now = _clock();
    final session = TempPhysicalSlotSession(
      slotIndex: slotIndex,
      subscriptionId: res.subscriptionId ?? slot?.subscriptionId ?? -1,
      carrierTitle: slot?.effectiveCarrierTitle ?? 'SIM ${slotIndex + 1}',
      startedAtMs: now.millisecondsSinceEpoch,
      expiresAtMs: now.add(duration).millisecondsSinceEpoch,
      roamingDataLocked: res.roamingDataLocked || !(slot?.isDomesticCn ?? false),
    );
    await _saveTempSession(session);
    _armTempExpiryTimer(session);
    unawaited(
      const SmsRelayService()
          .scheduleGatewayRevert(
            DateTime.fromMillisecondsSinceEpoch(session.expiresAtMs),
          )
          .catchError((Object _) {}),
    );
    notifyListeners();
    return res;
  }

  void _onNativeRecoveryPulse(String? _) {
    final session = _tempSession;
    if (session != null && session.remainingAt(_clock()) <= Duration.zero) {
      unawaited(revertTemporaryEnableNow());
    }
  }

  /// Immediately powers OFF the temporary OTP physical SIM slot ahead of countdown expiry.
  Future<PhysicalSlotToggleResult> revertTemporaryEnableNow() async {
    final session = _tempSession;
    if (session == null) {
      return const PhysicalSlotToggleResult(
        ok: false,
        errorCode: 'NO_TEMP_SESSION',
        errorMessage: '当前没有进行中的临时开卡接码会话',
      );
    }
    await _clearTempSession(stopIdleService: false);
    try {
      return await setSlotEnabled(
        session.slotIndex,
        enabled: false,
        subscriptionId: session.subscriptionId,
        lockRoamingData: false,
        preserveTempSession: true,
      );
    } finally {
      await _stopIdleBackgroundServiceIfNoSessions();
    }
  }

  /// Keeps the physical SIM slot permanently ON and cancels the 5-minute auto-off timer.
  Future<void> promoteTemporaryToPermanent() async {
    await _clearTempSession();
    notifyListeners();
  }

  Future<({bool ok, List<PhysicalSlotSmsItem> messages, String? errorCode, String? errorMessage})>
      fetchSlotSms(int slotIndex, {int limit = 20}) async {
    if (!_isSupportedPlatform) {
      return (
        ok: false,
        messages: const <PhysicalSlotSmsItem>[],
        errorCode: 'UNSUPPORTED_PLATFORM',
        errorMessage: '当前平台不支持读取系统卡槽短信',
      );
    }
    final subId = _slotsByIndex[slotIndex]?.subscriptionId ?? -1;
    try {
      final raw = await _invoker('getSlotSms', <String, dynamic>{
        'slotIndex': slotIndex,
        'subscriptionId': subId,
        'limit': limit,
      });
      if (raw is! Map) {
        return (
          ok: false,
          messages: const <PhysicalSlotSmsItem>[],
          errorCode: 'EMPTY_RESPONSE',
          errorMessage: '未收到短信查询响应',
        );
      }
      final ok = raw['ok'] == true;
      final items = <PhysicalSlotSmsItem>[];
      final list = raw['messages'];
      if (list is List) {
        for (final entry in list) {
          if (entry is Map) {
            items.add(PhysicalSlotSmsItem.fromMap(entry));
          }
        }
      }
      return (
        ok: ok,
        messages: items,
        errorCode: raw['errorCode']?.toString(),
        errorMessage: raw['errorMessage']?.toString(),
      );
    } catch (e, st) {
      logSwallowed(_log, 'fetchSlotSms($slotIndex)', e, st);
      return (
        ok: false,
        messages: const <PhysicalSlotSmsItem>[],
        errorCode: 'CHANNEL_EXCEPTION',
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> _saveTempSession(TempPhysicalSlotSession session) async {
    _tempSession = session;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tempSessionPrefsKey, jsonEncode(session.toJson()));
    } catch (e, st) {
      logSwallowed(_log, 'saveTempPhysicalSlotSession', e, st);
    }
  }

  Future<void> _clearTempSession({bool stopIdleService = true}) async {
    _tempExpiryTimer?.cancel();
    _tempExpiryTimer = null;
    _tempSession = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tempSessionPrefsKey);
    } catch (e, st) {
      logSwallowed(_log, 'clearTempPhysicalSlotSession', e, st);
    }
    if (stopIdleService) {
      await _stopIdleBackgroundServiceIfNoSessions();
    }
  }

  Future<void> _stopIdleBackgroundServiceIfNoSessions() async {
    if (!_isSupportedPlatform || _tempSession != null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasGatewaySession =
          (prefs.getString('remote_gateway.session.v1') ?? '').trim().isNotEmpty;
      if (!hasGatewaySession) {
        await const SmsRelayService().cancelGatewayRevert();
      }
    } catch (_) {}
  }

  void _armTempExpiryTimer(TempPhysicalSlotSession session) {
    _tempExpiryTimer?.cancel();
    final remaining = session.remainingAt(_clock());
    if (remaining <= Duration.zero) {
      unawaited(revertTemporaryEnableNow());
      return;
    }
    _tempExpiryTimer = Timer(remaining, () {
      unawaited(revertTemporaryEnableNow());
    });
  }

  Future<void> _restorePersistedTempSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_tempSessionPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await _clearTempSession();
        return;
      }
      final session = TempPhysicalSlotSession.fromJson(decoded);
      _tempSession = session;
      _armTempExpiryTimer(session);
    } catch (e, st) {
      logSwallowed(_log, 'restoreTempPhysicalSlotSession', e, st);
      await _clearTempSession();
    }
  }

  @override
  void dispose() {
    SmsRelayService.removeRecoveryPulseListener(_onNativeRecoveryPulse);
    _debounceRefreshTimer?.cancel();
    _tempExpiryTimer?.cancel();
    unawaited(_eventSub?.cancel() ?? Future<void>.value());
    super.dispose();
  }
}
