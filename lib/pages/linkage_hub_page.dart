import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/remote_gateway_service.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../widgets/glass/glass_surface.dart';
import '../widgets/lazy_tab_body.dart';
import 'location_console_page.dart';
import 'network_status_page.dart';
import 'proxy_console_page.dart';

/// Golden Primary Tab 2: 3D Linkage Hub (`基带驻网 ⇄ FlClash 代理 ⇄ 虚拟定位`).
class LinkageHubPage extends StatefulWidget {
  const LinkageHubPage({super.key, this.initialSubTab = 0});

  final int initialSubTab;

  @override
  State<LinkageHubPage> createState() => _LinkageHubPageState();
}

class _LinkageHubPageState extends State<LinkageHubPage> {
  late int _index = widget.initialSubTab;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isGlass = AppSettings().enableGlassUi || tokens.isGlass;
    final entries = <({String id, String label, IconData icon, WidgetBuilder builder})>[
      if (PlatformX.isAndroid)
        (
          id: 'baseband',
          label: '基带态势',
          icon: Icons.cell_tower_rounded,
          builder: (_) => NetworkStatusPage(
            controller: RemoteGatewayService.instance.profiles,
            embeddedInHub: true,
          ),
        ),
      (
        id: 'proxy',
        label: '代理联动',
        icon: Icons.router_rounded,
        builder: (_) => const ProxyConsolePage(embeddedInHub: true),
      ),
      if (PlatformX.isAndroid)
        (
          id: 'location',
          label: '虚拟定位',
          icon: Icons.explore_rounded,
          builder: (_) => const LocationConsolePage(embeddedInHub: true),
        ),
    ];

    if (entries.length == 1) {
      return entries.single.builder(context);
    }
    final activeIdx = _index.clamp(0, entries.length - 1);

    final topBar = Container(
      padding: EdgeInsets.fromLTRB(
        16,
        10 + MediaQuery.of(context).padding.top,
        16,
        10,
      ),
      decoration: BoxDecoration(
        color: isGlass ? Colors.transparent : tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hub_rounded, size: 20, color: tokens.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '3D 环境联动中枢',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: tokens.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: tokens.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  'SIM · PROXY · GNSS',
                  style: tokens.tabularStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: tokens.primary,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.circular(tokens.smallRadius + 2),
              border: Border.all(color: tokens.border),
            ),
            child: Row(
              children: [
                for (var i = 0; i < entries.length; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == activeIdx,
                      label: entries[i].label,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(tokens.smallRadius),
                          onTap: () {
                            if (_index != i) {
                              setState(() => _index = i);
                              HapticFeedback.selectionClick();
                            }
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            constraints: const BoxConstraints(minHeight: 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: i == activeIdx
                                  ? tokens.primary
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                tokens.smallRadius,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  entries[i].icon,
                                  size: 16,
                                  color: i == activeIdx
                                      ? tokens.onPrimary
                                      : tokens.textSecondary,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    entries[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: i == activeIdx
                                          ? FontWeight.w700
                                          : FontWeight.w600,
                                      color: i == activeIdx
                                          ? tokens.onPrimary
                                          : tokens.textSecondary,
                                    ),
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
        ],
      ),
    );

    return Scaffold(
      backgroundColor: isGlass ? Colors.transparent : tokens.background,
      body: Column(
        children: [
          if (isGlass)
            GlassSurface(borderRadius: BorderRadius.zero, child: topBar)
          else
            topBar,
          Expanded(
            child: IndexedStack(
              index: activeIdx,
              children: [
                for (var i = 0; i < entries.length; i++)
                  LazyTabBody(
                    key: ValueKey('linkage:${entries[i].id}'),
                    active: i == activeIdx,
                    builder: entries[i].builder,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
