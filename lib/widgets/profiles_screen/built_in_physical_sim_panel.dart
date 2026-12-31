import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../pages/card_ledger_page.dart';
import '../../services/card_ledger_service.dart';
import '../../services/location_mapping_resolver.dart';
import '../../services/mock_location_service.dart';
import '../../services/physical_sim_slot_service.dart';
import '../../services/proxy_linkage_service.dart';
import '../../services/proxy_mapping_resolver.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/otp.dart';
import '../../utils/swallowed_error.dart';
import '../common/pilot_visuals.dart';

/// Titanium Cockpit interactive control panel for a non-eUICC (or currently
/// powered-off) physical SIM card inserted in a built-in Android slot (`SIM 1` / `SIM 2`).
///
/// Works 100% rootlessly across all carriers (e.g. Skinny NZ, giffgaff UK,
/// 3HK, Ultra Mobile US, domestic CN SIMs) with automatic live updates on SIM swap.
class BuiltInPhysicalSimPanel extends StatefulWidget {
  const BuiltInPhysicalSimPanel({
    super.key,
    required this.slotIndex,
    required this.onRetryEuicc,
    required this.onAboutAram,
    this.service,
    this.ledgerService,
  });

  final int slotIndex;
  final VoidCallback onRetryEuicc;
  final VoidCallback onAboutAram;
  final PhysicalSimSlotService? service;
  final CardLedgerService? ledgerService;

  @override
  State<BuiltInPhysicalSimPanel> createState() => _BuiltInPhysicalSimPanelState();
}

