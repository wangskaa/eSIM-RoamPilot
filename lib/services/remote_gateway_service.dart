import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/error_codes.dart';
import '../utils/mcc_mapper.dart';
import '../utils/otp.dart';
import '../utils/swallowed_error.dart';
import '../utils/zxing_decoder.dart'
    if (dart.library.js_interop) '../utils/zxing_decoder_web.dart';
import '../adapter/omapi/omapi_safety.dart';
import 'adb_bridge_service.dart';
import 'diagnostics_service.dart';
import 'update_notifier.dart';
import 'update_service.dart';
import 'remote_profile_controller.dart';
import 'sms_relay_service.dart';
import 'network_status_service.dart';
import 'vowifi_platform_service.dart';
import 'telegram_registry.dart';
import '../settings/app_settings.dart';
import 'cellular_data_guardian.dart';
import 'proxy_linkage_service.dart';
import 'proxy_mapping_resolver.dart';
import 'mock_location_service.dart';
import 'location_mapping_resolver.dart';
import 'physical_sim_slot_service.dart';
import 'card_ledger_service.dart';
import 'card_vault_service.dart';
import '../adapter/composite_adapter.dart';
import '../adapter/euicc_adapter.dart';
import '../vowifi/session_owner.dart';
import '../vowifi/vowifi_auto_restore.dart';
import '../vowifi/vowifi_log_store.dart';
import '../vowifi/vowifi_service.dart';

part 'remote_gateway_models.dart';
part 'remote_gateway_http_routes.dart';
part 'remote_gateway_dashboard.dart';
part 'remote_gateway_linkage_and_guard.dart';
part 'remote_gateway_telegram_panels.dart';
part 'remote_gateway_telegram_transport.dart';

/// Distinguishes "argument not supplied" from an explicit null in copyWith.
const Object _absent = Object();

/// Interface names that carry mobile data. A carrier CGNAT bearer is also
/// numbered out of 100.64/10, so the address range alone cannot separate it
/// from the tailnet.
const List<String> _cellularInterfacePrefixes = <String>[
  'rmnet',
  'ccmni',
  'pdp',
  'wwan',
  'clat',
  'v4-',
];

bool _isCellularInterface(String name) {
  final lower = name.toLowerCase();
  return _cellularInterfacePrefixes.any(lower.startsWith);
}

bool _looksLikeTailnetInterface(String name) {
  final lower = name.toLowerCase();
  return lower.startsWith('tailscale') || lower.startsWith('ts');
}

bool _isTailscaleAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return bytes.length == 4 && bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127;
  }
  return bytes.length == 16 &&
      bytes[0] == 0xfd &&
      bytes[1] == 0x7a &&
      bytes[2] == 0x11 &&
      bytes[3] == 0x5c &&
      bytes[4] == 0xa1 &&
      bytes[5] == 0xe0;
}

InternetAddress? _firstTailnetAddress(
  ({String name, List<InternetAddress> addresses}) interface,
) {
  for (final type in [InternetAddressType.IPv4, InternetAddressType.IPv6]) {
    for (final address in interface.addresses) {
      if (address.type == type && _isTailscaleAddress(address)) return address;
    }
  }
  return null;
}

/// Picks the address the control API binds to.
///
/// A carrier CGNAT bearer also lives in 100.64/10, and binding there would
/// publish the API on mobile data instead of the tailnet — and never be
/// reachable over Tailscale. The interface name is what separates the two, so
/// mobile bearers are dropped before any range check, and a named tailnet
/// interface is preferred over an unnamed match.
@visibleForTesting
InternetAddress? pickTailnetAddress(
  Iterable<({String name, List<InternetAddress> addresses})> interfaces,
) {
  final usable = interfaces
      .where((interface) => !_isCellularInterface(interface.name))
      .toList(growable: false);
  for (final interface in usable) {
    if (!_looksLikeTailnetInterface(interface.name)) continue;
    final address = _firstTailnetAddress(interface);
    if (address != null) return address;
  }
  for (final interface in usable) {
    final address = _firstTailnetAddress(interface);
    if (address != null) return address;
  }
  return null;
}

/// Whether an automatic resend sweep may run now.
///
/// The first sweep always runs; afterwards one has to wait out the interval, so
/// a dead endpoint cannot turn the 60-second tick into a retry storm.
@visibleForTesting
bool shouldRunAutomaticSmsRetry({
  required DateTime? lastAttempt,
  required DateTime now,
  required Duration interval,
}) => lastAttempt == null || now.difference(lastAttempt) >= interval;

class RemoteGatewayService {
  RemoteGatewayService({
    SmsRelayService smsRelay = const SmsRelayService(),
    RemoteProfileControl? profiles,
    @visibleForTesting CellularDataGuardian? dataGuard,
    @visibleForTesting InternetAddress? bindAddress,
    @visibleForTesting int? listenPort,
    @visibleForTesting List<Duration>? autoRevertRetryBackoffs,
    @visibleForTesting DateTime Function()? clock,
    @visibleForTesting Future<bool> Function(String ticket)? adbBootstrapTicketValidator,
    @visibleForTesting
    ({
      bool Function() isReady,
      Future<void> Function(String peer, String message) sendSms,
    })?
    voWifiSmsBackendOverride,
    @visibleForTesting
    ({
      bool Function() isRegistered,
      Future<Map<String, dynamic>> Function(String code) sendUssd,
      Future<Map<String, dynamic>> Function(String sessionId, String reply)
      continueUssd,
      Future<void> Function(String sessionId) cancelUssd,
    })?
    voWifiUssdBackendOverride,
    @visibleForTesting
    Future<void> Function({
      required bool preserveAutoRestore,
      String? targetReaderId,
    })?
    voWifiLeaseReleaserOverride,
  }) : _smsRelay = smsRelay,
       _profiles = profiles ?? LpaRemoteProfileControl(),
       _dataGuard = dataGuard ?? CellularDataGuardian(),
       _bindAddressOverride = bindAddress,
       _listenPort =
           listenPort ??
           (Platform.environment['FLUTTER_TEST'] == 'true' ? 0 : port),
       _adbBootstrapTicketValidator =
           adbBootstrapTicketValidator ??
           AdbBridgeService.consumeGatewayBootstrapTicket,
       _voWifiSmsBackendOverride = voWifiSmsBackendOverride,
       _voWifiUssdBackendOverride = voWifiUssdBackendOverride,
       _voWifiLeaseReleaserOverride = voWifiLeaseReleaserOverride,
       _autoRevertRetryBackoffs =
           autoRevertRetryBackoffs ?? _defaultAutoRevertRetryBackoffs,
       _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  @visibleForTesting
  static List<Map<String, Object?>> coalesceTelegramUpdateBatch(
    List<Map<String, Object?>> updates,
  ) => _coalesceTelegramUpdateBatchImpl(updates);

  /// Consumes a one-time ticket that only the ADB `shell` user can obtain
  /// (see `GatewayBootstrapTicket.kt`). Loopback alone is not proof of ADB:
  /// every app on the phone can reach 127.0.0.1.
  final Future<bool> Function(String ticket) _adbBootstrapTicketValidator;
  final ({
    bool Function() isReady,
    Future<void> Function(String peer, String message) sendSms,
  })?
  _voWifiSmsBackendOverride;
  final ({
    bool Function() isRegistered,
    Future<Map<String, dynamic>> Function(String code) sendUssd,
    Future<Map<String, dynamic>> Function(String sessionId, String reply)
    continueUssd,
    Future<void> Function(String sessionId) cancelUssd,
  })?
  _voWifiUssdBackendOverride;
  final Future<void> Function({
    required bool preserveAutoRestore,
    String? targetReaderId,
  })?
  _voWifiLeaseReleaserOverride;
  final int _listenPort;

  /// Actual bound TCP port (useful when tests pass `listenPort: 0`).
  int get boundPort => _server?.port ?? _loopbackServer?.port ?? _listenPort;

  late final Map<(String, String), _GatewayHttpRoute> _httpRouteTable =
      _buildHttpRouteTable();

  /// Declarative `(method, path)` keys registered in the gateway HTTP router.
  @visibleForTesting
  Set<(String, String)> get registeredHttpRoutes =>
      _httpRouteTable.keys.toSet();

  static final RemoteGatewayService instance = RemoteGatewayService();
  static const int port = 8787;
  static const Duration sessionDuration = Duration(minutes: 5);
  // A profile switch resets the SIM; the platform keeps answering
  // "Secure Element is not present" for roughly ten seconds afterwards, so a
  // shorter guard let the next switch start inside that window and fail.
  static const Duration switchCooldown = Duration(seconds: 15);
  static const List<Duration> _defaultAutoRevertRetryBackoffs = <Duration>[
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];
  static const String speedtestActivationCode = 'LPA:1\$rsp.truphone.com\$QRF-SPEEDTEST';
  static const String _sessionKey = 'remote_gateway.session.v1';
  static const String _defaultKey = 'remote_gateway.default.v1';
  static const String _lastSwitchKey = 'remote_gateway.last_switch.v1';
  static const String _telegramOffsetKey = 'remote_gateway.telegram_offset.v1';
  static const String _keepAliveKey = 'remote_gateway.keepalive.v1';
  static const String _pendingKeepAliveRestoreKey =
      'remote_gateway.keepalive_restore.v1';
  static const String _ledgerExpiryAlertDayKey =
      'remote_gateway.ledger_expiry_alert_day.v1';
  static final Logger _log = Logger('RemoteGatewayService');

  static const String _estkAidSe0 = 'A06573746B6D65FFFF4953442D522030';
  static const String _estkAidSe1 = 'A06573746B6D65FFFF4953442D522031';
  static const String _unspecifiedChipSelector = '__UNSPECIFIED__';

  /// Emits whenever a temporary switch / keep-alive session starts or ends so
  /// foreground UI banners only run countdown timers while a session is active.
  final ValueNotifier<bool> hasActiveTemporarySession = ValueNotifier<bool>(
    false,
  );

  /// Emits on every temporary session state/target/deadline transition (such as
  /// `waiting_for_service` -> `ready`) so visible UI banners repaint at 0ms.
  final ValueNotifier<int> temporarySessionRevision = ValueNotifier<int>(0);

  /// Emits whenever the remote gateway server starts or stops so navigation
  /// docks and hub status pills stay reactively synchronized.
  final ValueNotifier<bool> runningState = ValueNotifier<bool>(false);

  /// Emits whenever virtual location injection starts or stops so Linkage Hub
  /// pills and segment indicators reflect live GNSS injection immediately.
  final ValueNotifier<bool> mockLocationActive = ValueNotifier<bool>(false);

  String? _lastTempSessionSignature;
  int _activeSessionTotalSeconds = 300;

  void _syncRunningFlag() {
    if (runningState.value != _running) {
      runningState.value = _running;
    }
  }

  void _syncMockLocationFlag(bool active) {
    if (mockLocationActive.value != active) {
      mockLocationActive.value = active;
    }
  }

  void _syncTemporarySessionFlag() {
    final s = _session;
    final active = s != null && s.deadlineEpochMillis > 0;
    if (hasActiveTemporarySession.value != active) {
      hasActiveTemporarySession.value = active;
    }
    final sig = active
        ? '${s.state}|${s.targetAlias}|${s.defaultAlias}|${s.deadlineEpochMillis}'
        : '';
    if (_lastTempSessionSignature != sig) {
      _lastTempSessionSignature = sig;
      temporarySessionRevision.value++;
    }
  }

  static const List<Duration> _telegramRetryBackoffs = <Duration>[
    Duration(seconds: 3),
    Duration(seconds: 6),
    Duration(seconds: 12),
    Duration(seconds: 25),
    Duration(seconds: 45),
  ];

  @visibleForTesting
  static Duration telegramRetryDelayForAttempt(int consecutiveFailures) {
    final idx = (consecutiveFailures <= 1 ? 0 : consecutiveFailures - 1).clamp(
      0,
      _telegramRetryBackoffs.length - 1,
    );
    return _telegramRetryBackoffs[idx];
  }
  /// reader, ESTK chip, or eSIM profile state so foreground UI stays in sync.
  final ValueNotifier<RemoteCardStateChange> cardStateChange =
      ValueNotifier<RemoteCardStateChange>(
        const RemoteCardStateChange(version: 0),
      );

  static String? _estkAidForChipSelector(String? selector) {
    return switch (selector?.toLowerCase()) {
      'estk:se0' => _estkAidSe0,
      'estk:se1' => _estkAidSe1,
      _ => null,
    };
  }

  static String? _otherEstkChipSelector(String? selector) {
    return switch (selector?.toLowerCase()) {
      'estk:se0' => 'estk:SE1',
      'estk:se1' => 'estk:SE0',
      _ => null,
    };
  }

  static String _chipDisplayLabel(String? selector) {
    return switch (selector?.toLowerCase()) {
      'estk:se0' => 'SE0 主芯片',
      'estk:se1' => 'SE1 副芯片',
      _ => '其他芯片/卡槽',
    };
  }

  void _notifyCardStateChanged({String? readerId, String? estkAid}) {
    final prev = cardStateChange.value;
    final nextReaderId = readerId ?? _profiles.selectedReaderId ?? prev.readerId;
    final readerChanged =
        prev.readerId != null &&
        prev.readerId!.isNotEmpty &&
        nextReaderId != null &&
        nextReaderId.isNotEmpty &&
        prev.readerId != nextReaderId;
    cardStateChange.value = RemoteCardStateChange(
      version: prev.version + 1,
      readerId: nextReaderId,
      estkAid: estkAid ?? (readerChanged ? '' : prev.estkAid),
    );
  }

