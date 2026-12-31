import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../l10n/app_localizations.dart';
import '../services/mock_location_service.dart';
import '../services/network_status_service.dart';
import '../services/remote_profile_controller.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../vowifi/vowifi_console_page.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';
import '../widgets/vowifi_control_card.dart';

class NetworkStatusPage extends StatefulWidget {
  const NetworkStatusPage({
    super.key,
    this.controller,
    this.embeddedInHub = false,
  });

  /// The profile control the VoWiFi card drives.
  ///
  /// Optional so the page still works in tests and in any build where the
  /// gateway has not been constructed; the card is simply omitted then.
  final RemoteProfileControl? controller;
  final bool embeddedInHub;

  @override
  State<NetworkStatusPage> createState() => _NetworkStatusPageState();
}

class _NetworkStatusPageState extends State<NetworkStatusPage>
    with WidgetsBindingObserver {
  final NetworkStatusService _service = const NetworkStatusService();
  StreamSubscription<NetworkStatusUpdate>? _updates;
  List<NetworkStatusSubscription> _subscriptions = const [];
  bool _checkingAvailability = true;
  bool _checkingPermission = false;
  bool _supported = false;
  bool _permissionGranted = false;
  bool _permissionPermanentlyDenied = false;
  bool _loadingStatus = false;
  String? _error;
  final Map<int, List<int>> _signalHistoryBySlot = <int, List<int>>{};
  MockLocationStatus? _mockStatus;
  bool _tabActive = true;
  bool _appForeground = _isLifecycleForeground(
    WidgetsBinding.instance.lifecycleState,
  );

  static bool _isLifecycleForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAvailability();
    unawaited(_refreshMockLocationSnapshot());
  }

  Future<void> _refreshMockLocationSnapshot() async {
    try {
      final st = await const MockLocationService().getStatus();
      if (mounted) setState(() => _mockStatus = st);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_stopListening());
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextTabActive = TickerMode.valuesOf(context).enabled;
    if (_tabActive == nextTabActive) return;
    _tabActive = nextTabActive;
    if (!_tabActive) {
      unawaited(_stopListening());
    } else if (_appForeground && _supported) {
      if (_permissionGranted) {
        _startListening();
      } else if (!_checkingPermission) {
        unawaited(_checkPermission());
      }
      unawaited(_refreshMockLocationSnapshot());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextForeground = _isLifecycleForeground(state);
    _appForeground = nextForeground;
    if (state == AppLifecycleState.resumed && _supported && _tabActive) {
      _checkPermission();
      unawaited(_refreshMockLocationSnapshot());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_stopListening());
    }
  }

  Future<void> _checkAvailability() async {
    try {
      final supported = await _service.isSupported();
      if (!mounted) return;
      setState(() {
        _supported = supported;
        _checkingAvailability = false;
      });
      if (supported) await _checkPermission();
    } on PlatformException {
      if (!mounted) return;
      setState(() {
        _checkingAvailability = false;
        _error = 'telephony_unavailable';
      });
    }
  }

  Future<void> _checkPermission() async {
    try {
      final status = await Permission.phone.status;
      if (!mounted) return;
      setState(() {
        _permissionGranted = status.isGranted;
        _permissionPermanentlyDenied = status.isPermanentlyDenied;
        _checkingPermission = false;
        if (!status.isGranted) {
          _subscriptions = const [];
          _error = null;
          _loadingStatus = false;
        }
      });
      if (status.isGranted) {
        _startListening();
      } else {
        await _stopListening();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _error = 'telephony_unavailable';
      });
    }
  }

  Future<void> _requestPermission() async {
    setState(() => _checkingPermission = true);
    try {
      final status = await Permission.phone.request();
      if (!mounted) return;
      setState(() {
        _permissionGranted = status.isGranted;
        _permissionPermanentlyDenied = status.isPermanentlyDenied;
        _checkingPermission = false;
      });
      if (status.isGranted) {
        _startListening();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _checkingPermission = false;
        _error = 'telephony_unavailable';
      });
    }
  }

  void _openSettings() {
    unawaited(openAppSettings());
  }

  void _startListening() {
    if (_updates != null ||
        !_permissionGranted ||
        !_tabActive ||
        !_appForeground) {
      return;
    }
    setState(() {
      _loadingStatus = true;
      _error = null;
    });
    _updates = _service.updates.listen(
      _handleUpdate,
      onError: _handleStreamError,
    );
    unawaited(_refreshStatus());
  }

  Future<void> _stopListening() async {
    final updates = _updates;
    _updates = null;
    await updates?.cancel();
  }

  Future<void> _refreshStatus() async {
    if (!_permissionGranted || _updates == null) return;
    setState(() => _loadingStatus = true);
    try {
      final update = await _service.refresh();
      if (update != null) _handleUpdate(update);
    } on PlatformException catch (error) {
      _handleStreamError(error);
      unawaited(_retryWithSnapshot());
    }
  }

  Future<void> _retryWithSnapshot() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted || _updates == null) return;
    try {
      final update = await _service.snapshot();
      if (update != null) _handleUpdate(update);
    } catch (_) {}
  }

  void _handleUpdate(NetworkStatusUpdate update) {
    if (!mounted) return;
    setState(() {
      _subscriptions = update.subscriptions;
      for (final sub in update.subscriptions) {
        final dbm = sub.signalDbm;
        if (dbm != null) {
          final bucket = _signalHistoryBySlot.putIfAbsent(
            sub.slotIndex,
            () => <int>[],
          );
          bucket.add(dbm);
          if (bucket.length > 24) {
            bucket.removeRange(0, bucket.length - 24);
          }
        }
      }
      _error = update.error;
      _loadingStatus = false;
    });
    unawaited(_refreshMockLocationSnapshot());
  }

  void _handleStreamError(Object error) {
    if (!mounted) return;
    setState(() {
      _error = error is PlatformException
          ? error.code
          : 'telephony_unavailable';
      _loadingStatus = false;
    });
  }

  String _errorMessage(AppLocalizations l10n, String? code) => switch (code) {
    'unsupported' => l10n.networkStatusUnsupported,
    'permission_required' => l10n.networkStatusPermissionRequired,
    _ => l10n.networkStatusUnavailable,
  };

  String _registrationLabel(
    AppLocalizations l10n,
    VoiceRegistrationState state,
  ) => switch (state) {
    VoiceRegistrationState.inService => l10n.networkStatusInService,
    VoiceRegistrationState.outOfService => l10n.networkStatusOutOfService,
    VoiceRegistrationState.emergencyOnly => l10n.networkStatusEmergencyOnly,
    VoiceRegistrationState.radioOff => l10n.networkStatusRadioOff,
    VoiceRegistrationState.unknown => l10n.unknown,
  };

  Widget _buildCardContainer({required Widget child, bool subtle = false}) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: subtle ? tokens.cockpitSurface : tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: child,
      ),
    );
  }

  Widget _buildThreeDConsistencyCard() {
    final tokens = PilotThemeTokens.of(context);
    final settings = AppSettings();
    final simReady = _subscriptions.any(
      (s) => s.voiceRegistrationState == VoiceRegistrationState.inService,
    );
    final proxyReady = settings.proxyLinkageEnabled;
    final gnssReady =
        (_mockStatus?.isMocking ?? false) ||
        settings.mockLocationLinkageEnabled;
    final readyCount =
        (simReady ? 1 : 0) + (proxyReady ? 1 : 0) + (gnssReady ? 1 : 0);

    Widget nodePill(
      IconData icon,
      String label,
      bool active,
      Color activeTone,
    ) {
      final color = active ? activeTone : tokens.textSecondary;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? activeTone.withValues(alpha: tokens.isDark ? 0.18 : 0.10)
              : tokens.cockpitSurface,
          borderRadius: BorderRadius.circular(tokens.smallRadius),
          border: Border.all(
            color: active
                ? activeTone.withValues(alpha: tokens.isDark ? 0.58 : 0.42)
                : tokens.border,
            width: active ? 1.3 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14.5, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: active ? activeTone : tokens.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return _buildCardContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              KeepAliveRingDial(
                progress: readyCount / 3.0,
                centerText: '$readyCount/3',
                subText: '一致性',
                size: 54,
                accentColor: readyCount == 3
                    ? tokens.secondary
                    : (readyCount >= 2 ? tokens.primary : tokens.warning),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '3D 环境一致性态势',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      readyCount == 3
                          ? '基带驻网、代理出口与虚拟定位三元链路已对齐'
                          : '切卡时可自动同步移动数据防护、FlClash 节点与代表城市坐标',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.38,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final useWrap = box.maxWidth < 330 || textScale > 1.18;
              final p1 = nodePill(
                Icons.cell_tower_rounded,
                simReady ? '基带驻网' : '基带待命',
                simReady,
                tokens.success,
              );
              final p2 = nodePill(
                Icons.router_rounded,
                proxyReady ? '代理已联动' : '代理独立',
                proxyReady,
                tokens.cyan,
              );
              final p3 = nodePill(
                Icons.explore_rounded,
                gnssReady ? '定位已协同' : '真实定位',
                gnssReady,
                tokens.secondary,
              );
              if (useWrap) {
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [p1, p2, p3],
                );
              }
              return Row(
                children: [
                  Expanded(child: p1),
                  const SizedBox(width: 8),
                  Expanded(child: p2),
                  const SizedBox(width: 8),
                  Expanded(child: p3),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionCard(AppLocalizations l10n) {
    final tokens = PilotThemeTokens.of(context);
    return _buildCardContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.phonelink_lock_outlined,
                tone: tokens.warning,
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.networkStatusPermissionRequired,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            l10n.networkStatusPermissionMessage,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 44,
            child: FilledButton.icon(
              onPressed: _checkingPermission
                  ? null
                  : _permissionPermanentlyDenied
                  ? _openSettings
                  : _requestPermission,
              style: FilledButton.styleFrom(
                backgroundColor: tokens.primarySolid,
                foregroundColor: tokens.switchThumbOn,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                ),
              ),
              icon: const Icon(Icons.phonelink_lock_outlined, size: 18),
              label: Text(
                _permissionPermanentlyDenied
                    ? l10n.openSettings
                    : l10n.networkStatusGrantPermission,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageCard(String message) {
    final tokens = PilotThemeTokens.of(context);
    return _buildCardContainer(
      subtle: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PilotIconBox(
            icon: Icons.info_outline_rounded,
            tone: tokens.primary,
            size: 34,
            iconSize: 17,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscriptionCard(
    AppLocalizations l10n,
    NetworkStatusSubscription subscription,
  ) {
    final tokens = PilotThemeTokens.of(context);
    final displayName = subscription.displayName?.trim();
    final carrierName = subscription.carrierName?.trim();
    final title = displayName != null && displayName.isNotEmpty
        ? displayName
        : carrierName != null && carrierName.isNotEmpty
        ? carrierName
        : l10n.networkStatusSubscription;
    final slot = subscription.slotIndex >= 0
        ? l10n.networkStatusSlot(subscription.slotIndex + 1)
        : l10n.unknown;
    final signalParts = <String>[];
    if (subscription.signalDbm != null) {
      signalParts.add('${subscription.signalDbm} dBm');
    }
    if (subscription.signalLevel != null) {
      signalParts.add('${subscription.signalLevel}/4');
    }
    final signal = signalParts.isEmpty ? l10n.unknown : signalParts.join(' · ');
    final inService =
        subscription.voiceRegistrationState == VoiceRegistrationState.inService;
    final regTone = inService
        ? tokens.success
        : (subscription.voiceRegistrationState ==
                  VoiceRegistrationState.emergencyOnly
              ? tokens.warning
              : tokens.textSecondary);
    final regLabel = subscription.error == null
        ? _registrationLabel(l10n, subscription.voiceRegistrationState)
        : _errorMessage(l10n, subscription.error);

    return _buildCardContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: inService
                    ? Icons.sim_card_rounded
                    : Icons.sim_card_outlined,
                tone: inService ? tokens.success : tokens.textSecondary,
                size: 38,
                iconSize: 19,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      slot,
                      style: tokens.tabularStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 148),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: inService
                        ? tokens.semanticPillDecoration(regTone, radius: 6)
                        : tokens.neutralPillDecoration(radius: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: regTone,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            regLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: inService ? regTone : tokens.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: tokens.borderSubtle),
          const SizedBox(height: 8),
          if (carrierName != null && carrierName.isNotEmpty)
            _NetworkStatusRow(
              label: l10n.networkStatusCarrier,
              value: carrierName,
            ),
          _NetworkStatusRow(
            label: l10n.networkStatusVoiceRegistration,
            value: regLabel,
          ),
          _NetworkStatusRow(
            label: l10n.networkStatusRoaming,
            value: subscription.roaming == null
                ? l10n.unknown
                : subscription.roaming!
                ? l10n.networkStatusYes
                : l10n.networkStatusNo,
          ),
          _NetworkStatusRow(
            label: l10n.networkStatusSignal,
            value: signal,
            tabular: true,
          ),
          if ((_signalHistoryBySlot[subscription.slotIndex] ?? const <int>[])
              .isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.smallRadius),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: SignalAreaSparkline(
                samplesDbm:
                    _signalHistoryBySlot[subscription.slotIndex] ??
                    const <int>[],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final isMobileDock =
        widget.embeddedInHub && MediaQuery.sizeOf(context).width < 840;
    final bottomPad =
        (isMobileDock ? 96.0 : 28.0) + MediaQuery.paddingOf(context).bottom;

    final listBody = RefreshIndicator(
      color: tokens.primary,
      backgroundColor: tokens.surface,
      onRefresh: _refreshStatus,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
        children: [
          _buildThreeDConsistencyCard(),
          _buildCardContainer(
            subtle: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PilotIconBox(
                  icon: Icons.privacy_tip_outlined,
                  tone: tokens.primary,
                  size: 34,
                  iconSize: 17,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.networkStatusPrivacy,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_checkingAvailability || _checkingPermission)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(child: LoadingSpinner(color: tokens.primary)),
            )
          else if (!_supported)
            _buildMessageCard(l10n.networkStatusUnsupported)
          else if (!_permissionGranted)
            _buildPermissionCard(l10n)
          else if (_error != null)
            _buildMessageCard(_errorMessage(l10n, _error))
          else if (_loadingStatus && _subscriptions.isEmpty)
            _buildMessageCard(l10n.networkStatusWaiting)
          else if (_subscriptions.isEmpty)
            _buildMessageCard(l10n.networkStatusNoSubscriptions)
          else ...[
            for (final subscription in _subscriptions)
              _buildSubscriptionCard(l10n, subscription),
          ],
          if (widget.controller != null)
            VowifiControlCard(controller: widget.controller!),
          _buildCardContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PilotIconBox(
                      icon: Icons.wifi_calling_3_rounded,
                      tone: tokens.secondary,
                      size: 38,
                      iconSize: 19,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '内置 Wi-Fi 通话控制台（免 Root）',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'IKEv2 / IPsec / IMS 直连引擎 · 短信与语音双栈',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '无需 Root 修改系统 IMS 开关：通过内置 IKEv2/IPsec/IMS 引擎直连拉起海外卡 Wi-Fi 通话，支持实时连接日志、查看/修改配置、收发信息与 12 键拨号键盘。',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 44,
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const VoWifiConsolePage(),
                        ),
                      );
                    },
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                      ),
                    ),
                    icon: const Icon(Icons.wifi_calling_3_rounded, size: 18),
                    label: const Text(
                      '打开 Wi-Fi 通话控制台',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_supported && _permissionGranted) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                l10n.networkStatusLimits,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: tokens.textTertiary,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (widget.embeddedInHub) {
      return listBody;
    }

    return StyledHeaderScaffold(
      title: l10n.networkStatusTitle,
      subtitle: l10n.networkStatusSubtitle,
      showBackButton: ModalRoute.of(context)?.canPop ?? false,
      actions: [
        IconButton(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          onPressed: _permissionGranted && !_loadingStatus
              ? _refreshStatus
              : null,
          tooltip: l10n.refresh,
          icon: Icon(
            Icons.refresh_rounded,
            color: tokens.textPrimary,
            size: 20,
          ),
        ),
      ],
      body: listBody,
    );
  }
}

class _NetworkStatusRow extends StatelessWidget {
  const _NetworkStatusRow({
    required this.label,
    required this.value,
    this.tabular = false,
  });

  final String label;
  final String value;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: tokens.textSecondary),
            ),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: tabular
                  ? tokens.tabularStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    )
                  : TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
