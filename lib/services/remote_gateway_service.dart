import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/mcc_mapper.dart';
import '../utils/otp.dart';
import '../utils/swallowed_error.dart';
import '../utils/zxing_decoder.dart'
    if (dart.library.js_interop) '../utils/zxing_decoder_web.dart';
import '../adapter/omapi/omapi_safety.dart';
import 'adb_bridge_service.dart';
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

part 'remote_gateway_http_routes.dart';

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

class RemoteCardStateChange {
  const RemoteCardStateChange({
    required this.version,
    this.readerId,
    this.estkAid,
  });

  final int version;
  final String? readerId;
  final String? estkAid;
}

class RemoteGatewayException implements Exception {
  const RemoteGatewayException(this.code);

  final String code;

  @override
  String toString() => code;
}

class RemoteGatewayService {
  RemoteGatewayService({
    SmsRelayService smsRelay = const SmsRelayService(),
    RemoteProfileControl? profiles,
    @visibleForTesting InternetAddress? bindAddress,
    @visibleForTesting int? listenPort,
    @visibleForTesting List<Duration>? autoRevertRetryBackoffs,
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
  }) : _smsRelay = smsRelay,
       _profiles = profiles ?? LpaRemoteProfileControl(),
       _bindAddressOverride = bindAddress,
       _listenPort = listenPort ?? port,
       _adbBootstrapTicketValidator =
           adbBootstrapTicketValidator ??
           AdbBridgeService.consumeGatewayBootstrapTicket,
       _voWifiSmsBackendOverride = voWifiSmsBackendOverride,
       _voWifiUssdBackendOverride = voWifiUssdBackendOverride,
       _autoRevertRetryBackoffs =
           autoRevertRetryBackoffs ?? _defaultAutoRevertRetryBackoffs;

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
  int _telegramPollGeneration = 0;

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
  final CellularDataGuardian _dataGuard = CellularDataGuardian();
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
        if (config.telegramToken != null && config.telegramChatId != null) {
          unawaited(_pollTelegram(_telegramPollGeneration));
        }
      }
      unawaited(_refreshCachedNetworkSnapshot());
      return;
    }
    _running = true;
    _syncRunningFlag();
    await _stopNetworkWatch();
    unawaited(_refreshCachedNetworkSnapshot());
    await _restoreFallback();
    await _refreshHttpServer();
    _serverRefreshTimer?.cancel();
    // 60s standby cadence reduces idle radio/CPU wakeups by 67% and lets cellular
    // RRC return to Idle between heartbeats; active esim-hub commands boost to 10s.
    _serverRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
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
    final nowMs = DateTime.now().millisecondsSinceEpoch;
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
    if (_running) {
      await _refreshCachedNetworkSnapshot();
    }
    final prefs = await SharedPreferences.getInstance();
    final session = _session ?? await _loadSession();
    final savedDefault = await _loadDefault();
    final subscriptions = _networkStatus?.subscriptions ?? const [];
    final active = _selectMatchingSubscription(subscriptions);
    final nowMillis = DateTime.now().millisecondsSinceEpoch;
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
  /// countdown timer from rolling back the user's explicit permanent switch.
  Future<void> cancelTemporarySessionForManualSwitch({
    required String enabledIccid,
    required String enabledAlias,
  }) async {
    final session = _session;
    if (session == null || session.deadlineEpochMillis <= 0) return;
    _basebandPollTimer?.cancel();
    _basebandPollTimer = null;
    await _stopNetworkWatch();
    _revertTimer?.cancel();
    _revertTimer = null;
    unawaited(_smsRelay.cancelGatewayRevert().catchError((Object _) {}));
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
    final readerId = _profiles.selectedReaderId;
    if (readerId != null && readerId.isNotEmpty) {
      final chipSelector = await _currentChipSelector().catchError(
        (Object _) => null,
      );
      await _saveDefault(
        _RemoteDefault(
          iccid: enabledIccid,
          alias: enabledAlias,
          readerId: readerId,
          chipSelector: chipSelector,
        ),
      );
    }
  }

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
          if (!keepSwitchedState && switchedReaderOrChip) {
            await _restoreReaderAndChipWithRetry(
              targetReader: originalReader,
              targetChip: originalChip,
              rethrowOnFailure: !primaryFailed,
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
    late final _RemoteDefault savedDefault;
    if (existingDefault != null && defaultOnCurrentChip) {
      if (existingDefault.chipSelector == null && currentChip != null) {
        savedDefault = _RemoteDefault(
          iccid: existingDefault.iccid,
          alias: existingDefault.alias,
          readerId: existingDefault.readerId,
          chipSelector: currentChip,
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
    final deadline = duration == null ? null : DateTime.now().add(duration);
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
        _log.warning('Proxy linkage switch failed: $e');
      }));
    }

    try {
      final activeVoWifi = VoWifiSessionOwner.instance.activeService;
      if (activeVoWifi != null && activeVoWifi.reader.id == readerId) {
        if (deadline != null) {
          await activeVoWifi.stopPreservingAutoRestore();
        } else {
          await activeVoWifi.stop();
        }
      } else if (deadline == null && readerId.startsWith('omapi:')) {
        unawaited(
          VoWifiAutoRestoreStore.disarm().catchError((Object e, StackTrace st) {
            logSwallowed(_log, 'disarmVoWifiOnPermanentSwitch', e, st);
          }),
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
    _switchCompletedAtMillis = DateTime.now().millisecondsSinceEpoch;
    await _recordSwitchTime();
    _notifyCardStateChanged(
      readerId: readerId,
      estkAid: _estkAidForChipSelector(currentChip) ?? '',
    );
    _session = _session!.copyWith(state: 'waiting_for_service');
    await _saveSession(_session);
    if (deadline != null) {
      _scheduleLocalFallback(deadline);
      unawaited(
        _smsRelay.scheduleGatewayRevert(deadline).catchError((Object _) {}),
      );
    } else {
      _revertTimer?.cancel();
      _revertTimer = null;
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
    var switchedReader = false;
    var switchedChip = false;
    if (targetDefaultReader != null &&
        targetDefaultReader.isNotEmpty &&
        _profiles.selectedReaderId != null &&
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
    unawaited(_smsRelay.cancelGatewayRevert().catchError((Object _) {}));
    _session = null;
    _syncTemporarySessionFlag();
    _readyNotificationSent = false;
    await _saveSession(null);
    await _savePendingKeepAliveRestore(null);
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
  Future<void> _triggerProxySwitch(
    RemoteProfileEntry target, {
    required int generation,
  }) async {
    final settings = AppSettings();
    if (settings.proxyLinkageEnabled) {
      final group = settings.proxyTargetGroup;
      _proxyLinkage.updateConfig(
        controllerUrl: settings.proxyControllerUrl,
        secret: settings.proxySecret,
      );
      try {
        // Keep the pre-switch node so _revert can put it back.
        if (_proxySnapshot == null || _proxySnapshot!.group != group) {
          final snap = await _proxyLinkage.snapshot(group);
          if (generation != _linkageGeneration) return;
          _proxySnapshot = snap;
        }
        if (generation != _linkageGeneration) return;
        await applyProxyForProfile(
          iccid: target.iccid,
          alias: target.alias,
          expectedGeneration: generation,
        );
      } catch (e) {
        _log.warning('Proxy linkage switch failed: $e');
      }
    }
    if (generation != _linkageGeneration) return;
    if (settings.mockLocationLinkageEnabled) {
      try {
        await applyLocationForProfile(
          iccid: target.iccid,
          alias: target.alias,
          expectedGeneration: generation,
        );
      } catch (e) {
        _log.warning('Mock location switch failed: $e');
      }
    }
  }

  /// Selects the proxy node for one eSIM profile.
  ///
  /// An explicit per-profile binding (set from the profile list) wins over the
  /// country resolver. Also called by the local LPA page after a profile is
  /// enabled directly in the UI, so remote and local switches honour the same
  /// binding.
  Future<ProxySwitchResult?> applyProxyForProfile({
    required String iccid,
    String? alias,
    int? expectedGeneration,
  }) async {
    final settings = AppSettings();
    if (!settings.proxyLinkageEnabled) return null;
    final group = settings.proxyTargetGroup;
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    try {
      final groupInfo = await _proxyLinkage.getGroup(group);
      if (expectedGeneration != null && expectedGeneration != _linkageGeneration) {
        return null;
      }
      if (groupInfo == null) {
        _log.warning('Proxy linkage: Group "$group" not found');
        return null;
      }
      final bound = settings.proxyCustomRules[iccid]?.trim();
      final ProxyMatchResult match;
      if (bound != null && bound.isNotEmpty && groupInfo.all.contains(bound)) {
        match = ProxyMatchResult(
          matched: true,
          nodeName: bound,
          confidence: 'custom_rule',
          reason: 'Per-profile binding from the profile list',
        );
      } else {
        match = _proxyResolver.resolveNode(
          candidates: groupInfo.all,
          iccid: iccid,
          alias: alias,
          customRules: settings.proxyCustomRules,
        );
      }
      if (!match.matched || match.nodeName == null) {
        _log.info('Proxy linkage: no node for *${_suffix(iccid)}: ${match.reason}');
        return null;
      }
      if (expectedGeneration != null && expectedGeneration != _linkageGeneration) {
        return null;
      }
      final result = await _proxyLinkage.selectNode(group, match.nodeName!);
      if (result.success) {
        _lastLinkedProxyNode = match.nodeName;
        _log.info(
          'Proxy linkage: switched to [${match.nodeName}] for *${_suffix(iccid)} '
          '(${match.reason})',
        );
      }
      return result;
    } catch (e) {
      _log.warning('Proxy linkage switch exception: $e');
      return null;
    }
  }

  /// Injects rootless mock location for one eSIM profile.
  Future<bool> applyLocationForProfile({
    required String iccid,
    String? alias,
    String? mcc,
    int? expectedGeneration,
  }) async {
    final settings = AppSettings();
    if (!settings.mockLocationLinkageEnabled) return false;
    try {
      final match = _locationResolver.resolveLocation(
        iccid: iccid,
        alias: alias,
        mcc: mcc,
        customRules: settings.mockLocationCustomRules,
      );
      if (!match.matched || match.coordinate == null) {
        _log.info('Mock location: no coordinate matched for *${_suffix(iccid)}');
        return false;
      }
      if (expectedGeneration != null && expectedGeneration != _linkageGeneration) {
        return false;
      }
      final coord = match.coordinate!;
      final success = await _mockLocationService.startMockLocation(
        latitude: coord.latitude,
        longitude: coord.longitude,
        mode: settings.mockLocationMode,
        label: coord.cityName,
      );
      if (success) {
        _lastMockLocation = coord;
        _syncMockLocationFlag(true);
        _log.info(
          'Mock location: injected [${coord.cityName}] (${coord.latitude}, ${coord.longitude}) '
          'for *${_suffix(iccid)} (mode=${settings.mockLocationMode}, confidence=${match.confidence})',
        );
      }
      return success;
    } catch (e) {
      _log.warning('Mock location linkage failed: $e');
      return false;
    }
  }

  /// Injects a coordinate chosen by hand, independent of any card binding.
  ///
  /// The console page is usable without touching an eSIM at all, so this must
  /// not consult [AppSettings.mockLocationLinkageEnabled] the way
  /// [applyLocationForProfile] does: that switch exists to gate what happens
  /// automatically on a switch, not what the user asked for explicitly.
  Future<bool> applyManualLocation({
    required double latitude,
    required double longitude,
    required String label,
    String? mode,
  }) async {
    final settings = AppSettings();
    final effectiveMode = mode ?? settings.mockLocationMode;
    try {
      final success = await _mockLocationService.startMockLocation(
        latitude: latitude,
        longitude: longitude,
        mode: effectiveMode,
        label: label,
      );
      if (success) {
        _lastMockLocation = LocationCoordinate(
          latitude: latitude,
          longitude: longitude,
          cityName: label,
          countryCode: 'CUSTOM',
        );
        _syncMockLocationFlag(true);
        _log.info(
          'Mock location: manual injection [$label] '
          '($latitude, $longitude) mode=$effectiveMode',
        );
      }
      return success;
    } catch (e) {
      _log.warning('Manual mock location failed: $e');
      return false;
    }
  }

  Future<bool> stopMockLocation() async {
    try {
      final res = await _mockLocationService.stopMockLocation();
      _lastMockLocation = null;
      _syncMockLocationFlag(false);
      _log.info('Mock location stopped');
      return res;
    } catch (e) {
      _log.warning('Stop mock location failed: $e');
      return false;
    }
  }

  /// One snapshot of the virtual-location state, for the HTTP API, the web
  /// dashboard and Telegram.
  ///
  /// The native side is the authority on whether the injection is live: the
  /// Dart fields only remember what was last requested.
  Future<Map<String, Object?>> locationStatus() async {
    final settings = AppSettings();
    MockLocationStatus status;
    try {
      status = await _mockLocationService.getStatus();
    } catch (_) {
      status = const MockLocationStatus(
        isMocking: false,
        mode: 'system',
        latitude: 0,
        longitude: 0,
        accuracy: 0,
        isMockApp: false,
        isShizukuAvailable: false,
      );
    }
    final last = _lastMockLocation;
    _syncMockLocationFlag(status.isMocking);
    return {
      'injecting': status.isMocking,
      'mode': status.mode,
      'latitude': status.isMocking ? status.latitude : last?.latitude,
      'longitude': status.isMocking ? status.longitude : last?.longitude,
      'accuracy': status.accuracy,
      'label': last?.cityName,
      'providers': status.providers,
      'isMockApp': status.isMockApp,
      'isShizukuAvailable': status.isShizukuAvailable,
      'linkageEnabled': settings.mockLocationLinkageEnabled,
      'autoRestore': settings.mockLocationAutoRestore,
      'lastRule': settings.lastMockLocationRule,
    };
  }

  Future<String?> _triggerProxyRestore({
    String? targetDefaultIccid,
    String? targetDefaultAlias,
  }) async {
    final settings = AppSettings();
    if (!settings.proxyLinkageEnabled || !settings.proxyAutoRestore) return null;
    final group = settings.proxyTargetGroup;
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    String? restoredName;
    try {
      if (_proxySnapshot != null) {
        final res = await _proxyLinkage.restore(_proxySnapshot!);
        if (res.success) {
          restoredName = _proxySnapshot!.node;
          _log.info('Proxy Linkage: Restored original node to [$restoredName]');
          _proxySnapshot = null;
        }
      } else if (targetDefaultAlias != null) {
        final groupInfo = await _proxyLinkage.getGroup(group);
        if (groupInfo != null) {
          final match = _proxyResolver.resolveNode(
            candidates: groupInfo.all,
            iccid: targetDefaultIccid,
            alias: targetDefaultAlias,
            customRules: settings.proxyCustomRules,
          );
          if (match.matched && match.nodeName != null) {
            final res = await _proxyLinkage.selectNode(group, match.nodeName!);
            if (res.success) restoredName = match.nodeName;
          }
        }
      }
    } catch (e) {
      _log.warning('Proxy linkage restore exception: $e');
    }
    _lastLinkedProxyNode = null;
    return restoredName;
  }

  /// Turns mobile data (and data roaming) off for the subscription the switch
  /// targets, persisting the pre-switch state on the session so a revert can put
  /// it back. Best effort by design: a device without MODIFY_PHONE_STATE and
  /// without root logs the miss and still performs the card switch.
  Future<void> _applyDataGuard({required int? preferredSlot}) async {
    final settings = AppSettings();
    if (!settings.dataGuardEnabled) return;
    final session = _session;
    if (session == null) return;
    if (session.guardEnforced) {
      // Already enforced for this session; only re-assert if the platform says
      // data came back after the card reset.
      final subId = session.guardSubscriptionId;
      if (subId == null || subId < 0) return;
      final states = await _dataGuard.status();
      if (!_running || !identical(_session, session)) return;
      final state = states.where((s) => s.subscriptionId == subId).firstOrNull;
      if (state == null || state.dataEnabled != true) return;
      final again = await _dataGuard.lockdown(subId);
      if (!_running || !identical(_session, session)) return;
      if (again.enforced) {
        _lastGuardResult = again;
        _log.info('Data guard re-asserted on sub=$subId after card reset');
      }
      return;
    }

    final subscriptions = _networkStatus?.subscriptions ?? const <NetworkStatusSubscription>[];
    NetworkStatusSubscription? target;
    if (preferredSlot != null) {
      target = subscriptions.where((s) => s.slotIndex == preferredSlot).firstOrNull;
    }
    target ??= subscriptions.length == 1 ? subscriptions.single : null;
    target ??= _selectMatchingSubscription(subscriptions);
    if (target == null || target.subscriptionId < 0) {
      _log.fine('Data guard skipped: no subscription for slot $preferredSlot yet');
      _lastGuardResult = DataGuardResult.skipped(-1);
      if (_running && identical(_session, session)) {
        await _saveSession(session.copyWith(guardEnforced: false));
      }
      return;
    }

    final result = await _dataGuard.lockdown(target.subscriptionId);
    if (!_running || !identical(_session, session)) return;
    _lastGuardResult = result;
    _session = session.copyWith(
      guardSubscriptionId: target.subscriptionId,
      guardDataEnabledBefore: result.before?.dataEnabled,
      guardRoamingEnabledBefore: result.before?.roamingEnabled,
      guardEnforced: result.enforced,
    );
    await _saveSession(_session);
    if (result.enforced) {
      _log.info(
        'Data guard ON for sub=${target.subscriptionId} '
        '(slot ${target.slotIndex + 1}, viaApi=${result.viaApi}, viaShell=${result.viaShell})',
      );
    } else {
      _log.warning(
        'Data guard could not disable data for sub=${target.subscriptionId}: '
        '${result.error ?? 'no enforcement path'}',
      );
    }
  }

  /// Puts data/roaming back the way they were before the switch.
  Future<void> _restoreDataGuard({
    required int? subscriptionId,
    required bool? dataEnabled,
    required bool? roamingEnabled,
  }) async {
    if (!AppSettings().dataGuardRestoreOnRevert) return;
    if (subscriptionId == null || subscriptionId < 0) return;
    if (dataEnabled == null && roamingEnabled == null) return;
    final result = await _dataGuard.restore(
      subscriptionId: subscriptionId,
      dataEnabled: dataEnabled,
      roamingEnabled: roamingEnabled,
    );
    _log.info(
      'Data guard restore sub=$subscriptionId '
      '(data=$dataEnabled, roaming=$roamingEnabled) ok=${result.enforced}',
    );
  }

  Future<void> _refreshCachedNetworkSnapshot() async {
    try {
      final profiles = _profiles;
      if (profiles is LpaRemoteProfileControl) {
        final snap = await profiles.snapshotNetworkStatus();
        if (snap != null) {
          _networkStatus = snap;
          return;
        }
      }
      await profiles.refreshNetworkStatus();
    } catch (_) {}
  }

  void _ensureNetworkWatch() {
    if ((!_running && _session == null) || _networkSubscription != null) return;
    _networkSubscription = _profiles.networkUpdates.listen(
      _onNetworkStatus,
      onError: (Object _) {},
    );
  }

  Future<void> _stopNetworkWatch() async {
    final sub = _networkSubscription;
    _networkSubscription = null;
    await sub?.cancel();
  }

  void _startBasebandPolling() {
    _ensureNetworkWatch();
    _basebandPollTimer?.cancel();
    _basebandPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if ((!_running && _session == null) ||
          _session == null ||
          _session!.state != 'waiting_for_service') {
        _basebandPollTimer?.cancel();
        _basebandPollTimer = null;
        unawaited(_stopNetworkWatch());
        return;
      }
      final elapsedSeconds =
          (DateTime.now().millisecondsSinceEpoch - _switchCompletedAtMillis) ~/ 1000;
      if (elapsedSeconds >= 25 && !_basebandKickTriggered) {
        _basebandKickTriggered = true;
        _log.info('Baseband registration wait >25s: triggering network search kick fallback...');
        unawaited(_profiles.accelerateNetworkSearch().then((kicked) {
          if (kicked) {
            _log.info('Baseband search kick successfully dispatched');
          }
        }).catchError((Object e) {
          _log.warning('Baseband search kick error: $e');
        }));
      }
      unawaited(_pollBasebandStatusOnce());
    });
  }

  Future<void> _pollBasebandStatusOnce() async {
    try {
      await _profiles.refreshNetworkStatus();
      final profiles = _profiles;
      if (profiles is LpaRemoteProfileControl &&
          (_running || _session != null) &&
          _session?.state == 'waiting_for_service') {
        final snap = await profiles.snapshotNetworkStatus();
        if (snap != null) {
          _onNetworkStatus(snap);
        }
      }
    } catch (_) {}
  }

  NetworkStatusSubscription? _selectMatchingSubscription(
    List<NetworkStatusSubscription> subscriptions,
  ) {
    if (subscriptions.isEmpty) return null;
    final slotIndex = _profiles.networkSlotIndex;
    if (slotIndex != null) {
      return subscriptions
          .where((item) => item.slotIndex == slotIndex)
          .firstOrNull;
    }
    if (subscriptions.length == 1) return subscriptions.single;
    return subscriptions.where((item) => item.slotIndex == 1).firstOrNull;
  }

  static bool _isPlaceholderCarrier(String? carrier) {
    if (carrier == null || carrier.trim().isEmpty) return false;
    final lower = carrier.trim().toLowerCase();
    return lower.contains('紧急') ||
        lower.contains('emergency') ||
        lower.contains('无服务') ||
        lower.contains('no service') ||
        lower.contains('仅限') ||
        lower.contains('searching') ||
        lower.contains('正在搜索');
  }

  void _onNetworkStatus(NetworkStatusUpdate update) {
    _networkStatus = update;
    final session = _session;
    if (session == null || session.state != 'waiting_for_service') return;
    final subscription = _selectMatchingSubscription(update.subscriptions);
    if (subscription == null ||
        subscription.voiceRegistrationState != VoiceRegistrationState.inService ||
        _isPlaceholderCarrier(subscription.carrierName)) {
      _sawDisconnectAfterSwitch = true;
      return;
    }
    if (_readyNotificationSent) return;
    if (_wasInServiceBeforeSwitch && !_sawDisconnectAfterSwitch) {
      final elapsed = DateTime.now().millisecondsSinceEpoch - _switchCompletedAtMillis;
      if (elapsed < 6000) {
        return;
      }
    }
    _readyNotificationSent = true;
    _basebandPollTimer?.cancel();
    _basebandPollTimer = null;
    unawaited(_stopNetworkWatch());
    _session = session.copyWith(state: 'ready');
    unawaited(_saveSession(_session));
    if (AppSettings().dataGuardEnabled) {
      // The SIM reset can hand data back to the ROM default; make sure the
      // guard still holds before the user starts receiving codes.
      unawaited(
        _applyDataGuard(preferredSlot: _profiles.networkSlotIndex)
            .catchError((Object _) {}),
      );
    }
    final roaming = subscription.roaming == true ? '  <code>漫游中</code>' : '';
    final signal = subscription.signalDbm == null
        ? ''
        : '\n📊 <b>信号强度：</b>${_formatSignalBadge(subscription.signalDbm)}';
    final carrier = subscription.carrierName == null
        ? '未知基站'
        : '<b>${_escapeHtml(_clipDisplay(subscription.carrierName!, maxUnits: 18))}</b>';
    final guardText = AppSettings().dataGuardEnabled
        ? '\n🛡️ <b>流量卫士：</b>${session.guardEnforced ? '🟢 <b>移动数据已锁定关闭</b>' : '🟡 <i>未能自动关闭，请检查系统漫游开关</i>'}'
        : '';
    final proxyStatusText = AppSettings().proxyLinkageEnabled
        ? (_lastLinkedProxyNode != null
            ? '\n🌐 <b>代理联动：</b>🟢 已切换至 <code>${_escapeHtml(_clipDisplay(_lastLinkedProxyNode!, maxUnits: 18))}</code>'
            : '\n🌐 <b>代理联动：</b>🟢 <code>已就绪</code>')
        : '';
    final String readyFooter;
    if (session.deadlineEpochMillis > 0) {
      final remSec = max(
        0,
        (session.deadlineEpochMillis - DateTime.now().millisecondsSinceEpoch) ~/ 1000,
      );
      final remMin = remSec ~/ 60;
      final remLeft = remSec % 60;
      final countdown = remMin > 0 ? '$remMin 分 $remLeft 秒' : '$remLeft 秒';
      readyFooter =
          '⏱️ <i>临时接码已就绪，约</i> <code>$countdown</code> <i>后自动切回主卡</i> <b>${_escapeHtml(_clipDisplay(session.defaultAlias, maxUnits: 16))}</b>';
    } else {
      readyFooter = '🟢 <i>卡片切换完成并已长驻生效。</i>';
    }
    if (_running) {
      unawaited(
        _sendTelegramReplyWithRetry(
          _TelegramReply(
            '📶 <b>SimPilot · 基带驻网就绪</b>  <code>IN SERVICE</code>\n'
            '<blockquote>🟢 <b>驻留网络：</b>$carrier$roaming$signal$guardText$proxyStatusText</blockquote>\n'
            '$readyFooter',
            keyboard: const [
              [
                _TelegramButton('🏠 接码完成 · 立即切回主卡', 'cmd:back', style: 'success'),
              ],
              [
                _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                _TelegramButton('💠 卡片矩阵', 'cmd:list'),
              ],
            ],
          ),
        ),
      );
    }
    unawaited(
      Future<void>.delayed(const Duration(seconds: 3), () async {
        await _profiles.purgeSwitchNotifications();
      }).catchError((Object _) {}),
    );
  }

  Future<void> _restoreFallback() async {
    _session = await _loadSession();
    final savedDefault = await _loadDefault();
    if (_session != null &&
        savedDefault != null &&
        _session!.defaultIccid != savedDefault.iccid) {
      if (_session!.targetIccid == savedDefault.iccid &&
          _session!.state != 'waiting_for_service') {
        _session = null;
        await _saveSession(null);
      } else {
        _session = _session!.copyWith(
          defaultIccid: savedDefault.iccid,
          defaultAlias: savedDefault.alias,
          defaultReaderId: savedDefault.readerId,
          defaultChipSelector: savedDefault.chipSelector,
        );
        await _saveSession(_session);
      }
    }
    // A process killed mid-switch leaves `state: switching` on disk. Without
    // recovering it here, every subsequent switch is refused with
    // `switch_in_progress` forever.
    if (_session != null && _session!.state == 'switching') {
      bool targetEnabled = false;
      try {
        final profiles = await _profiles.listProfiles();
        targetEnabled = profiles.any(
          (p) => p.iccid == _session!.targetIccid && p.enabled,
        );
      } catch (_) {}
      if (targetEnabled || _session!.deadlineEpochMillis > 0) {
        _session = _session!.copyWith(state: 'waiting_for_service');
        await _saveSession(_session);
      } else {
        _session = null;
        await _saveSession(null);
      }
    }
    final session = _session;
    _syncTemporarySessionFlag();
    _readyNotificationSent = session?.state == 'ready';
    if (session != null && session.state == 'waiting_for_service') {
      _startBasebandPolling();
    }
    if (session == null || session.deadlineEpochMillis == 0) {
      await _smsRelay.cancelGatewayRevert();
      return;
    }
    final deadline = DateTime.fromMillisecondsSinceEpoch(session.deadlineEpochMillis);
    if (!deadline.isAfter(DateTime.now())) {
      await _smsRelay.cancelGatewayRevert();
      _scheduleLocalFallback(deadline);
      return;
    }
    try {
      await _smsRelay.scheduleGatewayRevert(deadline);
    } catch (_) {
      _log.warning('Exact fallback alarm could not be restored');
    }
    _scheduleLocalFallback(deadline);
  }

  void _scheduleLocalFallback(DateTime deadline, {int retryIndex = 0}) {
    _revertTimer?.cancel();
    final delay = deadline.difference(DateTime.now());
    _revertTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      unawaited(_serialize(() async {
        try {
          await _revert(auto: true);
        } catch (error) {
          final code = _errorCode(error);
          _log.warning(
            'Automatic profile fallback failed ($code, '
            'attempt ${retryIndex + 1}/${_autoRevertRetryBackoffs.length + 1})',
          );
          if (retryIndex < _autoRevertRetryBackoffs.length &&
              (_running || _session != null)) {
            final nextDeadline = DateTime.now().add(
              _autoRevertRetryBackoffs[retryIndex],
            );
            _scheduleLocalFallback(nextDeadline, retryIndex: retryIndex + 1);
            return;
          }
          final session = _session;
          final targetAlias = _escapeHtml(session?.targetAlias ?? '临时卡');
          final defaultAlias = _escapeHtml(session?.defaultAlias ?? '默认主卡');
          final safeCode = _escapeHtml(code);
          unawaited(
            _sendTelegramReplyWithRetry(
              _TelegramReply(
                '🚨 <b>SimPilot · 自动切回主卡异常</b>  <code>ALERT</code>\n'
                '<blockquote>⚠️ 已连续尝试 <code>${_autoRevertRetryBackoffs.length + 1}</code> 次仍无法从 <b>$targetAlias</b> '
                '切回 <b>$defaultAlias</b>（错误：<code>$safeCode</code>）。</blockquote>\n'
                '<i>设备当前仍停留在临时卡上，请点击下方按钮重试切回或检查读卡器连接。</i>',
                keyboard: const [
                  [
                    _TelegramButton('🏠 立即重试切回主卡', 'cmd:back', style: 'primary'),
                  ],
                  [
                    _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              ),
            ),
          );
        }
      }));
    });
  }

  Future<void> _checkCooldown() async {
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getInt(_lastSwitchKey);
    if (previous == null) return;
    final elapsed = DateTime.now().millisecondsSinceEpoch - previous;
    if (elapsed < switchCooldown.inMilliseconds) {
      throw const RemoteGatewayException('profile_switch_cooldown');
    }
  }

  Future<void> _recordSwitchTime() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_lastSwitchKey, DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> _saveDefault(_RemoteDefault? value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(_defaultKey);
    } else {
      await prefs.setString(_defaultKey, jsonEncode(value.toJson()));
    }
  }

  Future<_RemoteDefault?> _loadDefault() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_defaultKey);
    if (raw == null) return null;
    try {
      return _RemoteDefault.fromJson(jsonDecode(raw));
    } catch (_) {
      await prefs.remove(_defaultKey);
      return null;
    }
  }

  Future<void> _saveSession(_RemoteSession? value) async {
    _syncTemporarySessionFlag();
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(_sessionKey);
    } else {
      await prefs.setString(_sessionKey, jsonEncode(value.toJson()));
    }
  }

  Future<_RemoteSession?> _loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_sessionKey);
    if (raw == null) return null;
    try {
      return _RemoteSession.fromJson(jsonDecode(raw));
    } catch (_) {
      await prefs.remove(_sessionKey);
      return null;
    }
  }

  Future<List<_KeepAliveRule>> _loadKeepAliveRules() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keepAliveKey);
    if (raw == null || raw.isEmpty) return <_KeepAliveRule>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <_KeepAliveRule>[];
      return decoded
          .whereType<Map>()
          .map((m) => _KeepAliveRule.fromJson(m))
          .toList();
    } catch (_) {
      await prefs.remove(_keepAliveKey);
      return <_KeepAliveRule>[];
    }
  }

  Future<void> _saveKeepAliveRules(List<_KeepAliveRule> rules) async {
    final prefs = await SharedPreferences.getInstance();
    if (rules.isEmpty) {
      await prefs.remove(_keepAliveKey);
    } else {
      await prefs.setString(
        _keepAliveKey,
        jsonEncode(rules.map((r) => r.toJson()).toList()),
      );
    }
  }

  Future<_PendingKeepAliveRestore?> _loadPendingKeepAliveRestore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingKeepAliveRestoreKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final parsed = _PendingKeepAliveRestore.fromJson(jsonDecode(raw));
      if (!parsed.hasTarget) {
        await prefs.remove(_pendingKeepAliveRestoreKey);
        return null;
      }
      return parsed;
    } catch (_) {
      await prefs.remove(_pendingKeepAliveRestoreKey);
      return null;
    }
  }

  Future<void> _savePendingKeepAliveRestore(
    _PendingKeepAliveRestore? value,
  ) async {
    final normalized = (value != null && value.hasTarget) ? value : null;
    final prefs = await SharedPreferences.getInstance();
    if (normalized == null) {
      await prefs.remove(_pendingKeepAliveRestoreKey);
    } else {
      await prefs.setString(
        _pendingKeepAliveRestoreKey,
        jsonEncode(normalized.toJson()),
      );
    }
  }

  @visibleForTesting
  Future<void> runScheduledKeepAliveForTesting() => _checkScheduledKeepAlive();

  Future<void> _restorePendingKeepAliveIfNeeded() => _serialize(() async {
    if (!_running || _session != null) return;
    final pending = await _loadPendingKeepAliveRestore();
    if (pending == null || !pending.hasTarget) return;
    await _restoreReaderAndChipWithRetry(
      targetReader: pending.readerId,
      targetChip: pending.chipSelector,
      rethrowOnFailure: false,
    );
  });

  Future<void> _runPeriodicMaintenance() async {
    if (!_running) return;
    // The 60-second timer must not start a second run while the first is still
    // working, or the two drift into each other.
    if (_maintenanceInFlight) return;
    _maintenanceInFlight = true;
    try {
      await _checkDeviceHealthAlerts();
      // The retry is deliberately not awaited: one batch can take minutes
      // when the endpoint is unreachable, and keep-alive checks must not
      // wait for it.
      unawaited(_retryFailedSms(automatic: true));
      await _checkScheduledKeepAlive();
      await _checkLedgerExpiryAlerts();
      if (_webhookBoostTimer == null &&
          shouldSendAdaptiveWebhookHeartbeat(
            lastSentAt: _lastWebhookHeartbeatAt,
            now: DateTime.now(),
            networkType: _lastDeviceNetworkType,
          )) {
        unawaited(_sendWebhookHeartbeat().catchError((Object _) {}));
      }
      // The gateway runs headless, so an update the operator never hears
      // about is an update that never gets installed. The notifier keeps this
      // to one feed read per day.
      unawaited(_checkForUpdateRelease());
    } finally {
      _maintenanceInFlight = false;
    }
  }

  /// Headless daily inspection of the Keep-Alive Ledger: sends at most one
  /// consolidated Telegram V5 alert per calendar day when any card is overdue
  /// or expiring within 7 days, including any bound accounts at risk.
  @visibleForTesting
  Future<bool> checkLedgerExpiryAlertsForTesting({
    List<ProfileLedgerEntry>? ledgersOverride,
    List<BoundServiceEntry>? bindingsOverride,
    DateTime? now,
    Future<void> Function(Map<String, Object?> payload)? onSendPayload,
  }) => _checkLedgerExpiryAlerts(
    ledgersOverride: ledgersOverride,
    bindingsOverride: bindingsOverride,
    now: now,
    onSendPayload: onSendPayload,
  );

  Future<bool> _checkLedgerExpiryAlerts({
    List<ProfileLedgerEntry>? ledgersOverride,
    List<BoundServiceEntry>? bindingsOverride,
    DateTime? now,
    Future<void> Function(Map<String, Object?> payload)? onSendPayload,
  }) async {
    final config = _configuration;
    final hasTelegram =
        config?.telegramToken != null &&
        config!.telegramToken!.isNotEmpty &&
        config.telegramChatId != null &&
        config.telegramChatId!.isNotEmpty;
    if (!hasTelegram && onSendPayload == null) return false;

    try {
      final prefs = await SharedPreferences.getInstance();
      final refNow = now ?? DateTime.now();
      final todayKey =
          '${refNow.year}-${refNow.month.toString().padLeft(2, '0')}-${refNow.day.toString().padLeft(2, '0')}';
      if (prefs.getString(_ledgerExpiryAlertDayKey) == todayKey) {
        return false;
      }

      final ledgers =
          ledgersOverride ?? await CardLedgerService().listLedgers();
      final urgent = <({ProfileLedgerEntry entry, int days})>[];
      var expiredCount = 0;
      for (final entry in ledgers) {
        final days = entry.daysUntilExpiry(now: refNow);
        if (days != null && days <= 7) {
          urgent.add((entry: entry, days: days));
          if (days < 0) expiredCount++;
        }
      }
      if (urgent.isEmpty) return false;
      urgent.sort((a, b) => a.days.compareTo(b.days));

      final bindings =
          bindingsOverride ?? await CardLedgerService().listAllBindings();
      final bindingsByKey = <String, List<BoundServiceEntry>>{};
      for (final b in bindings) {
        final key = CardLedgerService.canonicalIccidKey(b.iccid);
        if (key.isNotEmpty) {
          bindingsByKey.putIfAbsent(key, () => <BoundServiceEntry>[]).add(b);
        }
      }

      final headTag = expiredCount > 0
          ? '🔴 $expiredCount 张已逾期'
          : '🟡 ${urgent.length} 张临期';
      final buf = StringBuffer()
        ..writeln('🛡️ <b>SimPilot · 保号到期预警</b>  <code>$headTag</code>')
        ..writeln('<blockquote>');
      for (final item in urgent.take(5)) {
        final rawLabel = (item.entry.displayLabel?.trim().isNotEmpty ?? false)
            ? item.entry.displayLabel!.trim()
            : _maskIccid(item.entry.iccid);
        final flag = _flagForProfile(rawLabel, item.entry.iccid);
        final safeName = _escapeHtml(_clipDisplay(rawLabel, maxUnits: 20));
        final daysBadge = item.days < 0
            ? '<code>🔴 逾期 ${-item.days}d</code>'
            : (item.days == 0
                  ? '<code>🔴 今日到期</code>'
                  : '<code>🟡 剩 ${item.days}d</code>');
        buf.writeln('• $flag <b>$safeName</b>  $daysBadge');
        final cardBindings =
            bindingsByKey[CardLedgerService.canonicalIccidKey(
              item.entry.iccid,
            )] ??
            const <BoundServiceEntry>[];
        if (cardBindings.isNotEmpty) {
          final svcText = cardBindings
              .take(3)
              .map(
                (b) =>
                    '${_iconForBoundService(b.serviceName)} ${_escapeHtml(_clipDisplay(b.serviceName, maxUnits: 12))}',
              )
              .join(' · ');
          final more = cardBindings.length > 3
              ? ' <i>等${cardBindings.length}项</i>'
              : '';
          buf.writeln('  🔗 <i>绑定：</i>$svcText$more');
        }
      }
      if (urgent.length > 5) {
        buf.writeln('<i>…共 ${urgent.length} 张卡片需保号，请打开账本查看。</i>');
      }
      buf
        ..writeln('</blockquote>')
        ..write('💡 <i>可点击下方启动保号巡航或在账本顺延到期日。</i>');

      final reply = _TelegramReply(
        buf.toString(),
        keyboard: [
          const [
            _TelegramButton('⏱️ 保号巡航', 'cmd:keepalive', style: 'primary'),
            _TelegramButton('📒 保号账本', 'cmd:ledger'),
          ],
          _primaryNavRow('vault'),
        ],
      );
      if (onSendPayload != null) {
        await onSendPayload(
          reply.toPayload(config?.telegramChatId ?? '0'),
        );
      } else {
        await _sendTelegramReply(reply);
      }
      await prefs.setString(_ledgerExpiryAlertDayKey, todayKey);
      return true;
    } catch (error, stackTrace) {
      logSwallowed(_log, 'ledger_expiry_alert', error, stackTrace);
      return false;
    }
  }

  /// Tells the operator over Telegram that a newer release exists.
  Future<void> _checkForUpdateRelease() async {
    final UpdateInfo? update;
    try {
      update = await UpdateNotifier.check();
    } catch (_) {
      return;
    }
    if (update == null) return;
    if (!UpdateNotifier.shouldNotify(update)) return;

    final config = _configuration;
    final canReach =
        config?.telegramToken != null && config?.telegramChatId != null;
    if (canReach) {
      // The notice goes to every chat that talks to the bot, not only to the
      // owner: a release note that only reaches one chat leaves the other
      // users on a build without the fixes.
      try {
        await _announceToEveryone(_formatReleaseNotice(update));
        await UpdateNotifier.markNotified(update);
      } catch (e) {
        _log.warning('Update announcement failed: $e');
      }
    }
  }

  /// Resends the SMS that never made it out.
  ///
  /// Only one batch may be outstanding at a time. Two overlapping batches
  /// deliver the same verification code twice, and each one queues behind the
  /// other on the platform side, so the queue only ever grows.
  Future<int> _retryFailedSms({required bool automatic, String? id}) async {
    if (_smsRetryInFlight) return 0;
    final now = DateTime.now();
    if (automatic) {
      if (!shouldRunAutomaticSmsRetry(
        lastAttempt: _lastAutomaticSmsRetry,
        now: now,
        interval: _automaticSmsRetryInterval,
      )) {
        return 0;
      }
      _lastAutomaticSmsRetry = now;
    }
    _smsRetryInFlight = true;
    try {
      return await _smsRelay.retryFailedHistory(id: id);
    } catch (_) {
      return 0;
    } finally {
      _smsRetryInFlight = false;
    }
  }

  Future<void> _checkDeviceHealthAlerts() async {
    try {
      final health = await _smsRelay.getDeviceHealth();
      _lastDeviceNetworkType = health.networkType;
      final now = DateTime.now().millisecondsSinceEpoch;
      final prevCharging = _wasCharging;
      if (health.batteryPercent != null) {
        _wasCharging = health.charging;
      }
      if (prevCharging == true && !health.charging && health.batteryPercent != null) {
        _lastHealthAlertMillis = now;
        final safeNet = _escapeHtml(health.networkType ?? '未知');
        await _sendTelegramReply(
          _TelegramReply(
            '🔌 <b>SimPilot · 宿主机断电告警</b>  <code>POWER LOST</code>\n'
            '<blockquote>⚠️ <b>供电状态：</b>外部充电电源已断开\n'
            '🔋 <b>当前电量：</b><code>${health.batteryPercent}%</code>\n'
            '🌐 <b>网络连接：</b><code>$safeNet</code></blockquote>\n'
            '<i>请及时检查供电线路，防止备用机电量耗尽失联。</i>',
            keyboard: const [
              [_TelegramButton('🛰️ 查看基带与设备态势', 'cmd:status', style: 'primary')],
            ],
          ),
        );
        return;
      }
      if (now - _lastHealthAlertMillis < 30 * 60 * 1000) return;
      if (!health.charging &&
          health.batteryPercent != null &&
          health.batteryPercent! <= 20) {
        _lastHealthAlertMillis = now;
        await _sendTelegramReply(
          _TelegramReply(
            '🪫 <b>SimPilot · 低电量告警</b>  <code>LOW BATTERY</code>\n'
            '<blockquote>🚨 当前电量仅剩 <code>${health.batteryPercent}%</code> 且未接入充电电源，存在关机失联风险！</blockquote>',
            keyboard: const [
              [_TelegramButton('🚨 查看基带与设备态势', 'cmd:status', style: 'danger')],
            ],
          ),
        );
      } else if (health.temperatureCelsius != null &&
          health.temperatureCelsius! >= 45.0) {
        _lastHealthAlertMillis = now;
        await _sendTelegramReply(
          _TelegramReply(
            '🌡️ <b>SimPilot · 设备高温告警</b>  <code>HIGH TEMP</code>\n'
            '<blockquote>🚨 当前电池温度达 <code>${health.temperatureCelsius!.toStringAsFixed(1)}°C</code>，请检查散热环境！</blockquote>',
            keyboard: const [
              [_TelegramButton('🚨 查看基带与设备态势', 'cmd:status', style: 'danger')],
            ],
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _checkScheduledKeepAlive() async {
    if (!_running || _session != null) return;
    try {
      final rules = await _loadKeepAliveRules();
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final rule in rules) {
        if (now < rule.nextRunEpochMillis) continue;
        final Map<String, Object?> res;
        try {
          res = await runKeepAliveNow(rule.iccid);
        } catch (error) {
          // A deleted profile or a card error leaves the rule due forever. Keep
          // scanning so one broken rule cannot starve every later one, and log
          // instead of swallowing the reason.
          _log.warning(
            'Scheduled keep-alive for ${rule.alias.isNotEmpty ? rule.alias : rule.iccid} '
            'failed (${_errorCode(error)})',
          );
          continue;
        }
        final isAlreadyActive = res['state'] == 'already_active';
        final safeTarget = _escapeHtml('${res['target'] ?? ''}');
        unawaited(
          _sendTelegramReplyWithRetry(
            _TelegramReply(
              isAlreadyActive
                  ? '🛡️ <b>SimPilot · 定时保号巡检</b>  <code>KEEP-ALIVE</code>\n'
                        '<blockquote>🟢 目标卡片 <b>$safeTarget</b> 已处于激活状态，无需重复切卡，已恢复原通道状态。</blockquote>'
                  : '🛡️ <b>SimPilot · 定时保号触发</b>  <code>KEEP-ALIVE</code>\n'
                        '<blockquote>🟢 <b>自动切卡：</b>已按计划（每 <code>${rule.intervalDays}</code> 天）切换至 <b>$safeTarget</b>\n'
                        '⏱️ <b>驻网策略：</b>将在漫游基站驻留 <code>${rule.dwellSeconds ~/ 60}</code> 分钟后自动切回默认主卡</blockquote>',
              keyboard: isAlreadyActive
                  ? const [
                      [
                        _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                        _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                      ],
                    ]
                  : const [
                      [
                        _TelegramButton('🏠 立即切回主卡', 'cmd:back', style: 'success'),
                        _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                      ],
                    ],
            ),
          ),
        );
        // Only one switch can be in flight; the rest wait for the next tick.
        if (!isAlreadyActive) break;
      }
      if (_session == null && await _loadPendingKeepAliveRestore() != null) {
        await _restorePendingKeepAliveIfNeeded();
      }
    } catch (_) {}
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

  Future<void> _pollTelegram(int generation) async {
    final config = _configuration;
    final token = config?.telegramToken;
    final allowedChat = config?.telegramChatId;
    if (token == null || allowedChat == null) return;
    unawaited(_registerTelegramBotCommands(token).catchError((Object _) {}));
    final prefs = await SharedPreferences.getInstance();
    var offset = prefs.getInt(_telegramOffsetKey) ?? 0;
    var consecutiveFailures = 0;
    while (_running && _telegramPollGeneration == generation) {
      try {
        final updates = await _telegramGetUpdates(token, offset);
        if (!_running || _telegramPollGeneration != generation) return;
        consecutiveFailures = 0;
        _lastTelegramError = null;
        for (final update in updates) {
          if (!_running || _telegramPollGeneration != generation) return;
          final updateId = update['update_id'];
          if (updateId is! int) continue;
          offset = updateId + 1;
          await prefs.setInt(_telegramOffsetKey, offset);
          _TelegramReply? reply;
          try {
            reply = await _dispatchTelegramUpdate(update, allowedChat, token: token);
          } catch (e) {
            final safeCode = _errorCode(e);
            _log.warning(
              'Error handling telegram update ($safeCode): ${_redactSensitiveText(e.toString())}',
            );
            reply = _TelegramReply(
              '🚨 <b>SimPilot · 指令异常</b>  <code>ERROR</code>\n'
              '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code></blockquote>',
              keyboard: _mainMenuKeyboard(),
            );
          }
          if (reply != null) {
            await _sendTelegramReplyWithRetry(reply);
            if (_session != null &&
                _session!.state == 'waiting_for_service' &&
                _networkStatus != null) {
              _onNetworkStatus(_networkStatus!);
            }
          }
        }
      } catch (error) {
        if (!_running || _telegramPollGeneration != generation) return;
        consecutiveFailures++;
        _lastTelegramError = _errorCode(error);
        if (error is SocketException ||
            error is TimeoutException ||
            error is HandshakeException ||
            error is HttpException) {
          _telegramHttpClient.close(force: true);
          _telegramHttpClient = _createTelegramHttpClient();
        }
        await Future<void>.delayed(
          telegramRetryDelayForAttempt(consecutiveFailures),
        );
      }
    }
  }

  Future<void> _registerTelegramBotCommands(String token) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/setMyCommands');
    final request = await _telegramHttpClient.postUrl(uri).timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'commands': [
          {'command': 'list', 'description': '卡片矩阵 · eSIM 列表与一键切卡面板'},
          {'command': 'status', 'description': '3D 联动 · 基带态势、电量温度与芯片空间'},
          {'command': 'tunnel', 'description': '通信接码 · 接码通道与 Web 接码舱'},
          {'command': 'sms_recent', 'description': '通信接码 · 最近收码与验证码一键复制'},
          {'command': 'vowifi', 'description': '通信接码 · 全通道 VoWiFi 状态与日志'},
          {'command': 'keepalive', 'description': '金库保号 · 定时自动切卡驻网保号'},
          {'command': 'ledger', 'description': '金库保号 · 保号账本与到期排期'},
          {'command': 'vault', 'description': '金库保号 · 未启用 LPA 囤卡库'},
          {'command': 'bindings', 'description': '金库保号 · 号码绑定服务台账'},
          {'command': 'guard', 'description': '3D 联动 · 流量卫士移动数据锁定'},
          {'command': 'proxy', 'description': '3D 联动 · 代理控制器策略组与节点'},
          {'command': 'location', 'description': '3D 联动 · 虚拟定位状态与城市注入'},
          {'command': 'readers', 'description': '物理卡槽与双芯片切换 (SIM / SE0 / SE1)'},
          {'command': 'use_temp', 'description': '5 分钟临时接码切卡 (例: /use_temp 2)'},
          {'command': 'use', 'description': '持久切换卡位 (例: /use 2)'},
          {'command': 'back', 'description': '立即切回默认常驻主卡'},
          {'command': 'default', 'description': '将当前激活卡设为默认主卡'},
          {'command': 'kick', 'description': '快速刷新基带重搜漫游网络'},
          {'command': 'rename', 'description': '修改卡片备注名 (例: /rename 2 英国卡)'},
          {'command': 'download', 'description': '远程下卡说明或直接发送二维码图片'},
          {'command': 'delete', 'description': '命令级二步删卡校验 (例: /delete 2)'},
          {'command': 'help', 'description': '打开 SimPilot 远控工作台'},
        ],
      }),
    );
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    await response.drain<void>().timeout(const Duration(seconds: 10));
  }

  Future<void> _answerTelegramCallbackQuery(
    String token,
    String callbackQueryId, {
    String? text,
  }) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/answerCallbackQuery');
    final request = await _telegramHttpClient.postUrl(uri).timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'callback_query_id': callbackQueryId,
        if (text != null && text.isNotEmpty) 'text': text,
      }),
    );
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 8));
    await response.drain<void>().timeout(const Duration(seconds: 8));
  }

  static const int _maxTelegramUpdatesBytes = 524288;

  Future<List<Map<String, Object?>>> _telegramGetUpdates(
    String token,
    int offset, {
    int limit = 20,
  }) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/getUpdates', {
      'offset': '$offset',
      'limit': '$limit',
      'timeout': '50',
      'allowed_updates': '["message","callback_query"]',
    });
    final request = await _telegramHttpClient.getUrl(uri).timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 62));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response
          .drain<void>()
          .timeout(const Duration(seconds: 5))
          .catchError((Object _) {});
      throw const RemoteGatewayException('telegram_api_error');
    }
    final builder = BytesBuilder(copy: false);
    var overflowed = false;
    await for (final chunk in response.timeout(const Duration(seconds: 62))) {
      final remaining = _maxTelegramUpdatesBytes - builder.length;
      if (chunk.length > remaining) {
        if (remaining > 0) {
          builder.add(chunk.sublist(0, remaining));
        }
        overflowed = true;
        break;
      }
      builder.add(chunk);
    }
    if (overflowed) {
      try {
        final socket = await response.detachSocket();
        socket.destroy();
      } catch (_) {}
      if (limit > 1) {
        return _telegramGetUpdates(token, offset, limit: 1);
      }
      final prefixText = utf8.decode(builder.takeBytes(), allowMalformed: true);
      final idMatch = RegExp(r'"update_id"\s*:\s*(\d+)').firstMatch(prefixText);
      final oversizedId =
          idMatch != null ? int.tryParse(idMatch.group(1)!) : null;
      if (oversizedId != null) {
        _log.warning(
          'Skipping oversized Telegram update $oversizedId (> $_maxTelegramUpdatesBytes bytes)',
        );
        return <Map<String, Object?>>[
          <String, Object?>{'update_id': oversizedId, '_oversized': true},
        ];
      }
      throw const RemoteGatewayException('telegram_response_too_large');
    }
    final body = utf8.decode(builder.takeBytes());
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const RemoteGatewayException('telegram_api_error');
    }
    if (decoded is! Map || decoded['ok'] != true || decoded['result'] is! List) {
      throw const RemoteGatewayException('telegram_api_error');
    }
    return (decoded['result'] as List)
        .whereType<Map>()
        .map((value) => Map<String, Object?>.from(value))
        .toList(growable: false);
  }

  @visibleForTesting
  Future<Map<String, Object?>?> handleTelegramUpdateForTesting(
    Map<String, Object?> update,
    String allowedChat,
  ) async {
    final reply = await _dispatchTelegramUpdate(update, allowedChat);
    return reply?.toPayload(allowedChat);
  }

  Future<_TelegramReply?> _dispatchTelegramUpdate(
    Map update,
    String allowedChat, {
    String? token,
  }) async {
    if (update['_oversized'] == true) return null;
    final callbackQuery = update['callback_query'];
    if (callbackQuery is Map) {
      return _handleTelegramCallbackQuery(callbackQuery, allowedChat, token: token);
    }
    final message = update['message'];
    if (message is Map) {
      return _handleTelegramMessage(message, allowedChat, token: token);
    }
    return null;
  }

  Future<_TelegramReply?> _handleTelegramCallbackQuery(
    Map callbackQuery,
    String allowedChat, {
    String? token,
  }) async {
    final from = callbackQuery['from'];
    final message = callbackQuery['message'];
    final chat = message is Map ? message['chat'] : null;
    if (from is! Map ||
        chat is! Map ||
        chat['type'] != 'private' ||
        '${chat['id']}' != allowedChat ||
        '${from['id']}' != allowedChat ||
        from['is_bot'] == true) {
      return null;
    }
    final callbackId = callbackQuery['id'];
    final data = callbackQuery['data'];
    if (data is! String || data.isEmpty) return null;

    String toast = '正在执行...';
    if (data == 'cmd:menu' || data == 'cmd:start' || data == 'cmd:help') {
      toast = '正在打开 SimPilot 远控工作台...';
    } else if (data == 'cmd:list') {
      toast = '正在读取卡片矩阵...';
    } else if (data == 'cmd:status') {
      toast = '正在刷新 3D 联动与基带态势...';
    } else if (data == 'cmd:keepalive') {
      toast = '正在读取自动保号计划...';
    } else if (data == 'cmd:readers') {
      toast = '正在读取物理卡槽与双芯片...';
    } else if (data.startsWith('pslot_on:') ||
        data.startsWith('pslot_off:') ||
        data.startsWith('pslot_tmp:')) {
      toast = '正在切换内置物理卡槽状态...';
    } else if (data == 'cmd:retry_sms') {
      toast = '正在补发未送达短信...';
    } else if (data == 'cmd:sms_recent') {
      toast = '正在读取最近收码记录...';
    } else if (data == 'cmd:download') {
      toast = '正在打开远程下卡说明...';
    } else if (data == 'cmd:download_test') {
      toast = '正在下载 Speedtest 测试 eSIM...';
    } else if (data == 'cmd:back') {
      toast = '正在切回默认主卡...';
    } else if (data == 'cmd:default') {
      toast = '正在绑定当前卡为默认主卡...';
    } else if (data == 'cmd:kick') {
      toast = '正在刷新基带重新搜网...';
    } else if (data == 'cmd:guard') {
      toast = '正在读取流量卫士...';
    } else if (data == 'cmd:guard_toggle') {
      toast = '正在切换流量卫士开关...';
    } else if (data == 'cmd:guard_restore_toggle') {
      toast = '正在切换回主卡数据还原策略...';
    } else if (data == 'cmd:guard_now') {
      toast = '正在立即锁定移动数据...';
    } else if (data == 'cmd:proxy') {
      toast = '正在读取代理控制器与节点...';
    } else if (data == 'cmd:proxy_toggle') {
      toast = '正在切换代理联动开关...';
    } else if (data == 'cmd:proxy_restore_toggle') {
      toast = '正在切换回主卡节点还原策略...';
    } else if (data.startsWith('pgrp:')) {
      toast = '正在切换代理策略组...';
    } else if (data.startsWith('ppage:')) {
      toast = '正在翻页查看代理节点...';
    } else if (data.startsWith('pnode:')) {
      toast = '正在切换代理出口节点...';
    } else if (data == 'cmd:location') {
      toast = '正在读取虚拟定位状态...';
    } else if (data == 'cmd:location_stop') {
      toast = '正在停止虚拟定位...';
    } else if (data == 'cmd:location_link_toggle') {
      toast = '正在切换切卡自动定位开关...';
    } else if (data == 'cmd:location_restore_toggle') {
      toast = '正在切换回主卡 GPS 恢复策略...';
    } else if (data == 'cmd:location_mode_toggle') {
      toast = '正在切换虚拟定位注入通道...';
    } else if (data.startsWith('loc_preset:')) {
      toast = '正在注入预设城市坐标...';
    } else if (data == 'cmd:tunnel') {
      toast = '正在读取接码通道状态...';
    } else if (data == 'cmd:ledger') {
      toast = '正在读取保号账本...';
    } else if (data == 'cmd:vault') {
      toast = '正在读取未启用 LPA 囤卡库...';
    } else if (data == 'cmd:bindings') {
      toast = '正在读取服务绑定台账...';
    } else if (data == 'cmd:vowifi') {
      toast = '正在读取 VoWiFi 状态...';
    } else if (data == 'cmd:vowifi_check') {
      toast = '正在校验 VoWiFi IMS 注册连通性...';
    } else if (data == 'cmd:vowifi_on') {
      toast = '正在发起 VoWiFi 连接...';
    } else if (data == 'cmd:vowifi_off') {
      toast = '正在断开 VoWiFi 连接...';
    } else if (data == 'cmd:vowifi_logs') {
      toast = '正在读取 VoWiFi 连接日志...';
    } else if (data == 'list_mode:temp') {
      toast = _telegramListTempMode
          ? '当前已是 5分临时接码 模式，直接点击下方卡片即可'
          : '已切换为 5分临时接码 模式（切卡 5 分钟后自动回主卡）';
    } else if (data == 'list_mode:perm') {
      toast = !_telegramListTempMode
          ? '当前已是 持久切卡 模式，直接点击下方卡片即可'
          : '已切换为 持久切卡 模式（切换后长驻不自动回滚）';
    } else if (data.startsWith('card_panel:')) {
      toast = '正在展开单卡精细管理面板...';
    } else if (data.startsWith('ka_panel:')) {
      toast = '正在展开单卡保号周期面板...';
    } else if (data.startsWith('use:')) {
      toast = '正在下发持久切卡指令...';
    } else if (data.startsWith('use_temp:')) {
      toast = '正在下发 5 分钟临时接码切卡指令...';
    } else if (data.startsWith('ka_set:')) {
      toast = '正在保存定时保号周期...';
    } else if (data.startsWith('ka_now:')) {
      toast = '正在启动 3 分钟驻网保号...';
    } else if (data.startsWith('ka_off:')) {
      toast = '正在关闭该卡自动保号...';
    } else if (data.startsWith('ka_done:')) {
      toast = '正在按今日完成顺延下次保号日...';
    } else if (data.startsWith('ka_chip:')) {
      toast = '正在切换芯片查看保号列表...';
    } else if (data.startsWith('reader:')) {
      toast = '正在切换目标卡槽或芯片...';
    } else if (data.startsWith('ren_hint:')) {
      toast = '请按提示发送 /rename 指令';
    } else if (data.startsWith('del:')) {
      toast = '正在生成二步删卡确认码...';
    } else if (data.startsWith('del_ok:')) {
      toast = '正在从芯片抹除卡片...';
    } else if (data == 'del_cancel') {
      toast = '已取消删除';
    } else if (data.startsWith('vwussd_r:')) {
      toast = '正在回复 USSD 菜单...';
    } else if (data.startsWith('vwussd_end:')) {
      toast = '正在结束 USSD 会话...';
    }

    if (token != null && callbackId is String && callbackId.isNotEmpty) {
      unawaited(
        _answerTelegramCallbackQuery(token, callbackId, text: toast)
            .catchError((Object _) {}),
      );
    }

    final rawMessageId = message is Map ? message['message_id'] : null;
    final msgText = message is Map ? '${message['text'] ?? ''}' : '';
    final upperMsgText = msgText.toUpperCase();
    final isSmsOrCallBubble =
        msgText.contains('发件方：') ||
        msgText.contains('发件号码：') ||
        msgText.contains('主叫号码：') ||
        msgText.contains('来源通道：') ||
        msgText.contains('来自：') ||
        upperMsgText.contains('SIMPILOT · 收到') ||
        upperMsgText.contains('SIMPILOT · 来电') ||
        upperMsgText.contains('SIMPILOT · 呼入') ||
        upperMsgText.contains('SIMPILOT · 接码通道连通性测试') ||
        msgText.contains('收到呼入来电提醒');
    final emitsProgressFirst =
        data.startsWith('use:') ||
        data.startsWith('use_temp:') ||
        data.startsWith('ka_now:') ||
        data.startsWith('del_ok:') ||
        data == 'cmd:back' ||
        data == 'cmd:vowifi_on' ||
        data == 'cmd:download_test';
    final int? editableMessageId =
        (!isSmsOrCallBubble &&
            !emitsProgressFirst &&
            rawMessageId is int &&
            rawMessageId > 0)
        ? rawMessageId
        : null;

    _TelegramReply? reply;
    if (data == 'list_mode:temp' || data == 'list_mode:perm') {
      _telegramListTempMode = data == 'list_mode:temp';
      reply = await _buildListReply();
    } else if (data.startsWith('card_panel:')) {
      reply = await _buildSingleCardPanelReply(data.substring(11));
    } else if (data.startsWith('ka_panel:')) {
      reply = await _buildKeepAliveCardPanelReply(data.substring(9));
    } else if (data.startsWith('pgrp:')) {
      reply = await _selectProxyGroupByIndex(data.substring(5).trim());
    } else if (data.startsWith('ppage:')) {
      final page = int.tryParse(data.substring(6).trim()) ?? 0;
      reply = await _buildProxyReply(page: page);
    } else if (data.startsWith('pnode:')) {
      final idx = data.substring(6).trim();
      if (!AppSettings().proxyLinkageEnabled) {
        await AppSettings().setProxyLinkageEnabled(true);
      }
      final parsedIdx = int.tryParse(idx);
      final page = parsedIdx != null && parsedIdx > 0 ? (parsedIdx - 1) ~/ 8 : 0;
      reply = await _switchProxyNode(idx, returnFullPanel: true, page: page);
    } else if (data.startsWith('loc_preset:')) {
      reply = await _applyLocationPresetCode(data.substring(11).trim());
    } else if (data.startsWith('cmd:')) {
      reply = await _executeTelegramCommand(data.substring(4), '');
    } else if (data.startsWith('use:')) {
      reply = await _executeTelegramCommand('use', data.substring(4));
    } else if (data.startsWith('use_temp:')) {
      reply = await _executeTelegramCommand('use_temp', data.substring(9));
    } else if (data.startsWith('ka_set:')) {
      final parts = data.substring(7).split(':');
      if (parts.length == 2) {
        reply = await _executeTelegramCommand('keepalive', '${parts[0]} ${parts[1]}');
      }
    } else if (data.startsWith('ka_now:')) {
      reply = await _executeTelegramCommand('keepalive_now', data.substring(7));
    } else if (data.startsWith('ka_off:')) {
      reply = await _executeTelegramCommand('keepalive', '${data.substring(7)} off');
    } else if (data.startsWith('ka_done:')) {
      reply = await _executeTelegramCommand('keepalive', 'done ${data.substring(8)}');
    } else if (data.startsWith('ka_chip:')) {
      reply = await _executeTelegramCommand('keepalive_chip', data.substring(8));
    } else if (data.startsWith('reader:')) {
      reply = await _executeTelegramCommand('reader', data.substring(7));
    } else if (data.startsWith('pslot_on:') ||
        data.startsWith('pslot_off:') ||
        data.startsWith('pslot_tmp:')) {
      final sep = data.indexOf(':');
      final cmdKind = data.substring(0, sep);
      final slotIdx = int.tryParse(data.substring(sep + 1).trim());
      if (slotIdx != null && slotIdx >= 0 && slotIdx <= 3) {
        await PhysicalSimSlotService.instance.refresh(silent: true);
        final targetSlot = PhysicalSimSlotService.instance.slotAt(slotIdx);
        if ((targetSlot?.isEuicc ?? false) ||
            PhysicalSimSlotService.instance.isKnownEuiccSlot(slotIdx)) {
          reply = await _buildReadersReply(
            prefixHeader:
                '⚠️ <b>SIM ${slotIdx + 1} 为可插拔 eUICC 芯片卡槽，请通过卡片矩阵切卡管理。</b>',
          );
        } else {
          final res = cmdKind == 'pslot_tmp'
              ? await PhysicalSimSlotService.instance.startTemporaryEnable(
                  slotIdx,
                )
              : await PhysicalSimSlotService.instance.setSlotEnabled(
                  slotIdx,
                  enabled: cmdKind == 'pslot_on',
                );
          final header = res.ok
              ? (cmdKind == 'pslot_tmp'
                  ? '⚡ <b>已临时开启 SIM ${slotIdx + 1}（5 分钟到期自动关卡省电）</b>'
                  : (cmdKind == 'pslot_on'
                      ? '🟢 <b>已开启内置物理卡槽 SIM ${slotIdx + 1}</b>'
                      : '⚪ <b>已关闭内置物理卡槽 SIM ${slotIdx + 1}（省电断电）</b>'))
              : '⚠️ <b>切换 SIM ${slotIdx + 1} 失败：</b><code>${_escapeHtml(res.errorMessage ?? res.errorCode ?? 'unknown')}</code>';
          reply = await _buildReadersReply(prefixHeader: header);
        }
      }
    } else if (data.startsWith('ren_hint:')) {
      final rawSlot = data.substring(9).trim();
      final slot = _escapeHtml(rawSlot);
      reply = _TelegramReply(
        '✏️ <b>SimPilot · 修改 #$slot 号卡片备注名</b>\n'
        '<blockquote>💡 请直接在聊天框发送：\n'
        '<code>/rename $slot 新卡片名称</code>\n\n'
        '<i>示例：</i><code>/rename $slot 英国主力 +44</code></blockquote>',
        keyboard: [
          [
            _TelegramButton('⬅️ 返回单卡面板', 'card_panel:$rawSlot', style: 'primary'),
            const _TelegramButton('💠 卡片矩阵', 'cmd:list'),
          ],
        ],
      );
    } else if (data.startsWith('del:')) {
      reply = await _executeTelegramCommand('delete', data.substring(4));
    } else if (data.startsWith('del_ok:')) {
      reply = await _executeTelegramCommand('delete_confirm', data.substring(7));
    } else if (data == 'del_cancel') {
      reply = await _executeTelegramCommand('delete_cancel', '');
    } else if (data.startsWith('vwsms_ok:')) {
      reply = await _confirmTelegramVoWifiSms(data.substring(9).trim());
    } else if (data == 'vwsms_no') {
      _pendingVoWifiSms = null;
      reply = const _TelegramReply(
        '⚪ 已取消本次 VoWiFi 短信发送。',
        keyboard: [
          [_TelegramButton('⬅️ 查看状态', 'cmd:vowifi', style: 'primary')],
        ],
      );
    } else if (data.startsWith('vwussd_r:')) {
      final rest = data.substring(9);
      final sep = rest.indexOf(':');
      if (sep > 0 && sep + 1 < rest.length) {
        reply = await _handleTelegramVoWifiUssdCallbackReply(
          nonce: rest.substring(0, sep),
          menuChoice: rest.substring(sep + 1),
        );
      }
    } else if (data.startsWith('vwussd_end:')) {
      reply = await _handleTelegramVoWifiUssdCallbackCancel(
        data.substring(11).trim(),
      );
    }
    if (reply != null && editableMessageId != null) {
      return reply.withEditMessageId(editableMessageId);
    }
    return reply;
  }

  Future<_TelegramReply?> _handleTelegramMessage(
    Map message,
    String allowedChat, {
    String? token,
  }) async {
    final chat = message['chat'];
    final sender = message['from'];
    if (chat is! Map || sender is! Map) return null;
    // Every private chat that writes to the bot is remembered so that release
    // announcements can reach all of them. Registering grants no control
    // rights: the command filter below still only accepts the owner chat.
    // The local console uses a synthetic chat id; recording it would add a
    // subscriber that Telegram can never deliver to.
    if (chat['type'] == 'private' &&
        sender['is_bot'] != true &&
        '${chat['id']}' != _localConsoleChatId) {
      unawaited(
        TelegramRegistry.instance
            .record('${chat['id']}', _telegramDisplayName(sender))
            .catchError((Object _) {}),
      );
    }
    if (chat['type'] != 'private' ||
        '${chat['id']}' != allowedChat ||
        '${sender['id']}' != allowedChat ||
        sender['is_bot'] == true) {
      return null;
    }
    final fileId = _extractImageFileId(message);
    if (fileId != null) {
      return _handleTelegramQrImage(fileId, token: token ?? _configuration?.telegramToken);
    }
    final text = (message['text'] as String?) ?? (message['caption'] as String?);
    if (text is! String) return null;
    final trimmedText = text.trim();
    final lpaMatch = RegExp(
      r'(LPA:1\$[^\s]+)',
      caseSensitive: false,
    ).firstMatch(trimmedText);
    if (lpaMatch != null && !trimmedText.startsWith('/')) {
      return _executeTelegramCommand('download', lpaMatch.group(1)!);
    }
    final firstNewline = trimmedText.indexOf('\n');
    final commandLine = firstNewline == -1
        ? trimmedText
        : trimmedText.substring(0, firstNewline).trim();
    final restLines = firstNewline == -1
        ? ''
        : trimmedText.substring(firstNewline + 1).trim();
    final command = RegExp(
      r'^/(start|help|menu|list|status|use|use_temp|back|default|rename|keepalive|keepalive_now|ledger|vault|bindings|vowifi|vowifi_check|vowifi_on|vowifi_off|vowifi_logs|vowifisms|vowifiussd|ussd|readers|reader|retry_sms|sms|sms_recent|download|download_test|delete|delete_confirm|delete_cancel|announce|guard|guard_toggle|guard_restore_toggle|guard_now|proxy|proxy_toggle|proxy_restore_toggle|proxy_group|proxy_node|location|location_stop|location_link_toggle|location_restore_toggle|location_mode_toggle|tunnel|kick)(?:@[A-Za-z0-9_]+)?(?:\s+(.*))?$',
      caseSensitive: false,
    ).firstMatch(commandLine);
    if (command == null) return null;
    final name = command.group(1)!.toLowerCase();
    final firstArg = command.group(2)?.trim() ?? '';
    final argument = restLines.isEmpty
        ? firstArg
        : (firstArg.isEmpty ? restLines : '$firstArg $restLines');
    return _executeTelegramCommand(name, argument);
  }

  String? _extractImageFileId(Map message) {
    final photo = message['photo'];
    if (photo is List && photo.isNotEmpty) {
      final largest = photo.last;
      if (largest is Map && largest['file_id'] is String) {
        return largest['file_id'] as String;
      }
    }
    final doc = message['document'];
    if (doc is Map && doc['file_id'] is String) {
      final mime = '${doc['mime_type'] ?? ''}'.toLowerCase();
      final fileName = '${doc['file_name'] ?? ''}'.toLowerCase();
      if (mime.startsWith('image/') ||
          fileName.endsWith('.png') ||
          fileName.endsWith('.jpg') ||
          fileName.endsWith('.jpeg') ||
          fileName.endsWith('.webp')) {
        return doc['file_id'] as String;
      }
    }
    return null;
  }

  Future<_TelegramReply> _handleTelegramQrImage(
    String fileId, {
    String? token,
  }) async {
    if (token == null || token.isEmpty) {
      return const _TelegramReply(
        '🚨 <b>SimPilot · 二维码解析失败</b>\n'
        '<blockquote>⚠️ 未配置 Telegram Bot Token，无法拉取图片文件。</blockquote>',
      );
    }
    unawaited(
      _sendTelegramText('📥 SimPilot · 已收到图片，正在离线识别 eSIM 二维码...')
          .catchError((Object _) {}),
    );
    try {
      final bytes = await _downloadTelegramFileBytes(token, fileId);
      final decoded = await decodeQrBytesWithZxing(bytes);
      if (decoded == null || decoded.trim().isEmpty) {
        return const _TelegramReply(
          '🔍 <b>SimPilot · 未识别到二维码</b>\n'
          '<blockquote>💡 请裁剪放大二维码区域后重发，或直接粘贴发送 <code>LPA:1\$...</code> 文本激活码。</blockquote>',
          keyboard: [
            [_TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary')],
          ],
        );
      }
      final clean = decoded.trim();
      final lpaMatch = RegExp(
        r'(LPA:1\$[^\s]+)',
        caseSensitive: false,
      ).firstMatch(clean);
      final ac = lpaMatch?.group(1) ?? (clean.toUpperCase().startsWith('LPA:') ? clean : null);
      if (ac == null) {
        final preview = _redactSensitiveText(clean);
        final clipped = _shortAlias(preview, maxLen: 48);
        return _TelegramReply(
          '⚠️ <b>SimPilot · 无效的激活码</b>\n'
          '<blockquote>💡 二维码内容不是标准 eSIM 激活码（<code>${_escapeHtml(clipped)}</code>）。</blockquote>',
          keyboard: const [
            [_TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary')],
          ],
        );
      }
      unawaited(
        _sendTelegramText(
          '📥 SimPilot · 二维码识别成功（${_maskActivationCode(ac)}），正在连接 SM-DP+ 写入芯片...',
        ).catchError((Object _) {}),
      );
      return await _runTelegramDownload(ac, isSpeedtest: ac == speedtestActivationCode);
    } catch (e) {
      final safeCode = _errorCode(e);
      _log.warning(
        'Telegram QR image error ($safeCode): ${_redactSensitiveText(e.toString())}',
      );
      return _TelegramReply(
        '🚨 <b>SimPilot · 解析二维码失败</b>\n'
        '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code></blockquote>',
        keyboard: const [
          [_TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary')],
        ],
      );
    }
  }

  static const int _maxTelegramGetFileBytes = 65536;

  Future<Uint8List> _downloadTelegramFileBytes(String token, String fileId) async {
    final getFileUri = Uri.https('api.telegram.org', '/bot$token/getFile', {
      'file_id': fileId,
    });
    final req = await _telegramHttpClient.getUrl(getFileUri).timeout(const Duration(seconds: 10));
    req.followRedirects = false;
    final resp = await _closeRequestWithTimeout(req, const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      await resp
          .drain<void>()
          .timeout(const Duration(seconds: 5))
          .catchError((Object _) {});
      throw const RemoteGatewayException('telegram_get_file_failed');
    }
    final metaBuilder = BytesBuilder(copy: false);
    await for (final chunk in resp.timeout(const Duration(seconds: 15))) {
      if (metaBuilder.length + chunk.length > _maxTelegramGetFileBytes) {
        try {
          final socket = await resp.detachSocket();
          socket.destroy();
        } catch (_) {}
        throw const RemoteGatewayException('telegram_get_file_failed');
      }
      metaBuilder.add(chunk);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(metaBuilder.takeBytes()));
    } on FormatException {
      throw const RemoteGatewayException('telegram_get_file_failed');
    }
    if (decoded is! Map ||
        decoded['ok'] != true ||
        decoded['result'] is! Map) {
      throw const RemoteGatewayException('telegram_get_file_failed');
    }
    final filePath = (decoded['result'] as Map)['file_path'];
    if (filePath is! String ||
        filePath.isEmpty ||
        filePath.startsWith('/') ||
        filePath.contains('..') ||
        filePath.contains('\\') ||
        filePath.contains('\r') ||
        filePath.contains('\n')) {
      throw const RemoteGatewayException('telegram_file_path_missing');
    }
    final fileUri = Uri.https('api.telegram.org', '/file/bot$token/$filePath');
    final fileReq = await _telegramHttpClient.getUrl(fileUri).timeout(const Duration(seconds: 10));
    fileReq.followRedirects = false;
    final fileResp = await _closeRequestWithTimeout(fileReq, const Duration(seconds: 25));
    if (fileResp.statusCode < 200 || fileResp.statusCode >= 300) {
      await fileResp.drain<void>().timeout(const Duration(seconds: 10)).catchError((Object _) {});
      throw const RemoteGatewayException('telegram_file_download_failed');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in fileResp.timeout(const Duration(seconds: 30))) {
      if (builder.length + chunk.length > 10 * 1024 * 1024) {
        try {
          final socket = await fileResp.detachSocket();
          socket.destroy();
        } catch (_) {}
        throw const RemoteGatewayException('image_too_large');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static List<_TelegramButton> _primaryNavRow(String activeDomain) => [
    _TelegramButton(
      activeDomain == 'cards' ? '✅ 矩阵' : '💠 矩阵',
      'cmd:list',
      style: activeDomain == 'cards' ? 'primary' : null,
    ),
    _TelegramButton(
      activeDomain == 'linkage' ? '✅ 联动' : '🛰️ 联动',
      'cmd:status',
      style: activeDomain == 'linkage' ? 'primary' : null,
    ),
    _TelegramButton(
      activeDomain == 'comms' ? '✅ 接码' : '💬 接码',
      'cmd:tunnel',
      style: activeDomain == 'comms' ? 'primary' : null,
    ),
    _TelegramButton(
      activeDomain == 'vault' ? '✅ 保号' : '🛡️ 保号',
      'cmd:keepalive',
      style: activeDomain == 'vault' ? 'primary' : null,
    ),
  ];

  static List<_TelegramButton> _linkageSubTabRow(String activeSub) => [
    _TelegramButton(
      activeSub == 'status' ? '✅ 基带' : '📡 基带',
      'cmd:status',
      style: activeSub == 'status' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'guard' ? '✅ 卫士' : '🛡️ 卫士',
      'cmd:guard',
      style: activeSub == 'guard' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'proxy' ? '✅ 代理' : '🌐 代理',
      'cmd:proxy',
      style: activeSub == 'proxy' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'location' ? '✅ 定位' : '📍 定位',
      'cmd:location',
      style: activeSub == 'location' ? 'primary' : null,
    ),
  ];

  static List<_TelegramButton> _commsSubTabRow(String activeSub) => [
    _TelegramButton(
      activeSub == 'tunnel' ? '✅ 接码通道' : '🔐 接码通道',
      'cmd:tunnel',
      style: activeSub == 'tunnel' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'sms_recent' ? '✅ 最近收码' : '📩 最近收码',
      'cmd:sms_recent',
      style: activeSub == 'sms_recent' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'vowifi' ? '✅ VoWiFi' : '📶 VoWiFi',
      'cmd:vowifi',
      style: activeSub == 'vowifi' ? 'primary' : null,
    ),
  ];

  static List<_TelegramButton> _vaultSubTabRow(String activeSub) => [
    _TelegramButton(
      activeSub == 'keepalive' ? '✅ 保号' : '⏱️ 保号',
      'cmd:keepalive',
      style: activeSub == 'keepalive' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'ledger' ? '✅ 账本' : '📒 账本',
      'cmd:ledger',
      style: activeSub == 'ledger' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'vault' ? '✅ 囤卡' : '🗄️ 囤卡',
      'cmd:vault',
      style: activeSub == 'vault' ? 'primary' : null,
    ),
    _TelegramButton(
      activeSub == 'bindings' ? '✅ 绑定' : '🔗 绑定',
      'cmd:bindings',
      style: activeSub == 'bindings' ? 'primary' : null,
    ),
  ];

  static List<List<_TelegramButton>> _mainMenuKeyboard({String? cfWebAppUrl}) => [
    const [
      _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'success'),
      _TelegramButton('🛰️ 3D联动', 'cmd:status', style: 'primary'),
    ],
    const [
      _TelegramButton('💬 通信接码', 'cmd:tunnel', style: 'primary'),
      _TelegramButton('🛡️ 金库保号', 'cmd:keepalive', style: 'primary'),
    ],
    const [
      _TelegramButton('🛡️ 流量卫士', 'cmd:guard'),
      _TelegramButton('🌐 代理联动', 'cmd:proxy'),
      _TelegramButton('📍 虚拟定位', 'cmd:location'),
    ],
    const [
      _TelegramButton('📩 最近收码', 'cmd:sms_recent'),
      _TelegramButton('📶 VoWiFi', 'cmd:vowifi'),
      _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
    ],
    const [
      _TelegramButton('📒 保号账本', 'cmd:ledger'),
      _TelegramButton('🗄️ 囤卡金库', 'cmd:vault'),
      _TelegramButton('🔗 绑定台账', 'cmd:bindings'),
    ],
    [
      const _TelegramButton('🏠 切回主卡', 'cmd:back'),
      const _TelegramButton('⭐ 设为主卡', 'cmd:default'),
      if (cfWebAppUrl != null)
        _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl, style: 'success')
      else
        const _TelegramButton('📥 远程写卡', 'cmd:download'),
    ],
  ];

  /// Authoritative ISO-3166 resolver: prioritizes ITU `89...` ICCID prefix
  /// before carrier/alias keywords (so Estonia `89372...` "乌龟" resolves
  /// accurately to `EE` -> `🇪🇪`).
  static String _isoForProfile(String alias, String iccid) {
    final id = iccid.trim();
    final physMatch = RegExp(
      r'^PHYS_SLOT_\d+_(\d{3})(\d{2,3})(?:_|$)',
      caseSensitive: false,
    ).firstMatch(id);
    if (physMatch != null) {
      final physMcc = physMatch.group(1);
      final physMnc = physMatch.group(2);
      if (physMcc != null && physMcc != '000') {
        final mapped = MccMapper.mccToCountryCode(physMcc, mnc: physMnc);
        if (mapped.length == 2 && mapped != 'UN' && mapped != 'GL') {
          return mapped;
        }
      }
    }
    if (id.startsWith('89852')) return 'HK';
    if (id.startsWith('89853')) return 'MO';
    if (id.startsWith('89886')) return 'TW';
    if (id.startsWith('89372')) return 'EE';
    if (id.startsWith('89995')) return 'GE';
    if (id.startsWith('89351')) return 'PT';
    if (id.startsWith('89353')) return 'IE';
    if (id.startsWith('89358')) return 'FI';
    if (id.startsWith('89971')) return 'AE';
    if (id.startsWith('8944')) return 'GB';
    if (id.startsWith('8965')) return 'SG';
    if (id.startsWith('8948')) return 'PL';
    if (id.startsWith('8949')) return 'DE';
    if (id.startsWith('8981')) return 'JP';
    if (id.startsWith('8982')) return 'KR';
    if (id.startsWith('8963')) return 'PH';
    if (id.startsWith('8986')) return 'CN';
    if (id.startsWith('8966')) return 'TH';
    if (id.startsWith('8960')) return 'MY';
    if (id.startsWith('8984')) return 'VN';
    if (id.startsWith('8962')) return 'ID';
    if (id.startsWith('8961')) return 'AU';
    if (id.startsWith('8964')) return 'NZ';
    if (id.startsWith('8933')) return 'FR';
    if (id.startsWith('8931')) return 'NL';
    if (id.startsWith('8934')) return 'ES';
    if (id.startsWith('8939')) return 'IT';
    if (id.startsWith('8941')) return 'CH';
    if (id.startsWith('8943')) return 'AT';
    if (id.startsWith('8901')) return 'US';
    if (id.startsWith('89882') || id.startsWith('89883')) return 'GLB';

    final a = alias.trim().toLowerCase();
    if (RegExp(r'elisa|estonia|爱沙尼亚|乌龟|\+372\b').hasMatch(a)) {
      return 'EE';
    }
    if (RegExp(r'voxi|giffgaff|vodafone|three|英国|英卡|\+44\b|(?<![a-z])(?:uk|gb|ee)(?![a-z])').hasMatch(a)) {
      return 'GB';
    }
    if (RegExp(r'club\s*sim|csl|哈哈|香港|港卡|\+852\b|(?<![a-z])hk(?![a-z])').hasMatch(a)) {
      return 'HK';
    }
    if (RegExp(r'dito|globe|smart|菲律宾|\+63\b|(?<![a-z])ph(?![a-z])').hasMatch(a)) {
      return 'PH';
    }
    if (RegExp(r'^geo|magti|silknet|格鲁吉亚|\+995\b').hasMatch(a)) {
      return 'GE';
    }
    if (RegExp(r'^de\d|telekom|congstar|德国|德卡|\+49\b|(?<![a-z])de(?![a-z])').hasMatch(a)) {
      return 'DE';
    }
    if (RegExp(r'singtel|eskimo|新加坡|\+65\b|(?<![a-z])sg(?![a-z])').hasMatch(a)) {
      return 'SG';
    }
    if (RegExp(r'docomo|softbank|povo|rakuten|日本|日卡|\+81\b|(?<![a-z])jp(?![a-z])').hasMatch(a)) {
      return 'JP';
    }
    if (RegExp(r't-mobile|verizon|at&t|saily|tello|ultra|google\s*voice|谷歌\s*voice|美国|美卡|\+1(?![0-9])|(?<![a-z])(us|usa)(?![a-z])').hasMatch(a)) {
      return 'US';
    }
    if (RegExp(r'skinny|spark|one\s*nz|2degrees|新西兰|\+64\b|(?<![a-z])nz(?![a-z])').hasMatch(a)) {
      return 'NZ';
    }
    if (RegExp(r'中华|中華|台湾|台卡|\+886\b|(?<![a-z])tw(?![a-z])').hasMatch(a)) {
      return 'TW';
    }
    if (RegExp(r'联通|移动|电信|中国|\+86\b|(?<![a-z])cn(?![a-z])').hasMatch(a)) {
      return 'CN';
    }
    if (a.contains('estk') || a.contains('orange') || a.contains('play')) {
      return 'PL';
    }
    return 'GLB';
  }

  /// Full-color Telegram vector flag resolver mapped from ISO-3166 code.
  static String _flagForIso(String iso) {
    switch (iso.toUpperCase()) {
      case 'HK':
        return '🇭🇰';
      case 'MO':
        return '🇲🇴';
      case 'TW':
        return '🇹🇼';
      case 'EE':
        return '🇪🇪';
      case 'GE':
        return '🇬🇪';
      case 'PT':
        return '🇵🇹';
      case 'IE':
        return '🇮🇪';
      case 'FI':
        return '🇫🇮';
      case 'AE':
        return '🇦🇪';
      case 'GB':
        return '🇬🇧';
      case 'SG':
        return '🇸🇬';
      case 'PL':
        return '🇵🇱';
      case 'DE':
        return '🇩🇪';
      case 'JP':
        return '🇯🇵';
      case 'KR':
        return '🇰🇷';
      case 'PH':
        return '🇵🇭';
      case 'CN':
        return '🇨🇳';
      case 'TH':
        return '🇹🇭';
      case 'MY':
        return '🇲🇾';
      case 'VN':
        return '🇻🇳';
      case 'ID':
        return '🇮🇩';
      case 'AU':
        return '🇦🇺';
      case 'NZ':
        return '🇳🇿';
      case 'FR':
        return '🇫🇷';
      case 'NL':
        return '🇳🇱';
      case 'ES':
        return '🇪🇸';
      case 'IT':
        return '🇮🇹';
      case 'CH':
        return '🇨🇭';
      case 'AT':
        return '🇦🇹';
      case 'US':
        return '🇺🇸';
      default:
        return '🌐';
    }
  }

  static String _flagForProfile(String alias, String iccid) =>
      _flagForIso(_isoForProfile(alias, iccid));

  static String _flagForProxyNode(String nodeName) {
    final lower = nodeName.trim().toLowerCase();
    if (RegExp(r'direct|直连|本地').hasMatch(lower)) return '⚡';
    if (RegExp(r'reject|block|拦截|拒绝').hasMatch(lower)) return '🛑';
    if (RegExp(r'auto|url-?test|fallback|自动|智选|均衡|最优').hasMatch(lower)) {
      return '🤖';
    }
    if (RegExp(r'香港|港|hong\s*kong|(?<![a-z])hk(?![a-z])').hasMatch(lower)) {
      return '🇭🇰';
    }
    if (RegExp(r'台湾|台|台北|新北|taiwan|(?<![a-z])tw(?![a-z])').hasMatch(lower)) {
      return '🇹🇼';
    }
    if (RegExp(r'新加坡|狮城|singapore|(?<![a-z])sg(?![a-z])').hasMatch(lower)) {
      return '🇸🇬';
    }
    if (RegExp(r'日本|东京|大阪|japan|tokyo|osaka|(?<![a-z])jp(?![a-z])').hasMatch(lower)) {
      return '🇯🇵';
    }
    if (RegExp(r'韩国|首尔|korea|seoul|(?<![a-z])kr(?![a-z])').hasMatch(lower)) {
      return '🇰🇷';
    }
    if (RegExp(r'美国|纽约|洛杉矶|圣何塞|西雅图|硅谷|芝加哥|达拉斯|united\s*states|america|(?<![a-z])(us|usa|lax|sjc|nyc)(?![a-z])').hasMatch(lower)) {
      return '🇺🇸';
    }
    if (RegExp(r'英国|伦敦|united\s*kingdom|london|(?<![a-z])(uk|gb)(?![a-z])').hasMatch(lower)) {
      return '🇬🇧';
    }
    if (RegExp(r'德国|法兰克福|germany|frankfurt|(?<![a-z])(de|fra)(?![a-z])').hasMatch(lower)) {
      return '🇩🇪';
    }
    if (RegExp(r'法国|巴黎|france|paris|(?<![a-z])fr(?![a-z])').hasMatch(lower)) {
      return '🇫🇷';
    }
    if (RegExp(r'荷兰|阿姆斯特丹|netherlands|amsterdam|(?<![a-z])nl(?![a-z])').hasMatch(lower)) {
      return '🇳🇱';
    }
    if (RegExp(r'爱沙尼亚|塔林|estonia|(?<![a-z])ee(?![a-z])').hasMatch(lower)) {
      return '🇪🇪';
    }
    if (RegExp(r'波兰|华沙|poland|(?<![a-z])pl(?![a-z])').hasMatch(lower)) {
      return '🇵🇱';
    }
    if (RegExp(r'澳洲|澳大利亚|悉尼|墨尔本|australia|sydney|(?<![a-z])au(?![a-z])').hasMatch(lower)) {
      return '🇦🇺';
    }
    if (RegExp(r'新西兰|奥克兰|new\s*zealand|auckland|(?<![a-z])(nz|akl)(?![a-z])').hasMatch(lower)) {
      return '🇳🇿';
    }
    if (RegExp(r'菲律宾|马尼拉|philippines|manila|(?<![a-z])(ph|mnl)(?![a-z])').hasMatch(lower)) {
      return '🇵🇭';
    }
    return _flagForProfile(nodeName, '');
  }

  static String _iconForBoundService(String serviceName) {
    final lower = serviceName.trim().toLowerCase();
    if (RegExp(r'bank|wise|revolut|hsbc|ocbc|za|paypal|stripe|pay|银行|汇丰|招商|中银|支付宝|微信支付|券商').hasMatch(lower)) {
      return '🏦';
    }
    if (RegExp(r'openai|chatgpt|claude|gemini|anthropic|cursor|grok|perplexity|ai').hasMatch(lower)) {
      return '🤖';
    }
    if (RegExp(r'telegram|tg|whatsapp|wechat|微信|line|signal|discord|twitter|(?<![a-z])x(?![a-z])|tiktok|instagram').hasMatch(lower)) {
      return '💬';
    }
    if (RegExp(r'google|gmail|apple|icloud|microsoft|github|cloudflare|aws|azure|oracle').hasMatch(lower)) {
      return '☁️';
    }
    return '🔐';
  }

  static String _shortChipCode(RemoteReaderEntry chip) {
    final parts = chip.id.split(':');
    final tail = parts.isNotEmpty ? parts.last.trim().toUpperCase() : '';
    if (tail == 'SE0' || tail == 'SE1') return tail;
    return _clipDisplay(chip.name, maxUnits: 4);
  }

  static String _formatSignalBadge(int? dbm) {
    if (dbm == null) return '⚪ <code>— dBm</code>';
    if (dbm >= -75) return '🟢 <code>▂▄▆▇ $dbm dBm</code> <i>(极佳)</i>';
    if (dbm >= -90) return '🟢 <code>▂▄▆_ $dbm dBm</code> <i>(良好)</i>';
    if (dbm >= -102) return '🟡 <code>▂▄__ $dbm dBm</code> <i>(一般)</i>';
    return '🔴 <code>▂___ $dbm dBm</code> <i>(偏弱)</i>';
  }

  static int _buttonDisplayUnits(String label) {
    var u = 0;
    for (final cp in label.runes) {
      u += (cp >= 0x2300 || (cp >= 0x1100 && cp <= 0x11FF)) ? 2 : 1;
    }
    return u;
  }

  static String _shortAlias(String raw, {int maxLen = 24}) {
    final chars = raw.trim().characters;
    if (chars.length <= maxLen) return chars.toString();
    return '${chars.take(max(1, maxLen - 1))}…';
  }

  static String _clipDisplay(String raw, {required int maxUnits}) {
    final trimmed = raw.trim();
    if (_buttonDisplayUnits(trimmed) <= maxUnits) return trimmed;
    final buf = StringBuffer();
    var used = 0;
    final budget = max(1, maxUnits - 1);
    for (final cluster in trimmed.characters) {
      final w = _buttonDisplayUnits(cluster);
      if (used + w > budget && buf.isNotEmpty) break;
      if (used + w > maxUnits && buf.isEmpty) {
        return '…';
      }
      buf.write(cluster);
      used += w;
    }
    return '${buf.toString()}…';
  }

  static String _buttonWithClippedLabel(
    String prefix,
    String raw, {
    required int totalMaxUnits,
  }) {
    final remain = max(2, totalMaxUnits - _buttonDisplayUnits(prefix));
    return '$prefix${_clipDisplay(raw, maxUnits: remain)}';
  }

  static String _formatNvramUnicodeBar(int freeBytes, {int segments = 8}) {
    const referenceTotalBytes = 512 * 1024;
    final denom = max(referenceTotalBytes, freeBytes);
    final filled = freeBytes <= 0
        ? 0
        : ((freeBytes / denom) * segments).round().clamp(1, segments);
    return '${'▰' * filled}${'▱' * (segments - filled)}';
  }

  static String _formatPercentUnicodeBar(int percent, {int segments = 8}) {
    final clamped = percent.clamp(0, 100);
    final filled = clamped <= 0
        ? 0
        : ((clamped / 100.0) * segments).round().clamp(1, segments);
    return '${'▰' * filled}${'▱' * (segments - filled)}';
  }

  String _format3dLinkageTriad({required bool hasActiveCard}) {
    final sub = _selectMatchingSubscription(
      _networkStatus?.subscriptions ?? const [],
    );
    final basebandOk =
        (sub != null &&
            sub.voiceRegistrationState == VoiceRegistrationState.inService &&
            !_isPlaceholderCarrier(sub.carrierName)) ||
        (hasActiveCard && _session?.state != 'waiting_for_service');
    final proxyOk = AppSettings().proxyLinkageEnabled;
    final locOk =
        _lastMockLocation != null || AppSettings().mockLocationLinkageEnabled;
    return '<code>${basebandOk ? '🟢' : '⚪'} 基带</code>  '
        '<code>${proxyOk ? '🟢' : '⚪'} 代理</code>  '
        '<code>${locOk ? '🟢' : '⚪'} 定位</code>';
  }

  static String _formatSplitOtpPreview(String rawOtp) =>
      formatSplitOtpPreview(rawOtp);

  static String? _extractOtpFromSmsBody(String body) => extractOtpCode(body);

  Future<String?> _resolveCfMiniAppUrl([SmsRelayConfiguration? preloaded]) async {
    try {
      final cfg = preloaded ?? await _smsRelay.loadConfiguration();
      final candidate = (cfg.cfEndpoint?.trim().isNotEmpty == true)
          ? cfg.cfEndpoint!.trim()
          : (cfg.mode == SmsRelayMode.cfWorker ? cfg.endpoint?.trim() : null);
      if (candidate == null || candidate.isEmpty) return null;
      final cleanCandidate = candidate.split('#').first.split('?').first.trim();
      final uri = Uri.tryParse(cleanCandidate);
      if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
        return null;
      }
      var basePath = uri.path.replaceAll(RegExp(r'/+$'), '');
      basePath = basePath.replaceFirst(
        RegExp(r'/api(?:/(?:push|heartbeat|poll|stream|health))?$', caseSensitive: false),
        '',
      );
      final cleanPath = basePath.isEmpty ? '/roampilot' : basePath;
      final channel = cfg.cfChannelId?.trim();
      final query = (channel != null && channel.isNotEmpty)
          ? '?channel=${Uri.encodeQueryComponent(channel)}'
          : '';
      return '${uri.scheme}://${uri.authority}$cleanPath$query';
    } catch (_) {
      return null;
    }
  }

  Future<_TelegramReply> _buildSingleCardPanelReply(String rawSlot) async {
    final slot = int.tryParse(rawSlot.trim());
    final rawProfiles = await _profiles.listProfiles();
    if (slot == null || slot < 1 || slot > rawProfiles.length) {
      return await _buildListReply(prefixHeader: '⚠️ 未找到对应卡位，已刷新卡片矩阵：');
    }
    final target = rawProfiles[slot - 1];
    final savedDefault = await _loadDefault();
    final rules = await _loadKeepAliveRules();
    final isDefault = savedDefault != null && savedDefault.iccid == target.iccid;
    final kaRule = rules
        .where((r) => _normalizeKeepAliveIccid(r.iccid) == _normalizeKeepAliveIccid(target.iccid))
        .firstOrNull;
    ProfileLedgerEntry? ledger;
    List<BoundServiceEntry> boundServices = const [];
    try {
      ledger = await CardLedgerService().getLedger(target.iccid);
      boundServices = await CardLedgerService().listBindingsForIccid(target.iccid);
    } catch (_) {}
    final settings = AppSettings();
    final boundProxy = settings.proxyNodeForIccid(target.iccid);
    final boundLoc = settings.mockLocationCustomRules[target.iccid]?.trim();

    final iso = _isoForProfile(target.alias, target.iccid);
    final flag = _flagForIso(iso);
    final safeName = _escapeHtml(_clipDisplay(target.alias, maxUnits: 20));
    final safeMaskedIccid = _escapeHtml(_maskIccid(target.iccid));
    final kaSummary = kaRule != null
        ? '<code>🟢 每 ${kaRule.intervalDays} 天</code> · 下次 <code>${DateTime.fromMillisecondsSinceEpoch(kaRule.nextRunEpochMillis).toIso8601String().substring(0, 10)}</code>'
        : '⚪ <i>未开启自动切卡保号</i>';
    final text = StringBuffer()
      ..writeln('💠 <b>SimPilot · 单卡精细管理面板</b>  <code>#$slot $flag</code>')
      ..writeln('<blockquote>')
      ..writeln('💳 <b>卡片名称：</b>$flag <b>【$safeName】</b>')
      ..writeln('🔢 <b>ICCID：</b><code>$safeMaskedIccid</code>')
      ..writeln('📡 <b>驻网状态：</b>${target.enabled ? '<code>🟢 当前驻网激活中</code>' : '<code>⚪ 待机未激活</code>'}')
      ..writeln('🏠 <b>主卡属性：</b>${isDefault ? '<code>★ 已设为默认回滚主卡</code>' : '⚪ <i>普通从卡</i>'}')
      ..writeln('</blockquote>')
      ..writeln('<blockquote>')
      ..writeln('⏱️ <b>自动保号：</b>$kaSummary');
    if (ledger != null) {
      final hasPhone = ledger.phoneNumber?.trim().isNotEmpty ?? false;
      if (hasPhone) {
        text.writeln(
          '📱 <b>卡片号码：</b><code>${_escapeHtml(_clipDisplay(ledger.phoneNumber!.trim(), maxUnits: 22))}</code>',
        );
      }
      final balLine = ledger.balance != null
          ? '余额 <code>${_escapeHtml(ledger.currency)} ${ledger.balance!.toStringAsFixed(2)}</code> · '
          : '';
      final days = ledger.daysUntilExpiry();
      final expLine = days == null
          ? '<i>未设到期日</i>'
          : (days < 0 ? '<code>🔴 逾期 ${-days}d</code>' : (days <= 7 ? '<code>🟡 余 ${days}d</code>' : '<code>🟢 余 ${days}d</code>'));
      text.writeln('📒 <b>保号账本：</b>$balLine$expLine');
    }
    if (boundServices.isNotEmpty) {
      final names = boundServices
          .take(3)
          .map(
            (b) =>
                '<code>${_iconForBoundService(b.serviceName)} ${_escapeHtml(_clipDisplay(b.serviceName, maxUnits: 10))}</code>',
          )
          .join(' ');
      final more = boundServices.length > 3 ? ' <i>等 ${boundServices.length} 项</i>' : '';
      text.writeln('🔗 <b>绑定服务：</b>$names$more');
    }
    final hasProxy = boundProxy != null && boundProxy.trim().isNotEmpty;
    final hasLoc = boundLoc != null && boundLoc.isNotEmpty;
    if (hasProxy && hasLoc) {
      text.writeln(
        '🌐 <b>专属代理：</b><code>${_flagForProxyNode(boundProxy)} ${_escapeHtml(_clipDisplay(boundProxy, maxUnits: 20))}</code>',
      );
      text.writeln(
        '📍 <b>专属定位：</b><code>${_escapeHtml(_clipDisplay(boundLoc, maxUnits: 22))}</code>',
      );
    } else if (hasProxy || hasLoc) {
      final single = hasProxy
          ? '🌐 <code>${_flagForProxyNode(boundProxy)} ${_escapeHtml(_clipDisplay(boundProxy, maxUnits: 20))}</code>'
          : '📍 <code>${_escapeHtml(_clipDisplay(boundLoc!, maxUnits: 22))}</code>';
      text.writeln('🛰️ <b>专属联动：</b>$single');
    }
    text.write('</blockquote>');

    final rows = <List<_TelegramButton>>[
      if (target.iccid.isNotEmpty)
        [
          _TelegramButton.copy(
            '📋 复制ICCID (··${_suffix(target.iccid)})',
            target.iccid,
            style: 'primary',
          ),
        ],
      if (target.enabled) ...[
        [
          _TelegramButton(
            isDefault ? '✅ 默认主卡' : '⭐ 设为主卡',
            'cmd:default',
            style: isDefault ? 'success' : 'primary',
          ),
          const _TelegramButton('📡 重搜基站', 'cmd:kick'),
        ],
        [
          _TelegramButton(
            kaRule != null ? '✅ 保号·${kaRule.intervalDays}d' : '⏱️ 保号周期',
            'ka_panel:$slot',
            style: kaRule != null ? 'success' : null,
          ),
          _TelegramButton('✏️ 修改备注', 'ren_hint:$slot'),
        ],
      ] else ...[
        [
          _TelegramButton('⚡ 5分临时接码', 'use_temp:$slot', style: 'success'),
          _TelegramButton('📌 持久切卡', 'use:$slot', style: 'primary'),
        ],
        [
          _TelegramButton(
            kaRule != null ? '✅ 保号·${kaRule.intervalDays}d' : '⏱️ 保号周期',
            'ka_panel:$slot',
            style: kaRule != null ? 'success' : null,
          ),
          _TelegramButton('✏️ 修改备注', 'ren_hint:$slot'),
        ],
      ],
      const [
        _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list'),
        _TelegramButton('🛰️ 基带态势', 'cmd:status'),
      ],
      _primaryNavRow('cards'),
    ];
    return _TelegramReply(text.toString(), keyboard: rows);
  }

  Future<_TelegramReply> _buildListReply({String? prefixHeader}) async {
    final rawProfiles = await _profiles.listProfiles();
    final profiles = rawProfiles.map(_profileJson).toList(growable: false);
    final savedDefault = await _loadDefault();
    final rules = await _loadKeepAliveRules();
    RemoteCardResourceInfo cardInfo = const RemoteCardResourceInfo();
    try {
      cardInfo = await _profiles.getCardResourceInfo();
    } catch (_) {}
    RemoteReaderEntry? activeEstkChip;
    RemoteReaderEntry? otherEstkChip;
    try {
      final readers = await _profiles.listReaders();
      final estkEntries = readers
          .where((r) => r.id.toLowerCase().startsWith('estk:'))
          .toList();
      if (estkEntries.length >= 2) {
        activeEstkChip = estkEntries.where((r) => r.selected).firstOrNull;
        otherEstkChip = estkEntries.where((r) => !r.selected).firstOrNull;
      }
    } catch (_) {}
    if (profiles.isEmpty) {
      final emptyKeyboard = <List<_TelegramButton>>[
        if (otherEstkChip != null)
          [
            _TelegramButton(
              '🔀 切至 ${_shortChipCode(otherEstkChip)}',
              'reader:${otherEstkChip.id}',
              style: 'primary',
            ),
          ],
        const [
          _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
          _TelegramButton('📥 远程写卡', 'cmd:download'),
        ],
        _primaryNavRow('cards'),
      ];
      return _TelegramReply(
        '${prefixHeader != null ? "$prefixHeader\n\n" : ""}'
        '💠 <b>SimPilot · 卡片矩阵</b>  <code>0 张</code>\n'
        '<blockquote>⚪ 当前通道未检测到已安装的 eSIM Profile。\n<i>可切换物理卡槽 / 副芯片，或直接发送二维码图片与</i> <code>LPA:1\$...</code> <i>激活码写入卡片。</i></blockquote>',
        keyboard: emptyKeyboard,
      );
    }

    final activeEntry = rawProfiles.where((p) => p.enabled).firstOrNull;
    final triad = _format3dLinkageTriad(hasActiveCard: activeEntry != null);
    final cfWebAppUrl = await _resolveCfMiniAppUrl();
    final headerPills = activeEstkChip != null
        ? '<code>${profiles.length} 张</code> <code>${_escapeHtml(activeEstkChip.id.split(':').last.toUpperCase())}</code>'
        : '<code>${profiles.length} 张</code>';

    String defaultDisplayAlias = savedDefault?.alias ?? '';
    String defaultFlag = '🏠';
    String defaultChipHint = '';
    final bool activeIsDefault =
        activeEntry != null &&
        savedDefault != null &&
        activeEntry.iccid == savedDefault.iccid;
    if (savedDefault != null) {
      final matchedDefault =
          rawProfiles.where((p) => p.iccid == savedDefault.iccid).firstOrNull;
      defaultDisplayAlias = matchedDefault?.alias ?? savedDefault.alias;
      defaultFlag = _flagForProfile(
        defaultDisplayAlias,
        matchedDefault?.iccid ?? savedDefault.iccid,
      );
      final resolvedChipSelector =
          savedDefault.chipSelector ?? (matchedDefault != null ? activeEstkChip?.id : null);
      if (matchedDefault != null &&
          (matchedDefault.alias != savedDefault.alias ||
              resolvedChipSelector != savedDefault.chipSelector)) {
        await _saveDefault(
          _RemoteDefault(
            iccid: savedDefault.iccid,
            alias: matchedDefault.alias,
            readerId: savedDefault.readerId,
            chipSelector: resolvedChipSelector,
          ),
        );
      }
      defaultChipHint = matchedDefault != null
          ? ''
          : ' <i>(${_escapeHtml(_chipDisplayLabel(savedDefault.chipSelector))})</i>';
    }

    final ledgerByIccid = <String, ProfileLedgerEntry>{};
    final boundCountByIccid = <String, int>{};
    try {
      final ledgers = await CardLedgerService().listLedgers();
      for (final l in ledgers) {
        ledgerByIccid[_normalizeKeepAliveIccid(l.iccid)] = l;
      }
      final allBindings = await CardLedgerService().listAllBindings();
      for (final b in allBindings) {
        final k = _normalizeKeepAliveIccid(b.iccid);
        boundCountByIccid[k] = (boundCountByIccid[k] ?? 0) + 1;
      }
    } catch (_) {}

    final buffer = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      buffer.writeln(prefixHeader);
      buffer.writeln();
    }
    buffer.writeln('💠 <b>SimPilot · 卡片矩阵</b>  $headerPills');
    buffer.writeln('<blockquote>');
    if (activeEntry != null) {
      final activeIdx = rawProfiles.indexOf(activeEntry) + 1;
      final activeSlotStr = activeIdx.toString().padLeft(2, '0');
      final activeFlag = _flagForProfile(activeEntry.alias, activeEntry.iccid);
      final defaultInlinePill = activeIsDefault ? ' <code>★主卡</code>' : '';
      final activeNorm = _normalizeKeepAliveIccid(activeEntry.iccid);
      final activeRule = rules
          .where((r) => _normalizeKeepAliveIccid(r.iccid) == activeNorm)
          .firstOrNull;
      final activeLedgerDays = ledgerByIccid[activeNorm]?.daysUntilExpiry();
      final activeKaPill = activeLedgerDays != null && activeLedgerDays <= 7
          ? (activeLedgerDays < 0
                ? ' <code>🔴逾期${-activeLedgerDays}d</code>'
                : ' <code>⚠️剩${activeLedgerDays}d</code>')
          : (activeRule != null ? ' <code>🛡️${activeRule.intervalDays}d</code>' : '');
      final clippedActiveAlias = _clipDisplay(activeEntry.alias, maxUnits: 20);
      buffer.writeln(
        '🟢 <b>驻网主卡：</b>$activeFlag <b>【${_escapeHtml(clippedActiveAlias)}】</b> <code>#$activeSlotStr</code> <code>··${_escapeHtml(_suffix(activeEntry.iccid))}</code>$defaultInlinePill$activeKaPill',
      );
    } else {
      buffer.writeln('⚪ <b>驻网主卡：</b><i>当前芯片暂无启用卡片</i>');
    }
    if (savedDefault != null && !activeIsDefault) {
      buffer.writeln(
        '🏠 <b>回滚主卡：</b>$defaultFlag <b>${_escapeHtml(_clipDisplay(defaultDisplayAlias, maxUnits: 18))}</b>$defaultChipHint',
      );
      if (_session != null && _session!.deadlineEpochMillis > 0) {
        final remSec = max(
          0,
          (_session!.deadlineEpochMillis - DateTime.now().millisecondsSinceEpoch) ~/ 1000,
        );
        if (remSec > 0) {
          final remMin = remSec ~/ 60;
          final remLeft = remSec % 60;
          final remText = remMin > 0
              ? '${remMin}m${remLeft.toString().padLeft(2, '0')}s'
              : '${remLeft}s';
          buffer.writeln(
            '⏱️ <b>接码倒计时：</b><code>余 $remText 自动回主卡</code>',
          );
        }
      }
    }
    buffer.writeln('🛰️ <b>三维链路：</b>$triad');
    if (_profiles.selectedReaderId != null) {
      final chipSuffix =
          activeEstkChip != null ? ' · ${activeEstkChip.name}' : '';
      buffer.writeln(
        '💳 <b>当前通道：</b><code>${_escapeHtml('${_profiles.selectedReaderId}$chipSuffix')}</code>',
      );
    }
    if (cardInfo.freeNonVolatileMemoryBytes != null) {
      final freeBytes = cardInfo.freeNonVolatileMemoryBytes!;
      final kb = (freeBytes / 1024.0).toStringAsFixed(1);
      final bar = _formatNvramUnicodeBar(freeBytes);
      final pct = ((freeBytes / max(512 * 1024, freeBytes)) * 100)
          .round()
          .clamp(1, 100);
      final estCards = (freeBytes / (145 * 1024)).floor();
      final estText = estCards >= 1 ? ' <code>≈$estCards张</code>' : '';
      final memIcon = freeBytes < 90 * 1024 ? '⚠️' : '💾';
      buffer.writeln(
        '$memIcon <b>芯片闪存：</b><code>$bar $pct%</code> <b>$kb KB</b>$estText',
      );
    }
    buffer.writeln(
      _telegramListTempMode
          ? '⚡ <b>点卡模式：</b><code>✅ 5分临时接码</code> <i>(到期回主卡)</i>'
          : '📌 <b>点卡模式：</b><code>✅ 持久切卡</code> <i>(长驻不回滚)</i>',
    );
    buffer.writeln('</blockquote>');

    const maxButtonProfiles = 40;
    final standbyCount = rawProfiles.where((p) => !p.enabled).length;
    final useTwoColCards = rawProfiles.length <= 12;
    if (standbyCount > 0) {
      buffer.writeln('━━ <b>待机卡池 ($standbyCount 张 · 点下方按钮秒切)</b> ━━');
    }
    _TelegramButton? activeHeroButton;
    final standbyButtons = <_TelegramButton>[];
    for (var i = 0; i < profiles.length; i++) {
      final p = profiles[i];
      final raw = rawProfiles[i];
      final active = p['enabled'] == true;
      final alias = '${p['alias'] ?? ''}';
      final suffix = '${p['iccidSuffix'] ?? ''}';
      final flag = _flagForProfile(alias, raw.iccid);
      final normIccid = _normalizeKeepAliveIccid(raw.iccid);
      final isDefault =
          savedDefault != null && raw.iccid == savedDefault.iccid;
      final kaRule = rules
          .where((r) => _normalizeKeepAliveIccid(r.iccid) == normIccid)
          .firstOrNull;
      final ledgerDays = ledgerByIccid[normIccid]?.daysUntilExpiry();
      final boundCnt = boundCountByIccid[normIccid] ?? 0;
      final defBadge = isDefault ? ' <code>★主卡</code>' : '';
      final boundBadge = boundCnt > 0 ? ' <code>🔗$boundCnt项</code>' : '';
      final kaBadge = ledgerDays != null && ledgerDays <= 7
          ? (ledgerDays < 0
                ? ' <code>🔴逾期${-ledgerDays}d</code>'
                : ' <code>⚠️剩${ledgerDays}d</code>')
          : (kaRule != null ? ' <code>${kaRule.intervalDays}d</code>' : '');
      final idxLabel = (i + 1).toString().padLeft(2, '0');
      if (!active) {
        final safeRowAlias = _escapeHtml(_clipDisplay(alias, maxUnits: 20));
        buffer.writeln(
          '<code>$idxLabel</code> $flag <b>$safeRowAlias</b>  <code>··${_escapeHtml(suffix)}</code>$defBadge$boundBadge$kaBadge',
        );
      }

      if (i < maxButtonProfiles) {
        if (active) {
          activeHeroButton = _TelegramButton(
            '🟢 #${i + 1} $flag ${_clipDisplay(alias, maxUnits: 10)} · 驻网中 ▸ 管理',
            'card_panel:${i + 1}',
            style: 'success',
          );
        } else {
          final prefix = _telegramListTempMode
              ? (useTwoColCards ? '$flag #${i + 1} ' : '#${i + 1} ')
              : '📌 #${i + 1} ';
          final btnLabel = _buttonWithClippedLabel(
            prefix,
            alias,
            totalMaxUnits: useTwoColCards ? 14 : 11,
          );
          standbyButtons.add(
            _TelegramButton(
              btnLabel,
              _telegramListTempMode ? 'use_temp:${i + 1}' : 'use:${i + 1}',
            ),
          );
        }
      }
    }
    if (profiles.length > maxButtonProfiles) {
      buffer.writeln(
        '\n⚠️ 快捷按钮仅展示前 $maxButtonProfiles 个卡位，更多请发 <code>/use 序号</code>。',
      );
    }

    buffer.writeln('\n<blockquote expandable>🆔 <b>芯片 EID 与远程写卡指引</b>');
    if (cardInfo.eid != null && cardInfo.eid!.isNotEmpty) {
      buffer.writeln('<code>${_escapeHtml(cardInfo.eid!)}</code>');
    }
    buffer
      ..writeln('💡 <i>点绿键管理驻网卡 · 直发二维码或 LPA 码秒写卡</i>')
      ..writeln('📷 <b>扫码写卡：</b>直发 eSIM 二维码图片，离线解码写入')
      ..writeln('🔑 <b>激活码写卡：</b>直接粘贴发送 <code>LPA:1\$smdp\$匹配码</code>')
      ..write('🛡️ <b>防误删保护：</b>需手动发 <code>/delete 序号</code> 二步确认</blockquote>');

    final rows = <List<_TelegramButton>>[
      [
        _TelegramButton(
          _telegramListTempMode ? '✅ ⚡ 5分临时接码' : '⚡ 5分临时接码',
          'list_mode:temp',
          style: _telegramListTempMode ? 'primary' : null,
        ),
        _TelegramButton(
          !_telegramListTempMode ? '✅ 📌 持久切卡' : '📌 持久切卡',
          'list_mode:perm',
          style: !_telegramListTempMode ? 'primary' : null,
        ),
      ],
      if (activeHeroButton != null) [activeHeroButton],
    ];
    final cardCols = useTwoColCards ? 2 : 3;
    for (var k = 0; k < standbyButtons.length; k += cardCols) {
      rows.add(
        standbyButtons.sublist(k, min(k + cardCols, standbyButtons.length)),
      );
    }

    rows.add([
      if (otherEstkChip != null)
        _TelegramButton(
          '🔀 切至 ${_shortChipCode(otherEstkChip)}',
          'reader:${otherEstkChip.id}',
        ),
      const _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
      if (cardInfo.eid != null && cardInfo.eid!.isNotEmpty)
        _TelegramButton.copy('📋 复制EID', cardInfo.eid!),
    ]);

    rows.add([
      const _TelegramButton('🏠 切回主卡', 'cmd:back'),
      const _TelegramButton('⭐ 设为主卡', 'cmd:default'),
      if (cfWebAppUrl != null)
        _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl, style: 'success')
      else
        const _TelegramButton('🔄 刷新矩阵', 'cmd:list'),
    ]);

    rows.add(_primaryNavRow('cards'));
    return _TelegramReply(buffer.toString().trimRight(), keyboard: rows);
  }

  @visibleForTesting
  static String formatTelegramLedgerReply(Map<String, Object?> snapshot) {
    final summary =
        (snapshot['summary'] as Map<String, Object?>?) ?? const {};
    final ledgers =
        (snapshot['ledgers'] as List<Object?>?) ?? const <Object?>[];
    final total = summary['totalCards'] ?? 0;
    final expired = summary['expiredCount'] ?? 0;
    final due7 = summary['expiring7DaysCount'] ?? 0;
    final dormant = summary['dormantVaultCount'] ?? 0;
    final bindings = summary['totalBindings'] ?? 0;
    final buf = StringBuffer()
      ..writeln('📒 <b>SimPilot · 保号账本</b>  <code>$total 张在管</code>')
      ..writeln('<blockquote>')
      ..writeln(
        '💳 <b>在管卡片：</b><code>$total 张</code>  '
        '<code>${(expired is num && expired > 0) ? '🔴' : '⚪'} 逾期 $expired</code>  '
        '<code>${(due7 is num && due7 > 0) ? '🟡' : '🟢'} 7天临期 $due7</code>',
      )
      ..writeln('🗄️ <b>备用囤卡：</b><code>$dormant 张</code> · 🔗 <b>服务绑定：</b><code>$bindings 项</code>');
    final balances = summary['balanceByCurrency'];
    if (balances is Map && balances.isNotEmpty) {
      final balStr = balances.entries
          .map(
            (e) =>
                '<code>${_escapeHtml('${e.key}')} ${(e.value as num).toStringAsFixed(2)}</code>',
          )
          .join('  ');
      buf.writeln('💰 <b>账面总余额：</b>$balStr');
    }
    buf.writeln('</blockquote>');
    if (ledgers.isNotEmpty) {
      buf.writeln('<blockquote>');
      buf.writeln('📅 <b>保号紧迫度排期</b>');
      final sortedLedgers = ledgers.whereType<Map>().toList()
        ..sort((a, b) {
          final da = a['daysUntilExpiry'] as int?;
          final db = b['daysUntilExpiry'] as int?;
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        });
      final list = sortedLedgers.take(8).toList(growable: false);
      for (var i = 0; i < list.length; i++) {
        final raw = list[i];
        final rawIccid = '${raw['iccid'] ?? ''}';
        final labelRaw = (raw['label'] as String?)?.isNotEmpty == true
            ? '${raw['label']}'
            : rawIccid;
        final flag = _flagForProfile(labelRaw, rawIccid);
        final safeLabel = _escapeHtml(_clipDisplay(labelRaw, maxUnits: 16));
        final bal = raw['balance'] is num
            ? ' · <code>${_escapeHtml('${raw['currency'] ?? ''}')} ${(raw['balance'] as num).toStringAsFixed(2)}</code>'
            : '';
        final days = raw['daysUntilExpiry'] as int?;
        final dTag = days == null
            ? '<code>⚪ 未设截止日</code>'
            : (days < 0
                  ? '<code>🔴 已逾期 ${-days}d</code>'
                  : (days <= 7 ? '<code>⚠️ 剩 ${days}d</code>' : '<code>🟢 ${days}d</code>'));
        final idxLabel = (i + 1).toString().padLeft(2, '0');
        buf.writeln('<code>$idxLabel</code> $flag <b>$safeLabel</b>$bal  $dTag');
      }
      buf.writeln('</blockquote>');
    }
    buf.write('💡 <i>在「自动保号」单卡面板点击「今日已保号顺延」，或发送</i> <code>/keepalive done 序号 [YYYY-MM-DD]</code> <i>可同步顺延周期。</i>');
    return buf.toString();
  }

  Future<_TelegramReply> _buildTelegramLedgerReply() async {
    final snap = await buildCardLedgerSnapshot();
    return _TelegramReply(
      formatTelegramLedgerReply(snap),
      keyboard: [
        _vaultSubTabRow('ledger'),
        const [
          _TelegramButton('🔄 刷新账本', 'cmd:ledger', style: 'primary'),
          _TelegramButton('📥 远程下卡说明', 'cmd:download'),
        ],
        _primaryNavRow('vault'),
      ],
    );
  }

  Future<_TelegramReply> _buildVaultReply() async {
    List<DormantEsimEntry> entries = const [];
    try {
      entries = await CardVaultService().listEntries(
        status: DormantEsimEntry.statusDormant,
      );
    } catch (_) {}
    int? freeBytes;
    try {
      freeBytes = (await _profiles.getCardResourceInfo()).freeNonVolatileMemoryBytes;
    } catch (_) {}
    final freeHint = freeBytes != null && freeBytes > 0
        ? ' · 当前余 <code>${(freeBytes / 1024.0).toStringAsFixed(1)} KB</code>'
        : '';
    final buf = StringBuffer()
      ..writeln('🗄️ <b>SimPilot · 囤卡金库</b>  <code>${entries.length} 张待激活</code>')
      ..writeln('<blockquote>')
      ..writeln('📦 <b>待装激活码：</b><code>${entries.length} 张</code>  <code>🔐 AES 托管</code>$freeHint')
      ..writeln('🛡️ <b>凭证防泄露：</b><i>已自动脱敏匹配码</i>')
      ..writeln('</blockquote>');
    if (entries.isEmpty) {
      buf.write('💡 <i>当前囤卡库暂无未安装的 eSIM 激活码；可在 App「金库诊断 → LPA 囤卡保险箱」中加密托管备用激活码。</i>');
    } else {
      buf.writeln('<blockquote>');
      for (var i = 0; i < min(8, entries.length); i++) {
        final item = entries[i];
        final safeName = _escapeHtml(_clipDisplay(item.nickname, maxUnits: 16));
        final flag = _flagForProfile(
          '${item.countryCode ?? ''} ${item.nickname} ${item.carrierName ?? ''}',
          '',
        );
        final carrier = (item.carrierName?.trim().isNotEmpty ?? false)
            ? ' · <i>${_escapeHtml(_clipDisplay(item.carrierName!.trim(), maxUnits: 12))}</i>'
            : '';
        final smdp = _escapeHtml(_shortAlias(item.smdpAddress, maxLen: 22));
        final days = item.daysUntilDeadline();
        final deadlineText = days == null
            ? '<code>🟢 长期有效</code>'
            : (days < 0 ? '<code>🔴 超期 ${-days}d</code>' : (days <= 14 ? '<code>🟡 余 ${days}d</code>' : '<code>🟢 余 ${days}d</code>'));
        final predBytes = item.predictedSizeBytes;
        String sizeText = '';
        if (predBytes != null && predBytes > 0) {
          final kbStr = '~${(predBytes / 1024.0).toStringAsFixed(0)} KB';
          if (freeBytes != null && freeBytes > 0) {
            final pct = ((predBytes / freeBytes) * 100).round().clamp(1, 999);
            final fitTag = predBytes <= freeBytes
                ? '✓ 占$pct%可写'
                : '⚠️ 占$pct%空间紧';
            sizeText = ' <code>$kbStr · $fitTag</code>';
          } else {
            sizeText = ' <code>$kbStr</code>';
          }
        }
        buf.writeln(
          '<code>${(i + 1).toString().padLeft(2, '0')}</code> $flag <b>$safeName</b>$carrier  $deadlineText\n'
          '    🌐 <code>$smdp</code>$sizeText',
        );
      }
      if (entries.length > 8) {
        buf.writeln('<i>…共 ${entries.length} 张未启用囤卡，完整列表请在 App 内查看。</i>');
      }
      buf.write('</blockquote>');
    }
    return _TelegramReply(
      buf.toString(),
      keyboard: [
        _vaultSubTabRow('vault'),
        const [
          _TelegramButton('📥 远程下卡说明', 'cmd:download', style: 'primary'),
          _TelegramButton('🔄 刷新囤卡库', 'cmd:vault'),
        ],
        _primaryNavRow('vault'),
      ],
    );
  }

  Future<_TelegramReply> _buildBindingsReply() async {
    List<BoundServiceEntry> bindings = const [];
    final labelByIccid = <String, String>{};
    try {
      bindings = await CardLedgerService().listAllBindings();
      final ledgers = await CardLedgerService().listLedgers();
      for (final l in ledgers) {
        if (l.displayLabel != null && l.displayLabel!.trim().isNotEmpty) {
          labelByIccid[_normalizeKeepAliveIccid(l.iccid)] = l.displayLabel!.trim();
        }
      }
    } catch (_) {}
    try {
      final profiles = await _profiles.listProfiles();
      for (final p in profiles) {
        labelByIccid.putIfAbsent(_normalizeKeepAliveIccid(p.iccid), () => p.alias);
      }
    } catch (_) {}
    for (final s in PhysicalSimSlotService.instance.slots) {
      if (!s.cardPresent || s.isEuicc) continue;
      if (PhysicalSimSlotService.instance.isKnownEuiccSlot(s.slotIndex)) {
        continue;
      }
      labelByIccid.putIfAbsent(
        _normalizeKeepAliveIccid(s.ledgerKey),
        () => '${s.slotLabel} · ${s.effectiveCarrierTitle}',
      );
    }

    final buf = StringBuffer()
      ..writeln('🔗 <b>SimPilot · 绑定台账</b>  <code>${bindings.length} 项绑定</code>')
      ..writeln('<blockquote>')
      ..writeln('🛡️ <b>已登记关系：</b><code>${bindings.length} 项</code>  <code>🚨 删卡联动核验</code>')
      ..writeln('🔒 <b>防误删拦截：</b><i>执行</i> <code>/delete</code> <i>前自动校验此台账并高亮告警</i>')
      ..writeln('</blockquote>');
    if (bindings.isEmpty) {
      buf.write('💡 <i>当前暂无已登记的服务绑定记录；可在 App「金库诊断 → 服务绑定台账」中登记银行、社交及 AI 账号。</i>');
    } else {
      buf.writeln('<blockquote>');
      for (var i = 0; i < min(12, bindings.length); i++) {
        final b = bindings[i];
        final cardLabel =
            labelByIccid[_normalizeKeepAliveIccid(b.iccid)] ?? _maskIccid(b.iccid);
        final flag = _flagForProfile(cardLabel, b.iccid);
        final svcIcon = _iconForBoundService(b.serviceName);
        final safeSvc = _escapeHtml(_clipDisplay(b.serviceName, maxUnits: 12));
        final safeCard = _escapeHtml(_clipDisplay(cardLabel, maxUnits: 14));
        final hasHint = b.accountHint?.trim().isNotEmpty ?? false;
        final hasPhone = b.phoneNumber?.trim().isNotEmpty ?? false;
        final hint = hasHint
            ? ' <code>${_escapeHtml(_clipDisplay(b.accountHint!.trim(), maxUnits: 12))}</code>'
            : '';
        final phoneInline = !hasHint && hasPhone
            ? ' <code>${_escapeHtml(_clipDisplay(b.phoneNumber!.trim(), maxUnits: 16))}</code>'
            : '';
        final phoneSubLine = hasHint && hasPhone
            ? '\n    📱 <code>${_escapeHtml(_clipDisplay(b.phoneNumber!.trim(), maxUnits: 20))}</code>'
            : '';
        final idxLabel = (i + 1).toString().padLeft(2, '0');
        buf.writeln(
          '<code>$idxLabel</code> $svcIcon <b>$safeSvc</b>$hint ➔ $flag <b>$safeCard</b>$phoneInline$phoneSubLine',
        );
      }
      if (bindings.length > 12) {
        buf.writeln('<i>…共 ${bindings.length} 项绑定记录，完整列表请在 App 内查看。</i>');
      }
      buf.write('</blockquote>');
    }
    return _TelegramReply(
      buf.toString(),
      keyboard: [
        _vaultSubTabRow('bindings'),
        const [
          _TelegramButton('🔄 刷新绑定台账', 'cmd:bindings', style: 'primary'),
          _TelegramButton('📒 保号账本', 'cmd:ledger'),
        ],
        _primaryNavRow('vault'),
      ],
    );
  }

  static String _escapeHtml(String value) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(value);

  Future<_TelegramReply> _handleTelegramVoWifiCommand(
    String command,
    String argument, {
    String? prefixHeader,
  }) async {
    final arg = argument.trim();
    final lower = arg.toLowerCase();
    if (command == 'vowifi_check' || lower == 'check') {
      final svc = VoWifiSessionOwner.instance.activeService;
      if (svc != null && svc.active && !svc.busy) {
        await svc.command('check_connection').catchError(
          (Object _) => <String, dynamic>{},
        );
        return _handleTelegramVoWifiCommand(
          'vowifi',
          '',
          prefixHeader: '🟢 已触发 VoWiFi IMS REGISTER 连通性校验。',
        );
      }
      return _handleTelegramVoWifiCommand(
        'vowifi',
        '',
        prefixHeader: '⚪ 当前无活动 VoWiFi 会话，请先点击「拉起直连 VoWiFi」。',
      );
    }
    if (lower == 'logs' || lower == 'log') {
      final lines = VoWifiLogStore.instance.entries;
      final tail = lines.skip(lines.length > 20 ? lines.length - 20 : 0);
      final body = tail.isEmpty
          ? '暂无 VoWiFi 连接日志。'
          : tail.map((e) => _escapeHtml(e.formattedLine)).join('\n');
      return _TelegramReply(
        '📜 <b>SimPilot · VoWiFi 连接日志</b>\n<pre>$body</pre>',
        keyboard: [
          _commsSubTabRow('vowifi'),
          const [
            _TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary'),
            _TelegramButton('🔄 刷新日志', 'cmd:vowifi_logs'),
          ],
          _primaryNavRow('comms'),
        ],
      );
    }
    if (command == 'vowifi_off' || lower == 'off' || lower == 'stop') {
      final svc = VoWifiSessionOwner.instance.service;
      if (svc != null && svc.active) {
        await svc.stop();
      }
      return _handleTelegramVoWifiCommand(
        'vowifi',
        '',
        prefixHeader: '⚪ 已断开 VoWiFi 会话。',
      );
    }
    if (command == 'vowifi_on' || lower == 'on' || lower == 'connect' || lower.startsWith('socks5://')) {
      final proxy = lower.startsWith('socks5://') ? arg : '';
      try {
        final snap = await _connectExternalVoWifi({'proxy': proxy});
        final safeProxy = proxy.isEmpty ? '直连免代理' : _escapeHtml(proxy);
        final safeReader = _escapeHtml('${snap['readerName'] ?? snap['readerId'] ?? ''}');
        final safePhase = _escapeHtml('${snap['phase'] ?? ''}');
        return _TelegramReply(
          '📶 <b>SimPilot · VoWiFi 会话已拉起</b>  <code>$safeProxy</code>\n'
          '<blockquote>'
          '💳 <b>读卡通道：</b><code>$safeReader</code>\n'
          '📡 <b>当前阶段：</b><code>$safePhase</code> · 已注册：${snap['registered'] == true ? '🟢 是' : '🟡 握手中'}'
          '</blockquote>',
          keyboard: [
            _commsSubTabRow('vowifi'),
            const [
              _TelegramButton('🔄 刷新状态', 'cmd:vowifi', style: 'primary'),
              _TelegramButton('🔍 校验连接', 'cmd:vowifi_check'),
              _TelegramButton('🛑 断开连接', 'cmd:vowifi_off', style: 'danger'),
            ],
            _primaryNavRow('comms'),
          ],
        );
      } catch (e) {
        final safeErr = _escapeHtml(_redactSensitiveText(e.toString()));
        return _TelegramReply(
          '🚨 <b>SimPilot · VoWiFi 拉起失败</b>\n'
          '<blockquote>⚠️ 错误详情：<code>$safeErr</code></blockquote>',
          keyboard: [
            _commsSubTabRow('vowifi'),
            const [
              _TelegramButton('🔄 重试拉起直连', 'cmd:vowifi_on', style: 'primary'),
              _TelegramButton('📜 查看连接日志', 'cmd:vowifi_logs'),
            ],
            _primaryNavRow('comms'),
          ],
        );
      }
    }
    final snap = buildExternalVoWifiSnapshot();
    final active = snap['active'] == true;
    final registered = snap['registered'] == true;
    final safePhase = _escapeHtml('${snap['phase'] ?? 'idle'}');
    final safeCarrier = _escapeHtml('${snap['carrier'] ?? '—'}');
    final safeEpdg = _escapeHtml('${snap['epdg'] ?? '—'}');
    final msisdnRaw = '${snap['msisdn'] ?? ''}'.trim();
    final safeMsisdn = msisdnRaw.isEmpty ? '—' : _escapeHtml(msisdnRaw);
    final badge = registered
        ? '🟢 IMS就绪'
        : (active ? '🟡 $safePhase' : '⚪ 待机');
    final msg = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      msg.writeln(prefixHeader);
      msg.writeln();
    }
    msg
      ..writeln('📶 <b>SimPilot · VoWiFi</b>  <code>$badge</code>')
      ..writeln('<blockquote>')
      ..writeln('📡 <b>会话状态：</b>${registered ? '<code>🟢 已注册就绪</code>' : (active ? '<code>🟡 握手中 ($safePhase)</code>' : '<code>⚪ 未连接</code>')}')
      ..writeln('🌐 <b>驻留载体：</b><b>$safeCarrier</b>')
      ..writeln('🔒 <b>ePDG 网关：</b><code>$safeEpdg</code>')
      ..writeln('📱 <b>本机号码：</b><code>$safeMsisdn</code>')
      ..writeln(
        '💬 <b>业务通道：</b><code>${snap['smsReady'] == true ? '🟢' : '⚪'} 短信收发</code>  '
        '<code>${snap['callReady'] == true ? '🟢' : '⚪'} 语音通话</code>',
      );
    if (snap['error'] != null && '${snap['error']}'.isNotEmpty) {
      msg.writeln('🚨 <b>最近错误：</b><code>${_escapeHtml('${snap['error']}')}</code>');
    }
    msg
      ..writeln('</blockquote>')
      ..writeln(
        '<blockquote expandable>💡 <i>远控发信与拨码指令速查</i>\n'
        '📤 <b>二步发信：</b><code>/vowifisms +号码 内容</code>\n'
        '（先回显号码与正文，点确认后才真正发送）\n'
        '🔢 <b>USSD 菜单：</b><code>/ussd *#100#</code> <i>(支持多轮交互)</i></blockquote>',
      )
      ..write('💡 <i>入站 VoWiFi 短信与呼入来电将自动实时推送至此会话。</i>');
    return _TelegramReply(
      msg.toString(),
      keyboard: [
        _commsSubTabRow('vowifi'),
        if (msisdnRaw.isNotEmpty)
          [
            _TelegramButton.copy(
              '📋 复制号码 · ${_clipDisplay(msisdnRaw, maxUnits: 14)}',
              msisdnRaw,
              style: 'success',
            ),
          ],
        if (!active)
          const [
            _TelegramButton('📶 拉起直连', 'cmd:vowifi_on', style: 'success'),
            _TelegramButton('📜 连接日志', 'cmd:vowifi_logs'),
            _TelegramButton('🔄 刷新状态', 'cmd:vowifi'),
          ]
        else ...const [
          [
            _TelegramButton('🔍 校验连接', 'cmd:vowifi_check', style: 'primary'),
            _TelegramButton('🛑 断开 VoWiFi', 'cmd:vowifi_off', style: 'danger'),
          ],
          [
            _TelegramButton('📜 连接日志', 'cmd:vowifi_logs'),
            _TelegramButton('🔄 刷新状态', 'cmd:vowifi'),
          ],
        ],
        _primaryNavRow('comms'),
      ],
    );
  }

  bool _isVoWifiUssdRegistered() {
    final override = _voWifiUssdBackendOverride;
    if (override != null) return override.isRegistered();
    final svc = VoWifiSessionOwner.instance.activeService;
    return svc != null && svc.registered;
  }

  Future<Map<String, dynamic>> _sendVoWifiUssd(String code) async {
    final override = _voWifiUssdBackendOverride;
    if (override != null) return override.sendUssd(code);
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.registered) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    return svc.sendUssd(code);
  }

  Future<Map<String, dynamic>> _continueVoWifiUssd(
    String sessionId,
    String replyText,
  ) async {
    final override = _voWifiUssdBackendOverride;
    if (override != null) return override.continueUssd(sessionId, replyText);
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.registered) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    return svc.continueUssd(sessionId, replyText);
  }

  Future<void> _cancelVoWifiUssd(String sessionId) async {
    final override = _voWifiUssdBackendOverride;
    if (override != null) {
      await override.cancelUssd(sessionId);
      return;
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc != null && svc.registered) {
      await svc.cancelUssd(sessionId);
    }
  }

  Future<void> _closeActiveVoWifiUssdSession({required bool sendCancel}) async {
    _voWifiUssdExpiryTimer?.cancel();
    _voWifiUssdExpiryTimer = null;
    final prev = _activeVoWifiUssd;
    _activeVoWifiUssd = null;
    if (sendCancel && prev != null && _isVoWifiUssdRegistered()) {
      try {
        await _cancelVoWifiUssd(prev.sessionId);
      } catch (error, stackTrace) {
        logSwallowed(_log, 'vowifi_ussd_cancel', error, stackTrace);
      }
    }
  }

  void _armVoWifiUssdSession({
    required String nonce,
    required String sessionId,
    required String initialCode,
  }) {
    _voWifiUssdExpiryTimer?.cancel();
    _activeVoWifiUssd = _ActiveVoWifiUssdSession(
      nonce: nonce,
      sessionId: sessionId,
      initialCode: initialCode,
      expiresAt: DateTime.now().add(voWifiUssdSessionTtl),
    );
    _voWifiUssdExpiryTimer = Timer(voWifiUssdSessionTtl, () {
      unawaited(_closeActiveVoWifiUssdSession(sendCancel: true));
    });
  }

  static Map<String, String> _extractUssdMenuShortLabels(String rawText) {
    final map = <String, String>{};
    final linePattern = RegExp(r'^\s*([0-6])\s*[.):\-、]\s*(.+)$');
    for (final line in rawText.split(RegExp(r'\r?\n'))) {
      final m = linePattern.firstMatch(line);
      if (m == null) continue;
      final digit = m.group(1)!;
      var label = m.group(2)!.trim();
      if (label.isEmpty) continue;
      label = label
          .replaceFirst(RegExp(r'^(?:Check|View|My|Select|Choose)\s+', caseSensitive: false), '')
          .trim();
      if (label.isEmpty) label = m.group(2)!.trim();
      map.putIfAbsent(digit, () => label);
    }
    return map;
  }

  _TelegramReply _formatVoWifiUssdTelegramReply({
    required String labelCode,
    required Map<String, dynamic> res,
  }) {
    final txt = res['text']?.toString().trim() ?? '';
    final errCode = res['error_code']?.toString().trim() ?? '';
    final ended = res['ended'] != false;
    final returnedSid = res['session_id']?.toString().trim() ?? '';
    final replyBody = txt.isNotEmpty
        ? _escapeHtml(txt)
        : (errCode.isNotEmpty
              ? '运营商返回错误码：${_escapeHtml(errCode)}'
              : '已发送（SIP ${_escapeHtml('${res['sip_code'] ?? '-'}')}）');

    if (!ended && returnedSid.isNotEmpty) {
      final nonce = _generateShortHexNonce(4);
      _armVoWifiUssdSession(
        nonce: nonce,
        sessionId: returnedSid,
        initialCode: labelCode,
      );
      final parsedLabels = _extractUssdMenuShortLabels(txt);
      const digitEmojis = <String, String>{
        '0': '0️⃣',
        '1': '1️⃣',
        '2': '2️⃣',
        '3': '3️⃣',
        '4': '4️⃣',
        '5': '5️⃣',
        '6': '6️⃣',
      };
      _TelegramButton buildMenuBtn(String d) {
        final em = digitEmojis[d] ?? d;
        final extracted = parsedLabels[d];
        if (extracted != null && extracted.isNotEmpty) {
          return _TelegramButton(
            _buttonWithClippedLabel('$em ', extracted, totalMaxUnits: 12),
            'vwussd_r:$nonce:$d',
            style: 'primary',
          );
        }
        return _TelegramButton('$em 选 $d', 'vwussd_r:$nonce:$d');
      }

      return _TelegramReply(
        '📶 <b>SimPilot · USSD 交互菜单</b>  <code>${_escapeHtml(labelCode)}</code>\n'
        '<pre>$replyBody</pre>\n'
        '💡 <i>点选高亮菜单键或发 <code>/ussd 序号</code> 回复（60s 自动释放）</i>',
        keyboard: [
          [buildMenuBtn('1'), buildMenuBtn('2'), buildMenuBtn('3')],
          [buildMenuBtn('4'), buildMenuBtn('5'), buildMenuBtn('6')],
          [
            buildMenuBtn('0'),
            _TelegramButton('🛑 结束会话', 'vwussd_end:$nonce', style: 'danger'),
            const _TelegramButton('📶 返回面板', 'cmd:vowifi', style: 'primary'),
          ],
        ],
      );
    }

    _voWifiUssdExpiryTimer?.cancel();
    _voWifiUssdExpiryTimer = null;
    _activeVoWifiUssd = null;
    return _TelegramReply(
      '📶 <b>SimPilot · USSD 响应</b>  <code>${_escapeHtml(labelCode)}</code>\n<pre>$replyBody</pre>',
      keyboard: const [
        [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
      ],
    );
  }

  Future<_TelegramReply> _handleTelegramVoWifiUssd(String argument) async {
    final trimmed = argument.trim();
    final lower = trimmed.toLowerCase();
    if (const {'cancel', 'stop', 'end', 'off'}.contains(lower)) {
      await _closeActiveVoWifiUssdSession(sendCancel: true);
      return const _TelegramReply(
        '⚪ 已结束当前 VoWiFi USSD 交互会话。',
        keyboard: [
          [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
        ],
      );
    }
    if (!_isVoWifiUssdRegistered()) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return const _TelegramReply(
        '⚠️ <b>SimPilot · VoWiFi 尚未注册</b>\n'
        '<blockquote>💡 请先发送 <code>/vowifi on</code> 拉起 IMS 连接后再下发 USSD 指令。</blockquote>',
        keyboard: [
          [_TelegramButton('📶 拉起直连 VoWiFi', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }

    final active = _activeVoWifiUssd;
    final isMenuReply =
        active != null &&
        !active.isExpired &&
        trimmed.isNotEmpty &&
        !trimmed.startsWith('*') &&
        !trimmed.startsWith('#');
    try {
      if (isMenuReply) {
        final res = await _continueVoWifiUssd(active.sessionId, trimmed);
        return _formatVoWifiUssdTelegramReply(
          labelCode: '${active.initialCode} ➔ $trimmed',
          res: res,
        );
      }
      if (active != null) {
        await _closeActiveVoWifiUssdSession(sendCancel: true);
      }
      final code = trimmed.isEmpty ? '*#100#' : trimmed;
      final res = await _sendVoWifiUssd(code);
      return _formatVoWifiUssdTelegramReply(labelCode: code, res: res);
    } catch (e) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return _TelegramReply(
        '🚨 USSD 执行失败：<code>${_escapeHtml(_redactSensitiveText(e.toString()))}</code>',
      );
    }
  }

  Future<_TelegramReply> _handleTelegramVoWifiUssdCallbackReply({
    required String nonce,
    required String menuChoice,
  }) async {
    final active = _activeVoWifiUssd;
    if (active == null || active.isExpired) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return const _TelegramReply(
        '⏳ 该 USSD 交互菜单已超时结束，请重新发送 <code>/ussd</code> 查询。',
        keyboard: [
          [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
        ],
      );
    }
    if (!_constantTimeEquals(active.nonce, nonce)) {
      return const _TelegramReply('⚠️ USSD 会话凭证已更新，请在最新菜单面板操作。');
    }
    if (!_isVoWifiUssdRegistered()) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return const _TelegramReply(
        '⚠️ VoWiFi 通道已断开，无法继续回复 USSD 菜单。',
        keyboard: [
          [_TelegramButton('📶 拉起直连 VoWiFi', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    try {
      final res = await _continueVoWifiUssd(active.sessionId, menuChoice);
      return _formatVoWifiUssdTelegramReply(
        labelCode: '${active.initialCode} ➔ $menuChoice',
        res: res,
      );
    } catch (e) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return _TelegramReply(
        '🚨 USSD 菜单回复失败：<code>${_escapeHtml(_redactSensitiveText(e.toString()))}</code>',
      );
    }
  }

  Future<_TelegramReply> _handleTelegramVoWifiUssdCallbackCancel(
    String nonce,
  ) async {
    final active = _activeVoWifiUssd;
    if (active != null && _constantTimeEquals(active.nonce, nonce)) {
      await _closeActiveVoWifiUssdSession(sendCancel: true);
    }
    return const _TelegramReply(
      '⚪ 已结束当前 VoWiFi USSD 交互会话。',
      keyboard: [
        [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
      ],
    );
  }

  bool _isVoWifiMessagingReady() {
    final override = _voWifiSmsBackendOverride;
    if (override != null) return override.isReady();
    final svc = VoWifiSessionOwner.instance.activeService;
    return svc != null && svc.messagingReady;
  }

  Future<void> _dispatchVoWifiSms(String peer, String text) async {
    final override = _voWifiSmsBackendOverride;
    if (override != null) {
      await override.sendSms(peer, text);
      return;
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.messagingReady) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    await svc.sendSms(peer, text);
  }

  String _generateShortHexNonce([int byteLength = 6]) {
    final rng = Random.secure();
    return List<String>.generate(
      byteLength,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<_TelegramReply> _handleTelegramVoWifiSms(String argument) async {
    final trimmed = argument.trim();
    final firstSpace = trimmed.indexOf(RegExp(r'\s+'));
    if (firstSpace <= 0) {
      return const _TelegramReply(
        '💬 <b>SimPilot · VoWiFi 命令行发信用法</b>\n'
        '<blockquote>💡 示例：<code>/vowifisms +447700900000 Hello</code></blockquote>',
      );
    }
    final peer = trimmed.substring(0, firstSpace).trim();
    final text = trimmed.substring(firstSpace).trim();
    if (peer.isEmpty || text.isEmpty) {
      return const _TelegramReply('💡 请提供目标号码与短信内容。');
    }
    if (text.length > 1000) {
      return const _TelegramReply('⚠️ 短信内容超出 1000 字符上限。');
    }
    if (!_isVoWifiMessagingReady()) {
      return const _TelegramReply(
        '⚠️ VoWiFi 尚未注册或短信通道未就绪，请先发送 <code>/vowifi on</code> 拉起连接。',
        keyboard: [
          [_TelegramButton('📶 拉起直连', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    final nonce = _generateShortHexNonce(6);
    _pendingVoWifiSms = _PendingVoWifiSms(
      nonce: nonce,
      peer: peer,
      text: text,
      expiresAt: DateTime.now().add(voWifiSmsConfirmTtl),
    );
    final preview = _shortAlias(text, maxLen: 158);
    return _TelegramReply(
      '💬 <b>SimPilot · VoWiFi 短信发送确认</b>\n'
      '<blockquote>📱 <b>目标号码：</b><code>${_escapeHtml(peer)}</code>\n'
      '📝 <b>短信内容：</b>${_escapeHtml(preview)}\n'
      '⏱️ <b>有效时间：</b><code>120 秒（防误触漫游扣费）</code></blockquote>',
      keyboard: [
        [
          _TelegramButton('✅ 确认发送', 'vwsms_ok:$nonce', style: 'danger'),
          const _TelegramButton('✖️ 取消', 'vwsms_no', style: 'primary'),
        ],
      ],
    );
  }

  Future<_TelegramReply> _confirmTelegramVoWifiSms(String suppliedNonce) async {
    final pending = _pendingVoWifiSms;
    if (pending == null || pending.isExpired) {
      _pendingVoWifiSms = null;
      return const _TelegramReply(
        '⚠️ 该短信确认请求已过期或已处理，请重新执行 <code>/vowifisms</code>。',
        keyboard: [
          [_TelegramButton('⬅️ 查看状态', 'cmd:vowifi', style: 'primary')],
        ],
      );
    }
    if (!_constantTimeEquals(pending.nonce, suppliedNonce)) {
      return const _TelegramReply('⚠️ 短信确认凭证不匹配，请使用最新确认面板。');
    }
    // Consume single-use token before awaiting I/O so double-taps cannot double-send.
    _pendingVoWifiSms = null;
    if (!_isVoWifiMessagingReady()) {
      return const _TelegramReply(
        '⚠️ VoWiFi 通道已断开，本次短信未发送。',
        keyboard: [
          [_TelegramButton('📶 拉起直连', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    await _dispatchVoWifiSms(pending.peer, pending.text);
    return _TelegramReply(
      '🟢 已通过 VoWiFi 提交短信至 <code>${_escapeHtml(pending.peer)}</code>。',
      keyboard: const [
        [_TelegramButton('⬅️ 查看状态', 'cmd:vowifi', style: 'primary')],
      ],
    );
  }

  Future<_TelegramReply> _handleTelegramKeepAliveDone(
    String selector, {
    String? dateArg,
  }) async {
    DateTime completedDate = DateTime.now();
    if (dateArg != null && dateArg.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(dateArg.trim());
      if (parsed == null) {
        return const _TelegramReply(
          '⚠️ 日期格式无效，请使用 YYYY-MM-DD，例如：<code>/keepalive done 2 2026-12-20</code>',
        );
      }
      completedDate = DateTime(parsed.year, parsed.month, parsed.day);
    }
    final profiles = await _profiles.listProfiles();
    final target = _resolveProfileSelector(profiles, selector);
    final rules = await _loadKeepAliveRules();
    final targetKey = _normalizeKeepAliveIccid(target.iccid);
    final ruleIdx = rules.indexWhere(
      (r) => _normalizeKeepAliveIccid(r.iccid) == targetKey,
    );
    final existingLedger = await CardLedgerService()
        .getLedger(target.iccid)
        .catchError((Object _) => null);
    final cycleDays =
        (ruleIdx >= 0 ? rules[ruleIdx].intervalDays : null) ??
        existingLedger?.cycleDays ??
        90;
    final oldExpiry = existingLedger?.nextExpiry ??
        (ruleIdx >= 0
            ? DateTime.fromMillisecondsSinceEpoch(
                rules[ruleIdx].nextRunEpochMillis,
              )
            : null);
    final nextExpiry = CardLedgerService.computeNextExpiry(
      currentExpiry: oldExpiry,
      cycleDays: cycleDays,
      fromToday: true,
      now: completedDate,
    );
    final anchorMs = CardLedgerService.cronAnchorMsForExpiry(
      nextExpiry,
      cycleDays,
    );
    if (ruleIdx >= 0) {
      rules[ruleIdx] = rules[ruleIdx].copyWith(
        alias: target.alias,
        lastRunEpochMillis: anchorMs,
      );
      await _saveKeepAliveRules(rules);
    }
    try {
      if (existingLedger != null) {
        await CardLedgerService().markKeepAliveDone(
          target.iccid,
          fromToday: true,
          now: completedDate,
        );
      } else {
        await CardLedgerService().upsertLedger(
          ProfileLedgerEntry(
            iccid: target.iccid,
            displayLabel: target.alias,
            cycleDays: cycleDays,
            lastKeepaliveMs: completedDate.millisecondsSinceEpoch,
            nextExpiryMs: nextExpiry.millisecondsSinceEpoch,
            keepaliveMethod: '手动/提前完成顺延',
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    } catch (_) {}

    final doneStr =
        '${completedDate.year}-${completedDate.month.toString().padLeft(2, '0')}-${completedDate.day.toString().padLeft(2, '0')}';
    final nextStr =
        '${nextExpiry.year}-${nextExpiry.month.toString().padLeft(2, '0')}-${nextExpiry.day.toString().padLeft(2, '0')}';
    final deltaDays = oldExpiry == null
        ? null
        : DateTime(nextExpiry.year, nextExpiry.month, nextExpiry.day)
              .difference(
                DateTime(oldExpiry.year, oldExpiry.month, oldExpiry.day),
              )
              .inDays;
    final shiftText = (deltaDays != null && deltaDays > 0)
        ? ' <i>(较原截止日顺延 +$deltaDays 天)</i>'
        : '';
    return await _buildKeepAliveReply(
      prefixHeader:
          '✅ 已记录【<b>${_escapeHtml(target.alias)}</b>】于 <code>$doneStr</code> 完成保号，按 <code>$cycleDays</code> 天周期顺延至 <code>$nextStr</code>$shiftText。',
    );
  }

  Future<_TelegramReply> _handleTelegramKeepAliveSms(String iccidQuery) async {
    final norm = CardLedgerService.normalizeIccid(iccidQuery);
    final ledgers = await CardLedgerService().listLedgers();
    ProfileLedgerEntry? target;
    for (final e in ledgers) {
      if (e.iccid == norm ||
          e.iccid.endsWith(norm) ||
          (e.displayLabel?.toLowerCase().contains(iccidQuery.toLowerCase()) ??
              false)) {
        target = e;
        break;
      }
    }
    if (target == null) {
      return _TelegramReply('⚠️ 在保号账本中未找到匹配「${_escapeHtml(iccidQuery)}」的卡片。');
    }
    final peer = target.keepaliveSmsPeer?.trim() ?? '';
    final body = (target.keepaliveSmsBody?.trim().isNotEmpty ?? false)
        ? target.keepaliveSmsBody!.trim()
        : 'Keep alive';
    if (peer.isEmpty) {
      return _TelegramReply(
        '⚠️ 卡片「${_escapeHtml(target.displayLabel ?? target.iccid)}」尚未在保号账本中配置保号短信接收号码。',
      );
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.messagingReady) {
      return const _TelegramReply(
        '⚠️ VoWiFi 未就绪，请先发送 <code>/vowifi on</code> 连接后再执行该命令。',
        keyboard: [
          [_TelegramButton('📶 拉起直连 VoWiFi', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    await svc.sendSms(peer, body);
    final updated = await CardLedgerService().markKeepAliveDone(
      target.iccid,
      fromToday: true,
    );
    if (updated?.nextExpiry != null) {
      final cycle = updated!.cycleDays ?? target.cycleDays ?? 180;
      await stampCronKeepAliveRunByIccid(
        target.iccid,
        runAtMs: CardLedgerService.cronAnchorMsForExpiry(
          updated.nextExpiry!,
          cycle,
        ),
        intervalDays: cycle,
      );
    }
    final nextStr = updated?.nextExpiry == null
        ? '已更新'
        : '${updated!.nextExpiry!.year}-${updated.nextExpiry!.month.toString().padLeft(2, '0')}-${updated.nextExpiry!.day.toString().padLeft(2, '0')}';
    return _TelegramReply(
      '✅ 已通过 VoWiFi 向 <code>${_escapeHtml(peer)}</code> 提交保号短信，并将「<b>${_escapeHtml(target.displayLabel ?? target.iccid)}</b>」下次到期日顺延至 <code>$nextStr</code>。',
      keyboard: const [
        [_TelegramButton('📒 查看保号账本', 'cmd:ledger', style: 'primary')],
      ],
    );
  }

  Future<_TelegramReply> _buildKeepAliveCardPanelReply(String rawSlot) async {
    final slot = int.tryParse(rawSlot.trim());
    final rawProfiles = await _profiles.listProfiles();
    if (slot == null || slot < 1 || slot > rawProfiles.length) {
      return await _buildKeepAliveReply(prefixHeader: '⚠️ 未找到对应卡位，已刷新保号列表：');
    }
    final target = rawProfiles[slot - 1];
    final normKey = _normalizeKeepAliveIccid(target.iccid);
    final rules = await _loadKeepAliveRules();
    final rule = rules
        .where((r) => _normalizeKeepAliveIccid(r.iccid) == normKey)
        .firstOrNull;
    ProfileLedgerEntry? ledger;
    try {
      ledger = await CardLedgerService().getLedger(target.iccid);
    } catch (_) {}

    final iso = _isoForProfile(target.alias, target.iccid);
    final flag = _flagForIso(iso);
    final safeName = _escapeHtml(target.alias);
    final safeSuffix = _escapeHtml(_suffix(target.iccid));
    final buf = StringBuffer()
      ..writeln('⏱️ <b>SimPilot · 单卡保号周期</b>  <code>#$slot $flag</code>')
      ..writeln('<blockquote>')
      ..writeln('💳 <b>目标卡片：</b>$flag <b>【$safeName】</b> <code>··$safeSuffix</code>');
    if (rule != null) {
      final nextDate = DateTime.fromMillisecondsSinceEpoch(rule.nextRunEpochMillis)
          .toIso8601String()
          .substring(0, 10);
      buf.writeln('🟢 <b>自动切卡：</b><code>✅ 每 ${rule.intervalDays} 天</code> 驻网 <code>${rule.dwellSeconds ~/ 60}m</code> · 下次 <code>$nextDate</code>');
    } else {
      buf.writeln('⚪ <b>自动切卡：</b><code>⚪ 未开启</code>');
    }
    if (ledger != null) {
      final exp = ledger.nextExpiry?.toIso8601String().substring(0, 10) ?? '未设';
      final bal = ledger.balance != null
          ? ' · 余额 <code>${_escapeHtml(ledger.currency)} ${ledger.balance!.toStringAsFixed(2)}</code>'
          : '';
      buf.writeln('📒 <b>保号账本：</b>周期 <code>${ledger.cycleDays ?? '—'}d</code> · 到期 <code>$exp</code>$bal');
    }
    buf
      ..writeln('</blockquote>')
      ..write('💡 <i>翡翠绿高亮按钮为当前已生效周期，点击一键切换或立即驻网顺延：</i>');

    final customLedgerDays = ledger?.cycleDays;
    final hasCustomDays =
        customLedgerDays != null &&
        customLedgerDays > 0 &&
        customLedgerDays != 90 &&
        customLedgerDays != 180 &&
        customLedgerDays != 360;

    final rows = <List<_TelegramButton>>[
      [
        _TelegramButton(
          rule?.intervalDays == 90 ? '✅ 90天' : '⏱️ 90天',
          'ka_set:$slot:90',
          style: rule?.intervalDays == 90 ? 'success' : null,
        ),
        _TelegramButton(
          rule?.intervalDays == 180 ? '✅ 180天' : '⏱️ 180天',
          'ka_set:$slot:180',
          style: rule?.intervalDays == 180 ? 'success' : null,
        ),
        _TelegramButton(
          rule?.intervalDays == 360 ? '✅ 360天' : '⏱️ 360天',
          'ka_set:$slot:360',
          style: rule?.intervalDays == 360 ? 'success' : null,
        ),
      ],
      if (hasCustomDays)
        [
          _TelegramButton(
            rule?.intervalDays == customLedgerDays
                ? '✅ 账本 $customLedgerDays天'
                : '📒 按账本 $customLedgerDays天',
            'ka_set:$slot:$customLedgerDays',
            style: rule?.intervalDays == customLedgerDays ? 'success' : null,
          ),
        ],
      [
        _TelegramButton('⚡ 立即驻网 3m', 'ka_now:$slot', style: 'primary'),
        _TelegramButton('📅 今日已保号', 'ka_done:$slot', style: 'success'),
      ],
      [
        if (rule != null)
          _TelegramButton('🛑 关闭保号', 'ka_off:$slot', style: 'danger')
        else
          _TelegramButton('⚪ 保号未开', 'ka_off:$slot'),
        const _TelegramButton('⬅️ 返回列表', 'cmd:keepalive'),
      ],
      _primaryNavRow('vault'),
    ];
    return _TelegramReply(buf.toString(), keyboard: rows);
  }

  Future<_TelegramReply> _buildKeepAliveReply({String? prefixHeader}) async {
    final rawProfiles = await _profiles.listProfiles();
    final rules = await _loadKeepAliveRules();
    final ledgerByIccid = <String, ProfileLedgerEntry>{};
    try {
      final ledgers = await CardLedgerService().listLedgers();
      for (final l in ledgers) {
        ledgerByIccid[_normalizeKeepAliveIccid(l.iccid)] = l;
      }
    } catch (_) {
      // Headless unit tests without SQLite safely skip ledger enrichment.
    }
    RemoteReaderEntry? activeEstkChip;
    RemoteReaderEntry? otherEstkChip;
    try {
      final readers = await _profiles.listReaders();
      final estkEntries = readers
          .where((r) => r.id.toLowerCase().startsWith('estk:'))
          .toList();
      if (estkEntries.length >= 2) {
        activeEstkChip = estkEntries.where((r) => r.selected).firstOrNull;
        otherEstkChip = estkEntries.where((r) => !r.selected).firstOrNull;
      }
    } catch (_) {}
    final buffer = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      buffer.writeln(prefixHeader);
      buffer.writeln();
    }
    final activePill = rules.isNotEmpty
        ? '<code>🟢 ${rules.length} 条生效</code>'
        : '<code>⚪ 0 条生效</code>';
    buffer.writeln('⏱️ <b>SimPilot · 自动保号</b>  $activePill');
    buffer.writeln('<blockquote>');
    if (_profiles.selectedReaderId != null) {
      final chipSuffix =
          activeEstkChip != null ? ' · ${activeEstkChip.name}' : '';
      buffer.writeln(
        '💳 <b>当前通道：</b><code>${_escapeHtml('${_profiles.selectedReaderId}$chipSuffix')}</code>',
      );
    }
    buffer.writeln('🛡️ <b>巡航策略：</b><i>到期自动跨芯片驻网 3m 后切回主卡</i>');
    buffer.writeln('</blockquote>');

    const maxButtonProfiles = 40;
    final useTwoColKa = rawProfiles.length <= 12;
    final kaCardBudget = useTwoColKa ? 14 : 11;
    _TelegramButton? activeKaHeroButton;
    final gridButtons = <_TelegramButton>[];
    final currentIccids = <String>{};
    for (var i = 0; i < rawProfiles.length; i++) {
      final p = rawProfiles[i];
      final normKey = _normalizeKeepAliveIccid(p.iccid);
      currentIccids.add(normKey);
      final rule = rules
          .where((r) => _normalizeKeepAliveIccid(r.iccid) == normKey)
          .firstOrNull;
      final ledger = ledgerByIccid[normKey];
      final balanceSuffix = ledger?.balance != null
          ? ' · <code>${_escapeHtml(ledger!.currency)} ${ledger.balance!.toStringAsFixed(2)}</code>'
          : '';
      final flag = _flagForProfile(p.alias, p.iccid);
      final safeAlias = _escapeHtml(_clipDisplay(p.alias, maxUnits: 14));
      final safeSuffix = _escapeHtml(_suffix(p.iccid));
      final idxLabel = (i + 1).toString().padLeft(2, '0');
      final dueDays = ledger?.daysUntilExpiry();
      final dueAlert = dueDays != null && dueDays <= 7
          ? (dueDays < 0 ? ' <code>🔴逾期${-dueDays}d</code>' : ' <code>⚠️剩${dueDays}d</code>')
          : '';
      if (rule != null) {
        final nextDate = DateTime.fromMillisecondsSinceEpoch(rule.nextRunEpochMillis)
            .toIso8601String()
            .substring(0, 10);
        buffer.writeln(
          '<code>$idxLabel</code> 🟢 $flag <b>【$safeAlias】</b>  <code>··$safeSuffix</code> <code>✅${rule.intervalDays}d</code> · <code>$nextDate</code>$dueAlert$balanceSuffix',
        );
      } else if (ledger != null && ledger.cycleDays != null) {
        final ledgerDays = ledger.cycleDays!.clamp(1, 365);
        final nextStr = ledger.nextExpiry != null
            ? ' · <code>${ledger.nextExpiry!.toIso8601String().substring(0, 10)}</code>'
            : '';
        buffer.writeln(
          '<code>$idxLabel</code> 📒 $flag <b>$safeAlias</b>  <code>··$safeSuffix</code> <code>${ledgerDays}d</code>$nextStr$dueAlert$balanceSuffix',
        );
      } else {
        buffer.writeln(
          '<code>$idxLabel</code> $flag <b>$safeAlias</b>  <code>··$safeSuffix</code>$dueAlert <i>(未开启)</i>$balanceSuffix',
        );
      }

      if (i < maxButtonProfiles) {
        if (p.enabled) {
          final statusSuffix = rule != null ? '${rule.intervalDays}d' : '驻网';
          activeKaHeroButton = _TelegramButton(
            '🟢 #${i + 1} $flag ${_clipDisplay(p.alias, maxUnits: 10)} · $statusSuffix ▸ 保号',
            'ka_panel:${i + 1}',
            style: 'success',
          );
        } else if (rule != null) {
          gridButtons.add(
            _TelegramButton(
              _buttonWithClippedLabel('✅#${i + 1} ', p.alias, totalMaxUnits: kaCardBudget),
              'ka_panel:${i + 1}',
              style: 'success',
            ),
          );
        } else if (ledger != null && ledger.cycleDays != null) {
          gridButtons.add(
            _TelegramButton(
              _buttonWithClippedLabel('📒#${i + 1} ', p.alias, totalMaxUnits: kaCardBudget),
              'ka_panel:${i + 1}',
            ),
          );
        } else {
          final pfx = useTwoColKa ? '$flag#${i + 1} ' : '#${i + 1} ';
          gridButtons.add(
            _TelegramButton(
              _buttonWithClippedLabel(pfx, p.alias, totalMaxUnits: kaCardBudget),
              'ka_panel:${i + 1}',
            ),
          );
        }
      }
    }
    if (rawProfiles.length > maxButtonProfiles) {
      buffer.writeln(
        '\n⚠️ 快捷按钮仅展示前 $maxButtonProfiles 个卡位，更多卡位请发 <code>/keepalive &lt;序号&gt; &lt;天数&gt;</code> 设置。',
      );
    }
    final otherRules = rules
        .where((r) => !currentIccids.contains(_normalizeKeepAliveIccid(r.iccid)))
        .toList();
    if (otherRules.isNotEmpty) {
      buffer.writeln('\n<blockquote><b>🔀 其他芯片 / 卡槽已生效保号规则</b>');
      for (final r in otherRules) {
        final nextDate = DateTime.fromMillisecondsSinceEpoch(r.nextRunEpochMillis)
            .toIso8601String()
            .substring(0, 10);
        final where = r.chipSelector != null
            ? _chipDisplayLabel(r.chipSelector)
            : (r.readerId ?? '其他芯片/卡槽');
        final flag = _flagForProfile(r.alias, r.iccid);
        buffer.writeln(
          '🟢 $flag <b>${_escapeHtml(r.alias)}</b> <i>(${_escapeHtml(where)})</i>  <code>✅${r.intervalDays}d</code> · <code>$nextDate</code>',
        );
      }
      buffer.writeln('</blockquote>');
    }
    buffer
      ..writeln('\n<blockquote expandable>💡 <i>绿键已开保号 · 点卡片设周期</i>')
      ..writeln('⏱️ <b>预设周期：</b>支持一键切换 <code>90天</code> / <code>180天</code> / <code>360天</code> 驻网')
      ..write('📅 <b>手动同步：</b>支持「立即驻网 3m」与「今日已保号顺延」</blockquote>');

    final rows = <List<_TelegramButton>>[
      _vaultSubTabRow('keepalive'),
      if (activeKaHeroButton != null) [activeKaHeroButton],
    ];
    final kaCols = useTwoColKa ? 2 : 3;
    for (var k = 0; k < gridButtons.length; k += kaCols) {
      rows.add(gridButtons.sublist(k, min(k + kaCols, gridButtons.length)));
    }
    if (otherEstkChip != null) {
      rows.add([
        _TelegramButton(
          '🔀 切至 ${_shortChipCode(otherEstkChip)} 保号列表',
          'ka_chip:${otherEstkChip.id}',
        ),
      ]);
    }
    rows.add(_primaryNavRow('vault'));
    return _TelegramReply(buffer.toString().trimRight(), keyboard: rows);
  }

  Future<_TelegramReply> _buildReadersReply({String? prefixHeader}) async {
    final readers = await _profiles.listReaders();
    final buffer = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      buffer.writeln(prefixHeader);
      buffer.writeln();
    }
    buffer.writeln('💳 <b>SimPilot · 卡槽与双芯片</b>  <code>${readers.length} 通道</code>');
    final rows = <List<_TelegramButton>>[];
    if (readers.isEmpty) {
      buffer.writeln('<blockquote>⚠️ 当前未检测到可用物理卡槽或外接读卡器。</blockquote>');
    } else {
      buffer.writeln('<blockquote>');
      for (var i = 0; i < readers.length; i++) {
        final r = readers[i];
        final idxLabel = (i + 1).toString().padLeft(2, '0');
        if (r.selected) {
          buffer.writeln(
            '<code>$idxLabel</code> 🟢 <b>【当前选中】${_escapeHtml(r.name)}</b>  <code>${_escapeHtml(r.id)}</code>',
          );
          rows.add([
            _TelegramButton(
              '✅ 当前 · ${_clipDisplay(r.name, maxUnits: 14)}',
              'cmd:list',
              style: 'success',
            ),
          ]);
        } else {
          buffer.writeln(
            '<code>$idxLabel</code> ⚪ <b>${_escapeHtml(r.name)}</b>  <code>${_escapeHtml(r.id)}</code>',
          );
          final selector = r.id.toLowerCase().startsWith('estk:')
              ? r.id
              : '${i + 1}';
          rows.add([
            _TelegramButton(
              '🔀 切至 #${i + 1} ${_clipDisplay(r.name, maxUnits: 14)}',
              'reader:$selector',
            ),
          ]);
        }
      }
      buffer.write('</blockquote>');
    }
    await PhysicalSimSlotService.instance.refresh(silent: true);
    final physSlots = PhysicalSimSlotService.instance.slots.where((s) {
      if (!s.cardPresent || s.isEuicc) return false;
      if (PhysicalSimSlotService.instance.isKnownEuiccSlot(s.slotIndex)) {
        return false;
      }
      final omapiReaderId = 'omapi:SIM${s.slotIndex + 1}';
      final persistedEid = AppSettings().getPersistedEid(omapiReaderId);
      return persistedEid == null || persistedEid.isEmpty;
    }).toList();
    final physCaps = PhysicalSimSlotService.instance.capabilities;
    final tempPhys = PhysicalSimSlotService.instance.tempSession;
    if (physSlots.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('<blockquote>📱 <b>内置普通实体 SIM 卡槽</b>');
      for (final s in physSlots) {
        final stateTag = (tempPhys != null && tempPhys.slotIndex == s.slotIndex)
            ? '⏳5分接码'
            : (!s.enabled
                ? '⚪已停用'
                : (s.isInService ? '🟢驻网中' : '🟡搜网中'));
        final plmnPart = s.plmnLabel != null
            ? '${s.resolvedCountryIso}·${s.plmnLabel}'
            : s.resolvedCountryIso;
        buffer.writeln(
          '• <code>${_escapeHtml(s.slotLabel)}</code> <b>${_escapeHtml(_clipDisplay(s.effectiveCarrierTitle, maxUnits: 14))}</b> <code>${_escapeHtml(plmnPart)}</code> $stateTag',
        );
        if (physCaps.canDirectToggle) {
          final n = s.slotIndex + 1;
          if (!s.enabled) {
            rows.add([
              _TelegramButton('⚡ SIM$n 接码', 'pslot_tmp:${s.slotIndex}'),
              _TelegramButton('🔌 开启 SIM$n', 'pslot_on:${s.slotIndex}'),
            ]);
          } else {
            rows.add([
              _TelegramButton('⏹️ 关闭 SIM$n', 'pslot_off:${s.slotIndex}'),
            ]);
          }
        }
      }
      buffer.write('</blockquote>');
    }
    rows.add(const [
      _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list', style: 'primary'),
      _TelegramButton('🔄 刷新通道', 'cmd:readers'),
    ]);
    rows.add(_primaryNavRow('cards'));
    return _TelegramReply(buffer.toString().trimRight(), keyboard: rows);
  }

  Future<_TelegramReply> _buildGuardReply({String? header}) async {
    final settings = AppSettings();
    final session = _session ?? await _loadSession();
    final caps = await _dataGuard.capabilities();
    final capabilityText = caps.canEnforce
        ? '<code>🟢 可用</code>${[
            if (caps.telephonyApis) '特权 API',
            if (caps.root) 'Root',
          ].map((e) => ' <code>$e</code>').join()}'
        : '<code>🟡 不可用</code> <i>(需特权 API 或 Root，否则请手动关闭系统数据漫游)</i>';
    final lastError = _lastGuardResult?.error == null
        ? ''
        : ' (${_escapeHtml(_lastGuardResult!.error!)})';
    final badge = settings.dataGuardEnabled ? '🟢 已布防' : '⚪ 已关闭';
    final lines = <String>[
      if (header != null && header.isNotEmpty) ...[header, ''],
      '🛡️ <b>SimPilot · 流量卫士</b>  <code>$badge</code>',
      '<blockquote>'
          '🔒 <b>自动断流：</b>${settings.dataGuardEnabled ? '<code>🟢 已启用</code>' : '<code>⚪ 已关闭</code>'}\n'
          '🔄 <b>回主卡还原：</b>${settings.dataGuardRestoreOnRevert ? '<code>🟢 开启</code> <i>(按切卡前状态还原)</i>' : '<code>⚪ 关闭</code>'}\n'
          '⚡ <b>当前会话：</b>${session == null ? '<i>无临时会话</i>' : (session.guardEnforced ? '<code>🟢 已锁定订阅 ${session.guardSubscriptionId}</code>' : '<code>⚪ 未锁定</code>')}'
          '</blockquote>',
      '<blockquote>'
          '⚙️ <b>强制能力：</b>$capabilityText'
          '${_lastGuardResult != null ? '\n📊 <b>最近执行：</b>${_lastGuardResult!.enforced ? '🟢 已锁定移动数据 (${_lastGuardResult!.viaApi ? '特权 API' : 'Root'})' : '🟡 未强制$lastError'}' : ''}'
          '</blockquote>',
    ];
    return _TelegramReply(
      lines.join('\n'),
      keyboard: [
        _linkageSubTabRow('guard'),
        [
          _TelegramButton(
            settings.dataGuardEnabled ? '✅ 卫士已开' : '⚪ 卫士已关',
            'cmd:guard_toggle',
            style: settings.dataGuardEnabled ? 'success' : null,
          ),
          const _TelegramButton('🔒 锁定数据', 'cmd:guard_now', style: 'primary'),
        ],
        [
          _TelegramButton(
            settings.dataGuardRestoreOnRevert
                ? '✅ 回主卡自动还原数据：开'
                : '⚪ 回主卡自动还原数据：关',
            'cmd:guard_restore_toggle',
            style: settings.dataGuardRestoreOnRevert ? 'success' : null,
          ),
        ],
        _primaryNavRow('linkage'),
      ],
    );
  }

  /// Turns mobile data off right now, for the session's subscription when one is
  /// known, otherwise for the only active subscription.
  Future<String> _applyGuardNow() async {
    final session = _session ?? await _loadSession();
    var subId = session?.guardSubscriptionId ?? -1;
    if (subId < 0) {
      await _refreshCachedNetworkSnapshot();
      subId = (_networkStatus?.subscriptions ?? const <NetworkStatusSubscription>[])
          .map((s) => s.subscriptionId)
          .firstWhere((id) => id >= 0, orElse: () => -1);
    }
    if (subId < 0) {
      return '⚠️ 未找到可用订阅（无 SIM 或基带未上报），无法锁定移动数据。';
    }
    final result = await _dataGuard.lockdown(subId);
    _lastGuardResult = result;
    if (result.enforced) {
      return '🟢 已锁定关闭订阅 <code>$subId</code> 的移动数据'
          '（${result.viaApi ? '特权 API' : 'Root'}）。'
          '${result.before?.roamingEnabled == true ? '数据漫游已同步关闭。' : ''}';
    }
    return '⚠️ 未能自动关闭移动数据：'
        '${_escapeHtml(result.error ?? '当前构建无强制权限，请在系统设置中关闭数据漫游')}。';
  }

  /// `/location` shows the state; `/location <lat> <lng> [名称]` or
  /// `/location <lat>,<lng>[,<名称>]` injects.
  Future<_TelegramReply> _buildLocationReply(
    String argument, {
    String? header,
  }) async {
    final settings = AppSettings();
    if (argument.isEmpty) {
      final st = await locationStatus();
      final injecting = st['injecting'] == true;
      final lat = st['latitude'];
      final lng = st['longitude'];
      final label = st['label'];
      final providers = (st['providers'] as List<Object?>?) ?? const [];
      final safeProviders = providers.isEmpty
          ? '<i>无 (未激活测试 Provider)</i>'
          : '<code>${_escapeHtml(providers.join(' / '))}</code>';
      final safeLabel = label is String && label.isNotEmpty
          ? ' · <b>${_escapeHtml(label)}</b>'
          : '';
      final modeCode = '${st['mode'] ?? settings.mockLocationMode}';
      final modeDisplay = modeCode == 'shizuku' ? 'Shizuku' : '系统模拟';
      final badge = injecting ? '🟢 注入中' : '⚪ 真实GPS';
      final lines = <String>[
        if (header != null && header.isNotEmpty) ...[header, ''],
        '📍 <b>SimPilot · 虚拟定位</b>  <code>$badge</code>',
        '<blockquote>'
            '🛰️ <b>注入状态：</b>${injecting ? '<code>🟢 正在注入</code>$safeLabel' : '<code>⚪ 未注入</code>'}\n'
            '${injecting && lat is num && lng is num ? '🧭 <b>当前坐标：</b><code>${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}</code>\n' : ''}'
            '⚙️ <b>生效通道：</b>$safeProviders · <code>$modeDisplay</code>\n'
            '🛡️ <b>权限检测：</b><code>${st['isMockApp'] == true ? '🟢' : '⚪'} 模拟应用</code>  <code>${st['isShizukuAvailable'] == true ? '🟢' : '⚪'} Shizuku</code>\n'
            '🔀 <b>切卡策略：</b><code>${settings.mockLocationLinkageEnabled ? '🟢 自动注入' : '⚪ 关闭'}</code>  <code>${settings.mockLocationAutoRestore ? '🟢 回主卡恢复' : '⚪ 不恢复'}</code>'
            '</blockquote>',
        '💡 <i>发送</i> <code>/location 22.3193 114.1694 香港尖沙咀</code> <i>或点城市一键注入：</i>',
      ];
      bool isCity(String keyword) => injecting && '$label'.contains(keyword);
      return _TelegramReply(
        lines.join('\n'),
        keyboard: [
          _linkageSubTabRow('location'),
          [
            _TelegramButton(
              settings.mockLocationLinkageEnabled ? '✅ 切卡定位：开' : '⚪ 切卡定位：关',
              'cmd:location_link_toggle',
              style: settings.mockLocationLinkageEnabled ? 'success' : null,
            ),
            _TelegramButton(
              settings.mockLocationAutoRestore ? '✅ 回卡恢复：开' : '⚪ 回卡恢复：关',
              'cmd:location_restore_toggle',
              style: settings.mockLocationAutoRestore ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              isCity('香港') ? '✅ 🇭🇰 香港' : '🇭🇰 香港尖沙咀',
              'loc_preset:hk',
              style: isCity('香港') ? 'success' : null,
            ),
            _TelegramButton(
              isCity('伦敦') ? '✅ 🇬🇧 伦敦' : '🇬🇧 英国伦敦',
              'loc_preset:uk',
              style: isCity('伦敦') ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              isCity('新加坡') ? '✅ 🇸🇬 新加坡' : '🇸🇬 新加坡',
              'loc_preset:sg',
              style: isCity('新加坡') ? 'success' : null,
            ),
            _TelegramButton(
              isCity('纽约') ? '✅ 🇺🇸 纽约' : '🇺🇸 美国纽约',
              'loc_preset:us',
              style: isCity('纽约') ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              isCity('东京') ? '✅ 🇯🇵 东京' : '🇯🇵 日本东京',
              'loc_preset:jp',
              style: isCity('东京') ? 'success' : null,
            ),
            _TelegramButton(
              isCity('法兰克福') ? '✅ 🇩🇪 法兰克福' : '🇩🇪 法兰克福',
              'loc_preset:de',
              style: isCity('法兰克福') ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              '⚙️ 通道 · $modeDisplay',
              'cmd:location_mode_toggle',
              style: 'primary',
            ),
            if (injecting)
              const _TelegramButton('🛑 停止虚拟定位', 'cmd:location_stop', style: 'danger')
            else
              const _TelegramButton('🔄 刷新定位状态', 'cmd:location'),
          ],
          _primaryNavRow('linkage'),
        ],
      );
    }

    // Accept both "lat lng name" and "lat,lng,name".
    final parts = argument
        .replaceAll(',', ' ')
        .split(RegExp(r'\s+'))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    if (parts.length < 2) {
      return const _TelegramReply(
        '💡 用法：<code>/location &lt;纬度&gt; &lt;经度&gt; [地点名称]</code>\n'
        '示例：<code>/location 22.3193 114.1694 香港尖沙咀</code>',
      );
    }
    final lat = double.tryParse(parts[0]);
    final lng = double.tryParse(parts[1]);
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return const _TelegramReply(
        '⚠️ 经纬度必须是数字，例如 <code>/location 22.3193 114.1694</code>',
      );
    }
    if (lat < -90 || lat > 90) {
      return const _TelegramReply('⚠️ 纬度必须在 -90 到 90 之间。');
    }
    if (lng < -180 || lng > 180) {
      return const _TelegramReply('⚠️ 经度必须在 -180 到 180 之间。');
    }
    final label = parts.length > 2 ? parts.sublist(2).join(' ') : '远程指定位置';
    final ok = await applyManualLocation(
      latitude: lat,
      longitude: lng,
      label: label,
    );
    if (!ok) {
      return _TelegramReply(
        '🚨 <b>SimPilot · 虚拟定位注入失败</b>\n'
        '<blockquote>⚠️ 系统尚未授予模拟位置权限，且未检测到可用 Shizuku。\n'
        '<i>请前往「开发者选项 → 选择模拟位置信息应用」选择 SimPilot，或启动授权 Shizuku。</i></blockquote>',
        keyboard: [
          _linkageSubTabRow('location'),
          const [
            _TelegramButton('⬅️ 返回虚拟定位面板', 'cmd:location', style: 'primary'),
          ],
          _primaryNavRow('linkage'),
        ],
      );
    }
    await settings.setLastMockLocationRule('$lat, $lng, $label');
    return await _buildLocationReply(
      '',
      header:
          '🟢 已注入虚拟定位：<b>${_escapeHtml(label)}</b>（<code>${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}</code>）',
    );
  }

  Future<_TelegramReply> _selectProxyGroupByIndex(String rawIdx) async {
    final idx = int.tryParse(rawIdx);
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final groups = await _proxyLinkage.getSelectorGroups().catchError(
      (Object _) => const <ProxyGroupInfo>[],
    );
    if (idx == null || idx < 1 || idx > groups.length) {
      return await _buildProxyReply(header: '⚠️ 策略组序号无效，已刷新列表。');
    }
    final chosen = groups[idx - 1].name;
    await settings.setProxyTargetGroup(chosen);
    return await _buildProxyReply(
      page: 0,
      header: '✅ 目标策略组已切换为：<code>${_escapeHtml(chosen)}</code>',
    );
  }

  Future<_TelegramReply> _buildProxyReply({
    String? header,
    int page = 0,
  }) async {
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final conn = await _proxyLinkage.testConnection();
    final groups = conn.alive
        ? await _proxyLinkage.getSelectorGroups()
        : const <ProxyGroupInfo>[];
    final group = groups
        .where((g) => g.name == settings.proxyTargetGroup)
        .firstOrNull;
    final current = group?.now ??
        (conn.alive
            ? await _proxyLinkage.getCurrentNode(settings.proxyTargetGroup)
            : null);
    final connectionText = conn.alive
        ? '<code>🟢 ${_escapeHtml(conn.version ?? '已连接')}</code>'
        : (conn.error?.contains('unauthorized') == true
            ? '<code>🔴 未连接 (Secret 校验失败)</code>'
            : '<code>⚪ 未连接</code> <i>(请确认 FlClash / Mihomo 外部控制已开启)</i>');
    final curFlag = current != null && current.isNotEmpty
        ? '${_flagForProxyNode(current)} '
        : '';
    final linkedFlag = _lastLinkedProxyNode != null
        ? '${_flagForProxyNode(_lastLinkedProxyNode!)} '
        : '';
    final lines = <String>[
      if (header != null && header.isNotEmpty) ...[header, ''],
      '🌐 <b>SimPilot · 代理联动</b>  <code>${conn.alive ? '🟢' : '⚪'} ${_escapeHtml(_clipDisplay(settings.proxyTargetGroup, maxUnits: 10))}</code>',
      '<blockquote>'
          '🔀 <b>切卡策略：</b><code>${settings.proxyLinkageEnabled ? '🟢 自动联动' : '⚪ 已关闭'}</code>  <code>${settings.proxyAutoRestore ? '🟢 回主卡还原' : '⚪ 不还原'}</code>\n'
          '🔌 <b>控制器：</b><code>${_escapeHtml(settings.proxyControllerUrl)}</code> $connectionText\n'
          '🗂️ <b>目标策略组：</b><code>${_escapeHtml(settings.proxyTargetGroup)}</code>'
          '${conn.alive && group == null ? ' <i>(未找到该组)</i>' : ''}'
          '${current != null && current.isNotEmpty ? '\n🚀 <b>当前出口节点：</b>$curFlag<b>【${_escapeHtml(current)}】</b>' : ''}'
          '${_lastLinkedProxyNode != null ? '\n⚡ <b>会话联动节点：</b>$linkedFlag<b>${_escapeHtml(_lastLinkedProxyNode!)}</b>' : ''}'
          '</blockquote>',
    ];

    final groupRows = <List<_TelegramButton>>[];
    if (groups.length > 1) {
      final grpBtns = <_TelegramButton>[];
      for (var i = 0; i < min(6, groups.length); i++) {
        final g = groups[i];
        final isTarget = g.name == settings.proxyTargetGroup;
        grpBtns.add(
          _TelegramButton(
            _buttonWithClippedLabel(
              isTarget ? '✅ ' : '🗂️ ',
              g.name,
              totalMaxUnits: 14,
            ),
            'pgrp:${i + 1}',
            style: isTarget ? 'primary' : null,
          ),
        );
      }
      for (var k = 0; k < grpBtns.length; k += 2) {
        groupRows.add(grpBtns.sublist(k, min(k + 2, grpBtns.length)));
      }
    }

    final nodeRows = <List<_TelegramButton>>[];
    if (group != null && group.all.isNotEmpty) {
      const pageSize = 8;
      final totalPages = (group.all.length + pageSize - 1) ~/ pageSize;
      final safePage = page.clamp(0, max(0, totalPages - 1)).toInt();
      final start = safePage * pageSize;
      final end = min(start + pageSize, group.all.length);
      lines.add('<blockquote><b>🚀 策略组节点</b>  <code>第 ${safePage + 1}/$totalPages 页 · 共 ${group.all.length} 个</code>');
      final nodeBtns = <_TelegramButton>[];
      for (var idx = start; idx < end; idx++) {
        final nodeName = group.all[idx];
        final isCur = current == nodeName;
        final nFlag = _flagForProxyNode(nodeName);
        final idxLabel = (idx + 1).toString().padLeft(2, '0');
        lines.add(
          isCur
              ? '<code>$idxLabel</code> 🟢 $nFlag <b>【${_escapeHtml(nodeName)}】</b> <code>🟢当前出口</code>'
              : '<code>$idxLabel</code> ⚪ $nFlag <code>${_escapeHtml(nodeName)}</code>',
        );
        nodeBtns.add(
          _TelegramButton(
            _buttonWithClippedLabel(
              isCur ? '✅#${idx + 1} ' : '$nFlag#${idx + 1} ',
              nodeName,
              totalMaxUnits: 14,
            ),
            'pnode:${idx + 1}',
            style: isCur ? 'success' : null,
          ),
        );
      }
      lines.add('</blockquote>');
      for (var k = 0; k < nodeBtns.length; k += 2) {
        nodeRows.add(nodeBtns.sublist(k, min(k + 2, nodeBtns.length)));
      }
      if (totalPages > 1) {
        nodeRows.add([
          if (safePage > 0)
            _TelegramButton('⬅️ 上一页', 'ppage:${safePage - 1}'),
          if (safePage < totalPages - 1)
            _TelegramButton('下一页 ➡️', 'ppage:${safePage + 1}'),
        ]);
      }
    }

    final bindings = settings.proxyCustomRules;
    if (bindings.isNotEmpty) {
      lines.add('<blockquote><b>🔗 单卡专属节点绑定</b>');
      bindings.forEach((key, node) {
        final shown = key.length > 12
            ? '${key.substring(0, 6)}…${key.substring(key.length - 4)}'
            : key;
        final nFlag = _flagForProxyNode(node);
        lines.add('🔗 <code>${_escapeHtml(shown)}</code> ➔ $nFlag <b>${_escapeHtml(node)}</b>');
      });
      lines.add('</blockquote>');
    }
    lines.add('💡 <i>配置入口：App「3D 联动 → 代理联动」页；FlClash / Mihomo 侧需开启「外部控制」。</i>');
    return _TelegramReply(
      lines.join('\n'),
      keyboard: [
        _linkageSubTabRow('proxy'),
        [
          _TelegramButton(
            settings.proxyLinkageEnabled ? '✅ 代理已开' : '⚪ 代理已关',
            'cmd:proxy_toggle',
            style: settings.proxyLinkageEnabled ? 'success' : null,
          ),
          _TelegramButton(
            settings.proxyAutoRestore ? '✅ 回卡还原：开' : '⚪ 回卡还原：关',
            'cmd:proxy_restore_toggle',
            style: settings.proxyAutoRestore ? 'success' : null,
          ),
        ],
        ...groupRows,
        ...nodeRows,
        const [
          _TelegramButton('🔄 刷新控制器与节点', 'cmd:proxy'),
        ],
        _primaryNavRow('linkage'),
      ],
    );
  }

  Future<_TelegramReply> _applyLocationPresetCode(String presetCode) async {
    const presets = <String, (double, double, String)>{
      'hk': (22.3193, 114.1694, '香港尖沙咀'),
      'uk': (51.5074, -0.1278, '英国伦敦'),
      'sg': (1.2839, 103.8515, '新加坡滨海湾'),
      'us': (40.7580, -73.9855, '美国纽约'),
      'jp': (35.6812, 139.7671, '日本东京'),
      'de': (50.1109, 8.6821, '德国法兰克福'),
    };
    final entry = presets[presetCode.toLowerCase()];
    if (entry == null) {
      return await _buildLocationReply('');
    }
    return await _buildLocationReply('${entry.$1} ${entry.$2} ${entry.$3}');
  }

  Future<_TelegramReply> _switchProxyNode(
    String rawArgument, {
    bool returnFullPanel = false,
    int page = 0,
  }) async {
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final group = settings.proxyTargetGroup;
    if (!settings.proxyLinkageEnabled) {
      return _TelegramReply(
        '🌐 <b>SimPilot · 代理联动未启用</b>\n<blockquote>💡 请先在代理联动面板开启自动联动后再切换出口节点。</blockquote>',
        keyboard: [
          _linkageSubTabRow('proxy'),
          const [_TelegramButton('🌐 打开代理联动面板', 'cmd:proxy', style: 'primary')],
          _primaryNavRow('linkage'),
        ],
      );
    }
    if (rawArgument.isEmpty) {
      return await _buildProxyReply(
        header: '💡 用法：<code>/proxy_node &lt;序号或名称&gt;</code>',
      );
    }
    final info = await _proxyLinkage.getGroup(group);
    if (info == null) {
      return _TelegramReply(
        '⚠️ 未找到策略组【<code>${_escapeHtml(group)}</code>】，请检查外部控制器状态或发送 <code>/proxy_group &lt;名称&gt;</code>。',
        keyboard: [
          _linkageSubTabRow('proxy'),
          const [_TelegramButton('🔄 刷新代理联动', 'cmd:proxy', style: 'primary')],
          _primaryNavRow('linkage'),
        ],
      );
    }
    String? node = info.all.where((n) => n == rawArgument).firstOrNull;
    final index = int.tryParse(rawArgument);
    if (node == null && index != null && index >= 1 && index <= info.all.length) {
      node = info.all[index - 1];
    }
    node ??= info.all
        .where((n) => n.toLowerCase().contains(rawArgument.toLowerCase()))
        .firstOrNull;
    if (node == null) {
      final listed = info.all.take(8).toList();
      return _TelegramReply(
        '⚠️ 在【<code>${_escapeHtml(group)}</code>】中未找到匹配「${_escapeHtml(rawArgument)}」的节点：\n'
        '${listed.map((n) => '• ${_flagForProxyNode(n)} <code>${_escapeHtml(n)}</code>').join('\n')}',
        keyboard: [
          _linkageSubTabRow('proxy'),
          const [_TelegramButton('⬅️ 返回代理联动面板', 'cmd:proxy', style: 'primary')],
          _primaryNavRow('linkage'),
        ],
      );
    }
    final result = await _proxyLinkage.selectNode(group, node);
    if (result.success) {
      _lastLinkedProxyNode = node;
    }
    final nFlag = _flagForProxyNode(node);
    if (returnFullPanel) {
      return await _buildProxyReply(
        page: page,
        header: result.success
            ? '✅ 已将【<code>${_escapeHtml(group)}</code>】出口切换至：$nFlag <b>【${_escapeHtml(node)}】</b>'
            : '🚨 切换失败：<code>${_escapeHtml(result.error ?? 'unknown')}</code>',
      );
    }
    return _TelegramReply(
      result.success
          ? '✅ 已将【<code>${_escapeHtml(group)}</code>】切换至节点：$nFlag <b>【${_escapeHtml(node)}】</b>'
          : '🚨 切换失败：<code>${_escapeHtml(result.error ?? 'unknown')}</code>',
      keyboard: [
        _linkageSubTabRow('proxy'),
        const [
          _TelegramButton('⬅️ 返回代理联动面板', 'cmd:proxy', style: 'primary'),
        ],
        _primaryNavRow('linkage'),
      ],
    );
  }

  /// Where the SMS path actually goes: this answers "my CF tunnel is configured
  /// where?" from the bot, instead of leaving it to the app UI only.
  Future<_TelegramReply> _buildTunnelReply({String? prefixHeader}) async {
    final config = await _smsRelay.loadConfiguration();
    final history = await _smsRelay.loadHistory().catchError(
      (_) => const <SmsHistoryEntry>[],
    );
    final delivered = history.where((h) => h.delivered).length;
    final failed = history.length - delivered;
    final modeLabel = switch (config.mode) {
      SmsRelayMode.cfWorker => 'Cloudflare 加密隧道（Web 接码）',
      SmsRelayMode.telegram => 'Telegram Bot 直推',
      _ => 'Webhook 签名回调',
    };
    String mask(String? value) {
      if (value == null || value.isEmpty) return '未配置';
      if (value.length <= 8) return value;
      return '${value.substring(0, 6)}…${value.substring(value.length - 4)}';
    }

    final cfWebAppUrl = await _resolveCfMiniAppUrl(config);
    final badge = config.enabled ? '🟢 ONLINE' : '⚪ OFF';
    final lines = <String>[
      if (prefixHeader != null && prefixHeader.isNotEmpty) ...[
        prefixHeader,
        '',
      ],
      '🔐 <b>SimPilot · 接码通道</b>  <code>$badge</code>',
      '<blockquote>',
      '📡 <b>转发模式：</b><b>$modeLabel</b>  <code>${config.enabled ? '🟢 已启用' : '⚪ 未启用'}</code>',
    ];
    if (config.mode == SmsRelayMode.cfWorker) {
      lines
        ..add('☁️ <b>Worker 节点：</b><code>${_escapeHtml(config.endpoint ?? '未配置')}</code>')
        ..add('🆔 <b>通道 ID：</b><code>${_escapeHtml(mask(config.cfChannelId))}</code>')
        ..add('🔑 <b>端到端密钥：</b>${config.cfTokenConfigured ? '<code>🟢 已配置</code> <i>(硬件加密存储)</i>' : '<code>⚪ 未配置</code>'}');
    } else if (config.mode == SmsRelayMode.telegram) {
      lines.add('💬 <b>目标会话：</b><code>${_escapeHtml(mask(config.telegramChatId))}</code>');
    } else {
      lines
        ..add('🌐 <b>回调地址：</b><code>${_escapeHtml(config.endpoint ?? '未配置')}</code>')
        ..add('🔑 <b>签名密钥：</b>${config.webhookTokenConfigured ? '<code>🟢 已配置</code>' : '<code>⚪ 未配置</code>'}');
    }
    lines.add('</blockquote>');

    final telemetryLines = <String>[
      '📊 <b>投递统计：</b><code>🟢 已送达 $delivered 条</code>  <code>${failed > 0 ? '🟡' : '⚪'} 待补发 $failed 条</code>',
    ];
    if (config.lastDeliveryAtMillis != null) {
      final at = DateTime.fromMillisecondsSinceEpoch(
        config.lastDeliveryAtMillis!,
      );
      telemetryLines.add(
        '🕒 <b>最近投递：</b><code>${at.month.toString().padLeft(2, '0')}-'
        '${at.day.toString().padLeft(2, '0')} '
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}</code>',
      );
    }
    if (config.lastDeliveryError != null) {
      telemetryLines.add('🚨 <b>最近错误：</b><code>${_escapeHtml(config.lastDeliveryError!)}</code>');
    }
    lines
      ..add('<blockquote>${telemetryLines.join('\n')}</blockquote>')
      ..add('💡 <i>配置位置：App「通信接码 → 短信接码与远控」页。</i>');
    return _TelegramReply(
      lines.join('\n'),
      keyboard: [
        _commsSubTabRow('tunnel'),
        if (cfWebAppUrl != null)
          [
            _TelegramButton.webApp(
              '🔐 打开 Web 接码舱',
              cfWebAppUrl,
              style: 'success',
            ),
          ],
        [
          _TelegramButton(
            '📨 补发未送达短信',
            'cmd:retry_sms',
            style: failed > 0 ? 'primary' : null,
          ),
          const _TelegramButton('🔄 刷新通道', 'cmd:tunnel'),
        ],
        _primaryNavRow('comms'),
      ],
    );
  }

  Future<_TelegramReply> _buildRecentSmsReply() async {
    final history = await _smsRelay.loadHistory().catchError(
      (Object _) => const <SmsHistoryEntry>[],
    );
    final sorted = history.toList()
      ..sort((a, b) => b.receivedAtMillis.compareTo(a.receivedAtMillis));
    final cfWebAppUrl = await _resolveCfMiniAppUrl();

    final buf = StringBuffer()
      ..writeln('📩 <b>SimPilot · 最近收码</b>  <code>共 ${sorted.length} 条</code>');
    final otpButtons = <List<_TelegramButton>>[];
    if (sorted.isEmpty) {
      buf.write('<blockquote>⚪ <i>当前暂无本机接收到的历史短信记录。</i></blockquote>');
    } else {
      for (var i = 0; i < min(5, sorted.length); i++) {
        final item = sorted[i];
        final dt = item.receivedAtMillis > 0
            ? DateTime.fromMillisecondsSinceEpoch(item.receivedAtMillis)
            : null;
        final timeStr = dt == null
            ? '—'
            : '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
              '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
        final otp = (item.otp != null && item.otp!.trim().isNotEmpty)
            ? item.otp!.trim()
            : _extractOtpFromSmsBody(item.body);
        final carrierTag = (item.carrierName != null && item.carrierName!.trim().isNotEmpty)
            ? ' <code>${_escapeHtml(item.carrierName!.trim())}</code>'
            : (item.slotIndex != null ? ' <code>SIM ${item.slotIndex! + 1}</code>' : '');
        final statusOrb = item.delivered ? '🟢' : '🟡';
        final singleBody = item.body.replaceAll(RegExp(r'\s+'), ' ').trim();
        final preview = _shortAlias(singleBody, maxLen: 78);
        buf
          ..writeln('<blockquote>')
          ..writeln('$statusOrb <b>${_escapeHtml(item.sender)}</b>$carrierTag  <code>$timeStr</code>');
        if (otp != null) {
          final pureDigits = stripOtpPrefix(otp);
          buf.writeln(
            '🔑 <b>验证码舱：[ ${_escapeHtml(_formatSplitOtpPreview(otp))} ]</b>  <code>${_escapeHtml(pureDigits)}</code>',
          );
        }
        buf
          ..writeln('<i>${_escapeHtml(preview)}</i>')
          ..writeln('</blockquote>');
        if (otp != null && otp.length <= 64 && otpButtons.length < 4) {
          final copyDigits = stripOtpPrefix(otp);
          otpButtons.add([
            _TelegramButton.copy(
              '🔑 复制验证码 · $copyDigits (${_clipDisplay(item.sender, maxUnits: 8)})',
              copyDigits,
              style: 'success',
            ),
          ]);
        }
      }
    }
    return _TelegramReply(
      buf.toString().trimRight(),
      keyboard: [
        _commsSubTabRow('sms_recent'),
        ...otpButtons,
        [
          const _TelegramButton('📨 补发短信', 'cmd:retry_sms'),
          const _TelegramButton('🔄 刷新收码', 'cmd:sms_recent'),
          if (cfWebAppUrl != null)
            _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl),
        ],
        _primaryNavRow('comms'),
      ],
    );
  }

  Future<_TelegramReply> _executeTelegramCommand(
    String name,
    String argument,
  ) async {
    try {
      switch (name) {
        case 'start':
        case 'help':
        case 'menu':
          final st = await status();
          final cfWebAppUrl = await _resolveCfMiniAppUrl();
          return _TelegramReply(
            '💠 <b>SimPilot · 远控总控台</b>  <code>🟢 ONLINE</code>\n'
            '${_formatStatus(st)}\n'
            '<blockquote expandable>💡 <i>展开查看扫码写卡与指令速查</i>\n'
            '📷 <b>扫码写卡：</b>直发二维码图片或粘贴 <code>LPA:1\$...</code>\n'
            '⚡ <b>快捷切卡：</b><code>/use_temp 序号</code> (5分接码) · <code>/back</code> (回主卡)\n'
            '🛡️ <b>安全删卡：</b><code>/delete 序号</code> (二步确认防误删)</blockquote>',
            keyboard: _mainMenuKeyboard(cfWebAppUrl: cfWebAppUrl),
          );
        case 'list':
          return await _buildListReply();
        case 'status':
          final st = await status();
          final cfWebAppUrl = await _resolveCfMiniAppUrl();
          final gwBadge = st['gateway'] == 'running' ? '🟢 ONLINE' : '⚪ STOPPED';
          return _TelegramReply(
            '🛰️ <b>SimPilot · 基带态势</b>  <code>$gwBadge</code>\n'
            '${_formatStatus(st)}',
            keyboard: [
              _linkageSubTabRow('status'),
              [
                const _TelegramButton('📡 重搜基站', 'cmd:kick', style: 'primary'),
                const _TelegramButton('🏠 切回主卡', 'cmd:back'),
                if (cfWebAppUrl != null)
                  _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl, style: 'success')
                else
                  const _TelegramButton('🔄 刷新态势', 'cmd:status'),
              ],
              _primaryNavRow('linkage'),
            ],
          );
        case 'default':
          try {
            final result = await setDefaultProfile();
            return await _buildListReply(
              prefixHeader:
                  '⭐ 默认回滚主卡已设定为：【<b>${_escapeHtml('${result['defaultProfile']}')}</b>】（尾号 <code>${_escapeHtml('${result['iccidSuffix']}')}</code>）。',
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'exactly_one_profile_must_be_enabled') {
              return const _TelegramReply(
                '⚠️ <b>SimPilot · 无法设定默认主卡</b>\n'
                '<blockquote>💡 当前芯片暂无已激活的 eSIM，无法设为默认主卡。\n<i>请先在卡片矩阵中启用一张卡片，再将其设为主卡。</i></blockquote>',
                keyboard: [
                  [
                    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'use':
        case 'use_temp':
          final isTemp = name == 'use_temp';
          if (argument.isEmpty) {
            return await _buildListReply(
              prefixHeader: '💡 请从下方卡片矩阵点击要切换的 eSIM 卡位：',
            );
          }
          final slotIndex = int.tryParse(argument);
          String targetSelector = argument;
          if (slotIndex != null) {
            final rawProfiles = await _profiles.listProfiles();
            if (slotIndex < 1 || slotIndex > rawProfiles.length) {
              return _TelegramReply(
                '⚠️ 卡位序号 <code>#$slotIndex</code> 无效（当前共 ${rawProfiles.length} 张卡），请从卡片矩阵选择：',
                keyboard: const [
                  [_TelegramButton('💠 打开卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            targetSelector = rawProfiles[slotIndex - 1].iccid;
          }
          try {
            unawaited(
              _sendTelegramText(
                isTemp
                    ? '⚡ SimPilot · 已下发 5 分钟临时接码切卡指令（到期自动切回默认主卡）...'
                    : '📌 SimPilot · 已向 eUICC 芯片下发持久切卡指令...',
              ).catchError((Object _) {}),
            );
            final result = await switchProfile(
              targetSelector,
              duration: isTemp ? sessionDuration : null,
            );
            final safeTarget = _escapeHtml('${result['target'] ?? ''}');
            if (result['state'] == 'already_active') {
              return _TelegramReply(
                '🟢 【<b>$safeTarget</b>】当前已处于激活状态，无需重复切换。',
                keyboard: const [
                  [
                    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                    _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                  ],
                ],
              );
            }
            return _TelegramReply(
              isTemp
                  ? '⚡ <b>SimPilot · 临时接码切卡执行中</b>  <code>5 MIN</code>\n'
                        '<blockquote>🟢 <b>目标卡片：</b>正在临时切换至：【<b>$safeTarget</b>】\n'
                        '⏱️ <b>自动回滚：</b>5 分钟后将自动切回默认主卡\n'
                        '📡 <b>基带状态：</b><i>正在等待漫游搜网驻留，挂上基站后将自动推送通知</i></blockquote>'
                  : '📌 <b>SimPilot · 持久切卡执行中</b>  <code>PERSISTENT</code>\n'
                        '<blockquote>🟢 <b>目标卡片：</b>正在切换至：【<b>$safeTarget</b>】\n'
                        '📡 <b>基带状态：</b><i>正在等待漫游搜网驻留，挂上基站后将自动推送通知</i></blockquote>',
              keyboard: const [
                [
                  _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                  _TelegramButton('📡 重搜基站', 'cmd:kick'),
                ],
                [
                  _TelegramButton('🏠 立即切回主卡', 'cmd:back'),
                  _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                ],
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'waiting_for_baseband') {
              return const _TelegramReply(
                '📡 <b>SimPilot · 基带搜网握手中</b>\n'
                '<blockquote>🟡 上一次切卡仍在等待漫游驻网（通常需 15~60 秒），请稍候或强制切回主卡。</blockquote>',
                keyboard: [
                  [
                    _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                    _TelegramButton('🏠 强制切回主卡', 'cmd:back'),
                  ],
                ],
              );
            }
            if (e.code == 'no_active_profile_to_revert') {
              return _TelegramReply(
                '⚠️ <b>SimPilot · 缺少回滚主卡</b>\n'
                '<blockquote>💡 当前芯片暂无已激活的卡，且尚未绑定默认回滚主卡，无法在 5 分钟后自动回滚。\n<i>可点击下方按钮直接以「持久切卡」启用该卡：</i></blockquote>',
                keyboard: [
                  if (slotIndex != null)
                    [
                      _TelegramButton(
                        '📌 直接持久启用此卡 (#$slotIndex)',
                        'use:$slotIndex',
                        style: 'primary',
                      ),
                    ],
                  const [
                    _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            if (e.code == 'switch_in_progress') {
              return const _TelegramReply('🟡 当前已有切卡指令正在执行中，请稍候...');
            }
            if (e.code == 'default_profile_reader_mismatch') {
              return const _TelegramReply(
                '⚠️ <b>SimPilot · 跨卡槽主卡校验拦截</b>\n'
                '<blockquote>🚨 默认回滚主卡位于其他物理卡槽。\n<i>请先在当前卡槽设一张默认主卡，或切换回原物理卡槽后再操作。</i></blockquote>',
                keyboard: [
                  [
                    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                  ],
                ],
              );
            }
            if (e.code == 'profile_switch_cooldown') {
              final retrySelector = slotIndex != null ? '$slotIndex' : argument;
              final retryCallback = '${isTemp ? "use_temp" : "use"}:$retrySelector';
              final canUseRetryCallback =
                  utf8.encode(retryCallback).length <=
                  _TelegramReply.maxCallbackDataBytes;
              return _TelegramReply(
                '⏳ <b>SimPilot · 芯片硬件复位冷却中</b>\n'
                '<blockquote>🟡 eUICC 刚完成一次切卡复位，请等待约 5 秒后再试。</blockquote>',
                keyboard: [
                  [
                    if (canUseRetryCallback)
                      _TelegramButton(
                        '🔄 重试切换 (${_shortAlias(retrySelector, maxLen: 16)})',
                        retryCallback,
                        style: 'primary',
                      )
                    else
                      const _TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'rename':
          final parts = argument.trim().split(RegExp(r'\s+'));
          if (parts.length < 2) {
            return const _TelegramReply(
              '✏️ <b>SimPilot · 修改卡片备注名用法</b>\n'
              '<blockquote>💡 发送 <code>/rename &lt;序号或原名称&gt; &lt;新名称&gt;</code>\n'
              '<i>示例：</i><code>/rename 2 英国主力 +44</code></blockquote>',
              keyboard: [
                [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
              ],
            );
          }
          final selector = parts.first;
          final newName = argument.trim().substring(selector.length).trim();
          final renamed = await renameProfile(selector, newName);
          return await _buildListReply(
            prefixHeader:
                '✅ 卡片【${_escapeHtml('${renamed['oldAlias']}')}】已成功重命名为：【${_escapeHtml('${renamed['newAlias']}')}】',
          );
        case 'keepalive':
          if (argument.trim().isEmpty) {
            return await _buildKeepAliveReply();
          }
          final kaParts = argument.trim().split(RegExp(r'\s+'));
          if (kaParts.first.toLowerCase() == 'sms' && kaParts.length >= 2) {
            return await _handleTelegramKeepAliveSms(kaParts[1]);
          }
          if (kaParts.first.toLowerCase() == 'done' && kaParts.length >= 2) {
            return await _handleTelegramKeepAliveDone(
              kaParts[1],
              dateArg: kaParts.length >= 3 ? kaParts[2] : null,
            );
          }
          final kaSelector = kaParts.first;
          final kaArg = kaParts.length > 1 ? kaParts[1].toLowerCase() : '90';
          final days = (kaArg == 'off' || kaArg == '0' || kaArg == 'stop')
              ? 0
              : (int.tryParse(kaArg) ?? 90);
          final res = await setKeepAliveRule(kaSelector, intervalDays: days);
          final safeTarget = _escapeHtml('${res['target'] ?? ''}');
          final msg = days <= 0
              ? '⚪ 已关闭【<b>$safeTarget</b>】的定时保号规则。'
              : '🟢 已为【<b>$safeTarget</b>】设置每 ${res['intervalDays']} 天自动切卡驻网保号。';
          return await _buildKeepAliveReply(prefixHeader: msg);
        case 'vowifi':
          return await _handleTelegramVoWifiCommand('vowifi', argument);
        case 'vowifi_check':
          return await _handleTelegramVoWifiCommand('vowifi_check', '');
        case 'vowifi_logs':
          return await _handleTelegramVoWifiCommand('vowifi', 'logs');
        case 'vowifi_on':
          return await _handleTelegramVoWifiCommand('vowifi_on', argument);
        case 'vowifi_off':
          return await _handleTelegramVoWifiCommand('vowifi_off', argument);
        case 'vowifisms':
          return await _handleTelegramVoWifiSms(argument);
        case 'ussd':
        case 'vowifiussd':
          return await _handleTelegramVoWifiUssd(argument);
        case 'ledger':
          return await _buildTelegramLedgerReply();
        case 'vault':
          return await _buildVaultReply();
        case 'bindings':
          return await _buildBindingsReply();
        case 'sms':
        case 'sms_recent':
          return await _buildRecentSmsReply();
        case 'keepalive_now':
          if (argument.trim().isEmpty) {
            return await _buildKeepAliveReply();
          }
          unawaited(
            _sendTelegramText('⏱️ SimPilot · 正在启动立即保号：切至目标卡驻网 3 分钟后自动切回主卡...')
                .catchError((Object _) {}),
          );
          final Map<String, Object?> kaNow;
          try {
            kaNow = await runKeepAliveNow(argument.trim());
          } on RemoteGatewayException catch (e) {
            if (e.code == 'keepalive_restore_failed') {
              return const _TelegramReply(
                '⚠️ 目标卡已处于启用状态，但恢复原读卡器/芯片失败，请手动检查当前卡槽与芯片状态。',
                keyboard: [
                  [
                    _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                  ],
                ],
              );
            }
            rethrow;
          }
          final safeKaTarget = _escapeHtml('${kaNow['target'] ?? ''}');
          if (kaNow['state'] == 'already_active') {
            return _TelegramReply(
              '🟢 目标卡【<b>$safeKaTarget</b>】已处于激活状态，无需切换，已恢复原读卡器/芯片状态。',
              keyboard: const [
                [
                  _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                  _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                ],
              ],
            );
          }
          return _TelegramReply(
            '🛡️ <b>SimPilot · 保号驻网已启动</b>  <code>3 MIN DWELL</code>\n'
            '<blockquote>🟢 <b>目标卡片：</b>【<b>$safeKaTarget</b>】\n'
            '⏱️ <i>系统正在等待漫游基站注册，并将在 3 分钟后自动切回默认主卡。</i></blockquote>',
            keyboard: const [
              [
                _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                _TelegramButton('🏠 立即切回主卡', 'cmd:back'),
              ],
            ],
          );
        case 'keepalive_chip':
          if (argument.trim().isEmpty) {
            return await _buildKeepAliveReply();
          }
          try {
            final sel = await selectReader(argument.trim());
            return await _buildKeepAliveReply(
              prefixHeader:
                  '🔀 已切换通道至：【<b>${_escapeHtml('${sel['name']}')}</b>】 <code>${_escapeHtml('${sel['id']}')}</code>',
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'estk_chip_unavailable') {
              return const _TelegramReply(
                '⚠️ 当前卡片不支持切换到目标芯片（可能为单芯片卡或副芯片未响应），已保留原有通道。',
                keyboard: [
                  [
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'readers':
          return await _buildReadersReply();
        case 'reader':
          if (argument.trim().isEmpty) {
            return await _buildReadersReply();
          }
          try {
            final sel = await selectReader(argument.trim());
            return await _buildListReply(
              prefixHeader:
                  '🔀 已切换当前活动读卡器为：【${_escapeHtml('${sel['name']}')}】(<code>${_escapeHtml('${sel['id']}')}</code>)',
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'estk_chip_unavailable') {
              return const _TelegramReply(
                '⚠️ 当前卡片不支持切换到目标芯片（可能为单芯片卡或副芯片未响应），已保留原有通道。',
                keyboard: [
                  [
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
                    _TelegramButton('💠 返回卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'retry_sms':
          final count = await _retryFailedSms(automatic: false);
          return await _buildTunnelReply(
            prefixHeader: count > 0
                ? '🟢 已成功补发 <code>$count</code> 条之前未送达的短信。'
                : '⚪ 当前没有待补发的失败短信记录。',
          );
        case 'guard':
          return await _buildGuardReply();
        case 'guard_toggle':
          final guardSettings = AppSettings();
          await guardSettings.setDataGuardEnabled(!guardSettings.dataGuardEnabled);
          return await _buildGuardReply(
            header: guardSettings.dataGuardEnabled ? '🟢 流量卫士已启用' : '⚪ 流量卫士已关闭',
          );
        case 'guard_restore_toggle':
          final guardRestoreSettings = AppSettings();
          await guardRestoreSettings.setDataGuardRestoreOnRevert(
            !guardRestoreSettings.dataGuardRestoreOnRevert,
          );
          return await _buildGuardReply(
            header: guardRestoreSettings.dataGuardRestoreOnRevert
                ? '🟢 已开启切回主卡后自动还原数据状态'
                : '⚪ 已关闭切回主卡后自动还原数据状态',
          );
        case 'guard_now':
          final applied = await _applyGuardNow();
          return await _buildGuardReply(header: applied);
        case 'proxy':
          return await _buildProxyReply();
        case 'proxy_toggle':
          final proxySettings = AppSettings();
          await proxySettings.setProxyLinkageEnabled(
            !proxySettings.proxyLinkageEnabled,
          );
          return await _buildProxyReply(
            header: proxySettings.proxyLinkageEnabled
                ? '🟢 代理联动已启用'
                : '⚪ 代理联动已关闭',
          );
        case 'proxy_restore_toggle':
          final proxyRestoreSettings = AppSettings();
          await proxyRestoreSettings.setProxyAutoRestore(
            !proxyRestoreSettings.proxyAutoRestore,
          );
          return await _buildProxyReply(
            header: proxyRestoreSettings.proxyAutoRestore
                ? '🟢 已开启切回主卡后自动还原代理节点'
                : '⚪ 已关闭切回主卡后自动还原代理节点',
          );
        case 'proxy_group':
          if (argument.trim().isEmpty) {
            return await _buildProxyReply(
              header: '💡 用法：<code>/proxy_group &lt;策略组名&gt;</code>，例如 <code>/proxy_group PROXY</code>',
            );
          }
          await AppSettings().setProxyTargetGroup(argument.trim());
          return await _buildProxyReply(
            header: '🟢 目标策略组已设为：<code>${_escapeHtml(argument.trim())}</code>',
          );
        case 'proxy_node':
          return await _switchProxyNode(argument.trim());
        case 'location':
          return await _buildLocationReply(argument.trim());
        case 'location_stop':
          await stopMockLocation();
          return await _buildLocationReply(
            '',
            header: '⚪ 已停止虚拟定位，系统 GPS 已恢复真实位置。',
          );
        case 'location_link_toggle':
          final locSettings = AppSettings();
          await locSettings.setMockLocationLinkageEnabled(
            !locSettings.mockLocationLinkageEnabled,
          );
          return await _buildLocationReply(
            '',
            header: locSettings.mockLocationLinkageEnabled
                ? '🟢 已开启切卡自动注入虚拟定位'
                : '⚪ 已关闭切卡自动注入虚拟定位',
          );
        case 'location_restore_toggle':
          final locRestoreSettings = AppSettings();
          await locRestoreSettings.setMockLocationAutoRestore(
            !locRestoreSettings.mockLocationAutoRestore,
          );
          return await _buildLocationReply(
            '',
            header: locRestoreSettings.mockLocationAutoRestore
                ? '🟢 已开启切回主卡后自动恢复真实 GPS'
                : '⚪ 已关闭切回主卡后自动恢复真实 GPS',
          );
        case 'location_mode_toggle':
          final locModeSettings = AppSettings();
          final nextMode =
              locModeSettings.mockLocationMode == 'shizuku' ? 'system' : 'shizuku';
          await locModeSettings.setMockLocationMode(nextMode);
          return await _buildLocationReply(
            '',
            header:
                '⚙️ 虚拟定位注入通道已切换为：<code>${nextMode == 'shizuku' ? 'Shizuku' : '系统模拟'}</code>',
          );
        case 'tunnel':
          return await _buildTunnelReply();
        case 'announce':
          return await _executeTelegramAnnouncement(argument);
        case 'back':
          try {
            unawaited(
              _sendTelegramText('🏠 SimPilot · 正在切回默认主卡...')
                  .catchError((Object _) {}),
            );
            final result = await revertProfile();
            return _TelegramReply(
              '🏠 <b>SimPilot · 已切回默认主卡</b>  <code>REVERTED</code>\n'
              '<blockquote>🟢 <b>当前驻网卡片：</b>【<b>${_escapeHtml('${result['profile']}')}</b>】</blockquote>',
              keyboard: [
                const [
                  _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                  _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                ],
                _primaryNavRow('cards'),
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'default_profile_reader_mismatch') {
              return const _TelegramReply(
                '⚠️ 未在当前卡槽找到默认主卡，请检查是否已更换物理卡或先切换至原卡槽。',
                keyboard: [
                  [
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'kick':
          unawaited(_profiles.accelerateNetworkSearch().catchError((Object _) => false));
          return const _TelegramReply(
            '📡 <b>SimPilot · 基带重搜已下发</b>  <code>RF KICK</code>\n'
            '<blockquote>⚡ 已向基带下发快速重搜与射频复位指令，正在加速漫游网络握手...</blockquote>',
            keyboard: [
              [
                _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                _TelegramButton('🏠 切回主卡', 'cmd:back'),
              ],
            ],
          );
        case 'download':
          if (argument.isEmpty) {
            return _TelegramReply(
              '📥 <b>SimPilot · 远程下卡说明</b>  <code>SAFE WRITE</code>\n'
              '<blockquote>'
              '📷 <b>二维码直写：</b>直接在聊天框发送 eSIM 二维码图片，自动离线解码并写入芯片\n'
              '🔑 <b>激活码直写：</b>直接粘贴发送 <code>LPA:1\$smdp地址\$匹配码</code> 文本激活码\n'
              '🛡️ <b>安全策略：</b><i>面板已隐藏一键写测试卡按钮，防止误触消耗芯片 NVRAM</i>'
              '</blockquote>',
              keyboard: [
                const [
                  _TelegramButton('🗄️ 囤卡保险箱', 'cmd:vault', style: 'primary'),
                  _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                ],
                const [
                  _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list'),
                ],
                _primaryNavRow('cards'),
              ],
            );
          }
          return await _runTelegramDownload(argument, isSpeedtest: argument == speedtestActivationCode);
        case 'download_test':
          return await _runTelegramDownload(speedtestActivationCode, isSpeedtest: true);
        case 'delete':
          if (argument.isEmpty) {
            return await _buildListReply(
              prefixHeader: '🛡️ 安全保护：面板已隐藏删卡按钮。如确需抹除卡片，请核对序号后手动发送 <code>/delete &lt;序号&gt;</code> 发起二步确认：',
            );
          }
          final slotIndex = int.tryParse(argument);
          String targetSelector = argument;
          if (slotIndex != null) {
            final rawProfiles = await _profiles.listProfiles();
            if (slotIndex < 1 || slotIndex > rawProfiles.length) {
              return _TelegramReply(
                '⚠️ 卡位序号 <code>#$slotIndex</code> 无效（当前共 ${rawProfiles.length} 个卡位）。',
                keyboard: const [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            targetSelector = rawProfiles[slotIndex - 1].iccid;
          }
          try {
            final result = await requestDeleteProfile(targetSelector);
            final token = '${result['token']}';
            final targetName = '${result['target']}';
            final rawIccid = '${result['iccid'] ?? ''}';
            final safeTargetName = _escapeHtml(targetName);
            final safeToken = _escapeHtml(token);
            final safeMaskedIccid = _escapeHtml(_maskIccid(rawIccid));
            List<BoundServiceEntry> boundServices = const [];
            try {
              boundServices = await CardLedgerService().listBindingsForIccid(rawIccid);
            } catch (_) {}
            final boundWarning = boundServices.isEmpty
                ? ''
                : '\n🚨 <b>已绑服务告警：</b><b>${boundServices.map((b) => _escapeHtml(b.serviceName)).join(' / ')}</b> <i>(请确认已完成换绑！)</i>';
            return _TelegramReply(
              '🚨 <b>SimPilot · 高危操作确认：永久抹除 eSIM</b>  <code>DANGER</code>\n'
              '<blockquote>'
              '💳 <b>目标卡片：</b>【<b>$safeTargetName</b>】\n'
              '🔢 <b>ICCID：</b><code>$safeMaskedIccid</code>\n'
              '🔑 <b>二步确认码：</b><code>$safeToken</code> <i>(2 分钟内有效)</i>'
              '$boundWarning'
              '</blockquote>\n'
              '⚠️ <i>抹除后该 Profile 将从物理 eUICC 芯片永久擦除且不可恢复，请谨慎确认：</i>',
              keyboard: [
                [
                  _TelegramButton(
                    '🚨 确认永久删除 · ${_clipDisplay(targetName, maxUnits: 14)}',
                    'del_ok:$token',
                    style: 'danger',
                  ),
                ],
                const [
                  _TelegramButton('⬅️ 取消删除（保留卡片）', 'del_cancel', style: 'primary'),
                ],
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'cannot_delete_active_profile') {
              return const _TelegramReply(
                '⚠️ 无法删除当前正在激活驻网的卡片。请先切换至其他卡片或切回主卡后再执行。',
                keyboard: [
                  [
                    _TelegramButton('🏠 切回默认主卡', 'cmd:back', style: 'primary'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            if (e.code == 'cannot_delete_default_profile') {
              return const _TelegramReply(
                '⚠️ 该卡片当前被设为默认回滚主卡，禁止直接删除。请先启用其他卡并设为主卡。',
                keyboard: [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            rethrow;
          }
        case 'delete_confirm':
          if (argument.isEmpty) {
            return const _TelegramReply(
              '💡 用法：发送 <code>/delete_confirm &lt;确认码&gt;</code>，或在二步确认面板点击红色确认按钮。',
            );
          }
          try {
            unawaited(
              _sendTelegramText('🗑️ SimPilot · 正在从 eUICC 芯片抹除卡片并同步释放通知...')
                  .catchError((Object _) {}),
            );
            final result = await confirmDeleteProfile(argument);
            final safeDeletedTarget = _escapeHtml('${result['target'] ?? ''}');
            final safeDeletedIccid = _escapeHtml(_maskIccid('${result['iccid'] ?? ''}'));
            return _TelegramReply(
              '✅ <b>SimPilot · 卡片抹除完成</b>  <code>DELETED</code>\n'
              '<blockquote>🗑️ 卡片【<b>$safeDeletedTarget</b>】(ICCID: <code>$safeDeletedIccid</code>) 已成功从物理 eUICC 芯片中彻底删除。</blockquote>',
              keyboard: const [
                [
                  _TelegramButton('💠 返回最新卡片矩阵', 'cmd:list', style: 'primary'),
                ],
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'delete_token_expired') {
              return const _TelegramReply(
                '⏳ 确认码已过期（有效期 2 分钟），删卡操作已自动取消。',
                keyboard: [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            if (e.code == 'invalid_delete_token') {
              return const _TelegramReply(
                '⚠️ 确认码校验不通过，删卡操作未执行。',
                keyboard: [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            rethrow;
          }
        case 'delete_cancel':
          _pendingDeletion = null;
          return const _TelegramReply(
            '🟢 已安全取消删卡操作，卡片完整保留。',
            keyboard: [
              [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
            ],
          );
      }
    } catch (error) {
      final safeCode = _errorCode(error);
      _log.warning(
        'Telegram command error ($safeCode): ${_redactSensitiveText(error.toString())}',
      );
      return _TelegramReply(
        '🚨 <b>SimPilot · 指令异常</b>  <code>ERROR</code>\n'
        '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code></blockquote>',
        keyboard: _mainMenuKeyboard(),
      );
    }
    return _TelegramReply(
      '💡 未识别的指令，请通过下方工作台操作：',
      keyboard: _mainMenuKeyboard(),
    );
  }

  Future<_TelegramReply> _runTelegramDownload(
    String activationCode, {
    required bool isSpeedtest,
  }) async {
    try {
      unawaited(
        _sendTelegramText(
          isSpeedtest
              ? '📥 SimPilot · 正在连接 Truphone SM-DP+ 下载并写入 Speedtest 公开测试 eSIM（约 15~45 秒）...'
              : '📥 SimPilot · 已收到远程下卡指令，正在连接 SM-DP+ 下载并写入 eUICC 芯片（约 15~45 秒）...',
        ).catchError((Object _) {}),
      );
      final result = await downloadProfile(activationCode);
      final installedIccid = '${result['iccid'] ?? ''}';
      int? newSlot;
      try {
        final all = await _profiles.listProfiles();
        for (var i = 0; i < all.length; i++) {
          if (all[i].iccid == installedIccid) {
            newSlot = i + 1;
            break;
          }
        }
      } catch (_) {}
      final title = isSpeedtest
          ? '✅ <b>SimPilot · Speedtest 公开测试 eSIM 下载并安装成功</b>'
          : '✅ <b>SimPilot · eSIM Profile 下载并安装成功</b>';
      final slotLine = newSlot != null ? '\n💳 <b>卡位序号：</b><code>#$newSlot</code>' : '';
      final safeMasked = _escapeHtml(_maskIccid(installedIccid));
      return _TelegramReply(
        '$title\n<blockquote>🔢 <b>ICCID：</b><code>$safeMasked</code>$slotLine</blockquote>',
        keyboard: [
          if (newSlot != null)
            [
              _TelegramButton(
                '⚡ 临时启用 #$newSlot',
                'use_temp:$newSlot',
                style: 'primary',
              ),
              _TelegramButton('📌 持久启用 #$newSlot', 'use:$newSlot'),
            ],
          const [
            _TelegramButton('💠 查看最新卡片矩阵', 'cmd:list'),
          ],
        ],
      );
    } catch (e) {
      final safeCode = _errorCode(e);
      _log.warning(
        'Telegram download error ($safeCode): ${_redactSensitiveText(e.toString())}',
      );
      return _TelegramReply(
        '🚨 <b>SimPilot · ${isSpeedtest ? "Speedtest 测试卡" : "eSIM"}下载失败：${_escapeHtml(safeCode)}</b>',
        keyboard: const [
          [
            _TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary'),
          ],
        ],
      );
    }
  }

  String _formatStatus(Map<String, Object?> value) {
    final session = value['session'];
    final network = value['network'];
    final card = value['card'];
    final device = value['device'];
    final blocks = <String>[];

    // Bento Card 1: Core Gateway, Chip & Host Device Health
    final coreLines = <String>[];
    coreLines.add(
      '📡 <b>网关引擎：</b><code>${value['gateway'] == 'running' ? '🟢 运行中' : '⚪ 已停止'}</code>',
    );
    if (value['selectedReader'] != null) {
      final chip = value['selectedChip'];
      final chipSuffix = chip is String && chip.isNotEmpty ? ' · $chip' : '';
      coreLines.add(
        '💳 <b>当前通道：</b><code>${_escapeHtml('${value['selectedReader']}$chipSuffix')}</code>',
      );
    }
    if (value['defaultProfile'] != null) {
      final defName = '${value['defaultProfile']}';
      final defFlag = _flagForProfile(defName, '');
      coreLines.add(
        '🏠 <b>默认主卡：</b>$defFlag <b>${_escapeHtml(_clipDisplay(defName, maxUnits: 20))}</b>',
      );
    }
    if (session is Map) {
      final targetName = '${session['target'] ?? ''}';
      final targetFlag = _flagForProfile(targetName, '');
      final rem = session['remainingSeconds'];
      final modeStr = rem is int && rem > 0 ? '余 ${rem}s 自动回主卡' : '长驻生效中';
      final stateBadge = session['state'] == 'waiting_for_service'
          ? '<code>🟡 搜网握手中 · $modeStr</code>'
          : '<code>🟢 已就绪 · $modeStr</code>';
      coreLines.add(
        '⚡ <b>当前会话：</b>$targetFlag <b>${_escapeHtml(_clipDisplay(targetName, maxUnits: 16))}</b>\n'
        '  ↳ $stateBadge',
      );
    }
    if (card is Map) {
      final freeBytes = card['freeNonVolatileMemoryBytes'];
      if (freeBytes is int) {
        final kb = (freeBytes / 1024.0).toStringAsFixed(1);
        final bar = _formatNvramUnicodeBar(freeBytes);
        final pct = ((freeBytes / max(512 * 1024, freeBytes)) * 100)
            .round()
            .clamp(1, 100);
        final memIcon = freeBytes < 90 * 1024 ? '⚠️' : '💾';
        coreLines.add(
          '$memIcon <b>芯片闪存：</b><code>$bar $pct%</code> <b>$kb KB</b>',
        );
      }
    }
    if (device is Map && device['batteryPercent'] != null) {
      final pctRaw = device['batteryPercent'];
      final pctInt = pctRaw is num ? pctRaw.toInt() : (int.tryParse('$pctRaw') ?? 0);
      final batBar = _formatPercentUnicodeBar(pctInt);
      final charging = device['charging'] == true;
      final source = _escapeHtml('${device['powerSource'] ?? (charging ? '充电中' : '电池')}');
      final temp = device['temperatureCelsius'];
      final net = device['networkType'];
      final tempStr = temp is num ? ' · <code>${temp.toStringAsFixed(1)}°C</code>' : '';
      final netStr = net is String && net.isNotEmpty ? ' · <code>${_escapeHtml(net)}</code>' : '';
      final batIcon = charging ? '🔌' : (pctInt <= 20 ? '🪫' : '🔋');
      coreLines.add('$batIcon <b>宿主电量：</b><code>$batBar</code> <b>$pctInt%</b>$tempStr');
      coreLines.add(
        '🌐 <b>供电网络：</b><code>${charging ? "充电 · $source" : "电池供电"}</code>$netStr',
      );
    }
    blocks.add('<blockquote>${coreLines.join('\n')}</blockquote>');

    // Bento Card 2: SIM Baseband & Radio Signal Meter
    if (network is Map) {
      final reg = '${network['registration'] ?? ''}';
      final lowerReg = reg.toLowerCase();
      final regHuman = lowerReg.contains('inservice')
          ? '已注册在网'
          : (lowerReg.contains('emergency')
              ? '仅限紧急呼叫'
              : (lowerReg.contains('poweroff') ? '射频已关闭' : reg));
      final roamBadge = network['roaming'] == true ? ' · 漫游中' : '';
      final regOrb = lowerReg.contains('inservice') ? '🟢' : '🟡';
      final netLines = <String>[
        '📡 <b>SIM ${_escapeHtml('${network['slot']}')} 基带驻网</b>  <code>$regOrb ${_escapeHtml(regHuman)}$roamBadge</code>',
        if (network['carrier'] != null)
          '📶 <b>驻留网络：</b><b>${_escapeHtml('${network['carrier']}')}</b>',
        if (network['signalDbm'] is int)
          '📊 <b>信号强度：</b>${_formatSignalBadge(network['signalDbm'] as int)}'
        else if (network['signalDbm'] != null)
          '📊 <b>信号强度：</b><code>${network['signalDbm']} dBm</code>',
      ];
      blocks.add('<blockquote>${netLines.join('\n')}</blockquote>');
    } else {
      blocks.add('<blockquote>📡 <b>基带网络：</b><code>🟡 暂无活动订阅或正在搜网</code></blockquote>');
    }

    // Bento Card 3: 3D Environment Linkage Matrix
    final linkageLines = <String>['🛰️ <b>三维环境协同链路</b>'];
    if (value['proxy'] is Map) {
      final proxy = value['proxy'] as Map;
      if (proxy['enabled'] == true) {
        final node = proxy['currentNode'] ?? proxy['lastLinkedNode'];
        final nodeStr = node != null && node.toString().isNotEmpty
            ? '${_flagForProxyNode('$node')} <b>${_escapeHtml(_clipDisplay('$node', maxUnits: 18))}</b>'
            : '<code>已就绪</code>';
        final grpRaw = '${proxy['targetGroup'] ?? ''}'.trim();
        final grpBadge = grpRaw.isNotEmpty
            ? '  <code>${_escapeHtml(_clipDisplay(grpRaw, maxUnits: 10))}</code>'
            : '';
        linkageLines.add('🌐 <b>代理联动：</b>🟢 $nodeStr$grpBadge');
      } else {
        linkageLines.add('🌐 <b>代理联动：</b><code>⚪ 未启用</code>');
      }
    }
    if (value['location'] is Map) {
      final location = value['location'] as Map;
      if (location['injecting'] == true) {
        final lat = location['latitude'];
        final lng = location['longitude'];
        final label = location['label'];
        final where = label is String && label.isNotEmpty
            ? '<b>${_escapeHtml(_clipDisplay(label, maxUnits: 18))}</b>'
            : '';
        final coords = lat is num && lng is num
            ? '<code>${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}</code>'
            : '';
        if (where.isNotEmpty && coords.isNotEmpty) {
          linkageLines.add('📍 <b>虚拟定位：</b>🟢 正在注入 $where');
          linkageLines.add('  🧭 <b>定位坐标：</b>$coords');
        } else {
          final tail = where.isNotEmpty ? ' $where' : (coords.isNotEmpty ? ' $coords' : '');
          linkageLines.add('📍 <b>虚拟定位：</b>🟢 正在注入$tail');
        }
      } else {
        linkageLines.add('📍 <b>虚拟定位：</b><code>⚪ 未注入</code>');
      }
    }
    if (value['dataGuard'] is Map) {
      final guard = value['dataGuard'] as Map;
      if (guard['enabled'] == true) {
        final enforced = guard['enforced'] == true;
        linkageLines.add(
          '🛡️ <b>流量卫士：</b>${enforced ? '<code>🟢 移动数据已锁定关闭</code>' : '<code>🟡 待切卡自动触发</code>'}',
        );
      } else {
        linkageLines.add('🛡️ <b>流量卫士：</b><code>⚪ 未启用</code>');
      }
    }
    if (linkageLines.length > 1) {
      blocks.add('<blockquote>${linkageLines.join('\n')}</blockquote>');
    }

    // Collapsible Bento Card 4: Hardware EID & Broadcast Subscribers
    final eid = card is Map ? card['eid'] : null;
    final registeredChats = value['registeredChats'];
    if ((eid is String && eid.isNotEmpty) ||
        (registeredChats is int && registeredChats > 0)) {
      final metaLines = <String>[
        '🆔 <b>芯片 EID 与公告订阅</b>',
        if (eid is String && eid.isNotEmpty)
          '<code>${_escapeHtml(eid)}</code>',
        if (registeredChats is int && registeredChats > 0)
          '📢 <b>公告订阅：</b><code>$registeredChats 个已登记会话</code>',
      ];
      blocks.add('<blockquote expandable>${metaLines.join('\n')}</blockquote>');
    }

    return blocks.join('\n');
  }

  Future<void> _sendTelegramText(String text) =>
      _sendTelegramReply(_TelegramReply(_escapeHtml(text)));

  /// The name a chat is shown with in the subscriber list.
  static String _telegramDisplayName(Map sender) {
    final first = '${sender['first_name'] ?? ''}'.trim();
    final last = '${sender['last_name'] ?? ''}'.trim();
    final username = '${sender['username'] ?? ''}'.trim();
    final full = '$first $last'.trim();
    if (full.isNotEmpty) return full;
    if (username.isNotEmpty) return '@$username';
    return 'Chat ${sender['id']}';
  }

  /// Sends a plain message to one specific chat.
  ///
  /// Returns false when Telegram rejected the message, so a broadcast can
  /// count what actually got through.
  static const int _maxWebhookResponseBytes = 256 * 1024;
  static const int _maxTelegramReplyResponseBytes = 65536;
  static const int _maxPendingWebhookCommandsPerBatch = 10;

  static Future<String> _readBoundedHttpResponseUtf8(
    HttpClientResponse response, {
    required int maxBytes,
    required Duration timeout,
  }) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      if (builder.length + chunk.length > maxBytes) {
        try {
          final socket = await response.detachSocket();
          socket.destroy();
        } catch (_) {}
        throw const RemoteGatewayException('response_too_large');
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: true);
  }

  Future<bool> _sendTelegramTextTo(
    String token,
    String chatId,
    String text,
  ) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/sendMessage');
    final request = await _telegramHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'chat_id': chatId, 'text': text}));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxTelegramReplyResponseBytes,
      timeout: const Duration(seconds: 10),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) return false;
    final decoded = jsonDecode(body);
    return decoded is Map && decoded['ok'] == true;
  }

  /// The text of a release notice, used by the automatic update notification
  /// and by the `/announce` command.
  static String _formatReleaseNotice(UpdateInfo update) {
    final changelog = update.changelog ?? '';
    final candidateUrl = update.downloadUrl ?? update.url;
    final safeUrl = UpdateService.isTrustedUpdateUrl(candidateUrl)
        ? candidateUrl
        : (UpdateService.isTrustedUpdateUrl(update.url) ? update.url : '');
    final shaLine = (update.sha256 != null && update.sha256!.isNotEmpty)
        ? '🔐 SHA-256：${update.sha256}\n'
        : '';
    final urlLine = safeUrl.isEmpty ? '' : '📥 下载地址：$safeUrl';
    return '🚀 SimPilot 有新版本：${update.version} (build ${update.build})\n'
        '${changelog.isEmpty ? '' : '$changelog\n'}'
        '$shaLine'
        '$urlLine'.trimRight();
  }

  /// Announces a message to every chat the bot knows about.
  ///
  /// The owner chat is left out of the broadcast because the caller delivers
  /// the announcement there itself.
  Future<int> _broadcastTelegramText(
    String text, {
    String? excludeChatId,
  }) async {
    final token = _configuration?.telegramToken;
    if (token == null || token.isEmpty) return 0;
    final targets = await TelegramRegistry.instance.announcementTargets(
      excludeChatId: excludeChatId,
    );
    var delivered = 0;
    for (final chatId in targets) {
      try {
        if (await _sendTelegramTextTo(token, chatId, text)) delivered++;
      } catch (e) {
        _log.warning('Broadcast to chat $chatId failed: $e');
      }
    }
    return delivered;
  }

  /// Sends a notice to the owner chat and to every other registered chat.
  Future<void> _announceToEveryone(String notice) async {
    final owner = _configuration?.telegramChatId;
    final delivered = await _broadcastTelegramText(notice, excludeChatId: owner);
    await _sendTelegramReply(_TelegramReply(_escapeHtml(notice)));
    _log.info('Announcement delivered to $delivered registered chats');
  }

  /// Runs the `/announce` command.
  ///
  /// Without an argument the newest release from the update feed is
  /// announced, so one command tells every registered chat about a new
  /// version.
  Future<_TelegramReply> _executeTelegramAnnouncement(String argument) async {
    final text = argument.trim();
    String notice;
    if (text.isEmpty) {
      final update = await UpdateNotifier.check(manual: true);
      if (update == null) {
        return const _TelegramReply(
          '💡 更新源里暂无更高版本，暂时无法自动生成升级公告。\n'
          '也可直接发送：<code>/announce &lt;公告内容&gt;</code>',
        );
      }
      notice = _formatReleaseNotice(update);
    } else {
      notice = text;
    }
    final owner = _configuration?.telegramChatId;
    final delivered = await _broadcastTelegramText(notice, excludeChatId: owner);
    return _TelegramReply(
      '📢 <b>SimPilot · 广播公告已投递</b>\n'
      '<blockquote>${_escapeHtml(notice)}</blockquote>\n'
      '✅ 已同步推送给另外 <code>$delivered</code> 个已登记会话。',
    );
  }

  /// Chat id used by the local console and the reverse-command channel.
  static const String _localConsoleChatId = 'local';

  Future<Map<String, Object?>> _executeLocalBotCommand({
    String? text,
    String? callbackData,
  }) async {
    const localChatId = _localConsoleChatId;
    final Map<String, Object?> syntheticUpdate;
    if (callbackData != null && callbackData.trim().isNotEmpty) {
      syntheticUpdate = {
        'update_id': DateTime.now().millisecondsSinceEpoch,
        'callback_query': {
          'id': 'local_cb',
          'from': {'id': localChatId, 'is_bot': false, 'first_name': 'Windows Hub'},
          'message': {
            'message_id': 1,
            'chat': {'id': localChatId, 'type': 'private'},
          },
          'data': callbackData.trim(),
        },
      };
    } else {
      final cmdText = (text == null || text.trim().isEmpty) ? '/help' : text.trim();
      syntheticUpdate = {
        'update_id': DateTime.now().millisecondsSinceEpoch,
        'message': {
          'message_id': 1,
          'from': {'id': localChatId, 'is_bot': false, 'first_name': 'Windows Hub'},
          'chat': {'id': localChatId, 'type': 'private'},
          'text': cmdText,
        },
      };
    }
    final reply = await _dispatchTelegramUpdate(syntheticUpdate, localChatId);
    if (_session != null &&
        _session!.state == 'waiting_for_service' &&
        _networkStatus != null) {
      _onNetworkStatus(_networkStatus!);
    }
    if (reply == null) {
      return {'text': '已执行', 'keyboard': const <Object?>[]};
    }
    return reply.toPayload(localChatId);
  }

  Future<void> _postWebhookEventPayload(
    Map<String, Object?> eventPayload, {
    bool allowPendingCommands = true,
  }) async {
    final config = _configuration;
    final endpoint = config?.webhookEndpoint?.trim();
    final whToken = config?.webhookToken?.trim();
    if (endpoint == null ||
        endpoint.isEmpty ||
        whToken == null ||
        whToken.isEmpty ||
        !SmsRelayService.isSecureEndpoint(endpoint) ||
        !_webhookTokenPattern.hasMatch(whToken)) {
      return;
    }
    final uri = Uri.tryParse(endpoint);
    if (uri == null) return;
    final addresses = await _listReachableGatewayAddresses();
    final fullPayload = <String, Object?>{
      ...eventPayload,
      'gatewayPort': port,
      if (_serverAddress != null) 'gatewayAddress': _serverAddress,
      'gatewayAddresses': addresses,
      'receivedAtEpochMillis': DateTime.now().millisecondsSinceEpoch,
    };
    final request = await _telegramHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 6));
    request.followRedirects = false;
    request.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.authorizationHeader, 'Bearer $whToken');
    request.write(jsonEncode(fullPayload));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 6));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxWebhookResponseBytes,
      timeout: const Duration(seconds: 6),
    );
    if (allowPendingCommands &&
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        body.isNotEmpty) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['pendingCommands'] is List) {
          final cmds = (decoded['pendingCommands'] as List)
              .whereType<Map>()
              .toList(growable: false);
          if (cmds.isNotEmpty) {
            _activateWebhookCommandBoost();
          }
          for (final item in cmds.take(_maxPendingWebhookCommandsPerBatch)) {
            final cmdId = item['id']?.toString();
            final rawText = item['text'];
            final rawCbData = item['callbackData'];
            final cmdText = rawText is String ? rawText : null;
            final cbData = rawCbData is String ? rawCbData : null;
            final replyPayload = await _executeLocalBotCommand(
              text: cmdText,
              callbackData: cbData,
            );
            unawaited(
              _postWebhookEventPayload(
                {
                  'event': 'gateway.command_result',
                  'commandId': ?cmdId,
                  'text': replyPayload['text'],
                  if (replyPayload['reply_markup'] != null)
                    'reply_markup': replyPayload['reply_markup'],
                },
                allowPendingCommands: false,
              ).catchError((Object _) {}),
            );
          }
        }
      } catch (_) {}
    }
  }

  void _activateWebhookCommandBoost() {
    if (!_running) return;
    _webhookBoostUntil = DateTime.now().add(const Duration(minutes: 2));
    _webhookBoostTimer ??= Timer.periodic(const Duration(seconds: 10), (timer) {
      final until = _webhookBoostUntil;
      if (!_running || until == null || !DateTime.now().isBefore(until)) {
        timer.cancel();
        _webhookBoostTimer = null;
        _webhookBoostUntil = null;
        return;
      }
      unawaited(_sendWebhookHeartbeat().catchError((Object _) {}));
    });
  }

  Future<void> _sendWebhookHeartbeat() async {
    final config = _configuration;
    if (config?.webhookEndpoint == null || config?.webhookToken == null) return;
    _lastWebhookHeartbeatAt = DateTime.now();
    await _postWebhookEventPayload({
      'event': 'gateway.heartbeat',
      'gateway': _running ? 'running' : 'stopped',
      'selectedReader': _profiles.selectedReaderId,
      'session': _session?.toJson(),
    });
  }

  void _dispatchNotificationWebhook(_TelegramReply reply) {
    final config = _configuration;
    if (config?.webhookEndpoint == null || config?.webhookToken == null) return;
    final rawPayload = reply.toPayload('webhook');
    final safeText = _redactSensitiveText('${rawPayload['text'] ?? ''}');
    unawaited(
      _postWebhookEventPayload({
        'event': 'gateway.notification',
        'text': safeText,
        if (rawPayload['reply_markup'] != null)
          'reply_markup': rawPayload['reply_markup'],
      }).catchError((Object _) {}),
    );
  }

  Future<void> _sendTelegramReplyWithRetry(
    _TelegramReply reply, {
    List<Duration>? retryDelays,
    Future<void> Function(_TelegramReply reply)? sendTelegramOverride,
    void Function(_TelegramReply reply)? dispatchWebhookOverride,
  }) async {
    // Dispatch Webhook notification once before entering the Telegram retry
    // loop so Telegram timeouts/retries never deliver duplicate Webhook events.
    (dispatchWebhookOverride ?? _dispatchNotificationWebhook)(reply);
    final delays =
        retryDelays ??
        const <Duration>[
          Duration(seconds: 2),
          Duration(seconds: 5),
        ];
    final sendTelegram = sendTelegramOverride ?? _sendTelegramOnly;
    for (var attempt = 0; attempt <= delays.length; attempt++) {
      try {
        await sendTelegram(reply);
        return;
      } catch (sendError) {
        final isPermanentRejection =
            sendError is RemoteGatewayException &&
            sendError.code == 'telegram_send_rejected';
        if (!isPermanentRejection && attempt < delays.length && _running) {
          _log.warning(
            'Failed to send telegram reply (attempt ${attempt + 1}), '
            'retrying in ${delays[attempt].inSeconds}s: ${_errorCode(sendError)}',
          );
          await Future<void>.delayed(delays[attempt]);
        } else {
          _log.warning(
            'Telegram reply failed${isPermanentRejection ? " (permanent rejection)" : " after retries"}: ${_errorCode(sendError)}',
          );
          return;
        }
      }
    }
  }

  @visibleForTesting
  Future<void> sendTelegramReplyWithRetryForTesting(
    String text, {
    List<Duration>? retryDelays,
    Future<void> Function()? sendTelegram,
    void Function()? dispatchWebhook,
  }) => _sendTelegramReplyWithRetry(
    _TelegramReply(text),
    retryDelays: retryDelays,
    sendTelegramOverride: sendTelegram == null ? null : (_) => sendTelegram(),
    dispatchWebhookOverride:
        dispatchWebhook == null ? null : (_) => dispatchWebhook(),
  );

  Future<void> _sendTelegramReply(_TelegramReply reply) async {
    _dispatchNotificationWebhook(reply);
    await _sendTelegramOnly(reply);
  }

  Future<void> _sendTelegramOnly(_TelegramReply reply) async {
    final config = _configuration;
    final token = config?.telegramToken;
    final chatId = config?.telegramChatId;
    if (token == null || chatId == null) return;
    if (reply.editMessageId != null) {
      final editOutcome = await _tryEditTelegramMessage(token, chatId, reply);
      if (editOutcome) return;
    }
    await _postTelegramMethod(token, 'sendMessage', reply.toPayload(chatId));
  }

  @visibleForTesting
  static Map<String, Object?>? stripTelegramButtonStyles(
    Map<String, Object?> payload,
  ) {
    final markup = payload['reply_markup'];
    if (markup is! Map) return null;
    final rows = markup['inline_keyboard'];
    if (rows is! List) return null;
    var strippedAny = false;
    final cleanRows = <List<Map<String, Object?>>>[];
    for (final rawRow in rows) {
      if (rawRow is! List) continue;
      final cleanRow = <Map<String, Object?>>[];
      for (final rawBtn in rawRow) {
        if (rawBtn is! Map) continue;
        final copy = Map<String, Object?>.from(rawBtn);
        if (copy.remove('style') != null) {
          strippedAny = true;
        }
        cleanRow.add(copy);
      }
      if (cleanRow.isNotEmpty) {
        cleanRows.add(cleanRow);
      }
    }
    if (!strippedAny) return null;
    return <String, Object?>{
      ...payload,
      'reply_markup': <String, Object?>{'inline_keyboard': cleanRows},
    };
  }

  Future<bool> _tryEditTelegramMessage(
    String token,
    String chatId,
    _TelegramReply reply, {
    Map<String, Object?>? overridePayload,
    bool allowStyleFallback = true,
  }) async {
    final payload = overridePayload ?? reply.toPayload(chatId, forEdit: true);
    final uri = Uri.https('api.telegram.org', '/bot$token/editMessageText');
    final request = await _telegramHttpClient.postUrl(uri).timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(payload));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxTelegramReplyResponseBytes,
      timeout: const Duration(seconds: 10),
    );
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {}
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        decoded is Map &&
        decoded['ok'] == true) {
      return true;
    }
    final description = (decoded is Map ? '${decoded['description'] ?? ''}' : '').toLowerCase();
    if (description.contains('message is not modified')) {
      return true;
    }
    if (allowStyleFallback &&
        response.statusCode == 400 &&
        (description.contains('style') ||
            description.contains('button') ||
            description.contains('reply_markup'))) {
      final stripped = stripTelegramButtonStyles(payload);
      if (stripped != null) {
        return _tryEditTelegramMessage(
          token,
          chatId,
          reply,
          overridePayload: stripped,
          allowStyleFallback: false,
        );
      }
    }
    // Fall back to sendMessage if the original message cannot be edited.
    return false;
  }

  Future<void> _postTelegramMethod(
    String token,
    String method,
    Map<String, Object?> payload, {
    bool allowStyleFallback = true,
  }) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/$method');
    final request = await _telegramHttpClient.postUrl(uri).timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(payload));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxTelegramReplyResponseBytes,
      timeout: const Duration(seconds: 10),
    );
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {}
    final description = decoded is Map ? decoded['description']?.toString() : null;
    if (allowStyleFallback && response.statusCode == 400) {
      final stripped = stripTelegramButtonStyles(payload);
      if (stripped != null) {
        await _postTelegramMethod(
          token,
          method,
          stripped,
          allowStyleFallback: false,
        );
        return;
      }
    }
    final rawDiag = _redactSensitiveText(description ?? body);
    final safeDiag = rawDiag.length <= 200 ? rawDiag : '${rawDiag.substring(0, 200)}…';
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _log.warning(
        'Telegram $method HTTP ${response.statusCode}: $safeDiag',
      );
      if (response.statusCode >= 400 &&
          response.statusCode < 500 &&
          response.statusCode != 429) {
        throw const RemoteGatewayException('telegram_send_rejected');
      }
      throw const RemoteGatewayException('telegram_send_failed');
    }
    if (decoded is! Map || decoded['ok'] != true) {
      _log.warning('Telegram $method rejected: $safeDiag');
      throw const RemoteGatewayException('telegram_send_rejected');
    }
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
    return raw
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

  static String _errorCode(Object error) =>
      error is RemoteGatewayException ? error.code : 'control_error';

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


  static final Uint8List _dashboardHtmlBytes = utf8.encode(_dashboardHtml);

  static const String _dashboardHtml = r'''<!doctype html>
<html lang="zh-CN" data-theme="titanium" data-mode="dark">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="theme-color" content="#07090E">
<title>SimPilot · Titanium Cockpit Console</title>
<style>
:root{color-scheme:dark;--bg:#07090E;--cockpit:#0D111A;--panel:#131824;--panel2:#0F141F;--elevated:#1B2233;--active:#161F38;--hero-start:#192238;--hero-end:#151E33;--fg:#F1F5F9;--muted:#94A3B8;--tertiary:#7E8CA3;--border:#232C3F;--border-sub:#19202F;--accent:#818CF8;--accent-solid:#6366F1;--teal:#2DD4BF;--ok:#34D399;--warn:#FBBF24;--err:#F87171;--keycap:#0C1019;--keycap-b:#2A354B;--radius:18px;--radius-md:14px;--radius-sm:10px}
html[data-mode="light"]{color-scheme:light;--bg:#F3F4F8;--cockpit:#E7EAF2;--panel:#FFFFFF;--panel2:#F7F8FC;--elevated:#EFF2F8;--active:#EEF2FF;--hero-start:#F3F6FF;--hero-end:#EAF0FC;--fg:#0F172A;--muted:#475569;--tertiary:#5B6B82;--border:#DFE3EC;--border-sub:#ECEFF5;--accent:#4F46E5;--accent-solid:#4F46E5;--teal:#0F766E;--ok:#047857;--warn:#9A3412;--err:#B91C1C;--keycap:#FFFFFF;--keycap-b:#CBD5E1}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:14.5px/1.55 "Inter","Outfit",system-ui,-apple-system,"Segoe UI","PingFang SC","Microsoft YaHei",sans-serif;-webkit-font-smoothing:antialiased}
main{max-width:1160px;margin:0 auto;padding:max(18px,env(safe-area-inset-top)) 16px max(64px,env(safe-area-inset-bottom))}
header{display:flex;align-items:center;gap:10px;flex-wrap:wrap;padding:12px 16px;margin-bottom:16px;background:var(--panel);border:1px solid var(--border);border-radius:var(--radius)}
.logo{display:inline-flex;align-items:center;gap:10px;font-size:1.08rem;font-weight:800;letter-spacing:-.02em}
.logo-plate{display:inline-flex;align-items:center;justify-content:center;width:34px;height:34px;border-radius:9px;background:linear-gradient(135deg,#1B2233,#0A0E1A);border:1px solid rgba(129,140,248,.45);color:#818CF8;flex:0 0 auto}
html[data-mode="light"] .logo-plate{background:linear-gradient(135deg,#EEF2FF,#E0E7FF);border-color:rgba(79,70,229,.35);color:#4F46E5}
.logo-sub{display:block;font-family:"IBM Plex Mono",ui-monospace,SFMono-Regular,Menlo,monospace;font-size:.63rem;font-weight:800;letter-spacing:.1em;color:var(--accent)}
.pill{font-size:.72rem;font-weight:700;padding:4px 10px;border-radius:6px;border:1px solid var(--border);background:var(--elevated);color:var(--muted);white-space:nowrap;font-variant-numeric:tabular-nums}
.pill.ok{color:var(--ok);border-color:color-mix(in srgb,var(--ok) 30%,transparent);background:color-mix(in srgb,var(--ok) 11%,transparent)}
.pill.bad{color:var(--err);border-color:color-mix(in srgb,var(--err) 30%,transparent);background:color-mix(in srgb,var(--err) 11%,transparent)}
.pill.warn{color:var(--warn);border-color:color-mix(in srgb,var(--warn) 30%,transparent);background:color-mix(in srgb,var(--warn) 11%,transparent)}
.seg-bar{display:inline-flex;align-items:center;gap:3px;padding:3px;border-radius:12px;border:1px solid var(--border);background:var(--cockpit)}
.seg-btn{min-height:34px;padding:4px 10px;border-radius:9px;border:1px solid transparent;background:transparent;color:var(--muted);font-size:.74rem;font-weight:700;cursor:pointer}
.seg-btn.active{background:var(--panel);color:var(--accent);border-color:color-mix(in srgb,var(--accent) 36%,transparent)}
.alert-bar{position:sticky;top:10px;z-index:40;display:flex;align-items:center;gap:10px;padding:12px 14px;border-radius:var(--radius-md);border:1px solid color-mix(in srgb,var(--err) 42%,transparent);background:color-mix(in srgb,var(--err) 14%,var(--panel));color:var(--fg);margin-bottom:14px;font-size:.86rem;font-weight:600;box-shadow:0 8px 24px rgba(0,0,0,.26)}
.alert-bar.ok{border-color:color-mix(in srgb,var(--ok) 42%,transparent);background:color-mix(in srgb,var(--ok) 14%,var(--panel))}
.grid{display:grid;gap:14px;grid-template-columns:repeat(auto-fit,minmax(min(100%,310px),1fr))}
.card{background:var(--panel);border:1px solid var(--border);border-radius:var(--radius);padding:16px}
.card h2{margin:0 0 12px;font-size:.72rem;font-weight:800;letter-spacing:.09em;text-transform:uppercase;color:var(--muted);display:flex;align-items:center;justify-content:space-between}
.subpod{margin-top:12px;padding:12px;border-radius:var(--radius-md);background:var(--cockpit);border:1px solid var(--border)}
.kv{display:flex;justify-content:space-between;align-items:center;gap:12px;padding:7px 0;border-bottom:1px solid var(--border-sub);font-size:.88rem;font-variant-numeric:tabular-nums}
.kv:last-child{border-bottom:0}
.kv span:first-child{color:var(--muted);flex-shrink:0}
.kv b{font-weight:600;text-align:right;font-variant-numeric:tabular-nums;min-width:0;overflow-wrap:anywhere}
.mono{font-family:"IBM Plex Mono",ui-monospace,SFMono-Regular,Menlo,monospace;font-size:.8rem;font-variant-numeric:tabular-nums}
button{display:inline-flex;align-items:center;justify-content:center;gap:6px;font:inherit;font-size:.83rem;font-weight:700;min-height:44px;border-radius:var(--radius-sm);border:1px solid var(--border);background:var(--elevated);color:var(--fg);padding:8px 13px;cursor:pointer;transition:border-color .15s,background .15s}
button:hover:not(:disabled){border-color:var(--accent)}
button.primary{background:var(--accent-solid);border-color:var(--accent-solid);color:#fff}
button.tonal{background:color-mix(in srgb,var(--accent) 12%,var(--elevated));border-color:color-mix(in srgb,var(--accent) 36%,transparent);color:var(--fg)}
button.danger{background:color-mix(in srgb,var(--err) 10%,var(--elevated));border-color:color-mix(in srgb,var(--err) 34%,transparent);color:var(--err)}
button:disabled{opacity:.45;cursor:not-allowed}
input,select{font:inherit;font-size:.88rem;width:100%;min-height:44px;border-radius:var(--radius-sm);border:1px solid var(--border);background:var(--cockpit);color:var(--fg);padding:9px 11px;font-variant-numeric:tabular-nums}
input:focus,select:focus{outline:none;border-color:var(--accent-solid)}
label{display:block;font-size:.73rem;font-weight:700;color:var(--muted);margin:10px 0 5px}
.form-split{display:grid;gap:10px}
.form-split.r64-36{grid-template-columns:64fr 36fr}
.form-split.r50-50{grid-template-columns:1fr 1fr}
.form-split.r72-28{grid-template-columns:72fr 28fr}
@media (max-width:460px){.form-split.r64-36,.form-split.r72-28{grid-template-columns:1fr}}
.row{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px}
.signal{display:inline-flex;align-items:flex-end;gap:2px;height:13px}
.signal i{width:3px;border-radius:1px;background:var(--border)}
.signal i.on{background:var(--ok)}
.nvram-bar{display:inline-flex;align-items:center;gap:2px;vertical-align:middle;margin-right:6px}
.nvram-bar i{width:4.5px;height:9px;border-radius:2px;background:var(--border)}
.nvram-bar i.on{background:var(--muted)}
.nvram-bar.warn i.on{background:var(--warn)}
.nvram-bar.bad i.on{background:var(--err)}
.big{font-size:1.32rem;font-weight:800;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
.profile{display:flex;align-items:center;gap:12px;padding:13px 14px;border:1px solid var(--border);border-radius:var(--radius-md);background:var(--cockpit);margin-bottom:10px;position:relative}
.profile:last-child{margin-bottom:0}
.profile.active{background:linear-gradient(135deg,var(--hero-start),var(--panel) 54%,var(--hero-end));border-color:var(--accent-solid);border-width:1.4px}
.iso-badge{display:inline-flex;align-items:center;justify-content:center;min-width:36px;height:22px;padding:0 6px;border-radius:6px;border:1px solid var(--border);background:var(--elevated);color:var(--muted);font-family:"IBM Plex Mono",ui-monospace,monospace;font-size:.7rem;font-weight:800;letter-spacing:.05em}
.profile .meta{flex:1;min-width:0}
.profile .meta div{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:700}
.profile .meta small{color:var(--muted);font-size:.74rem}
.profile .acts{display:flex;gap:6px;flex-wrap:wrap;justify-content:flex-end}
@media (max-width:560px){.profile{flex-wrap:wrap}.profile .acts{width:100%;justify-content:flex-start;margin-top:4px}}
.msg{padding:13px;border-radius:var(--radius-md);background:var(--cockpit);border:1px solid var(--border);margin-bottom:10px}
.msg .top{display:flex;justify-content:space-between;gap:8px;flex-wrap:wrap;font-size:.74rem;color:var(--muted);margin-bottom:6px;font-variant-numeric:tabular-nums}
.msg .body{font-size:.87rem;overflow-wrap:anywhere;white-space:pre-wrap}
.otp-cabin{margin-top:9px;padding:10px 12px;border-radius:var(--radius-sm);background:var(--panel);border:1px solid var(--border)}
.otp-row{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
.keycaps{display:inline-flex;align-items:center;gap:4px;flex-wrap:wrap}
.keycap-prefix{display:inline-flex;align-items:center;justify-content:center;height:36px;padding:0 8px;border-radius:8px;background:var(--active);border:1px solid var(--accent-solid);font-family:"IBM Plex Mono",ui-monospace,monospace;font-weight:800;font-size:.88rem;color:var(--accent);font-variant-numeric:tabular-nums;letter-spacing:0}
.keycap{display:inline-flex;align-items:center;justify-content:center;width:30px;height:36px;border-radius:8px;background:var(--keycap);border:1px solid var(--keycap-b);box-shadow:0 2px 0 rgba(0,0,0,.22);font-family:"IBM Plex Mono",ui-monospace,monospace;font-weight:800;font-size:.96rem;color:var(--accent);font-variant-numeric:tabular-nums;letter-spacing:0}
.decay-meta{display:flex;justify-content:space-between;font-size:.7rem;color:var(--muted);margin-top:7px;font-variant-numeric:tabular-nums}
.decay{margin-top:4px;height:4px;border-radius:99px;background:var(--border);overflow:hidden}
.decay>i{display:block;height:100%;background:var(--ok)}
.ico{width:15px;height:15px;stroke:currentColor;stroke-width:1.75;fill:none;stroke-linecap:round;stroke-linejoin:round;flex:0 0 auto}
.hide{display:none!important}
.muted{color:var(--muted);font-size:.81rem}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important}}
</style>
</head>
<body>
<main>
<header>
  <div class="logo">
    <span class="logo-plate" aria-hidden="true">
      <svg class="ico" style="width:19px;height:19px" viewBox="0 0 24 24"><path d="M7 3h7l5 5v11a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z"/><path d="M16 9l-6 3 2.5 1 1 2.5L16 9z" fill="currentColor"/></svg>
    </span>
    <div>
      <span>SimPilot</span>
      <span class="logo-sub">TITANIUM COCKPIT</span>
    </div>
  </div>
  <span id="gwPill" class="pill">连接中…</span>
  <span id="guardPill" class="pill hide">流量卫士</span>
  <span id="proxyPill" class="pill hide">代理</span>
  <span id="locPill" class="pill hide">定位</span>
  <span style="flex:1"></span>
  <div class="seg-bar" role="group" aria-label="钛金座舱明暗双模切换">
    <button type="button" class="seg-btn" data-set-mode="auto">跟随系统</button>
    <button type="button" class="seg-btn" data-set-mode="light">陶瓷白钛</button>
    <button type="button" class="seg-btn active" data-set-mode="dark">黑曜暗钛</button>
  </div>
  <button id="refresh"><svg class="ico" viewBox="0 0 24 24" aria-hidden="true"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/></svg>刷新</button>
</header>

<div id="alertBar" class="alert-bar hide" role="alert"></div>

<div id="login" class="card" style="max-width:480px;margin:28px auto">
  <h2>网关鉴权 · BEARER TOKEN</h2>
  <label for="token">网关访问令牌</label>
  <input id="token" type="password" placeholder="粘贴 43 位 Bearer Token" autocomplete="current-password">
  <div class="row"><button class="primary" id="loginBtn" style="width:100%">进入钛金座舱控制台</button></div>
  <p class="muted" style="margin:10px 0 0">令牌仅驻留于当前浏览器标签页 sessionStorage，关闭标签页自动销毁。</p>
</div>

<div id="app" class="hide">
  <div class="grid">
    <div class="card"><h2>当前接码会话</h2><div id="sessionBox"></div></div>
    <div class="card"><h2>基带与芯片遥测</h2><div id="deviceBox"></div></div>
    <div class="card"><h2>流量卫士</h2><div id="guardBox"></div></div>
    <div class="card"><h2>代理联动 (FlClash / Mihomo)</h2><div id="proxyBox"></div></div>
    <div class="card"><h2>虚拟定位协同</h2><div id="locationBox"></div></div>
  </div>

  <div class="card" style="margin-top:14px">
    <h2>eSIM Profile 矩阵</h2>
    <div id="profilesBox"></div>
  </div>

  <div class="grid" style="margin-top:14px">
    <div class="card"><h2>短信与立体键帽验证码舱</h2><div id="smsBox"></div></div>
    <div class="card"><h2>卡片运维 · 二步安全删卡与下卡</h2><div id="advancedBox"></div></div>
  </div>
</div>
</main>
<script>
const $=(s,r=document)=>r.querySelector(s);
const KEYWORDS=[[/(?:^|[^a-z])(us|usa|america)(?:[^a-z]|$)|美国|美卡|saily|t-mobile|verizon|at&t|洛杉矶|硅谷|纽约/i,'US'],[/hong\s*kong|香港|港卡|csl|clubsim|(?<![a-z])hk(?![a-z])/i,'HK'],[/taiwan|台湾|中華|中华|(?<![a-z])tw(?![a-z])/i,'TW'],[/japan|日本|docomo|softbank|(?<![a-z])jp(?![a-z])/i,'JP'],[/singapore|新加坡|(?<![a-z])sg(?![a-z])/i,'SG'],[/estonia|爱沙尼亚|乌龟|elisa|\+372\b/i,'EE'],[/united\s*kingdom|britain|英国|voxi|giffgaff|vodafone|(?<![a-z])(uk|gb|ee)(?![a-z])/i,'GB'],[/germany|德国|telekom|(?<![a-z])de(?![a-z])/i,'DE'],[/canada|加拿大|(?<![a-z])ca(?![a-z])/i,'CA'],[/australia|澳洲|澳大利亚|(?<![a-z])au(?![a-z])/i,'AU'],[/france|法国|(?<![a-z])fr(?![a-z])/i,'FR'],[/korea|韩国|(?<![a-z])kr(?![a-z])/i,'KR'],[/netherlands|荷兰|(?<![a-z])nl(?![a-z])/i,'NL'],[/thailand|泰国|(?<![a-z])th(?![a-z])/i,'TH'],[/malaysia|马来|(?<![a-z])my(?![a-z])/i,'MY'],[/philippines|菲律宾|(?<![a-z])ph(?![a-z])/i,'PH'],[/vietnam|越南|(?<![a-z])vn(?![a-z])/i,'VN'],[/中国|china|(?<![a-z])cn(?![a-z])/i,'CN']];
const PREFIX={'204':'NL','208':'FR','214':'ES','222':'IT','228':'CH','232':'AT','234':'GB','235':'GB','238':'DK','240':'SE','242':'NO','244':'FI','248':'EE','250':'RU','255':'UA','262':'DE','268':'PT','272':'IE','274':'IS','276':'AL','278':'MT','280':'CY','282':'GE','286':'TR','302':'CA','310':'US','311':'US','312':'US','313':'US','314':'US','315':'US','316':'US','334':'MX','404':'IN','405':'IN','406':'IN','410':'PK','413':'LK','414':'MM','415':'LB','416':'JO','417':'SY','418':'IQ','419':'KW','420':'SA','421':'YE','422':'OM','424':'AE','425':'IL','426':'BH','427':'QA','428':'MN','429':'NP','430':'AE','431':'AE','432':'IR','440':'JP','441':'JP','450':'KR','452':'VN','454':'HK','455':'MO','456':'KH','457':'LA','460':'CN','461':'CN','466':'TW','470':'BD','502':'MY','505':'AU','510':'ID','515':'PH','520':'TH','525':'SG','530':'NZ'};
const S={token:sessionStorage.getItem('roampilot_token')||sessionStorage.getItem('nexus_token')||'',data:null,timer:null,busy:false,proxyCfg:null,activeReaderKey:null,selectedProfileId:'',pendingDeleteToken:'',pendingDeleteProfileId:'',pendingDeleteTargetLabel:'',deleteReqSeq:0};
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const mql=window.matchMedia?window.matchMedia('(prefers-color-scheme: light)'):null;
function applyTitaniumMode(pref){
  const p=['auto','light','dark'].includes(pref)?pref:'dark';
  const resolved=p==='auto'?(mql&&mql.matches?'light':'dark'):p;
  document.documentElement.dataset.mode=resolved;
  const meta=document.querySelector('meta[name="theme-color"]');
  if(meta)meta.setAttribute('content',resolved==='light'?'#F3F4F8':'#07090E');
  document.querySelectorAll('[data-set-mode]').forEach(b=>b.classList.toggle('active',b.dataset.setMode===p));
  try{localStorage.setItem('roampilot_titanium_mode',p)}catch(_){}
}
(()=>{try{applyTitaniumMode(localStorage.getItem('roampilot_titanium_mode')||'dark')}catch(_){applyTitaniumMode('dark')}})();
if(mql&&mql.addEventListener)mql.addEventListener('change',()=>{try{if((localStorage.getItem('roampilot_titanium_mode')||'auto')==='auto')applyTitaniumMode('auto')}catch(_){}});
document.querySelectorAll('[data-set-mode]').forEach(b=>b.addEventListener('click',()=>applyTitaniumMode(b.dataset.setMode)));
function showNotice(msg,isErr){
  const bar=$('#alertBar');if(!bar)return;
  bar.textContent=msg;
  bar.className='alert-bar'+(isErr?'':' ok');
  if(!isErr){clearTimeout(bar._h);bar._h=setTimeout(()=>bar.classList.add('hide'),3600)}
}
const ERR_MAP={unauthorized:'鉴权失败或令牌已失效，请重新输入 Bearer Token',waiting_for_baseband:'上一次切卡仍在等待基带驻网，请稍后再试',profile_switch_cooldown:'eUICC 芯片复位冷却中，请间隔 15 秒后再切卡',switch_in_progress:'已有切卡任务正在执行，请稍候',exactly_one_profile_must_be_enabled:'芯片内必须且只能有一张 Profile 处于激活状态',profile_not_found:'未找到目标 Profile，请刷新页面后重试',no_profiles:'当前读卡通道内无可用 eSIM 配置',reader_not_selected:'尚未选定读卡器通道，请先切换读卡器',reader_not_found:'未找到指定读卡器通道，请刷新通道列表',gateway_stopped:'手机网关服务未启动',activation_code_required:'请先填写 LPA:1$ 激活码',invalid_controller_url:'控制器地址必须为本机回路地址 (127.0.0.1 / localhost)',custom_rules_too_large:'自定义代理规则数量超出上限',invalid_custom_rules:'自定义代理规则格式无效',invalid_dwell_seconds:'保号驻留时长参数无效',subscription_not_found:'当前未检测到可锁定的活动 SIM 订阅',vowifi_not_ready:'VoWiFi 引擎尚未就绪或未完成 IMS 注册',ledger_not_found:'该卡片尚未建立保号台账记录',cannot_delete_active_profile:'无法删除当前驻网中的卡片，请先切换至其它卡片',cannot_delete_default_profile:'无法删除默认主卡，请先将主卡改绑到其它卡片',delete_target_mismatch:'删除令牌与当前选中 Profile 不匹配，已拒绝删除',invalid_delete_token:'删除确认令牌不匹配',delete_token_expired:'删除确认令牌已过期，请重新申请',profile_alias_ambiguous_use_iccid:'存在同名或同尾号卡片，请在下拉框按具体卡片选择',no_active_profile_to_revert:'当前没有正在进行的临时切卡会话',default_profile_reader_mismatch:'默认主卡位于其它读卡通道，请先切回对应通道',keepalive_restore_failed:'保号完成后回切主卡失败，请手动检查当前驻网卡',injection_failed:'虚拟定位注入失败，请确认已开启模拟位置权限',coordinates_required:'请填写完整的经纬度坐标',latitude_out_of_range:'纬度超出有效范围 (-90 ~ 90)',longitude_out_of_range:'经度超出有效范围 (-180 ~ 180)',alias_required:'卡片名称不能为空',profile_required:'请先选择目标卡片',token_required:'缺少鉴权或确认令牌',invalid_token:'令牌格式无效',invalid_endpoint:'推送端点地址格式无效',request_timeout:'请求处理超时，请稍后重试',request_too_large:'请求体过大，已被网关拦截'};
function explainErr(raw,detail){const code=String(raw||'').trim();if(ERR_MAP[code])return ERR_MAP[code];return detail?(code+' · '+detail):code}
function extractOtpJs(body){
  const t=String(body||'').trim();if(!t)return '';
  const norm=v=>(v&&v.length>2&&v[1]==='-'&&(v.charCodeAt(0)<65||v.charCodeAt(0)>90))?v.slice(2):v;
  const kw=t.match(/(?:验证码|驗證碼|动态码|校验码|安全码|认证码|確認コード|認証コード|코드|(?<![A-Za-z])(?:verification\s*code|security\s*code|auth(?:entication)?\s*code|confirmation\s*code|login\s*code|one-time\s*password|passcode|otp|pin|code)\b)[^\d\r\n]{0,20}?((?:(?<![A-Za-z])[A-Z]-)?[0-9]{4,8})(?![0-9])/i);
  if(kw&&kw[1])return norm(kw[1]);
  const pf=t.match(/\b([A-Z]-[0-9]{4,8})\b/);
  if(pf&&pf[1])return pf[1];
  const curPre=/(?:[¥￥$€£₩#]|尾号|尾號|ending\s+in|(?:\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD|NT\$)))\s*$/i;
  const curSuf=/^\s*(?:元|圆|块|角|分|\b(?:RMB|USD|CNY|HKD|GBP|EUR|TWD|JPY|SGD)\b)/i;
  const all=[...t.matchAll(/(?<![0-9+¥￥$€£₩#.-])([0-9]{4,8})(?![0-9.%元圆块角分])/g)].filter(m=>!curPre.test(t.slice(0,m.index))&&!curSuf.test(t.slice(m.index+m[0].length))).map(m=>m[1]).filter(c=>!(c.length===4&&+c>=1990&&+c<=2035));
  return all.find(c=>c.length===6)||all[0]||'';
}
function stripOtpTag(v){const s=String(v||'').trim();return /^[A-Za-z]-[0-9]+$/.test(s)?s.slice(2):s}
async function api(path,method='GET',body){
  const res=await fetch(path,{method,headers:{Authorization:'Bearer '+S.token,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  const text=await res.text();
  let data={};try{data=text?JSON.parse(text):{}}catch(_){data={raw:text}}
  if(!res.ok){const err=new Error(explainErr(data.error||('HTTP '+res.status),data.detail));err.code=data.error||('HTTP_'+res.status);throw err}
  return data;
}
const ITU_PREFIX=[['89852','HK'],['89853','MO'],['89886','TW'],['89372','EE'],['89995','GE'],['89351','PT'],['89353','IE'],['89358','FI'],['89971','AE'],['89882','INTL'],['89883','INTL'],['8944','GB'],['8965','SG'],['8948','PL'],['8949','DE'],['8981','JP'],['8982','KR'],['8963','PH'],['8986','CN'],['8966','TH'],['8960','MY'],['8984','VN'],['8962','ID'],['8961','AU'],['8964','NZ'],['8933','FR'],['8931','NL'],['8934','ES'],['8939','IT'],['8941','CH'],['8943','AT'],['8901','US']];
function countryOf(alias,prefix){
  const p=String(prefix||'').trim();
  for(const[k,code]of ITU_PREFIX)if(p.startsWith(k))return code;
  if(p&&PREFIX[p])return PREFIX[p];
  for(const[re,code]of KEYWORDS)if(re.test(alias||''))return code;
  return 'INTL';
}
function isoBadge(alias,prefix){return '<span class="iso-badge">'+esc(countryOf(alias,prefix))+'</span>'}
function signalBars(dbm){const n=dbm==null?0:dbm>=-70?4:dbm>=-85?3:dbm>=-100?2:dbm>=-110?1:0;return '<span class="signal" aria-hidden="true">'+[3,6,9,12].map((h,i)=>'<i class="'+(i<n?'on':'')+'" style="height:'+h+'px"></i>').join('')+'</span>'}
function nvramSegs(bytes){
  const ref=512*1024,denom=Math.max(ref,bytes||0),ratio=denom<=0?0:Math.min(1,Math.max(0,(bytes||0)/denom));
  const lit=(bytes||0)<=0?0:Math.max(1,Math.min(12,Math.round(ratio*12)));
  const cls=ratio<.18?'bad':(ratio<.35?'warn':'');
  return '<span class="nvram-bar '+cls+'" aria-hidden="true">'+Array.from({length:12},(_,i)=>'<i class="'+(i<lit?'on':'')+'"></i>').join('')+'</span>';
}
function fmtEpoch(ms){if(!ms)return '—';const d=new Date(ms);const p=n=>String(n).padStart(2,'0');return p(d.getMonth()+1)+'-'+p(d.getDate())+' '+p(d.getHours())+':'+p(d.getMinutes())}
function fmtRemain(sec){if(sec==null)return null;const s=Math.max(0,sec|0);const m=Math.floor(s/60);return String(m).padStart(2,'0')+':'+String(s%60).padStart(2,'0')}
function profileIdOf(p,i){return (p&&(p.id||p.iccid))?String(p.id||p.iccid):String(i+1)}
function renderKeycaps(otp,receivedMs){
  const raw=String(otp||'').trim();
  const copyDigits=stripOtpTag(raw);
  const dash=raw.indexOf('-');
  let prefixHtml='',digitsStr=raw;
  if(dash>0&&dash<raw.length-1){prefixHtml='<span class="keycap-prefix">'+esc(raw.slice(0,dash+1))+'</span>';digitsStr=raw.slice(dash+1)}
  const digits=[...digitsStr];
  const half=digits.length>=4?Math.ceil(digits.length/2):digits.length;
  const caps=prefixHtml+digits.map((ch,idx)=>(idx===half&&digits.length>=4?'<span class="muted" style="padding:0 2px;font-weight:800">•</span>':'')+'<span class="keycap">'+esc(ch)+'</span>').join('');
  const remMs=receivedMs?Math.max(0,600000-Math.max(0,Date.now()-receivedMs)):600000;
  const remainRatio=Math.max(0,Math.min(1,remMs/600000));
  const remSec=Math.ceil(remMs/1000);
  const remLabel=remMs<=0?'已超 10m 有效期':('鲜活余量 '+String(Math.floor(remSec/60)).padStart(2,'0')+':'+String(remSec%60).padStart(2,'0'));
  const barColor=remMs<=0?'var(--muted)':(remainRatio<.35?'var(--warn)':'var(--ok)');
  return '<div class="otp-cabin"><div class="otp-row"><div class="keycaps">'+caps+'</div><button type="button" class="primary" data-act="copyOtp" data-otp="'+esc(copyDigits)+'">复制验证码 '+esc(copyDigits)+'</button></div><div class="decay-meta"><span>10m 鲜活度</span><span>'+remLabel+'</span></div><div class="decay"><i style="width:'+Math.round(remainRatio*100)+'%;background:'+barColor+'"></i></div></div>';
}
function clearPendingDeleteUi(){
  S.pendingDeleteToken='';
  S.pendingDeleteProfileId='';
  S.pendingDeleteTargetLabel='';
  const tk=$('#aToken');if(tk)tk.value='';
  const hint=$('#aDeleteHint');if(hint)hint.textContent='';
}
function syncPendingDeleteHint(){
  const hint=$('#aDeleteHint');if(!hint)return;
  hint.textContent=S.pendingDeleteToken?('安全提示：当前删除令牌仅绑定 '+(S.pendingDeleteTargetLabel||S.pendingDeleteProfileId)):'';
}

function render(){
  const snap={};
  ['pUrl','pSecret','pGroup','locLat','locLng','locName','aProfile','aAlias','aToken','aAc','aCc','aReader'].forEach(id=>{const el=$('#'+id);if(el)snap[id]=el.value});
  const focusId=document.activeElement&&document.activeElement.id;
  const d=S.data||{},st=d.status||{},session=st.session,network=st.network,device=st.device,card=st.card,proxy=st.proxy,guard=st.dataGuard,loc=st.location;
  $('#gwPill').textContent=st.gateway==='running'?'网关在线':'网关已停止';
  $('#gwPill').className='pill '+(st.gateway==='running'?'ok':'bad');
  if(guard){$('#guardPill').classList.remove('hide');$('#guardPill').textContent=guard.enabled?(guard.enforced?'流量卫士 · 已锁定':'流量卫士 · 待命'):'流量卫士 · 关';$('#guardPill').className='pill '+(guard.enabled?(guard.enforced?'ok':'warn'):'')}
  if(proxy){$('#proxyPill').classList.remove('hide');$('#proxyPill').textContent='代理 · '+(proxy.enabled?(proxy.currentNode||'已联动'):'独立');$('#proxyPill').className='pill'}
  if(loc){$('#locPill').classList.remove('hide');$('#locPill').textContent='定位 · '+(loc.injecting?(loc.label||'注入中'):'真实');$('#locPill').className='pill'}

  const sb=[];
  if(session){
    const stateText=session.state==='waiting_for_service'?'基带搜网握手中':session.state==='ready'?'临时接码就绪':'切换中';
    sb.push('<div class="big">'+esc(session.target||'—')+'</div>');
    sb.push('<div class="kv"><span>状态</span><b>'+stateText+'</b></div>');
    if(session.returnTo)sb.push('<div class="kv"><span>回滚主卡</span><b>'+esc(session.returnTo)+'</b></div>');
    const rem=fmtRemain(session.remainingSeconds);
    if(rem)sb.push('<div class="kv"><span>倒计时</span><b class="mono">'+rem+' 后自动回主卡</b></div>');
    else sb.push('<div class="kv"><span>会话模式</span><b>持久驻留</b></div>');
  }else{
    sb.push('<div class="big">主卡常驻待命</div>');
    sb.push('<div class="muted" style="margin-top:4px;margin-bottom:6px">当前无 5 分钟临时接码会话。</div>');
  }
  if(st.defaultProfile)sb.push('<div class="kv"><span>默认主卡</span><b>'+esc(st.defaultProfile)+'</b></div>');
  if(st.keepAliveCount!=null)sb.push('<div class="kv"><span>自动保号规则</span><b>'+st.keepAliveCount+' 条</b></div>');
  sb.push('<div class="row"><button data-act="back" class="primary">切回默认主卡</button><button data-act="default">设当前为主卡</button><button data-act="kick">重搜基站</button><button data-act="retry">补发未送达</button></div>');
  $('#sessionBox').innerHTML=sb.join('');

  const db=[];
  db.push('<div class="kv"><span>监听范围</span><b>'+(st.allowLanHttp?'局域网明文已开放':'仅本机 / Tailscale')+'</b></div>');
  if(st.heartbeatIntervalSeconds!=null)db.push('<div class="kv"><span>心跳节流</span><b class="mono">'+(st.heartbeatIntervalSeconds>=300?'蜂窝省流 5m':'实时 60s')+'</b></div>');
  if(device&&device.batteryPercent!=null){
    db.push('<div class="kv"><span>宿主电量</span><b>'+device.batteryPercent+'% · '+(device.charging?'充电中':'电池供电')+'</b></div>');
    if(device.temperatureCelsius!=null)db.push('<div class="kv"><span>机身温度</span><b class="mono">'+Number(device.temperatureCelsius).toFixed(1)+' °C</b></div>');
    if(device.networkType)db.push('<div class="kv"><span>回传网络</span><b>'+esc(device.networkType)+'</b></div>');
  }
  if(network){
    db.push('<div class="kv"><span>SIM 槽位</span><b>SIM '+(network.slot||'?')+'</b></div>');
    db.push('<div class="kv"><span>语音驻网</span><b>'+esc(network.registration||'—')+(network.roaming?' · 漫游':'')+'</b></div>');
    if(network.carrier)db.push('<div class="kv"><span>驻留运营商</span><b>'+esc(network.carrier)+'</b></div>');
    if(network.signalDbm!=null)db.push('<div class="kv"><span>射频信号</span><b class="mono">'+signalBars(network.signalDbm)+' '+network.signalDbm+' dBm</b></div>');
  }else{
    db.push('<div class="muted">暂无活动订阅或正在搜网。</div>');
  }
  if(card&&card.eid)db.push('<div class="kv"><span>芯片 EID</span><b class="mono">'+esc(card.eid)+'</b></div>');
  if(card&&card.freeNonVolatileMemoryBytes!=null)db.push('<div class="kv"><span>剩余 NVRAM</span><b class="mono">'+nvramSegs(card.freeNonVolatileMemoryBytes)+(card.freeNonVolatileMemoryBytes/1024).toFixed(1)+' KB</b></div>');
  if(st.selectedReader)db.push('<div class="kv"><span>读卡通道</span><b>'+esc(st.selectedReader+(st.selectedChip?(' · '+st.selectedChip):''))+'</b></div>');
  $('#deviceBox').innerHTML=db.join('')||'<div class="muted">无数据</div>';

  const gb=[];const caps=(d.dataGuard&&d.dataGuard.capabilities)||{};
  if(guard){
    gb.push('<div class="kv"><span>防护开关</span><b>'+(guard.enabled?'已启用':'已关闭')+'</b></div>');
    gb.push('<div class="kv"><span>会话锁定</span><b>'+(guard.enforced?'移动数据已锁定关闭':'未强制')+'</b></div>');
    gb.push('<div class="kv"><span>回滚还原</span><b>'+(guard.restoreOnRevert?'开启':'关闭')+'</b></div>');
  }
  gb.push('<div class="kv"><span>MODIFY_PHONE_STATE</span><b>'+(caps.modifyPhoneState?'可用':'不可用')+'</b></div>');
  gb.push('<div class="kv"><span>Root su</span><b>'+(caps.root?'可用':'不可用')+'</b></div>');
  if(!caps.canEnforce)gb.push('<div class="muted" style="margin-top:8px;color:var(--warn)">当前环境无自动断流权限，漫游切卡前请手动关闭系统数据漫游。</div>');
  const subs=(d.dataGuard&&d.dataGuard.subscriptions)||[];
  subs.forEach(s=>{gb.push('<div class="kv"><span>SIM '+(s.slotIndex+1)+' 数据</span><b>'+(s.dataEnabled==null?'未知':(s.dataEnabled?'开启':'关闭'))+(s.roamingEnabled?' · 漫游开启':'')+'</b></div>')});
  gb.push('<div class="row"><button data-act="guardToggle" class="'+(guard&&guard.enabled?'':'primary')+'">'+(guard&&guard.enabled?'关闭流量卫士':'启用流量卫士')+'</button><button data-act="guardApply" '+(caps.canEnforce?'':'disabled')+'>立即锁定当前卡</button></div>');
  $('#guardBox').innerHTML=gb.join('');

  const pb=[];
  if(proxy){
    pb.push('<div class="kv"><span>自动联动</span><b>'+(proxy.enabled?'已启用':'未启用')+'</b></div>');
    pb.push('<div class="kv"><span>当前出口节点</span><b>'+esc(proxy.currentNode||'—')+'</b></div>');
    if(proxy.snapshotNode)pb.push('<div class="kv"><span>切卡前快照</span><b>'+esc(proxy.snapshotNode)+'</b></div>');
  }
  const cfg=S.proxyCfg||{};
  pb.push('<div class="form-split r64-36"><div><label for="pUrl">控制器地址</label><input id="pUrl" class="mono" value="'+esc(cfg.controllerUrl||proxy&&proxy.controllerUrl||'http://127.0.0.1:9090')+'"></div><div><label for="pGroup">策略组</label><input id="pGroup" class="mono" value="'+esc(cfg.targetGroup||proxy&&proxy.targetGroup||'PROXY')+'"></div></div>');
  pb.push('<label for="pSecret">鉴权密钥 Secret（留空不修改）</label><input id="pSecret" type="password" placeholder="••••••">');
  pb.push('<div class="row"><button data-act="proxySave" class="primary">保存并启用</button><button data-act="proxyToggle">'+(proxy&&proxy.enabled?'关闭联动':'开启联动')+'</button><button data-act="proxyTest">测试连接</button></div>');
  $('#proxyBox').innerHTML=pb.join('');

  const lb=[];
  if(loc){
    lb.push('<div class="kv"><span>注入状态</span><b>'+(loc.injecting?'正在注入':'未注入')+'</b></div>');
    if(loc.injecting&&loc.latitude!=null&&loc.longitude!=null){
      lb.push('<div class="kv"><span>当前坐标</span><b class="mono">'+(+loc.latitude).toFixed(5)+', '+(+loc.longitude).toFixed(5)+'</b></div>');
    }
    if(loc.label)lb.push('<div class="kv"><span>地点标签</span><b>'+esc(loc.label)+'</b></div>');
    const prov=(loc.providers&&loc.providers.length)?loc.providers.join(' / '):'无（未激活测试 Provider）';
    lb.push('<div class="kv"><span>生效通道</span><b>'+esc(prov)+'</b></div>');
    lb.push('<div class="kv"><span>权限状态</span><b>'+(loc.isMockApp?'系统已授权':'系统未授权')+' · '+(loc.isShizukuAvailable?'Shizuku 可用':'Shizuku 不可用')+'</b></div>');
    lb.push('<div class="kv"><span>切卡自动注入</span><b>'+(loc.linkageEnabled?'开启':'关闭')+'</b></div>');
  }else{
    lb.push('<div class="muted">暂无定位状态。</div>');
  }
  lb.push('<div class="form-split r50-50"><div><label for="locLat">纬度 Latitude</label><input id="locLat" class="mono" inputmode="decimal" placeholder="22.3193"></div><div><label for="locLng">经度 Longitude</label><input id="locLng" class="mono" inputmode="decimal" placeholder="114.1694"></div></div>');
  lb.push('<label for="locName">代表城市 / 地点备注</label><input id="locName" placeholder="香港尖沙咀">');
  lb.push('<div class="row"><button data-act="locApply" class="primary">注入此坐标</button><button data-act="locStop" '+(loc&&loc.injecting?'':'disabled')+'>停止虚拟定位</button></div>');
  $('#locationBox').innerHTML=lb.join('');

  const profiles=d.profiles||[];
  const kaRules=d.keepAliveRules||[];
  const kaByPid=new Map(kaRules.filter(r=>r&&r.profileId).map(r=>[String(r.profileId),r]));
  const readers=d.readers||[];
  const otherChip=readers.find(r=>String(r.id||'').toLowerCase().startsWith('estk:')&&!r.selected);
  const chipBar=otherChip?'<div class="row" style="margin:0 0 12px"><button data-act="chipQuick" data-reader="'+esc(otherChip.id)+'" class="tonal">一键切至双芯片 '+esc(otherChip.name)+'</button></div>':'';
  $('#profilesBox').innerHTML=chipBar+(profiles.length?profiles.map((p,i)=>{
    const badge=isoBadge(p.alias,p.iccidPrefix);
    const pid=profileIdOf(p,i);
    const ka=kaByPid.get(pid);
    const kaText=ka&&ka.intervalDays?(' · 保号 '+esc(ka.intervalDays)+'d'):'';
    return '<div class="profile'+(p.enabled?' active':'')+'">'+badge+'<div class="meta"><div>'+esc(p.alias||('Profile '+(i+1)))+'</div><small class="mono">'+(p.iccidSuffix?('尾号 '+esc(p.iccidSuffix)):'')+(p.enabled?' · 当前驻网激活':'')+kaText+'</small></div><div class="acts">'+
      (p.enabled?'<button disabled class="tonal">当前驻网</button>':'<button data-act="switch5" data-profile="'+esc(pid)+'" class="primary">5分钟接码</button><button data-act="switchPerm" data-profile="'+esc(pid)+'">持久切卡</button><button data-act="kaNow" data-profile="'+esc(pid)+'">立即保号</button>')+
      '</div></div>';
  }).join(''):'<div class="muted">当前读卡通道内暂无已安装的 eSIM Profile。</div>');

  const messages=d.messages||[];
  $('#smsBox').innerHTML=messages.length?messages.map(m=>{
    const rawSender=String(m.sender||'');
    const isCall=/^(?:\u{1F4DE}\s*)?来电\s*[:·：]/u.test(rawSender);
    const cleanSender=isCall?('呼入来电 · '+(rawSender.replace(/^(?:\u{1F4DE}\s*)?来电\s*[:·：]\s*/u,'').trim()||'未知号码')):rawSender;
    const otpCode=!isCall?(m.otp||extractOtpJs(m.body)):'';
    return '<div class="msg"><div class="top"><span class="mono" style="font-weight:700;color:var(--fg)">'+esc(cleanSender)+'</span><span>'+fmtEpoch(m.receivedAtMillis)+(m.delivered?' · 已投递':' · 待补发')+'</span></div><div class="body">'+esc(m.body)+'</div>'+(otpCode?renderKeycaps(otpCode,m.receivedAtMillis):'')+'</div>';
  }).join(''):'<div class="muted">暂无本机接收到的短信记录。</div>';

  const opts=profiles.map((p,i)=>'<option value="'+esc(profileIdOf(p,i))+'">'+esc((p.alias||('Profile '+(i+1)))+' (尾号 '+(p.iccidSuffix||'?')+')')+'</option>').join('');
  const readerOpts=readers.map(r=>'<option value="'+esc(r.id)+'"'+(r.selected?' selected':'')+'>'+esc((r.selected?'[当前] ':'')+r.name+' ('+r.id+')')+'</option>').join('');
  const activeReaderKey=readers.filter(r=>r.selected).map(r=>r.id).join(',');
  const readerChanged=S.activeReaderKey!=null&&S.activeReaderKey!==activeReaderKey;
  S.activeReaderKey=activeReaderKey;
  $('#advancedBox').innerHTML=
    '<label for="aProfile">目标 Profile</label><select id="aProfile">'+opts+'</select>'+
    '<label for="aAlias">修改卡片备注名</label><input id="aAlias" placeholder="例如 英国主力 +44">'+
    '<div class="row"><button data-act="rename">保存备注名</button><button data-act="kaSet">设 90 天保号</button><button data-act="kaOff">关闭保号</button></div>'+
    '<div class="subpod"><div style="font-size:.73rem;font-weight:800;color:var(--err);letter-spacing:.06em">二步防误删保险舱</div>'+
    '<label for="aToken">一次性删除确认令牌（绑定当前目标卡）</label><input id="aToken" class="mono" placeholder="点击“申请删除令牌”生成">'+
    '<div id="aDeleteHint" class="muted" style="margin-top:6px;color:var(--warn)"></div>'+
    '<div class="row"><button data-act="deleteReq" class="danger">1. 申请删除令牌</button><button data-act="deleteConfirm" class="danger">2. 确认抹除卡片</button><button data-act="deleteCancel">取消删除令牌</button></div></div>'+
    '<div class="subpod"><div style="font-size:.73rem;font-weight:800;color:var(--accent);letter-spacing:.06em">远程写入新 eSIM</div>'+
    '<div class="form-split r72-28"><div><label for="aAc">激活码 LPA:1$…</label><input id="aAc" class="mono" placeholder="LPA:1$smdp$matching-id"></div><div><label for="aCc">确认码（可选）</label><input id="aCc" class="mono" placeholder="可选"></div></div>'+
    '<div class="row"><button data-act="download" class="primary">下载并写入芯片</button></div></div>'+
    (readers.length?'<label for="aReader">物理卡槽 / 双芯片通道</label><select id="aReader">'+readerOpts+'</select><div class="row"><button data-act="reader">切换读卡器 / 芯片</button></div>':'');

  const aProfileEl=$('#aProfile');
  const prevProfileId=snap.aProfile||S.selectedProfileId||'';
  const hasPrevProfile=Boolean(prevProfileId)&&aProfileEl&&[...aProfileEl.options].some(o=>o.value===prevProfileId);
  if(!readerChanged&&hasPrevProfile){
    aProfileEl.value=prevProfileId;
  }
  const nextProfileId=aProfileEl?aProfileEl.value:'';
  const profileTargetChanged=readerChanged||(Boolean(prevProfileId)&&prevProfileId!==nextProfileId);
  S.selectedProfileId=nextProfileId;
  if(profileTargetChanged){
    S.deleteReqSeq++;
  }
  if(profileTargetChanged||!S.pendingDeleteProfileId||S.pendingDeleteProfileId!==nextProfileId){
    S.pendingDeleteToken='';
    S.pendingDeleteProfileId='';
    S.pendingDeleteTargetLabel='';
  }

  Object.keys(snap).forEach(id=>{
    if(id==='aProfile')return;
    if(id==='aReader'&&readerChanged)return;
    if((id==='aAlias'||id==='aToken')&&profileTargetChanged)return;
    if(snap[id]==null||snap[id]==='')return;
    const el=$('#'+id);if(!el)return;
    if(el.tagName==='SELECT'){if([...el.options].some(o=>o.value===snap[id]))el.value=snap[id]}
    else el.value=snap[id];
  });
  if(S.pendingDeleteToken&&S.pendingDeleteProfileId===nextProfileId){const tk=$('#aToken');if(tk)tk.value=S.pendingDeleteToken}
  syncPendingDeleteHint();
  if(focusId&&!(profileTargetChanged&&(focusId==='aAlias'||focusId==='aToken'))){const fe=$('#'+focusId);if(fe)try{fe.focus()}catch(_){}}
}

async function refresh(quiet){
  if(S.busy)return;S.busy=true;
  try{
    S.data=await api('/api/v1/dashboard');
    $('#login').classList.add('hide');$('#app').classList.remove('hide');
    render();
  }catch(e){
    if(!quiet)showNotice('刷新失败：'+e.message,true);
    if(/401|unauthorized|invalid_token/i.test((e&&e.code)||e.message)){if(S.timer){clearInterval(S.timer);S.timer=null}$('#login').classList.remove('hide');$('#app').classList.add('hide');showNotice('访问令牌无效或已过期，请重新输入网关 Bearer Token。',true)}
  }finally{S.busy=false}
}

document.addEventListener('change',ev=>{
  if(ev.target&&ev.target.id==='aProfile'){
    const nextId=ev.target.value||'';
    if(S.selectedProfileId&&S.selectedProfileId!==nextId){
      S.deleteReqSeq++;
      const al=$('#aAlias');if(al)al.value='';
      clearPendingDeleteUi();
    }
    S.selectedProfileId=nextId;
  }
});

document.addEventListener('click',async ev=>{
  const btn=ev.target.closest('[data-act]');if(!btn)return;
  const act=btn.dataset.act;
  const targetProfile=btn.dataset.profile||btn.dataset.idx;
  const run=async(fn,okMsg)=>{btn.disabled=true;try{const r=await fn();showNotice(okMsg||'完成',false);await refresh(true);return r}catch(e){showNotice(e.message,true)}finally{btn.disabled=false}};
  if(act==='back')return run(()=>api('/api/v1/back','POST',{}),'已切回默认主卡');
  if(act==='default')return run(()=>api('/api/v1/default','POST',{}),'已设为默认主卡');
  if(act==='kick')return run(()=>api('/api/v1/network/kick','POST',{}),'已向基带下发快速重搜指令');
  if(act==='retry')return run(()=>api('/api/v1/sms/retry','POST',{}),'已触发补发');
  if(act==='deleteCancel')return run(async()=>{clearPendingDeleteUi();return api('/api/v1/delete/cancel','POST',{})},'已取消待删除令牌');
  if(act==='switch5')return run(()=>api('/api/v1/switch','POST',{profile:String(targetProfile),temporaryMinutes:5}),'已开始切卡（5分钟后回滚）');
  if(act==='switchPerm')return run(()=>api('/api/v1/switch','POST',{profile:String(targetProfile)}),'已开始常驻切卡');
  if(act==='kaNow')return run(()=>api('/api/v1/keepalive','POST',{profile:String(targetProfile),runNow:true}),'保号任务已启动');
  if(act==='kaSet')return run(()=>api('/api/v1/keepalive','POST',{profile:$('#aProfile').value,intervalDays:90}),'已设定 90 天保号');
  if(act==='kaOff')return run(()=>api('/api/v1/keepalive','POST',{profile:$('#aProfile').value,intervalDays:0}),'已关闭定时保号');
  if(act==='rename')return run(async()=>{const r=await api('/api/v1/rename','POST',{profile:$('#aProfile').value,alias:$('#aAlias').value});const al=$('#aAlias');if(al)al.value='';return r},'已重命名');
  if(act==='deleteReq')return (async()=>{
    const sel=$('#aProfile');
    const pid=sel?sel.value:'';
    if(!pid){showNotice('请先选择目标 Profile',true);return}
    const reqSeq=++S.deleteReqSeq;
    const reqReaderKey=S.activeReaderKey;
    btn.disabled=true;
    try{
      const r=await api('/api/v1/delete/request','POST',{profile:pid});
      const boundId=(r&&(r.profileId||r.id||r.iccid))?String(r.profileId||r.id||r.iccid):String(pid);
      const curSel=$('#aProfile');
      const curPid=curSel?curSel.value:'';
      if(reqSeq!==S.deleteReqSeq||reqReaderKey!==S.activeReaderKey||curPid!==boundId){
        showNotice('目标 Profile 已切换，已丢弃原卡的删除令牌',true);
        return;
      }
      const suffix=(r&&r.iccidSuffix)?String(r.iccidSuffix):(boundId.length>=4?boundId.slice(-4):boundId);
      const boundLabel=(r.target||'目标卡')+(suffix?(' (尾号 '+suffix+')'):'');
      S.pendingDeleteToken=r.token||'';
      S.pendingDeleteProfileId=boundId;
      S.pendingDeleteTargetLabel=boundLabel;
      const tk=$('#aToken');if(tk)tk.value=S.pendingDeleteToken;
      syncPendingDeleteHint();
      showNotice('删除令牌已生成（绑定：'+boundLabel+'）',false);
      await refresh(true);
    }catch(e){showNotice(e.message,true)}finally{btn.disabled=false}
  })();
  if(act==='deleteConfirm')return (async()=>{
    const sel=$('#aProfile');
    const curPid=sel?sel.value:'';
    const tk=$('#aToken');
    const tok=(tk?tk.value:'').trim();
    if(!curPid){showNotice('请先选择目标 Profile',true);return}
    if(!tok){showNotice('请先填写删除确认令牌',true);return}
    if(S.pendingDeleteToken&&tok===S.pendingDeleteToken&&S.pendingDeleteProfileId!==curPid){
      clearPendingDeleteUi();
      showNotice('删除令牌与当前选中 Profile 不匹配，已取消，请重新申请',true);
      return;
    }
    btn.disabled=true;
    try{
      const r=await api('/api/v1/delete/confirm','POST',{token:tok,profile:curPid});
      clearPendingDeleteUi();
      showNotice('已删除：'+(r.target||curPid),false);
      await refresh(true);
    }catch(e){
      if((e&&e.code)==='delete_target_mismatch'||e.message==='delete_target_mismatch'){
        clearPendingDeleteUi();
        showNotice(ERR_MAP.delete_target_mismatch,true);
      }else{
        showNotice(e.message,true);
      }
    }finally{btn.disabled=false}
  })();
  if(act==='download')return run(()=>api('/api/v1/download','POST',{activationCode:$('#aAc').value,confirmationCode:$('#aCc').value||undefined}),'下载已完成');
  if(act==='reader')return run(()=>{const sel=$('#aReader');return api('/api/v1/reader','POST',{reader:sel?sel.value:'1'})},'已切换读卡器/芯片');
  if(act==='chipQuick')return run(()=>api('/api/v1/reader','POST',{reader:btn.dataset.reader}),'已切换芯片');
  if(act==='guardToggle')return run(()=>api('/api/v1/dataguard','POST',{enabled:!(S.data&&S.data.status&&S.data.status.dataGuard&&S.data.status.dataGuard.enabled)}),'流量卫士已更新');
  if(act==='guardApply')return run(()=>api('/api/v1/dataguard/apply','POST',{}),'已锁定当前卡数据');
  if(act==='proxyToggle')return run(()=>api('/api/v1/proxy/config','POST',{enabled:!(S.data&&S.data.status&&S.data.status.proxy&&S.data.status.proxy.enabled)}),'代理联动开关已更新');
  if(act==='proxyTest')return (async()=>{
    btn.disabled=true;
    try{
      const r=await api('/api/v1/proxy/test','POST',{controllerUrl:$('#pUrl').value,secret:$('#pSecret').value||undefined});
      showNotice(r.alive?('连接成功 · '+(r.version||'ok')):('连接失败 · '+(r.error||'')),!r.alive);
    }catch(e){showNotice(e.message,true)}finally{btn.disabled=false}
  })();
  if(act==='proxySave')return run(async()=>{
    const secEl=$('#pSecret');
    const body={enabled:true,controllerUrl:$('#pUrl').value,targetGroup:$('#pGroup').value};
    if(secEl&&secEl.value)body.secret=secEl.value;
    await api('/api/v1/proxy/config','POST',body);
    if(secEl)secEl.value='';
    S.proxyCfg={enabled:true,controllerUrl:body.controllerUrl,targetGroup:body.targetGroup};
    return S.proxyCfg;
  },'代理联动已保存并启用');
  if(act==='locApply')return (async()=>{
    const lat=parseFloat($('#locLat').value),lng=parseFloat($('#locLng').value);
    if(!isFinite(lat)||!isFinite(lng)){showNotice('请填写有效的经纬度',true);return}
    btn.disabled=true;
    try{
      const r=await api('/api/v1/location','POST',{latitude:lat,longitude:lng,label:$('#locName').value||undefined});
      showNotice(r.success?'已注入虚拟定位':'注入失败：请检查模拟位置权限',!r.success);
      await refresh(true);
    }catch(e){showNotice(e.message,true)}finally{btn.disabled=false}
  })();
  if(act==='locStop')return run(()=>api('/api/v1/location','DELETE',{}),'已停止虚拟定位');
  if(act==='copyOtp'){
    const otp=btn.dataset.otp||'';
    try{await navigator.clipboard.writeText(otp);showNotice('验证码 '+otp+' 已复制',false)}catch(_){showNotice('验证码：'+otp,false)}
    return;
  }
});

$('#loginBtn').onclick=async()=>{
  S.token=$('#token').value.trim();sessionStorage.setItem('roampilot_token',S.token);
  await refresh();
  if(!$('#app').classList.contains('hide')){startTimer();showNotice('已连接网关控制台',false)}
};
$('#token').addEventListener('keydown',e=>{if(e.key==='Enter')$('#loginBtn').click()});
$('#refresh').onclick=()=>refresh();

function startTimer(){
  if(S.timer)clearInterval(S.timer);
  S.timer=setInterval(()=>{if(!document.hidden)refresh(true)},8000);
}
(async()=>{
  if(!S.token){$('#login').classList.remove('hide');return}
  await refresh();
  if(!$('#app').classList.contains('hide'))startTimer();
})();
</script>
</body></html>''';
}

class _RemoteDefault {
  const _RemoteDefault({
    required this.iccid,
    required this.alias,
    required this.readerId,
    this.chipSelector,
  });

  final String iccid;
  final String alias;
  final String readerId;
  final String? chipSelector;

  Map<String, Object?> toJson() => {
    'iccid': iccid,
    'alias': alias,
    'readerId': readerId,
    if (chipSelector != null) 'chipSelector': chipSelector,
  };

  factory _RemoteDefault.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('invalid default profile');
    final map = Map<String, Object?>.from(value);
    if (map['iccid'] is! String || map['alias'] is! String || map['readerId'] is! String) {
      throw const FormatException('invalid default profile');
    }
    return _RemoteDefault(
      iccid: map['iccid']! as String,
      alias: map['alias']! as String,
      readerId: map['readerId']! as String,
      chipSelector: map['chipSelector'] is String ? map['chipSelector']! as String : null,
    );
  }
}

class _RemoteSession {
  const _RemoteSession({
    required this.state,
    required this.targetIccid,
    required this.targetAlias,
    required this.defaultIccid,
    required this.defaultAlias,
    this.defaultReaderId,
    this.defaultChipSelector,
    required this.readerId,
    required this.deadlineEpochMillis,
    this.guardSubscriptionId,
    this.guardDataEnabledBefore,
    this.guardRoamingEnabledBefore,
    this.guardEnforced = false,
  });

  final String state;
  final String targetIccid;
  final String targetAlias;
  final String defaultIccid;
  final String defaultAlias;
  final String? defaultReaderId;
  final String? defaultChipSelector;
  final String readerId;
  final int deadlineEpochMillis;

  /// Subscription the data safeguard locked down for this session, and the
  /// state it found first, so a revert restores the phone exactly as it was.
  final int? guardSubscriptionId;
  final bool? guardDataEnabledBefore;
  final bool? guardRoamingEnabledBefore;
  final bool guardEnforced;

  _RemoteSession copyWith({
    String? state,
    String? targetAlias,
    String? defaultIccid,
    String? defaultAlias,
    Object? defaultReaderId = _absent,
    Object? defaultChipSelector = _absent,
    Object? guardSubscriptionId = _absent,
    Object? guardDataEnabledBefore = _absent,
    Object? guardRoamingEnabledBefore = _absent,
    bool? guardEnforced,
  }) => _RemoteSession(
    state: state ?? this.state,
    targetIccid: targetIccid,
    targetAlias: targetAlias ?? this.targetAlias,
    defaultIccid: defaultIccid ?? this.defaultIccid,
    defaultAlias: defaultAlias ?? this.defaultAlias,
    defaultReaderId: defaultReaderId == _absent
        ? this.defaultReaderId
        : defaultReaderId as String?,
    defaultChipSelector: defaultChipSelector == _absent
        ? this.defaultChipSelector
        : defaultChipSelector as String?,
    readerId: readerId,
    deadlineEpochMillis: deadlineEpochMillis,
    guardSubscriptionId: guardSubscriptionId == _absent
        ? this.guardSubscriptionId
        : guardSubscriptionId as int?,
    guardDataEnabledBefore: guardDataEnabledBefore == _absent
        ? this.guardDataEnabledBefore
        : guardDataEnabledBefore as bool?,
    guardRoamingEnabledBefore: guardRoamingEnabledBefore == _absent
        ? this.guardRoamingEnabledBefore
        : guardRoamingEnabledBefore as bool?,
    guardEnforced: guardEnforced ?? this.guardEnforced,
  );

  Map<String, Object?> toJson() => {
    'state': state,
    'targetIccid': targetIccid,
    'targetAlias': targetAlias,
    'defaultIccid': defaultIccid,
    'defaultAlias': defaultAlias,
    if (defaultReaderId != null) 'defaultReaderId': defaultReaderId,
    if (defaultChipSelector != null) 'defaultChipSelector': defaultChipSelector,
    'readerId': readerId,
    'deadlineEpochMillis': deadlineEpochMillis,
    'guardSubscriptionId': guardSubscriptionId,
    'guardDataEnabledBefore': guardDataEnabledBefore,
    'guardRoamingEnabledBefore': guardRoamingEnabledBefore,
    'guardEnforced': guardEnforced,
  };

  factory _RemoteSession.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('invalid session');
    final map = Map<String, Object?>.from(value);
    if (map['state'] is! String ||
        map['targetIccid'] is! String ||
        map['targetAlias'] is! String ||
        map['defaultIccid'] is! String ||
        map['defaultAlias'] is! String ||
        map['readerId'] is! String ||
        map['deadlineEpochMillis'] is! int) {
      throw const FormatException('invalid session');
    }
    return _RemoteSession(
      state: map['state']! as String,
      targetIccid: map['targetIccid']! as String,
      targetAlias: map['targetAlias']! as String,
      defaultIccid: map['defaultIccid']! as String,
      defaultAlias: map['defaultAlias']! as String,
      defaultReaderId: map['defaultReaderId'] is String
          ? map['defaultReaderId']! as String
          : null,
      defaultChipSelector: map['defaultChipSelector'] is String
          ? map['defaultChipSelector']! as String
          : null,
      readerId: map['readerId']! as String,
      deadlineEpochMillis: map['deadlineEpochMillis']! as int,
      guardSubscriptionId: map['guardSubscriptionId'] is int
          ? map['guardSubscriptionId'] as int
          : null,
      guardDataEnabledBefore: map['guardDataEnabledBefore'] is bool
          ? map['guardDataEnabledBefore'] as bool
          : null,
      guardRoamingEnabledBefore: map['guardRoamingEnabledBefore'] is bool
          ? map['guardRoamingEnabledBefore'] as bool
          : null,
      guardEnforced: map['guardEnforced'] == true,
    );
  }
}

class _PendingDeletion {
  _PendingDeletion({
    required this.token,
    required this.iccid,
    required this.alias,
    required this.expiresAt,
  });

  final String token;
  final String iccid;
  final String alias;
  final DateTime expiresAt;
  int failedAttempts = 0;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class _PendingVoWifiSms {
  const _PendingVoWifiSms({
    required this.nonce,
    required this.peer,
    required this.text,
    required this.expiresAt,
  });

  final String nonce;
  final String peer;
  final String text;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class _ActiveVoWifiUssdSession {
  const _ActiveVoWifiUssdSession({
    required this.nonce,
    required this.sessionId,
    required this.initialCode,
    required this.expiresAt,
  });

  final String nonce;
  final String sessionId;
  final String initialCode;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

class _TelegramButton {
  const _TelegramButton(
    this.text,
    this.callbackData, {
    this.style,
  }) : copyText = null,
       webAppUrl = null;

  const _TelegramButton.copy(
    this.text,
    String this.copyText, {
    // ignore: unused_element_parameter
    this.style,
  }) : callbackData = '',
       webAppUrl = null;

  const _TelegramButton.webApp(
    this.text,
    String this.webAppUrl, {
    // ignore: unused_element_parameter
    this.style,
  }) : callbackData = '',
       copyText = null;

  static const Set<String> validStyles = <String>{
    'primary',
    'success',
    'danger',
  };

  final String text;
  final String callbackData;
  final String? copyText;
  final String? webAppUrl;
  final String? style;

  bool get isValid {
    if (style != null && !validStyles.contains(style)) return false;
    if (copyText != null) {
      return copyText!.isNotEmpty && copyText!.length <= 256;
    }
    if (webAppUrl != null) {
      final uri = Uri.tryParse(webAppUrl!);
      return uri != null &&
          uri.scheme.toLowerCase() == 'https' &&
          uri.host.isNotEmpty;
    }
    final cbBytes = utf8.encode(callbackData).length;
    return cbBytes >= 1 && cbBytes <= _TelegramReply.maxCallbackDataBytes;
  }

  Map<String, Object?> toJson() {
    if (copyText != null) {
      return {
        'text': text,
        'copy_text': {'text': copyText!},
        if (style != null) 'style': style,
      };
    }
    if (webAppUrl != null) {
      return {
        'text': text,
        'web_app': {'url': webAppUrl!},
        if (style != null) 'style': style,
      };
    }
    return {
      'text': text,
      'callback_data': callbackData,
      if (style != null) 'style': style,
    };
  }
}

class _TelegramReply {
  const _TelegramReply(
    this.text, {
    this.keyboard = const <List<_TelegramButton>>[],
    this.editMessageId,
  });

  static const int _maxTelegramTextLength = 4000;
  static const int _maxTelegramButtons = 96;
  static const int maxCallbackDataBytes = 64;

  final String text;
  final List<List<_TelegramButton>> keyboard;
  final int? editMessageId;

  _TelegramReply withEditMessageId(int messageId) => _TelegramReply(
    text,
    keyboard: keyboard,
    editMessageId: messageId,
  );

  static String _safeTruncateHtml(String html) {
    if (html.length <= _maxTelegramTextLength) return html;
    const suffix = '\n…（内容过长已截断）';
    final plain = html
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&');
    final chars = plain.characters;
    var limit = min(chars.length, _maxTelegramTextLength - 64);
    var escaped = const HtmlEscape(
      HtmlEscapeMode.element,
    ).convert(chars.take(limit).toString());
    while (escaped.length + suffix.length > _maxTelegramTextLength && limit > 32) {
      limit = (limit * 0.85).floor();
      escaped = const HtmlEscape(
        HtmlEscapeMode.element,
      ).convert(chars.take(limit).toString());
    }
    return '$escaped$suffix';
  }

  Map<String, Object?> toPayload(String chatId, {bool forEdit = false}) {
    final safeText = _safeTruncateHtml(text);
    final safeKeyboard = <List<Map<String, Object?>>>[];
    var buttonCount = 0;
    for (final row in keyboard) {
      if (row.isEmpty) continue;
      final validRow = <Map<String, Object?>>[];
      for (final btn in row) {
        if (buttonCount + validRow.length >= _maxTelegramButtons) break;
        if (!btn.isValid) continue;
        validRow.add(btn.toJson());
      }
      if (validRow.isEmpty) continue;
      safeKeyboard.add(validRow);
      buttonCount += validRow.length;
      if (buttonCount >= _maxTelegramButtons) break;
    }
    return {
      'chat_id': chatId,
      if (forEdit && editMessageId != null) 'message_id': editMessageId,
      'text': safeText,
      'parse_mode': 'HTML',
      if (safeKeyboard.isNotEmpty)
        'reply_markup': {
          'inline_keyboard': safeKeyboard,
        },
    };
  }
}

/// Public immutable snapshot of a scheduled auto-switch Cron Keep-Alive rule,
/// shared between Telegram `/keepalive` and the in-app Keep-Alive Ledger.
class KeepAliveCronRule {
  const KeepAliveCronRule({
    required this.iccid,
    required this.alias,
    required this.intervalDays,
    required this.dwellSeconds,
    required this.lastRunEpochMillis,
    this.readerId,
    this.chipSelector,
  });

  final String iccid;
  final String alias;
  final int intervalDays;
  final int dwellSeconds;
  final int lastRunEpochMillis;
  final String? readerId;
  final String? chipSelector;

  int get nextRunEpochMillis =>
      lastRunEpochMillis + intervalDays * 24 * 60 * 60 * 1000;
}

class _KeepAliveRule {
  const _KeepAliveRule({
    required this.iccid,
    required this.alias,
    required this.intervalDays,
    required this.dwellSeconds,
    required this.lastRunEpochMillis,
    this.readerId,
    this.chipSelector,
  });

  final String iccid;
  final String alias;
  final int intervalDays;
  final int dwellSeconds;
  final int lastRunEpochMillis;
  final String? readerId;
  final String? chipSelector;

  int get nextRunEpochMillis =>
      lastRunEpochMillis + intervalDays * 24 * 60 * 60 * 1000;

  _KeepAliveRule copyWith({
    String? alias,
    int? intervalDays,
    int? dwellSeconds,
    int? lastRunEpochMillis,
    String? readerId,
    Object? chipSelector = _absent,
  }) => _KeepAliveRule(
    iccid: iccid,
    alias: alias ?? this.alias,
    intervalDays: intervalDays ?? this.intervalDays,
    dwellSeconds: dwellSeconds ?? this.dwellSeconds,
    lastRunEpochMillis: lastRunEpochMillis ?? this.lastRunEpochMillis,
    readerId: readerId ?? this.readerId,
    chipSelector: chipSelector == _absent
        ? this.chipSelector
        : chipSelector as String?,
  );

  Map<String, Object?> toJson() => {
    'iccid': iccid,
    'alias': alias,
    'intervalDays': intervalDays,
    'dwellSeconds': dwellSeconds,
    'lastRunEpochMillis': lastRunEpochMillis,
    'nextRunEpochMillis': nextRunEpochMillis,
    if (readerId != null) 'readerId': readerId,
    if (chipSelector != null) 'chipSelector': chipSelector,
  };

  factory _KeepAliveRule.fromJson(Map value) {
    final map = Map<Object?, Object?>.from(value);
    return _KeepAliveRule(
      iccid: '${map['iccid'] ?? ''}',
      alias: '${map['alias'] ?? ''}',
      intervalDays: (map['intervalDays'] as num?)?.toInt() ?? 90,
      dwellSeconds: (map['dwellSeconds'] as num?)?.toInt() ?? 180,
      lastRunEpochMillis: (map['lastRunEpochMillis'] as num?)?.toInt() ?? 0,
      readerId: map['readerId'] is String ? map['readerId']! as String : null,
      chipSelector: map['chipSelector'] is String
          ? map['chipSelector']! as String
          : null,
    );
  }
}

class _PendingKeepAliveRestore {
  const _PendingKeepAliveRestore({
    this.readerId,
    this.chipSelector,
  });

  final String? readerId;
  final String? chipSelector;

  bool get hasTarget =>
      (readerId != null && readerId!.isNotEmpty) ||
      (chipSelector != null && chipSelector!.isNotEmpty);

  Map<String, Object?> toJson() => {
    if (readerId != null && readerId!.isNotEmpty) 'readerId': readerId,
    if (chipSelector != null && chipSelector!.isNotEmpty)
      'chipSelector': chipSelector,
  };

  factory _PendingKeepAliveRestore.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('invalid pending keep-alive restore');
    }
    final map = Map<Object?, Object?>.from(value);
    final rawReader =
        map['readerId'] is String ? map['readerId']! as String : null;
    final rawChip =
        map['chipSelector'] is String ? map['chipSelector']! as String : null;
    return _PendingKeepAliveRestore(
      readerId: (rawReader != null && rawReader.isNotEmpty) ? rawReader : null,
      chipSelector: (rawChip != null && rawChip.isNotEmpty) ? rawChip : null,
    );
  }
}
