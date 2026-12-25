import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../adapter/ccid/ccid_adapter.dart';
import '../adapter/composite_adapter.dart';
import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../data/carrier_directory.dart';
import '../services/card_ledger_service.dart';
import '../services/profile_metadata_service.dart';
import '../services/proxy_linkage_service.dart';
import '../services/remote_gateway_service.dart';
import '../services/sim_pin_service.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../utils/platform_adapter.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/profiles_screen/ble_scan_dialog.dart';
import '../widgets/sim_pin_dialog.dart';
import 'call_history_page.dart';
import 'call_store.dart';
import 'conversations.dart';
import 'inbox_page.dart';
import 'message_store.dart';
import 'session_owner.dart';
import 'settings_store.dart';
import 'vowifi_log_store.dart';
import 'vowifi_service.dart';

/// Full-featured, always-accessible Wi-Fi Calling (VoWiFi) Console:
/// - Tab 0 (`连接与日志`): select reader (OMAPI slot / USB CCID / BLE),
///   launch/disconnect Wi-Fi Calling, monitor live stages, and inspect/copy
///   real-time connection logs.
/// - Tab 1 (`信息`): browse offline & live VoWiFi SMS threads, extract OTPs,
///   and send/reply SMS.
/// - Tab 2 (`拨号键盘`): always-available 12-key dialpad, DTMF in-call,
///   recent call history, and USSD sender.
/// - Tab 3 (`配置`): view, copy, edit, and save ePDG / Proxy / IMEI / SMSC
///   settings offline or before connecting, with carrier presets & FlClash sync.
class VoWifiConsolePage extends StatefulWidget {
  const VoWifiConsolePage({
    super.key,
    this.adapter,
    this.initialReader,
    this.profileIccid,
    this.initialTab = 0,
    this.initialPeer,
    this.initialMessage,
    this.embeddedInMainTab = false,
    this.messagesStore,
    this.callsStore,
    this.logStore,
    this.serviceOverride,
  });

  final Adapter? adapter;
  final Reader? initialReader;
  final String? profileIccid;
  final int initialTab;
  final String? initialPeer;
  final String? initialMessage;
  final bool embeddedInMainTab;
  final VoWifiMessageStore? messagesStore;
  final VoWifiCallStore? callsStore;
  final VoWifiLogStore? logStore;
  final VoWifiService? serviceOverride;

  @override
  State<VoWifiConsolePage> createState() => _VoWifiConsolePageState();
}

