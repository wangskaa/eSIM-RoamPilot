import 'l10n.dart';
import 'dart:async';
import 'apple_dialer.dart';
import 'apple_active_call.dart';
import 'glass_surface.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adapter/euicc_adapter.dart';
import '../adapter/ccid/ccid_adapter.dart';
import 'vowifi_service.dart';
import 'vowifi_diagnostics_dialogs.dart';
import 'session_owner.dart';
import 'settings_store.dart';
import 'inbox_page.dart';
import 'call_history_page.dart';
import 'privacy_redaction.dart';
import '../utils/platform_adapter.dart';
import '../settings/app_settings.dart';
import '../services/sim_pin_service.dart';
import '../services/card_ledger_service.dart';
import '../services/remote_gateway_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/sim_pin_dialog.dart';
import '../widgets/styled_header_scaffold.dart';
import '../services/proxy_linkage_service.dart';
import '../services/proxy_mapping_resolver.dart';

class VoWifiPage extends StatefulWidget {
  const VoWifiPage({
    super.key,
    required this.adapter,
    required this.reader,
    this.profileIccid,
    this.service,
    this.initialSection = 0,
    this.initialPeer,
    this.initialMessage,
    this.communicationOnly = false,
    this.connectionOnly = false,
  });

  final Adapter adapter;
  final Reader reader;
  final String? profileIccid;
  final VoWifiService? service;
  final int initialSection;
  final String? initialPeer;
  final String? initialMessage;
  final bool communicationOnly;
  final bool connectionOnly;

  @override
  State<VoWifiPage> createState() => _VoWifiPageState();
}