  Future<void> _notifyCurrentCardStateChanged({String? readerId}) async {
    final liveChip = await _currentChipSelector();
    final liveAid = _estkAidForChipSelector(liveChip);
    _notifyCardStateChanged(
      readerId: readerId ?? _profiles.selectedReaderId,
      estkAid: liveAid ?? '',
    );
  }

  Future<String?> _currentChipSelector() async {
    try {
      final readers = await _profiles.listReaders();
      final activeChip = readers
          .where((r) => r.id.toLowerCase().startsWith('estk:') && r.selected)
          .firstOrNull;
      return activeChip?.id;
    } catch (_) {
      return null;
    }
  }

  final SmsRelayService _smsRelay;
  final RemoteProfileControl _profiles;

  /// The card control the gateway drives.
  ///
  /// The network page needs the same instance the REST API uses, or a switch
  /// made in the UI would target a different subscription than one made over
  /// HTTP. Exposing the field keeps a single owner.
  RemoteProfileControl get profiles => _profiles;

  /// Tests bind the REST listener to loopback; production always derives the
  /// address from the Tailscale interface so the API never lands on mobile data.
  final InternetAddress? _bindAddressOverride;
  final List<Duration> _autoRevertRetryBackoffs;
  HttpClient _telegramHttpClient = _createTelegramHttpClient();
  HttpClient _telegramSendHttpClient = _createTelegramHttpClient();
  int _telegramPollGeneration = 0;
  DateTime? _nextRevertAttemptAt;
  bool _revertInFlight = false;
  bool _recoveryPulseRegistered = false;

  void _ensureRecoveryPulseRegistered() {
    if (_recoveryPulseRegistered) return;
    _recoveryPulseRegistered = true;
    SmsRelayService.addRecoveryPulseListener(_onNativeRecoveryPulse);
  }

  void _unregisterRecoveryPulseIfIdle() {
    if (!_recoveryPulseRegistered || _running || _session != null) return;
    _recoveryPulseRegistered = false;
    SmsRelayService.removeRecoveryPulseListener(_onNativeRecoveryPulse);
  }

  void _onNativeRecoveryPulse(String? _) {
    _checkOverdueSessionIfNeeded();
  }

