import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/card_ledger_service.dart';
import '../services/card_vault_service.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../utils/size_formatter.dart';
import '../vowifi/vowifi_console_page.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';
import 'app_logs_page.dart';
import 'card_ledger_page.dart';
import 'dormant_vault_page.dart';
import 'offline_toolbox_page.dart';
import 'settings/display_settings_page.dart';
import 'settings_page.dart';

/// Live hardware & profile context published by [ProfilesScreen] so Primary
/// Tab 4 (`金库诊断`) has full access to active reader NVRAM, connected profiles,
/// SIM PIN / Plain SIM shortcuts, and 1-tap LPA installation without opening
/// duplicate APDU sessions.
@immutable
class CardToolsLiveContext {
  const CardToolsLiveContext({
    this.connectedCards = const [],
    this.currentEid,
    this.freeNvramBytes,
    this.onInstallLpa,
    this.onOpenVoWifi,
    this.onLaunchKeepAliveVoWifi,
    this.onManageSimPin,
    this.onInspectPlainSim,
  });

  final List<ConnectedCardRef> connectedCards;
  final String? currentEid;
  final int? freeNvramBytes;
  final Future<bool> Function(String lpaCode)? onInstallLpa;
  final VoidCallback? onOpenVoWifi;
  final Future<void> Function(ProfileLedgerEntry entry)?
  onLaunchKeepAliveVoWifi;
  final VoidCallback? onManageSimPin;
  final VoidCallback? onInspectPlainSim;
}

/// Golden Primary Tab 4 (& standalone route): Vault, Keep-Alive Ledger,
/// Service-Binding Protection, Offline Carrier/NVRAM Toolbox, and Diagnostics.
class CardToolsHubPage extends StatefulWidget {
  const CardToolsHubPage({
    super.key,
    this.connectedCards = const [],
    this.currentEid,
    this.freeNvramBytes,
    this.onInstallLpa,
    this.onOpenVoWifi,
    this.onLaunchKeepAliveVoWifi,
    this.onManageSimPin,
    this.onInspectPlainSim,
    @visibleForTesting this.loadSummaryCountsOverride,
  });

  static final ValueNotifier<CardToolsLiveContext?> liveContext =
      ValueNotifier<CardToolsLiveContext?>(null);

  final List<ConnectedCardRef> connectedCards;
  final String? currentEid;
  final int? freeNvramBytes;
  final Future<bool> Function(String lpaCode)? onInstallLpa;
  final VoidCallback? onOpenVoWifi;
  final Future<void> Function(ProfileLedgerEntry entry)?
  onLaunchKeepAliveVoWifi;
  final VoidCallback? onManageSimPin;
  final VoidCallback? onInspectPlainSim;
  final Future<({int dormantCount, int urgentKeepAliveCount, int bindingCount})>
  Function()?
  loadSummaryCountsOverride;

  @override
  State<CardToolsHubPage> createState() => _CardToolsHubPageState();
}

class _CardToolsHubPageState extends State<CardToolsHubPage> {
  int _dormantCount = 0;
  int _dormantPredictedBytes = 0;
  int _urgentKeepAliveCount = 0;
  int? _minUrgentDays;
  int _bindingCount = 0;

  @override
  void initState() {
    super.initState();
    CardLedgerService.revision.addListener(_loadCounts);
    _loadCounts();
  }

  @override
  void dispose() {
    CardLedgerService.revision.removeListener(_loadCounts);
    super.dispose();
  }

