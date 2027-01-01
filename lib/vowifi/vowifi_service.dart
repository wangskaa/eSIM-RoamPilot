import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import '../adapter/ble/bee_sim_adapter.dart';
import '../adapter/ble/nble_sim_adapter.dart';
import '../adapter/ble/red_ble_adapter.dart';
import '../adapter/ble/red_ble2_adapter.dart';
import '../adapter/ble/sim_link_adapter.dart';
import '../adapter/ble/ty_ble_adapter.dart';
import '../adapter/ccid/ccid_adapter.dart';
import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../services/card_ledger_service.dart';
import '../services/database_service.dart';
import '../services/profile_metadata_service.dart';
import '../services/sms_relay_service.dart';
import '../services/sim_pin_service.dart';
import 'session_owner.dart';
import '../utils/mcc_mapper.dart';
import '../utils/platform_adapter.dart';
import '../utils/swallowed_error.dart';
import '../utils/vowifi_reader_support.dart';
import 'apdu_exchange.dart';
import 'call_store.dart';
import 'connection_diagnostics.dart';
import 'message_store.dart';
import 'notifications.dart';
import 'omapi_apdu_bridge.dart';
import 'reader_lease.dart';
import 'settings_store.dart';
import 'subscriber_number.dart';
import 'vowifi_auto_restore.dart';
import 'vowifi_log_store.dart';

class VoWifiService extends ChangeNotifier {
  static final Logger _log = Logger('VoWifiService');