class _BuiltInPhysicalSimPanelState extends State<BuiltInPhysicalSimPanel>
    with WidgetsBindingObserver {
  static final Logger _log = Logger('BuiltInPhysicalSimPanel');

  late final PhysicalSimSlotService _service =
      widget.service ?? PhysicalSimSlotService.instance;
  late final CardLedgerService _ledger =
      widget.ledgerService ?? CardLedgerService();

  bool _revealIdentifiers = false;
  bool _smsExpanded = false;
  bool _smsLoading = false;
  bool _linkingEnvironment = false;
  bool _syncingLedger = false;
  String? _smsError;
  List<PhysicalSlotSmsItem> _smsItems = const <PhysicalSlotSmsItem>[];
  ProfileLedgerEntry? _ledgerEntry;
  int _boundServiceCount = 0;
  Timer? _countdownTicker;
  String? _lastObservedLedgerKey;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.addListener(_onServiceChanged);
    AppSettings().addListener(_onSettingsChanged);
    CardLedgerService.revision.addListener(_reloadLedgerEntry);
    _syncCountdownTicker();
    unawaited(_reloadLedgerEntry());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_service.refresh(silent: true));
    }
  }

  @override
  void didUpdateWidget(covariant BuiltInPhysicalSimPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slotIndex != widget.slotIndex) {
      _smsItems = const <PhysicalSlotSmsItem>[];
      _smsError = null;
      _syncCountdownTicker();
      unawaited(_reloadLedgerEntry());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdownTicker?.cancel();
    _service.removeListener(_onServiceChanged);
    AppSettings().removeListener(_onSettingsChanged);
    CardLedgerService.revision.removeListener(_reloadLedgerEntry);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _onServiceChanged() {
    if (!mounted) return;
    _syncCountdownTicker();
    final slot = _service.slotAt(widget.slotIndex);
    final nextKey = slot?.ledgerKey;
    if (nextKey != _lastObservedLedgerKey) {
      _lastObservedLedgerKey = nextKey;
      unawaited(_reloadLedgerEntry());
      if (_smsExpanded) {
        unawaited(_loadSlotSms());
      }
    }
    setState(() {});
  }

  void _syncCountdownTicker() {
    final activeTemp = _service.tempSession;
    final needsTick = activeTemp != null && activeTemp.slotIndex == widget.slotIndex;
    if (needsTick && _countdownTicker == null) {
      _countdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
      });
    } else if (!needsTick && _countdownTicker != null) {
      _countdownTicker?.cancel();
      _countdownTicker = null;
    }
  }

  Future<void> _reloadLedgerEntry() async {
    final slot = _service.slotAt(widget.slotIndex);
    if (slot == null) return;
    try {
      if (slot.normalizedIccid != null && slot.normalizedIccid!.length >= 15) {
        await _ledger.upgradeSyntheticPhysicalSlotKey(
          slotIndex: slot.slotIndex,
          mcc: slot.mcc,
          mnc: slot.mnc,
          realIccid: slot.normalizedIccid!,
        );
      }
      var entry = await _ledger.getLedger(slot.ledgerKey);
      if (entry == null && slot.normalizedIccid != null) {
        final fallbackSyntheticKey =
            'phys_slot_${slot.slotIndex}_${slot.mcc ?? '000'}${slot.mnc ?? '00'}_${slot.subscriptionId ?? 0}';
        entry = await _ledger.getLedger(fallbackSyntheticKey);
      }
      if (entry == null && slot.phoneNumber != null && slot.phoneNumber!.isNotEmpty) {
        final all = await _ledger.listLedgers();
        for (final candidate in all) {
          if (candidate.phoneNumber != null &&
              candidate.phoneNumber!.trim() == slot.phoneNumber!.trim()) {
            entry = candidate;
            break;
          }
        }
      }
      final effectiveKey = entry?.iccid ?? slot.ledgerKey;
      final bindings = await _ledger.listBindingsForIccid(effectiveKey);
      if (!mounted) return;
      setState(() {
        _ledgerEntry = entry;
        _boundServiceCount = bindings.length;
      });
    } catch (e, st) {
      logSwallowed(_log, 'reloadPhysicalSlotLedger', e, st);
    }
  }

  bool get _effectiveRevealIdentifiers =>
      _revealIdentifiers || AppSettings().revealSensitiveProfileData;

  String _maskMiddle(String raw, {int head = 5, int tail = 4}) {
    final clean = raw.trim();
    if (_effectiveRevealIdentifiers || clean.length <= head + tail) return clean;
    return '${clean.substring(0, head)}••••${clean.substring(clean.length - tail)}';
  }

  Future<void> _copyText(String value, String label) async {
    unawaited(HapticFeedback.lightImpact());
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 $label')),
    );
  }

  Future<void> _handleToggleSlot(PhysicalSimSlotInfo slot, bool targetEnabled) async {
    unawaited(HapticFeedback.lightImpact());
    final caps = _service.capabilities;
    if (!caps.canDirectToggle) {
      if (caps.shizukuRunning && !caps.shizukuPermissionGranted) {
        final granted = await _service.requestShizukuPermission();
        if (!granted) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('未获得 Shizuku 授权，正在打开系统双卡设置…')),
          );
          await _service.openSystemSimSettings();
          return;
        }
      } else {
        await _service.openSystemSimSettings();
        return;
      }
    }

    final res = await _service.setSlotEnabled(
      slot.slotIndex,
      enabled: targetEnabled,
      subscriptionId: slot.subscriptionId,
    );
    if (!mounted) return;
    if (res.ok) {
      final guardNote = (targetEnabled && res.roamingDataLocked)
          ? '（已自动关闭数据漫游防偷跑流量）'
          : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targetEnabled
                ? '已开启 ${slot.slotLabel} · ${slot.effectiveCarrierTitle}$guardNote'
                : '已关闭 ${slot.slotLabel} · ${slot.effectiveCarrierTitle}（省电断电）',
          ),
        ),
      );
      if (targetEnabled && slot.isEuicc) {
        Future<void>.delayed(const Duration(milliseconds: 1200), () {
          if (mounted) widget.onRetryEuicc();
        });
      }
    } else if (res.needsShizuku) {
      await _service.openSystemSimSettings();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('切换卡槽状态失败：${res.errorMessage ?? res.errorCode ?? '未知错误'}')),
      );
    }
  }

  Future<void> _handleTemp5MinEnable(PhysicalSimSlotInfo slot) async {
    unawaited(HapticFeedback.lightImpact());
    final caps = _service.capabilities;
    if (!caps.canDirectToggle) {
      if (caps.shizukuRunning && !caps.shizukuPermissionGranted) {
        final granted = await _service.requestShizukuPermission();
        if (!granted) return;
      } else if (caps.shizukuInstalled && !caps.shizukuRunning) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先在 Shizuku 中开启无线调试服务，即可使用 5 分钟临时自动开关卡')),
        );
        await _service.openShizukuApp();
        return;
      } else {
        await _service.openSystemSimSettings();
        return;
      }
    }

    final res = await _service.startTemporaryEnable(slot.slotIndex);
    if (!mounted) return;
    if (res.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已临时开启 ${slot.effectiveCarrierTitle} 5 分钟接码，到期将自动关回省电状态',
          ),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('启动临时开卡失败：${res.errorMessage ?? res.errorCode ?? '未知错误'}')),
      );
    }
  }

  Future<void> _handleSyncLedger(PhysicalSimSlotInfo slot) async {
    if (_syncingLedger) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() => _syncingLedger = true);
    try {
      final key = _ledgerEntry?.iccid ?? slot.ledgerKey;
      final existing = _ledgerEntry ?? await _ledger.getLedger(key);
      final now = DateTime.now();
      final cycleDays = existing?.cycleDays ?? slot.suggestedKeepAliveDays;
      final carrier = slot.matchedCarrier;
      final entry = ProfileLedgerEntry(
        iccid: slot.normalizedIccid ?? key,
        displayLabel: existing?.displayLabel ?? slot.effectiveCarrierTitle,
        phoneNumber: existing?.phoneNumber ?? slot.phoneNumber,
        secondaryPhoneNumber: existing?.secondaryPhoneNumber,
        balance: existing?.balance,
        currency: existing?.currency ?? slot.defaultCurrency,
        cycleCost: existing?.cycleCost,
        cycleDays: cycleDays,
        lastKeepaliveMs: existing?.lastKeepaliveMs ?? now.millisecondsSinceEpoch,
        nextExpiryMs: existing?.nextExpiryMs ??
            now.add(Duration(days: cycleDays)).millisecondsSinceEpoch,
        keepaliveMethod:
            existing?.keepaliveMethod ??
            carrier?.keepaliveHint ??
            '基带漫游收码 / 充值续期保号',
        keepaliveSmsPeer: existing?.keepaliveSmsPeer,
        keepaliveSmsBody: existing?.keepaliveSmsBody,
        notes: existing?.notes ??
            '内置 ${slot.slotLabel}${slot.plmnLabel != null ? ' · PLMN ${slot.plmnLabel}' : ''}',
        updatedAtMs: now.millisecondsSinceEpoch,
      );
      await _ledger.upsertLedger(entry);
      await _reloadLedgerEntry();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已将「${entry.displayLabel}」同步至保号账本与桌面小组件'),
          action: SnackBarAction(
            label: '打开账本',
            onPressed: () => _openCardLedgerPage(slot),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('同步保号账本失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _syncingLedger = false);
    }
  }

  void _openCardLedgerPage(PhysicalSimSlotInfo slot, {int initialTab = 0}) {
    final key = _ledgerEntry?.iccid ?? slot.ledgerKey;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CardLedgerPage(
          initialTab: initialTab,
          connectedCards: [
            ConnectedCardRef(
              iccid: key,
              label: '${slot.slotLabel} · ${slot.effectiveCarrierTitle}',
              phoneNumber: slot.phoneNumber,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleApply3DEnvironment(PhysicalSimSlotInfo slot) async {
    if (_linkingEnvironment) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() => _linkingEnvironment = true);
    final settings = AppSettings();
    final summaryParts = <String>[];
    final proxyService = ProxyLinkageService(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    try {
      // 1. Proxy Node Linkage (Clash / Mihomo / sing-box)
      final groups = await proxyService.getSelectorGroups();
      if (groups.isNotEmpty) {
        final targetGroup = groups.firstWhere(
          (g) => g.name == settings.proxyTargetGroup,
          orElse: () => groups.first,
        );
        final match = const ProxyMappingResolver().resolveNode(
          candidates: targetGroup.all,
          iccid: slot.normalizedIccid ?? slot.ledgerKey,
          alias: slot.effectiveCarrierTitle,
          mcc: slot.mcc,
          carrierName: slot.simOperatorName,
          customRules: settings.proxyCustomRules,
        );
        if (match.matched && match.nodeName != null) {
          final sw = await proxyService.selectNode(targetGroup.name, match.nodeName!);
          if (sw.success) {
            summaryParts.add('代理已切至「${match.nodeName}」');
          }
        } else {
          summaryParts.add('未匹配到 ${slot.resolvedCountryIso} 代理节点');
        }
      } else {
        summaryParts.add('本地代理控制器未连接');
      }

      // 2. Virtual GNSS Location Linkage
      final locMatch = const LocationMappingResolver().resolveLocation(
        iccid: slot.normalizedIccid ?? slot.ledgerKey,
        alias: slot.effectiveCarrierTitle,
        mcc: slot.mcc,
        customRules: settings.mockLocationCustomRules,
      );
      if (locMatch.coordinate != null) {
        final coord = locMatch.coordinate!;
        const mockService = MockLocationService();
        final shizukuOk = await mockService.isShizukuAvailable();
        final systemMockOk = await mockService.isMockApp();
        if (shizukuOk || systemMockOk) {
          final injected = await mockService.startMockLocation(
            latitude: coord.latitude,
            longitude: coord.longitude,
            mode: shizukuOk ? 'shizuku' : 'system',
            label: '${slot.resolvedCountryIso} · ${coord.cityName}',
          );
          if (injected) {
            summaryParts.add('定位已切至 ${coord.cityName}');
          }
        } else {
          summaryParts.add('未授权模拟位置（可在 3D 联动页开启）');
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(summaryParts.join(' · '))),
      );
    } finally {
      proxyService.close();
      if (mounted) setState(() => _linkingEnvironment = false);
    }
  }

  Future<void> _toggleSmsSection(PhysicalSimSlotInfo slot) async {
    unawaited(HapticFeedback.selectionClick());
    final next = !_smsExpanded;
    setState(() => _smsExpanded = next);
    if (next) {
      await _loadSlotSms();
    }
  }

  Future<void> _loadSlotSms() async {
    if (_smsLoading) return;
    setState(() {
      _smsLoading = true;
      _smsError = null;
    });
    try {
      if (!_service.capabilities.hasReadSms) {
        final status = await Permission.sms.request();
        await _service.refresh(silent: true);
        if (!status.isGranted) {
          if (!mounted) return;
          setState(() {
            _smsError = '需要授予短信读取权限后，才能按卡槽列出此卡历史验证码短信。';
          });
          return;
        }
      }
      final res = await _service.fetchSlotSms(widget.slotIndex, limit: 15);
      if (!mounted) return;
      setState(() {
        if (res.ok) {
          _smsItems = res.messages;
          _smsError = null;
        } else {
          _smsError = res.errorMessage ?? res.errorCode ?? '读取卡槽短信失败';
        }
      });
    } finally {
      if (mounted) setState(() => _smsLoading = false);
    }
  }

  Future<void> _requestPhoneNumbersPermission() async {
    final status = await Permission.phone.request();
    if (status.isGranted) {
      await _service.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final slot = _service.slotAt(widget.slotIndex);
    if (slot == null || !slot.cardPresent) {
      return const SizedBox.shrink();
    }
    final caps = _service.capabilities;
    final busy = _service.isSlotBusy(widget.slotIndex);
    final tempSession = _service.tempSession?.slotIndex == widget.slotIndex
        ? _service.tempSession
        : null;
    final carrierRef = slot.matchedCarrier;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 104 + bottomSafe),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tempSession != null) ...[
                _buildTempCountdownBanner(tokens, slot, tempSession, busy),
                const SizedBox(height: 12),
              ],
              _buildHeroSimCard(tokens, slot, caps, busy, carrierRef),
              const SizedBox(height: 12),
              if (!caps.canDirectToggle) ...[
                _buildRootlessPrivilegeBanner(tokens, caps),
                const SizedBox(height: 12),
              ],
              _buildActionGrid(tokens, slot, caps, busy),
              if (_smsExpanded) ...[
                const SizedBox(height: 12),
                _buildSlotSmsSection(tokens, slot),
              ],
              const SizedBox(height: 12),
              _buildHardwareCapabilityNote(tokens, slot, carrierRef),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTempCountdownBanner(
    PilotThemeTokens tokens,
    PhysicalSimSlotInfo slot,
    TempPhysicalSlotSession session,
    bool busy,
  ) {
    final rem = session.remainingAt(DateTime.now());
    final mm = rem.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = rem.inSeconds.remainder(60).toString().padLeft(2, '0');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.warning.withValues(alpha: tokens.isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(
          color: tokens.warning.withValues(alpha: tokens.isDark ? 0.40 : 0.30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.timer_outlined,
                tone: tokens.warning,
                size: 34,
                iconSize: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '5 分钟临时开卡接码进行中',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      session.roamingDataLocked
                          ? '已锁定关闭数据漫游 · 到期自动关闭卡槽省电'
                          : '到期自动关闭卡槽省电',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: tokens.semanticPillDecoration(tokens.warning),
                child: Text(
                  '$mm:$ss',
                  style: tokens.tabularStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: tokens.warning,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PilotSecondaryButton(
                label: '立即关卡省电',
                icon: Icons.power_settings_new_rounded,
                compact: true,
                isLoading: busy,
                onPressed: busy
                    ? null
                    : () => unawaited(_service.revertTemporaryEnableNow()),
              ),
              PilotSecondaryButton(
                label: '转为持久开启',
                icon: Icons.push_pin_outlined,
                compact: true,
                onPressed: busy
                    ? null
                    : () => unawaited(_service.promoteTemporaryToPermanent()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSimCard(
    PilotThemeTokens tokens,
    PhysicalSimSlotInfo slot,
    PhysicalSimCapabilities caps,
    bool busy,
    dynamic carrierRef,
  ) {
    final isOnline = slot.isInService;
    final statusLabel = !slot.enabled
        ? '已停用'
        : (isOnline
            ? (slot.roaming ? '漫游驻网' : '已在网')
            : '搜网中');
    final Color? statusTone = !slot.enabled
        ? null
        : (isOnline ? tokens.success : tokens.warning);
    final statusTextColor = !slot.enabled
        ? tokens.textSecondary
        : (isOnline ? tokens.success : tokens.warning);

    final ledgerDays = _ledgerEntry?.daysUntilExpiry();

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          gradient: slot.enabled ? tokens.heroCardGradient : null,
          color: slot.enabled ? null : tokens.surface,
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          border: Border.all(
            color: slot.enabled ? tokens.borderActive : tokens.border,
            width: slot.enabled ? 1.4 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: tokens.cardShadow,
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row: Country Badge + Carrier Name + Status + Power Switch
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                IsoCountryBadge(
                  isoCode: slot.resolvedCountryIso,
                  mcc: slot.mcc,
                  mnc: slot.mnc,
                  iccid: slot.normalizedIccid,
                  carrierHint: slot.effectiveCarrierTitle,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        slot.effectiveCarrierTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: statusTone != null
                                ? tokens.semanticPillDecoration(statusTone)
                                : tokens.neutralPillDecoration(),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: statusTextColor,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    statusLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: statusTextColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: tokens.neutralPillDecoration(),
                            child: Text(
                              '${slot.slotLabel} · 普通实体卡',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                          if (ledgerDays != null)
                            GestureDetector(
                              onTap: () => _openCardLedgerPage(slot, initialTab: 0),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: ledgerDays <= 7
                                    ? tokens.semanticPillDecoration(
                                      tokens.warning,
                                    )
                                    : tokens.neutralPillDecoration(),
                                child: Text(
                                  ledgerDays < 0
                                      ? '保号逾期 ${-ledgerDays}d'
                                      : '保号余 ${ledgerDays}d',
                                  style: tokens.tabularStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: ledgerDays <= 7
                                        ? tokens.warning
                                        : tokens.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          if (_boundServiceCount > 0)
                            GestureDetector(
                              onTap: () => _openCardLedgerPage(slot, initialTab: 2),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: tokens.neutralPillDecoration(),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.link_rounded,
                                      size: 12,
                                      color: tokens.textSecondary,
                                    ),
                                    const SizedBox(width: 3.5),
                                    Text(
                                      '已绑 $_boundServiceCount 服务',
                                      style: tokens.tabularStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                PilotSwitch(
                  value: slot.enabled,
                  isLoading: busy,
                  semanticLabel: slot.enabled ? '停用此实体卡槽' : '启用此实体卡槽',
                  onChanged: (next) => unawaited(_handleToggleSlot(slot, next)),
                ),
              ],
            ),

            const SizedBox(height: 14),

            // Recessed Hardware Telemetry Bay
            Container(
              decoration: BoxDecoration(
                color: slot.enabled ? tokens.heroBaySurface : tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(color: tokens.borderSubtle),
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.memory_rounded,
                        size: 15,
                        color: tokens.cyan,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          caps.canDirectToggle
                              ? '免 Root 特权直读 (${slot.privilegeSource == 'adb_bridge' ? 'ADB 桥接' : 'Shizuku'})'
                              : '免 Root 基带探测模式',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 36,
                        width: 36,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: _effectiveRevealIdentifiers
                              ? '隐藏完整号码与卡号'
                              : '显示完整号码与卡号',
                          icon: Icon(
                            _effectiveRevealIdentifiers
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 17,
                            color: tokens.textSecondary,
                          ),
                          onPressed: () {
                            unawaited(HapticFeedback.selectionClick());
                            if (AppSettings().revealSensitiveProfileData &&
                                !_revealIdentifiers) {
                              AppSettings().setRevealSensitiveProfileData(false);
                            } else {
                              setState(
                                () => _revealIdentifiers = !_revealIdentifiers,
                              );
                            }
                          },
                        ),
                      ),
                      SizedBox(
                        height: 36,
                        width: 36,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: '刷新卡槽状态',
                          icon: Icon(
                            Icons.refresh_rounded,
                            size: 17,
                            color: tokens.textSecondary,
                          ),
                          onPressed: () => unawaited(_service.refresh()),
                        ),
                      ),
                    ],
                  ),
                  Divider(height: 14, color: tokens.borderSubtle),
                  _buildTelemetryRow(
                    tokens,
                    label: '归属 PLMN',
                    value: [
                      if (slot.plmnLabel != null) slot.plmnLabel!,
                      if (carrierRef != null) carrierRef.country as String else slot.resolvedCountryIso,
                    ].join(' · '),
                    mono: true,
                  ),
                  const SizedBox(height: 8),
                  _buildTelemetryRow(
                    tokens,
                    label: '本机号码',
                    value: slot.phoneNumber != null
                        ? _maskMiddle(slot.phoneNumber!, head: 4, tail: 3)
                        : (!slot.enabled && !caps.canDirectToggle
                            ? '开启此卡或启动 Shizuku 后可读取'
                            : (!caps.hasReadPhoneNumbers && !caps.canDirectToggle
                                ? '点击授权读取号码'
                                : '卡内未写入 MSISDN')),
                    mono: slot.phoneNumber != null,
                    muted: slot.phoneNumber == null &&
                        (!slot.enabled && !caps.canDirectToggle),
                    onCopy: slot.phoneNumber != null
                        ? () => _copyText(slot.phoneNumber!, '本机号码')
                        : null,
                    onTapAction: (slot.phoneNumber == null &&
                            slot.enabled &&
                            !caps.hasReadPhoneNumbers &&
                            !caps.canDirectToggle)
                        ? _requestPhoneNumbersPermission
                        : null,
                  ),
                  const SizedBox(height: 8),
                  _buildTelemetryRow(
                    tokens,
                    label: '卡片 ICCID',
                    value: slot.normalizedIccid != null
                        ? _maskMiddle(slot.normalizedIccid!, head: 6, tail: 4)
                        : '开启 Shizuku 免 Root 可直读 20 位 ICCID',
                    mono: slot.normalizedIccid != null,
                    muted: slot.normalizedIccid == null,
                    onCopy: slot.normalizedIccid != null
                        ? () => _copyText(slot.normalizedIccid!, 'ICCID')
                        : null,
                  ),
                  if (slot.imsi != null) ...[
                    const SizedBox(height: 8),
                    _buildTelemetryRow(
                      tokens,
                      label: '卡片 IMSI',
                      value: _maskMiddle(slot.imsi!, head: 5, tail: 3),
                      mono: true,
                      onCopy: () => _copyText(slot.imsi!, 'IMSI'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  _buildTelemetryRow(
                    tokens,
                    label: '驻网与信号',
                    value: !slot.enabled
                        ? '卡槽射频已关闭（零待机耗电）'
                        : [
                            slot.networkOperatorName ?? (isOnline ? '已驻网' : '无服务'),
                            if (slot.networkType != null) slot.networkType!,
                            if (slot.signalDbm != null) '${slot.signalDbm} dBm',
                            if (slot.dataRoamingEnabled == false) '数据漫游已关',
                          ].join(' · '),
                    mono: slot.enabled && slot.signalDbm != null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTelemetryRow(
    PilotThemeTokens tokens, {
    required String label,
    required String value,
    bool mono = false,
    bool muted = false,
    VoidCallback? onCopy,
    VoidCallback? onTapAction,
  }) {
    final valueWidget = Text(
      value,
      textAlign: TextAlign.right,
      style: mono
          ? tokens.tabularStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: muted ? tokens.textTertiary : tokens.textPrimary,
            )
          : TextStyle(
              fontSize: 12.5,
              fontWeight: onTapAction != null ? FontWeight.w700 : FontWeight.w500,
              color: onTapAction != null
                  ? tokens.primary
                  : (muted ? tokens.textTertiary : tokens.textPrimary),
            ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: tokens.textSecondary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: onTapAction != null
              ? GestureDetector(
                  onTap: onTapAction,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: valueWidget,
                  ),
                )
              : valueWidget,
        ),
        if (onCopy != null) ...[
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onCopy,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                Icons.copy_rounded,
                size: 14,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRootlessPrivilegeBanner(
    PilotThemeTokens tokens,
    PhysicalSimCapabilities caps,
  ) {
    final String title;
    final String subtitle;
    if (caps.shizukuRunning && !caps.shizukuPermissionGranted) {
      title = '检测到 Shizuku 正在运行（免 Root）';
      subtitle = '点按一键授权后，无需跳转系统设置即可在 App 内直接开关此卡、启用 5 分钟临时接码并读取完整 ICCID。';
    } else if (caps.shizukuInstalled && !caps.shizukuRunning) {
      title = '已安装 Shizuku（当前未启动服务）';
      subtitle = '开启 Shizuku 无线调试服务后，即可在 App 内直接一键开关此实体卡槽；当前也可跳系统双卡设置手动开关。';
    } else {
      title = '免 Root 应用内直接开关卡提示';
      subtitle = '配合免 Root 的 Shizuku（无线调试激活）可在 App 内直接一键开关此实体卡槽；未安装时可一键跳转系统双卡设置。';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.bolt_rounded,
                tone: tokens.violet,
                size: 34,
                iconSize: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (caps.shizukuRunning && !caps.shizukuPermissionGranted)
                PilotSecondaryButton(
                  label: '授权 Shizuku 直控',
                  icon: Icons.verified_user_outlined,
                  tone: tokens.primary,
                  compact: true,
                  onPressed: () => unawaited(_service.requestShizukuPermission()),
                )
              else if (caps.shizukuInstalled && !caps.shizukuRunning)
                PilotSecondaryButton(
                  label: '打开 Shizuku 启动',
                  icon: Icons.open_in_new_rounded,
                  tone: tokens.violet,
                  compact: true,
                  onPressed: () => unawaited(_service.openShizukuApp()),
                ),
              PilotSecondaryButton(
                label: '系统双卡设置',
                icon: Icons.settings_cell_rounded,
                compact: true,
                onPressed: () => unawaited(_service.openSystemSimSettings()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionGrid(
    PilotThemeTokens tokens,
    PhysicalSimSlotInfo slot,
    PhysicalSimCapabilities caps,
    bool busy,
  ) {
    final hasTemp = _service.tempSession?.slotIndex == slot.slotIndex;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Primary Solid CTA (max 1 solid primary CTA in viewport per Titanium spec)
        if (!slot.enabled && !hasTemp)
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: FilledButton(
              onPressed: busy ? null : () => unawaited(_handleTemp5MinEnable(slot)),
              style: FilledButton.styleFrom(
                backgroundColor: tokens.primarySolid,
                foregroundColor: tokens.switchThumbOn,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.timer_outlined, size: 18),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      caps.canDirectToggle
                          ? '5 分钟临时开卡接码（防漫游流量 & 到期关卡）'
                          : '开启此卡接码（${caps.shizukuRunning ? '授权 Shizuku 直控' : '跳系统双卡设置'}）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (!slot.enabled && !hasTemp) const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1.0);
            final twoCols = constraints.maxWidth >= 340 && textScale <= 1.25;
            final tiles = <Widget>[
              _buildActionCardTile(
                tokens,
                icon: _ledgerEntry != null
                    ? Icons.event_available_rounded
                    : Icons.account_balance_wallet_outlined,
                tone: tokens.gold,
                title: _ledgerEntry != null ? '保号账本已建档' : '同步保号账本',
                subtitle: _ledgerEntry != null
                    ? '查看周期与防丢绑定'
                    : '加入桌面小组件提醒',
                isLoading: _syncingLedger,
                onTap: () {
                  if (_ledgerEntry != null) {
                    _openCardLedgerPage(slot);
                  } else {
                    unawaited(_handleSyncLedger(slot));
                  }
                },
              ),
              _buildActionCardTile(
                tokens,
                icon: Icons.public_rounded,
                tone: tokens.cyan,
                title: '三维环境联动',
                subtitle: '切 ${slot.resolvedCountryIso} 代理与虚拟定位',
                isLoading: _linkingEnvironment,
                onTap: () => unawaited(_handleApply3DEnvironment(slot)),
              ),
              _buildActionCardTile(
                tokens,
                icon: Icons.sms_outlined,
                tone: tokens.violet,
                title: _smsExpanded ? '收起此卡短信' : '此卡短信验证码',
                subtitle: '按卡槽查看历史接码',
                onTap: () => unawaited(_toggleSmsSection(slot)),
              ),
              _buildActionCardTile(
                tokens,
                icon: Icons.settings_input_antenna_rounded,
                tone: tokens.slate,
                title: '系统双卡设置',
                subtitle: '原生漫游与 WLAN 通话',
                onTap: () => unawaited(_service.openSystemSimSettings()),
              ),
            ];

            if (!twoCols) {
              return Column(
                children: [
                  for (var i = 0; i < tiles.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    tiles[i],
                  ],
                ],
              );
            }
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(child: tiles[0]),
                    const SizedBox(width: 10),
                    Expanded(child: tiles[1]),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: tiles[2]),
                    const SizedBox(width: 10),
                    Expanded(child: tiles[3]),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildActionCardTile(
    PilotThemeTokens tokens, {
    required IconData icon,
    required Color tone,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool isLoading = false,
  }) {
    return Material(
      color: tokens.surface,
      borderRadius: BorderRadius.circular(tokens.mediumRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        onTap: isLoading ? null : onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            children: [
              PilotIconBox(
                icon: icon,
                tone: tone,
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isLoading ? '正在执行…' : subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
        ),
      ),
    );
  }

  Widget _buildSlotSmsSection(
    PilotThemeTokens tokens,
    PhysicalSimSlotInfo slot,
  ) {
    final fmt = DateFormat('MM-dd HH:mm');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: Icons.mark_chat_read_outlined,
                tone: tokens.violet,
                size: 32,
                iconSize: 16,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${slot.slotLabel} · ${slot.effectiveCarrierTitle} 基带短信',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              PilotSecondaryButton(
                label: '刷新',
                icon: Icons.refresh_rounded,
                compact: true,
                isLoading: _smsLoading,
                onPressed: _smsLoading ? null : () => unawaited(_loadSlotSms()),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_smsError != null)
            Text(
              _smsError!,
              style: TextStyle(fontSize: 12, color: tokens.warning),
            )
          else if (_smsLoading && _smsItems.isEmpty)
            Text(
              '正在读取此卡槽系统短信…',
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            )
          else if (_smsItems.isEmpty)
            Text(
              '暂未在系统收件箱中找到关联此卡槽的历史短信（开启卡槽驻网后收到新短信会自动显示并触发多路转发）。',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < _smsItems.length; i++) ...[
                  if (i > 0) Divider(height: 18, color: tokens.borderSubtle),
                  _buildSingleSmsRow(tokens, _smsItems[i], fmt),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildSingleSmsRow(
    PilotThemeTokens tokens,
    PhysicalSlotSmsItem item,
    DateFormat fmt,
  ) {
    final ts = item.dateMs > 0
        ? fmt.format(DateTime.fromMillisecondsSinceEpoch(item.dateMs))
        : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                item.address.isEmpty ? '未知发件人' : item.address,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.tabularStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            if (ts.isNotEmpty)
              Text(
                ts,
                style: tokens.tabularStyle(
                  fontSize: 11.5,
                  color: tokens.textTertiary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        SelectableText(
          item.body,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.45,
            color: tokens.textSecondary,
          ),
        ),
        if (item.extractedOtp != null) ...[
          const SizedBox(height: 8),
          SplitKeycapOtpCabin(
            otp: item.extractedOtp!,
            receivedAtMillis: item.dateMs > 0 ? item.dateMs : null,
            onCopied: () {
              final digits = stripOtpPrefix(item.extractedOtp!);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已复制纯数字验证码：$digits')),
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildHardwareCapabilityNote(
    PilotThemeTokens tokens,
    PhysicalSimSlotInfo slot,
    dynamic carrierRef,
  ) {
    final apn = carrierRef?.apn as String?;
    final keepaliveHint = carrierRef?.keepaliveHint as String?;
    final vowifiNotes = carrierRef?.vowifiNotes as String?;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (apn != null || keepaliveHint != null || vowifiNotes != null) ...[
            Row(
              children: [
                Icon(Icons.menu_book_rounded, size: 15, color: tokens.gold),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '离线运营商参数与保号参考',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (apn != null)
              Text(
                '• 数据 APN：$apn',
                style: tokens.monoStyle(
                  fontSize: 11.5,
                  color: tokens.textSecondary,
                ),
              ),
            if (keepaliveHint != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '• 保号规则：$keepaliveHint',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            if (vowifiNotes != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '• 通信提示：$vowifiNotes',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            Divider(height: 18, color: tokens.borderSubtle),
          ],
          Text(
            '内置卡槽边界说明：原厂普通实体 SIM 卡支持基带短信自动接码转发、开关卡控制、保号账本与三维环境联动；如需直接读写芯片 EF_SMS / PIN 或免基带运行软 VoWiFi，请将该卡插入外置 USB Type-C / 蓝牙读卡器。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: tokens.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PilotSecondaryButton(
                label: '重新探测 eUICC',
                icon: Icons.refresh_rounded,
                compact: true,
                onPressed: widget.onRetryEuicc,
              ),
              PilotSecondaryButton(
                label: 'ARA-M 权限说明',
                icon: Icons.info_outline_rounded,
                compact: true,
                onPressed: widget.onAboutAram,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
