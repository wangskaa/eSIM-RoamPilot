import 'package:flutter/material.dart';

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
  int _urgentKeepAliveCount = 0;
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
      if (!mounted) return;
      setState(() {
        _dormantCount = dormant.length;
        _urgentKeepAliveCount =
            summary.expiredCount + summary.expiring7DaysCount;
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
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '陶瓷白钛',
      ThemeMode.dark => '黑曜暗钛',
    };

    final cards = <Widget>[
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.account_balance_wallet_rounded,
        accent: tokens.gold,
        title: '保号账本与资费日历',
        subtitle: '记录每张海外卡余额、单次保号成本与顺延周期，联动 TG /keepalive 自动切卡',
        badge: _urgentKeepAliveCount > 0
            ? '近期到期 $_urgentKeepAliveCount 张'
            : '双向同步',
        badgeError: _urgentKeepAliveCount > 0,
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
        title: '未启用 LPA 卡片保险箱',
        subtitle: '硬件加密囤卡托管、剪贴板自动识别 LPA 激活码、芯片剩余空间对比与一键写卡',
        badge: _dormantCount > 0 ? '待激活 $_dormantCount 张' : null,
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
        title: '服务绑定与防误删台账',
        subtitle: '登记银行 / PayPal / Telegram / OpenAI 绑定号码与换绑历史，删卡前自动拦截警示',
        badge: _bindingCount > 0 ? '已登记 $_bindingCount 项' : null,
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
        title: '离线运营商与容量工具箱',
        subtitle: '离线查询海外主流运营商 PLMN、APN、VoWiFi ePDG 域名、保号规则及多芯片 NVRAM 容量对比',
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
        title: '独立 Wi-Fi 通话控制台',
        subtitle: '本机 OMAPI / USB CCID / 蓝牙读卡器拉起 VoWiFi、3GPP USSD、短信验证码与单卡配置隔离',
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
        title: '外观模式与排版设置',
        subtitle: '陶瓷白钛与黑曜暗钛明暗双模、高密度单行卡片视图、容量单位与显示偏好',
        badge: modeBadge,
        onTap: () => _pushAndRefresh(const DisplaySettingsPage()),
      ),
      _hubCard(
        context,
        tokens: tokens,
        icon: Icons.terminal_rounded,
        accent: tokens.cyan,
        title: '硬件诊断与缓存维护',
        subtitle: '查看 OMAPI / Telephony 排查报告、清理本地日志缓存、管理读卡器与安全脱敏选项',
        onTap: () => _pushAndRefresh(const AppLogsPage()),
      ),
    ];

    return StyledHeaderScaffold(
      title: '金库与系统诊断',
      subtitle: '保号账本 · 囤卡保险箱 · 离线排障 · 系统诊断',
      showBackButton: canPop,
      actions: [
        IconButton(
          tooltip: '系统设置',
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
                    '当前读卡器快捷操作',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: tokens.textSecondary,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (effectiveOnInspectPlainSim != null)
                      SizedBox(
                        height: 44,
                        child: FilledButton.tonalIcon(
                          onPressed: effectiveOnInspectPlainSim,
                          icon: const Icon(Icons.sim_card_outlined, size: 18),
                          label: const Text('实体 SIM 诊断 & 芯片短信'),
                        ),
                      ),
                    if (effectiveOnManageSimPin != null)
                      SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          onPressed: effectiveOnManageSimPin,
                          icon: const Icon(Icons.pin_outlined, size: 18),
                          label: const Text('SIM PIN / PUK 管理'),
                        ),
                      ),
                  ],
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

  Widget _buildBentoOverviewStrip(
    BuildContext context,
    PilotThemeTokens tokens,
    int? freeNvramBytes, {
    required VoidCallback onTapDormant,
    required VoidCallback onTapKeepAlive,
    required VoidCallback onTapBindings,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: tokens.heroCardGradient,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: tokens.borderActive.withValues(alpha: tokens.isDark ? 0.55 : 0.35),
          width: 1.2,
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _statCell(
                  tokens,
                  label: '待激活囤卡',
                  value: '$_dormantCount',
                  accent: _dormantCount > 0 ? tokens.primary : tokens.textPrimary,
                  onTap: onTapDormant,
                ),
              ),
              Container(width: 1, height: 34, color: tokens.border),
              Expanded(
                child: _statCell(
                  tokens,
                  label: '近期需保号',
                  value: '$_urgentKeepAliveCount',
                  accent: _urgentKeepAliveCount > 0
                      ? tokens.danger
                      : tokens.textPrimary,
                  onTap: onTapKeepAlive,
                ),
              ),
              Container(width: 1, height: 34, color: tokens.border),
              Expanded(
                child: _statCell(
                  tokens,
                  label: '已绑重要服务',
                  value: '$_bindingCount',
                  accent: _bindingCount > 0 ? tokens.rose : tokens.textPrimary,
                  onTap: onTapBindings,
                ),
              ),
            ],
          ),
          if (freeNvramBytes != null) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: tokens.borderSubtle),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '当前芯片可用 NVRAM',
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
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
          ],
        ],
      ),
    );
  }

  Widget _statCell(
    PilotThemeTokens tokens, {
    required String label,
    required String value,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
          child: Column(
            children: [
              Text(
                value,
                style: tokens.tabularStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  color: tokens.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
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
    bool badgeError = false,
    required VoidCallback onTap,
  }) {
    final badgeColor = badgeError ? tokens.danger : tokens.textSecondary;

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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                PilotIconBox(icon: icon, tone: accent, size: 40, iconSize: 19),
                const SizedBox(width: 13),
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
                              decoration: badgeError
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
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.38,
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