  static HttpClient _createTelegramHttpClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 65);
  Future<void> _operationTail = Future<void>.value();
  HttpServer? _server;
  HttpServer? _loopbackServer;
  String? _serverAddress;
  bool _refreshingServer = false;
  Timer? _serverRefreshTimer;
  Timer? _webhookBoostTimer;
  DateTime? _webhookBoostUntil;
  Timer? _revertTimer;
  Timer? _basebandPollTimer;
  StreamSubscription<NetworkStatusUpdate>? _networkSubscription;
  RemoteGatewayConfiguration? _configuration;
  _RemoteSession? _session;
  _PendingDeletion? _pendingDeletion;
  _PendingVoWifiSms? _pendingVoWifiSms;
  _ActiveVoWifiUssdSession? _activeVoWifiUssd;
  Timer? _voWifiUssdExpiryTimer;
  static const Duration voWifiSmsConfirmTtl = Duration(minutes: 2);
  static const Duration voWifiUssdSessionTtl = Duration(seconds: 60);
  static const Duration _wifiHeartbeatThreshold = Duration(seconds: 55);
  static const Duration _cellularStandbyHeartbeatThreshold = Duration(
    seconds: 295,
  );
  DateTime? _lastWebhookHeartbeatAt;
  String? _lastDeviceNetworkType;
  static int _pendingRestoreGeneration = 0;
  NetworkStatusUpdate? _networkStatus;
  bool _running = false;
  bool _readyNotificationSent = false;
  bool _wasInServiceBeforeSwitch = false;
  bool _sawDisconnectAfterSwitch = false;
  int _switchCompletedAtMillis = 0;
  bool _basebandKickTriggered = false;
  String? _lastTelegramError;
  bool? _wasCharging;
  int _lastHealthAlertMillis = 0;
  final ProxyLinkageService _proxyLinkage = ProxyLinkageService();
  final ProxyMappingResolver _proxyResolver = const ProxyMappingResolver();
  final CellularDataGuardian _dataGuard;
  ProxySnapshot? _proxySnapshot;
  String? _lastLinkedProxyNode;
  int _linkageGeneration = 0;
  DataGuardResult? _lastGuardResult;
  final MockLocationService _mockLocationService = const MockLocationService();
  final LocationMappingResolver _locationResolver = const LocationMappingResolver();
  LocationCoordinate? _lastMockLocation;
  LocationCoordinate? get lastMockLocation => _lastMockLocation;

  /// Current Telegram `/list` one-tap card grid switch mode:
  /// `true` = 5-min temporary OTP mode (`use_temp:<slot>`),
  /// `false` = persistent card switch mode (`use:<slot>`).
  bool _telegramListTempMode = true;

  /// One maintenance run at a time; the 60-second timer must not overlap them.
  bool _maintenanceInFlight = false;

  /// One SMS retry batch at a time, so a code is never delivered twice.
  bool _smsRetryInFlight = false;
  DateTime? _lastAutomaticSmsRetry;

  /// How long to wait between automatic resend sweeps. An unreachable endpoint
  /// makes every sweep take minutes, so they must not be packed together.
  static const Duration _automaticSmsRetryInterval = Duration(minutes: 5);

  bool get isRunning => _running;
  String? get apiUrl => _serverAddress == null
      ? null
      : 'http://$_serverAddress:$port/';

  static String generateApiToken() {
    final bytes = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Future<void> _lifecycleTail = Future<void>.value();

  Future<T> _runLifecycle<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final prev = _lifecycleTail;
    _lifecycleTail = prev.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> start() => _runLifecycle(_startInternal);

  Future<void> _startInternal() async {
    var config = await _smsRelay.loadGatewayConfiguration();
    if (config.apiToken == null || config.apiToken!.length != 43) {
      final token = generateApiToken();
      try {
        await _smsRelay.saveGatewayToken(token);
        config = await _smsRelay.loadGatewayConfiguration();
      } catch (_) {}
    }
    if (!config.enabled) {
      try {
        await _smsRelay.startGateway();
        config = await _smsRelay.loadGatewayConfiguration();
      } catch (_) {}
    }
    final previousConfig = _configuration;
    _configuration = config;
    await _seedOwnerSubscriber(config.telegramChatId);
    if (_running) {
      final telegramChanged =
          previousConfig?.telegramToken != config.telegramToken ||
          previousConfig?.telegramChatId != config.telegramChatId;
      if (telegramChanged) {
        _telegramPollGeneration++;
        _telegramHttpClient.close(force: true);
        _telegramHttpClient = _createTelegramHttpClient();
        _telegramSendHttpClient.close(force: true);
        _telegramSendHttpClient = _createTelegramHttpClient();
        if (config.telegramToken != null && config.telegramChatId != null) {
          unawaited(_pollTelegram(_telegramPollGeneration));
        }
      }
      unawaited(_refreshCachedNetworkSnapshot());
      return;
    }
    _running = true;
    _syncRunningFlag();
    _ensureRecoveryPulseRegistered();
    await _stopNetworkWatch();
    unawaited(_refreshCachedNetworkSnapshot());
    await _restoreFallback();
    await _refreshHttpServer();
    _serverRefreshTimer?.cancel();
    // 60s standby cadence reduces idle radio/CPU wakeups by 67% and lets cellular
    // RRC return to Idle between heartbeats; active esim-hub commands boost to 10s.
    _serverRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _checkOverdueSessionIfNeeded();
      unawaited(_refreshHttpServer());
      unawaited(_runPeriodicMaintenance());
    });
    _telegramPollGeneration++;
    if (config.telegramToken != null && config.telegramChatId != null) {
      unawaited(_pollTelegram(_telegramPollGeneration));
    }
  }

  /// The owner chat receives announcements even when it has not written to
  /// the bot since the registry was introduced.
  Future<void> _seedOwnerSubscriber(String? chatId) async {
    if (chatId == null || chatId.isEmpty) return;
    try {
      await TelegramRegistry.instance.record(chatId, 'Owner');
    } catch (_) {}
  }

  Future<void> resumeIfEnabled() => _runLifecycle(() async {
    final sms = await _smsRelay.loadConfiguration();
    final config = await _smsRelay.loadGatewayConfiguration();
    final session = await _loadSession();
    if (!config.enabled && !sms.enabled && session == null) return;
    if (!config.enabled && !sms.enabled && session != null) {
      // A local UI 5-minute temporary OTP switch survived process restart while
      // the remote HTTP gateway was turned off: restore ONLY the temporary
      // session and auto-revert timer without starting the :8787 HTTP server.
      _ensureRecoveryPulseRegistered();
      try {
        await _restoreFallback();
      } catch (error) {
        _log.warning(
          'Local temporary session could not restore (${_errorCode(error)})',
        );
      }
      return;
    }
    try {
      await _startInternal();
    } catch (error) {
      _log.warning('Remote gateway could not resume (${_errorCode(error)})');
    }
  });

  Future<void> stop() => _runLifecycle(_stopInternal);

  Future<void> _stopInternal() async {
    if (!_running && _session == null) {
      await _smsRelay.stopGateway();
      return;
    }
    if (_session != null) {
      try {
        await _serialize(() => _revert(auto: false));
      } catch (error) {
        _log.warning('Gateway stop could not revert active session (${_errorCode(error)})');
      }
    }
    _running = false;
    _syncRunningFlag();
    _telegramPollGeneration++;
    _revertTimer?.cancel();
    _revertTimer = null;
    _nextRevertAttemptAt = null;
    _unregisterRecoveryPulseIfIdle();
    _basebandPollTimer?.cancel();
    _basebandPollTimer = null;
    _serverRefreshTimer?.cancel();
    _serverRefreshTimer = null;
    _webhookBoostTimer?.cancel();
    _webhookBoostTimer = null;
    _webhookBoostUntil = null;
    _voWifiUssdExpiryTimer?.cancel();
    _voWifiUssdExpiryTimer = null;
    _activeVoWifiUssd = null;
    await _stopNetworkWatch();
    await _server?.close(force: true);
    _server = null;
    await _loopbackServer?.close(force: true);
    _loopbackServer = null;
    _serverAddress = null;
    _telegramHttpClient.close(force: true);
    _telegramHttpClient = _createTelegramHttpClient();
    _telegramSendHttpClient.close(force: true);
    _telegramSendHttpClient = _createTelegramHttpClient();
    _proxyLinkage.close();
    await _smsRelay.stopGateway();
  }

  Future<List<Map<String, Object?>>> listProfiles() async {
    final profiles = await _profiles.listProfiles();
    return profiles.map(_profileJson).toList(growable: false);
  }

  /// Synchronous O(1) snapshot of an active temporary switch / keep-alive session
  /// so Home UI can render a live countdown ring without polling disk/Telephony.
  Map<String, Object?>? get activeTemporarySession {
    final s = _session;
    if (s == null || s.deadlineEpochMillis <= 0) return null;
    final nowMs = _clock().millisecondsSinceEpoch;
    final remain = max(0, (s.deadlineEpochMillis - nowMs) ~/ 1000);
    return {
      'state': s.state,
      'target': s.targetAlias,
      'returnTo': s.defaultAlias,
      'deadlineEpochMillis': s.deadlineEpochMillis,
      'remainingSeconds': remain,
      'totalSeconds': max(_activeSessionTotalSeconds, remain),
    };
  }

  Future<Map<String, Object?>> status() async {
    _checkOverdueSessionIfNeeded();
    if (_running) {
      await _refreshCachedNetworkSnapshot();
    }
    final prefs = await SharedPreferences.getInstance();
    final session = _session ?? await _loadSession();
    final savedDefault = await _loadDefault();
    final subscriptions = _networkStatus?.subscriptions ?? const [];
    final active = _selectMatchingSubscription(subscriptions);
    final nowMillis = _clock().millisecondsSinceEpoch;
    final remaining = session == null || session.deadlineEpochMillis == 0
        ? null
        : max(0, (session.deadlineEpochMillis - nowMillis) ~/ 1000);
    RemoteCardResourceInfo cardInfo = const RemoteCardResourceInfo();
    DeviceHealthStatus health = const DeviceHealthStatus();
    try {
      cardInfo = await _profiles.getCardResourceInfo();
    } catch (_) {}
    try {
      health = await _smsRelay.getDeviceHealth();
    } catch (_) {}
    final keepAliveRules = await listKeepAliveRules();
    int registeredChats = 0;
    try {
      registeredChats = await TelegramRegistry.instance.subscriberCount();
    } catch (_) {}
    String? activeChipName;
    try {
      final readers = await _profiles.listReaders();
      activeChipName = readers
          .where((r) => r.id.toLowerCase().startsWith('estk:') && r.selected)
          .firstOrNull
          ?.name;
    } catch (_) {}
    return {
      'gateway': _running ? 'running' : 'stopped',
      'apiUrl': apiUrl,
      'allowLanHttp': AppSettings().gatewayAllowLanHttp,
      'heartbeatIntervalSeconds':
          isCellularOnlyBackhaul(health.networkType) ? 300 : 60,
      'selectedReader': _profiles.selectedReaderId,
      'selectedChip': ?activeChipName,
      'defaultProfile': savedDefault?.alias,
      'registeredChats': registeredChats,
      'card': cardInfo.toJson(),
      'device': health.toJson(),
      'keepAliveCount': keepAliveRules.length,
      'session': session == null
          ? null
          : {
              'state': session.state,
              'target': session.targetAlias,
              'returnTo': session.defaultAlias,
              'deadlineEpochMillis': session.deadlineEpochMillis,
              'remainingSeconds': remaining,
            },
      'network': active == null
          ? null
          : {
              'slot': active.slotIndex + 1,
              'carrier': active.carrierName ?? active.displayName,
              'registration': active.voiceRegistrationState.name,
              'roaming': active.roaming,
              'signalDbm': active.signalDbm,
              'error': active.error,
            },
      'proxy': {
        'enabled': AppSettings().proxyLinkageEnabled,
        'controllerUrl': AppSettings().proxyControllerUrl,
        'targetGroup': AppSettings().proxyTargetGroup,
        'currentNode': _lastLinkedProxyNode ?? _proxySnapshot?.node,
        'lastLinkedNode': _lastLinkedProxyNode,
        'snapshotNode': _proxySnapshot?.node,
      },
      'location': await locationStatus().catchError(
        (Object _) => <String, Object?>{'injecting': false},
      ),
      'dataGuard': {
        'enabled': AppSettings().dataGuardEnabled,
        'restoreOnRevert': AppSettings().dataGuardRestoreOnRevert,
        'enforced': session?.guardEnforced ?? false,
        'subscriptionId': session?.guardSubscriptionId,
        'restoredDataEnabled': session?.guardDataEnabledBefore,
        'restoredRoamingEnabled': session?.guardRoamingEnabledBefore,
        'lastResult': _lastGuardResult?.toJson(),
      },
      'lastTelegramError': _lastTelegramError,
      'lastSwitchEpochMillis': prefs.getInt(_lastSwitchKey),
    };
  }

  Future<Map<String, Object?>> setDefaultProfile() => _serialize(() async {
    final profiles = await _profiles.listProfiles();
    final active = profiles.where((profile) => profile.enabled).toList();
    if (active.length != 1) {
      throw const RemoteGatewayException('exactly_one_profile_must_be_enabled');
    }
    final profile = active.single;
    final readerId = _profiles.selectedReaderId;
    if (readerId == null) throw const RemoteGatewayException('reader_not_selected');
    final chipSelector = await _currentChipSelector();
    await _saveDefault(_RemoteDefault(
      iccid: profile.iccid,
      alias: profile.alias,
      readerId: readerId,
      chipSelector: chipSelector,
    ));
    if (_session != null) {
      if (_session!.targetIccid == profile.iccid &&
          _session!.state != 'waiting_for_service') {
        _basebandPollTimer?.cancel();
        _basebandPollTimer = null;
        unawaited(_stopNetworkWatch());
        _revertTimer?.cancel();
        _revertTimer = null;
        _session = null;
        _syncTemporarySessionFlag();
        _readyNotificationSent = false;
        await _saveSession(null);
      } else {
        _session = _session!.copyWith(
          defaultIccid: profile.iccid,
          defaultAlias: profile.alias,
          defaultReaderId: readerId,
          defaultChipSelector: chipSelector,
        );
        await _saveSession(_session);
      }
    }
    return {'defaultProfile': profile.alias, 'iccidSuffix': _suffix(profile.iccid)};
  });

  Future<Map<String, Object?>> switchProfile(
    String selector, {
    Duration? duration,
  }) => _serialize(() async {
    final result = await _switchProfile(selector, duration: duration);
    await _savePendingKeepAliveRestore(null);
    return result;
  });

  /// Initiates a local UI 5-minute temporary OTP switch even when the remote
  /// `:8787` HTTP gateway is stopped, sharing the exact same DataGuard,
  /// Proxy/Location linkage, `TemporaryOtpSessionBanner`, and 5-minute
  /// auto-revert closed loop.
  Future<Map<String, Object?>> startLocalTemporarySwitch(
    String selector, {
    Duration duration = const Duration(minutes: 5),
  }) => _serialize(() async {
    _ensureRecoveryPulseRegistered();
    final result = await _switchProfile(
      selector,
      duration: duration,
      allowWhenStopped: true,
    );
    await _savePendingKeepAliveRestore(null);
    return result;
  });

  /// Cancels an active temporary 5-minute OTP session when the user explicitly
  /// performs a permanent profile enable on the phone UI, preventing the old
  /// countdown timer from rolling back the user's explicit permanent switch,
  /// and keeps auto-captured rollback primary card in sync with the user's
  /// actual manual primary card selection.
  Future<void> cancelTemporarySessionForManualSwitch({
    required String enabledIccid,
    required String enabledAlias,
    String? readerId,
    String? chipSelector = _unspecifiedChipSelector,
  }) => _serialize(() async {
    final session = _session;
    if (session != null &&
        readerId != null &&
        readerId.isNotEmpty &&
        session.readerId.isNotEmpty &&
        readerId != session.readerId) {
      return;
    }
    final hadTemporarySession =
        session != null && session.deadlineEpochMillis > 0;
    if (session != null) {
      ++_linkageGeneration;
      _basebandPollTimer?.cancel();
      _basebandPollTimer = null;
      await _stopNetworkWatch();
      _revertTimer?.cancel();
      _revertTimer = null;
      _nextRevertAttemptAt = null;
      if (hadTemporarySession) {
        unawaited(_smsRelay.cancelGatewayRevert().catchError((Object _) {}));
      }
      if (session.guardEnforced) {
        await _restoreDataGuard(
          subscriptionId: session.guardSubscriptionId,
          dataEnabled: session.guardDataEnabledBefore,
          roamingEnabled: session.guardRoamingEnabledBefore,
        ).catchError((Object _) {});
      }
      _lastGuardResult = null;
      _session = null;
      _syncTemporarySessionFlag();
      _readyNotificationSent = false;
      await _saveSession(null);
      _unregisterRecoveryPulseIfIdle();
    }
    final effectiveReaderId = readerId ?? _profiles.selectedReaderId;
    if (effectiveReaderId != null && effectiveReaderId.isNotEmpty) {
      final existingDefault = await _loadDefault();
      if (hadTemporarySession ||
          existingDefault == null ||
          !existingDefault.explicit) {
        final resolvedChip = identical(chipSelector, _unspecifiedChipSelector)
            ? await _currentChipSelector().catchError((Object _) => null)
            : chipSelector;
        await _saveDefault(
          _RemoteDefault(
            iccid: enabledIccid,
            alias: enabledAlias,
            readerId: effectiveReaderId,
            chipSelector: resolvedChip,
            explicit: false,
          ),
        );
      }
    }
  });

  Future<Map<String, Object?>> revertProfile({bool auto = false}) =>
      _serialize(() => _revert(auto: auto));

  Future<Map<String, Object?>> renameProfile(
    String selector,
    String newAlias,
  ) => _serialize(() async {
    if (!_running) throw const RemoteGatewayException('gateway_stopped');
    final cleanAlias = newAlias.trim();
    if (cleanAlias.isEmpty) throw const RemoteGatewayException('alias_required');
    final profiles = await _profiles.listProfiles();
    final target = _resolveProfileSelector(profiles, selector);
    await _profiles.renameProfile(target.iccid, cleanAlias);
    final savedDefault = await _loadDefault();
    if (savedDefault != null && savedDefault.iccid == target.iccid) {
      await _saveDefault(
        _RemoteDefault(
          iccid: savedDefault.iccid,
          alias: cleanAlias,
          readerId: savedDefault.readerId,
          chipSelector: savedDefault.chipSelector,
        ),
      );
    }
    if (_session != null) {
      var updated = _session!;
      if (updated.targetIccid == target.iccid) {
        updated = updated.copyWith(targetAlias: cleanAlias);
      }
      if (updated.defaultIccid == target.iccid) {
        updated = updated.copyWith(defaultAlias: cleanAlias);
      }
      _session = updated;
      await _saveSession(_session);
    }
    final rules = await _loadKeepAliveRules();
    final ruleIdx = rules.indexWhere((r) => r.iccid == target.iccid);
    if (ruleIdx >= 0) {
      rules[ruleIdx] = rules[ruleIdx].copyWith(alias: cleanAlias);
      await _saveKeepAliveRules(rules);
    }
    await _notifyCurrentCardStateChanged();
    return {
      'state': 'renamed',
      'iccid': target.iccid,
      'oldAlias': target.alias,
      'newAlias': cleanAlias,
    };
  });

  Future<List<Map<String, Object?>>> listReaders() async {
    final readers = await _profiles.listReaders();
    return readers.map((r) => r.toJson()).toList(growable: false);
  }

  Future<Map<String, Object?>> selectReader(String selector) =>
      _serialize(() async {
        if (!_running) throw const RemoteGatewayException('gateway_stopped');
        try {
          if (_estkAidForChipSelector(selector) != null) {
            await _releaseActiveVoWifiForCardSwitch(
              preserveAutoRestore: false,
              targetReaderId: _profiles.selectedReaderId,
            );
          }
          final selected = await _profiles.selectReader(selector);
          await _savePendingKeepAliveRestore(null);
          final chipAid = _estkAidForChipSelector(selected.id);
          if (chipAid != null) {
            _notifyCardStateChanged(estkAid: chipAid);
          } else {
            _notifyCardStateChanged(readerId: selected.id, estkAid: '');
          }
          return {
            'state': 'reader_selected',
            'id': selected.id,
            'name': selected.name,
          };
        } on StateError catch (e) {
          throw RemoteGatewayException(e.message);
        }
      });

  static String _normalizeKeepAliveIccid(String iccid) =>
      CardLedgerService.canonicalIccidKey(iccid);

  /// Loads all persisted auto-switch Cron Keep-Alive rules (even when the
  /// gateway server is stopped) so the App Keep-Alive Ledger stays unified.
  Future<List<KeepAliveCronRule>> loadCronKeepAliveRules() async {
    final rules = await _loadKeepAliveRules();
    return rules
        .map(
          (r) => KeepAliveCronRule(
            iccid: r.iccid,
            alias: r.alias,
            intervalDays: r.intervalDays,
            dwellSeconds: r.dwellSeconds,
            lastRunEpochMillis: r.lastRunEpochMillis,
            readerId: r.readerId,
            chipSelector: r.chipSelector,
          ),
        )
        .toList(growable: false);
  }

  /// Creates or updates a Cron Keep-Alive rule from the App Ledger UI so
  /// Telegram `/keepalive` and the background scheduler stay in sync.
  Future<void> upsertCronKeepAliveRuleFromLedger({
    required String iccid,
    required String alias,
    required int intervalDays,
    int? lastRunEpochMillis,
    int dwellSeconds = 180,
    String? readerId,
    String? chipSelector,
  }) async {
    final targetKey = _normalizeKeepAliveIccid(iccid);
    if (targetKey.isEmpty) return;
    final clampedDays = intervalDays.clamp(1, 365);
    final rules = await _loadKeepAliveRules();
    final existingIdx = rules.indexWhere(
      (r) => _normalizeKeepAliveIccid(r.iccid) == targetKey,
    );
    final existing = existingIdx >= 0 ? rules[existingIdx] : null;
    final updated = _KeepAliveRule(
      iccid: existing?.iccid ?? CardLedgerService.normalizeIccid(iccid),
      alias: alias.trim().isNotEmpty ? alias.trim() : (existing?.alias ?? iccid),
      intervalDays: clampedDays,
      dwellSeconds: existing?.dwellSeconds ?? dwellSeconds,
      lastRunEpochMillis:
          lastRunEpochMillis ??
          existing?.lastRunEpochMillis ??
          DateTime.now().millisecondsSinceEpoch,
      readerId: readerId ?? existing?.readerId,
      chipSelector: chipSelector ?? existing?.chipSelector,
    );
    if (existingIdx >= 0) {
      rules[existingIdx] = updated;
    } else {
      rules.add(updated);
    }
    await _saveKeepAliveRules(rules);
  }

  /// Removes a Cron Keep-Alive rule by ICCID (used when turning off auto-cron
  /// in the App Ledger UI).
  Future<void> removeCronKeepAliveRuleByIccid(String iccid) async {
    final targetKey = _normalizeKeepAliveIccid(iccid);
    if (targetKey.isEmpty) return;
    final rules = await _loadKeepAliveRules();
    final before = rules.length;
    rules.removeWhere((r) => _normalizeKeepAliveIccid(r.iccid) == targetKey);
    if (rules.length != before) {
      await _saveKeepAliveRules(rules);
    }
  }

  /// Advances an active Cron Keep-Alive rule's last-run timestamp when the user
  /// marks a card kept-alive in the App Ledger (or sends VoWiFi keep-alive SMS).
  Future<void> stampCronKeepAliveRunByIccid(
    String iccid, {
    int? runAtMs,
    int? intervalDays,
  }) async {
    final targetKey = _normalizeKeepAliveIccid(iccid);
    if (targetKey.isEmpty) return;
    final rules = await _loadKeepAliveRules();
    final idx = rules.indexWhere(
      (r) => _normalizeKeepAliveIccid(r.iccid) == targetKey,
    );
    if (idx < 0) return;
    rules[idx] = rules[idx].copyWith(
      lastRunEpochMillis: runAtMs ?? DateTime.now().millisecondsSinceEpoch,
      intervalDays: intervalDays?.clamp(1, 365),
    );
    await _saveKeepAliveRules(rules);
  }

  Future<void> _syncLedgerFromCronRule(
    _KeepAliveRule rule, {
    CardLedgerService? ledgerService,
  }) async {
    try {
      final svc = ledgerService ?? CardLedgerService();
      await svc.syncFromCronRules([
        KeepAliveCronRule(
          iccid: rule.iccid,
          alias: rule.alias,
          intervalDays: rule.intervalDays,
          dwellSeconds: rule.dwellSeconds,
          lastRunEpochMillis: rule.lastRunEpochMillis,
          readerId: rule.readerId,
          chipSelector: rule.chipSelector,
        ),
      ]);
    } catch (_) {
      // Headless unit tests without SQLite initialized safely ignore sync.
    }
  }

  Future<void> _syncLedgerAfterManualCronRun({
    required String iccid,
    required String alias,
    int? intervalDays,
  }) async {
    try {
      final svc = CardLedgerService();
      final existing = await svc.getLedger(iccid);
      if (existing != null) {
        await svc.markKeepAliveDone(iccid, fromToday: true);
      } else if (intervalDays != null && intervalDays > 0) {
        final now = DateTime.now().millisecondsSinceEpoch;
        await svc.upsertLedger(
          ProfileLedgerEntry(
            iccid: iccid,
            displayLabel: alias.isNotEmpty ? alias : null,
            cycleDays: intervalDays,
            lastKeepaliveMs: now,
            nextExpiryMs: now + intervalDays * 24 * 60 * 60 * 1000,
            keepaliveMethod: '自动切卡驻网 3 分钟 (TG 定时保号)',
            updatedAtMs: now,
          ),
        );
      }
    } catch (_) {
      // Headless unit tests without SQLite initialized safely ignore sync.
    }
  }

  Future<List<Map<String, Object?>>> listKeepAliveRules() async {
    final rules = await _loadKeepAliveRules();
    return rules.map((r) => r.toJson()).toList(growable: false);
  }

  Future<Map<String, Object?>> setKeepAliveRule(
    String selector, {
    required int intervalDays,
    int dwellSeconds = 180,
  }) => _serialize(() async {
    if (!_running) throw const RemoteGatewayException('gateway_stopped');
    final profiles = await _profiles.listProfiles();
    final target = _resolveProfileSelector(profiles, selector);
    final rules = await _loadKeepAliveRules();
    final targetKey = _normalizeKeepAliveIccid(target.iccid);
    rules.removeWhere((r) => _normalizeKeepAliveIccid(r.iccid) == targetKey);
    if (intervalDays <= 0) {
      await _saveKeepAliveRules(rules);
      return {
        'state': 'keepalive_removed',
        'target': target.alias,
        'iccid': target.iccid,
      };
    }
    final clampedDays = intervalDays.clamp(1, 365);
    final clampedDwell = dwellSeconds.clamp(30, 1800);
    final readerId = _profiles.selectedReaderId;
    final chipSelector = await _currentChipSelector();
    final rule = _KeepAliveRule(
      iccid: target.iccid,
      alias: target.alias,
      intervalDays: clampedDays,
      dwellSeconds: clampedDwell,
      lastRunEpochMillis: DateTime.now().millisecondsSinceEpoch,
      readerId: readerId,
      chipSelector: chipSelector,
    );
    rules.add(rule);
    await _saveKeepAliveRules(rules);
    await _syncLedgerFromCronRule(rule);
    return {
      'state': 'keepalive_set',
      'target': target.alias,
      'iccid': target.iccid,
      'intervalDays': clampedDays,
      'dwellSeconds': clampedDwell,
      'nextRunEpochMillis': rule.nextRunEpochMillis,
    };
  });

  /// Cancels any persisted keep-alive restore target after an explicit
  /// user-initiated reader, chip, or profile selection in the phone UI.
  ///
  /// Gateway-triggered UI syncs (such as reacting to [cardStateChange]) must
  /// NOT call this, or the gateway would wipe its own pending restore target.
  Future<void> cancelPendingKeepAliveRestoreForUserSelection() async {
    _pendingRestoreGeneration++;
    await _savePendingKeepAliveRestore(null);
  }

  Future<void> _restoreReaderAndChipWithRetry({
    required String? targetReader,
    required String? targetChip,
    required bool rethrowOnFailure,
  }) async {
    final target = _PendingKeepAliveRestore(
      readerId: (targetReader != null && targetReader.isNotEmpty)
          ? targetReader
          : null,
      chipSelector: (targetChip != null && targetChip.isNotEmpty)
          ? targetChip
          : null,
    );
    if (!target.hasTarget) {
      await _savePendingKeepAliveRestore(null);
      return;
    }
    final restoreGen = _pendingRestoreGeneration;
    const retryDelays = <Duration>[
      Duration(milliseconds: 200),
      Duration(milliseconds: 400),
    ];
    Object? lastError;
    var restored = false;
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      if (_pendingRestoreGeneration != restoreGen) return;
      try {
        if (target.readerId != null &&
            target.readerId != _profiles.selectedReaderId) {
          await _profiles.selectReader(target.readerId!);
          if (_profiles.selectedReaderId != target.readerId) {
            throw const RemoteGatewayException('keepalive_restore_failed');
          }
        }
        if (target.chipSelector != null) {
          if (target.readerId != null &&
              target.readerId != _profiles.selectedReaderId) {
            throw const RemoteGatewayException('keepalive_restore_failed');
          }
          final restoredChip = await _profiles.selectReader(
            target.chipSelector!,
          );
          if (restoredChip.id.toLowerCase() !=
              target.chipSelector!.toLowerCase()) {
            throw const RemoteGatewayException('keepalive_restore_failed');
          }
        }
        restored = true;
        lastError = null;
        break;
      } catch (error) {
        lastError = error;
        if (attempt < retryDelays.length) {
          await Future<void>.delayed(retryDelays[attempt]);
        }
      }
    }
    if (_pendingRestoreGeneration != restoreGen) return;
    if (restored) {
      await _savePendingKeepAliveRestore(null);
    } else {
      await _savePendingKeepAliveRestore(target);
    }
    try {
      await _notifyCurrentCardStateChanged();
    } catch (_) {}
    if (!restored) {
      _log.warning(
        'Failed to restore original reader/chip after keep-alive '
        '(${lastError ?? "unknown"})',
      );
      if (rethrowOnFailure) {
        if (lastError is RemoteGatewayException) {
          throw lastError;
        }
        throw const RemoteGatewayException('keepalive_restore_failed');
      }
    }
  }

  Future<Map<String, Object?>> runKeepAliveNow(String selector) =>
      _serialize(() async {
        if (!_running) throw const RemoteGatewayException('gateway_stopped');
        final rules = await _loadKeepAliveRules();

        // Built-in plain physical SIM slot keep-alive path (`PHYS_SLOT_<idx>_...`):
        // power-cycle via PhysicalSimSlotService without touching eUICC SE0/SE1.
        final physMatch = RegExp(
          r'^PHYS_SLOT_(\d+)_',
          caseSensitive: false,
        ).firstMatch(selector.trim());
        if (physMatch != null) {
          final slotIdx = int.tryParse(physMatch.group(1) ?? '');
          if (slotIdx != null) {
            await PhysicalSimSlotService.instance.refresh(silent: true);
            final slot = PhysicalSimSlotService.instance.slotAt(slotIdx);
            final targetNorm = _normalizeKeepAliveIccid(selector);
            final ruleIdx = rules.indexWhere(
              (r) => _normalizeKeepAliveIccid(r.iccid) == targetNorm,
            );
            final alias = slot != null
                ? '${slot.slotLabel} · ${slot.effectiveCarrierTitle}'
                : (ruleIdx >= 0 ? rules[ruleIdx].alias : 'SIM ${slotIdx + 1}');
            String state = 'already_active';
            int dwell = 300;
            if (slot == null || !slot.enabled) {
              if (!PhysicalSimSlotService.instance.capabilities.canDirectToggle) {
                throw const RemoteGatewayException(
                  'physical_slot_requires_shizuku',
                );
              }
              final toggle = await PhysicalSimSlotService.instance
                  .startTemporaryEnable(slotIdx);
              if (!toggle.ok) {
                throw RemoteGatewayException(
                  toggle.errorCode ?? 'physical_slot_toggle_failed',
                );
              }
              state = 'switching';
            }
            if (ruleIdx >= 0) {
              rules[ruleIdx] = rules[ruleIdx].copyWith(
                alias: alias,
                lastRunEpochMillis: DateTime.now().millisecondsSinceEpoch,
              );
              await _saveKeepAliveRules(rules);
              await _syncLedgerFromCronRule(rules[ruleIdx]);
            } else {
              await _syncLedgerAfterManualCronRun(
                iccid: selector.trim().toUpperCase(),
                alias: alias,
              );
            }
            return {
              'ok': true,
              'state': state,
              'keepAlive': true,
              'dwellSeconds': dwell,
              'physicalSlot': slotIdx + 1,
            };
          }
        }

        await _releaseActiveVoWifiForCardSwitch(
          preserveAutoRestore: true,
          targetReaderId: _profiles.selectedReaderId,
        );
        var profiles = await _profiles.listProfiles();
        final existingPendingRestore = await _loadPendingKeepAliveRestore();
        final liveReaderAtStart = _profiles.selectedReaderId;
        final liveChipAtStart = await _currentChipSelector();
        final originalReader = existingPendingRestore != null
            ? existingPendingRestore.readerId
            : liveReaderAtStart;
        final originalChip = existingPendingRestore != null
            ? existingPendingRestore.chipSelector
            : liveChipAtStart;
        var switchedReaderOrChip =
            existingPendingRestore != null && existingPendingRestore.hasTarget;

        Future<void> markSwitchedAndPersistRestore() async {
          switchedReaderOrChip = true;
          await _savePendingKeepAliveRestore(
            _PendingKeepAliveRestore(
              readerId: originalReader,
              chipSelector: originalChip,
            ),
          );
        }

        RemoteProfileEntry? target;
        try {
          target = _resolveProfileSelector(profiles, selector);
        } on RemoteGatewayException catch (e) {
          if (e.code != 'profile_not_found' && e.code != 'no_profiles') {
            rethrow;
          }
        }
        var keepSwitchedState = false;
        var primaryFailed = false;
        late final RemoteProfileEntry resolvedTarget;
        late final int idx;
        late final int dwell;
        String? currentReaderId;
        String? currentChip;
        late final Map<String, Object?> res;
        try {
          if (target == null) {
            // If no explicit default profile was saved yet, capture the active
            // profile on the current chip BEFORE switching away so auto-revert
            // returns here after the 3-minute keep-alive dwell. Never capture
            // from a leftover target chip while a previous restore is pending.
            if (existingPendingRestore == null &&
                originalReader != null &&
                await _loadDefault() == null) {
              final activeHere = profiles.where((p) => p.enabled).toList();
              if (activeHere.length == 1) {
                await _saveDefault(
                  _RemoteDefault(
                    iccid: activeHere.single.iccid,
                    alias: activeHere.single.alias,
                    readerId: originalReader,
                    chipSelector: originalChip,
                  ),
                );
              }
            }
            final normalized = selector.trim().toLowerCase();
            final matchedRule = rules
                .where(
                  (r) =>
                      r.iccid.toLowerCase() == normalized ||
                      _opaqueProfileId(r.iccid).toLowerCase() == normalized ||
                      r.alias.trim().toLowerCase() == normalized,
                )
                .firstOrNull;
            final targetReader = matchedRule?.readerId;
            var switchedPhysicalReader = false;
            var switchedThisAttempt = false;
            if (targetReader != null &&
                targetReader.isNotEmpty &&
                liveReaderAtStart != targetReader) {
              await _releaseActiveVoWifiForCardSwitch(
                preserveAutoRestore: true,
                targetReaderId: targetReader,
              );
              await _profiles.selectReader(targetReader);
              _notifyCardStateChanged(readerId: targetReader, estkAid: '');
              switchedPhysicalReader = true;
              switchedThisAttempt = true;
              await markSwitchedAndPersistRestore();
            }
            final targetChip =
                matchedRule?.chipSelector ??
                (switchedPhysicalReader
                    ? null
                    : _otherEstkChipSelector(liveChipAtStart));
            if (targetChip != null &&
                targetChip.isNotEmpty &&
                (switchedPhysicalReader ||
                    targetChip.toLowerCase() !=
                        liveChipAtStart?.toLowerCase())) {
              try {
                await _profiles.selectReader(targetChip);
                final aid = _estkAidForChipSelector(targetChip);
                if (aid != null) {
                  _notifyCardStateChanged(
                    readerId: _profiles.selectedReaderId,
                    estkAid: aid,
                  );
                }
                switchedThisAttempt = true;
                await markSwitchedAndPersistRestore();
              } catch (_) {}
            }
            if (switchedThisAttempt) {
              profiles = await _profiles.listProfiles();
              target = _resolveProfileSelector(profiles, selector);
            }
          }
          resolvedTarget = target ?? _resolveProfileSelector(profiles, selector);
          idx = rules.indexWhere((r) => r.iccid == resolvedTarget.iccid);
          dwell = idx >= 0 ? rules[idx].dwellSeconds : 180;
          currentReaderId = _profiles.selectedReaderId;
          currentChip = await _currentChipSelector();
          res = await _switchProfile(
            resolvedTarget.iccid,
            duration: Duration(seconds: dwell),
            allowCrossReaderDefault: true,
          );
          // Only stay on the switched reader/chip when an actual dwell session
          // with auto-revert was started; an `already_active` return does not
          // arm a revert timer, so restore the original reader/chip immediately.
          keepSwitchedState = res['state'] != 'already_active';
          if (keepSwitchedState) {
            await _savePendingKeepAliveRestore(null);
          }
        } catch (_) {
          primaryFailed = true;
          rethrow;
        } finally {
          if (!keepSwitchedState) {
            if (switchedReaderOrChip) {
              await _restoreReaderAndChipWithRetry(
                targetReader: originalReader,
                targetChip: originalChip,
                rethrowOnFailure: !primaryFailed,
              );
            }
            unawaited(
              VoWifiAutoRestoreService.instance
                  .restoreIfDesired(trigger: 'keepalive_no_dwell')
                  .catchError((Object _) {}),
            );
          }
        }
        // Only stamp the run once the switch (and any required restore on
        // already_active) actually landed: a cooldown rejection, card error,
        // or restore failure must leave the rule due, otherwise a failed
        // 保号 pass silently postpones the next attempt by a whole interval.
        if (idx >= 0) {
          rules[idx] = rules[idx].copyWith(
            alias: resolvedTarget.alias,
            lastRunEpochMillis: DateTime.now().millisecondsSinceEpoch,
            readerId: currentReaderId,
            chipSelector: currentChip,
          );
          await _saveKeepAliveRules(rules);
          await _syncLedgerFromCronRule(rules[idx]);
        } else {
          await _syncLedgerAfterManualCronRun(
            iccid: resolvedTarget.iccid,
            alias: resolvedTarget.alias,
          );
        }
        return {
          ...res,
          'keepAlive': true,
          'dwellSeconds': dwell,
        };
      });

  Future<Map<String, Object?>> downloadProfile(
    String activationCode, {
    String? confirmationCode,
    void Function(String message)? onStatus,
  }) => _serialize(() async {
    if (!_running) throw const RemoteGatewayException('gateway_stopped');
    final code = activationCode.trim();
    if (code.isEmpty) throw const RemoteGatewayException('activation_code_required');
    if (_session != null && _session!.state == 'waiting_for_service') {
      throw const RemoteGatewayException('waiting_for_baseband');
    }
    final iccid = await _profiles.downloadProfile(
      code,
      confirmationCode: confirmationCode,
      onStatus: onStatus,
    );
    await _notifyCurrentCardStateChanged();
    return {
      'state': 'downloaded',
      'iccid': iccid,
    };
  });

  Future<Map<String, Object?>> requestDeleteProfile(String selector) =>
      _serialize(() async {
    if (!_running) throw const RemoteGatewayException('gateway_stopped');
    final normalizedSelector = selector.trim();
    if (normalizedSelector.isEmpty) throw const RemoteGatewayException('profile_required');

    final profiles = await _profiles.listProfiles();
    if (profiles.isEmpty) throw const RemoteGatewayException('no_profiles');

    final target = _resolveProfileSelector(profiles, normalizedSelector);

    if (target.enabled) {
      throw const RemoteGatewayException('cannot_delete_active_profile');
    }

    final savedDefault = await _loadDefault();
    final effectiveDefaultIccid = savedDefault?.iccid ?? _session?.defaultIccid;
    if (effectiveDefaultIccid == target.iccid) {
      throw const RemoteGatewayException('cannot_delete_default_profile');
    }

    final token = (100000 + Random.secure().nextInt(900000)).toString();
    _pendingDeletion = _PendingDeletion(
      token: token,
      iccid: target.iccid,
      alias: target.alias,
      expiresAt: DateTime.now().add(const Duration(minutes: 2)),
    );

    return {
      'state': 'confirm_required',
      'token': token,
      'target': target.alias,
      'iccid': target.iccid,
    };
  });

  Future<Map<String, Object?>> confirmDeleteProfile(
    String token, {
    String? expectedProfile,
  }) =>
      _serialize(() async {
    if (!_running) throw const RemoteGatewayException('gateway_stopped');
    final cleanToken = token.trim();
    if (cleanToken.isEmpty) throw const RemoteGatewayException('token_required');

    final pending = _pendingDeletion;
    if (pending == null || pending.isExpired) {
      _pendingDeletion = null;
      throw const RemoteGatewayException('delete_token_expired');
    }

    if (!_constantTimeEquals(pending.token, cleanToken)) {
      pending.failedAttempts++;
      if (pending.failedAttempts >= 3) {
        _pendingDeletion = null;
      }
      throw const RemoteGatewayException('invalid_delete_token');
    }

    final profiles = await _profiles.listProfiles();
    final cleanExpected = expectedProfile?.trim();
    if (cleanExpected != null && cleanExpected.isNotEmpty) {
      final expectedTarget = _resolveProfileSelector(profiles, cleanExpected);
      if (expectedTarget.iccid != pending.iccid) {
        throw const RemoteGatewayException('delete_target_mismatch');
      }
    }

    _pendingDeletion = null;

    final target = profiles.where((p) => p.iccid == pending.iccid).firstOrNull;
    if (target == null) throw const RemoteGatewayException('profile_not_found');
    if (target.enabled) throw const RemoteGatewayException('cannot_delete_active_profile');
    final savedDefault = await _loadDefault();
    final effectiveDefaultIccid = savedDefault?.iccid ?? _session?.defaultIccid;
    if (effectiveDefaultIccid == target.iccid) {
      throw const RemoteGatewayException('cannot_delete_default_profile');
    }
    await _profiles.deleteProfile(pending.iccid);
    final rules = await _loadKeepAliveRules();
    final beforeCount = rules.length;
    rules.removeWhere((r) => r.iccid == pending.iccid);
    if (rules.length != beforeCount) {
      await _saveKeepAliveRules(rules);
    }
    await _notifyCurrentCardStateChanged();
    return {
      'state': 'deleted',
      'target': pending.alias,
      'iccid': pending.iccid,
    };
  });
  RemoteProfileEntry _resolveProfileSelector(
    List<RemoteProfileEntry> profiles,
    String selector,
  ) {
    final normalizedSelector = selector.trim().toLowerCase();
    if (normalizedSelector.isEmpty) {
      throw const RemoteGatewayException('profile_required');
    }
    if (profiles.isEmpty) throw const RemoteGatewayException('no_profiles');
    final slotIdx = int.tryParse(normalizedSelector);
    if (slotIdx != null && slotIdx >= 1 && slotIdx <= profiles.length) {
      return profiles[slotIdx - 1];
    }
    var candidates = profiles.where((profile) {
      return profile.iccid.toLowerCase() == normalizedSelector ||
          _opaqueProfileId(profile.iccid).toLowerCase() == normalizedSelector ||
          profile.alias.trim().toLowerCase() == normalizedSelector;
    }).toList();
    if (candidates.isEmpty &&
        RegExp(r'^[0-9a-f]{4,8}$').hasMatch(normalizedSelector)) {
      candidates = profiles.where((profile) {
        final rawLower = profile.iccid.toLowerCase();
        final trimmedBcd = rawLower.replaceAll(RegExp(r'f+$'), '');
        return trimmedBcd.endsWith(normalizedSelector) ||
            rawLower.endsWith(normalizedSelector);
      }).toList();
    }
    if (candidates.isEmpty) {
      throw const RemoteGatewayException('profile_not_found');
    }
    if (candidates.length > 1) {
      throw const RemoteGatewayException('profile_alias_ambiguous_use_iccid');
    }
    return candidates.single;
  }

  Future<Map<String, Object?>> _switchProfile(
    String selector, {
    Duration? duration,
    bool allowCrossReaderDefault = false,
    bool allowWhenStopped = false,
  }) async {
    if (!_running && !allowWhenStopped) {
      throw const RemoteGatewayException('gateway_stopped');
    }
    final initialReaderId = _profiles.selectedReaderId;
    await _releaseActiveVoWifiForCardSwitch(
      preserveAutoRestore: duration != null,
      targetReaderId: initialReaderId,
    );
    final profiles = await _profiles.listProfiles();
    if (profiles.isEmpty) throw const RemoteGatewayException('no_profiles');
    final readerId = _profiles.selectedReaderId;
    if (readerId == null) throw const RemoteGatewayException('reader_not_selected');

    final active = profiles.where((profile) => profile.enabled).toList();
    if (active.length > 1) {
      throw const RemoteGatewayException('exactly_one_profile_must_be_enabled');
    }

    final target = _resolveProfileSelector(profiles, selector);
    if (target.enabled) {
      return {'state': 'already_active', 'target': target.alias};
    }

    final currentChip = await _currentChipSelector();
    final loadedDefault = await _loadDefault();
    if (!allowCrossReaderDefault &&
        loadedDefault != null &&
        loadedDefault.readerId != readerId) {
      throw const RemoteGatewayException('default_profile_reader_mismatch');
    }
    final defaultOnCurrentReader =
        loadedDefault != null && loadedDefault.readerId == readerId;
    final defaultOnCurrentChip = loadedDefault != null &&
        defaultOnCurrentReader &&
        profiles.any((profile) => profile.iccid == loadedDefault.iccid);
    var existingDefault = loadedDefault;
    // Smooth migration: if a default card was saved before chipSelector
    // tracking existed and we are on the opposite SE chip of the same dual-SE
    // slot, probe the other chip once to backfill its chipSelector.
    if (loadedDefault != null &&
        defaultOnCurrentReader &&
        !defaultOnCurrentChip &&
        currentChip != null &&
        currentChip.isNotEmpty &&
        (loadedDefault.chipSelector == null ||
            loadedDefault.chipSelector!.isEmpty)) {
      final otherChip = _otherEstkChipSelector(currentChip);
      if (otherChip != null) {
        try {
          await _profiles.selectReader(otherChip);
          final otherProfiles = await _profiles.listProfiles();
          if (otherProfiles.any((p) => p.iccid == loadedDefault.iccid)) {
            existingDefault = _RemoteDefault(
              iccid: loadedDefault.iccid,
              alias: loadedDefault.alias,
              readerId: loadedDefault.readerId,
              chipSelector: otherChip,
            );
            await _saveDefault(existingDefault);
          }
        } catch (_) {
        } finally {
          try {
            await _profiles.selectReader(currentChip);
          } catch (_) {}
        }
      }
    }
    final canCrossReaderRevert =
        allowCrossReaderDefault &&
        existingDefault != null &&
        existingDefault.readerId != readerId;
    final canCrossChipRevert =
        defaultOnCurrentReader &&
        existingDefault != null &&
        currentChip != null &&
        currentChip.isNotEmpty &&
        existingDefault.chipSelector != null &&
        existingDefault.chipSelector!.isNotEmpty &&
        existingDefault.chipSelector!.toLowerCase() !=
            currentChip.toLowerCase();
    final hasRunningTemporarySession =
        _session != null && _session!.deadlineEpochMillis > 0;
    late final _RemoteDefault savedDefault;
    if (duration != null &&
        !hasRunningTemporarySession &&
        active.length == 1 &&
        existingDefault != null &&
        !existingDefault.explicit &&
        active.single.iccid != existingDefault.iccid) {
      final current = active.single;
      savedDefault = _RemoteDefault(
        iccid: current.iccid,
        alias: current.alias,
        readerId: readerId,
        chipSelector: currentChip,
        explicit: false,
      );
      await _saveDefault(savedDefault);
    } else if (existingDefault != null && defaultOnCurrentChip) {
      if (existingDefault.chipSelector == null && currentChip != null) {
        savedDefault = _RemoteDefault(
          iccid: existingDefault.iccid,
          alias: existingDefault.alias,
          readerId: existingDefault.readerId,
          chipSelector: currentChip,
          explicit: existingDefault.explicit,
        );
        await _saveDefault(savedDefault);
      } else {
        savedDefault = existingDefault;
      }
    } else if (existingDefault != null &&
        (canCrossReaderRevert || canCrossChipRevert)) {
      // Default card lives on another physical reader (cross-reader keep-alive)
      // or on the other SE chip of the same dual-SE slot: keep it as the
      // rollback target so auto-revert & /back switch back and re-enable it.
      savedDefault = existingDefault;
    } else if (active.length == 1) {
      final current = active.single;
      savedDefault = _RemoteDefault(
        iccid: current.iccid,
        alias: current.alias,
        readerId: readerId,
        chipSelector: currentChip,
        explicit: false,
      );
      await _saveDefault(savedDefault);
    } else if (duration == null) {
      // Standby chip with 0 enabled profiles and no cross-chip default:
      // allow permanent enable and adopt the target as default.
      savedDefault = _RemoteDefault(
        iccid: target.iccid,
        alias: target.alias,
        readerId: readerId,
        chipSelector: currentChip,
        explicit: false,
      );
      await _saveDefault(savedDefault);
    } else {
      throw const RemoteGatewayException('no_active_profile_to_revert');
    }
    if (_session != null && _session!.state == 'switching') {
      throw const RemoteGatewayException('switch_in_progress');
    }
    await _checkCooldown();
    await _refreshCachedNetworkSnapshot();
    final currentSub = _selectMatchingSubscription(
      _networkStatus?.subscriptions ?? const <NetworkStatusSubscription>[],
    );
    final wasInService =
        currentSub?.voiceRegistrationState == VoiceRegistrationState.inService;
    final previousSession = _session;
    final previousReady = _readyNotificationSent;
    final deadline = duration == null ? null : _clock().add(duration);
    final deadlineMillis = deadline?.millisecondsSinceEpoch ?? 0;
    if (duration != null && duration.inSeconds > 0) {
      _activeSessionTotalSeconds = duration.inSeconds;
    }
    _session = _RemoteSession(
      state: 'switching',
      targetIccid: target.iccid,
      targetAlias: target.alias,
      defaultIccid: savedDefault.iccid,
      defaultAlias: savedDefault.alias,
      defaultReaderId: savedDefault.readerId,
      defaultChipSelector: savedDefault.chipSelector,
      readerId: readerId,
      deadlineEpochMillis: deadlineMillis,
    );
    _readyNotificationSent = false;
    _wasInServiceBeforeSwitch = wasInService;
    _sawDisconnectAfterSwitch = false;
    await _saveSession(_session);
    _basebandKickTriggered = false;
    _lastLinkedProxyNode = null;
    final linkageGen = ++_linkageGeneration;
    if (AppSettings().proxyLinkageEnabled || AppSettings().mockLocationLinkageEnabled) {
      unawaited(_triggerProxySwitch(target, generation: linkageGen).catchError((Object e) {
        _log.warning('Proxy linkage switch failed: ${_redactSensitiveText('$e')}');
      }));
    }

    try {
      if (readerId != initialReaderId) {
        await _releaseActiveVoWifiForCardSwitch(
          preserveAutoRestore: deadline != null,
          targetReaderId: readerId,
        );
      }
      // Best effort before the card even resets: if the slot already has a
      // subscription, its data is off before the new profile can attach.
      await _applyDataGuard(preferredSlot: _profiles.networkSlotIndex);
      await _profiles.enableProfile(target.iccid);
    } catch (error) {
      // Invalidate any in-flight proxy/location switch so a slow network call
      // cannot finish after the restore below and leave the phone on the
      // target profile's node/coordinates.
      ++_linkageGeneration;
      // The guard may already have switched data off for the target slot; a
      // failed switch must not leave the phone with data disabled and no
      // session to restore it later.
      final failed = _session;
      if (failed != null && failed.guardEnforced) {
        await _restoreDataGuard(
          subscriptionId: failed.guardSubscriptionId,
          dataEnabled: failed.guardDataEnabledBefore,
          roamingEnabled: failed.guardRoamingEnabledBefore,
        ).catchError((Object _) {});
      }
      if (AppSettings().proxyLinkageEnabled && AppSettings().proxyAutoRestore) {
        unawaited(_triggerProxyRestore(
          targetDefaultIccid: savedDefault.iccid,
          targetDefaultAlias: savedDefault.alias,
        ).catchError((Object _) => null));
      }
      if (AppSettings().mockLocationLinkageEnabled && AppSettings().mockLocationAutoRestore) {
        unawaited(stopMockLocation().catchError((Object _) => false));
      }
      _lastGuardResult = null;
      _session = previousSession;
      _readyNotificationSent = previousReady;
      await _saveSession(previousSession);
      rethrow;
    }
    // Authoritative pass: the SIM reset can restore the ROM's default data
    // state, so the guard is re-asserted once the new subscription exists.
    await _applyDataGuard(preferredSlot: _profiles.networkSlotIndex);
    _switchCompletedAtMillis = _clock().millisecondsSinceEpoch;
    await _recordSwitchTime();
    _notifyCardStateChanged(
      readerId: readerId,
      estkAid: _estkAidForChipSelector(currentChip) ?? '',
    );
    _session = _session!.copyWith(state: 'waiting_for_service');
    await _saveSession(_session);
    if (deadline != null) {
      _ensureRecoveryPulseRegistered();
      _scheduleLocalFallback(deadline);
      unawaited(
        _smsRelay.scheduleGatewayRevert(deadline).catchError((Object _) {}),
      );
    } else {
      _revertTimer?.cancel();
      _revertTimer = null;
      _nextRevertAttemptAt = null;
      unawaited(_smsRelay.cancelGatewayRevert().catchError((Object _) {}));
    }
    _startBasebandPolling();
    return {
      'state': 'waiting_for_service',
      'target': target.alias,
      if (deadlineMillis > 0) 'deadlineEpochMillis': deadlineMillis,
      if (duration != null) 'remainingSeconds': duration.inSeconds,
    };
  }

  /// Enables the default card again, retrying card-level failures a reset clears.
  ///
  /// A revert that gives up leaves the phone on the temporary profile with no
  /// timer left to bring it back, so this path retries harder than a manual
  /// switch does.
  Future<void> _releaseActiveVoWifiForCardSwitch({
    required bool preserveAutoRestore,
    String? targetReaderId,
  }) async {
    final override = _voWifiLeaseReleaserOverride;
    if (override != null) {
      await override(
        preserveAutoRestore: preserveAutoRestore,
        targetReaderId: targetReaderId,
      );
      return;
    }
    final activeVoWifi = VoWifiSessionOwner.instance.activeService;
    if (activeVoWifi != null &&
        (targetReaderId == null ||
            activeVoWifi.reader.id == targetReaderId ||
            CompositeAdapter().isExclusivelyBusy)) {
      if (preserveAutoRestore) {
        await activeVoWifi.stopPreservingAutoRestore();
      } else {
        await activeVoWifi.stop();
      }
    } else if (!preserveAutoRestore &&
        targetReaderId != null &&
        targetReaderId.startsWith('omapi:')) {
      unawaited(
        VoWifiAutoRestoreStore.disarm().catchError((Object e, StackTrace st) {
          logSwallowed(_log, 'disarmVoWifiOnPermanentSwitch', e, st);
        }),
      );
    }
  }

  Future<void> _enableDefaultCardWithRetry(String iccid) async {
    // The revert runs unattended, so it has to outlast the SIM reset on its own:
    // giving up leaves the phone on the temporary card with no timer left.
    // The budget is capped because the caller (REST or the OTP loop) gives up
    // long before an unbounded retry chain would finish.
    const backoff = <Duration>[
      Duration(milliseconds: 1500),
      Duration(seconds: 3),
      Duration(seconds: 5),
      Duration(seconds: 8),
    ];
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    for (var attempt = 0; ; attempt++) {
      try {
        await _profiles.enableProfile(iccid);
        return;
      } catch (error) {
        final outOfAttempts = attempt >= backoff.length;
        final outOfTime = DateTime.now().isAfter(deadline);
        if (outOfAttempts || outOfTime || !isTransientProfileSwitchError(error)) {
          rethrow;
        }
        _log.warning(
          'Revert attempt ${attempt + 1} hit a transient card error, retrying in '
          '${backoff[attempt].inMilliseconds}ms: $error',
        );
        await Future<void>.delayed(backoff[attempt]);
      }
    }
  }

  Future<Map<String, Object?>> _revert({required bool auto}) async {
    final session = _session ?? await _loadSession();
    final savedDefault = await _loadDefault();
    final targetDefaultIccid = savedDefault?.iccid ?? session?.defaultIccid;
    final targetDefaultAlias =
        savedDefault?.alias ?? session?.defaultAlias ?? '默认主卡';
    final targetDefaultReader =
        savedDefault?.readerId ?? session?.defaultReaderId ?? session?.readerId;
    final targetDefaultChip = savedDefault != null
        ? (savedDefault.chipSelector ??
            (savedDefault.iccid == session?.defaultIccid &&
                    savedDefault.readerId ==
                        (session?.defaultReaderId ?? session?.readerId)
                ? session?.defaultChipSelector
                : null))
        : session?.defaultChipSelector;
    if (targetDefaultIccid == null) {
      return {'state': 'reverted', 'profile': targetDefaultAlias};
    }
    await _releaseActiveVoWifiForCardSwitch(
      preserveAutoRestore: true,
      targetReaderId: targetDefaultReader ?? _profiles.selectedReaderId,
    );
    var switchedReader = false;
    var switchedChip = false;
    if (targetDefaultReader != null &&
        targetDefaultReader.isNotEmpty &&
        _profiles.selectedReaderId != targetDefaultReader) {
      await _profiles.selectReader(targetDefaultReader);
      switchedReader = true;
    }
    if (targetDefaultChip != null && targetDefaultChip.isNotEmpty) {
      final activeChip = await _currentChipSelector();
      if (activeChip == null ||
          activeChip.toLowerCase() != targetDefaultChip.toLowerCase()) {
        for (var attempt = 0; attempt < 2; attempt++) {
          try {
            await _profiles.selectReader(targetDefaultChip);
            break;
          } catch (error) {
            if (attempt == 1 || !isTransientProfileSwitchError(error)) rethrow;
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }
        switchedChip = true;
        final chipAid = _estkAidForChipSelector(targetDefaultChip);
        if (chipAid != null) {
          _notifyCardStateChanged(
            readerId: targetDefaultReader,
            estkAid: chipAid,
          );
        }
      }
    } else if (switchedReader) {
      _notifyCardStateChanged(readerId: targetDefaultReader, estkAid: '');
    }
    if (session == null) {
      final profiles = await _profiles.listProfiles();
      final defaultPresent = profiles.any((p) => p.iccid == targetDefaultIccid);
      if (!defaultPresent) {
        throw const RemoteGatewayException('default_profile_reader_mismatch');
      }
      final alreadyEnabled = profiles.any(
        (p) => p.iccid == targetDefaultIccid && p.enabled,
      );
      if (!alreadyEnabled) {
        await _profiles.enableProfile(targetDefaultIccid);
        await _recordSwitchTime();
        unawaited(
          Future<void>.delayed(const Duration(seconds: 12), () async {
            await _profiles.purgeSwitchNotifications();
          }).catchError((Object _) {}),
        );
        if (AppSettings().mockLocationAutoRestore) {
          await stopMockLocation().catchError((Object _) => false);
        }
        await _notifyCurrentCardStateChanged(readerId: targetDefaultReader);
      } else if (switchedReader || switchedChip) {
        await _notifyCurrentCardStateChanged(readerId: targetDefaultReader);
      }
      await _savePendingKeepAliveRestore(null);
      return {'state': 'reverted', 'profile': targetDefaultAlias};
    }
    final previousSession = session;
    _session = session.copyWith(state: 'reverting');
    await _saveSession(_session);
    try {
      await _enableDefaultCardWithRetry(targetDefaultIccid);
    } catch (error) {
      _session = previousSession;
      await _saveSession(previousSession);
      rethrow;
    }
    await _recordSwitchTime();
    await _notifyCurrentCardStateChanged(readerId: targetDefaultReader);
    await _restoreDataGuard(
      subscriptionId: session.guardSubscriptionId,
      dataEnabled: session.guardDataEnabledBefore,
      roamingEnabled: session.guardRoamingEnabledBefore,
    );
    _lastGuardResult = null;
    _basebandPollTimer?.cancel();
    _basebandPollTimer = null;
    await _stopNetworkWatch();
    _revertTimer?.cancel();
    _revertTimer = null;
    _nextRevertAttemptAt = null;
    unawaited(_smsRelay.cancelGatewayRevert().catchError((Object _) {}));
    _session = null;
    _syncTemporarySessionFlag();
    _readyNotificationSent = false;
    await _saveSession(null);
    await _savePendingKeepAliveRestore(null);
    _unregisterRecoveryPulseIfIdle();
    if (targetDefaultReader == null ||
        targetDefaultReader.startsWith('omapi:')) {
      unawaited(
        VoWifiAutoRestoreService.instance
            .restoreIfDesired(trigger: 'temp_switch_revert')
            .catchError((Object e, StackTrace st) {
              logSwallowed(_log, 'restoreVoWifiAfterTempRevert', e, st);
            }),
      );
    }
    ++_linkageGeneration;
    final restoredProxy = await _triggerProxyRestore(
      targetDefaultIccid: targetDefaultIccid,
      targetDefaultAlias: targetDefaultAlias,
    ).catchError((Object _) => null);
    if (AppSettings().mockLocationAutoRestore) {
      await stopMockLocation().catchError((Object _) => false);
    }
    if (auto) {
      final defaultFlag = _flagForProfile(targetDefaultAlias, targetDefaultIccid);
      final safeDefaultAlias = _escapeHtml(targetDefaultAlias);
      final proxyText = restoredProxy != null
          ? '\n🌐 <b>代理节点：</b>已恢复为 <code>${_escapeHtml(restoredProxy)}</code>'
          : '';
      final guardText = AppSettings().dataGuardRestoreOnRevert &&
              (session.guardDataEnabledBefore != null ||
                  session.guardRoamingEnabledBefore != null)
          ? '\n🛡️ <b>流量卫士：</b><i>已恢复切卡前移动数据状态</i>'
          : '';
      final locText = AppSettings().mockLocationAutoRestore
          ? '\n📍 <b>虚拟定位：</b><i>已恢复真实系统 GPS</i>'
          : '';
      unawaited(
        _sendTelegramReplyWithRetry(
          _TelegramReply(
            '🏠 <b>SimPilot · 临时会话自动回滚</b>  <code>🟢 AUTO REVERT</code>\n'
            '<blockquote>🟢 <b>已切回默认主卡：</b>$defaultFlag <b>【$safeDefaultAlias】</b>$guardText$proxyText$locText</blockquote>',
            keyboard: const [
              [
                _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                _TelegramButton('🛰️ 基带态势', 'cmd:status'),
              ],
            ],
          ),
        ),
      );
    }
    unawaited(
      Future<void>.delayed(const Duration(seconds: 12), () async {
        await _profiles.purgeSwitchNotifications();
      }).catchError((Object _) {}),
    );
    final result = {'state': 'reverted', 'profile': targetDefaultAlias};
    return result;
  }

  Future<void> _refreshHttpServer() async {
    if (!_running || _refreshingServer) return;
    _refreshingServer = true;
    try {
      final address = _bindAddressOverride ?? await _findGatewayAddress();
      if (!_running) return;
      // The loopback listener exists so `adb forward` and a local tunnel can reach
      // the gateway while the primary socket sits on a LAN address. Test files run
      // in parallel against the same fixed port, so a shared loopback socket there
      // silently routes one file's requests into another's service.
      final isTestProcess = Platform.environment['FLUTTER_TEST'] == 'true';
      final isLoopbackTarget =
          address?.address == InternetAddress.loopbackIPv4.address;

      // _serverAddress holds the textual form; comparing an InternetAddress to it
      // never matched, so the listener was torn down and rebound every refresh.
      final primaryUnchanged =
          address?.address == _serverAddress && _server != null;

      if (!primaryUnchanged) {
        await _server?.close(force: true);
        _server = null;
        _serverAddress = null;
        if (!_running) return;
      }

      if (isLoopbackTarget) {
        // When the primary target IS loopback, promote an existing loopback
        // listener instead of colliding on 127.0.0.1:port.
        if (_server == null && _loopbackServer != null) {
          _server = _loopbackServer;
          _loopbackServer = null;
          _serverAddress = address!.address;
        }
      } else if (!isTestProcess &&
          _bindAddressOverride == null &&
          _loopbackServer == null) {
        try {
          final lo = await HttpServer.bind(
            InternetAddress.loopbackIPv4,
            _listenPort,
            shared: false,
          );
          if (!_running) {
            await lo.close(force: true);
            return;
          }
          _loopbackServer = lo;
          lo.listen(
            (request) => unawaited(_handleHttpRequest(request)),
            onError: (Object _) {},
          );
        } catch (_) {}
      }

      if (address == null || _server != null) return;
      try {
        final server = await HttpServer.bind(address, _listenPort, shared: false);
        if (!_running) {
          await server.close(force: true);
          return;
        }
        _server = server;
        _serverAddress = address.address;
        server.listen(
          (request) => unawaited(_handleHttpRequest(request)),
          onError: (Object _) {},
        );
      } catch (_) {
        _log.warning('REST listener could not bind to ${address.address}');
      }
    } finally {
      _refreshingServer = false;
    }
  }

  static bool _isCellularInterfaceName(String rawName) {
    final name = rawName.toLowerCase();
    return name.startsWith('rmnet') ||
        name.startsWith('v4-') ||
        name.startsWith('ccmni') ||
        name.startsWith('pdp') ||
        name.startsWith('clat') ||
        name.startsWith('wwan');
  }

  static bool _isPrivateLanIPv4(InternetAddress addr) {
    if (addr.type != InternetAddressType.IPv4) return false;
    final raw = addr.rawAddress;
    if (raw.length != 4) return false;
    final a = raw[0];
    final b = raw[1];
    return (a == 192 && b == 168) ||
        a == 10 ||
        (a == 172 && b >= 16 && b <= 31);
  }

  /// Re-evaluates and re-binds the HTTP listener after network/LAN settings change.
  Future<void> refreshNetworkBinding() => _refreshHttpServer();

  /// Selects the primary gateway listen address:
  /// 1. Tailscale WireGuard interface (`100.64.0.0/10`, non-cellular) always wins.
  /// 2. Private RFC1918 LAN IPv4 is used ONLY when [allowLanHttp] is opted in.
  /// 3. Otherwise binds strictly to `127.0.0.1` so public Wi-Fi cannot sniff HTTP.
  @visibleForTesting
  static InternetAddress selectGatewayBindAddress(
    Iterable<({String name, List<InternetAddress> addresses})> interfaces, {
    required bool allowLanHttp,
  }) {
    final tailnet = pickTailnetAddress(interfaces);
    if (tailnet != null) return tailnet;
    if (allowLanHttp) {
      for (final iface in interfaces) {
        if (_isCellularInterfaceName(iface.name)) continue;
        for (final addr in iface.addresses) {
          if (_isPrivateLanIPv4(addr)) return addr;
        }
      }
    }
    return InternetAddress.loopbackIPv4;
  }

  /// True when the device's backhaul is cellular-only (e.g. `Cellular` or
  /// `Cellular+VPN` without Wi-Fi or Ethernet).
  @visibleForTesting
  static bool isCellularOnlyBackhaul(String? networkType) {
    if (networkType == null || networkType.isEmpty) return false;
    final lower = networkType.toLowerCase();
    if (lower.contains('wi-fi') ||
        lower.contains('wifi') ||
        lower.contains('ethernet')) {
      return false;
    }
    return lower.contains('cellular') || lower.contains('mobile');
  }

  /// Adaptive standby webhook heartbeat gate:
  /// - Wi-Fi / Ethernet / unknown: 60 s cadence (55 s jitter-safe threshold)
  /// - Cellular-only standby: 5 min cadence (295 s threshold) to avoid holding
  ///   cellular RRC active unnecessarily.
  @visibleForTesting
  static bool shouldSendAdaptiveWebhookHeartbeat({
    required DateTime? lastSentAt,
    required DateTime now,
    required String? networkType,
  }) {
    if (lastSentAt == null) return true;
    final threshold = isCellularOnlyBackhaul(networkType)
        ? _cellularStandbyHeartbeatThreshold
        : _wifiHeartbeatThreshold;
    return now.difference(lastSentAt) >= threshold;
  }

  Future<InternetAddress?> _findGatewayAddress() async {
    try {
      final interfaces = await NetworkInterface.list(includeLoopback: false);
      return selectGatewayBindAddress(
        interfaces.map(
          (interface) => (name: interface.name, addresses: interface.addresses),
        ),
        allowLanHttp: AppSettings().gatewayAllowLanHttp,
      );
    } catch (_) {
      return InternetAddress.loopbackIPv4;
    }
  }

  Future<List<String>> _listReachableGatewayAddresses() async {
    final result = <String>[];
    try {
      final interfaces = await NetworkInterface.list(includeLoopback: false);
      final tailnet = pickTailnetAddress(
        interfaces.map(
          (interface) => (name: interface.name, addresses: interface.addresses),
        ),
      );
      if (tailnet != null) result.add(tailnet.address);
      if (AppSettings().gatewayAllowLanHttp) {
        for (final iface in interfaces) {
          if (_isCellularInterfaceName(iface.name)) continue;
          for (final addr in iface.addresses) {
            if (_isPrivateLanIPv4(addr) && !result.contains(addr.address)) {
              result.add(addr.address);
            }
          }
        }
      }
    } catch (_) {}
    if (_serverAddress != null && !result.contains(_serverAddress)) {
      result.add(_serverAddress!);
    }
    return result;
  }

  Future<void> _handleHttpRequest(HttpRequest request) =>
      _dispatchHttpRequest(request);

  /// Builds a JSON-safe snapshot of the active external-reader VoWiFi session.
  @visibleForTesting
  static Map<String, Object?> buildExternalVoWifiSnapshot([
    VoWifiService? serviceOverride,
    bool useGlobalSession = true,
  ]) {
    final svc =
        serviceOverride ??
        (useGlobalSession ? VoWifiSessionOwner.instance.service : null);
    final recentLogs = VoWifiLogStore.instance.entries
        .skip(
          VoWifiLogStore.instance.entries.length > 15
              ? VoWifiLogStore.instance.entries.length - 15
              : 0,
        )
        .map((e) => e.formattedLine)
        .toList(growable: false);
    if (svc == null) {
      return {
        'active': false,
        'registered': false,
        'smsReady': false,
        'callReady': false,
        'phase': 'idle',
        'messages': const <Object?>[],
        'recentLogs': recentLogs,
      };
    }
    return {
      'active': svc.active,
      'busy': svc.busy,
      'registered': svc.registered,
      'smsReady': svc.messagingReady,
      'callReady': svc.callReady,
      'phase': svc.phase,
      'ikeStage': svc.status['ike_stage'],
      'epdg': svc.status['epdg'],
      'transport': svc.isOmapiTransport ? 'omapi' : 'external',
      'lineKey': svc.lineKey,
      'readerId': svc.reader.id,
      'readerName': svc.reader.name,
      'carrier': svc.status['carrier'],
      'msisdn': svc.ownPhoneNumber,
      'error': svc.error,
      'messages': svc.messages.take(20).toList(growable: false),
      'recentLogs': recentLogs,
    };
  }

  Future<Map<String, Object?>> _connectExternalVoWifi(
    Map<String, dynamic> body,
  ) async {
    final active = VoWifiSessionOwner.instance.activeService;
    if (active != null && active.active) {
      return buildExternalVoWifiSnapshot(active);
    }
    final adapter = CompositeAdapter();
    final readers = await adapter.listReaders();
    final requestedId = (body['readerId'] as String?)?.trim();
    Reader? target;
    if (requestedId != null && requestedId.isNotEmpty) {
      for (final r in readers) {
        if (r.id == requestedId && VoWifiService.supports(r)) {
          target = r;
          break;
        }
      }
    } else {
      // Prefer external USB CCID / BLE readers first, then Android OMAPI slot.
      target =
          readers
              .where((r) => VoWifiService.supports(r) && !r.id.startsWith('omapi:'))
              .firstOrNull ??
          readers.where(VoWifiService.supports).firstOrNull;
    }
    if (target == null) {
      throw const RemoteGatewayException('external_vowifi_reader_not_found');
    }
    if (adapter.connectedReader?.id != target.id) {
      await adapter.connect(target);
    }
    String? activeIccid;
    try {
      if (_profiles.selectedReaderId == target.id || target.id.startsWith('omapi:')) {
        final list = await _profiles.listProfiles();
        activeIccid = list.where((p) => p.enabled).firstOrNull?.iccid;
      }
    } catch (_) {}
    final overrides = <String, String>{};
    for (final key in const ['proxy', 'epdg', 'imei', 'smsc']) {
      final raw = body[key];
      if (raw is String) {
        overrides[key] = raw.trim();
      }
    }
    final svc = VoWifiSessionOwner.instance.obtain(adapter, target, activeIccid);
    await svc.start(overrides);
    return buildExternalVoWifiSnapshot(svc);
  }

  /// Builds a JSON-safe summary of the Keep-Alive Ledger and Dormant LPA Vault.
  @visibleForTesting
  static Future<Map<String, Object?>> buildCardLedgerSnapshot({
    CardLedgerService? ledgerService,
    CardVaultService? vaultService,
    DateTime? now,
  }) async {
    final ledger = ledgerService ?? CardLedgerService();
    final vault = vaultService ?? CardVaultService();
    final ledgers = await ledger.listLedgers();
    final bindings = await ledger.listAllBindings();
    final dormant = await vault.listEntries(
      status: DormantEsimEntry.statusDormant,
    );
    final summary = CardLedgerService.summarize(ledgers, bindings, now: now);
    final bindingCounts = <String, int>{};
    for (final b in bindings) {
      final canon = CardLedgerService.canonicalIccidKey(b.iccid);
      bindingCounts[canon] = (bindingCounts[canon] ?? 0) + 1;
    }
    return {
      'summary': {
        'totalCards': summary.totalCards,
        'expiredCount': summary.expiredCount,
        'expiring7DaysCount': summary.expiring7DaysCount,
        'expiring30DaysCount': summary.expiring30DaysCount,
        'totalBindings': summary.totalBindings,
        'dormantVaultCount': dormant.length,
        'balanceByCurrency': summary.balanceByCurrency,
        'estimatedMonthlyCostByCurrency':
            summary.estimatedMonthlyCostByCurrency,
      },
      'ledgers': ledgers
          .map(
            (e) => {
              'iccid': e.iccid,
              'label': e.displayLabel,
              'phoneNumber': e.phoneNumber,
              'balance': e.balance,
              'currency': e.currency,
              'cycleDays': e.cycleDays,
              'cycleCost': e.cycleCost,
              'nextExpiryMs': e.nextExpiryMs,
              'daysUntilExpiry': e.daysUntilExpiry(now: now),
              'keepaliveMethod': e.keepaliveMethod,
              'boundServiceCount':
                  bindingCounts[CardLedgerService.canonicalIccidKey(e.iccid)] ??
                  0,
            },
          )
          .toList(growable: false),
    };
  }

  /// Recent gateway failures, newest last. A remote operator only ever sees a
  /// status code, so the underlying platform error has to survive somewhere
  /// readable or every failure collapses into an undiagnosable `control_error`.
  final List<Map<String, Object?>> _recentFailures = <Map<String, Object?>>[];

  void _recordFailure(String path, Object error, String code) {
    final redactedDetail = _redactSensitiveText(error.toString());
    _recentFailures.add({
      'at': DateTime.now().toIso8601String(),
      'path': path,
      'code': code,
      'type': error.runtimeType.toString(),
      'detail': redactedDetail,
    });
    if (_recentFailures.length > 50) {
      _recentFailures.removeRange(0, _recentFailures.length - 50);
    }
    _log.warning('Gateway $path failed ($code): $redactedDetail');
  }

  static final RegExp _webhookTokenPattern = RegExp(r'^[\x21-\x7E]{16,256}$');

  static bool _isLoopbackWebhookEndpoint(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.contains('\\') ||
        trimmed.contains('\r') ||
        trimmed.contains('\n')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority || uri.userInfo.isNotEmpty) {
      return false;
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    var host = uri.host.toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host == 'localhost' || host == '::1' || host == '0:0:0:0:0:0:0:1') {
      return true;
    }
    return RegExp(
      r'^127(?:\.(?:25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)){3}$',
    ).hasMatch(host);
  }

  bool _hasValidBearerToken(HttpRequest request) {
    final config = _configuration;
    if (config == null) return false;
    final authorization = request.headers.value(HttpHeaders.authorizationHeader);
    if (authorization == null || !authorization.startsWith('Bearer ')) {
      return false;
    }
    final supplied = authorization.substring(7);
    if (config.apiToken != null &&
        config.apiToken!.isNotEmpty &&
        _constantTimeEquals(supplied, config.apiToken!)) {
      return true;
    }
    if (config.webhookToken != null &&
        config.webhookToken!.isNotEmpty &&
        _constantTimeEquals(supplied, config.webhookToken!)) {
      return true;
    }
    return false;
  }

  static final RegExp _adbBootstrapTicketPattern = RegExp(r'^[0-9a-f]{48}$');

  Future<bool> _isAdbBootstrapAuthorized(HttpRequest request) async {
    final config = _configuration;
    if (config == null) return false;
    final hasExistingWebhookToken =
        config.webhookToken != null && config.webhookToken!.isNotEmpty;
    if (hasExistingWebhookToken) return false;
    if (request.headers.value('origin') != null ||
        request.headers.value('sec-fetch-site') != null) {
      return false;
    }
    if (request.method != 'POST' ||
        request.uri.path != '/api/v1/webhook/configure' ||
        request.connectionInfo?.remoteAddress.isLoopback != true) {
      return false;
    }
    // The header must carry a ticket issued to the ADB shell user. The old
    // constant value `1` could be sent by any app on the phone.
    final ticket = request.headers.value('X-Adb-Bootstrap')?.trim() ?? '';
    if (!_adbBootstrapTicketPattern.hasMatch(ticket)) return false;
    try {
      return await _adbBootstrapTicketValidator(ticket);
    } catch (error) {
      _log.fine('ADB bootstrap ticket check failed: ${error.runtimeType}');
      return false;
    }
  }

  Future<bool> _authorized(HttpRequest request) async =>
      _hasValidBearerToken(request) || await _isAdbBootstrapAuthorized(request);

  bool _constantTimeEquals(String left, String right) {
    if (left.length != right.length) return false;
    var difference = 0;
    for (var index = 0; index < left.length; index++) {
      difference |= left.codeUnitAt(index) ^ right.codeUnitAt(index);
    }
    return difference == 0;
  }

  Future<Map<String, Object?>> _readJsonBody(HttpRequest request) async {
    final bytes = <int>[];
    await for (final chunk in request.timeout(
      const Duration(seconds: 10),
      onTimeout: (sink) {
        sink.addError(const RemoteGatewayException('request_timeout'));
        sink.close();
      },
    )) {
      if (bytes.length + chunk.length > 8192) {
        throw const RemoteGatewayException('request_too_large');
      }
      bytes.addAll(chunk);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const RemoteGatewayException('invalid_json');
    }
    if (decoded is! Map) throw const RemoteGatewayException('invalid_json');
    return Map<String, Object?>.from(decoded);
  }

  Future<HttpClientResponse> _closeRequestWithTimeout(
    HttpClientRequest request,
    Duration timeout,
  ) async {
    try {
      return await request.close().timeout(timeout);
    } catch (_) {
      try {
        request.abort();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _writeJson(
    HttpResponse response,
    int statusCode,
    Map<String, Object?> payload,
  ) async {
    response
      ..statusCode = statusCode
      ..headers.contentType = ContentType.json
      ..headers.set(HttpHeaders.serverHeader, 'SimPilot Gateway')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('X-Content-Type-Options', 'nosniff')
      ..write(jsonEncode(payload));
    await response.close();
  }

  static final String _fallbackOpaqueIdSecret = generateApiToken();
  static const int _maxProxyCustomRules = 128;
  static const int _maxProxyRuleFieldLength = 256;
  static final RegExp _opaqueIdPattern = RegExp(
    r'^pid_[0-9a-f]{16}$',
    caseSensitive: false,
  );
  static final RegExp _rawIccidPattern = RegExp(r'^\d{17,21}[0-9Ff]$');

  static String? _optionalStringField(
    Map<String, Object?> body,
    String key, {
    required String errorCode,
  }) {
    final value = body[key];
    if (value == null) return null;
    if (value is! String) throw RemoteGatewayException(errorCode);
    return value;
  }

  static bool? _optionalBoolField(
    Map<String, Object?> body,
    String key, {
    required String errorCode,
  }) {
    final value = body[key];
    if (value == null) return null;
    if (value is! bool) throw RemoteGatewayException(errorCode);
    return value;
  }

  String _opaqueProfileId(String iccid) {
    final configured = _configuration?.apiToken;
    final secret = (configured != null && configured.isNotEmpty)
        ? configured
        : _fallbackOpaqueIdSecret;
    final digest = Hmac(sha256, utf8.encode(secret))
        .convert(utf8.encode(iccid))
        .toString();
    return 'pid_${digest.substring(0, 16)}';
  }

  static String _maskIccid(String raw) {
    final clean = raw.trim();
    if (clean.length <= 6) return clean;
    return '${clean.substring(0, 2)}****${clean.substring(clean.length - 4)}';
  }

  Map<String, String> _redactHttpProxyRules(Map<String, String> rules) {
    final out = <String, String>{};
    rules.forEach((key, value) {
      final trimmedKey = key.trim();
      final safeKey = _rawIccidPattern.hasMatch(trimmedKey)
          ? _opaqueProfileId(trimmedKey)
          : key;
      out[safeKey] = value;
    });
    return out;
  }

  static String _maskActivationCode(String raw) {
    final parts = raw.trim().split('\$');
    if (parts.length >= 2 && parts[1].trim().isNotEmpty) {
      return 'SM-DP+: ${parts[1].trim()}';
    }
    return 'LPA:1\$***';
  }

  Map<String, Object?> _redactHttpProfileMap(Map<String, Object?> raw) {
    final copy = Map<String, Object?>.from(raw);
    final iccid = copy.remove('iccid');
    if (iccid is String && iccid.isNotEmpty) {
      copy.putIfAbsent('id', () => _opaqueProfileId(iccid));
      copy.putIfAbsent('iccidSuffix', () => _suffix(iccid));
      copy.putIfAbsent(
        'iccidPrefix',
        () => iccid.length >= 6 ? iccid.substring(0, 6) : iccid,
      );
    }
    return copy;
  }

  Map<String, Object?> _redactHttpKeepAliveMap(Map<String, Object?> raw) {
    final copy = Map<String, Object?>.from(raw);
    final iccid = copy.remove('iccid');
    if (iccid is String && iccid.isNotEmpty) {
      copy['profileId'] = _opaqueProfileId(iccid);
      copy['iccidSuffix'] = _suffix(iccid);
    }
    return copy;
  }

  Map<String, Object?> _redactHttpActionMap(Map<String, Object?> raw) {
    final copy = Map<String, Object?>.from(raw);
    final iccid = copy.remove('iccid');
    if (iccid is String && iccid.isNotEmpty) {
      copy['profileId'] = _opaqueProfileId(iccid);
      copy['iccidSuffix'] = _suffix(iccid);
    }
    return copy;
  }

  static String _redactSensitiveText(String raw) {
    final preMasked = raw
        .replaceAll(RegExp(r'bot\d+:[A-Za-z0-9_-]+'), 'bot[REDACTED]')
        .replaceAll(RegExp(r'LPA:1\$[^\s\x27"]+'), 'LPA:1\$[REDACTED]')
        .replaceAll(
          RegExp(r'Bearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
          'Bearer [REDACTED]',
        )
        .replaceAllMapped(
          RegExp(r'\b89(?:\d{30}|\d{13,20}[Ff]?)\b'),
          (m) => _maskIccid(m.group(0)!),
        );
    return DiagnosticsService.redact(preMasked);
  }

  Map<String, Object?> _profileJson(RemoteProfileEntry profile) => {
    'id': _opaqueProfileId(profile.iccid),
    'iccid': profile.iccid,
    'alias': profile.alias,
    'enabled': profile.enabled,
    'iccidSuffix': _suffix(profile.iccid),
    'iccidPrefix': profile.iccid.length >= 6
        ? profile.iccid.substring(0, 6)
        : profile.iccid,
  };

  /// One round trip for the web console: everything a dashboard repaint needs,
  /// ordered so a slow subsystem (Clash, SMS store) cannot fail the whole call.
  Future<Map<String, Object?>> _dashboardPayload() async {
    final statusMap = await status();
    final profiles = await listProfiles().catchError(
      (Object _) => const <Map<String, Object?>>[],
    );
    final readers = await listReaders().catchError(
      (Object _) => const <Map<String, Object?>>[],
    );
    final keepAliveRules = await listKeepAliveRules().catchError(
      (Object _) => const <Map<String, Object?>>[],
    );
    final history = await _smsRelay.loadHistory().catchError(
      (Object _) => const <SmsHistoryEntry>[],
    );
    final sortedHistory = history.toList()
      ..sort((a, b) => b.receivedAtMillis.compareTo(a.receivedAtMillis));
    final guardCapabilities = await _dataGuard.capabilities();
    final guardStates = await _dataGuard.status();
    return {
      'status': statusMap,
      'profiles': profiles.map(_redactHttpProfileMap).toList(growable: false),
      'readers': readers,
      'keepAliveRules': keepAliveRules
          .map(_redactHttpKeepAliveMap)
          .toList(growable: false),
      'messages': sortedHistory.take(20).map((entry) => {
            'sender': entry.sender,
            'body': entry.body,
            if (entry.otp != null) 'otp': entry.otp,
            'receivedAtMillis': entry.receivedAtMillis,
            'delivered': entry.delivered,
            if (entry.errorCode != null) 'errorCode': entry.errorCode,
          }).toList(growable: false),
      'dataGuard': {
        'capabilities': guardCapabilities.toJson(),
        'subscriptions': guardStates.map((s) => s.toJson()).toList(growable: false),
      },
      'generatedAtMillis': DateTime.now().millisecondsSinceEpoch,
    };
  }

  static String _suffix(String iccid) =>
      iccid.length <= 4 ? iccid : iccid.substring(iccid.length - 4);

  static String _errorCode(Object error) {
    if (error is RemoteGatewayException) return error.code;
    if (error is ReaderBusyException) return 'reader_busy';
    if (isOmapiSessionCorruptedError(error)) {
      return 'omapi_session_corrupted';
    }
    if (error is AppException) {
      switch (error.code) {
        case AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED:
        case AppErrorCode.ERROR_OMAPI_SECURITYEXCEPTION:
          return 'omapi_permission_denied';
        case AppErrorCode.ERROR_OMAPI_READER_NOT_AVAILABLE:
        case AppErrorCode.ERROR_CARD_NOT_PRESENT:
          return 'reader_unavailable';
        case AppErrorCode.ERROR_OMAPI_CHANNEL_OPEN_FAILED:
        case AppErrorCode.ERROR_OMAPI_TRANSMIT_FAILED:
          return 'channel_open_failed';
        case AppErrorCode.ERROR_CARD_UNSUPPORTED:
        case AppErrorCode.ERROR_APPLICATION_NOT_FOUND:
          return 'euicc_not_supported';
        default:
          break;
      }
    }
    if (error is PlatformException) {
      switch (error.code) {
        case 'AccessControlException':
        case 'SECURITY_EXCEPTION':
        case 'SecurityException':
          return 'omapi_permission_denied';
        case 'NO_CARD':
        case 'READER_NOT_FOUND':
        case 'NOT_CONNECTED':
        case 'CONNECTION_FAILED':
          return 'reader_unavailable';
        case 'CHANNEL_FAILED':
        case 'CHANNEL_ALREADY_OPEN':
        case 'TRANSMIT_FAILED':
        case 'BUSY':
          return 'channel_open_failed';
      }
    }
    return 'control_error';
  }

  Future<T> _serialize<T>(Future<T> Function() action) {
    final previous = _operationTail;
    final done = Completer<void>();
    _operationTail = done.future;
    return () async {
      try {
        await previous;
      } catch (_) {}
      try {
        return await action();
      } finally {
        done.complete();
      }
    }();
  }



  static Uint8List get _dashboardHtmlBytes => _gatewayDashboardHtmlBytes;

  @visibleForTesting
  static String formatTelegramLedgerReply(Map<String, Object?> snapshot) =>
      _formatTelegramLedgerReplyImpl(snapshot);

  @visibleForTesting
  static Map<String, Object?>? stripTelegramButtonStyles(
    Map<String, Object?> payload,
  ) => _stripTelegramButtonStylesImpl(payload);
}