  Future<void> _loadCounts() async {
    try {
      final override = widget.loadSummaryCountsOverride;
      if (override != null) {
        final counts = await override();
        if (!mounted) return;
        setState(() {
          _dormantCount = counts.dormantCount;
          _urgentKeepAliveCount = counts.urgentKeepAliveCount;
          _bindingCount = counts.bindingCount;
        });
        return;
      }
      final results = await Future.wait([
        CardVaultService().listEntries(status: DormantEsimEntry.statusDormant),
        CardLedgerService().listLedgers(),
        CardLedgerService().listAllBindings(),
      ]);
      final dormant = results[0] as List<DormantEsimEntry>;
      final ledgers = results[1] as List<ProfileLedgerEntry>;
      final bindings = results[2] as List<BoundServiceEntry>;
      final summary = CardLedgerService.summarize(ledgers, bindings);
      var totalDormantBytes = 0;
      for (final d in dormant) {
        totalDormantBytes += d.predictedSizeBytes ?? (140 * 1024);
      }
      int? minDays;
      for (final l in ledgers) {
        final d = l.daysUntilExpiry();
        if (d != null && (minDays == null || d < minDays)) {
          minDays = d;
        }
      }
      if (!mounted) return;
      setState(() {
        _dormantCount = dormant.length;
        _dormantPredictedBytes = dormant.isEmpty ? 0 : totalDormantBytes;
        _urgentKeepAliveCount =
            summary.expiredCount + summary.expiring7DaysCount;
        _minUrgentDays = minDays;
        _bindingCount = summary.totalBindings;
      });
    } catch (_) {
      // Keep hub resilient even if DB has not initialized yet.
    }
  }