  VoWifiService({
    required this.adapter,
    required this.reader,
    String? profileIccid,
    MethodChannel? channel,
    VoWifiMessageStore? messages,
    VoWifiNotifications? notifications,
    VoWifiCallStore? calls,
  }) : _channel = channel ?? const MethodChannel('proletarius/vowifi'),
       _messages = messages ?? VoWifiMessageStore(),
       _notifications = notifications ?? const LocalVoWifiNotifications(),
       _calls = calls ?? VoWifiCallStore(),
       _lineKey = profileIccid ?? reader.id {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final Adapter adapter;
  final Reader reader;
  final MethodChannel _channel;
  final VoWifiMessageStore _messages;
  final VoWifiNotifications _notifications;
  final VoWifiCallStore _calls;
  final VoWifiSettingsStore _settings = VoWifiSettingsStore();
  final VoWifiConnectionDiagnostics _diagnostics =
      VoWifiConnectionDiagnostics();
  String _lineKey;
  VoWifiReaderLease? _lease;
  OmapiVoWifiApduBridge? _omapiBridge;
  StreamSubscription<EuiccPortState>? _readerSubscription;
  Future<void> _apduTail = Future<void>.value();
  Future<void> _callHistoryTail = Future<void>.value();
  Completer<void>? _startingDone;
  Future<void>? _stopping;
  bool _cancelStart = false;
  bool _nativeMayBeRunning = false;
  bool _acceptingApdus = false;
  bool _disposed = false;
  int _generation = 0;
  String? _numberCacheKey;
  SubscriberNumber? _numberCache;
  String? _lastLoggedPhase;
  String? _lastLoggedIkeStage;
  String? _lastLoggedEpdg;
  bool _lastLoggedRegistered = false;
  bool _userConfiguredExplicitProxy = false;
  String? _lastLoggedError;
  String? _lastLoggedCallState;
  String? _lastSyncedMsisdnKey;
  DateTime? _registeredSince;

  Map<String, dynamic> status = {'phase': 'idle'};
  List<Map<String, Object?>> messages = [];
  bool readerReady = false;
  bool simReady = false;
  bool busy = false;
  String? error;
  String? _statusError;
  String? _statusQueryError;
  String? _stopError;
  int _statusRevision = 0;
  String? callHistoryError;
  String? _lastRelayedIncomingCallKey;

  static bool supports(Reader? reader) =>
      supportsMobileVowifiReader(reader) &&
      reader != null &&
      (reader.source is CcidAdapter ||
          reader.source is RedBleAdapter ||
          reader.source is RedBle2Adapter ||
          reader.source is BeeSimAdapter ||
          reader.source is NBLESimAdapter ||
          reader.source is TYBLEAdapter ||
          reader.source is SimLinkAdapter ||
          (PlatformX.isAndroid && reader.source is OmapiAdapter));

  bool get isOmapiTransport => reader.source is OmapiAdapter;
  VoWifiLogStore get logStore => VoWifiLogStore.instance;

  bool get active => _lease != null || _startingDone != null;
  bool get stopping => _stopping != null;
  String get lineKey => _lineKey;
  bool get registered => status['registered'] == true;
  DateTime? get registeredSince => registered ? _registeredSince : null;
  String? get ownPhoneNumber => _ownNumber?.number;
  String? get ownNumberCountryCode => _ownNumber?.countryCode;
  String? get ownNumberDisplay => _ownNumber?.display;

  SubscriberNumber? get _ownNumber {
    if (!registered) {
      _numberCacheKey = null;
      _numberCache = null;
      return null;
    }
    final raw = status['msisdn'];
    if (raw is! String || raw.isEmpty) {
      _numberCacheKey = null;
      _numberCache = null;
      return null;
    }
    final mcc = status['mcc'] is String ? status['mcc'] as String : null;
    // These MCCs span territories with different calling codes; the existing
    // flag mapper has a representative default, not enough evidence to expand
    // a national EF-MSISDN. An explicit international number still works.
    final region = const {'340', '362'}.contains(mcc)
        ? null
        : MccMapper.mccToCountryCode(
            mcc,
            mnc: status['mnc'] is String ? status['mnc'] as String : null,
          );
    final key = '$raw|$region';
    if (key != _numberCacheKey) {
      _numberCacheKey = key;
      _numberCache = SubscriberNumber.parse(raw, homeRegion: region);
    }
    return _numberCache;
  }

  bool get checkingConnection => status['checking_connection'] == true;
  bool get _connectionVerified =>
      !checkingConnection &&
      status['status_uncertain'] != true &&
      status['retrying'] != true;
  bool get messagingReady =>
      registered && _connectionVerified && status['messaging_ready'] == true;
  bool get callReady =>
      registered && _connectionVerified && status['call_ready'] == true;
  String get phase => status['phase'] as String? ?? 'idle';
  Map<String, dynamic> get call => status['call'] is Map
      ? Map<String, dynamic>.from(status['call'] as Map)
      : {};
  bool get inCall => const {
    'incoming',
    'ringing',
    'dialing',
    'calling',
    'early',
    'active',
    'established',
    'connected',
    'outgoing',
    'connecting',
    'cancelling',
  }.contains(call['state']);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> loadMessages() async {
    messages = await _messages.list(_lineKey);
    _changed();
  }

  Future<Map<String, String>> loadSettings() => _settings.load(_lineKey);

  /// Invoke from Connect so iOS can ask permission before the first message.
  /// Denial or an unavailable notification plugin never blocks IMS or storage.
  Future<bool> requestSmsNotifications() async {
    try {
      // Notification initialization/permission is optional. Keep observing the
      // original request after timeout, but let Connect proceed without it.
      return await _notifications.requestPermission().timeout(
        const Duration(seconds: 5),
      );
    } catch (_) {
      return false;
    }
  }

  bool _preserveAutoRestoreNextStartError = false;
  bool _preserveAutoRestoreNextStop = false;

  Future<void> startForAutoRestore(Map<String, dynamic> configuration) {
    _preserveAutoRestoreNextStartError = true;
    return start(configuration);
  }

  Future<void> stopPreservingAutoRestore() {
    _preserveAutoRestoreNextStop = true;
    return stop();
  }

  Future<void> start(Map<String, dynamic> configuration) async {
    final preserveAutoRestoreOnError = _preserveAutoRestoreNextStartError;
    _preserveAutoRestoreNextStartError = false;
    if (active || busy) {
      throw StateError('A Wi-Fi calling session is already active');
    }
    if (!supports(reader)) {
      throw StateError('This reader does not support Wi-Fi calling');
    }
    requireMobileVowifiReader(adapter, reader);
    _generation = DateTime.now().microsecondsSinceEpoch;
    _cancelStart = false;
    error = null;
    _statusError = null;
    _statusQueryError = null;
    _stopError = null;
    _statusRevision++;
    busy = true;
    readerReady = false;
    simReady = false;
    _lastLoggedPhase = null;
    _lastLoggedIkeStage = null;
    _lastLoggedEpdg = null;
    _lastLoggedRegistered = false;
    _lastLoggedError = null;
    _lastLoggedCallState = null;
    _registeredSince = null;
    status = {'phase': 'sim', 'registered': false};
    final startingDone = Completer<void>();
    _startingDone = startingDone;
    final initialLineKey = _lineKey;
    final transportName = reader.source is OmapiAdapter
        ? '本机卡槽 OMAPI'
        : reader.source is CcidAdapter
        ? 'USB CCID 读卡器'
        : '蓝牙读卡器';
    VoWifiLogStore.instance.add(
      'CONN',
      '开始拉起 Wi-Fi 通话 · 读卡器: ${reader.name} ($transportName)',
      level: VoWifiLogLevel.stage,
    );
    _changed();
    try {
      var savedSettings = await _settings.save(_lineKey, configuration);
      if (_cancelStart) return;
      final hasExplicitProxy = (savedSettings['proxy'] ?? '').trim().isNotEmpty;
      _userConfiguredExplicitProxy = hasExplicitProxy;
      final bypassVpn =
          !hasExplicitProxy &&
          (configuration['bypass_vpn'] is bool
              ? configuration['bypass_vpn'] == true
              : savedSettings['bypass_vpn'] != 'false');
      final proxyDesc = hasExplicitProxy
          ? 'SOCKS5 (${savedSettings['proxy']!.trim()})'
          : (bypassVpn ? '直连免代理（绕过本机 VPN 直连物理网卡）' : '直连免代理');
      final epdgDesc = (savedSettings['epdg'] ?? '').trim().isEmpty
          ? '自动按 SIM MCC/MNC 推导'
          : savedSettings['epdg']!.trim();
      VoWifiLogStore.instance.add(
        'CFG',
        '生效参数 · 代理: $proxyDesc · ePDG: $epdgDesc · SMSC: ${(savedSettings['smsc'] ?? '').trim().isEmpty ? '自动读取 EF_PSISMSC/EF_SMSP' : savedSettings['smsc']!.trim()}',
      );
      // If the user previously saved a KeyStore-encrypted PIN for this card,
      // silently unlock PIN1 before handing the reader lease to mobilecore
      // (auto-skipped if only 1 attempt remains so it can never lock PUK).
      if (reader.source is! OmapiAdapter) {
        try {
          await const SimPinService().tryAutoUnlockBeforeVoWifi(
            adapter,
            reader,
            iccid: _lineKey,
          );
        } catch (e, st) { logSwallowed(_log, 'start', e, st); }
      }
      if (_cancelStart) return;
      _lease = await VoWifiReaderLease.acquire(adapter, reader);
      if (reader.source is OmapiAdapter) {
        final fallbackIccid = RegExp(r'^\d{18,20}[fF]?$').hasMatch(_lineKey)
            ? _lineKey
            : null;
        _omapiBridge = OmapiVoWifiApduBridge(
          reader.source as OmapiAdapter,
          fallbackIccid: fallbackIccid,
          onLog: (msg, {level = VoWifiLogLevel.info}) =>
              VoWifiLogStore.instance.add('OMAPI', msg, level: level),
        );
      }
      VoWifiLogStore.instance.add(
        'SIM',
        '读卡器独占租约已获取，开始读取 USIM / ISIM 身份信息…',
        level: VoWifiLogLevel.stage,
      );
      _acceptingApdus = !_cancelStart;
      readerReady = true;
      _readerSubscription = _lease!.source.stateStream.listen((state) {
        if (state == EuiccPortState.closed && _lease != null) {
          error = 'The SIM reader disconnected';
          VoWifiLogStore.instance.add(
            'SIM',
            '读卡器物理连接已断开，正在停止会话',
            level: VoWifiLogLevel.error,
          );
          _changed();
          unawaited(stop().catchError((Object _) {}));
        }
      });
      if (_cancelStart) return;
      _changed();
      // readCard also creates a native engine/Host and must be cancellable.
      _nativeMayBeRunning = true;
      final Map<String, dynamic> identity;
      try {
        identity = await _invoke('command', {
          'action': 'readCard',
          'generation': _generation,
        });
      } finally {
        // Release the OMAPI USIM logical channel immediately after EF reads so
        // zero channels remain open during outer IKE_SA_INIT negotiation.
        // Must execute inside lease.runBatch() so OmapiAdapter.runExclusive()
        // inherits the lease reservation zone instead of deadlocking behind it.
        final bridge = _omapiBridge;
        final lease = _lease;
        if (bridge != null && lease != null) {
          try {
            await lease.runBatch(() => bridge.close());
          } catch (e, st) {
            logSwallowed(_log, 'closeOmapiBridgeAfterReadCard', e, st);
          }
        }
      }
      if (_cancelStart) return;
      final card = identity['card'] is Map
          ? Map<String, dynamic>.from(identity['card'] as Map)
          : identity;
      if (card['imsi'] is! String || (card['imsi'] as String).isEmpty) {
        throw StateError('The active SIM did not provide an IMSI');
      }
      simReady = true;
      final spn = (card['spn'] as String? ?? '').trim();
      final mcc = (card['mcc'] as String? ?? '').trim();
      final mnc = (card['mnc'] as String? ?? '').trim();
      final hasIsim = (card['isim_aid'] as String? ?? '').isNotEmpty;
      final hasSmsc = (card['smsc'] as String? ?? '').isNotEmpty;
      final hasMsisdn = (card['msisdn'] as String? ?? '').isNotEmpty;
      VoWifiLogStore.instance.add(
        'SIM',
        'SIM 读取完成 · PLMN=$mcc-$mnc${spn.isNotEmpty ? ' ($spn)' : ''} · ICCID=${VoWifiLogStore.maskTail(card['iccid']?.toString() ?? '')} · ISIM=${hasIsim ? '有' : '无'} · SMSC=${hasSmsc ? '已读出' : '未配置'} · MSISDN=${hasMsisdn ? '已读出' : '未下发'}',
        level: VoWifiLogLevel.success,
      );
      if (card['iccid'] is String && (card['iccid'] as String).isNotEmpty) {
        final detectedIccid = card['iccid'] as String;
        if (preserveAutoRestoreOnError &&
            VoWifiSessionOwner.isLikelyIccid(initialLineKey) &&
            VoWifiSessionOwner.isLikelyIccid(detectedIccid) &&
            VoWifiSessionOwner.canonicalIccid(initialLineKey) !=
                VoWifiSessionOwner.canonicalIccid(detectedIccid)) {
          VoWifiLogStore.instance.add(
            'CONN',
            '检测到本机卡槽启用卡片已切换 (${VoWifiLogStore.maskTail(initialLineKey)} -> ${VoWifiLogStore.maskTail(detectedIccid)})，已自动取消旧卡后台 Wi-Fi 通话恢复',
            level: VoWifiLogLevel.info,
          );
          await VoWifiAutoRestoreStore.disarm();
          _preserveAutoRestoreNextStop = false;
          _cancelStart = true;
          return;
        }
        _lineKey = detectedIccid;
        var resolvedAlias = VoWifiSessionOwner.instance.aliasForIccid(_lineKey);
        if (resolvedAlias == null || resolvedAlias.isEmpty) {
          try {
            final meta = await (await ProfileMetadataService.getInstance())
                .getAllProfiles();
            final targetKey = VoWifiSessionOwner.canonicalIccid(_lineKey);
            for (final p in meta) {
              if (VoWifiSessionOwner.canonicalIccid(p.iccid) == targetKey) {
                if (p.displayName.trim().isNotEmpty &&
                    p.displayName.trim() != 'Unknown Profile') {
                  resolvedAlias = p.displayName.trim();
                }
                break;
              }
            }
          } catch (e, st) { logSwallowed(_log, 'start', e, st); }
        }
        VoWifiSessionOwner.instance.reportVerifiedSimActiveIccid(
          reader.id,
          _lineKey,
          alias: resolvedAlias,
        );
        if (resolvedAlias != null && resolvedAlias.isNotEmpty) {
          VoWifiLogStore.instance.add(
            'SIM',
            '已识别当前物理启用卡：$resolvedAlias (${VoWifiLogStore.maskTail(_lineKey)})',
            level: VoWifiLogLevel.info,
          );
        }
      }
      // Once ICCID is known, keep each physical card's settings isolated so a
      // previous card's ePDG/SMSC/Proxy/IMEI under reader.id never leaks onto
      // a newly switched SIM. When _lineKey already matched initialLineKey,
      // full UI edits (including clearing fields to '') apply directly.
      final changesForCard = _lineKey == initialLineKey
          ? configuration
          : <String, dynamic>{
              for (final entry in configuration.entries)
                if (entry.value != null &&
                    (entry.value is! String ||
                        (entry.value as String).trim().isNotEmpty))
                  entry.key: entry.value,
            };
      savedSettings = await _settings.save(_lineKey, changesForCard);
      await loadMessages();
      if (_cancelStart) return;
      _nativeMayBeRunning = true;
      final startRevision = _statusRevision;
      final effectiveSaved = Map<String, String>.from(savedSettings);
      if ((effectiveSaved['smsc'] ?? '').trim().isEmpty) {
        effectiveSaved.remove('smsc');
      }
      final rawPort =
          configuration['epdg_port'] ?? effectiveSaved.remove('epdg_port');
      final parsedPort = switch (rawPort) {
        final int p when p >= 1 && p <= 65535 => p,
        final String s => () {
          final p = int.tryParse(s.trim());
          return (p != null && p >= 1 && p <= 65535) ? p : null;
        }(),
        _ => null,
      };
      final customYaml =
          (configuration['carrier_overrides_yaml']?.toString().trim() ?? '')
              .isNotEmpty
          ? configuration['carrier_overrides_yaml'].toString().trimRight()
          : (effectiveSaved['carrier_overrides_yaml']?.trim() ?? '').isNotEmpty
          ? effectiveSaved['carrier_overrides_yaml']!.trimRight()
          : null;
      effectiveSaved.remove('carrier_overrides_yaml');
      // Three UK (234/20) relies on mobilecore's built-in strict certificate
      // profile (`!effective.OverrideMatched` in prebuilt mobilecore.aar), so
      // never inject automatic YAML overrides on 234/20 unless user-supplied.
      final isThreeUk = mcc == '234' && int.tryParse(mnc) == 20;
      // Many 3GPP IMS P-CSCFs (including Vodafone UK / VOXI 234/15) silently
      // ignore client-originated SIP OPTIONS sip:<pcscf> probes while keeping
      // IPsec + NAT-T UDP 4500 + SIP REGISTER alive indefinitely. Disabling
      // periodic OPTIONS prevents false 57-second teardown/reconnect loops.
      final effectiveOverridesYaml =
          customYaml ??
          ((!isThreeUk &&
                  RegExp(r'^\d{3}$').hasMatch(mcc) &&
                  RegExp(r'^\d{2,3}$').hasMatch(mnc))
              ? 'carrier_overrides:\n'
                    '  "$mcc/$mnc":\n'
                    '    nat_keepalive_seconds: 20\n'
                    '    ims_tcp_keepalive_seconds: 25\n'
                    '    ims_options_ping_interval_seconds: 0\n'
              : null);
      VoWifiLogStore.instance.add(
        'IKEv2',
        '启动底层 VoWiFi 引擎，开始建立 IKEv2 / IPsec 隧道与 IMS 注册（NAT-T 20s 保活，被动响应 SIP）…',
        level: VoWifiLogLevel.stage,
      );
      final effectiveBypassVpn =
          (effectiveSaved['proxy'] ?? '').trim().isEmpty &&
          (configuration['bypass_vpn'] is bool
              ? configuration['bypass_vpn'] == true
              : effectiveSaved['bypass_vpn'] != 'false');
      effectiveSaved.remove('bypass_vpn');
      final startPayload = <String, dynamic>{
        ...card,
        ...configuration,
        ...effectiveSaved,
        'bypass_vpn': effectiveBypassVpn,
        'epdg_port': ?parsedPort,
        'carrier_overrides_yaml': ?effectiveOverridesYaml,
        'generation': _generation,
      };
      if (parsedPort == null) {
        startPayload.remove('epdg_port');
      }
      if (effectiveOverridesYaml == null) {
        startPayload.remove('carrier_overrides_yaml');
      }
      final initialStatus = await _invoke(
        'start',
        startPayload,
        throwOnError: false,
      );
      // Events can arrive while native Start is returning its earlier snapshot.
      // Keep a newer event (or Stop) authoritative, as with refreshStatus.
      if (!_cancelStart &&
          startRevision == _statusRevision &&
          initialStatus.containsKey('phase')) {
        _acceptStatus(initialStatus);
      }
    } catch (failure) {
      if (!_cancelStart) {
        error = describeError(failure);
        status = {'phase': 'failed', 'registered': false};
        VoWifiLogStore.instance.add(
          'CONN',
          '启动失败：$error',
          level: VoWifiLogLevel.error,
        );
        _diagnostics.record({
          ...status,
          'error': error,
          'generation': _generation,
        });
        _cancelStart = true;
        rethrow;
      }
    } finally {
      _startingDone = null;
      startingDone.complete();
      busy = _stopping != null;
      if (_cancelStart) {
        final keepDesired =
            preserveAutoRestoreOnError &&
            !VoWifiAutoRestoreStore.isHardAuthOrSimFailure(error);
        // stop is allowed to retry if the native engine could not be stopped.
        if (keepDesired) {
          _preserveAutoRestoreNextStop = true;
        }
        unawaited(stop().catchError((Object _) {}));
      }
      _changed();
    }
  }

  Future<void> stop({bool suspended = false}) {
    final preserveAutoRestore = _preserveAutoRestoreNextStop;
    _preserveAutoRestoreNextStop = false;
    final disarmAutoRestore = !suspended && !preserveAutoRestore;
    if (disarmAutoRestore) {
      unawaited(
        VoWifiAutoRestoreStore.disarm().catchError((Object e, StackTrace st) {
          logSwallowed(_log, 'disarmVoWifiAutoRestoreOnStop', e, st);
        }),
      );
    }
    _cancelStart = true;
    _statusRevision++;
    // Let the physical APDU finish, but stop the remaining commands in its
    // batch and reject new authentication work while teardown is pending.
    _acceptingApdus = false;
    final previous = _stopping;
    if (previous != null) return previous;
    // Install the shared completion before notifying listeners: a listener
    // can request Stop again synchronously while the UI is being updated.
    final completion = Completer<void>();
    _stopping = completion.future;
    unawaited(
      _stop(
        suspended: suspended,
        disarmAutoRestore: disarmAutoRestore,
      ).then(
        (_) {
          _stopping = null;
          busy = false;
          _changed();
          completion.complete();
        },
        onError: (Object failure, StackTrace stack) {
          _stopping = null;
          busy = false;
          _changed();
          completion.completeError(failure, stack);
        },
      ),
    );
    return completion.future;
  }

  Future<void> _stop({
    required bool suspended,
    bool disarmAutoRestore = false,
  }) async {
    busy = true;
    _changed();
    try {
      if (disarmAutoRestore) {
        try {
          await VoWifiAutoRestoreStore.disarm();
        } catch (e, st) {
          logSwallowed(_log, 'awaitDisarmVoWifiAutoRestoreOnStop', e, st);
        }
      }
      if (_nativeMayBeRunning) {
        // Keep the SIM reservation if native stop fails: the engine may still
        // authenticate. Releasing the reader in that case would be unsafe.
        await _invoke(
          'stop',
          disarmAutoRestore ? <String, dynamic>{'disarm_auto_restore': true} : null,
        );
        _nativeMayBeRunning = false;
      }
      // Native cancellation wakes a pending readCard/Start callback first;
      // waiting for startup before cancelling could hold both sides forever.
      await _startingDone?.future;
      await _apduTail;
      await _readerSubscription?.cancel();
      _readerSubscription = null;
      await _callHistoryTail;
      try {
        await _calls.finishActive(lineKey: _lineKey);
      } catch (_) {
        callHistoryError = 'Call history could not be saved on this device';
      }
      final bridge = _omapiBridge;
      _omapiBridge = null;
      final lease = _lease;
      if (bridge != null && lease != null) {
        try {
          await lease.runBatch(() => bridge.close());
        } catch (e, st) { logSwallowed(_log, '_stop', e, st); }
      }
      try {
        await lease?.close();
      } finally {
        _lease = null;
      }
      readerReady = false;
      simReady = false;
      status = {
        'phase': suspended ? 'suspended' : 'stopped',
        'registered': false,
      };
      VoWifiLogStore.instance.add(
        'CONN',
        suspended ? 'Wi-Fi 通话已在后台挂起' : 'Wi-Fi 通话已断开，读卡器连接已释放',
        level: VoWifiLogLevel.stage,
      );
      if (_stopError != null && error == _stopError) error = null;
      _stopError = null;
    } catch (failure) {
      _stopError = describeError(failure);
      error = _stopError;
      VoWifiLogStore.instance.add(
        'CONN',
        '停止会话时出现异常：$_stopError',
        level: VoWifiLogLevel.warn,
      );
      rethrow;
    }
  }

  Future<void> refreshStatus() async {
    if (!active || _nativeMayBeRunning == false) return;
    final generation = _generation;
    final lease = _lease;
    final revision = _statusRevision;
    bool isCurrent() =>
        !_disposed &&
        _nativeMayBeRunning &&
        _stopping == null &&
        generation == _generation &&
        identical(lease, _lease) &&
        revision == _statusRevision;
    try {
      final snapshot = await _invoke(
        'status',
        null,
        throwOnError: false,
      ).timeout(const Duration(seconds: 8));
      if (!isCurrent()) return;
      if (!snapshot.containsKey('phase')) {
        throw StateError('Could not confirm the current connection state');
      }
      _acceptStatus(snapshot);
    } catch (failure) {
      if (!isCurrent()) return;
      // Keep call controls available, but do not advertise stale readiness.
      status = {
        ...status,
        'registered': false,
        'messaging_ready': false,
        'call_ready': false,
        'status_uncertain': true,
      };
      final queryError = describeError(failure);
      if (error == null || error == _statusQueryError) error = queryError;
      _statusQueryError = queryError;
      _changed();
    }
  }

  Future<Map<String, dynamic>> command(
    String action, [
    Map<String, dynamic> arguments = const {},
  ]) async {
    if (!active || busy || _stopping != null) {
      throw StateError('Wi-Fi calling is not ready');
    }
    // Recheck at dispatch as readiness may change after a button was rendered
    // or while the outgoing SMS was being persisted. Existing call controls
    // must remain available throughout a connection check.
    if ((action == 'dial' || action == 'sms') && checkingConnection) {
      throw StateError('Checking connection…');
    }
    if (action == 'dial' && !callReady) {
      throw StateError('Wi-Fi calling is not ready');
    }
    if (action == 'sms' && !messagingReady) {
      throw StateError('IMS messaging is not registered');
    }
    if (action == 'ussd' && !registered) {
      throw StateError('IMS is not registered');
    }
    if (const {'dial', 'answer', 'reject', 'hangup', 'dtmf', 'check_connection'}.contains(action)) {
      final detail = action == 'dial'
          ? ' -> ${arguments['peer']?.toString() ?? ''}'
          : action == 'dtmf'
          ? ' (${arguments['digit'] ?? ''})'
          : '';
      VoWifiLogStore.instance.add(
        action == 'check_connection' ? 'CONN' : 'CALL',
        '执行指令: $action$detail',
      );
    }
    return _invoke('command', {
      ...arguments,
      'action': action,
      'generation': _generation,
    });
  }

  Future<void> sendSms(String recipient, String content) async {
    if (checkingConnection) throw StateError('Checking connection…');
    if (!messagingReady) throw StateError('IMS messaging is not registered');
    VoWifiLogStore.instance.add(
      'SMS',
      '提交发送 VoWiFi 短信 -> $recipient (${content.length} 字符)',
    );
    final id = await _messages.add(
      lineKey: _lineKey,
      peer: recipient,
      content: content,
      direction: 'outgoing',
      state: 'submitting',
    );
    await loadMessages();
    try {
      await command('sms', {'recipient': recipient, 'text': content});
      // A successful submission is not a delivery receipt.
      await _messages.setState(id, 'submitted');
      VoWifiLogStore.instance.add(
        'SMS',
        '短信已成功提交到运营商 IMS 网关 -> $recipient',
        level: VoWifiLogLevel.success,
      );
    } catch (e) {
      await _messages.setState(id, 'failed');
      VoWifiLogStore.instance.add(
        'SMS',
        '发送短信失败：${describeError(e)}',
        level: VoWifiLogLevel.error,
      );
      rethrow;
    } finally {
      await loadMessages();
    }
  }

  /// Sends a 3GPP TS 24.390 USSD-over-IMS query (e.g. `*#100#`, `*#1345#`).
  Future<Map<String, dynamic>> sendUssd(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('USSD 代码不能为空');
    }
    if (checkingConnection) throw StateError('正在校验 IMS 连接，请稍候再试…');
    if (!registered) throw StateError('IMS 尚未完成注册，请等待 Wi-Fi 通话就绪');
    VoWifiLogStore.instance.add('USSD', '发送 USSD 指令：$trimmed');
    try {
      final result = await command('ussd', {'code': trimmed});
      final text = result['text']?.toString().trim() ?? '';
      VoWifiLogStore.instance.add(
        'USSD',
        text.isNotEmpty
            ? 'USSD 响应：$text'
            : 'USSD 已返回 (SIP ${result['sip_code'] ?? '-'})',
        level: VoWifiLogLevel.success,
      );
      return result;
    } catch (e) {
      VoWifiLogStore.instance.add(
        'USSD',
        'USSD 失败：${describeError(e)}',
        level: VoWifiLogLevel.error,
      );
      rethrow;
    }
  }

