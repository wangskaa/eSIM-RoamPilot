import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/remote_gateway_service.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../widgets/common/pilot_visuals.dart';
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
    final settings = AppSettings();
    final entries =
        <({String id, String label, IconData icon, WidgetBuilder builder})>[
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

    final activeIdx = _index.clamp(0, entries.length - 1);

    return ListenableBuilder(
      listenable: Listenable.merge([
        settings,
        RemoteGatewayService.instance.mockLocationActive,
      ]),
      builder: (context, _) {
        final proxyLive = settings.proxyLinkageEnabled;
        final gnssLive =
            settings.mockLocationLinkageEnabled ||
            RemoteGatewayService.instance.mockLocationActive.value;
        final anyLinked = proxyLive || gnssLive;
        final statusTone = anyLinked ? tokens.success : tokens.textSecondary;
        final activeId = entries.isEmpty ? '' : entries[activeIdx].id;
        final headerTone = switch (activeId) {
          'proxy' => tokens.cyan,
          'location' => tokens.secondary,
          _ => tokens.primary,
        };
        final isCompactHeader = MediaQuery.sizeOf(context).width < 440;

        Widget linkDot(bool on, Color activeColor) => Container(
          width: 5.5,
          height: 5.5,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on ? activeColor : tokens.textTertiary.withValues(alpha: 0.45),
          ),
        );

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: tokens.isDark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          child: Scaffold(
            backgroundColor: tokens.background,
            body: Column(
              children: [
                Container(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    10 + MediaQuery.paddingOf(context).top,
                    16,
                    10,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    border: Border(
                      bottom: BorderSide(color: tokens.borderSubtle),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          PilotIconBox(
                            icon: Icons.hub_rounded,
                            tone: headerTone,
                            size: 32,
                            iconSize: 17,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '3D 环境联动中枢',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3.5,
                            ),
                            decoration: anyLinked
                                ? tokens.semanticPillDecoration(
                                    statusTone,
                                    radius: 999,
                                  )
                                : tokens.neutralPillDecoration(radius: 999),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                linkDot(true, tokens.success),
                                const SizedBox(width: 3),
                                linkDot(proxyLive, tokens.cyan),
                                const SizedBox(width: 3),
                                linkDot(gnssLive, tokens.secondary),
                                const SizedBox(width: 5),
                                Text(
                                  isCompactHeader
                                      ? '3D LINK'
                                      : 'SIM · PROXY · GNSS',
                                  style: tokens.tabularStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: statusTone,
                                    letterSpacing: 0.25,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (entries.length > 1) ...[
                        const SizedBox(height: 10),
                        PilotSegmentedBar(
                          selectedIndex: activeIdx,
                          onChanged: (next) => setState(() => _index = next),
                          items: [
                            for (final entry in entries)
                              PilotSegmentItem(
                                label: entry.label,
                                icon: entry.icon,
                                accentColor: switch (entry.id) {
                                  'proxy' => tokens.cyan,
                                  'location' => tokens.secondary,
                                  _ => tokens.primary,
                                },
                                showLiveDot:
                                    (entry.id == 'proxy' && proxyLive) ||
                                    (entry.id == 'location' && gnssLive),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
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
          ),
        );
      },
    );
  }
}