  Future<void> _pushAndRefresh(Widget page) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    await _loadCounts();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CardToolsLiveContext?>(
      valueListenable: CardToolsHubPage.liveContext,
      builder: (context, live, _) => _buildWithContext(context, live),
    );
  }

  Widget _buildWithContext(BuildContext context, CardToolsLiveContext? live) {
    final l10n = AppLocalizations.of(context);
    final tokens = PilotThemeTokens.of(context);
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final effectiveConnectedCards = widget.connectedCards.isNotEmpty
        ? widget.connectedCards
        : (live?.connectedCards ?? const <ConnectedCardRef>[]);
    final effectiveEid = widget.currentEid ?? live?.currentEid;
    final effectiveFreeNvramBytes =
        widget.freeNvramBytes ?? live?.freeNvramBytes;
    final effectiveOnInstallLpa = widget.onInstallLpa ?? live?.onInstallLpa;
    final effectiveOnOpenVoWifi = widget.onOpenVoWifi ?? live?.onOpenVoWifi;
    final effectiveOnManageSimPin =
        widget.onManageSimPin ?? live?.onManageSimPin;
    final effectiveOnInspectPlainSim =
        widget.onInspectPlainSim ?? live?.onInspectPlainSim;
    final Future<void> Function(ProfileLedgerEntry entry)?
    effectiveOnLaunchKeepAliveVoWifi =
        widget.onLaunchKeepAliveVoWifi ??
        live?.onLaunchKeepAliveVoWifi ??
        ((PlatformX.isAndroid || PlatformX.isIOS)
            ? (entry) async {
                await _pushAndRefresh(
                  VoWifiConsolePage(
                    initialTab: 1,
                    initialPeer: entry.keepaliveSmsPeer,
                    initialMessage: entry.keepaliveSmsBody ?? 'Keep alive',
                    profileIccid: entry.iccid,
                  ),
                );
              }
            : null);

    final modeBadge = switch (AppSettings().themeMode) {
      ThemeMode.system => l10n?.themeFollowSystem ?? '跟随系统',
      ThemeMode.light => l10n?.themeCeramicLight ?? '陶瓷白钛',
      ThemeMode.dark => l10n?.themeObsidianDark ?? '黑曜暗钛',
    };

    final cards = <Widget>[
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.account_balance_wallet_rounded,
        accent: tokens.gold,
        title: l10n?.vaultCardLedgerTitle ?? '保号账本与资费日历',
        subtitle: l10n?.vaultCardLedgerSubtitle ?? '记录海外卡余额、单次保号成本与到期日历',
        badge: _urgentKeepAliveCount > 0
            ? (l10n?.vaultBadgeDueCount(_urgentKeepAliveCount) ??
                  '近期到期 $_urgentKeepAliveCount 张')
            : (l10n?.vaultBadgeBidirectionalSync ?? '双向同步'),
        badgeWarning: _urgentKeepAliveCount > 0,
        onTap: () => _pushAndRefresh(
          CardLedgerPage(
            connectedCards: effectiveConnectedCards,
            initialTab: 0,
            onLaunchKeepAliveVoWifi: effectiveOnLaunchKeepAliveVoWifi,
          ),
        ),
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.inventory_2_rounded,
        accent: tokens.primary,
        title: l10n?.vaultCardDormantTitle ?? '未启用 LPA 卡片保险箱',
        subtitle: l10n?.vaultCardDormantSubtitle ?? '加密托管待写激活码，对比芯片容量一键写卡',
        badge: _dormantCount > 0
            ? (l10n?.vaultBadgePendingCount(_dormantCount) ??
                  '待激活 $_dormantCount 张')
            : null,
        onTap: () => _pushAndRefresh(
          DormantVaultPage(
            onInstallLpa: effectiveOnInstallLpa,
            currentEid: effectiveEid,
            freeNvramBytes: effectiveFreeNvramBytes,
          ),
        ),
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.verified_user_rounded,
        accent: tokens.rose,
        title: l10n?.vaultCardBindingTitle ?? '服务绑定与防误删台账',
        subtitle: l10n?.vaultCardBindingSubtitle ?? '登记重要账号绑卡关系，删卡前自动拦截警示',
        badge: _bindingCount > 0
            ? (l10n?.vaultBadgeBoundCount(_bindingCount) ??
                  '已登记 $_bindingCount 项')
            : null,
        onTap: () => _pushAndRefresh(
          CardLedgerPage(
            connectedCards: effectiveConnectedCards,
            initialTab: 2,
            onLaunchKeepAliveVoWifi: effectiveOnLaunchKeepAliveVoWifi,
          ),
        ),
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.travel_explore_rounded,
        accent: tokens.secondary,
        title: l10n?.vaultCardOfflineTitle ?? '离线运营商与容量工具箱',
        subtitle:
            l10n?.vaultCardOfflineSubtitle ?? '离线查询主流运营商 PLMN、APN 与 ePDG 配置',
        onTap: () => _pushAndRefresh(
          OfflineToolboxPage(
            currentEid: effectiveEid,
            freeNvramBytes: effectiveFreeNvramBytes,
            onInstallLpa: effectiveOnInstallLpa,
          ),
        ),
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.wifi_calling_3_rounded,
        accent: tokens.success,
        title: l10n?.vaultCardVoWifiTitle ?? '独立 Wi-Fi 通话控制台',
        subtitle: l10n?.vaultCardVoWifiSubtitle ?? '通过读卡器拉起 VoWiFi 短信、语音与 USSD',
        onTap: () {
          if (effectiveOnOpenVoWifi != null) {
            effectiveOnOpenVoWifi();
          } else {
            _pushAndRefresh(const VoWifiConsolePage());
          }
        },
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.palette_rounded,
        accent: tokens.violet,
        title: l10n?.vaultCardDisplayTitle ?? '外观模式与排版设置',
        subtitle: l10n?.vaultCardDisplaySubtitle ?? '切换浅色/深色外观、卡片密度与显示偏好',
        badge: modeBadge,
        onTap: () => _pushAndRefresh(const DisplaySettingsPage()),
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.terminal_rounded,
        accent: tokens.cyan,
        title: l10n?.vaultCardDiagTitle ?? '硬件诊断与缓存维护',
        subtitle: l10n?.vaultCardDiagSubtitle ?? '查看读卡器排查报告与清理本地运行日志',
        onTap: () => _pushAndRefresh(const AppLogsPage()),
      ),
    ];

    return StyledHeaderScaffold(
      title: l10n?.vaultHubTitle ?? '金库与系统诊断',
      subtitle: l10n?.vaultHubSubtitle ?? '保号账本 · 囤卡保险箱 · 离线排障 · 系统诊断',
      showBackButton: canPop,
      actions: [
        IconButton(
          tooltip: l10n?.settingsTitle ?? '系统设置',
          icon: Icon(Icons.settings_outlined, color: tokens.textSecondary),
          onPressed: () => _pushAndRefresh(const SettingsPage()),
        ),
      ],
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isTwoCol = constraints.maxWidth >= 720;
          final isMobileShell = MediaQuery.sizeOf(context).width < 840;
          final bottomPad =
              MediaQuery.paddingOf(context).bottom +
              (isMobileShell && !canPop ? 96.0 : 28.0);

          return ListView(
            padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPad),
            children: [
              _buildBentoOverviewStrip(
                context,
                tokens,
                effectiveFreeNvramBytes,
                onTapDormant: () => _pushAndRefresh(
                  DormantVaultPage(
                    onInstallLpa: effectiveOnInstallLpa,
                    currentEid: effectiveEid,
                    freeNvramBytes: effectiveFreeNvramBytes,
                  ),
                ),
                onTapKeepAlive: () => _pushAndRefresh(
                  CardLedgerPage(
                    connectedCards: effectiveConnectedCards,
                    initialTab: 0,
                    onLaunchKeepAliveVoWifi: effectiveOnLaunchKeepAliveVoWifi,
                  ),
                ),
                onTapBindings: () => _pushAndRefresh(
                  CardLedgerPage(
                    connectedCards: effectiveConnectedCards,
                    initialTab: 2,
                    onLaunchKeepAliveVoWifi: effectiveOnLaunchKeepAliveVoWifi,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              if (effectiveOnManageSimPin != null ||
                  effectiveOnInspectPlainSim != null) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    l10n?.vaultReaderQuickActions ?? '当前读卡器快捷操作',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textSecondary,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                _buildReaderQuickActions(
                  context: context,
                  tokens: tokens,
                  onInspectPlainSim: effectiveOnInspectPlainSim,
                  onManageSimPin: effectiveOnManageSimPin,
                ),
                const SizedBox(height: 14),
              ],
              if (!isTwoCol)
                ...cards
              else
                for (var i = 0; i < cards.length; i += 2)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: cards[i]),
                        const SizedBox(width: 12),
                        Expanded(
                          child: (i + 1 < cards.length)
                              ? cards[i + 1]
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildReaderQuickActions({
    required BuildContext context,
    required PilotThemeTokens tokens,
    required VoidCallback? onInspectPlainSim,
    required VoidCallback? onManageSimPin,
  }) {
    final l10n = AppLocalizations.of(context);
    final items = <({IconData icon, Color tone, String label, VoidCallback onTap})>[
      if (onInspectPlainSim != null)
        (
          icon: Icons.sim_card_outlined,
          tone: tokens.secondary,
          label: l10n?.vaultQuickPlainSim ?? '实体 SIM 诊断 & 芯片短信',
          onTap: onInspectPlainSim,
        ),
      if (onManageSimPin != null)
        (
          icon: Icons.pin_outlined,
          tone: tokens.primary,
          label: l10n?.vaultQuickSimPin ?? 'SIM PIN / PUK 管理',
          onTap: onManageSimPin,
        ),
    ];

    Widget buildCapsule(
      ({IconData icon, Color tone, String label, VoidCallback onTap}) item, {
      required bool showChevron,
    }) {
      return Container(
        constraints: const BoxConstraints(minHeight: 46),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          border: Border.all(color: tokens.border),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            onTap: item.onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: showChevron
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  PilotIconBox(
                    icon: item.icon,
                    tone: item.tone,
                    size: 28,
                    iconSize: 15,
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  if (showChevron) ...[
                    const Spacer(),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: tokens.textTertiary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (items.length == 1) {
      return buildCapsule(items.single, showChevron: true);
    }

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 340) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                buildCapsule(items[i], showChevron: true),
              ],
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(child: buildCapsule(items[i], showChevron: false)),
            ],
          ],
        );
      },
    );
  }

  Widget _buildBentoOverviewStrip(
    BuildContext context,
    PilotThemeTokens tokens,
    int? freeNvramBytes, {
    required VoidCallback onTapDormant,
    required VoidCallback onTapKeepAlive,
    required VoidCallback onTapBindings,
  }) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final hasUrgent = _urgentKeepAliveCount > 0;
    final fitsAllDormant =
        freeNvramBytes != null &&
        _dormantPredictedBytes > 0 &&
        _dormantPredictedBytes <= freeNvramBytes;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: tokens.heroCockpitDecoration(
        radius: tokens.cardRadius,
        active: true,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final dormantSub = _dormantPredictedBytes > 0
                  ? (isZh
                        ? '约 ${SizeFormatter.format(_dormantPredictedBytes, precision: 0)}'
                        : '~${SizeFormatter.format(_dormantPredictedBytes, precision: 0)}')
                  : (isZh ? '加密托管' : 'Encrypted');
              final kaSub = _minUrgentDays != null
                  ? (_minUrgentDays! < 0
                        ? (isZh ? '已过期' : 'Expired')
                        : (isZh
                              ? '最短 ${_minUrgentDays}d'
                              : 'Min ${_minUrgentDays}d'))
                  : (isZh ? '巡航正常' : 'Healthy');
              final bindSub = _bindingCount > 0
                  ? (isZh ? '删前必拦' : 'Protected')
                  : (isZh ? '防误删台账' : 'Guard off');

              final cells = [
                _statCell(
                  tokens,
                  label: l10n?.vaultStatPendingCards ?? '待激活囤卡',
                  value: '$_dormantCount',
                  subCaption: dormantSub,
                  subTone: _dormantCount > 0
                      ? tokens.secondary
                      : tokens.textTertiary,
                  accent: tokens.textPrimary,
                  onTap: onTapDormant,
                ),
                _statCell(
                  tokens,
                  label: l10n?.vaultStatDueSoon ?? '近期需保号',
                  value: '$_urgentKeepAliveCount',
                  subCaption: kaSub,
                  subTone: hasUrgent ? tokens.warning : tokens.textSecondary,
                  accent: hasUrgent ? tokens.warning : tokens.textPrimary,
                  highlightBorder: hasUrgent ? tokens.warning : null,
                  ringProgress: hasUrgent ? 0.20 : 0.88,
                  onTap: onTapKeepAlive,
                ),
                _statCell(
                  tokens,
                  label: l10n?.vaultStatBoundServices ?? '已绑重要服务',
                  value: '$_bindingCount',
                  subCaption: bindSub,
                  subTone: _bindingCount > 0
                      ? tokens.textSecondary
                      : tokens.textTertiary,
                  accent: tokens.textPrimary,
                  onTap: onTapBindings,
                ),
              ];

              if (box.maxWidth < 300) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cells.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      cells[i],
                    ],
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: cells[0]),
                  const SizedBox(width: 8),
                  Expanded(child: cells[1]),
                  const SizedBox(width: 8),
                  Expanded(child: cells[2]),
                ],
              );
            },
          ),
          if (freeNvramBytes != null) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: tokens.borderSubtle),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n?.vaultChipFreeNvram ?? '当前芯片可用 NVRAM',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                NvramSegmentedBar(freeBytes: freeNvramBytes, compact: true),
                const SizedBox(width: 8),
                Text(
                  SizeFormatter.format(freeNvramBytes),
                  style: tokens.tabularStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
            if (_dormantPredictedBytes > 0) ...[
              const SizedBox(height: 8),
              DualColorNvramBar(
                freeBytes: freeNvramBytes,
                projectedBytes: _dormantPredictedBytes,
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      isZh
                          ? '靛蓝段为 $_dormantCount 张待写囤卡预计总占容'
                          : 'Indigo bar shows projected size of $_dormantCount stashed cards',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: tokens.textTertiary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    fitsAllDormant
                        ? (isZh ? '✓ 可全装下' : '✓ All fit')
                        : (isZh ? '建议分批写' : 'Batch write'),
                    style: tokens.tabularStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: fitsAllDormant
                          ? tokens.textSecondary
                          : tokens.warning,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _statCell(
    PilotThemeTokens tokens, {
    required String label,
    required String value,
    required String subCaption,
    required Color subTone,
    required Color accent,
    required VoidCallback onTap,
    Color? highlightBorder,
    double? ringProgress,
  }) {
    return Container(
      decoration: tokens.recessedBayDecoration(
        inHero: true,
        radius: 12,
        borderColor: highlightBorder != null
            ? highlightBorder.withValues(alpha: 0.45)
            : tokens.borderSubtle,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (ringProgress != null) ...[
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          value: ringProgress,
                          strokeWidth: 2.3,
                          backgroundColor: tokens.border,
                          valueColor: AlwaysStoppedAnimation<Color>(subTone),
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.tabularStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subCaption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.tabularStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: subTone,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hubCard(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    String? badge,
    bool badgeWarning = false,
    required VoidCallback onTap,
  }) {
    final badgeColor = badgeWarning ? tokens.warning : tokens.textSecondary;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                PilotIconBox(icon: icon, tone: accent, size: 38, iconSize: 18),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.15,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: badgeWarning
                                  ? tokens.semanticPillDecoration(
                                      badgeColor,
                                      radius: 6,
                                    )
                                  : tokens.neutralPillDecoration(radius: 6),
                              child: Text(
                                badge,
                                style: tokens.tabularStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: badgeColor,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2.5),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: tokens.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