class _VoWifiConsolePageState extends State<VoWifiConsolePage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final Adapter _adapter;
  late final VoWifiMessageStore _messageStore;
  late final VoWifiCallStore _callStore;
  late final VoWifiLogStore _logStore;
  final VoWifiSettingsStore _settingsStore = VoWifiSettingsStore();
  final AppSettings _appSettings = AppSettings();

  final TextEditingController _epdgCtrl = TextEditingController();
  final TextEditingController _epdgPortCtrl = TextEditingController();
  final TextEditingController _proxyCtrl = TextEditingController();
  final TextEditingController _imeiCtrl = TextEditingController();
  final TextEditingController _smscCtrl = TextEditingController();
  final TextEditingController _yamlOverridesCtrl = TextEditingController();
  final TextEditingController _dialCtrl = TextEditingController();
  final TextEditingController _smsPeerCtrl = TextEditingController();
  final TextEditingController _smsBodyCtrl = TextEditingController();
  final TextEditingController _smsSearchCtrl = TextEditingController();
  final ScrollController _logScrollCtrl = ScrollController();

  List<Reader> _readers = const [];
  Reader? _selectedReader;
  bool _loadingReaders = false;
  bool _preparingStart = false;
  bool _sendingSms = false;
  bool _muted = false;
  bool _speaker = false;
  // Optional local screenshot-masking toggle inside VoWiFi Console.
  // Always false (plaintext) by default so dialer numbers, caller IDs, SMS
  // verification codes, and IMEI are never unexpectedly hidden!
  bool _privacyMasked = false;
  String? _actionError;
  String get _dialNumber => _dialCtrl.text;
  set _dialNumber(String value) {
    if (_dialCtrl.text == value) return;
    _dialCtrl.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  String _maskPhone(String value) =>
      _privacyMasked ? value.replaceAll(RegExp(r'\d'), '•') : value;

  String _maskPrivateText(String value, String hiddenLabel) =>
      _privacyMasked ? hiddenLabel : value;

  String _lineDisplayLabel(String lineKey) {
    if (lineKey.isEmpty) return '';
    final key = VoWifiSessionOwner.canonicalIccid(lineKey);
    final alias =
        VoWifiSessionOwner.instance.aliasForIccid(lineKey) ??
        _sqlAliasesByCanonicalIccid[key];
    final tail = VoWifiLogStore.maskTail(lineKey);
    return (alias != null && alias.isNotEmpty) ? '$alias ($tail)' : tail;
  }

  void _insertDialText(String ch) {
    final value = _dialCtrl.value;
    final text = value.text;
    final sel = value.selection;
    if (sel.isValid && sel.start >= 0 && sel.end <= text.length) {
      final start = sel.start < sel.end ? sel.start : sel.end;
      final end = sel.start < sel.end ? sel.end : sel.start;
      final next = text.replaceRange(start, end, ch);
      setState(() {
        _dialCtrl.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: start + ch.length),
        );
      });
    } else {
      setState(() => _dialNumber = '$text$ch');
    }
  }

  void _backspaceDialText() {
    final value = _dialCtrl.value;
    final text = value.text;
    if (text.isEmpty) return;
    final sel = value.selection;
    if (sel.isValid && sel.start >= 0 && sel.end <= text.length) {
      final start = sel.start < sel.end ? sel.start : sel.end;
      final end = sel.start < sel.end ? sel.end : sel.start;
      if (start != end) {
        final next = text.replaceRange(start, end, '');
        setState(() {
          _dialCtrl.value = TextEditingValue(
            text: next,
            selection: TextSelection.collapsed(offset: start),
          );
        });
        return;
      }
      if (start > 0) {
        final next = text.replaceRange(start - 1, start, '');
        setState(() {
          _dialCtrl.value = TextEditingValue(
            text: next,
            selection: TextSelection.collapsed(offset: start - 1),
          );
        });
        return;
      }
      return;
    }
    setState(() => _dialNumber = text.substring(0, text.length - 1));
  }

  // Log viewer filters
  String _logFilter = 'all'; // all | stage | error

  // Offline & live stores
  List<Map<String, Object?>> _allMessages = const [];
  List<Map<String, Object?>> _allCalls = const [];
  bool _messagesLoading = true;
  bool _callsLoading = true;
  String _smsDirection = 'all';
  bool _onlyCurrentLine = false;
  StreamSubscription<void>? _msgSub;
  StreamSubscription<void>? _callSub;

  // Config state
  bool _settingsLoading = true;
  bool _savingSettings = false;
  String? _detectedIccid;
  String? _detectedCardAlias;
  final Map<String, String> _sqlAliasesByCanonicalIccid = {};
  String? _lastObservedScope;
  bool _micGranted = true;
  bool _notifGranted = true;
  String? _copiedOwnNumber;
  Timer? _copyTimer;

  String? get _effectiveProfileIccid {
    // 1. Live running/connecting VoWiFi session's actual SIM ICCID always wins.
    final live = _activeService;
    if (live != null && VoWifiSessionOwner.isLikelyIccid(live.lineKey)) {
      return live.lineKey.trim();
    }
    // 2. Reactive active card reported by ProfilesScreen for the selected reader.
    final synced = VoWifiSessionOwner.instance.activeCardForReader(
      _selectedReader?.id,
    );
    if (synced != null && synced.iccid.trim().isNotEmpty) {
      return synced.iccid.trim();
    }
    // 3. Explicit route parameter or SQLite metadata fallback.
    final explicit = widget.profileIccid?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    final detected = _detectedIccid?.trim() ?? '';
    return detected.isNotEmpty ? detected : null;
  }

  String? get _effectiveCardAlias {
    final iccid = _effectiveProfileIccid;
    if (iccid == null || iccid.isEmpty) return null;
    final key = VoWifiSessionOwner.canonicalIccid(iccid);
    final fromOwner = VoWifiSessionOwner.instance.aliasForIccid(iccid);
    if (fromOwner != null && fromOwner.isNotEmpty) return fromOwner;
    final fromSql = _sqlAliasesByCanonicalIccid[key];
    if (fromSql != null && fromSql.isNotEmpty) return fromSql;
    if (_detectedIccid != null &&
        VoWifiSessionOwner.canonicalIccid(_detectedIccid!) == key &&
        (_detectedCardAlias?.trim().isNotEmpty ?? false)) {
      return _detectedCardAlias!.trim();
    }
    return null;
  }

  VoWifiService? get _service =>
      widget.serviceOverride ?? VoWifiSessionOwner.instance.service;

  VoWifiService? get _activeService {
    final override = widget.serviceOverride;
    if (override != null) {
      return (override.active || override.busy) ? override : null;
    }
    return VoWifiSessionOwner.instance.activeService;
  }

  String get _configScope {
    final active = _activeService;
    if (active != null && active.lineKey.trim().isNotEmpty) {
      return active.lineKey.trim();
    }
    final iccid = _effectiveProfileIccid ?? '';
    if (iccid.isNotEmpty) return iccid;
    final readerId = _selectedReader?.id.trim() ?? '';
    if (readerId.isNotEmpty) return readerId;
    return VoWifiSettingsStore.defaultScope;
  }

  String get _configScopeLabel {
    final scope = _configScope;
    if (scope == VoWifiSettingsStore.defaultScope) return '全局默认配置';
    if (RegExp(r'^\d{18,20}[fF]?$').hasMatch(scope)) {
      final alias = VoWifiSessionOwner.instance.aliasForIccid(scope) ??
          _sqlAliasesByCanonicalIccid[VoWifiSessionOwner.canonicalIccid(scope)] ??
          _effectiveCardAlias;
      return alias != null && alias.isNotEmpty
          ? '当前卡 ($alias · ${VoWifiLogStore.maskTail(scope)})'
          : '当前卡 (${VoWifiLogStore.maskTail(scope)})';
    }
    return '读卡器 ($scope)';
  }

  @override
  void initState() {
    super.initState();
    final safeTab = widget.initialTab.clamp(0, 3);
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: safeTab,
    );
    _adapter = widget.adapter ?? CompositeAdapter();
    _messageStore = widget.messagesStore ?? VoWifiMessageStore();
    _callStore = widget.callsStore ?? VoWifiCallStore();
    _logStore = widget.logStore ?? VoWifiLogStore.instance;
    _selectedReader = widget.serviceOverride?.reader ??
        VoWifiSessionOwner.instance.activeService?.reader ??
        widget.initialReader;
    if (widget.initialPeer != null && widget.initialPeer!.trim().isNotEmpty) {
      _smsPeerCtrl.text = widget.initialPeer!.trim();
      _dialNumber = widget.initialPeer!.trim();
    }
    if (widget.initialMessage != null && widget.initialMessage!.isNotEmpty) {
      _smsBodyCtrl.text = widget.initialMessage!;
    }

    VoWifiSessionOwner.instance.addListener(_onServiceChanged);
    widget.serviceOverride?.addListener(_onServiceChanged);
    _logStore.addListener(_onLogsChanged);
    _appSettings.addListener(_onPrivacyChanged);
    _msgSub = VoWifiMessageStore.changes.listen((_) => unawaited(_loadMessages()));
    _callSub = VoWifiCallStore.changes.listen((_) => unawaited(_loadCalls()));

    unawaited(_refreshReaders());
    unawaited(_loadSettings());
    unawaited(_loadMessages());
    unawaited(_loadCalls());
    if (PlatformX.isAndroid) {
      unawaited(_refreshAndroidPermissions());
    }
  }

  Future<void> _refreshAndroidPermissions() async {
    try {
      final mic = await Permission.microphone.isGranted;
      final notif = await Permission.notification.isGranted;
      if (!mounted) return;
      setState(() {
        _micGranted = mic;
        _notifGranted = notif;
      });
    } catch (_) {}
  }

  Future<void> _detectActiveCardForSelectedReader() async {
    // Skip global sqflite lookup when isolated mock stores are injected in tests.
    if (widget.messagesStore != null || widget.callsStore != null) return;
    try {
      // Pure SQLite lookup — zero OMAPI / APDU contention even while VoWiFi
      // owns an exclusive reader lease!
      final metaService = await ProfileMetadataService.getInstance();
      final profiles = await metaService.getAllProfiles();
      if (!mounted) return;
      final aliasMap = <String, String>{};
      ProfileMetadata? latestEnabled;
      for (final p in profiles) {
        final key = VoWifiSessionOwner.canonicalIccid(p.iccid);
        final name = p.displayName.trim();
        if (key.isNotEmpty && name.isNotEmpty && name != 'Unknown Profile') {
          aliasMap[key] = name;
        }
        if (p.enabled == true) {
          if (latestEnabled == null ||
              p.lastSeen.isAfter(latestEnabled.lastSeen)) {
            latestEnabled = p;
          }
        }
      }
      final reader = _selectedReader;
      final ownerCard = VoWifiSessionOwner.instance.activeCardForReader(
        reader?.id,
      );
      final nextIccid = ownerCard?.iccid ?? latestEnabled?.iccid;
      final nextAlias =
          ownerCard?.alias ??
          (latestEnabled != null ? aliasMap[VoWifiSessionOwner.canonicalIccid(latestEnabled.iccid)] : null);
      final scopeBefore = _configScope;
      setState(() {
        _sqlAliasesByCanonicalIccid
          ..clear()
          ..addAll(aliasMap);
        if (nextIccid != null && nextIccid.isNotEmpty) {
          _detectedIccid = nextIccid;
          _detectedCardAlias = nextAlias;
        }
      });
      if (_configScope != scopeBefore) {
        await _loadSettings();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _copyTimer?.cancel();
    _msgSub?.cancel();
    _callSub?.cancel();
    VoWifiSessionOwner.instance.removeListener(_onServiceChanged);
    widget.serviceOverride?.removeListener(_onServiceChanged);
    _logStore.removeListener(_onLogsChanged);
    _appSettings.removeListener(_onPrivacyChanged);
    _tabController.dispose();
    _epdgCtrl.dispose();
    _epdgPortCtrl.dispose();
    _proxyCtrl.dispose();
    _imeiCtrl.dispose();
    _smscCtrl.dispose();
    _yamlOverridesCtrl.dispose();
    _dialCtrl.dispose();
    _smsPeerCtrl.dispose();
    _smsBodyCtrl.dispose();
    _smsSearchCtrl.dispose();
    _logScrollCtrl.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final active = _activeService;
    if (active != null) {
      _selectedReader = active.reader;
    }
    final nextScope = _configScope;
    final scopeChanged =
        _lastObservedScope != null && _lastObservedScope != nextScope;
    _lastObservedScope = nextScope;
    setState(() {});
    if (scopeChanged) {
      unawaited(_loadSettings());
      unawaited(_detectActiveCardForSelectedReader());
    }
  }

  void _onPrivacyChanged() {
    if (mounted) setState(() {});
  }

  void _onLogsChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_logScrollCtrl.hasClients) return;
      _logScrollCtrl.animateTo(
        _logScrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _refreshReaders({bool force = false}) async {
    if (_loadingReaders) return;
    final activeReader = _activeService?.reader;
    // Never block on adapter.listReaders when an active VoWiFi session owns the
    // exclusive reader lease on the same adapter.
    if (activeReader != null && !force) {
      setState(() {
        if (!_readers.any((r) => r.id == activeReader.id)) {
          _readers = [activeReader, ..._readers];
        }
        _selectedReader = activeReader;
      });
      await _detectActiveCardForSelectedReader();
      return;
    }
    setState(() => _loadingReaders = true);
    try {
      final list = await _adapter
          .listReaders(force: force)
          .timeout(const Duration(seconds: 3), onTimeout: () => _readers);
      if (!mounted) return;
      final activeReader = _activeService?.reader;
      final merged = <Reader>[...list];
      if (activeReader != null && !merged.any((r) => r.id == activeReader.id)) {
        merged.insert(0, activeReader);
      }
      if (widget.initialReader != null &&
          !merged.any((r) => r.id == widget.initialReader!.id)) {
        merged.insert(0, widget.initialReader!);
      }

      Reader? nextSelected = _selectedReader;
      if (activeReader != null) {
        nextSelected = activeReader;
      } else if (nextSelected != null &&
          merged.any((r) => r.id == nextSelected!.id)) {
        nextSelected = merged.firstWhere((r) => r.id == nextSelected!.id);
      } else {
        // Prefer external USB/BLE readers first, then supported OMAPI slot.
        nextSelected =
            merged.where((r) => VoWifiService.supports(r) && r.source is! OmapiAdapter).firstOrNull ??
            merged.where(VoWifiService.supports).firstOrNull ??
            merged.firstOrNull;
      }

      final scopeChanged = nextSelected?.id != _selectedReader?.id;
      setState(() {
        _readers = merged;
        _selectedReader = nextSelected;
      });
      unawaited(_detectActiveCardForSelectedReader());
      if (scopeChanged) {
        await _loadSettings();
      }
    } catch (e) {
      _logStore.add(
        'SIM',
        '刷新读卡器列表失败：${VoWifiService.describeError(e)}',
        level: VoWifiLogLevel.warn,
      );
    } finally {
      if (mounted) setState(() => _loadingReaders = false);
    }
  }

  Future<void> _scanBluetooth() async {
    try {
      await showBluetoothReaderPicker(context);
      if (mounted) {
        await _refreshReaders(force: true);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('蓝牙扫描失败：${VoWifiService.describeError(e)}')),
      );
    }
  }

  Future<void> _loadSettings() async {
    if (mounted) setState(() => _settingsLoading = true);
    try {
      final values = await _settingsStore.load(_configScope);
      if (!mounted) return;
      _epdgCtrl.text = values['epdg'] ?? '';
      _epdgPortCtrl.text = values['epdg_port'] ?? '';
      _proxyCtrl.text = values['proxy'] ?? '';
      _imeiCtrl.text = values['imei'] ?? '';
      _smscCtrl.text = values['smsc'] ?? '';
      _yamlOverridesCtrl.text = values['carrier_overrides_yaml'] ?? '';
    } catch (e) {
      if (mounted) {
        _actionError = VoWifiService.describeError(e);
      }
    } finally {
      if (mounted) setState(() => _settingsLoading = false);
    }
  }

  Future<bool> _saveSettings({bool showToast = true}) async {
    final imei = _imeiCtrl.text.trim();
    if (imei.isNotEmpty && !VoWifiSettingsStore.isValidImei(imei)) {
      const msg = 'IMEI 必须是 15 位数字且通过 Luhn 校验位检查';
      setState(() => _actionError = msg);
      if (showToast && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(msg)));
      }
      return false;
    }
    final portRaw = _epdgPortCtrl.text.trim();
    if (portRaw.isNotEmpty) {
      final port = int.tryParse(portRaw);
      if (port == null || port < 1 || port > 65535) {
        const msg = 'ePDG 端口必须是 1 ~ 65535 之间的整数（留空默认 500）';
        setState(() => _actionError = msg);
        if (showToast && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(msg)));
        }
        return false;
      }
    }

    setState(() {
      _savingSettings = true;
      _actionError = null;
    });
    try {
      final changes = <String, dynamic>{
        'epdg': _epdgCtrl.text.trim(),
        'epdg_port': portRaw,
        'proxy': _proxyCtrl.text.trim(),
        if (imei.isNotEmpty) 'imei': imei,
        'smsc': _smscCtrl.text.trim(),
        'carrier_overrides_yaml': _yamlOverridesCtrl.text.trimRight(),
      };
      // Save strictly per card/reader scope so one carrier's custom ePDG,
      // proxy, SMSC, or IMEI never contaminates other SIM cards.
      final saved = await _settingsStore.save(_configScope, changes);
      if (!mounted) return true;
      setState(() {
        _epdgCtrl.text = saved['epdg'] ?? '';
        _epdgPortCtrl.text = saved['epdg_port'] ?? '';
        _proxyCtrl.text = saved['proxy'] ?? '';
        _imeiCtrl.text = saved['imei'] ?? '';
        _smscCtrl.text = saved['smsc'] ?? '';
        _yamlOverridesCtrl.text = saved['carrier_overrides_yaml'] ?? '';
      });
      final proxyLabel = (saved['proxy'] ?? '').isEmpty
          ? '直连免代理'
          : saved['proxy']!;
      final epdgLabel = (saved['epdg'] ?? '').isEmpty
          ? '自动推导'
          : saved['epdg']!;
      _logStore.add(
        'CFG',
        '已保存配置 [$_configScopeLabel] · ePDG=$epdgLabel · 代理=$proxyLabel · SMSC=${(saved['smsc'] ?? '').isEmpty ? '自动读取' : saved['smsc']!}',
        level: VoWifiLogLevel.success,
      );
      if (showToast) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('VoWiFi 配置已保存（仅作用于当前卡片）')),
        );
      }
      return true;
    } catch (e) {
      final err = VoWifiService.describeError(e);
      if (mounted) {
        setState(() => _actionError = err);
        if (showToast) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
        }
      }
      return false;
    } finally {
      if (mounted) setState(() => _savingSettings = false);
    }
  }

  Future<void> _resetSettings() async {
    setState(() => _savingSettings = true);
    try {
      final reset = await _settingsStore.resetOverrides(_configScope);
      if (!mounted) return;
      setState(() {
        _epdgCtrl.text = '';
        _epdgPortCtrl.text = '';
        _proxyCtrl.text = '';
        _imeiCtrl.text = reset['imei'] ?? '';
        _smscCtrl.text = '';
        _yamlOverridesCtrl.text = '';
      });
      _logStore.add(
        'CFG',
        '已恢复当前卡默认配置（直连免代理 + 自动匹配内置运营商模板）',
        level: VoWifiLogLevel.info,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已恢复当前卡片默认配置')),
      );
    } finally {
      if (mounted) setState(() => _savingSettings = false);
    }
  }

  Future<void> _loadMessages() async {
    try {
      final rows = await _messageStore.list(null);
      if (!mounted) return;
      setState(() {
        _allMessages = rows;
        _messagesLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _messagesLoading = false);
    }
  }

  Future<void> _loadCalls() async {
    try {
      final rows = await _callStore.list(null);
      if (!mounted) return;
      setState(() {
        _allCalls = rows;
        _callsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _callsLoading = false);
    }
  }

  Future<void> _startVoWifi() async {
    final active = _activeService;
    if (_preparingStart || active != null) return;
    final reader = _selectedReader;
    if (reader == null) {
      setState(() => _actionError = '请先插入 USB 读卡器、连接蓝牙读卡器或刷新本机 SIM 卡槽。');
      return;
    }
    if (!VoWifiService.supports(reader)) {
      setState(
        () => _actionError =
            '当前读卡器 (${reader.name}) 不支持 Wi-Fi 通话，请切换到 USB CCID、蓝牙读卡器或本机 SIM 卡槽。',
      );
      return;
    }
    if (!await _saveSettings(showToast: false)) return;

    setState(() {
      _preparingStart = true;
      _actionError = null;
    });
    try {
      // Ensure the adapter is connected to the chosen reader before acquiring lease.
      if (_adapter.connectedReader?.id != reader.id) {
        _logStore.add(
          'SIM',
          '正在连接读卡器 ${reader.name}…',
          level: VoWifiLogLevel.stage,
        );
        await _adapter.connect(reader);
      }
      if (!mounted) return;

      final service = widget.serviceOverride ??
          VoWifiSessionOwner.instance.obtain(
            _adapter,
            reader,
            _effectiveProfileIccid,
          );
      await service.requestSmsNotifications();
      if (!mounted) return;
      await service.start({
        'epdg': _epdgCtrl.text.trim(),
        if (_epdgPortCtrl.text.trim().isNotEmpty)
          'epdg_port': _epdgPortCtrl.text.trim(),
        'proxy': _proxyCtrl.text.trim(),
        if (_imeiCtrl.text.trim().isNotEmpty) 'imei': _imeiCtrl.text.trim(),
        'smsc': _smscCtrl.text.trim(),
        if (_yamlOverridesCtrl.text.trim().isNotEmpty)
          'carrier_overrides_yaml': _yamlOverridesCtrl.text.trimRight(),
      });
    } catch (e) {
      if (mounted) {
        setState(() => _actionError = VoWifiService.describeError(e));
      }
    } finally {
      if (mounted) setState(() => _preparingStart = false);
      await _loadSettings();
    }
  }

  Future<void> _stopVoWifi() async {
    final service = _service;
    if (service == null) return;
    setState(() => _actionError = null);
    try {
      await service.stop();
    } catch (e) {
      if (mounted) {
        setState(() => _actionError = VoWifiService.describeError(e));
      }
    }
  }

  Future<void> _runCallCommand(
    String action, [
    Map<String, dynamic> args = const {},
  ]) async {
    final service = _service;
    if (service == null) return;
    setState(() => _actionError = null);
    try {
      await service.command(action, args);
      if (action == 'mute' && mounted) {
        setState(() => _muted = args['enabled'] == true);
      } else if (action == 'speaker' && mounted) {
        setState(() => _speaker = args['enabled'] == true);
      }
    } catch (e) {
      final err = VoWifiService.describeError(e);
      if (mounted) {
        setState(() => _actionError = err);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      }
    }
  }

  Future<void> _sendSms() async {
    final peer = _smsPeerCtrl.text.trim();
    final text = _smsBodyCtrl.text;
    if (peer.isEmpty || text.trim().isEmpty) return;
    final service = _service;
    if (service == null || !service.messagingReady) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('请先在「连接与日志」拉起 Wi-Fi 通话并等待就绪后再发送短信'),
          action: SnackBarAction(
            label: '去拉起',
            onPressed: () => _tabController.animateTo(0),
          ),
        ),
      );
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _sendingSms = true;
      _actionError = null;
    });
    try {
      await service.sendSms(peer, text);
      if (!mounted) return;
      _smsBodyCtrl.clear();
      await _loadMessages();
      unawaited(_offerKeepAliveSlide(service.lineKey));
    } catch (e) {
      final err = VoWifiService.describeError(e);
      if (mounted) {
        setState(() => _actionError = err);
        final missingSmsc = err.toLowerCase().contains('smsc');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              missingSmsc ? '$err（该卡未内置短信中心号码，请在配置页填入运营商 SMSC）' : err,
            ),
            action: missingSmsc
                ? SnackBarAction(
                    label: '去填 SMSC',
                    onPressed: () => _tabController.animateTo(3),
                  )
                : null,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingSms = false);
    }
  }

  Future<void> _offerKeepAliveSlide(String lineKey) async {
    final iccid = RegExp(r'^\d{18,20}[fF]?$').hasMatch(lineKey)
        ? lineKey
        : _effectiveProfileIccid;
    if (iccid == null || iccid.trim().isEmpty) return;
    try {
      final ledger = await CardLedgerService().getLedger(iccid);
      if (ledger == null || !mounted) return;
      final label = ledger.displayLabel ?? ledger.iccid;
      final cycle = ledger.cycleDays ?? 180;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text('VoWiFi 短信已发送 · 要将「$label」按今天 + $cycle 天顺延保号吗？'),
          action: SnackBarAction(
            label: '顺延保号',
            onPressed: () async {
              final updated = await CardLedgerService().markKeepAliveDone(
                ledger.iccid,
                fromToday: true,
              );
              if (updated?.nextExpiry != null) {
                await RemoteGatewayService.instance.stampCronKeepAliveRunByIccid(
                  ledger.iccid,
                  runAtMs: CardLedgerService.cronAnchorMsForExpiry(
                    updated!.nextExpiry!,
                    cycle,
                  ),
                  intervalDays: cycle,
                );
              }
            },
          ),
        ),
      );
    } catch (_) {}
  }

  Future<void> _openUssdDialog({String? presetCode}) async {
    final service = _service;
    final codeCtrl = TextEditingController(
      text: (presetCode != null && presetCode.trim().isNotEmpty)
          ? presetCode.trim()
          : '*#100#',
    );
    String? responseText;
    String? errText;
    String? activeSessionId;
    var sending = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModal) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
          title: const Text('VoWiFi USSD 指令'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (service == null || !service.registered)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        '提示：需先拉起 Wi-Fi 通话并完成 IMS 注册后才可发送 USSD。',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final preset in const [
                        ('*#100#', '查本机号(英)'),
                        ('*#1345#', 'Vodafone UK余额'),
                        ('*100*7#', 'giffgaff余额'),
                        ('*101#', '通用查余额'),
                      ])
                        ActionChip(
                          label: Text('${preset.$1} ${preset.$2}'),
                          onPressed: sending
                              ? null
                              : () => setModal(() {
                                    activeSessionId = null;
                                    codeCtrl.text = preset.$1;
                                  }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: codeCtrl,
                    enabled: !sending,
                    decoration: InputDecoration(
                      labelText:
                          activeSessionId != null ? '回复 USSD 菜单序号 / 内容' : 'USSD 代码',
                      hintText: activeSessionId != null ? '例如输入 1' : '*#100#',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (sending) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                  ],
                  if (responseText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primaryContainer
                            .withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(responseText!),
                    ),
                  ],
                  if (errText != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .errorContainer
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        errText!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (activeSessionId != null)
              TextButton(
                onPressed: sending
                    ? null
                    : () async {
                        final sid = activeSessionId;
                        setModal(() {
                          activeSessionId = null;
                          codeCtrl.text = '*#100#';
                        });
                        if (sid != null && service != null) {
                          await service.cancelUssd(sid);
                        }
                      },
                child: const Text('结束会话'),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('关闭'),
            ),
            FilledButton(
              onPressed: sending || service == null || !service.registered
                  ? null
                  : () async {
                      final code = codeCtrl.text.trim();
                      if (code.isEmpty) return;
                      final sid = activeSessionId;
                      setModal(() {
                        sending = true;
                        errText = null;
                        if (sid == null) responseText = null;
                      });
                      try {
                        final res = sid != null
                            ? await service.continueUssd(sid, code)
                            : await service.sendUssd(code);
                        setModal(() {
                          final txt = res['text']?.toString() ?? '';
                          final codeInfo = res['error_code']?.toString() ?? '';
                          final ended = res['ended'] != false;
                          final returnedSid =
                              res['session_id']?.toString().trim() ?? '';
                          activeSessionId =
                              (!ended && returnedSid.isNotEmpty)
                                  ? returnedSid
                                  : null;
                          if (activeSessionId != null) {
                            codeCtrl.clear();
                          }
                          responseText = txt.isNotEmpty
                              ? txt
                              : (codeInfo.isNotEmpty
                                  ? '运营商返回错误码：$codeInfo'
                                  : '指令已发送（SIP ${res['sip_code'] ?? ''}）');
                        });
                      } catch (e) {
                        setModal(() {
                          activeSessionId = null;
                          errText = VoWifiService.describeError(e);
                        });
                      } finally {
                        setModal(() => sending = false);
                      }
                    },
              child: Text(activeSessionId != null ? '回复' : '发送'),
            ),
          ],
        ),
      ),
    );
    if (activeSessionId != null && service != null) {
      unawaited(service.cancelUssd(activeSessionId!));
    }
    codeCtrl.dispose();
  }

  String? get _boundProxyNodeForActiveCard {
    final iccid = _effectiveProfileIccid ?? _service?.lineKey ?? '';
    if (iccid.isEmpty) return null;
    final norm = CardLedgerService.normalizeIccid(iccid);
    final stripped = CardLedgerService.canonicalIccidKey(norm);
    return _appSettings.proxyNodeForIccid(iccid) ??
        _appSettings.proxyNodeForIccid(norm) ??
        _appSettings.proxyNodeForIccid(stripped) ??
        _appSettings.proxyNodeForIccid('${stripped}F');
  }

  Future<void> _applyBoundFlClashNode(String nodeName) async {
    final settings = AppSettings();
    final linkage = ProxyLinkageService(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    try {
      final probe = await linkage.testConnection();
      if (!mounted) return;
      if (!probe.alive) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '未检测到本地 FlClash 控制器 (${settings.proxyControllerUrl})，请先启动 FlClash 或使用直连免代理。',
            ),
          ),
        );
        return;
      }
      final detectedPort = await linkage.fetchLocalProxyPort() ?? 7890;
      final groups = await linkage.getSelectorGroups();
      var targetGroup = settings.proxyTargetGroup;
      if (groups.isNotEmpty && !groups.any((g) => g.name == targetGroup)) {
        targetGroup = groups.first.name;
      }
      if (groups.isNotEmpty) {
        final switched = await linkage.selectNode(targetGroup, nodeName);
        if (!mounted) return;
        if (!switched.success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('切换绑定节点「$nodeName」失败：${switched.error}'),
            ),
          );
          return;
        }
      }
      if (!mounted) return;
      setState(() => _proxyCtrl.text = 'socks5://127.0.0.1:$detectedPort');
      await _saveSettings(showToast: false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已切至该卡绑定节点「$nodeName」并保存 socks5://127.0.0.1:$detectedPort',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('应用绑定代理节点异常：$e')),
      );
    } finally {
      linkage.close();
    }
  }

  Future<void> _openFlClashProxyPicker() async {
    final settings = AppSettings();
    final linkage = ProxyLinkageService(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    try {
      final probe = await linkage.testConnection();
      if (!mounted) return;
      if (!probe.alive) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '未检测到本地 FlClash / Mihomo 控制器 (${settings.proxyControllerUrl})，请先开启外部控制或使用直连免代理。',
            ),
          ),
        );
        return;
      }

      final detectedPort = await linkage.fetchLocalProxyPort() ?? 7890;
      final groups = await linkage.getSelectorGroups();
      if (!mounted) return;
      if (groups.isEmpty) {
        setState(() => _proxyCtrl.text = 'socks5://127.0.0.1:$detectedPort');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已填入本地 SOCKS5 代理端口 ($detectedPort)')),
        );
        return;
      }

      var targetGroup = settings.proxyTargetGroup;
      if (!groups.any((g) => g.name == targetGroup)) {
        targetGroup = groups.first.name;
      }
      final nodes = await linkage.listGroupNodes(targetGroup);
      final currentNode = await linkage.getCurrentNode(targetGroup);
      final udpNodes = nodes.where((n) => n.udp).toList();
      final list = udpNodes.isNotEmpty ? udpNodes : nodes;
      if (!mounted) return;

      final picked = await showModalBottomSheet<ProxyNodeInfo>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.65,
            child: Column(
              children: [
                ListTile(
                  title: Text('选择 FlClash VoWiFi 节点（策略组：$targetGroup）'),
                  subtitle: Text(
                    udpNodes.isNotEmpty
                        ? '已优先筛选支持 UDP（IKEv2 必需）的节点，共 ${udpNodes.length} 个'
                        : '未检测到带 UDP 标记的节点，展示全部 ${nodes.length} 个节点',
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, idx) {
                      final node = list[idx];
                      final selected = node.name == currentNode;
                      return ListTile(
                        leading: Icon(
                          selected
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                        ),
                        title: Text(node.name),
                        subtitle: Text(
                          '${node.type}${node.udp ? ' · UDP' : ''}${node.delay != null ? ' · ${node.delay}ms' : ''}',
                        ),
                        onTap: () => Navigator.of(ctx).pop(node),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      if (picked == null || !mounted) return;
      final switched = await linkage.selectNode(targetGroup, picked.name);
      if (!mounted) return;
      if (switched.success) {
        setState(() => _proxyCtrl.text = 'socks5://127.0.0.1:$detectedPort');
        await _saveSettings(showToast: false);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已切至「${picked.name}」并保存代理 socks5://127.0.0.1:$detectedPort',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('切换节点「${picked.name}」失败：${switched.error}')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('FlClash 联动异常：$e')),
      );
    } finally {
      linkage.close();
    }
  }

  Future<void> _copyText(String text, String toast) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(toast)));
  }

  Future<void> _openFullScreenLogs() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullScreenVoWifiLogsPage(logStore: _logStore),
      ),
    );
  }

  String _statusBadgeLabel() {
    final s = _service;
    if (s == null || (!s.active && !s.busy)) return '未连接';
    if (s.stopping) return '断开中';
    if (s.registered && s.messagingReady && s.callReady) return '已就绪';
    if (s.registered) return 'IMS 已注册';
    return switch (s.phase) {
      'sim' => '读卡中',
      'ike' => 'IKEv2 建链',
      'ims' => 'IMS 注册',
      'failed' => '连接失败',
      _ => '连接中',
    };
  }

  Color _statusBadgeColor(PilotThemeTokens tokens) {
    final s = _service;
    if (s == null || (!s.active && !s.busy)) {
      return tokens.textSecondary;
    }
    if (s.registered) return tokens.secondary;
    if (s.phase == 'failed' || s.error != null) return tokens.danger;
    return tokens.warning;
  }

  String _readerKindLabel(Reader reader) {
    if (reader.source is OmapiAdapter) return '本机卡槽 OMAPI';
    if (reader.source is CcidAdapter) return 'USB CCID';
    return '蓝牙读卡器';
  }

  IconData _readerKindIcon(Reader reader) {
    if (reader.source is OmapiAdapter) return Icons.sim_card_outlined;
    if (reader.source is CcidAdapter) return Icons.usb_rounded;
    return Icons.bluetooth_rounded;
  }

  int _phaseStep(VoWifiService? s) {
    if (s == null || (!s.active && !s.busy)) return 0;
    if (s.registered && (s.messagingReady || s.callReady)) return 4;
    return switch (s.phase) {
      'sim' => 1,
      'ike' => 2,
      'ims' => 3,
      'ready' => 4,
      _ => 0,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = PilotThemeTokens.of(context);
    final statusColor = _statusBadgeColor(tokens);
    final unreadMsgCount = _allMessages
        .where((m) => m['direction'] == 'incoming' && m['is_read'] == 0)
        .length;

    return Scaffold(
      backgroundColor: tokens.background,
      appBar: AppBar(
        backgroundColor: tokens.surface,
        automaticallyImplyLeading: !widget.embeddedInMainTab,
        titleSpacing: widget.embeddedInMainTab ? 16 : 0,
        title: Row(
          children: [
            Flexible(
              child: Text(
                'Wi-Fi 通话',
                overflow: TextOverflow.ellipsis,
                style: AppTheme.defaultFont(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.25,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: statusColor.withValues(alpha: 0.38)),
              ),
              child: Text(
                _statusBadgeLabel(),
                style: tokens.tabularStyle(
                  fontSize: 10.5,
                  color: statusColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const ValueKey('vowifi-console-privacy-toggle'),
            tooltip: _privacyMasked ? '显示号码与短信明文' : '开启截图打码',
            color: _privacyMasked ? tokens.primary : tokens.textSecondary,
            onPressed: () =>
                setState(() => _privacyMasked = !_privacyMasked),
            icon: Icon(
              _privacyMasked
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: '刷新读卡器',
            color: tokens.textSecondary,
            onPressed: _loadingReaders ? null : () => _refreshReaders(force: true),
            icon: _loadingReaders
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 20),
          ),
          if (!PlatformX.isLinux && AppSettings().enableBleConnector)
            IconButton(
              tooltip: '扫描蓝牙读卡器',
              color: tokens.textSecondary,
              onPressed: _scanBluetooth,
              icon: const Icon(Icons.bluetooth_searching_rounded, size: 20),
            ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: false,
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          tabs: [
            const Tab(
              key: ValueKey('vowifi-console-tab-connect'),
              icon: Icon(Icons.graphic_eq_rounded, size: 19),
              text: '连接日志',
            ),
            Tab(
              key: const ValueKey('vowifi-console-tab-messages'),
              icon: Badge(
                isLabelVisible: unreadMsgCount > 0,
                label: Text('$unreadMsgCount'),
                child: const Icon(Icons.chat_bubble_outline_rounded, size: 19),
              ),
              text: '信息',
            ),
            const Tab(
              key: ValueKey('vowifi-console-tab-dialer'),
              icon: Icon(Icons.dialpad_rounded, size: 19),
              text: '拨号键盘',
            ),
            const Tab(
              key: ValueKey('vowifi-console-tab-config'),
              icon: Icon(Icons.tune_rounded, size: 19),
              text: '配置',
            ),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildConnectAndLogsTab(theme),
          _buildMessagesTab(theme),
          _buildDialerTab(theme),
          _buildConfigTab(theme),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 0: CONNECT + LIVE CONNECTION LOGS
  // ===========================================================================
  Widget _buildConnectAndLogsTab(ThemeData theme) {
    final service = _service;
    final active = _activeService != null;
    final busy = _preparingStart || (service?.busy ?? false);
    final error = _actionError ?? service?.error;
    final step = _phaseStep(service);
    final ownNumber = service?.registered == true ? service!.ownNumberDisplay : null;
    final rawOwn = service?.registered == true ? service!.ownPhoneNumber : null;
    final epdgHost = (service?.status['epdg']?.toString() ?? '').isNotEmpty
        ? service!.status['epdg'].toString()
        : (_epdgCtrl.text.trim().isNotEmpty ? _epdgCtrl.text.trim() : '自动按 SIM 推导');
    final proxyMode = _proxyCtrl.text.trim().isEmpty
        ? '直连免代理'
        : _proxyCtrl.text.trim();
    final ikeStage = service?.status['ike_stage']?.toString() ?? '';

    final filteredLogs = _logStore.entries.where((e) {
      if (_logFilter == 'error') {
        return e.level == VoWifiLogLevel.error || e.level == VoWifiLogLevel.warn;
      }
      if (_logFilter == 'stage') {
        return e.level != VoWifiLogLevel.info;
      }
      return true;
    }).toList(growable: false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      children: [
        if (service?.inCall == true) _buildActiveCallBanner(theme, service!),

        // 1. Reader selector card
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.sim_card_outlined, color: theme.colorScheme.primary, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '选择 SIM 读卡器 / 卡槽',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: active || _loadingReaders
                          ? null
                          : () => _refreshReaders(force: true),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('刷新'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (_readers.isEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '暂未发现可用读卡器。可插入 USB CCID 读卡器、扫描蓝牙读卡器，或在 Android 设备上刷新本机 SIM 卡槽。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _loadingReaders
                                ? null
                                : () => _refreshReaders(force: true),
                            icon: const Icon(Icons.refresh, size: 16),
                            label: const Text('刷新读卡器'),
                          ),
                          if (!PlatformX.isLinux && AppSettings().enableBleConnector)
                            OutlinedButton.icon(
                              onPressed: _scanBluetooth,
                              icon: const Icon(Icons.bluetooth_searching, size: 16),
                              label: const Text('扫描蓝牙读卡器'),
                            ),
                        ],
                      ),
                    ],
                  )
                else ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final reader in _readers)
                        ChoiceChip(
                          showCheckmark: false,
                          avatar: Icon(_readerKindIcon(reader), size: 16),
                          label: Text(
                            '${reader.name.split('|').first.trim()} · ${_readerKindLabel(reader)}',
                          ),
                          selected: _selectedReader?.id == reader.id,
                          onSelected: active
                              ? null
                              : (sel) {
                                  if (!sel) return;
                                  setState(() {
                                    _selectedReader = reader;
                                    _actionError = null;
                                  });
                                  unawaited(_loadSettings());
                                },
                        ),
                    ],
                  ),
                  if (_selectedReader != null &&
                      _selectedReader!.source is OmapiAdapter) ...[
                    const SizedBox(height: 8),
                    Text(
                      '本机卡槽模式通过 Android OMAPI 逻辑通道访问 USIM / ISIM；要求卡内 ARA-M 白名单放行本应用签名（如 eSTK / 9eSIM / Xesim 等可写 eSIM）。如被普通运营商实体卡拒绝，请改用 USB / 蓝牙读卡器。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),

        // 2. Main launch + status pipeline card
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.wifi_calling_3,
                      color: active && service?.registered == true
                          ? Colors.green.shade700
                          : theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            service != null && (service.active || service.busy)
                                ? VoWifiLogStore.describePhase(service.phase)
                                : '准备就绪 · 点击下方一键拉起 Wi-Fi 通话',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (ikeStage.isNotEmpty && active && !service!.registered)
                            Text(
                              VoWifiLogStore.describeIkeStage(ikeStage),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _miniTag(
                      theme,
                      Icons.bolt_rounded,
                      '代理: $proxyMode',
                      color: _proxyCtrl.text.trim().isEmpty
                          ? PilotThemeTokens.of(context).secondary
                          : PilotThemeTokens.of(context).primary,
                    ),
                    _miniTag(
                      theme,
                      Icons.dns_outlined,
                      'ePDG: $epdgHost',
                      color: PilotThemeTokens.of(context).primary,
                    ),
                    if (_effectiveProfileIccid != null)
                      _miniTag(
                        theme,
                        Icons.credit_card_rounded,
                        '当前卡: ${_effectiveCardAlias != null && _effectiveCardAlias!.isNotEmpty ? '$_effectiveCardAlias · ' : ''}${VoWifiLogStore.maskTail(_effectiveProfileIccid!)}',
                        color: PilotThemeTokens.of(context).textSecondary,
                      ),
                    if ((service?.status['carrier']?.toString() ?? '').isNotEmpty)
                      _miniTag(
                        theme,
                        Icons.cell_tower_rounded,
                        '模板: ${service!.status['carrier']}',
                        color: PilotThemeTokens.of(context).primary,
                      ),
                  ],
                ),
                if (service?.registered == true) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.green.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.phone_in_talk, color: Colors.green, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '本机号码 (MSISDN)',
                                style: theme.textTheme.labelSmall,
                              ),
                              Text(
                                ownNumber != null
                                    ? (_privacyMasked ||
                                              _appSettings
                                                      .nicknameRedactionMode ==
                                                  NicknameRedactionMode
                                                      .redactPhoneNumbers
                                          ? _maskPhone(ownNumber)
                                          : ownNumber)
                                    : '运营商未通过 IMS 下发本机号（仍可正常收发短信与拨打）',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (rawOwn != null && !_privacyMasked)
                          IconButton(
                            tooltip: '复制本机号',
                            onPressed: () {
                              _copyText(rawOwn, '已复制本机号');
                              _copyTimer?.cancel();
                              setState(() => _copiedOwnNumber = rawOwn);
                              _copyTimer = Timer(const Duration(seconds: 2), () {
                                if (mounted) setState(() => _copiedOwnNumber = null);
                              });
                            },
                            icon: Icon(
                              _copiedOwnNumber == rawOwn
                                  ? Icons.check
                                  : Icons.copy_rounded,
                              size: 18,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                _buildStageStepper(
                  theme,
                  step,
                  hasError: service?.registered != true && error != null,
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey('vowifi-console-launch-btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: active
                          ? theme.colorScheme.error
                          : null,
                      foregroundColor: active
                          ? theme.colorScheme.onError
                          : null,
                    ),
                    onPressed: (busy && !active)
                        ? null
                        : (active ? _stopVoWifi : _startVoWifi),
                    icon: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(
                            active ? Icons.stop_circle_outlined : Icons.wifi_calling_3,
                          ),
                    label: Text(
                      service?.stopping == true
                          ? '正在断开 Wi-Fi 通话…'
                          : active
                          ? '断开 Wi-Fi 通话'
                          : busy
                          ? '正在准备连接…'
                          : '拉起 Wi-Fi 通话',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.tag, size: 16),
                      label: const Text('USSD 指令'),
                      onPressed: () => _openUssdDialog(),
                    ),
                    if (active && service?.registered == true)
                      ActionChip(
                        avatar: const Icon(Icons.network_check, size: 16),
                        label: const Text('检查连通性'),
                        onPressed: () => _runCallCommand('check_connection'),
                      ),
                    if (!active &&
                        _selectedReader != null &&
                        SimPinService.supportsReader(
                          _selectedReader,
                          adapter: _adapter,
                        ))
                      ActionChip(
                        avatar: const Icon(Icons.pin_outlined, size: 16),
                        label: const Text('SIM PIN / PUK'),
                        onPressed: () => SimPinDialog.show(
                          context,
                          adapter: _adapter,
                          reader: _selectedReader!,
                          iccid: widget.profileIccid,
                        ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.tune_rounded, size: 16),
                      label: const Text('查看 / 修改配置'),
                      onPressed: () => _tabController.animateTo(3),
                    ),
                  ],
                ),
                if (error != null && error.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              size: 16,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '连接异常',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: theme.colorScheme.error,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          error,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                        if (_proxyCtrl.text.trim().isEmpty &&
                            error.toLowerCase().contains('timed out') &&
                            error.toLowerCase().contains('ike')) ...[
                          const SizedBox(height: 6),
                          Text(
                            '提示：若手机开启了 Clash / VPN 的 Fake-IP 全局 TUN，会导致直连 ePDG 解析到虚拟 IP 超时；请将 SimPilot 加入代理分流绕过（VOXI / Three UK 直连），或在「配置」页填入本地 SOCKS5 代理。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onErrorContainer
                                  .withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // 3. Live Connection Logs Terminal Card
        Card(
          key: const ValueKey('vowifi-console-logs-card'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.terminal_rounded, color: theme.colorScheme.primary, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '实时连接日志 (${_logStore.entries.length})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '全屏查看日志',
                      onPressed: _openFullScreenLogs,
                      icon: const Icon(Icons.open_in_full_rounded, size: 18),
                    ),
                    IconButton(
                      tooltip: '复制全部日志',
                      onPressed: _logStore.entries.isEmpty
                          ? null
                          : () => _copyText(
                                _logStore.exportText(),
                                '已复制 ${_logStore.entries.length} 条连接日志',
                              ),
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                    ),
                    IconButton(
                      tooltip: '清空日志',
                      onPressed: _logStore.entries.isEmpty ? null : _logStore.clear,
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final item in const [
                      ('all', '全部'),
                      ('stage', '关键阶段'),
                      ('error', '警告/错误'),
                    ])
                      ChoiceChip(
                        label: Text(item.$2),
                        selected: _logFilter == item.$1,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _logFilter = item.$1),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  height: 250,
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                  child: filteredLogs.isEmpty
                      ? Center(
                          child: Text(
                            '点击上方「拉起 Wi-Fi 通话」后，这里将实时输出\nSIM / OMAPI / APDU / IKEv2 / EAP-AKA / IPsec / IMS SIP 全链路日志。',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              color: Colors.blueGrey.shade300,
                              height: 1.5,
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _logScrollCtrl,
                          itemCount: filteredLogs.length,
                          itemBuilder: (_, idx) {
                            final entry = filteredLogs[idx];
                            final color = switch (entry.level) {
                              VoWifiLogLevel.error => const Color(0xFFF87171),
                              VoWifiLogLevel.warn => const Color(0xFFFBBF24),
                              VoWifiLogLevel.success => const Color(0xFF4ADE80),
                              VoWifiLogLevel.stage => const Color(0xFF38BDF8),
                              VoWifiLogLevel.info => const Color(0xFFCBD5E1),
                            };
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: SelectableText.rich(
                                TextSpan(
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11.5,
                                    height: 1.35,
                                  ),
                                  children: [
                                    TextSpan(
                                      text: '${entry.formattedTime} ',
                                      style: TextStyle(
                                        color: Colors.blueGrey.shade400,
                                      ),
                                    ),
                                    TextSpan(
                                      text: '[${entry.tag}] ',
                                      style: TextStyle(
                                        color: color,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    TextSpan(
                                      text: entry.message,
                                      style: TextStyle(color: color),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStageStepper(ThemeData theme, int currentStep, {required bool hasError}) {
    const stages = ['1. 读卡', '2. IKEv2', '3. IMS', '4. 就绪'];
    return Row(
      children: [
        for (var i = 0; i < stages.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(99),
                    color: (i + 1) < currentStep ||
                            (currentStep == 4 && !hasError)
                        ? Colors.green
                        : (i + 1) == currentStep
                        ? (hasError ? theme.colorScheme.error : theme.colorScheme.primary)
                        : theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 5),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    stages[i],
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: (i + 1) <= currentStep
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: (i + 1) < currentStep ||
                              (currentStep == 4 && !hasError)
                          ? Colors.green.shade700
                          : (i + 1) == currentStep
                          ? (hasError
                              ? theme.colorScheme.error
                              : theme.colorScheme.primary)
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (i < stages.length - 1) const SizedBox(width: 6),
        ],
      ],
    );
  }

  Widget _buildActiveCallBanner(ThemeData theme, VoWifiService service) {
    final call = service.call;
    final state = call['state']?.toString() ?? '';
    final peer = call['peer']?.toString() ?? '未知号码';
    final incoming = call['direction'] == 'incoming' &&
        const {'incoming', 'ringing'}.contains(state);
    return Card(
      color: Colors.green.shade800,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.phone_in_talk, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _maskPhone(peer),
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        incoming ? 'VoWiFi 来电中 ($state)' : 'VoWiFi 通话中 ($state)',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (incoming) ...[
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.green.shade900,
                    ),
                    onPressed: () => _runCallCommand('answer'),
                    icon: const Icon(Icons.call),
                    label: const Text('接听'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade600,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _runCallCommand('reject'),
                    icon: const Icon(Icons.call_end),
                    label: const Text('拒接'),
                  ),
                ] else ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: () => _runCallCommand('mute', {'enabled': !_muted}),
                    icon: Icon(_muted ? Icons.mic_off : Icons.mic),
                    label: Text(_muted ? '取消静音' : '静音'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: () =>
                        _runCallCommand('speaker', {'enabled': !_speaker}),
                    icon: Icon(_speaker ? Icons.volume_up : Icons.hearing),
                    label: Text(_speaker ? '听筒' : '免提'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                    onPressed: () => _tabController.animateTo(2),
                    icon: const Icon(Icons.dialpad),
                    label: const Text('DTMF'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.red.shade600,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => _runCallCommand('hangup'),
                    icon: const Icon(Icons.call_end),
                    label: const Text('挂断'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 1: MESSAGES MENU PAGE (OFFLINE INBOX + COMPOSE + REPLY + OTP COPY)
  // ===========================================================================
  Widget _buildMessagesTab(ThemeData theme) {
    final service = _service;
    final canSend = service != null && service.messagingReady && !_sendingSms;
    final activeLineKey = service?.lineKey ?? _effectiveProfileIccid;
    final query = _smsSearchCtrl.text.trim().toLowerCase();

    final filtered = _allMessages.where((m) {
      if (_onlyCurrentLine &&
          activeLineKey != null &&
          activeLineKey.isNotEmpty &&
          m['line_key'] != activeLineKey) {
        return false;
      }
      if (_smsDirection != 'all' && m['direction'] != _smsDirection) {
        return false;
      }
      return true;
    }).toList(growable: false);

    final conversations = groupVoWifiMessages(filtered).where((g) {
      if (query.isEmpty) return true;
      return g.peer.toLowerCase().contains(query) ||
          g.messages.any(
            (m) => (m['content']?.toString() ?? '').toLowerCase().contains(query),
          );
    }).toList(growable: false);

    return RefreshIndicator(
      onRefresh: _loadMessages,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
        children: [
          // Composer card
          Card(
            key: const ValueKey('vowifi-console-sms-composer'),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.edit_note_rounded, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '发送 VoWiFi 短信',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (service?.messagingReady == true)
                        _miniTag(theme, Icons.check_circle, '可发送', color: Colors.green)
                      else
                        TextButton(
                          onPressed: () => _tabController.animateTo(0),
                          child: const Text('去拉起连接'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const ValueKey('vowifi-console-sms-peer'),
                    controller: _smsPeerCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: '对方号码',
                      hintText: '含国家码，如 +447xxxxxxxxx 或 150',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('vowifi-console-sms-body'),
                          controller: _smsBodyCtrl,
                          minLines: 1,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: '短信内容',
                            hintText: '输入短信内容…',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        tooltip: '发送短信',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.green.shade700,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: canSend &&
                                _smsPeerCtrl.text.trim().isNotEmpty &&
                                _smsBodyCtrl.text.trim().isNotEmpty
                            ? _sendSms
                            : null,
                        icon: _sendingSms
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // Filter & Search bar
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _smsSearchCtrl,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, size: 20),
                    hintText: '搜索号码或短信内容',
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    suffixIcon: _smsSearchCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _smsSearchCtrl.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VoWifiInboxPage(
                        lineKey: _onlyCurrentLine ? activeLineKey : null,
                        messages: _messageStore,
                        privacyMaskedOverride: _privacyMasked,
                        onReply: (line, peer) {
                          Navigator.of(context).pop();
                          _smsPeerCtrl.text = peer;
                          setState(() {});
                        },
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.inbox_outlined, size: 18),
                label: const Text('管理'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in const [
                ('all', '全部'),
                ('incoming', '收件箱'),
                ('outgoing', '已发送'),
              ])
                ChoiceChip(
                  label: Text(f.$2),
                  selected: _smsDirection == f.$1,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _smsDirection = f.$1),
                ),
              if (activeLineKey != null && activeLineKey.isNotEmpty)
                FilterChip(
                  label: const Text('仅看当前卡'),
                  selected: _onlyCurrentLine,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => setState(() => _onlyCurrentLine = v),
                ),
            ],
          ),
          const SizedBox(height: 10),

          if (_messagesLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (conversations.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
                child: Column(
                  children: [
                    Icon(
                      Icons.sms_outlined,
                      size: 40,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '暂无 VoWiFi 短信记录',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '拉起 Wi-Fi 通话后，收到的海外验证码与发送记录都会自动保存在本机并支持离线查阅。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Card(
              child: Column(
                children: [
                  for (var i = 0; i < conversations.length; i++) ...[
                    _buildConversationTile(theme, conversations[i]),
                    if (i < conversations.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildConversationTile(ThemeData theme, VoWifiConversation group) {
    final latest = group.messages.first;
    final outgoing = latest['direction'] == 'outgoing';
    final content = latest['content']?.toString() ?? '';
    final at = DateTime.tryParse(latest['at']?.toString() ?? '')?.toLocal();
    final timeStr = at == null
        ? ''
        : '${at.month}/${at.day} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final otp = _extractOtp(content);

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: (outgoing ? Colors.green : theme.colorScheme.primary)
            .withValues(alpha: 0.14),
        child: Icon(
          outgoing ? Icons.call_made_rounded : Icons.mark_chat_unread_outlined,
          color: outgoing ? Colors.green.shade700 : theme.colorScheme.primary,
          size: 20,
        ),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              _maskPhone(group.peer),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          Text(
            timeStr,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _maskPrivateText(content, '消息内容已隐藏'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (otp != null && !_privacyMasked) ...[
            const SizedBox(height: 6),
            SplitKeycapOtpCabin(
              otp: otp,
              onCopied: () => _copyText(otp, '已复制验证码 $otp'),
            ),
          ],
        ],
      ),
      onTap: () => _openConversationSheet(group),
    );
  }

  Future<void> _openConversationSheet(VoWifiConversation group) async {
    final ordered = group.messages.reversed.toList(growable: false);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.72,
          child: Column(
            children: [
              ListTile(
                title: Text(
                  _maskPhone(group.peer),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text('共 ${group.messages.length} 条 · 线路 ${_lineDisplayLabel(group.lineKey)}'),
                trailing: FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _smsPeerCtrl.text = group.peer;
                    setState(() {});
                  },
                  icon: const Icon(Icons.reply, size: 18),
                  label: const Text('回复'),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: ordered.length,
                  itemBuilder: (_, idx) {
                    final msg = ordered[idx];
                    final outgoing = msg['direction'] == 'outgoing';
                    final text = msg['content']?.toString() ?? '';
                    final otp = _extractOtp(text);
                    return Align(
                      alignment:
                          outgoing ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        constraints: const BoxConstraints(maxWidth: 320),
                        decoration: BoxDecoration(
                          color: outgoing
                              ? Colors.green.shade700
                              : Theme.of(ctx).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              _maskPrivateText(text, '消息内容已隐藏'),
                              style: TextStyle(
                                color: outgoing
                                    ? Colors.white
                                    : Theme.of(ctx).colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${msg['state'] ?? ''} · ${(msg['at']?.toString() ?? '').replaceFirst('T', ' ').split('.').first}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: outgoing
                                        ? Colors.white70
                                        : Theme.of(ctx).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                if (otp != null && !_privacyMasked) ...[
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () => _copyText(otp, '已复制验证码 $otp'),
                                    child: Text(
                                      '[复制 $otp]',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: outgoing
                                            ? Colors.yellowAccent
                                            : Theme.of(ctx).colorScheme.primary,
                                      ),
                                    ),
                                  ),
                                ],
                                if (text.isNotEmpty && !_privacyMasked) ...[
                                  const SizedBox(width: 8),
                                  InkWell(
                                    onTap: () => _copyText(text, '已复制短信全文'),
                                    child: Text(
                                      '[复制全文]',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: outgoing
                                            ? Colors.white70
                                            : Theme.of(ctx).colorScheme.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String? _extractOtp(String text) {
    final match = RegExp(r'(?<!\d)(\d{4,8})(?!\d)').firstMatch(text);
    return match?.group(1);
  }

  // ===========================================================================
  // TAB 2: FULL 12-KEY DIALER KEYPAD + CALL HISTORY + USSD
  // ===========================================================================
  Widget _buildDialerTab(ThemeData theme) {
    final service = _service;
    final inCall = service?.inCall == true;
    final callReady = service?.callReady == true && !(service?.busy ?? false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        if (inCall)
          _buildActiveCallBanner(theme, service!)
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: (callReady ? Colors.green : theme.colorScheme.primary)
                  .withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  callReady ? Icons.check_circle_outline : Icons.info_outline,
                  size: 18,
                  color: callReady ? Colors.green.shade700 : theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    callReady
                        ? 'VoWiFi 语音通话已就绪，可直接拨号或发送 USSD'
                        : '未连接 Wi-Fi 通话：可先输入号码，点击「去连接」拉起后拨打',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (!callReady)
                  TextButton(
                    onPressed: () => _tabController.animateTo(0),
                    child: const Text('去连接'),
                  ),
              ],
            ),
          ),

        // Number display bar
        Card(
          margin: const EdgeInsets.only(bottom: 14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                IconButton(
                  tooltip: '粘贴号码',
                  onPressed: () async {
                    final clip = await Clipboard.getData(Clipboard.kTextPlain);
                    final cleaned = (clip?.text ?? '')
                        .replaceAll(RegExp(r'[^0-9+*#]'), '');
                    if (cleaned.isNotEmpty && mounted) {
                      _insertDialText(cleaned);
                    }
                  },
                  icon: const Icon(Icons.content_paste_rounded, size: 20),
                ),
                Expanded(
                  // Dialpad number input is ALWAYS clear plaintext so the user
                  // can read and verify every digit while dialing.
                  child: TextField(
                    key: const ValueKey('vowifi-console-dial-display'),
                    controller: _dialCtrl,
                    keyboardType: TextInputType.phone,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                      hintText: inCall ? '点击按键发送 DTMF' : '输入号码或 USSD',
                      hintStyle: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                GestureDetector(
                  onLongPress: _dialNumber.isEmpty
                      ? null
                      : () {
                          HapticFeedback.mediumImpact();
                          setState(() => _dialNumber = '');
                        },
                  child: IconButton(
                    tooltip: '退格（长按清空）',
                    onPressed: _dialNumber.isEmpty ? null : _backspaceDialText,
                    icon: const Icon(CupertinoIcons.delete_left),
                  ),
                ),
              ],
            ),
          ),
        ),

        // 12-key circular dialpad
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Column(
              key: const ValueKey('vowifi-console-dialpad'),
              children: [
                for (final row in const [
                  [('1', ''), ('2', 'ABC'), ('3', 'DEF')],
                  [('4', 'GHI'), ('5', 'JKL'), ('6', 'MNO')],
                  [('7', 'PQRS'), ('8', 'TUV'), ('9', 'WXYZ')],
                  [('*', ''), ('0', '+'), ('#', '')],
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final key in row) _buildDialKey(theme, key.$1, key.$2, inCall),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    // Call history button
                    Column(
                      children: [
                        IconButton.filledTonal(
                          tooltip: '通话记录',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(56, 56),
                          ),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => VoWifiCallHistoryPage(
                                  calls: _callStore,
                                  privacyMaskedOverride: _privacyMasked,
                                  onSelectNumber: (_, peer) {
                                    Navigator.of(context).pop();
                                    setState(() => _dialNumber = peer);
                                  },
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.history_rounded),
                        ),
                        const SizedBox(height: 4),
                        Text('通话记录', style: theme.textTheme.labelSmall),
                      ],
                    ),
                    // Green Dial button
                    Column(
                      children: [
                        IconButton.filled(
                          key: const ValueKey('vowifi-console-dial-btn'),
                          tooltip: '发起 VoWiFi 呼叫',
                          style: IconButton.styleFrom(
                            backgroundColor: callReady && _dialNumber.trim().isNotEmpty
                                ? Colors.green.shade600
                                : Colors.green.shade600.withValues(alpha: 0.4),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(68, 68),
                          ),
                          onPressed: () {
                            final num = _dialNumber.trim();
                            if (num.isEmpty) {
                              final lastPeer = _allCalls
                                  .map((r) => r['peer']?.toString().trim() ?? '')
                                  .firstWhere((p) => p.isNotEmpty, orElse: () => '');
                              if (lastPeer.isNotEmpty) {
                                setState(() => _dialNumber = lastPeer);
                                return;
                              }
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('请先输入对方号码')),
                              );
                              return;
                            }
                            if ((num.startsWith('*') || num.startsWith('#')) &&
                                num.endsWith('#')) {
                              _openUssdDialog(presetCode: num);
                              return;
                            }
                            if (!callReady) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: const Text('请先拉起 Wi-Fi 通话并等待语音就绪'),
                                  action: SnackBarAction(
                                    label: '去拉起',
                                    onPressed: () => _tabController.animateTo(0),
                                  ),
                                ),
                              );
                              return;
                            }
                            _runCallCommand('dial', {'peer': num});
                          },
                          icon: const Icon(Icons.call_rounded, size: 30),
                        ),
                        const SizedBox(height: 4),
                        Text('拨打', style: theme.textTheme.labelSmall),
                      ],
                    ),
                    // USSD button
                    Column(
                      children: [
                        IconButton.filledTonal(
                          tooltip: '发送 USSD 指令',
                          style: IconButton.styleFrom(
                            minimumSize: const Size(56, 56),
                          ),
                          onPressed: () => _openUssdDialog(
                            presetCode: _dialNumber.trim().isNotEmpty
                                ? _dialNumber.trim()
                                : null,
                          ),
                          icon: const Icon(Icons.tag_rounded),
                        ),
                        const SizedBox(height: 4),
                        Text('USSD', style: theme.textTheme.labelSmall),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 20),
        // Recent calls preview
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.phone_callback_outlined, size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '最近通话 (${_allCalls.length})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => VoWifiCallHistoryPage(
                              calls: _callStore,
                              onSelectNumber: (_, peer) {
                                Navigator.of(context).pop();
                                setState(() => _dialNumber = peer);
                              },
                            ),
                          ),
                        );
                      },
                      child: const Text('查看全部'),
                    ),
                  ],
                ),
                if (_callsLoading)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_allCalls.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '暂无 VoWiFi 通话记录，呼入或拨出后将自动记录。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final row in _allCalls.take(5))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        row['direction'] == 'incoming'
                            ? Icons.call_received_rounded
                            : Icons.call_made_rounded,
                        size: 18,
                        color: row['outcome'] == 'missed'
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary,
                      ),
                      title: Text(
                        _maskPhone(row['peer']?.toString() ?? ''),
                      ),
                      subtitle: Text(
                        '${row['outcome'] ?? ''} · ${row['duration_seconds'] ?? 0}s',
                      ),
                      trailing: IconButton(
                        tooltip: '填入号码',
                        onPressed: () {
                          final peer = row['peer']?.toString() ?? '';
                          if (peer.isNotEmpty) {
                            setState(() => _dialNumber = peer);
                          }
                        },
                        icon: const Icon(Icons.dialpad, size: 18),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDialKey(ThemeData theme, String digit, String letters, bool inCall) {
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.7),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          _insertDialText(digit);
          if (inCall) {
            unawaited(_runCallCommand('dtmf', {'digit': digit}));
          }
        },
        onLongPress: digit == '0'
            ? () {
                HapticFeedback.mediumImpact();
                _insertDialText('+');
              }
            : null,
        child: SizedBox(
          width: 72,
          height: 72,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    digit,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (letters.isNotEmpty)
                    Text(
                      letters,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 9.5,
                        letterSpacing: 1.2,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // TAB 3: VIEW & EDIT CONFIGURATION PAGE (ALWAYS AVAILABLE OFFLINE!)
  // ===========================================================================
  Widget _buildConfigTab(ThemeData theme) {
    final active = _activeService != null;
    final imeiText = _imeiCtrl.text.trim();
    final imeiValid = imeiText.isEmpty || VoWifiSettingsStore.isValidImei(imeiText);

    final effectiveSummary = <String, String>{
      'scope': _configScopeLabel,
      'reader': _selectedReader?.name ?? '未选择',
      'transport': _selectedReader == null
          ? '未选择'
          : _readerKindLabel(_selectedReader!),
      'epdg': _epdgCtrl.text.trim().isEmpty
          ? '自动按内置运营商模板匹配'
          : '${_epdgCtrl.text.trim()}${_epdgPortCtrl.text.trim().isNotEmpty ? ':${_epdgPortCtrl.text.trim()}' : ''}',
      'proxy': _proxyCtrl.text.trim().isEmpty
          ? '直连免代理 (Direct UDP)'
          : _proxyCtrl.text.trim(),
      'imei': imeiText.isEmpty
          ? '自动生成'
          : (_privacyMasked ? '***************' : imeiText),
      'smsc': _smscCtrl.text.trim().isEmpty
          ? '自动读取卡内 EF_SMSP'
          : _smscCtrl.text.trim(),
      'overrides': _yamlOverridesCtrl.text.trim().isEmpty
          ? '默认稳定保活 (NAT-T 20s / 被动 SIP)'
          : '自定义 YAML 已启用',
    };

    final quickCarriers = CarrierDirectory.entries
        .where(
          (c) => const {
            '23415', // VOXI / Vodafone UK
            '23420', // Three UK
            '23410', // O2 / giffgaff
            '23430', // EE UK
            '45403', // 3HK / SoSIM
            '310260', // T-Mobile US
          }.contains(c.plmn),
        )
        .toList(growable: false);

    return ListView(
      key: const ValueKey('vowifi-console-config-view'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      children: [
        if (_settingsLoading) const LinearProgressIndicator(),

        // 1. Read-only effective config viewer card
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.visibility_outlined, color: theme.colorScheme.primary, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '当前生效配置查看',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _copyText(
                        const JsonEncoder.withIndent('  ').convert(effectiveSummary),
                        '已复制当前配置摘要',
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('复制'),
                    ),
                  ],
                ),
                const Divider(height: 16),
                _configRow(theme, '配置作用域', effectiveSummary['scope']!),
                _configRow(theme, '当前读卡器', effectiveSummary['reader']!),
                _configRow(theme, '通道模式', effectiveSummary['transport']!),
                _configRow(theme, 'ePDG 服务器', effectiveSummary['epdg']!),
                _configRow(theme, '网络 / 代理', effectiveSummary['proxy']!),
                _configRow(theme, '设备 IMEI', effectiveSummary['imei']!),
                _configRow(theme, 'SMSC 短信中心', effectiveSummary['smsc']!),
                _configRow(theme, '高级策略', effectiveSummary['overrides']!),
              ],
            ),
          ),
        ),

        if (PlatformX.isAndroid && (!_micGranted || !_notifGranted))
          Card(
            color: Colors.orange.withValues(alpha: 0.12),
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Android 语音与来电通知权限检查',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'VoWiFi 语音通话需要麦克风权限，后台收短信与锁屏来电响铃需要通知权限。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (!_micGranted)
                        ActionChip(
                          avatar: const Icon(Icons.mic_none_rounded, size: 16),
                          label: const Text('授予麦克风权限'),
                          onPressed: () async {
                            await Permission.microphone.request();
                            await _refreshAndroidPermissions();
                          },
                        ),
                      if (!_notifGranted)
                        ActionChip(
                          avatar: const Icon(
                            Icons.notifications_active_outlined,
                            size: 16,
                          ),
                          label: const Text('授予通知权限'),
                          onPressed: () async {
                            await Permission.notification.request();
                            await _refreshAndroidPermissions();
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),

        if (active)
          Card(
            color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.6),
            margin: const EdgeInsets.only(bottom: 12),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                '当前 Wi-Fi 通话会话运行中：你仍可先修改并保存配置，断开并重新拉起连接后新参数会立即生效。',
              ),
            ),
          ),

        // 2. Carrier quick presets card
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '常用海外运营商一键预设',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '点选可快速切换对应网络模式。内置已包含 1,300+ 运营商官方模板（含 Three UK 证书校验、多节点回退与重定向），推荐保持 ePDG 留空自动匹配。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.auto_awesome, size: 16),
                      label: const Text('自动识别 (推荐留空)'),
                      onPressed: () {
                        setState(() {
                          _epdgCtrl.clear();
                          _epdgPortCtrl.clear();
                          _proxyCtrl.clear();
                        });
                      },
                    ),
                    for (final c in quickCarriers)
                      ActionChip(
                        label: Text(
                          c.brands.isNotEmpty
                              ? '${c.brands.first} (${c.carrierName})'
                              : c.carrierName,
                        ),
                        onPressed: () {
                          final useBuiltInTemplate = const {
                            '23415',
                            '23420',
                            '23410',
                            '23430',
                          }.contains(c.plmn);
                          setState(() {
                            if (useBuiltInTemplate) {
                              // Keep ePDG blank so mobilecore uses its official
                              // built-in carrier template, multi-ePDG fallback,
                              // and Three UK certificate profile untouched.
                              _epdgCtrl.clear();
                              _epdgPortCtrl.clear();
                            } else {
                              _epdgCtrl.text = c.epdgFqdn;
                            }
                            if (c.plmn == '23415' || c.plmn == '23420') {
                              _proxyCtrl.clear();
                            }
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                useBuiltInTemplate
                                    ? '已切换为 ${c.carrierName} 官方内置模板模式（ePDG 自动匹配：${c.epdgFqdn}），点击「保存配置」生效'
                                    : '已填入 ${c.carrierName} ePDG: ${c.epdgFqdn}，点击「保存配置」生效',
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // 3. Editable configuration form
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '修改连接参数',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('vowifi-console-cfg-epdg'),
                  controller: _epdgCtrl,
                  decoration: InputDecoration(
                    labelText: 'ePDG 服务器覆盖（可选）',
                    hintText: '留空自动按 MCC/MNC 推导',
                    border: const OutlineInputBorder(),
                    suffixIcon: _epdgCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () => setState(() => _epdgCtrl.clear()),
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 14),
                Text(
                  '直连 / 代理双模（IKEv2 UDP）',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.bolt_rounded, size: 16),
                      label: const Text('直连免代理 (VOXI/3UK)'),
                      onPressed: () => setState(() => _proxyCtrl.clear()),
                    ),
                    if (_boundProxyNodeForActiveCard != null)
                      ActionChip(
                        key: const ValueKey('vowifi-console-cfg-bound-node'),
                        avatar: const Icon(Icons.push_pin_outlined, size: 16),
                        label: Text(
                          '使用该卡绑定节点 (${_boundProxyNodeForActiveCard!})',
                        ),
                        onPressed: () => _applyBoundFlClashNode(
                          _boundProxyNodeForActiveCard!,
                        ),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.hub_outlined, size: 16),
                      label: const Text('本地 SOCKS5 (7890)'),
                      onPressed: () => setState(
                        () => _proxyCtrl.text = 'socks5://127.0.0.1:7890',
                      ),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.alt_route_rounded, size: 16),
                      label: const Text('联动 FlClash 选节点'),
                      onPressed: _openFlClashProxyPicker,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const ValueKey('vowifi-console-cfg-proxy'),
                  controller: _proxyCtrl,
                  decoration: InputDecoration(
                    labelText: 'SOCKS5 代理地址（留空即直连）',
                    hintText: 'socks5://127.0.0.1:7890',
                    border: const OutlineInputBorder(),
                    suffixIcon: _proxyCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () => setState(() => _proxyCtrl.clear()),
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('vowifi-console-cfg-imei'),
                        controller: _imeiCtrl,
                        keyboardType: TextInputType.number,
                        obscureText: _privacyMasked,
                        decoration: InputDecoration(
                          labelText: 'IMEI 覆盖（15 位 Luhn 校验）',
                          hintText: '35xxxxxxxxxxxxx',
                          border: const OutlineInputBorder(),
                          errorText: imeiValid ? null : '须为 15 位且通过 Luhn 校验',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: OutlinedButton.icon(
                        onPressed: () => setState(
                          () => _imeiCtrl.text = VoWifiSettingsStore.generateRandomImei(),
                        ),
                        icon: const Icon(Icons.casino_outlined, size: 18),
                        label: const Text('随机'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey('vowifi-console-cfg-smsc'),
                  controller: _smscCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: 'SMSC 短信中心覆盖（可选）',
                    hintText: '留空自动从卡内 EF_SMSP 读取，如 +447785016005',
                    border: const OutlineInputBorder(),
                    suffixIcon: _smscCtrl.text.isNotEmpty
                        ? IconButton(
                            onPressed: () => setState(() => _smscCtrl.clear()),
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 10),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(top: 6, bottom: 4),
                  title: Text(
                    '高级参数（ePDG 端口 / YAML 策略覆盖，可选）',
                    style: theme.textTheme.labelLarge,
                  ),
                  children: [
                    TextField(
                      key: const ValueKey('vowifi-console-cfg-epdg-port'),
                      controller: _epdgPortCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'ePDG 端口覆盖（留空默认 500）',
                        hintText: '500',
                        border: const OutlineInputBorder(),
                        suffixIcon: _epdgPortCtrl.text.isNotEmpty
                            ? IconButton(
                                onPressed: () =>
                                    setState(() => _epdgPortCtrl.clear()),
                                icon: const Icon(Icons.clear, size: 18),
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('vowifi-console-cfg-yaml'),
                      controller: _yamlOverridesCtrl,
                      minLines: 3,
                      maxLines: 8,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                      decoration: InputDecoration(
                        labelText: 'carrier_overrides YAML（留空自动采用稳定保活策略）',
                        hintText:
                            'carrier_overrides:\n  "234/15":\n    nat_keepalive_seconds: 20\n    ims_transport: tcp',
                        border: const OutlineInputBorder(),
                        suffixIcon: _yamlOverridesCtrl.text.isNotEmpty
                            ? IconButton(
                                onPressed: () =>
                                    setState(() => _yamlOverridesCtrl.clear()),
                                icon: const Icon(Icons.clear, size: 18),
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _savingSettings ? null : _resetSettings,
                        icon: const Icon(Icons.restart_alt_rounded),
                        label: const Text('恢复默认'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        key: const ValueKey('vowifi-console-cfg-save'),
                        onPressed: _savingSettings || !imeiValid
                            ? null
                            : () => _saveSettings(showToast: true),
                        icon: _savingSettings
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.save_rounded),
                        label: const Text('保存配置'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _configRow(ThemeData theme, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniTag(
    ThemeData theme,
    IconData icon,
    String text, {
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullScreenVoWifiLogsPage extends StatelessWidget {
  const _FullScreenVoWifiLogsPage({required this.logStore});

  final VoWifiLogStore logStore;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('VoWiFi 连接日志'),
        actions: [
          IconButton(
            tooltip: '复制全部',
            onPressed: () async {
              final text = logStore.exportText();
              if (text.isEmpty) return;
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已复制全部连接日志')),
                );
              }
            },
            icon: const Icon(Icons.copy_all_rounded),
          ),
          IconButton(
            tooltip: '清空',
            onPressed: logStore.clear,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      backgroundColor: const Color(0xFF0F172A),
      body: ListenableBuilder(
        listenable: logStore,
        builder: (context, _) {
          final entries = logStore.entries;
          if (entries.isEmpty) {
            return Center(
              child: Text(
                '暂无连接日志',
                style: TextStyle(color: Colors.blueGrey.shade300),
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: entries.length,
            itemBuilder: (_, idx) {
              final entry = entries[idx];
              final color = switch (entry.level) {
                VoWifiLogLevel.error => const Color(0xFFF87171),
                VoWifiLogLevel.warn => const Color(0xFFFBBF24),
                VoWifiLogLevel.success => const Color(0xFF4ADE80),
                VoWifiLogLevel.stage => const Color(0xFF38BDF8),
                VoWifiLogLevel.info => const Color(0xFFCBD5E1),
              };
              return Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: SelectableText(
                  entry.formattedLine,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: color,
                    height: 1.4,
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