class _VoWifiPageState extends State<VoWifiPage> with WidgetsBindingObserver {
  late final VoWifiService _service;
  late final bool _pollStatusInPage;
  final _epdg = TextEditingController();
  final _proxy = TextEditingController();
  final _imei = TextEditingController();
  final _smsc = TextEditingController();
  final _peer = TextEditingController();
  final _message = TextEditingController();
  final _peerFocus = FocusNode();
  final _contentScroll = ScrollController();
  final _keypadKey = GlobalKey();
  bool _inCallKeypadExpanded = false;
  bool _sending = false;
  bool _bypassVpn = true;
  bool _preparingStart = false;
  bool _leaving = false;
  bool _background = false;
  bool _settingsLoading = true;
  bool _phoneFieldFocused = false;
  int _lastProgressStep = 0;
  int _section = 0;
  bool _wasIncoming = false;
  Map<String, String> _loadedSettings = {};
  String? _actionError;
  Timer? _statusTimer;
  Timer? _numberCopyTimer;
  String? _copiedNumber;
  final AppSettings _appSettings = AppSettings();

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    _peer.text = widget.initialPeer ?? '';
    if (widget.initialMessage != null && widget.initialMessage!.isNotEmpty) {
      _message.text = widget.initialMessage!;
    }
    WidgetsBinding.instance.addObserver(this);
    _appSettings.addListener(_onPrivacySettingsChanged);
    _peerFocus.addListener(_onPhoneFocusChanged);
    _service =
        (widget.service ??
              VoWifiSessionOwner.instance.obtain(
                widget.adapter,
                widget.reader,
                widget.profileIccid,
              ))
          ..addListener(_onUpdate);
    unawaited(_service.loadMessages().catchError(_showError));
    unawaited(_loadSettings());
    _pollStatusInPage =
        widget.service != null &&
        !identical(VoWifiSessionOwner.instance.service, _service);
    if (_pollStatusInPage) {
      _statusTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (!_background) unawaited(_service.refreshStatus());
      });
    }
  }

  Future<void> _loadSettings() async {
    try {
      final settings = await _service.loadSettings();
      if (!mounted) return;
      _loadedSettings = settings;
      _epdg.text = settings['epdg'] ?? '';
      _proxy.text = settings['proxy'] ?? '';
      _bypassVpn = settings['bypass_vpn'] != 'false';
      _imei.text = settings['imei'] ?? '';
      _smsc.text = settings['smsc'] ?? '';
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _settingsLoading = false);
    }
  }

  void _onUpdate() {
    if (!mounted) return;
    final incoming =
        _service.call['direction'] == 'incoming' &&
        const {'incoming', 'ringing'}.contains(_service.call['state']);
    if (incoming && !_wasIncoming) _dismissKeyboard();
    _wasIncoming = incoming;
    final progressStep = _phaseProgressStep(_service.phase);
    if (progressStep >= 0) _lastProgressStep = progressStep;
    setState(() {});
  }

  void _onPrivacySettingsChanged() {
    if (mounted) setState(() {});
  }

  int _phaseProgressStep(String phase) => switch (phase) {
    'sim' => 1,
    'ike' => 2,
    'ims' => 3,
    'ready' => 4,
    'failed' => _lastProgressStep,
    _ => -1,
  };

  void _dismissKeyboard() {
    _peerFocus.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _onPhoneFocusChanged() {
    if (mounted) setState(() => _phoneFieldFocused = _peerFocus.hasFocus);
  }

  void _showError(Object error) {
    if (mounted) {
      setState(() => _actionError = VoWifiService.describeError(error));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _background = true;
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      // The application owner refreshes shared sessions. Native lifecycle and
      // network observers own connection checks, independently of this route.
      if (_pollStatusInPage) unawaited(_service.refreshStatus());
    }
  }

  Future<void> _start() async {
    if (_preparingStart || _service.busy || _service.active) return;
    final imei = _imei.text.trim();
    if (imei.isNotEmpty && !VoWifiSettingsStore.isValidImei(imei)) {
      _showError(
        StateError('IMEI must have 15 digits and a valid check digit'),
      );
      return;
    }
    setState(() {
      _actionError = null;
      _preparingStart = true;
    });
    try {
      // Permission denial must never prevent IMS registration or SMS storage.
      await _service.requestSmsNotifications();
      if (!mounted || _leaving) return;
      await _service.start({
        if (_epdg.text.trim() != (_loadedSettings['epdg'] ?? ''))
          'epdg': _epdg.text.trim(),
        if (_proxy.text.trim() != (_loadedSettings['proxy'] ?? ''))
          'proxy': _proxy.text.trim(),
        'bypass_vpn': _bypassVpn,
        if (imei != (_loadedSettings['imei'] ?? '')) 'imei': imei,
        if (_smsc.text.trim() != (_loadedSettings['smsc'] ?? ''))
          'smsc': _smsc.text.trim(),
      });
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _preparingStart = false);
      await _loadSettings();
    }
  }

  Future<void> _stop() async {
    try {
      await _service.stop();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _leave() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    try {
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _command(
    String action, [
    Map<String, dynamic> values = const {},
  ]) async {
    if (action == 'dial' || action == 'answer') _dismissKeyboard();
    setState(() => _actionError = null);
    try {
      await _service.command(action, values);
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _send() async {
    if (_peer.text.trim().isEmpty || _message.text.trim().isEmpty) return;
    _dismissKeyboard();
    setState(() {
      _sending = true;
      _actionError = null;
    });
    try {
      await _service.sendSms(_peer.text.trim(), _message.text);
      if (mounted) {
        _message.clear();
        unawaited(_offerKeepAliveSlideAfterSms());
      }
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _offerKeepAliveSlideAfterSms() async {
    final iccid = widget.profileIccid;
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
                await RemoteGatewayService.instance
                    .stampCronKeepAliveRunByIccid(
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

  Future<void> _openUssdDialog() async {
    final codeCtrl = TextEditingController(text: '*#100#');
    String? responseText;
    String? errText;
    var sending = false;

    Animation<double>? routeAnim;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        routeAnim = ModalRoute.of(ctx)?.animation;
        return StatefulBuilder(
          builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);
          return SimpleDialogContainer(
            title: 'VoWiFi USSD 指令',
            maxWidth: 440,
            isLoading: sending,
            headerAction: PilotIconBox(
              icon: Icons.dialpad_rounded,
              tone: tokens.primary,
              size: 32,
              iconSize: 16,
            ),
            secondaryActionLabel: '关闭',
            onSecondaryAction: () => Navigator.of(ctx).pop(),
            primaryActionLabel: '发送',
            onPrimaryAction: sending
                ? null
                : () async {
                    final code = codeCtrl.text.trim();
                    if (code.isEmpty) return;
                    setModal(() {
                      sending = true;
                      errText = null;
                      responseText = null;
                    });
                    try {
                      final res = await _service.sendUssd(code);
                      setModal(() {
                        final txt = res['text']?.toString() ?? '';
                        final codeInfo = res['error_code']?.toString() ?? '';
                        responseText = txt.isNotEmpty
                            ? txt
                            : (codeInfo.isNotEmpty
                                  ? '运营商返回错误码：$codeInfo'
                                  : '指令已发送（SIP ${res['sip_code'] ?? ''}）');
                      });
                    } catch (e) {
                      setModal(() {
                        errText = VoWifiService.describeError(e);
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
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final preset in const [
                        ('*#100#', '查本机号(英)'),
                        ('*#1345#', 'Vodafone/VOXI余额'),
                        ('*100*7#', 'giffgaff余额'),
                        ('*101#', '通用查余额'),
                      ])
                        ActionChip(
                          label: Text('${preset.$1} ${preset.$2}'),
                          onPressed: sending
                              ? null
                              : () => setModal(() => codeCtrl.text = preset.$1),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    enabled: !sending,
                    style: tokens.tabularStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                    decoration: _fieldDecoration('USSD 代码', hint: '*#100#'),
                  ),
                  if (sending) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        backgroundColor: tokens.borderSubtle,
                        color: tokens.primary,
                      ),
                    ),
                  ],
                  if (responseText != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        border: Border.all(color: tokens.border),
                      ),
                      child: SelectableText(
                        responseText!,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.45,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                  if (errText != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errText!,
                      style: TextStyle(color: tokens.danger, fontSize: 13),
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
    disposeControllersAfterModal(routeAnim, [codeCtrl]);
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
        setState(() => _proxy.text = 'socks5://127.0.0.1:$detectedPort');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已填入本地 SOCKS5 代理端口 ($detectedPort)，未找到可切换策略组。'),
          ),
        );
        return;
      }

      var targetGroup = settings.proxyTargetGroup;
      if (!groups.any((g) => g.name == targetGroup)) {
        targetGroup = groups.first.name;
      }
      final nodes = await linkage.listGroupNodes(targetGroup);
      final currentNode = await linkage.getCurrentNode(targetGroup);
      if (!mounted) return;

      final iccid = widget.profileIccid;
      final carrierName = _service.status['carrier'] as String?;
      final match = const ProxyMappingResolver().resolveNode(
        candidates: nodes.map((n) => n.name).toList(growable: false),
        iccid: iccid,
        carrierName: carrierName,
        customRules: settings.proxyCustomRules,
      );

      final picked = await showDialog<ProxyNodeInfo>(
        context: context,
        builder: (ctx) {
          final tokens = PilotThemeTokens.of(ctx);
          return SimpleDialogContainer(
            title: 'FlClash 节点联动 ($targetGroup)',
            maxWidth: 460,
            headerAction: PilotIconBox(
              icon: Icons.alt_route_rounded,
              tone: tokens.primary,
              size: 32,
              iconSize: 16,
            ),
            secondaryActionLabel: '取消',
            onSecondaryAction: () => Navigator.of(ctx).pop(),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: SizedBox(
                height: 350,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '检测到本地端口 $detectedPort。VoWiFi IKEv2 隧道强依赖 UDP 转发，优先选择带「UDP 可用」标签的节点。'
                      '${match.matched ? '\n推荐节点：${match.nodeName}' : ''}',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.cockpitSurface,
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          border: Border.all(color: tokens.border),
                        ),
                        child: ListView.separated(
                          itemCount: nodes.length,
                          separatorBuilder: (_, _) =>
                              Divider(height: 1, color: tokens.borderSubtle),
                          itemBuilder: (_, idx) {
                            final node = nodes[idx];
                            final isSelected = node.name == currentNode;
                            final isRec = match.nodeName == node.name;
                            final udpTone = node.udp
                                ? tokens.success
                                : tokens.warning;
                            return ListTile(
                              dense: true,
                              selected: isSelected,
                              selectedTileColor: tokens.surfaceActive,
                              title: Text(
                                node.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: isSelected
                                      ? tokens.primary
                                      : tokens.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                '${node.type}${node.delay != null ? ' · ${node.delay}ms' : ''}${isRec ? ' · 推荐匹配当前卡归属地' : ''}',
                                style: tokens.tabularStyle(
                                  fontSize: 11.5,
                                  color: tokens.textSecondary,
                                ),
                              ),
                              trailing: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: tokens.semanticPillDecoration(
                                  udpTone,
                                  radius: 6,
                                ),
                                child: Text(
                                  node.udp ? 'UDP 可用' : '无 UDP',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: udpTone,
                                  ),
                                ),
                              ),
                              onTap: () => Navigator.of(ctx).pop(node),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );

      if (picked == null || !mounted) return;
      final switched = await linkage.selectNode(targetGroup, picked.name);
      if (!mounted) return;
      setState(() => _proxy.text = 'socks5://127.0.0.1:$detectedPort');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            switched.success
                ? '已切换到「${picked.name}」并填入 socks5://127.0.0.1:$detectedPort${picked.udp ? '' : '（警告：该节点未标记支持 UDP）'}'
                : '已填入代理端口，但切换节点失败：${switched.error}',
          ),
        ),
      );
    } finally {
      linkage.close();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _appSettings.removeListener(_onPrivacySettingsChanged);
    _statusTimer?.cancel();
    _numberCopyTimer?.cancel();
    _service.removeListener(_onUpdate);
    _peerFocus.removeListener(_onPhoneFocusChanged);
    _peerFocus.dispose();
    _contentScroll.dispose();
    // The application owner (or injected caller) owns the SIM/native bridge.
    // Disposing a view must not tear down registration or incoming SMS/calls.
    for (final controller in [_epdg, _proxy, _imei, _smsc, _peer, _message]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final incoming =
        _service.call['direction'] == 'incoming' &&
        const {'incoming', 'ringing'}.contains(_service.call['state']);
    final busy =
        _service.busy || _leaving || _settingsLoading || _preparingStart;
    final active = _service.active;
    if (_service.inCall && !incoming) {
      return AppleActiveCall(
        startedAt: DateTime.tryParse(
          _service.call['started_at'] as String? ?? '',
        ),
        audioState: _service.status['audio'] is Map
            ? _service.status['audio'] as Map
            : null,
        peer: VoWifiPrivacy.phoneNumber(_service.call['peer'] as String? ?? ''),
        status: _stateLabel(_service.call['state'] as String? ?? ''),
        error: _actionError == null
            ? null
            : VoWifiPrivacy.identifiers(_errorLabel(_actionError!)),
        command: (action, values) async {
          await _service.command(action, values);
          if (action == 'speaker' || action == 'mute') {
            await _service.refreshStatus();
          }
        },
      );
    }
    if (widget.communicationOnly && _section == 1 && !_service.inCall) {
      return AppleDialer(
        number: _peer.text,
        line: VoWifiPrivacy.phoneNumber(
          _service.ownPhoneNumber == null
              ? voWifiL10n(context).voWifiWiFiCalling
              : [
                  if ((_service.ownNumberCountryCode ?? '').trim().isNotEmpty)
                    '[${_service.ownNumberCountryCode!.trim().toUpperCase()}]',
                  _service.ownPhoneNumber!,
                ].join(' '),
        ),
        status: _service.checkingConnection ? _statusLabel() : null,
        onBack: _leave,
        error: _actionError == null
            ? null
            : VoWifiPrivacy.identifiers(_errorLabel(_actionError!)),
        onDigit: (digit) => setState(() => _peer.text += digit),
        onDelete: _peer.text.isEmpty
            ? null
            : () => setState(
                () =>
                    _peer.text = _peer.text.substring(0, _peer.text.length - 1),
              ),
        onCall: _service.callReady && !busy && _peer.text.trim().isNotEmpty
            ? () => _command('dial', {'peer': _peer.text.trim()})
            : null,
      );
    }
    if (widget.communicationOnly && _section == 2 && !_service.inCall) {
      final messages = _service.messages
          .where((row) => row['peer'] == _peer.text.trim())
          .toList();
      return StyledHeaderScaffold(
        showBackButton: Navigator.canPop(context),
        backEnabled: !_leaving,
        backTooltip: voWifiL10n(context).voWifiBack,
        onBackPressed: _leave,
        title: voWifiL10n(context).voWifiNewMessage,
        actions: const [VoWifiPrivacyAction()],
        body: SafeArea(
          child: Column(
            children: [
              if (_service.checkingConnection)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _statusLabel(),
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: _phoneField(),
              ),
              if (_actionError != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    VoWifiPrivacy.identifiers(_errorLabel(_actionError!)),
                    style: TextStyle(color: tokens.danger),
                  ),
                ),
              Expanded(
                child: ListView(
                  reverse: true,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(16),
                  children: messages.map(_messageBubble).toList(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: _messageEditor(busy),
              ),
            ],
          ),
        ),
      );
    }
    return PopScope(
      canPop: true,
      child: StyledHeaderScaffold(
        showBackButton: true,
        backEnabled: !_leaving,
        backTooltip: voWifiL10n(context).voWifiBack,
        onBackPressed: _leave,
        title: widget.communicationOnly
            ? (_section == 1
                  ? voWifiL10n(context).voWifiDial
                  : voWifiL10n(context).voWifiNewMessage)
            : voWifiL10n(context).voWifiWiFiCalling,
        actions: [
          const VoWifiPrivacyAction(),
          if (!widget.communicationOnly)
            IconButton(
              tooltip: voWifiL10n(context).voWifiConnectionSettings,
              color: tokens.primary,
              onPressed: _leaving
                  ? null
                  : () {
                      _dismissKeyboard();
                      setState(() => _section = 0);
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        backgroundColor: tokens.background,
                        builder: (context) => AnimatedBuilder(
                          animation: _service,
                          builder: (context, _) => SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              20,
                              16,
                              20 + MediaQuery.viewInsetsOf(context).bottom,
                            ),
                            child: _connectionSettings(
                              _service.busy,
                              _service.active,
                            ),
                          ),
                        ),
                      );
                    },
              icon: const Icon(Icons.tune_rounded),
            ),
        ],
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                if (_service.inCall)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * 0.48,
                    ),
                    child: SingleChildScrollView(
                      key: const ValueKey('vowifi-active-call'),
                      child: _activeCallPanel(incoming, busy),
                    ),
                  ),
                Expanded(
                  child: ListView(
                    controller: _contentScroll,
                    key: const ValueKey('vowifi-content'),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      if (_section == 0)
                        _connectionCard(busy, active)
                      else if (!widget.communicationOnly)
                        _surface(
                          Row(
                            children: [
                              IconButton(
                                key: const ValueKey('vowifi-overview'),
                                tooltip: voWifiL10n(
                                  context,
                                ).voWifiConnectionOverview,
                                onPressed: () {
                                  _dismissKeyboard();
                                  setState(() => _section = 0);
                                },
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              Expanded(child: Text(_statusLabel())),
                              Icon(
                                Icons.wifi_calling_3_rounded,
                                color: tokens.primary,
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 18),
                      if (!widget.communicationOnly && !widget.connectionOnly)
                        _pageWidth(
                          Wrap(
                            key: const ValueKey('vowifi-section'),
                            spacing: 16,
                            runSpacing: 8,
                            children: [
                              if (_section != 0)
                                _sectionAction(
                                  0,
                                  Icons.wifi_calling_3_rounded,
                                  voWifiL10n(context).voWifiOverview,
                                ),
                              _sectionAction(
                                1,
                                Icons.call_rounded,
                                voWifiL10n(context).voWifiDial,
                              ),
                              _sectionAction(
                                2,
                                Icons.edit_note_rounded,
                                voWifiL10n(context).voWifiNewMessage,
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 18),
                      if (_section == 0 && !widget.connectionOnly) ...[
                        _surface(
                          Column(
                            children: [
                              _recordLink(
                                icon: Icons.history_rounded,
                                title: voWifiL10n(context).voWifiRecentCalls,
                                subtitle: voWifiL10n(
                                  context,
                                ).voWifiIncomingOutgoingAndMissed,
                                onTap: _openCallHistory,
                              ),
                              const Divider(height: 1),
                              _recordLink(
                                icon: Icons.forum_rounded,
                                title: voWifiL10n(context).voWifiConversations,
                                subtitle: voWifiL10n(
                                  context,
                                ).voWifiGroupedBySIMAndNumber,
                                onTap: _openInbox,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (_section == 1) _callSection(busy, incoming),
                      if (_section == 2) _messageSection(busy),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pageWidth(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );

  Widget _sectionAction(int section, IconData icon, String label) {
    final tokens = PilotThemeTokens.of(context);
    final selected = _section == section;
    return TextButton.icon(
      key: ValueKey('vowifi-action-$section'),
      onPressed: () {
        _dismissKeyboard();
        if (_contentScroll.hasClients) _contentScroll.jumpTo(0);
        setState(() => _section = section);
      },
      icon: Icon(icon, size: 20),
      label: Text(label),
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        backgroundColor: selected ? tokens.surfaceActive : tokens.surface,
        foregroundColor: selected ? tokens.primary : tokens.textPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          side: BorderSide(
            color: selected ? tokens.borderActive : tokens.border,
          ),
        ),
        textStyle: const TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _surface(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.all(18),
  }) {
    final tokens = PilotThemeTokens.of(context);
    return _pageWidth(
      Container(
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          border: Border.all(color: tokens.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }

  Widget _connectionCard(bool busy, bool active) {
    final tokens = PilotThemeTokens.of(context);
    final error = _actionError ?? _service.error;
    final phoneNumber = _service.registered ? _service.ownPhoneNumber : null;
    final countryCode = _service.registered
        ? _service.ownNumberCountryCode
        : null;
    final copied = phoneNumber != null && phoneNumber == _copiedNumber;
    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PilotIconBox(
                icon: Icons.wifi_calling_3_rounded,
                tone: _service.registered ? tokens.success : tokens.primary,
                size: 40,
                iconSize: 21,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _statusLabel(),
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      VoWifiPrivacy.identifiers(_service.reader.name),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _service.reader.source is CcidAdapter
                          ? voWifiL10n(context).voWifiUSBCCIDSmartCardReader
                          : voWifiL10n(context).voWifiBluetoothSIMReader,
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
          if (_service.registered) ...[
            const SizedBox(height: 18),
            Text(
              voWifiL10n(context).voWifiMyNumber,
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
            const SizedBox(height: 4),
            if (phoneNumber != null)
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (countryCode != null && countryCode.isNotEmpty) ...[
                    IsoCountryBadge(
                      isoCode: countryCode,
                      compact: true,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: SelectableText(
                      VoWifiPrivacy.phoneNumber(phoneNumber),
                      key: const ValueKey('vowifi-own-number'),
                      onTap: VoWifiPrivacy.isEnabled ? null : _copyOwnNumber,
                      style: tokens.tabularStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: copied ? tokens.success : tokens.primary,
                      ),
                    ),
                  ),
                  if (!VoWifiPrivacy.isEnabled)
                    IconButton(
                      key: const ValueKey('vowifi-copy-own-number'),
                      tooltip: copied
                          ? voWifiL10n(context).voWifiCopied
                          : voWifiL10n(context).voWifiCopyMyNumber,
                      onPressed: _copyOwnNumber,
                      color: copied ? tokens.success : tokens.primary,
                      icon: Icon(
                        copied ? Icons.check_rounded : Icons.copy_rounded,
                        size: 20,
                      ),
                    ),
                ],
              )
            else
              Text(
                voWifiL10n(context).voWifiTheCarrierHasNotSuppliedAPhoneNumber,
                key: const ValueKey('vowifi-own-number-unavailable'),
                style: TextStyle(
                  fontSize: 13.5,
                  color: tokens.textSecondary,
                ),
              ),
          ],
          const SizedBox(height: 20),
          if (_service.callReady && _service.messagingReady && error == null)
            PilotCollapsibleSection(
              key: const ValueKey('vowifi-connection-details'),
              flat: true,
              title: voWifiL10n(context).voWifiConnectionDetails,
              children: [_progress()],
            )
          else
            _progress(),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: _primaryButtonStyle(),
              onPressed: busy
                  ? null
                  : active
                  ? _stop
                  : _start,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      active
                          ? Icons.stop_circle_outlined
                          : Icons.wifi_calling_3_rounded,
                      size: 20,
                    ),
              label: Text(
                _service.stopping
                    ? voWifiL10n(context).voWifiStoppingWiFiCalling
                    : busy
                    ? voWifiL10n(context).voWifiPleaseWait
                    : active
                    ? voWifiL10n(context).voWifiStopWiFiCalling
                    : voWifiL10n(context).voWifiConnect,
                textAlign: TextAlign.center,
              ),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 12),
            _errorText(VoWifiPrivacy.identifiers(_errorLabel(error))),
          ],
        ],
      ),
    );
  }

  Future<void> _copyOwnNumber() async {
    final number = _service.ownPhoneNumber;
    if (!_service.registered || number == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: number));
      if (!mounted ||
          !_service.registered ||
          _service.ownPhoneNumber != number) {
        return;
      }
      _numberCopyTimer?.cancel();
      setState(() => _copiedNumber = number);
      _numberCopyTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _copiedNumber = null);
      });
    } catch (error) {
      _showError(error);
    }
  }

  ButtonStyle _primaryButtonStyle() {
    final tokens = PilotThemeTokens.of(context);
    return FilledButton.styleFrom(
      backgroundColor: tokens.primarySolid,
      foregroundColor: tokens.switchThumbOn,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
      ),
    );
  }

  Widget _errorText(String message) => Semantics(
    liveRegion: true,
    child: Text(
      message,
      style: TextStyle(color: PilotThemeTokens.of(context).danger),
    ),
  );

  Widget _connectionSettings(bool busy, bool active) {
    final tokens = PilotThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageWidth(
          PilotCollapsibleSection(
            margin: EdgeInsets.zero,
            title: voWifiL10n(context).voWifiConnectionSettings,
            subtitle: voWifiL10n(
              context,
            ).voWifiCarrierSettingsAreDetectedFromTheActiveSIM,
            icon: Icons.tune_rounded,
            tone: tokens.primary,
            children: [
              _setting(
                _epdg,
                voWifiL10n(context).voWifiEPDGHostOptional,
                enabled: !active && !busy,
              ),
              _setting(
                _proxy,
                voWifiL10n(context).voWifiProxyURLOptional,
                enabled: !active && !busy,
                hint: 'socks5://host:port',
              ),
              if (PlatformX.isAndroid)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: VoWifiBypassVpnTile(
                    value: _bypassVpn,
                    hasExplicitProxy: _proxy.text.trim().isNotEmpty,
                    enabled: !active && !busy,
                    onChanged: (next) => setState(() => _bypassVpn = next),
                  ),
                ),
              if (!active && !busy)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.radar_rounded, size: 16),
                        label: const Text('3 秒链路体检'),
                        onPressed: () =>
                            VoWifiDiagnosticsDialogs.showPreflightDialog(
                              context,
                              adapter: widget.adapter,
                              reader: widget.reader,
                              sessionActive: active,
                              customEpdg: _epdg.text.trim(),
                              proxy: _proxy.text.trim(),
                              bypassVpn: _bypassVpn,
                              fallbackIccid: widget.profileIccid,
                            ),
                      ),
                      ActionChip(
                        avatar: const Icon(
                          Icons.verified_user_outlined,
                          size: 16,
                        ),
                        label: const Text('美卡 TS.43 / E911 登记'),
                        onPressed: () =>
                            VoWifiDiagnosticsDialogs.showTs43E911Dialog(
                              context,
                              adapter: widget.adapter,
                              reader: widget.reader,
                              sessionActive: active,
                              imei: _imei.text.trim(),
                              fallbackIccid: widget.profileIccid,
                            ),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.bolt_rounded, size: 16),
                        label: const Text('直连免代理 (推荐 · VOXI/3UK)'),
                        onPressed: () => setState(() => _proxy.clear()),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.hub_outlined, size: 16),
                        label: const Text('本地 SOCKS5 (127.0.0.1:7890)'),
                        onPressed: () => setState(
                          () => _proxy.text = 'socks5://127.0.0.1:7890',
                        ),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.alt_route_rounded, size: 16),
                        label: const Text('联动 FlClash 选节点 (UDP)'),
                        onPressed: _openFlClashProxyPicker,
                      ),
                      if (SimPinService.supportsReader(
                        widget.reader,
                        adapter: widget.adapter,
                      ))
                        ActionChip(
                          avatar: const Icon(Icons.pin_outlined, size: 16),
                          label: const Text('SIM PIN 解锁 / 管理'),
                          onPressed: () => SimPinDialog.show(
                            context,
                            adapter: widget.adapter,
                            reader: widget.reader,
                            iccid: widget.profileIccid,
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  PlatformX.isAndroid
                      ? '留空即直连 Wi-Fi（如英国 VOXI、Three UK 通常无需代理即可直接拉起 VoWiFi 激活）；如遇运营商封锁地区 IP，可填写本地 FlClash / Mihomo SOCKS5 代理。收到的 VoWiFi 短信会自动同步到短信转发通道。'
                      : voWifiL10n(context).voWifi127001RefersToThisIPhoneNot,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
              _setting(
                _imei,
                voWifiL10n(context).voWifiIMEIOptional,
                enabled: !active && !busy,
                keyboard: TextInputType.number,
                obscureText: VoWifiPrivacy.isEnabled,
              ),
              _setting(
                _smsc,
                'SMSC 短信中心覆盖（可选，如 +447785016005）',
                enabled: !active && !busy,
                hint: '留空自动从卡内 EF_SMSP 读取',
                keyboard: TextInputType.phone,
              ),
                if (active && _service.registered)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ActionChip(
                        avatar: const Icon(Icons.dialpad_rounded, size: 16),
                        label: const Text('发送 USSD 指令（查余额 / 查本机号）'),
                        onPressed: _openUssdDialog,
                      ),
                    ),
                  ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _pageWidth(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (active) ...[
                  Text(
                    voWifiL10n(
                      context,
                    ).voWifiStopWiFiCallingBeforeManagingProfilesOrChanging,
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  voWifiL10n(
                    context,
                  ).voWifiCallsUseTheIPhoneSystemCallScreenReaderSMS,
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _phoneField() {
    final tokens = PilotThemeTokens.of(context);
    return TextField(
      key: const ValueKey('vowifi-phone-number'),
      controller: _peer,
      focusNode: _peerFocus,
      keyboardType: TextInputType.phone,
      style: tokens.tabularStyle(
        fontSize: 16.5,
        height: 1.3,
        color: tokens.textPrimary,
      ),
      obscureText: VoWifiPrivacy.isEnabled,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _dismissKeyboard(),
      onTapOutside: (_) => _dismissKeyboard(),
      decoration: _fieldDecoration(
        voWifiL10n(context).voWifiPhoneNumber,
        hint: voWifiL10n(context).voWifiCountryCodeAndNumber,
        suffix: _phoneFieldFocused
            ? IconButton(
                tooltip: voWifiL10n(context).voWifiHideKeyboard,
                onPressed: _dismissKeyboard,
                icon: const Icon(Icons.keyboard_hide_rounded),
              )
            : null,
      ),
      onChanged: (_) => setState(() {}),
    );
  }

  InputDecoration _fieldDecoration(
    String label, {
    String? hint,
    Widget? suffix,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return InputDecoration(
      labelText: label,
      floatingLabelBehavior: FloatingLabelBehavior.never,
      labelStyle: TextStyle(fontSize: 15, color: tokens.textSecondary),
      hintStyle: TextStyle(fontSize: 15, color: tokens.textTertiary),
      hintText: hint,
      suffixIcon: suffix,
      filled: true,
      fillColor: tokens.cockpitSurface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        borderSide: BorderSide(color: tokens.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        borderSide: BorderSide(color: tokens.primarySolid, width: 1.4),
      ),
    );
  }

  Widget _callSection(bool busy, bool incoming) {
    final tokens = PilotThemeTokens.of(context);
    final call = _service.call;
    final state = call['state'] as String? ?? 'idle';
    final error =
        _actionError ??
        call['last_error'] as String? ??
        call['error'] as String?;
    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            voWifiL10n(context).voWifiCalls,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          if (!_service.inCall) ...[
            Text(
              _service.callReady
                  ? voWifiL10n(
                      context,
                    ).voWifiReadyForIncomingCallsSystemAnswerDecline
                  : voWifiL10n(context).voWifiConnectWiFiCallingToReceiveCalls,
              style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
            ),
            const SizedBox(height: 16),
            _phoneField(),
            const SizedBox(height: 12),
            if (widget.communicationOnly) ...[
              LayoutBuilder(
                builder: (context, constraints) => Wrap(
                  spacing: 12,
                  runSpacing: 14,
                  children: [
                    for (final digit in '123456789*0#'.split(''))
                      SizedBox(
                        width: (constraints.maxWidth - 24) / 3,
                        child: Center(
                          child: SizedBox(
                            width: ((constraints.maxWidth - 24) / 3).clamp(
                              48.0,
                              82.0,
                            ),
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: TextButton(
                                onPressed: () {
                                  _dismissKeyboard();
                                  setState(() => _peer.text += digit);
                                },
                                onLongPress: digit == '0'
                                    ? () {
                                        _dismissKeyboard();
                                        setState(() => _peer.text += '+');
                                      }
                                    : null,
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  backgroundColor: tokens.surfaceElevated,
                                  foregroundColor: tokens.textPrimary,
                                  shape: CircleBorder(
                                    side: BorderSide(color: tokens.border),
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      digit,
                                      style: tokens.tabularStyle(
                                        fontSize: 30,
                                        fontWeight: FontWeight.w400,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      const {
                                            '2': 'ABC',
                                            '3': 'DEF',
                                            '4': 'GHI',
                                            '5': 'JKL',
                                            '6': 'MNO',
                                            '7': 'PQRS',
                                            '8': 'TUV',
                                            '9': 'WXYZ',
                                            '0': '+',
                                          }[digit] ??
                                          '',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.8,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  tooltip: voWifiL10n(context).voWifiDeleteDigit,
                  icon: const Icon(Icons.backspace_rounded),
                  onPressed: _peer.text.isEmpty
                      ? null
                      : () => setState(() {
                          _peer.text = _peer.text.substring(
                            0,
                            _peer.text.length - 1,
                          );
                        }),
                ),
              ),
            ],
            Center(
              child: IconButton.filled(
                tooltip: voWifiL10n(context).voWifiCall,
                style: IconButton.styleFrom(
                  backgroundColor: tokens.successSolid,
                  foregroundColor: tokens.switchThumbOn,
                  minimumSize: const Size(72, 72),
                  shape: const CircleBorder(),
                ),
                onPressed:
                    _service.callReady && !busy && _peer.text.trim().isNotEmpty
                    ? () => _command('dial', {'peer': _peer.text.trim()})
                    : null,
                icon: const Icon(Icons.call_rounded, size: 32),
              ),
            ),
          ],
          if (error != null && error.isNotEmpty) ...[
            const SizedBox(height: 12),
            _errorText(VoWifiPrivacy.identifiers(_errorLabel(error))),
          ],
          if (_service.callHistoryError != null) ...[
            const SizedBox(height: 12),
            _errorText(
              voWifiL10n(context).voWifiCallHistoryCouldNotBeSavedOnThisDevice,
            ),
          ],
          if (const {'failed', 'rejected', 'busy'}.contains(state))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _stateLabel(state),
                style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
              ),
            ),
          if (_service.inCall && !incoming)
            PilotCollapsibleSection(
              key: _keypadKey,
              flat: true,
              expanded: _inCallKeypadExpanded,
              onExpansionChanged: (v) =>
                  setState(() => _inCallKeypadExpanded = v),
              title: voWifiL10n(context).voWifiKeypad,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final digit in '123456789*0#'.split(''))
                        SizedBox(
                          width: (constraints.maxWidth - 20) / 3,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 52),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: busy
                                ? null
                                : () => _command('dtmf', {'digit': digit}),
                            child: Text(
                              digit,
                              style: tokens.tabularStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: tokens.primary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          const SizedBox(height: 16),
          Divider(height: 1, color: tokens.borderSubtle),
          _recordLink(
            icon: Icons.history_rounded,
            title: voWifiL10n(context).voWifiCallHistory,
            subtitle: voWifiL10n(context).voWifiIncomingOutgoingAndMissedCalls,
            onTap: _openCallHistory,
          ),
        ],
      ),
    );
  }

  Widget _messageSection(bool busy) {
    final tokens = PilotThemeTokens.of(context);
    final recent = _service.messages.take(4).toList(growable: false);
    return _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 2,
            children: [
              Text(
                voWifiL10n(context).voWifiMessages,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              TextButton.icon(
                onPressed: _leaving ? null : _openInbox,
                icon: const Icon(Icons.all_inbox_rounded, size: 18),
                label: Text(voWifiL10n(context).voWifiAllMessages),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (recent.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.forum_outlined,
                    color: tokens.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      voWifiL10n(
                        context,
                      ).voWifiYourRecentReaderMessagesWillAppearHere,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            ...recent.reversed.map(_messageBubble),
          const SizedBox(height: 18),
          Text(
            voWifiL10n(context).voWifiNewMessage,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          _phoneField(),
          const SizedBox(height: 12),
          _messageEditor(busy),
          const SizedBox(height: 12),
          Text(
            voWifiL10n(
              context,
            ).voWifiStoredOnThisDeviceSubmittedMessagesAreNotConfirmed,
            style: TextStyle(fontSize: 12, color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _messageEditor(bool busy) {
    final tokens = PilotThemeTokens.of(context);
    return CommunicationGlass(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('vowifi-message-composer'),
                controller: _message,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.4,
                  color: tokens.textPrimary,
                ),
                minLines: 1,
                maxLines: VoWifiPrivacy.isEnabled ? 1 : 4,
                obscureText: VoWifiPrivacy.isEnabled,
                decoration: _fieldDecoration(
                  voWifiL10n(context).voWifiMessage,
                  hint: voWifiL10n(context).voWifiWriteAMessage,
                ),
                onTapOutside: (_) => _dismissKeyboard(),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              tooltip: _sending
                  ? voWifiL10n(context).voWifiSending
                  : voWifiL10n(context).voWifiSendSMS,
              style: IconButton.styleFrom(
                backgroundColor: tokens.successSolid,
                foregroundColor: tokens.switchThumbOn,
              ),
              onPressed:
                  _service.messagingReady &&
                      !busy &&
                      !_sending &&
                      _peer.text.trim().isNotEmpty &&
                      _message.text.trim().isNotEmpty
                  ? _send
                  : null,
              icon: _sending
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.arrow_upward_rounded, size: 22),
            ),
          ],
        ),
      ),
    );
  }

  Widget _messageBubble(Map<String, Object?> message) {
    final tokens = PilotThemeTokens.of(context);
    final outgoing = message['direction'] == 'outgoing';
    final state = message['state'] as String? ?? '';
    final at = DateTime.tryParse(message['at'] as String? ?? '')?.toLocal();
    final time = at == null
        ? ''
        : '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return Align(
      alignment: outgoing ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: outgoing ? tokens.primarySolid : tokens.cockpitSurface,
            border: Border.all(
              color: outgoing ? tokens.primarySolid : tokens.border,
            ),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(outgoing ? 18 : 5),
              bottomRight: Radius.circular(outgoing ? 5 : 18),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                VoWifiPrivacy.privateText(
                  message['content'] as String? ?? '',
                  voWifiL10n(context).voWifiMessageHidden,
                ),
                style: TextStyle(
                  fontSize: 14,
                  height: 1.42,
                  color: outgoing ? tokens.switchThumbOn : tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${outgoing ? voWifiL10n(context).voWifiTo : voWifiL10n(context).voWifiFrom} ${VoWifiPrivacy.phoneNumber(message['peer'] as String? ?? '')}  ·  $state${time.isEmpty ? '' : '  ·  $time'}',
                style: tokens.tabularStyle(
                  fontSize: 11,
                  color: outgoing
                      ? tokens.switchThumbOn.withValues(alpha: 0.80)
                      : tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recordLink({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return ListTile(
      contentPadding: const EdgeInsets.only(top: 8),
      leading: PilotIconBox(
        icon: icon,
        tone: tokens.primary,
        size: 36,
        iconSize: 18,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: tokens.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: tokens.textTertiary,
      ),
      onTap: _leaving ? null : onTap,
    );
  }

  void _openInbox() {
    if (_leaving) return;
    _dismissKeyboard();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoWifiInboxPage(
          lineKey: _service.lineKey,
          onReply: (line, peer) {
            if (!mounted || line != _service.lineKey) return;
            Navigator.of(context).pop();
            _peer.text = peer;
            setState(() => _section = 2);
          },
        ),
      ),
    );
  }

  void _openCallHistory() {
    if (_leaving) return;
    _dismissKeyboard();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoWifiCallHistoryPage(
          lineKey: _service.lineKey,
          onSelectNumber: (line, peer) {
            if (!mounted || line != _service.lineKey) return;
            Navigator.of(context).pop();
            _peer.text = peer;
            if (_contentScroll.hasClients) _contentScroll.jumpTo(0);
            setState(() => _section = 1);
          },
        ),
      ),
    );
  }

  void _showKeypad() {
    if (_leaving || !_service.inCall) return;
    _dismissKeyboard();
    setState(() {
      _section = 1;
      _inCallKeypadExpanded = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_service.inCall || _keypadKey.currentContext == null) {
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          _keypadKey.currentContext!,
          alignment: 0,
          duration: const Duration(milliseconds: 200),
        ),
      );
    });
  }

  Widget _activeCallPanel(bool incoming, bool busy) {
    final tokens = PilotThemeTokens.of(context);
    final call = _service.call;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: _surface(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                incoming
                    ? voWifiL10n(context).voWifiIncomingCall
                    : _stateLabel(call['state'] as String? ?? ''),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.primary,
                ),
              ),
              SelectableText(
                VoWifiPrivacy.phoneNumber(call['peer'] as String? ?? ''),
                style: tokens.tabularStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              if (call['media_ready'] == true)
                Text(voWifiL10n(context).voWifiAudioConnected),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (incoming)
                    FilledButton.icon(
                      style: _primaryButtonStyle(),
                      onPressed: busy ? null : () => _command('answer'),
                      icon: const Icon(Icons.call_rounded),
                      label: Text(voWifiL10n(context).voWifiAnswer),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: busy
                        ? null
                        : () => _command(incoming ? 'reject' : 'hangup'),
                    icon: const Icon(Icons.call_end_rounded),
                    label: Text(
                      incoming
                          ? voWifiL10n(context).voWifiDecline
                          : voWifiL10n(context).voWifiHangUp,
                    ),
                  ),
                  if (!incoming)
                    TextButton.icon(
                      onPressed: _showKeypad,
                      icon: const Icon(Icons.dialpad_rounded),
                      label: Text(voWifiL10n(context).voWifiKeypad),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _setting(
    TextEditingController controller,
    String label, {
    required bool enabled,
    String? hint,
    TextInputType? keyboard,
    bool obscureText = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: keyboard,
      obscureText: obscureText,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _dismissKeyboard(),
      onTapOutside: (_) => _dismissKeyboard(),
      autocorrect: false,
      enableSuggestions: false,
      decoration: _fieldDecoration(label, hint: hint),
    ),
  );

  Widget _progress() {
    final phase = _service.phase;
    final steps = [
      (
        voWifiL10n(context).voWifiReader,
        Icons.smartphone_rounded,
        _service.readerReady,
      ),
      ('SIM', Icons.sim_card_rounded, _service.simReady),
      (
        'ePDG',
        Icons.shield_rounded,
        const {'ims', 'ready'}.contains(phase) ||
            (phase == 'failed' && _lastProgressStep > 2),
      ),
      (
        'IMS',
        Icons.call_rounded,
        _service.registered || (phase == 'failed' && _lastProgressStep > 3),
      ),
      (
        voWifiL10n(context).voWifiReady,
        Icons.verified_rounded,
        _service.messagingReady && _service.callReady,
      ),
    ];
    final currentStep = _phaseProgressStep(phase);
    final working = _service.active || _service.busy;
    final failed = phase == 'failed';
    final tokens = PilotThemeTokens.of(context);
    final pending = tokens.textTertiary;

    Widget step(int index, bool vertical) {
      final completed =
          steps[index].$3 || (failed && index < _lastProgressStep);
      final current = working && !failed && index == currentStep;
      final stepFailed = failed && index == _lastProgressStep;
      final color = stepFailed
          ? tokens.danger
          : completed || current
          ? tokens.primary
          : pending;
      final label = completed
          ? voWifiL10n(context).voWifiComplete
          : stepFailed
          ? voWifiL10n(context).voWifiFailed2
          : current
          ? voWifiL10n(context).voWifiInProgress
          : voWifiL10n(context).voWifiWaiting;
      final icon = Icon(
        stepFailed ? Icons.error_outline_rounded : steps[index].$2,
        size: 23,
        color: color,
      );
      final title = Text(
        steps[index].$1,
        textAlign: vertical ? TextAlign.start : TextAlign.center,
        maxLines: vertical ? null : 2,
        style: TextStyle(
          fontSize: vertical ? 12.5 : 11,
          color: color,
          fontWeight: completed || current ? FontWeight.w700 : FontWeight.w400,
        ),
      );
      return Semantics(
        label: '${steps[index].$1}, $label',
        excludeSemantics: true,
        child: vertical
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(child: title),
                    const SizedBox(width: 8),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ],
                ),
              )
            : Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 1,
                          color: index == 0
                              ? Colors.transparent
                              : tokens.borderSubtle,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: icon,
                      ),
                      Expanded(
                        child: Container(
                          height: 1,
                          color: index == steps.length - 1
                              ? Colors.transparent
                              : tokens.borderSubtle,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  title,
                  const SizedBox(height: 4),
                  if (current)
                    Text(
                      '···',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                ],
              ),
      );
    }

    return Semantics(
      container: true,
      label: voWifiL10n(context).voWifiWiFiCallingConnectionProgress,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Accessibility sizes need room for full stage names instead of
          // shrinking the user's selected font size to fit five columns.
          final vertical =
              constraints.maxWidth /
                  MediaQuery.textScalerOf(context).scale(11) <
              23;
          return vertical
              ? Column(
                  children: [
                    for (var index = 0; index < steps.length; index++)
                      step(index, true),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var index = 0; index < steps.length; index++)
                      Expanded(child: step(index, false)),
                  ],
                );
        },
      ),
    );
  }

  String _statusLabel() => _service.checkingConnection
      ? voWifiL10n(context).voWifiCheckingConnection
      : switch (_service.phase) {
          'sim' => voWifiL10n(context).voWifiReadingTheActiveSIM,
          'ike' => switch (_service.status['ike_stage']) {
            'transport' => voWifiL10n(context).voWifiPreparingEPDGNetworkPath,
            'ike_sa_init' => voWifiL10n(
              context,
            ).voWifiWaitingForTheFirstEPDGResponse,
            'ike_auth' => voWifiL10n(
              context,
            ).voWifiWaitingForCarrierAuthentication,
            'eap_identity' => voWifiL10n(
              context,
            ).voWifiRespondingToCarrierIdentityRequest,
            'eap_aka' => voWifiL10n(
              context,
            ).voWifiProcessingSIMAKAAuthentication,
            'eap_response' => voWifiL10n(
              context,
            ).voWifiWaitingForCarrierAuthenticationResult,
            'eap_success' || 'final_auth' => voWifiL10n(
              context,
            ).voWifiConfirmingTheAuthenticatedTunnel,
            'tunnel_setup' => voWifiL10n(
              context,
            ).voWifiPreparingTheEncryptedTunnel,
            _ => voWifiL10n(context).voWifiConnectingToTheCarrierEPDG,
          },
          'ims' => voWifiL10n(context).voWifiRegisteringWithIMS,
          'ready' =>
            _service.registered
                ? voWifiL10n(context).voWifiIMSRegistered
                : voWifiL10n(context).voWifiWaitingForIMSRegistration,
          'failed' =>
            _service.status['retrying'] == true
                ? voWifiL10n(context).voWifiConnectionInterruptedRetrying
                : voWifiL10n(context).voWifiConnectionFailed,
          'suspended' => voWifiL10n(
            context,
          ).voWifiSessionStoppedWhileTheAppWasInTheBackground,
          'stopped' => voWifiL10n(context).voWifiDisconnected,
          _ => voWifiL10n(context).voWifiReadyToConnectWithTheActiveSIM,
        };

  String _stateLabel(String state) => switch (state) {
    'idle' => voWifiL10n(context).voWifiIdle,
    'outgoing' || 'dialing' => voWifiL10n(context).voWifiCalling,
    'early' || 'ringing' => voWifiL10n(context).voWifiRinging,
    'incoming' => voWifiL10n(context).voWifiIncomingCall,
    'connecting' => voWifiL10n(context).voWifiConnecting,
    'active' ||
    'established' ||
    'connected' => voWifiL10n(context).voWifiInCall,
    'cancelling' => voWifiL10n(context).voWifiEndingCall,
    'ended' => voWifiL10n(context).voWifiCallEnded,
    'rejected' => voWifiL10n(context).voWifiDeclined,
    'busy' => voWifiL10n(context).voWifiBusy,
    'failed' => voWifiL10n(context).voWifiFailed,
    'received' => voWifiL10n(context).voWifiReceived,
    'submitted' => voWifiL10n(context).voWifiSubmitted,
    'submitting' => voWifiL10n(context).voWifiSubmitting,
    _ => state,
  };

  String _errorLabel(String message) => localizedVoWifiError(context, message);
}
