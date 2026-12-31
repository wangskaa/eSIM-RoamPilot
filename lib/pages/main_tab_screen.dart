import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../l10n/app_localizations.dart';
import '../plugins/plugin_manager.dart';
import '../services/remote_gateway_service.dart';
import '../services/sms_relay_service.dart';
import '../services/storage_maintenance_service.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../utils/platform_adapter.dart';
import '../vowifi/session_owner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/lazy_tab_body.dart';
import 'buy_page.dart';
import 'card_tools_hub_page.dart';
import 'comms_hub_page.dart';
import 'linkage_hub_page.dart';
import 'profiles_screen.dart';

class MainTabScreen extends StatefulWidget {
  const MainTabScreen({super.key});

  @override
  State<MainTabScreen> createState() => _MainTabScreenState();
}

class _MainTabScreenState extends State<MainTabScreen>
    with WidgetsBindingObserver {
  int _currentIndex = 0;
  bool _smsRelayAvailable = PlatformX.isAndroid;
  bool _permissionsRequested = false;
  bool _lastVoWifiLive =
      VoWifiSessionOwner.instance.activeService?.registered == true;
  Object? _lastMainTabSig;

  @override
  void initState() {
    super.initState();
    _lastMainTabSig = AppSettings().mainTabSignature;
    WidgetsBinding.instance.addObserver(this);
    AppSettings().addListener(_onSettingsChanged);
    VoWifiSessionOwner.instance.addListener(_onVoWifiOwnerChanged);
    RemoteGatewayService.instance.runningState.addListener(
      _onGatewayRunningChanged,
    );
    if (PlatformX.isAndroid) unawaited(_loadSmsRelayAvailability());
    unawaited(
      Future<void>.delayed(
        const Duration(seconds: 5),
        () => StorageMaintenanceService().runStartupAutoPrune(),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings().removeListener(_onSettingsChanged);
    VoWifiSessionOwner.instance.removeListener(_onVoWifiOwnerChanged);
    RemoteGatewayService.instance.runningState.removeListener(
      _onGatewayRunningChanged,
    );
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && PlatformX.isAndroid) {
      if (!_smsRelayAvailable) {
        setState(() => _smsRelayAvailable = true);
      }
      if (!_permissionsRequested) {
        unawaited(_requestAndroidPermissions());
      }
    }
  }

  void _onSettingsChanged() {
    final nextSig = AppSettings().mainTabSignature;
    if (nextSig == _lastMainTabSig) return;
    _lastMainTabSig = nextSig;
    if (mounted) setState(() {});
  }

  void _onGatewayRunningChanged() {
    if (mounted) setState(() {});
  }

  void _onVoWifiOwnerChanged() {
    final nextLive =
        VoWifiSessionOwner.instance.activeService?.registered == true;
    if (nextLive != _lastVoWifiLive) {
      _lastVoWifiLive = nextLive;
      if (mounted) setState(() {});
    }
  }

  Future<void> _requestAndroidPermissions() async {
    try {
      await [
        Permission.phone,
        Permission.sms,
        Permission.notification,
      ].request();
      _permissionsRequested = true;
    } catch (_) {
      // Activity may not be attached yet during background pre-warm; retry on resume.
    }
  }

  Future<void> _loadSmsRelayAvailability() async {
    var available = PlatformX.isAndroid;
    try {
      available =
          await const SmsRelayService().isAvailable() || PlatformX.isAndroid;
    } catch (_) {
      available = PlatformX.isAndroid;
    }
    if (mounted && available != _smsRelayAvailable) {
      setState(() => _smsRelayAvailable = available);
    }
    if (available) {
      unawaited(RemoteGatewayService.instance.resumeIfEnabled());
      await _requestAndroidPermissions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);

    final pluginTabs = PluginManager().appTabs;
    final voWifiLive =
        VoWifiSessionOwner.instance.activeService?.registered == true;

    final tabEntries = <_MainTabEntry>[
      _MainTabEntry(
        id: 'profiles',
        label: l10n.navTabCards,
        semanticHint: l10n.manage,
        icon: Icons.sim_card_outlined,
        activeIcon: Icons.sim_card_rounded,
        pageBuilder: (_) => const ProfilesScreen(),
      ),
      _MainTabEntry(
        id: 'linkage-hub',
        label: l10n.navTabLinkage,
        semanticHint: l10n.navTabLinkageHint,
        icon: Icons.radar_outlined,
        activeIcon: Icons.radar_rounded,
        pageBuilder: (_) => const LinkageHubPage(),
      ),
      if (PlatformX.isAndroid || PlatformX.isIOS || _smsRelayAvailable)
        _MainTabEntry(
          id: 'comms-hub',
          label: l10n.navTabComms,
          semanticHint: l10n.navTabCommsHint,
          icon: Icons.perm_phone_msg_outlined,
          activeIcon: Icons.perm_phone_msg_rounded,
          showLiveDot: voWifiLive || RemoteGatewayService.instance.isRunning,
          pageBuilder: (_) =>
              CommsHubPage(smsRelayAvailable: _smsRelayAvailable),
        ),
      _MainTabEntry(
        id: 'vault-diagnostics',
        label: l10n.navTabVault,
        semanticHint: l10n.navTabVaultHint,
        icon: Icons.verified_user_outlined,
        activeIcon: Icons.verified_user_rounded,
        pageBuilder: (_) => const CardToolsHubPage(),
      ),
      ...pluginTabs.map(
        (tab) => _MainTabEntry(
          id: 'plugin:${tab.id}',
          label: tab.label,
          icon: tab.icon,
          activeIcon: tab.activeIcon,
          pageBuilder: tab.builder,
        ),
      ),
    ];

    if (settings.enableBrowser) {
      for (final tabConfig in settings.variantTabs) {
        if (!tabConfig.isEnabled) continue;
        if (!settings.isOnline) continue;
        if (kIsWeb) continue;
        if (PlatformX.isWindows || PlatformX.isLinux) continue;

        tabEntries.add(
          _MainTabEntry(
            id: 'browser:${tabConfig.url}',
            label: tabConfig.label,
            icon: _resolveIcon(tabConfig.icon, false),
            activeIcon: _resolveIcon(tabConfig.icon, true),
            pageBuilder: (_) =>
                BuyPage(url: tabConfig.url, title: tabConfig.title),
          ),
        );
      }
    }

    if (_currentIndex >= tabEntries.length) _currentIndex = 0;

    final pages = List<Widget>.generate(tabEntries.length, (index) {
      final entry = tabEntries[index];
      return LazyTabBody(
        key: ValueKey(entry.id),
        active: index == _currentIndex,
        builder: entry.pageBuilder,
      );
    }, growable: false);

    final showNav = tabEntries.length > 1;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isDesktop = screenWidth >= 840;
    final isExpandedSidebar = screenWidth >= 1120;

    Widget workspace = IndexedStack(index: _currentIndex, children: pages);

    // Wide Tablet / Desktop (>= 840dp): Dual-Stage Left Titanium Navigation Rail
    // (86dp compact rail at 840..1119dp; 212dp full instrument sidebar at >=1120dp).
    if (isDesktop && showNav) {
      return Scaffold(
        backgroundColor: tokens.background,
        body: Row(
          children: [
            _buildDesktopTitaniumRail(
              context,
              tokens: tokens,
              entries: tabEntries,
              expanded: isExpandedSidebar,
              voWifiLive: voWifiLive,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1320),
                  child: workspace,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Mobile & Foldable (< 840dp): Detached Floating Island Dock with automatic
    // soft-keyboard avoidance and subtle bottom vignette scrim. Read viewInsets
    // in a Builder *above* Scaffold (because Scaffold strips viewInsets.bottom
    // from its body and bottomNavigationBar), while reusing the pre-built
    // `workspace` IndexedStack instance so keyboard frames never rebuild tabs.
    return Builder(
      builder: (outerContext) {
        final keyboardVisible =
            MediaQuery.viewInsetsOf(outerContext).bottom > 80;
        final showFloatingDock = showNav && !keyboardVisible;
        final bottomPad = MediaQuery.paddingOf(outerContext).bottom;

        return Scaffold(
          backgroundColor: tokens.background,
          extendBody: showFloatingDock,
          body: Stack(
            fit: StackFit.expand,
            children: [
              workspace,
              if (showFloatingDock)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 30 + bottomPad,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.28, 1.0],
                          colors: [
                            tokens.background.withValues(alpha: 0.0),
                            tokens.background,
                            tokens.background,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          bottomNavigationBar: showFloatingDock
              ? _buildFloatingIslandDock(
                  outerContext,
                  tokens: tokens,
                  entries: tabEntries,
                )
              : null,
        );
      },
    );
  }

  Widget _buildFloatingIslandDock(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required List<_MainTabEntry> entries,
  }) {
    final isUltraCompact = MediaQuery.sizeOf(context).width < 340;
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context) ||
        MediaQuery.highContrastOf(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final dockHeight = isUltraCompact ? 56.0 : 62.0;

    final Widget dockInner = Container(
      height: dockHeight,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      decoration: BoxDecoration(
        color: reduceMotion ? tokens.surface : tokens.floatingDockBg,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: tokens.border, width: 1),
        boxShadow: [
          BoxShadow(
            color: tokens.cardShadow,
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: List.generate(
          entries.length,
          (index) => _buildFloatingTabItem(
            context,
            tokens: tokens,
            index: index,
            isActive: _currentIndex == index,
            entry: entries[index],
            isUltraCompact: isUltraCompact,
            reduceMotion: reduceMotion,
          ),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isUltraCompact ? 10 : 16,
        0,
        isUltraCompact ? 10 : 16,
        (bottomInset > 0 ? bottomInset + 4 : 10),
      ),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: RepaintBoundary(child: dockInner),
        ),
      ),
    );
  }

  Widget _buildFloatingTabItem(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required int index,
    required bool isActive,
    required _MainTabEntry entry,
    required bool isUltraCompact,
    required bool reduceMotion,
  }) {
    final fg = isActive ? tokens.primary : tokens.textSecondary;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: entry.label,
        hint: entry.semanticHint,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              if (_currentIndex != index) {
                setState(() => _currentIndex = index);
                HapticFeedback.selectionClick();
              }
            },
            child: AnimatedContainer(
              duration: Duration(milliseconds: reduceMotion ? 0 : 180),
              curve: Curves.easeOutCubic,
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              decoration: BoxDecoration(
                gradient: isActive
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          tokens.primarySolid.withValues(
                            alpha: tokens.isDark ? 0.28 : 0.16,
                          ),
                          tokens.primarySolid.withValues(
                            alpha: tokens.isDark ? 0.18 : 0.09,
                          ),
                        ],
                      )
                    : null,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isActive
                      ? tokens.borderActive.withValues(
                          alpha: tokens.isDark ? 0.85 : 0.62,
                        )
                      : Colors.transparent,
                  width: isActive ? 1.4 : 1.0,
                ),
                boxShadow: isActive
                    ? [
                        BoxShadow(
                          color: tokens.primarySolid.withValues(
                            alpha: tokens.isDark ? 0.20 : 0.10,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (isActive)
                    Positioned(
                      top: 3,
                      child: Container(
                        width: 20,
                        height: 3,
                        decoration: BoxDecoration(
                          color: tokens.primary,
                          borderRadius: BorderRadius.circular(99),
                          boxShadow: [
                            BoxShadow(
                              color: tokens.primary.withValues(alpha: 0.45),
                              blurRadius: 5,
                            ),
                          ],
                        ),
                      ),
                    ),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(height: 2),
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            isActive ? entry.activeIcon : entry.icon,
                            color: fg,
                            size: isUltraCompact ? 19 : 20,
                          ),
                          if (entry.showLiveDot)
                            Positioned(
                              top: -1,
                              right: -3,
                              child: Container(
                                width: 6.5,
                                height: 6.5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: tokens.success,
                                  border: Border.all(
                                    color: tokens.surface,
                                    width: 1,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        entry.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fg,
                          fontSize: isUltraCompact ? 11.0 : 11.5,
                          fontWeight: isActive
                              ? FontWeight.w700
                              : FontWeight.w600,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopTitaniumRail(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required List<_MainTabEntry> entries,
    required bool expanded,
    required bool voWifiLive,
  }) {
    final railWidth = expanded ? 212.0 : 88.0;
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return Container(
      width: railWidth,
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        border: Border(right: BorderSide(color: tokens.border)),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: expanded ? 12 : 8,
            vertical: 14,
          ),
          child: Column(
            crossAxisAlignment: expanded
                ? CrossAxisAlignment.stretch
                : CrossAxisAlignment.center,
            children: [
              // Brand header
              Padding(
                padding: EdgeInsets.fromLTRB(
                  expanded ? 6 : 0,
                  2,
                  expanded ? 6 : 0,
                  14,
                ),
                child: expanded
                    ? Row(
                        children: [
                          const SimPilotBrandMark(size: 30),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  AppSettings().appName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.3,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                Text(
                                  'TITANIUM COCKPIT',
                                  maxLines: 1,
                                  style: tokens.tabularStyle(
                                    fontSize: 10.0,
                                    fontWeight: FontWeight.w800,
                                    color: tokens.primary,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : const SimPilotBrandMark(size: 32),
              ),
              Divider(height: 1, color: tokens.border),
              const SizedBox(height: 12),

              // Nav items
              Expanded(
                child: ListView.separated(
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final isActive = _currentIndex == index;
                    final entry = entries[index];
                    final fg = isActive ? tokens.primary : tokens.textSecondary;

                    return Semantics(
                      button: true,
                      selected: isActive,
                      label: entry.label,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            if (_currentIndex != index) {
                              setState(() => _currentIndex = index);
                              HapticFeedback.selectionClick();
                            }
                          },
                          child: AnimatedContainer(
                            duration: Duration(
                              milliseconds: reduceMotion ? 0 : 170,
                            ),
                            constraints: BoxConstraints(
                              minHeight: expanded ? 44 : 56,
                            ),
                            padding: EdgeInsets.symmetric(
                              horizontal: expanded ? 12 : 6,
                              vertical: expanded ? 10 : 8,
                            ),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? tokens.surfaceActive
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isActive
                                    ? tokens.borderActive.withValues(
                                        alpha: tokens.isDark ? 0.78 : 0.58,
                                      )
                                    : Colors.transparent,
                                width: isActive ? 1.4 : 1.0,
                              ),
                            ),
                            child: Stack(
                              clipBehavior: Clip.none,
                              alignment: expanded
                                  ? Alignment.centerLeft
                                  : Alignment.center,
                              children: [
                                if (isActive)
                                  Positioned(
                                    left: expanded ? -12 : -6,
                                    child: Container(
                                      width: 3.5,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: tokens.primary,
                                        borderRadius:
                                            const BorderRadius.horizontal(
                                              right: Radius.circular(4),
                                            ),
                                      ),
                                    ),
                                  ),
                                if (expanded)
                                  Row(
                                    children: [
                                      Icon(
                                        isActive
                                            ? entry.activeIcon
                                            : entry.icon,
                                        size: 19,
                                        color: fg,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          entry.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: isActive
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                            color: fg,
                                          ),
                                        ),
                                      ),
                                      if (entry.showLiveDot)
                                        Container(
                                          width: 7,
                                          height: 7,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: tokens.success,
                                          ),
                                        ),
                                    ],
                                  )
                                else
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Icon(
                                            isActive
                                                ? entry.activeIcon
                                                : entry.icon,
                                            size: 20,
                                            color: fg,
                                          ),
                                          if (entry.showLiveDot)
                                            Positioned(
                                              top: -1,
                                              right: -3,
                                              child: Container(
                                                width: 6.5,
                                                height: 6.5,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: tokens.success,
                                                  border: Border.all(
                                                    color: tokens.cockpitSurface,
                                                    width: 1,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        entry.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: isActive
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                          color: fg,
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),

              if (expanded)
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 6.5,
                            height: 6.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: tokens.success,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              voWifiLive
                                  ? 'IMS 隧道已就绪'
                                  : (RemoteGatewayService.instance.isRunning
                                        ? '远控接码座舱在线'
                                        : '座舱待机正常'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'OMAPI 0 闲置通道占用',
                        style: tokens.tabularStyle(
                          fontSize: 11,
                          color: tokens.textTertiary,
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

  IconData _resolveIcon(String name, bool active) {
    switch (name) {
      case 'web':
        return active ? Icons.explore_rounded : Icons.explore_outlined;
      case 'shopping_cart':
        return active
            ? Icons.shopping_cart_rounded
            : Icons.shopping_cart_outlined;
      case 'language':
        return active ? Icons.language_rounded : Icons.language_outlined;
      case 'sim_card':
        return active ? Icons.sim_card_rounded : Icons.sim_card_outlined;
      case 'devices_other':
        return active
            ? Icons.devices_other_rounded
            : Icons.devices_other_outlined;
      default:
        return active ? Icons.circle : Icons.circle_outlined;
    }
  }
}

class _MainTabEntry {
  const _MainTabEntry({
    required this.id,
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.pageBuilder,
    this.semanticHint,
    this.showLiveDot = false,
  });

  final String id;
  final String label;
  final String? semanticHint;
  final IconData icon;
  final IconData activeIcon;
  final WidgetBuilder pageBuilder;
  final bool showLiveDot;
}
