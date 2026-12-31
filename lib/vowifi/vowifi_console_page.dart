import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../adapter/ccid/ccid_adapter.dart';
import '../adapter/composite_adapter.dart';
import '../adapter/euicc_adapter.dart';
import '../adapter/omapi/omapi_adapter.dart';
import '../data/carrier_directory.dart';
import '../l10n/app_localizations.dart';
import '../services/card_ledger_service.dart';
import '../services/profile_metadata_service.dart';
import '../services/proxy_linkage_service.dart';
import '../services/remote_gateway_service.dart';
import '../services/sim_pin_service.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../utils/otp.dart';
import '../utils/platform_adapter.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/profiles_screen/ble_scan_dialog.dart';
import '../widgets/sim_pin_dialog.dart';
import '../widgets/styled_header_scaffold.dart';
import 'call_history_page.dart';
import 'call_store.dart';
import 'conversations.dart';
import 'inbox_page.dart';
import 'l10n.dart';
import 'message_store.dart';
import 'session_owner.dart';
import 'settings_store.dart';
import 'vowifi_diagnostics_dialogs.dart';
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

  static final RegExp _digitMaskPattern = RegExp(r'\d');
  static final RegExp _iccidScopePattern = RegExp(r'^\d{18,20}[fF]?$');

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

  List<Reader> _readers = const [];
  Reader? _selectedReader;
  bool _loadingReaders = false;
  bool _preparingStart = false;
  bool _sendingSms = false;
  bool _bypassVpn = true;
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
      _privacyMasked ? value.replaceAll(_digitMaskPattern, '•') : value;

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
    if (_iccidScopePattern.hasMatch(scope)) {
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
    _tabController.addListener(_onTabChanged);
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
    _appSettings.removeListener(_onPrivacyChanged);
    _tabController.removeListener(_onTabChanged);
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

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  double _tabBottomPadding(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final dockPad = widget.embeddedInMainTab && screenWidth < 840
        ? 96.0
        : 24.0;
    return dockPad + MediaQuery.paddingOf(context).bottom;
  }

  Widget _buildPanel(
    PilotThemeTokens tokens, {
    Key? key,
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
    EdgeInsetsGeometry? margin = const EdgeInsets.only(bottom: 12),
    Color? color,
    Color? borderColor,
  }) {
    return Container(
      key: key,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: borderColor ?? tokens.border),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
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
      _bypassVpn = values['bypass_vpn'] != 'false';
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
        'bypass_vpn': _bypassVpn,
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
        _bypassVpn = saved['bypass_vpn'] != 'false';
        _imeiCtrl.text = saved['imei'] ?? '';
        _smscCtrl.text = saved['smsc'] ?? '';
        _yamlOverridesCtrl.text = saved['carrier_overrides_yaml'] ?? '';
      });
      final proxyLabel = (saved['proxy'] ?? '').isEmpty
          ? (_bypassVpn ? '直连免代理 (绕过本机 VPN)' : '直连免代理')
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
        _bypassVpn = true;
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
      final startConfig = <String, dynamic>{
        'epdg': _epdgCtrl.text.trim(),
        if (_epdgPortCtrl.text.trim().isNotEmpty)
          'epdg_port': _epdgPortCtrl.text.trim(),
        'proxy': _proxyCtrl.text.trim(),
        'bypass_vpn': _bypassVpn,
        if (_imeiCtrl.text.trim().isNotEmpty) 'imei': _imeiCtrl.text.trim(),
        'smsc': _smscCtrl.text.trim(),
        if (_yamlOverridesCtrl.text.trim().isNotEmpty)
          'carrier_overrides_yaml': _yamlOverridesCtrl.text.trimRight(),
      };
      for (var attempt = 0; ; attempt++) {
        try {
          await service.start(startConfig);
          break;
        } catch (e) {
          final isBusy = VoWifiService.describeError(e).contains(
            'The SIM reader is busy',
          );
          if (!isBusy || attempt >= 2 || !mounted) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 1400));
          if (!mounted) return;
        }
      }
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

    Animation<double>? routeAnim;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        routeAnim = anim1;
        return StatefulBuilder(
          builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);
          return SimpleDialogContainer(
            title: 'VoWiFi USSD 指令',
            maxWidth: 430,
            headerAction: activeSessionId != null
                ? TextButton(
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
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: tokens.danger,
                    ),
                    child: const Text('结束会话', style: TextStyle(fontSize: 12)),
                  )
                : null,
            isLoading: sending,
            secondaryActionLabel: '关闭',
            onSecondaryAction: () => Navigator.of(ctx).pop(),
            primaryActionLabel: activeSessionId != null ? '回复' : '发送',
            onPrimaryAction:
                sending || service == null || !service.registered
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
                        activeSessionId = (!ended && returnedSid.isNotEmpty)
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
                        errText = localizedVoWifiError(
                          context,
                          VoWifiService.describeError(e),
                        );
                      });
                    } finally {
                      setModal(() => sending = false);
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (service == null || !service.registered)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: tokens.semanticPillDecoration(
                        tokens.warning,
                        radius: tokens.smallRadius + 1,
                      ),
                      child: Text(
                        '提示：需先拉起 Wi-Fi 通话并完成 IMS 注册后才可发送 USSD。',
                        style: TextStyle(
                          color: tokens.warning,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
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
                  const SizedBox(height: 12),
                  PilotLabeledField(
                    label: activeSessionId != null
                        ? '回复 USSD 菜单序号 / 内容'
                        : 'USSD 代码',
                    child: TextField(
                      controller: codeCtrl,
                      enabled: !sending,
                      style: tokens.monoStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: activeSessionId != null
                            ? '例如输入 1'
                            : '*#100#',
                      ),
                    ),
                  ),
                  if (responseText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: SelectableText(
                        responseText!,
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  if (errText != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: tokens.semanticPillDecoration(
                        tokens.danger,
                        radius: tokens.mediumRadius,
                      ),
                      child: SelectableText(
                        errText!,
                        style: TextStyle(
                          color: tokens.danger,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
        );
      },
    );
    if (activeSessionId != null && service != null) {
      unawaited(service.cancelUssd(activeSessionId!));
    }
    disposeControllersAfterModal(routeAnim, [codeCtrl]);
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
        showDragHandle: true,
        backgroundColor: PilotThemeTokens.of(context).surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) {
          final tokens = PilotThemeTokens.of(ctx);
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.65,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                    child: Row(
                      children: [
                        PilotIconBox(
                          icon: Icons.hub_rounded,
                          tone: tokens.primary,
                          size: 36,
                          iconSize: 18,
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '选择 FlClash VoWiFi 节点（策略组：$targetGroup）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                udpNodes.isNotEmpty
                                    ? '已优先筛选支持 UDP（IKEv2 必需）的节点，共 ${udpNodes.length} 个'
                                    : '未检测到带 UDP 标记的节点，展示全部 ${nodes.length} 个节点',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: tokens.borderSubtle),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 7),
                      itemBuilder: (_, idx) {
                        final node = list[idx];
                        final selected = node.name == currentNode;
                        return Material(
                          color: selected
                              ? tokens.surfaceActive
                              : tokens.cockpitSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              tokens.mediumRadius,
                            ),
                            side: BorderSide(
                              color: selected
                                  ? tokens.borderActive
                                  : tokens.borderSubtle,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              tokens.mediumRadius,
                            ),
                            onTap: () => Navigator.of(ctx).pop(node),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    selected
                                        ? Icons.radio_button_checked_rounded
                                        : Icons.radio_button_off_rounded,
                                    size: 18,
                                    color: selected
                                        ? tokens.primary
                                        : tokens.textTertiary,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          node.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: selected
                                                ? FontWeight.w800
                                                : FontWeight.w600,
                                            color: tokens.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          node.type,
                                          style: tokens.tabularStyle(
                                            fontSize: 11.5,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (node.udp) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: tokens.semanticPillDecoration(
                                        tokens.success,
                                        radius: 6,
                                      ),
                                      child: Text(
                                        'UDP',
                                        style: tokens.tabularStyle(
                                          fontSize: 10,
                                          weight: FontWeight.w800,
                                          color: tokens.success,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  if (node.delay != null)
                                    Text(
                                      '${node.delay}ms',
                                      style: tokens.tabularStyle(
                                        fontSize: 12,
                                        weight: FontWeight.w700,
                                        color: node.delay! < 220
                                            ? tokens.success
                                            : tokens.warning,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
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
    if (s.registered) return tokens.success;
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

    final effectiveContext = widget.embeddedInMainTab
        ? context
        : context;
    final scaffold = StyledHeaderScaffold(
      showBackButton: !widget.embeddedInMainTab && Navigator.canPop(effectiveContext),
      compact: widget.embeddedInMainTab,
      titleWidget: Row(
        children: [
          Flexible(
            child: Text(
              'Wi-Fi 通话',
              overflow: TextOverflow.ellipsis,
              style: AppTheme.defaultFont(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: tokens.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: tokens.semanticPillDecoration(statusColor),
            child: Text(
              _statusBadgeLabel(),
              style: tokens.tabularStyle(
                fontSize: 11,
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
      bottom: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: PilotSegmentedBar(
          compact: true,
          selectedIndex: _tabController.index,
          onChanged: _tabController.animateTo,
          items: [
            const PilotSegmentItem(
              key: ValueKey('vowifi-console-tab-connect'),
              label: '连接日志',
              icon: Icons.graphic_eq_rounded,
            ),
            PilotSegmentItem(
              key: const ValueKey('vowifi-console-tab-messages'),
              label: '信息',
              icon: Icons.chat_bubble_outline_rounded,
              badgeText: unreadMsgCount > 0 ? '$unreadMsgCount' : null,
            ),
            const PilotSegmentItem(
              key: ValueKey('vowifi-console-tab-dialer'),
              label: '拨号键盘',
              icon: Icons.dialpad_rounded,
            ),
            const PilotSegmentItem(
              key: ValueKey('vowifi-console-tab-config'),
              label: '配置',
              icon: Icons.tune_rounded,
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
    if (!widget.embeddedInMainTab) return scaffold;
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: scaffold,
    );
  }

  // ===========================================================================
  // TAB 0: CONNECT + LIVE CONNECTION LOGS
  // ===========================================================================
  Widget _buildConnectAndLogsTab(ThemeData theme) {
    final service = _service;
    final active = _activeService != null;
    final busy = _preparingStart || (service?.busy ?? false);
    final rawError = _actionError ?? service?.error;
    final error = (rawError != null && rawError.isNotEmpty)
        ? localizedVoWifiError(context, rawError)
        : null;
    final step = _phaseStep(service);
    final rawOwn = service?.registered == true ? service!.ownPhoneNumber : null;
    final ownCountry = service?.registered == true
        ? service!.ownNumberCountryCode
        : null;
    final epdgHost = (service?.status['epdg']?.toString() ?? '').isNotEmpty
        ? service!.status['epdg'].toString()
        : (_epdgCtrl.text.trim().isNotEmpty ? _epdgCtrl.text.trim() : '自动按 SIM 推导');
    final proxyMode = _proxyCtrl.text.trim().isEmpty
        ? (_bypassVpn && PlatformX.isAndroid ? '直连 (绕过 VPN)' : '直连免代理')
        : _proxyCtrl.text.trim();
    final ikeStage = service?.status['ike_stage']?.toString() ?? '';

    final tokens = PilotThemeTokens.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(14, 12, 14, _tabBottomPadding(context)),
      children: [
        if (service?.inCall == true) _buildActiveCallBanner(theme, service!),

        // 1. Reader selector card
        _buildPanel(
          tokens,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.sim_card_outlined, color: tokens.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '选择 SIM 读卡器 / 卡槽',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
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
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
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
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),

        // 2. Main launch + status pipeline card
        _buildPanel(
          tokens,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.wifi_calling_3,
                    color: active && service?.registered == true
                        ? tokens.success
                        : tokens.primary,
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
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (ikeStage.isNotEmpty && active && !service!.registered)
                          Text(
                            VoWifiLogStore.describeIkeStage(ikeStage),
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.primary,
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
                      color: PilotThemeTokens.of(context).primary,
                      neutral: _proxyCtrl.text.trim().isEmpty,
                    ),
                    _miniTag(
                      theme,
                      Icons.dns_outlined,
                      'ePDG: $epdgHost',
                      color: PilotThemeTokens.of(context).primary,
                      neutral: _epdgCtrl.text.trim().isEmpty,
                    ),
                    if (_effectiveProfileIccid != null)
                      _miniTag(
                        theme,
                        Icons.credit_card_rounded,
                        '当前卡: ${_effectiveCardAlias != null && _effectiveCardAlias!.isNotEmpty ? '$_effectiveCardAlias · ' : ''}${VoWifiLogStore.maskTail(_effectiveProfileIccid!)}',
                        color: PilotThemeTokens.of(context).textSecondary,
                        neutral: true,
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
                    decoration: tokens.semanticPillDecoration(
                      tokens.success,
                      radius: tokens.mediumRadius,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.phone_in_talk, color: tokens.success, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '本机号码 (MSISDN)',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              if (rawOwn != null)
                                Row(
                                  children: [
                                    IsoCountryBadge(
                                      isoCode: ownCountry,
                                      mcc: service?.status['mcc']?.toString(),
                                      mnc: service?.status['mnc']?.toString(),
                                      compact: true,
                                    ),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        _privacyMasked ||
                                                _appSettings
                                                        .nicknameRedactionMode ==
                                                    NicknameRedactionMode
                                                        .redactPhoneNumbers
                                            ? _maskPhone(rawOwn)
                                            : rawOwn,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: tokens.tabularStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              else
                                Text(
                                  '运营商未通过 IMS 下发本机号（仍可正常收发短信与拨打）',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textSecondary,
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
                      backgroundColor:
                          active ? tokens.dangerSolid : tokens.primarySolid,
                      foregroundColor: tokens.switchThumbOn,
                    ),
                    onPressed: (busy && !active)
                        ? null
                        : (active ? _stopVoWifi : _startVoWifi),
                    icon: busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: tokens.switchThumbOn,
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
                      key: const ValueKey('vowifi-console-preflight-chip'),
                      avatar: const Icon(Icons.radar_rounded, size: 16),
                      label: const Text('链路体检'),
                      onPressed: () => VoWifiDiagnosticsDialogs.showPreflightDialog(
                        context,
                        adapter: _adapter,
                        reader: _selectedReader,
                        sessionActive: active,
                        customEpdg: _epdgCtrl.text.trim(),
                        proxy: _proxyCtrl.text.trim(),
                        bypassVpn: _bypassVpn,
                        fallbackIccid: _effectiveProfileIccid,
                        logStore: _logStore,
                      ),
                    ),
                    if (!active && _selectedReader != null)
                      ActionChip(
                        key: const ValueKey('vowifi-console-ts43-chip'),
                        avatar: const Icon(
                          Icons.verified_user_outlined,
                          size: 16,
                        ),
                        label: const Text('美卡 E911 开通'),
                        onPressed: () =>
                            VoWifiDiagnosticsDialogs.showTs43E911Dialog(
                              context,
                              adapter: _adapter,
                              reader: _selectedReader,
                              sessionActive: active,
                              imei: _imeiCtrl.text.trim(),
                              fallbackIccid: _effectiveProfileIccid,
                              logStore: _logStore,
                            ),
                      ),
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
                    padding: const EdgeInsets.all(12),
                    decoration: tokens.semanticPillDecoration(
                      tokens.danger,
                      radius: tokens.mediumRadius,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: tokens.danger,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '连接异常',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.danger,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          error,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: tokens.textPrimary,
                          ),
                        ),
                        if (_proxyCtrl.text.trim().isEmpty &&
                            (rawError ?? '').toLowerCase().contains(
                              'timed out',
                            ) &&
                            (rawError ?? '').toLowerCase().contains('ike')) ...[
                          const SizedBox(height: 6),
                          Text(
                            '提示：若手机开启了 Clash / VPN 的 Fake-IP 全局 TUN，会导致直连 ePDG 解析到虚拟 IP 超时；请将 SimPilot 加入代理分流绕过（VOXI / Three UK 直连），或在「配置」页填入本地 SOCKS5 代理。',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: tokens.textSecondary,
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

        // 3. Live Connection Logs Terminal Card
        RepaintBoundary(
          child: _VoWifiLiveLogPanel(
            logStore: _logStore,
            onOpenFullScreen: _openFullScreenLogs,
            onCopyText: _copyText,
          ),
        ),
      ],
    );
  }

  Widget _buildStageStepper(ThemeData theme, int currentStep, {required bool hasError}) {
    final tokens = PilotThemeTokens.of(context);
    const stages = [
      ('1. ', '读卡'),
      ('2. ', 'IKEv2'),
      ('3. ', 'IMS'),
      ('4. ', '就绪'),
    ];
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
                        ? tokens.success
                        : (i + 1) == currentStep
                        ? (hasError ? tokens.danger : tokens.primary)
                        : tokens.cockpitSurface,
                  ),
                ),
                const SizedBox(height: 5),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Builder(
                    builder: (_) {
                      final fg = (i + 1) < currentStep ||
                              (currentStep == 4 && !hasError)
                          ? tokens.success
                          : (i + 1) == currentStep
                          ? (hasError ? tokens.danger : tokens.primary)
                          : tokens.textSecondary;
                      final weight = (i + 1) <= currentStep
                          ? FontWeight.w700
                          : FontWeight.w600;
                      return Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: stages[i].$1,
                              style: tokens.tabularStyle(
                                fontSize: 11.5,
                                fontWeight: weight,
                                color: fg,
                              ),
                            ),
                            TextSpan(
                              text: stages[i].$2,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: weight,
                                color: fg,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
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
    final tokens = PilotThemeTokens.of(context);
    final call = service.call;
    final state = call['state']?.toString() ?? '';
    final stateZh = switch (state) {
      'incoming' || 'ringing' => '振铃中',
      'active' || 'connected' => '通话中',
      'early' => '回铃中',
      'connecting' => '呼叫建立中',
      _ => state,
    };
    final peer = call['peer']?.toString() ?? '未知号码';
    final incoming =
        call['direction'] == 'incoming' &&
        const {'incoming', 'ringing'}.contains(state);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: tokens.semanticPillDecoration(
        tokens.success,
        radius: tokens.cardRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.phone_in_talk_rounded,
                tone: tokens.success,
                size: 38,
                iconSize: 19,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _maskPhone(peer),
                      style: tokens.tabularStyle(
                        fontSize: 16,
                        weight: FontWeight.w800,
                        color: tokens.textPrimary,
                      ),
                    ),
                    Text(
                      incoming
                          ? 'VoWiFi 来电中 · $stateZh'
                          : 'VoWiFi 通话中 · $stateZh',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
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
                    backgroundColor: tokens.successSolid,
                    foregroundColor: tokens.switchThumbOn,
                  ),
                  onPressed: () => _runCallCommand('answer'),
                  icon: const Icon(Icons.call_rounded),
                  label: const Text('接听'),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.dangerSolid,
                    foregroundColor: tokens.switchThumbOn,
                  ),
                  onPressed: () => _runCallCommand('reject'),
                  icon: const Icon(Icons.call_end_rounded),
                  label: const Text('拒接'),
                ),
              ] else ...[
                OutlinedButton.icon(
                  onPressed: () =>
                      _runCallCommand('mute', {'enabled': !_muted}),
                  icon: Icon(_muted ? Icons.mic_off_rounded : Icons.mic_rounded),
                  label: Text(_muted ? '取消静音' : '静音'),
                ),
                OutlinedButton.icon(
                  onPressed: () =>
                      _runCallCommand('speaker', {'enabled': !_speaker}),
                  icon: Icon(
                    _speaker ? Icons.volume_up_rounded : Icons.hearing_rounded,
                  ),
                  label: Text(_speaker ? '听筒' : '免提'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _tabController.animateTo(2),
                  icon: const Icon(Icons.dialpad_rounded),
                  label: const Text('DTMF'),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.dangerSolid,
                    foregroundColor: tokens.switchThumbOn,
                  ),
                  onPressed: () => _runCallCommand('hangup'),
                  icon: const Icon(Icons.call_end_rounded),
                  label: const Text('挂断'),
                ),
              ],
            ],
          ),
        ],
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

    final tokens = PilotThemeTokens.of(context);
    return RefreshIndicator(
      onRefresh: _loadMessages,
      child: ListView(
        padding: EdgeInsets.fromLTRB(14, 12, 14, _tabBottomPadding(context)),
        children: [
          // Composer card
          _buildPanel(
            tokens,
            key: const ValueKey('vowifi-console-sms-composer'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.edit_note_rounded, color: tokens.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '发送 VoWiFi 短信',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (service?.messagingReady == true)
                      _miniTag(theme, Icons.check_circle, '可发送', color: tokens.success)
                    else
                      TextButton(
                        onPressed: () => _tabController.animateTo(0),
                        child: const Text('去拉起连接'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                PilotLabeledField(
                  label: '对方号码',
                  child: TextField(
                    key: const ValueKey('vowifi-console-sms-peer'),
                    controller: _smsPeerCtrl,
                    keyboardType: TextInputType.phone,
                    style: tokens.tabularStyle(
                      fontSize: 13.5,
                      color: tokens.textPrimary,
                    ),
                    decoration: const InputDecoration(
                      hintText: '含国家码，如 +447xxxxxxxxx 或 150',
                      isDense: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: PilotLabeledField(
                        label: '短信内容',
                        child: TextField(
                          key: const ValueKey('vowifi-console-sms-body'),
                          controller: _smsBodyCtrl,
                          minLines: 1,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            hintText: '输入短信内容…',
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: '发送短信',
                      style: IconButton.styleFrom(
                        backgroundColor: tokens.primarySolid,
                        foregroundColor: tokens.switchThumbOn,
                        minimumSize: const Size(48, 46),
                      ),
                      onPressed: canSend &&
                              _smsPeerCtrl.text.trim().isNotEmpty &&
                              _smsBodyCtrl.text.trim().isNotEmpty
                          ? _sendSms
                          : null,
                      icon: _sendingSms
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.switchThumbOn,
                              ),
                            )
                          : const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Filter & Search bar
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    controller: _smsSearchCtrl,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search, size: 19),
                      hintText: '搜索号码或短信内容',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      suffixIcon: _smsSearchCtrl.text.isNotEmpty
                          ? IconButton(
                              tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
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
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 40,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 0,
                    ),
                  ),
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
                  icon: const Icon(Icons.inbox_outlined, size: 17),
                  label: const Text('管理'),
                ),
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
            const Column(
              children: [
                PilotSkeletonCard(lines: 2),
                PilotSkeletonCard(lines: 2),
              ],
            )
          else if (conversations.isEmpty)
            PilotEmptyState(
              icon: Icons.sms_outlined,
              tone: tokens.primary,
              title: '暂无 VoWiFi 短信记录',
              subtitle: '拉起 Wi-Fi 通话后，收到的海外验证码与发送记录都会自动保存在本机并支持离线查阅。',
            )
          else
            _buildPanel(
              tokens,
              margin: EdgeInsets.zero,
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < conversations.length; i++) ...[
                    _buildConversationTile(theme, conversations[i]),
                    if (i < conversations.length - 1)
                      Divider(height: 1, color: tokens.borderSubtle),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildConversationTile(ThemeData theme, VoWifiConversation group) {
    final tokens = PilotThemeTokens.of(context);
    final latest = group.messages.first;
    final outgoing = latest['direction'] == 'outgoing';
    final content = latest['content']?.toString() ?? '';
    final at = DateTime.tryParse(latest['at']?.toString() ?? '')?.toLocal();
    final timeStr = at == null
        ? ''
        : '${at.month}/${at.day} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final otp = _extractOtp(content);

    return ListTile(
      leading: PilotIconBox(
        icon: outgoing
            ? Icons.call_made_rounded
            : Icons.mark_chat_unread_outlined,
        tone: outgoing ? tokens.secondary : tokens.primary,
        size: 38,
        iconSize: 18,
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              _maskPhone(group.peer),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.tabularStyle(
                fontSize: 14,
                weight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
          ),
          Text(
            timeStr,
            style: tokens.tabularStyle(
              fontSize: 11.5,
              color: tokens.textTertiary,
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
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
          if (otp != null && !_privacyMasked) ...[
            const SizedBox(height: 6),
            SplitKeycapOtpCabin(otp: otp),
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
      showDragHandle: true,
      backgroundColor: PilotThemeTokens.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final tokens = PilotThemeTokens.of(ctx);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.72,
            child: Column(
              children: [
                ListTile(
                  title: Text(
                    _maskPhone(group.peer),
                    style: tokens.tabularStyle(
                      fontSize: 15,
                      weight: FontWeight.w800,
                      color: tokens.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    '共 ${group.messages.length} 条 · 线路 ${_lineDisplayLabel(group.lineKey)}',
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
                  trailing: FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      _smsPeerCtrl.text = group.peer;
                      setState(() {});
                    },
                    icon: const Icon(Icons.reply_rounded, size: 17),
                    label: const Text('回复'),
                  ),
                ),
                Divider(height: 1, color: tokens.borderSubtle),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(14),
                    itemCount: ordered.length,
                    itemBuilder: (_, idx) {
                      final msg = ordered[idx];
                      final outgoing = msg['direction'] == 'outgoing';
                      final text = msg['content']?.toString() ?? '';
                      final otp = _extractOtp(text);
                      final rawState = msg['state']?.toString() ?? '';
                      final stateZh = switch (rawState) {
                        'received' => '已接收',
                        'submitted' => '已提交',
                        'submitting' => '发送中',
                        'failed' => '发送失败',
                        _ => rawState,
                      };
                      return Align(
                        alignment: outgoing
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          constraints: const BoxConstraints(maxWidth: 320),
                          decoration: BoxDecoration(
                            color: outgoing
                                ? tokens.surfaceActive
                                : tokens.cockpitSurface,
                            borderRadius: BorderRadius.circular(
                              tokens.mediumRadius,
                            ),
                            border: Border.all(
                              color: outgoing
                                  ? tokens.borderActive
                                  : tokens.borderSubtle,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SelectableText(
                                _maskPrivateText(text, '消息内容已隐藏'),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.45,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '$stateZh · ${(msg['at']?.toString() ?? '').replaceFirst('T', ' ').split('.').first}',
                                    style: tokens.tabularStyle(
                                      fontSize: 11,
                                      color: tokens.textTertiary,
                                    ),
                                  ),
                                  if (otp != null && !_privacyMasked)
                                    InkWell(
                                      onTap: () {
                                        final clean = stripOtpPrefix(otp);
                                        unawaited(
                                          _copyText(clean, '已复制验证码 $clean'),
                                        );
                                      },
                                      child: Text(
                                        '[复制 ${stripOtpPrefix(otp)}]',
                                        style: tokens.tabularStyle(
                                          fontSize: 11,
                                          weight: FontWeight.w800,
                                          color: tokens.primary,
                                        ),
                                      ),
                                    ),
                                  if (text.isNotEmpty && !_privacyMasked)
                                    InkWell(
                                      onTap: () => _copyText(text, '已复制短信全文'),
                                      child: Text(
                                        '[复制全文]',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: tokens.primary,
                                        ),
                                      ),
                                    ),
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
        );
      },
    );
  }

  static String? _extractOtp(String text) => extractOtpCode(text);

  // ===========================================================================
  // TAB 2: FULL 12-KEY DIALER KEYPAD + CALL HISTORY + USSD
  // ===========================================================================
  Widget _buildDialerTab(ThemeData theme) {
    final tokens = PilotThemeTokens.of(context);
    final service = _service;
    final inCall = service?.inCall == true;
    final callReady = service?.callReady == true && !(service?.busy ?? false);

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, _tabBottomPadding(context)),
      children: [
        if (inCall)
          _buildActiveCallBanner(theme, service!)
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: tokens.semanticPillDecoration(
              callReady ? tokens.success : tokens.primary,
              radius: tokens.mediumRadius,
            ),
            child: Row(
              children: [
                Icon(
                  callReady ? Icons.check_circle_outline : Icons.info_outline,
                  size: 18,
                  color: callReady ? tokens.success : tokens.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    callReady
                        ? 'VoWiFi 语音通话已就绪，可直接拨号或发送 USSD'
                        : '未连接 Wi-Fi 通话：可先输入号码，点击「去连接」拉起后拨打',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textPrimary,
                    ),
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
        _buildPanel(
          tokens,
          margin: EdgeInsets.only(bottom: widget.embeddedInMainTab ? 10 : 14),
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: widget.embeddedInMainTab ? 6 : 10,
          ),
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
                  style: tokens.tabularStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    hintText: inCall ? '点击按键发送 DTMF' : '输入号码或 USSD',
                    hintStyle: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: tokens.textTertiary,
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
                  icon: const Icon(Icons.backspace_rounded),
                ),
              ),
            ],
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
                    padding: EdgeInsets.only(
                      bottom: widget.embeddedInMainTab ? 8 : 12,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final key in row)
                          _buildDialKey(theme, key.$1, key.$2, inCall),
                      ],
                    ),
                  ),
                SizedBox(height: widget.embeddedInMainTab ? 2 : 6),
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
                        Text(
                          '通话记录',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    // Green Dial button
                    Column(
                      children: [
                        IconButton.filled(
                          key: const ValueKey('vowifi-console-dial-btn'),
                          tooltip: '发起 VoWiFi 呼叫',
                          style: IconButton.styleFrom(
                            backgroundColor:
                                callReady && _dialNumber.trim().isNotEmpty
                                ? tokens.successSolid
                                : tokens.successSolid.withValues(alpha: 0.45),
                            foregroundColor: tokens.switchThumbOn,
                            minimumSize: Size(
                              widget.embeddedInMainTab ? 62 : 68,
                              widget.embeddedInMainTab ? 62 : 68,
                            ),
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
                        Text(
                          '拨打',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.textSecondary,
                          ),
                        ),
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
                        Text(
                          'USSD',
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textSecondary,
                          ),
                        ),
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
        _buildPanel(
          tokens,
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.phone_callback_outlined, size: 18, color: tokens.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '最近通话 (${_allCalls.length})',
                      style: tokens.tabularStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  TextButton(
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
                    child: const Text('查看全部'),
                  ),
                ],
              ),
              if (_callsLoading)
                const PilotSkeletonCard(
                  lines: 2,
                  margin: EdgeInsets.only(top: 8),
                )
              else if (_allCalls.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '暂无 VoWiFi 通话记录，呼入或拨出后将自动记录。',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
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
                          ? tokens.danger
                          : tokens.primary,
                    ),
                    title: Text(
                      _maskPhone(row['peer']?.toString() ?? ''),
                      style: tokens.tabularStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      '${switch (row['outcome']?.toString() ?? '') {
                        'completed' => '已接通',
                        'connected' => '通话中',
                        'missed' => '未接来电',
                        'declined' => '已拒接',
                        'unanswered' => '无人接听',
                        'failed' => '呼叫失败',
                        'interrupted' => '意外中断',
                        final other => other,
                      }} · ${row['duration_seconds'] ?? 0}s',
                      style: tokens.tabularStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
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
      ],
    );
  }

  Widget _buildDialKey(ThemeData theme, String digit, String letters, bool inCall) {
    final tokens = PilotThemeTokens.of(context);
    return Material(
      color: tokens.surfaceElevated,
      shape: CircleBorder(side: BorderSide(color: tokens.borderSubtle)),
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
          width: widget.embeddedInMainTab ? 62 : 72,
          height: widget.embeddedInMainTab ? 62 : 72,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    digit,
                    style: tokens.tabularStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  if (letters.isNotEmpty)
                    Text(
                      letters,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: tokens.textSecondary,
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
          ? (_bypassVpn && PlatformX.isAndroid
                ? '直连免代理 (绕过本机 VPN 直连物理网卡)'
                : '直连免代理 (Direct UDP)')
          : _proxyCtrl.text.trim(),
      'imei': imeiText.isEmpty
          ? '自动生成'
          : (_privacyMasked ? '***************' : imeiText),
      'smsc': _smscCtrl.text.trim().isEmpty
          ? '自动读取卡内 EF_PSISMSC / EF_SMSP'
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

    final tokens = PilotThemeTokens.of(context);
    return ListView(
      key: const ValueKey('vowifi-console-config-view'),
      padding: EdgeInsets.fromLTRB(14, 12, 14, _tabBottomPadding(context)),
      children: [
        if (_settingsLoading) const LinearProgressIndicator(),

        // 1. Read-only effective config viewer card
        _buildPanel(
          tokens,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.visibility_outlined, color: tokens.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '当前生效配置查看',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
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
              Divider(height: 16, color: tokens.borderSubtle),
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

        if (PlatformX.isAndroid && (!_micGranted || !_notifGranted))
          _buildPanel(
            tokens,
            color: tokens.warning.withValues(alpha: tokens.isDark ? 0.12 : 0.08),
            borderColor: tokens.warning.withValues(alpha: 0.4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Android 语音与来电通知权限检查',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'VoWiFi 语音通话需要麦克风权限，后台收短信与锁屏来电响铃需要通知权限。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textSecondary,
                  ),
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

        if (active)
          _buildPanel(
            tokens,
            color: tokens.primary.withValues(alpha: tokens.isDark ? 0.12 : 0.07),
            borderColor: tokens.primary.withValues(alpha: 0.35),
            padding: const EdgeInsets.all(12),
            child: Text(
              '当前 Wi-Fi 通话会话运行中：你仍可先修改并保存配置，断开并重新拉起连接后新参数会立即生效。',
              style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
            ),
          ),

        // 2. Carrier quick presets card
        _buildPanel(
          tokens,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '常用海外运营商一键预设',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '点选可快速切换对应网络模式。内置已包含 1,300+ 运营商官方模板（含 Three UK 证书校验、多节点回退与重定向），推荐保持 ePDG 留空自动匹配。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: tokens.textSecondary,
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

        // 3. Editable configuration form (Business-Proportional Titanium Grid)
        _buildPanel(
          tokens,
          margin: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '修改连接参数',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              PilotAdaptiveRow(
                minWidth: 340,
                flexes: const [72, 28],
                children: [
                  PilotLabeledField(
                    label: 'ePDG 服务器覆盖（可选）',
                    child: TextField(
                      key: const ValueKey('vowifi-console-cfg-epdg'),
                      controller: _epdgCtrl,
                      decoration: InputDecoration(
                        hintText: '留空自动按 MCC/MNC 推导',
                        suffixIcon: _epdgCtrl.text.isNotEmpty
                            ? IconButton(
                                tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                                onPressed: () =>
                                    setState(() => _epdgCtrl.clear()),
                                icon: const Icon(Icons.clear_rounded, size: 18),
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  PilotLabeledField(
                    label: 'ePDG 端口',
                    child: TextField(
                      key: const ValueKey('vowifi-console-cfg-epdg-port'),
                      controller: _epdgPortCtrl,
                      keyboardType: TextInputType.number,
                      style: tokens.tabularStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: '500',
                        suffixIcon: _epdgPortCtrl.text.isNotEmpty
                            ? IconButton(
                                tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                                onPressed: () =>
                                    setState(() => _epdgPortCtrl.clear()),
                                icon: const Icon(Icons.clear_rounded, size: 16),
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '直连 / 代理双模（IKEv2 UDP）',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textSecondary,
                ),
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
              PilotLabeledField(
                label: 'SOCKS5 代理地址（留空即直连）',
                child: TextField(
                  key: const ValueKey('vowifi-console-cfg-proxy'),
                  controller: _proxyCtrl,
                  decoration: InputDecoration(
                    hintText: 'socks5://127.0.0.1:7890',
                    suffixIcon: _proxyCtrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                            onPressed: () => setState(() => _proxyCtrl.clear()),
                            icon: const Icon(Icons.clear, size: 18),
                          )
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (PlatformX.isAndroid) ...[
                const SizedBox(height: 10),
                VoWifiBypassVpnTile(
                  value: _bypassVpn,
                  hasExplicitProxy: _proxyCtrl.text.trim().isNotEmpty,
                  enabled: !_savingSettings,
                  onChanged: (next) => setState(() => _bypassVpn = next),
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.radar_rounded, size: 16),
                    label: const Text('3 秒链路与鉴权体检'),
                    onPressed: () => VoWifiDiagnosticsDialogs.showPreflightDialog(
                      context,
                      adapter: _adapter,
                      reader: _selectedReader,
                      sessionActive: active,
                      customEpdg: _epdgCtrl.text.trim(),
                      proxy: _proxyCtrl.text.trim(),
                      bypassVpn: _bypassVpn,
                      fallbackIccid: _effectiveProfileIccid,
                      logStore: _logStore,
                    ),
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.verified_user_outlined, size: 16),
                    label: const Text('美卡 TS.43 / E911 登记'),
                    onPressed: () => VoWifiDiagnosticsDialogs.showTs43E911Dialog(
                      context,
                      adapter: _adapter,
                      reader: _selectedReader,
                      sessionActive: active,
                      imei: _imeiCtrl.text.trim(),
                      fallbackIccid: _effectiveProfileIccid,
                      logStore: _logStore,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, imeiBox) {
                  final imeiField = PilotLabeledField(
                    label: 'IMEI 覆盖（15 位 Luhn 校验）',
                    child: TextField(
                      key: const ValueKey('vowifi-console-cfg-imei'),
                      controller: _imeiCtrl,
                      keyboardType: TextInputType.number,
                      obscureText: _privacyMasked,
                      style: tokens.tabularStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: '35xxxxxxxxxxxxx',
                        errorText: imeiValid ? null : '须为 15 位且通过 Luhn 校验',
                        suffixIcon: IconButton(
                          tooltip: '随机生成 IMEI',
                          onPressed: () => setState(
                            () => _imeiCtrl.text =
                                VoWifiSettingsStore.generateRandomImei(),
                          ),
                          icon: const Icon(Icons.casino_outlined, size: 18),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  );
                  final smscField = PilotLabeledField(
                    label: 'SMSC 短信中心（可选，留空读卡内 EF_SMSP）',
                    child: TextField(
                      key: const ValueKey('vowifi-console-cfg-smsc'),
                      controller: _smscCtrl,
                      keyboardType: TextInputType.phone,
                      style: tokens.tabularStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: '如 +447785016005',
                        suffixIcon: _smscCtrl.text.isNotEmpty
                            ? IconButton(
                                tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                                onPressed: () =>
                                    setState(() => _smscCtrl.clear()),
                                icon: const Icon(Icons.clear, size: 16),
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  );
                  if (imeiBox.maxWidth < 520) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        imeiField,
                        const SizedBox(height: 12),
                        smscField,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 54, child: imeiField),
                      const SizedBox(width: 10),
                      Expanded(flex: 46, child: smscField),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              PilotCollapsibleSection(
                flat: true,
                title: '高级策略覆盖（YAML，可选）',
                children: [
                  PilotLabeledField(
                    label: 'carrier_overrides YAML（留空自动采用稳定保活策略）',
                    child: TextField(
                      key: const ValueKey('vowifi-console-cfg-yaml'),
                      controller: _yamlOverridesCtrl,
                      minLines: 3,
                      maxLines: 8,
                      style: tokens.monoStyle(fontSize: 12),
                      decoration: InputDecoration(
                        hintText:
                            'carrier_overrides:\n  "234/15":\n    nat_keepalive_seconds: 20\n    ims_transport: tcp',
                        suffixIcon: _yamlOverridesCtrl.text.isNotEmpty
                            ? IconButton(
                                tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                                onPressed: () => setState(
                                  () => _yamlOverridesCtrl.clear(),
                                ),
                                icon: const Icon(Icons.clear, size: 18),
                              )
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              PilotAdaptiveRow(
                minWidth: 285,
                spacing: 10,
                runSpacing: 8,
                flexes: const [44, 56],
                children: [
                  SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: _savingSettings ? null : _resetSettings,
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text(
                        '恢复默认',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 46,
                    child: FilledButton.icon(
                      key: const ValueKey('vowifi-console-cfg-save'),
                      onPressed: _savingSettings || !imeiValid
                          ? null
                          : () => _saveSettings(showToast: true),
                      icon: _savingSettings
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.switchThumbOn,
                              ),
                            )
                          : const Icon(Icons.save_rounded, size: 18),
                      label: const Text(
                        '保存配置',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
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
            width: 112,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: PilotThemeTokens.of(context).textSecondary,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: PilotThemeTokens.of(context).tabularStyle(
                fontSize: 12.5,
                weight: FontWeight.w700,
                color: PilotThemeTokens.of(context).textPrimary,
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
    bool neutral = false,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final effectiveColor = neutral ? tokens.textSecondary : color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: neutral
          ? tokens.neutralPillDecoration(radius: 6)
          : tokens.semanticPillDecoration(color, radius: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: effectiveColor),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: effectiveColor,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VoWifiLiveLogPanel extends StatefulWidget {
  const _VoWifiLiveLogPanel({
    required this.logStore,
    required this.onOpenFullScreen,
    required this.onCopyText,
  });

  final VoWifiLogStore logStore;
  final VoidCallback onOpenFullScreen;
  final Future<void> Function(String text, String toastMessage) onCopyText;

  @override
  State<_VoWifiLiveLogPanel> createState() => _VoWifiLiveLogPanelState();
}

class _VoWifiLiveLogPanelState extends State<_VoWifiLiveLogPanel> {
  static const Duration _coalesceInterval = Duration(milliseconds: 140);

  final ScrollController _scrollCtrl = ScrollController();
  Timer? _flushTimer;
  String _logFilter = 'all';

  @override
  void initState() {
    super.initState();
    widget.logStore.addListener(_onLogStoreChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToEnd());
  }

  @override
  void didUpdateWidget(covariant _VoWifiLiveLogPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.logStore != widget.logStore) {
      oldWidget.logStore.removeListener(_onLogStoreChanged);
      widget.logStore.addListener(_onLogStoreChanged);
    }
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    widget.logStore.removeListener(_onLogStoreChanged);
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onLogStoreChanged() {
    if (!mounted) return;
    if (widget.logStore.entries.isEmpty) {
      _flushTimer?.cancel();
      _flushTimer = null;
      setState(() {});
      return;
    }
    _flushTimer ??= Timer(_coalesceInterval, _flush);
  }

  void _flush() {
    _flushTimer = null;
    if (!mounted) return;
    final shouldFollow =
        !_scrollCtrl.hasClients ||
        (_scrollCtrl.position.pixels >=
            _scrollCtrl.position.maxScrollExtent - 24.0);
    setState(() {});
    if (shouldFollow) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToEnd());
    }
  }

  void _jumpToEnd() {
    if (!mounted || !_scrollCtrl.hasClients) return;
    _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final allEntries = widget.logStore.entries;
    final filteredLogs = _logFilter == 'all'
        ? allEntries
        : allEntries
              .where((e) {
                if (_logFilter == 'error') {
                  return e.level == VoWifiLogLevel.error ||
                      e.level == VoWifiLogLevel.warn;
                }
                return e.level != VoWifiLogLevel.info;
              })
              .toList(growable: false);

    return Container(
      key: const ValueKey('vowifi-console-logs-card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PilotIconBox(
                  icon: Icons.terminal_rounded,
                  tone: tokens.cyan,
                  size: 32,
                  iconSize: 16,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '实时连接日志 (${allEntries.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.tabularStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '全屏查看日志',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: const EdgeInsets.all(6),
                  onPressed: widget.onOpenFullScreen,
                  icon: const Icon(Icons.open_in_full_rounded, size: 17),
                ),
                IconButton(
                  tooltip: '复制全部日志',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: const EdgeInsets.all(6),
                  onPressed: allEntries.isEmpty
                      ? null
                      : () => widget.onCopyText(
                          widget.logStore.exportText(),
                          '已复制 ${allEntries.length} 条连接日志',
                        ),
                  icon: const Icon(Icons.copy_all_rounded, size: 17),
                ),
                IconButton(
                  tooltip: '清空日志',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: const EdgeInsets.all(6),
                  onPressed: allEntries.isEmpty ? null : widget.logStore.clear,
                  icon: const Icon(Icons.delete_sweep_outlined, size: 17),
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
                    onSelected: (_) {
                      setState(() => _logFilter = item.$1);
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => _jumpToEnd(),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              constraints: BoxConstraints(
                minHeight: filteredLogs.isEmpty ? 104 : 120,
                maxHeight: 250,
              ),
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(color: tokens.border),
              ),
              child: filteredLogs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          '点击上方「拉起 Wi-Fi 通话」后，这里将实时输出\nSIM / OMAPI / APDU / IKEv2 / EAP-AKA / IPsec / IMS SIP 全链路日志。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.45,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    )
                  : SelectionArea(
                      child: ListView.builder(
                        controller: _scrollCtrl,
                        shrinkWrap: true,
                        itemCount: filteredLogs.length,
                        itemBuilder: (_, idx) {
                          final entry = filteredLogs[idx];
                          final color = switch (entry.level) {
                            VoWifiLogLevel.error => tokens.danger,
                            VoWifiLogLevel.warn => tokens.warning,
                            VoWifiLogLevel.success => tokens.success,
                            VoWifiLogLevel.stage => tokens.primary,
                            VoWifiLogLevel.info => tokens.textPrimary,
                          };
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text.rich(
                              TextSpan(
                                style: tokens.monoStyle(fontSize: 11.5),
                                children: [
                                  TextSpan(
                                    text: '${entry.formattedTime} ',
                                    style: TextStyle(
                                      color: tokens.textTertiary,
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
            ),
          ],
        ),
      ),
    );
  }
}

class _FullScreenVoWifiLogsPage extends StatefulWidget {
  const _FullScreenVoWifiLogsPage({required this.logStore});

  final VoWifiLogStore logStore;

  @override
  State<_FullScreenVoWifiLogsPage> createState() =>
      _FullScreenVoWifiLogsPageState();
}

class _FullScreenVoWifiLogsPageState extends State<_FullScreenVoWifiLogsPage> {
  Timer? _flushTimer;

  @override
  void initState() {
    super.initState();
    widget.logStore.addListener(_onChanged);
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    widget.logStore.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    if (widget.logStore.entries.isEmpty) {
      _flushTimer?.cancel();
      _flushTimer = null;
      setState(() {});
      return;
    }
    _flushTimer ??= Timer(const Duration(milliseconds: 140), () {
      _flushTimer = null;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final entries = widget.logStore.entries;
    return StyledHeaderScaffold(
      title: 'VoWiFi 连接日志',
      actions: [
        IconButton(
          tooltip: '复制全部',
          onPressed: () async {
            final text = widget.logStore.exportText();
            if (text.isEmpty) return;
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('已复制全部连接日志')));
            }
          },
          icon: Icon(Icons.copy_all_rounded, color: tokens.textSecondary),
        ),
        IconButton(
          tooltip: '清空',
          onPressed: widget.logStore.clear,
          icon: Icon(Icons.delete_sweep_outlined, color: tokens.textSecondary),
        ),
      ],
      body: entries.isEmpty
          ? Center(
              child: Text(
                '暂无连接日志',
                style: TextStyle(color: tokens.textSecondary),
              ),
            )
          : SelectionArea(
              child: ListView.builder(
                padding: const EdgeInsets.all(14),
                itemCount: entries.length,
                itemBuilder: (_, idx) {
                  final entry = entries[idx];
                  final color = switch (entry.level) {
                    VoWifiLogLevel.error => tokens.danger,
                    VoWifiLogLevel.warn => tokens.warning,
                    VoWifiLogLevel.success => tokens.success,
                    VoWifiLogLevel.stage => tokens.primary,
                    VoWifiLogLevel.info => tokens.textPrimary,
                  };
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      entry.formattedLine,
                      style: tokens.monoStyle(fontSize: 12, color: color),
                    ),
                  );
                },
              ),
            ),
    );
  }
}
