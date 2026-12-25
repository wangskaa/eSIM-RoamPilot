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
import '../widgets/glass/glass_surface.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppSettings().addListener(_onSettingsChanged);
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
    if (mounted) setState(() {});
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
    final glass = settings.enableGlassUi || tokens.isGlass;

    final pluginTabs = PluginManager().appTabs;

    // 4 Golden Primary Domains + any optional active plugin/variant tabs.
    final tabEntries = <_MainTabEntry>[
      _MainTabEntry(
        id: 'profiles',
        label: '卡片矩阵',
        semanticHint: l10n.manage,
        icon: Icons.sim_card_outlined,
        activeIcon: Icons.sim_card_rounded,
        pageBuilder: (_) => const ProfilesScreen(),
      ),
      _MainTabEntry(
        id: 'linkage-hub',
        label: '3D 联动',
        semanticHint: '基带监控、代理联动与虚拟定位',
        icon: Icons.radar_outlined,
        activeIcon: Icons.radar_rounded,
        pageBuilder: (_) => const LinkageHubPage(),
      ),
      if (PlatformX.isAndroid || PlatformX.isIOS || _smsRelayAvailable)
        _MainTabEntry(
          id: 'comms-hub',
          label: '通信接码',
          semanticHint: 'Wi-Fi 通话、短信验证码与远控网关',
          icon: Icons.perm_phone_msg_outlined,
          activeIcon: Icons.perm_phone_msg_rounded,
          pageBuilder: (_) =>
              CommsHubPage(smsRelayAvailable: _smsRelayAvailable),
        ),
      _MainTabEntry(
        id: 'vault-diagnostics',
        label: '金库诊断',
        semanticHint: '保号账本、LPA 囤卡库与离线排障',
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
    final isDesktop = MediaQuery.of(context).size.width >= 840;

    Widget body = IndexedStack(index: _currentIndex, children: pages);

    // Desktop adaptive navigation bar: labels are always visible (no hover-only reliance).
    if (isDesktop && showNav) {
      final topBarContent = Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: glass ? Colors.transparent : tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: tokens.border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: tokens.isDark ? 0.25 : 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(tabEntries.length, (index) {
            final isActive = _currentIndex == index;
            final entry = tabEntries[index];
            final icon = isActive ? entry.activeIcon : entry.icon;

            return Semantics(
              button: true,
              selected: isActive,
              label: entry.label,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    setState(() => _currentIndex = index);
                    HapticFeedback.selectionClick();
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 14,
                    ),
                    decoration: BoxDecoration(
                      color: isActive ? tokens.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon,
                          size: 18,
                          color: isActive
                              ? tokens.onPrimary
                              : tokens.textSecondary,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          entry.label,
                          style: TextStyle(
                            color: isActive
                                ? tokens.onPrimary
                                : tokens.textSecondary,
                            fontWeight:
                                isActive ? FontWeight.w700 : FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      );

      final topBar = glass
          ? GlassSurface(radius: 24, child: topBarContent)
          : topBarContent;

      body = Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Center(child: topBar),
            ),
          ),
          Expanded(child: body),
        ],
      );
    }

    Widget? bottomNav;
    if (showNav && !isDesktop) {
      final bottomBarContent = Container(
        decoration: BoxDecoration(
          color: glass ? Colors.transparent : tokens.surface,
          border: Border(
            top: BorderSide(color: tokens.border, width: 1),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 60,
            child: Row(
              children: List.generate(
                tabEntries.length,
                (index) => _buildMobileTabItem(
                  context,
                  tokens: tokens,
                  index: index,
                  isActive: _currentIndex == index,
                  entry: tabEntries[index],
                ),
              ),
            ),
          ),
        ),
      );

      bottomNav = glass
          ? GlassSurface(borderRadius: BorderRadius.zero, child: bottomBarContent)
          : bottomBarContent;
    }

    final scaffold = Scaffold(
      backgroundColor: glass ? Colors.transparent : tokens.background,
      body: body,
      bottomNavigationBar: bottomNav,
    );

    if (glass) {
      return Stack(
        children: [
          const Positioned.fill(child: GlassBackdrop()),
          scaffold,
        ],
      );
    }

    return scaffold;
  }

  Widget _buildMobileTabItem(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required int index,
    required bool isActive,
    required _MainTabEntry entry,
  }) {
    final color = isActive ? tokens.primary : tokens.textSecondary;

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: entry.label,
        hint: entry.semanticHint,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              if (_currentIndex != index) {
                setState(() => _currentIndex = index);
                HapticFeedback.selectionClick();
              }
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56, minWidth: 48),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: isActive
                          ? tokens.primary.withValues(alpha: 0.14)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Icon(
                      isActive ? entry.activeIcon : entry.icon,
                      color: color,
                      size: 21,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11.5,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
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

  IconData _resolveIcon(String name, bool active) {
    switch (name) {
      case 'web':
        return active ? Icons.explore : Icons.explore_outlined;
      case 'shopping_cart':
        return active ? Icons.shopping_cart : Icons.shopping_cart_outlined;
      case 'language':
        return active ? Icons.language : Icons.language_outlined;
      case 'sim_card':
        return active ? Icons.sim_card : Icons.sim_card_outlined;
      case 'devices_other':
        return active ? Icons.devices_other : Icons.devices_other_outlined;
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
  });

  final String id;
  final String label;
  final String? semanticHint;
  final IconData icon;
  final IconData activeIcon;
  final WidgetBuilder pageBuilder;
}