  /// Replies to an active interactive USSD menu session (`ended == false`).
  Future<Map<String, dynamic>> continueUssd(
    String sessionId,
    String reply,
  ) async {
    final trimmed = reply.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('USSD 回复内容不能为空');
    }
    if (!registered) throw StateError('IMS 尚未完成注册');
    VoWifiLogStore.instance.add('USSD', '回复 USSD 菜单：$trimmed');
    try {
      final result = await command('ussd_continue', {
        'session_id': sessionId,
        'text': trimmed,
      });
      final text = result['text']?.toString().trim() ?? '';
      VoWifiLogStore.instance.add(
        'USSD',
        text.isNotEmpty
            ? 'USSD 响应：$text'
            : 'USSD 已返回 (SIP ${result['sip_code'] ?? '-'})',
        level: VoWifiLogLevel.success,
      );
      return result;
    } catch (e) {
      VoWifiLogStore.instance.add(
        'USSD',
        'USSD 回复失败：${describeError(e)}',
        level: VoWifiLogLevel.error,
      );
      rethrow;
    }
  }

  /// Terminates an open interactive USSD session cleanly via SIP BYE.
  Future<void> cancelUssd(String sessionId) async {
    if (sessionId.trim().isEmpty || !registered) return;
    try {
      await command('ussd_cancel', {'session_id': sessionId.trim()});
    } catch (e, st) { logSwallowed(_log, 'cancelUssd', e, st); }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'storeSMS') {
      final event = _decode(call.arguments);
      if (_lease == null || event['generation'] != _generation) {
        throw PlatformException(
          code: 'SIM_SESSION_CHANGED',
          message: 'The SIM session changed before SMS persistence',
        );
      }
      final messageId = event['message_id'];
      if (messageId is! String ||
          messageId.isEmpty ||
          event['sender'] is! String ||
          event['content'] is! String) {
        throw PlatformException(
          code: 'INVALID_SMS',
          message: 'Invalid incoming SMS',
        );
      }
      final lineKey = _lineKey;
      final VoWifiMessageInsert? saved;
      try {
        final total = event['concat_total'];
        final sequence = event['concat_sequence'];
        final reference = event['concat_reference'];
        final hasConcat =
            total != null || sequence != null || reference != null;
        if (hasConcat &&
            (total is! int ||
                total < 1 ||
                total > 255 ||
                sequence is! int ||
                sequence < 1 ||
                sequence > total ||
                reference is! int ||
                reference < 0 ||
                reference > 65535 ||
                event['sim_id'] is! String)) {
          throw const FormatException('Invalid incoming SMS segments');
        }
        saved = hasConcat && (total as int) > 1
            ? await _messages.addIncomingSegment(
                lineKey: lineKey,
                peer: event['sender'] as String,
                content: event['content'] as String,
                at: event['at'] as String?,
                messageId: messageId,
                simId: event['sim_id'] as String,
                concatReference: reference as int,
                concatTotal: total,
                concatSequence: sequence as int,
              )
            : await _messages.addIncoming(
                lineKey: lineKey,
                peer: event['sender'] as String,
                content: event['content'] as String,
                at: event['at'] as String?,
                messageId: messageId,
              );
      } catch (_) {
        throw PlatformException(
          code: 'SMS_STORAGE_FAILED',
          message: 'Incoming SMS could not be saved on this device',
        );
      }
      if (saved?.inserted == true) {
        VoWifiLogStore.instance.add(
          'SMS',
          '收到 VoWiFi 短信 <- ${event['sender'] as String} (${(event['content'] as String).length} 字符，已入库)',
          level: VoWifiLogLevel.success,
        );
        // Schedule after the commit and isolate presentation from carrier ACK.
        // The row ID and line are captured before a reader/session can change.
        unawaited(
          _notifyIncoming(
            saved!.id,
            lineKey,
            sender: event['sender'] as String,
            content: event['content'] as String,
          ),
        );
        if (PlatformX.isAndroid) {
          final carrier = status['carrier'] is String &&
                  (status['carrier'] as String).isNotEmpty
              ? 'VoWiFi · ${status['carrier']}'
              : 'VoWiFi · $lineKey';
          final atMillis = event['at'] is String
              ? DateTime.tryParse(event['at'] as String)?.millisecondsSinceEpoch
              : null;
          unawaited(
            const SmsRelayService().forwardExternalSms(
              sender: event['sender'] as String,
              body: event['content'] as String,
              carrierName: carrier,
              receivedAtEpochMillis: atMillis,
            ),
          );
        }
      }
      // Carrier acknowledgement depends on the commit above, not presentation.
      unawaited(loadMessages().catchError((Object _) {}));
      return true;
    }
    if (call.method == 'exchangeAPDUs') {
      final request = _decode(call.arguments);
      final completer = Completer<String>();
      _apduTail = _apduTail.then((_) async {
        try {
          final lease = _lease;
          if (!_acceptingApdus ||
              lease == null ||
              request['generation'] != _generation) {
            throw StateError('SIM session changed');
          }
          final commands = request['commands'];
          if (commands is! List || commands.any((value) => value is! String)) {
            throw const FormatException('Invalid SIM command batch');
          }
          final cmdList = commands.cast<String>();
          final sw = Stopwatch()..start();
          final summary = VoWifiLogStore.summarizeApduBatch(cmdList);
          bool isCurrent() =>
              _acceptingApdus &&
              identical(_lease, lease) &&
              adapter.connectedReader?.id == reader.id;
          final bridge = _omapiBridge;
          final responses = await lease.runBatch(
            () => bridge != null
                ? bridge.exchange(cmdList, isCurrent: isCurrent)
                : VoWifiApduExchange(
                    lease.transmit,
                    isCurrent: isCurrent,
                  ).exchange(cmdList),
          );
          sw.stop();
          final lastResp = responses.isNotEmpty ? responses.last : '';
          final lastSw = lastResp.length >= 4
              ? lastResp.substring(lastResp.length - 4).toUpperCase()
              : '--';
          VoWifiLogStore.instance.add(
            'APDU',
            '$summary (${sw.elapsedMilliseconds}ms -> SW=$lastSw)',
          );
          completer.complete(jsonEncode({'responses': responses}));
        } catch (failure) {
          VoWifiLogStore.instance.add(
            'APDU',
            'APDU 交互异常：${describeError(failure)}',
            level: VoWifiLogLevel.warn,
          );
          completer.completeError(
            PlatformException(
              code: 'SIM_APDU_FAILED',
              message: describeError(failure),
            ),
          );
        }
      });
      return completer.future;
    }
    if (call.method == 'event') {
      final event = _decode(call.arguments);
      if (event['generation'] != _generation || _lease == null) return null;
      if (event['type'] == 'sms') {
        // The StoreSMS callback already committed this event before RP-ACK.
        await loadMessages();
      } else if (event['type'] == 'status') {
        _acceptStatus(event);
      } else if (event['type'] == 'native_error') {
        _statusError = null;
        error =
            event['error'] as String? ?? 'The native engine reported an error';
        VoWifiLogStore.instance.add(
          'NATIVE',
          '原生引擎报错：$error',
          level: VoWifiLogLevel.error,
        );
        _diagnostics.record({...status, 'error': error});
        _changed();
      }
      return null;
    }
    if (call.method == 'autoRestoreTick') {
      unawaited(
        VoWifiAutoRestoreService.instance.restoreIfDesired(
          trigger: 'doze_pulse',
        ),
      );
      return true;
    }
    throw MissingPluginException('Unknown Wi-Fi calling callback');
  }

  Future<void> _notifyIncoming(
    int messageId,
    String lineKey, {
    String? sender,
    String? content,
  }) async {
    try {
      await _notifications.showIncoming(
        messageId: messageId,
        lineKey: lineKey,
        sender: sender,
        content: content,
      );
    } catch (e, st) {
      // The saved message remains available in the inbox. Notification failure
      // must not turn a successful SQLite commit into a carrier redelivery.
      logSwallowed(_log, '_showIncomingNotification', e, st);
    }
  }

  void _acceptStatus(Map<String, dynamic> event) {
    if (_lease == null) return;
    if (event['generation'] != null && event['generation'] != _generation) {
      return;
    }
    _statusRevision++;
    if (_statusQueryError != null && error == _statusQueryError) error = null;
    _statusQueryError = null;
    status = event;
    if (registered) {
      final firstRegistration = _registeredSince == null;
      _registeredSince ??= DateTime.now();
      if (firstRegistration && PlatformX.isAndroid && isOmapiTransport) {
        unawaited(
          VoWifiAutoRestoreStore.arm(
            readerId: reader.id,
            lineKey: _lineKey,
          ).catchError((Object e, StackTrace st) {
            logSwallowed(_log, 'armVoWifiAutoRestore', e, st);
          }),
        );
      }
    } else {
      _registeredSince = null;
    }
    _diagnostics.record(event);
    _recordStatusLogs(event);
    _syncDiscoveredMsisdnIfNeeded();
    if (event['call'] is Map) {
      final lineKey = _lineKey;
      final snapshot = Map<String, dynamic>.from(event['call'] as Map);
      final callDir = snapshot['direction']?.toString() ?? '';
      final callState = snapshot['state']?.toString() ?? '';
      if (PlatformX.isAndroid &&
          callDir == 'incoming' &&
          const {'incoming', 'ringing'}.contains(callState)) {
        final peer = snapshot['peer']?.toString() ?? '';
        final startedAt = snapshot['started_at']?.toString() ?? '';
        final dedupKey = '$lineKey|$peer|$startedAt';
        if (_lastRelayedIncomingCallKey != dedupKey) {
          _lastRelayedIncomingCallKey = dedupKey;
          final carrier = status['carrier'] is String &&
                  (status['carrier'] as String).isNotEmpty
              ? 'VoWiFi · ${status['carrier']}'
              : 'VoWiFi · $lineKey';
          unawaited(
            const SmsRelayService().forwardExternalCallAlert(
              caller: peer,
              carrierName: carrier,
            ),
          );
        }
      } else if (callState == 'idle' || callState == 'ended') {
        _lastRelayedIncomingCallKey = null;
      }
      _callHistoryTail = _callHistoryTail.then((_) async {
        try {
          await _calls.record(lineKey: lineKey, call: snapshot);
          callHistoryError = null;
        } catch (_) {
          callHistoryError = 'Call history could not be saved on this device';
        }
        _changed();
      });
    }
    if (event['error'] is String && (event['error'] as String).isNotEmpty) {
      _statusError = event['error'] as String;
      error = _statusError;
    } else {
      // Native status is a complete snapshot. A retry clears its previous
      // connection error before IKE begins; do not display that IMS failure
      // during the next attempt. Independent audio/reader errors stay visible.
      if (error == _statusError) error = null;
      _statusError = null;
    }
    if (phase == 'failed' &&
        event['terminal'] == true &&
        event['retrying'] != true) {
      final diag = event['ike_auth_diagnostic'];
      final diagCode = diag is Map ? diag['failure_code']?.toString() : null;
      if (VoWifiAutoRestoreStore.isHardAuthOrSimFailure(
        error,
        failureCode: diagCode,
      )) {
        VoWifiLogStore.instance.add(
          'CONN',
          '检测到卡片或鉴权终端硬拒绝，已熔断后台自动重连以保护 SIM 卡',
          level: VoWifiLogLevel.warn,
        );
        unawaited(
          VoWifiAutoRestoreStore.disarm().catchError((Object e, StackTrace st) {
            logSwallowed(_log, 'disarmVoWifiAutoRestoreOnHardFail', e, st);
          }),
        );
      }
    }
    _changed();
    // The engine may retry a failed IKE/IMS connection under this lease.
    // Only a confirmed native stop/suspension triggers automatic release.
    if (const {'stopped', 'suspended'}.contains(phase) &&
        _nativeMayBeRunning &&
        _stopping == null) {
      if (phase == 'suspended') {
        _preserveAutoRestoreNextStop = true;
      }
      unawaited(
        stop(suspended: phase == 'suspended').catchError((Object _) {}),
      );
    }
  }

  void _syncDiscoveredMsisdnIfNeeded() {
    if (!registered) return;
    final phone = ownPhoneNumber?.trim();
    if (phone == null || phone.isEmpty) return;
    final iccid = CardLedgerService.normalizeIccid(_lineKey);
    if (!RegExp(r'^\d{18,20}F?$').hasMatch(iccid)) return;
    final syncKey = '$iccid|$phone';
    if (_lastSyncedMsisdnKey == syncKey) return;
    _lastSyncedMsisdnKey = syncKey;
    unawaited(_persistDiscoveredMsisdn(iccid, phone));
  }

  Future<void> _persistDiscoveredMsisdn(String iccid, String phone) async {
    try {
      await DatabaseService().saveMsisdn(iccid, phone);
    } catch (e, st) { logSwallowed(_log, '_persistDiscoveredMsisdn', e, st); }
    try {
      final ledger = await CardLedgerService().getLedger(iccid);
      if (ledger != null && (ledger.phoneNumber?.trim().isEmpty ?? true)) {
        await CardLedgerService().upsertLedger(
          ledger.copyWith(phoneNumber: phone),
        );
      }
    } catch (e, st) { logSwallowed(_log, '_persistDiscoveredMsisdn', e, st); }
  }

  void _recordStatusLogs(Map<String, dynamic> event) {
    final newPhase = event['phase']?.toString() ?? '';
    final newStage = event['ike_stage']?.toString() ?? '';
    final newEpdg = event['epdg']?.toString() ?? '';
    final newCarrier = event['carrier']?.toString() ?? '';
    final newRegistered = event['registered'] == true;
    final newError = event['error']?.toString() ?? '';

    if (newEpdg.isNotEmpty && newEpdg != _lastLoggedEpdg) {
      _lastLoggedEpdg = newEpdg;
      VoWifiLogStore.instance.add(
        'IKEv2',
        '目标 ePDG: $newEpdg${newCarrier.isNotEmpty ? ' · 运营商模板: $newCarrier' : ''}',
        level: VoWifiLogLevel.stage,
      );
    }
    if (newPhase.isNotEmpty && newPhase != _lastLoggedPhase) {
      _lastLoggedPhase = newPhase;
      VoWifiLogStore.instance.add(
        'CONN',
        '阶段切换 [$newPhase]：${VoWifiLogStore.describePhase(newPhase)}',
        level: newPhase == 'ready'
            ? VoWifiLogLevel.success
            : newPhase == 'failed'
            ? VoWifiLogLevel.error
            : VoWifiLogLevel.stage,
      );
    }
    if (newStage.isNotEmpty && newStage != _lastLoggedIkeStage) {
      _lastLoggedIkeStage = newStage;
      final attempt = event['attempt'];
      final attemptSuffix = attempt is int && attempt > 1
          ? ' (第 $attempt 次尝试)'
          : '';
      VoWifiLogStore.instance.add(
        'IKEv2',
        '${VoWifiLogStore.describeIkeStage(newStage)}$attemptSuffix',
        level: newStage == 'eap_success' || newStage == 'tunnel_setup'
            ? VoWifiLogLevel.success
            : VoWifiLogLevel.stage,
      );
    }
    if (newRegistered && !_lastLoggedRegistered) {
      _lastLoggedRegistered = true;
      VoWifiLogStore.instance.add(
        'IMS',
        'IMS 注册成功！短信=${event['messaging_ready'] == true ? '就绪' : '暂不可用'} · 语音=${event['call_ready'] == true ? '就绪' : '暂不可用'}',
        level: VoWifiLogLevel.success,
      );
    } else if (!newRegistered && _lastLoggedRegistered) {
      _lastLoggedRegistered = false;
      VoWifiLogStore.instance.add(
        'IMS',
        'IMS 注册已失效，等待重连或恢复',
        level: VoWifiLogLevel.warn,
      );
    }
    if (event['call'] is Map) {
      final callState = (event['call'] as Map)['state']?.toString() ?? '';
      if (callState.isNotEmpty &&
          callState != 'idle' &&
          callState != _lastLoggedCallState) {
        _lastLoggedCallState = callState;
        final peer = (event['call'] as Map)['peer']?.toString() ?? '';
        VoWifiLogStore.instance.add(
          'CALL',
          '通话状态 -> $callState${peer.isNotEmpty ? ' ($peer)' : ''}',
          level: VoWifiLogLevel.stage,
        );
      } else if (callState == 'idle' && _lastLoggedCallState != null) {
        _lastLoggedCallState = null;
        VoWifiLogStore.instance.add('CALL', '通话已结束 (idle)');
      }
    }
    if (newError.isNotEmpty && newError != _lastLoggedError) {
      _lastLoggedError = newError;
      final diag = event['ike_auth_diagnostic'];
      final diagDetail = diag is Map && diag['failure_code'] != null
          ? ' [diag=${diag['failure_code']}${diag['certificate_failure'] != null ? '/${diag['certificate_failure']}' : ''}]'
          : '';
      VoWifiLogStore.instance.add(
        'ERR',
        '$newError$diagDetail',
        level: VoWifiLogLevel.error,
      );
      final policy = event['connection_policy'];
      final proxyEnabled =
          _userConfiguredExplicitProxy &&
          policy is Map &&
          policy['proxy_enabled'] == true;
      final effectiveStage = newStage.isNotEmpty
          ? newStage
          : (_lastLoggedIkeStage ?? '');
      final lowerErr = newError.toLowerCase();
      final isTimeout =
          lowerErr.contains('timeout') ||
          lowerErr.contains('timed out') ||
          lowerErr.contains('deadline exceeded');
      if (proxyEnabled && effectiveStage == 'ike_sa_init' && isTimeout) {
        VoWifiLogStore.instance.add(
          'IKEv2',
          '排查提示：当前已启用 SOCKS5 代理且卡在 IKE_SA_INIT 握手超时，通常表示所选代理节点不支持 UDP 转发（端口 500/4500）或出口地区受限，建议切换支持 UDP 的目标归属地节点或检查代理分流规则。',
          level: VoWifiLogLevel.warn,
        );
      } else if (!proxyEnabled && effectiveStage == 'ike_sa_init' && isTimeout) {
        VoWifiLogStore.instance.add(
          'IKEv2',
          '排查提示：直连 IKE_SA_INIT 握手超时，若当前运营商网关锁归属国出口 IP（如 giffgaff / 3HK / Skinny / Orange FR），请在代理软件选择支持 UDP 的归属国节点并在配置中填入本地 SOCKS5 端口。',
          level: VoWifiLogLevel.warn,
        );
      }
    } else if (newError.isEmpty) {
      _lastLoggedError = null;
    }
  }

  Future<Map<String, dynamic>> _invoke(
    String method,
    Map<String, dynamic>? data, {
    bool throwOnError = true,
  }) async {
    final result = await _channel.invokeMethod<dynamic>(
      method,
      data == null ? null : jsonEncode(data),
    );
    if (result == null || result == '') return {};
    final decoded = _decode(result);
    final failure = decoded['error'];
    if (throwOnError && failure is String && failure.isNotEmpty) {
      throw StateError(failure);
    }
    return decoded;
  }

  static Map<String, dynamic> _decode(dynamic value) {
    final decoded = value is String ? jsonDecode(value) : value;
    if (decoded is! Map) {
      throw const FormatException('Invalid Wi-Fi calling response');
    }
    return Map<String, dynamic>.from(decoded);
  }

  static String describeError(Object failure) {
    if (failure is MissingPluginException) {
      return 'The native Wi-Fi calling engine is unavailable in this build';
    }
    if (failure is PlatformException) return failure.message ?? failure.code;
    if (failure is StateError) return failure.message;
    if (failure is FormatException) return failure.message;
    return failure.toString();
  }

  @override
  void dispose() {
    assert(!active, 'Stop the native engine before disposing its SIM bridge');
    _disposed = true;
    _channel.setMethodCallHandler(null);
    if (_channel.name == 'proletarius/vowifi' &&
        (VoWifiSessionOwner.instance.service == null ||
            identical(VoWifiSessionOwner.instance.service, this))) {
      if (PlatformX.isAndroid) {
        _channel.setMethodCallHandler((MethodCall call) async {
          if (call.method == 'autoRestoreTick') {
            unawaited(
              VoWifiAutoRestoreService.instance.restoreIfDesired(
                trigger: 'doze_pulse',
              ),
            );
            return true;
          }
          return null;
        });
      }
    }
    super.dispose();
  }
}
