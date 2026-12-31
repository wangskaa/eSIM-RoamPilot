import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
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
    final l10n = AppLocalizations.of(context);
    final tokens = PilotThemeTokens.of(context);
    final settings = AppSettings();
    final entries =
        <({String id, String label, IconData icon, WidgetBuilder builder})>[
          if (PlatformX.isAndroid)
            (
              id: 'baseband',
              label: l10n?.linkageTabBaseband ?? '基带态势',
              icon: Icons.cell_tower_rounded,
              builder: (_) => NetworkStatusPage(
                controller: RemoteGatewayService.instance.profiles,
                embeddedInHub: true,
              ),
            ),
          (
            id: 'proxy',
            label: l10n?.linkageTabProxy ?? '代理联动',
            icon: Icons.router_rounded,
            builder: (_) => const ProxyConsolePage(embeddedInHub: true),
          ),
          if (PlatformX.isAndroid)
            (
              id: 'location',
              label: l10n?.linkageTabLocation ?? '虚拟定位',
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
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        final onlineCount = 1 + (proxyLive ? 1 : 0) + (gnssLive ? 1 : 0);

        Widget linkDot(bool on, Color activeColor) => Container(
          width: 5.5,
          height: 5.5,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: on
                ? activeColor
                : tokens.textTertiary.withValues(alpha: 0.45),
          ),
        );

        Widget buildTriNodeBridge() {
          return LayoutBuilder(
            builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(1.0);
              if (entries.length < 3 || box.maxWidth < 318 || scale > 1.28) {
                return PilotSegmentedBar(
                  selectedIndex: activeIdx,
                  onChanged: (next) => setState(() => _index = next),
                  items: [
                    for (final entry in entries)
                      PilotSegmentItem(
                        label: entry.label,
                        icon: entry.icon,
                        showLiveDot:
                            (entry.id == 'proxy' && proxyLive) ||
                            (entry.id == 'location' && gnssLive),
                      ),
                  ],
                );
              }

              return Container(
                padding: const EdgeInsets.all(8),
                decoration: tokens.heroCockpitDecoration(
                  radius: tokens.mediumRadius + 2,
                  active: anyLinked,
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < entries.length; i++) ...[
                      if (i > 0)
                        Expanded(
                          flex: 2,
                          child: Container(
                            height: 2,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(99),
                              color:
                                  (entries[i].id == 'proxy' && proxyLive) ||
                                      (entries[i].id == 'location' && gnssLive)
                                  ? (entries[i].id == 'proxy'
                                        ? tokens.cyan
                                        : tokens.secondary)
                                  : tokens.border,
                            ),
                          ),
                        ),
                      Expanded(
                        flex: 9,
                        child: Builder(
                          builder: (context) {
                            final e = entries[i];
                            final selected = i == activeIdx;
                            final live =
                                e.id == 'baseband' ||
                                (e.id == 'proxy' && proxyLive) ||
                                (e.id == 'location' && gnssLive);
                            final tone = switch (e.id) {
                              'proxy' => tokens.cyan,
                              'location' => tokens.secondary,
                              _ => tokens.success,
                            };
                            final sub = switch (e.id) {
                              'proxy' =>
                                proxyLive
                                    ? (isZh ? '已联动' : 'Linked')
                                    : (isZh ? '待命' : 'Idle'),
                              'location' =>
                                gnssLive
                                    ? (isZh ? '注入中' : 'Injected')
                                    : (isZh ? '待命' : 'Idle'),
                              _ => isZh ? '基带在线' : 'Online',
                            };
                            return Semantics(
                              button: true,
                              selected: selected,
                              label: e.label,
                              child: Material(
                                color: selected
                                    ? tokens.surfaceActive
                                    : tokens.heroBaySurface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(11),
                                  side: BorderSide(
                                    color: selected
                                        ? tone
                                        : (live
                                              ? tone.withValues(alpha: 0.32)
                                              : tokens.borderSubtle),
                                    width: selected ? 1.45 : 1.0,
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(11),
                                  onTap: () {
                                    if (i != activeIdx) {
                                      HapticFeedback.selectionClick();
                                      setState(() => _index = i);
                                    }
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 7,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        PilotIconBox(
                                          icon: e.icon,
                                          tone: live ? tone : tokens.slate,
                                          size: 26,
                                          iconSize: 14,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          e.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: selected
                                                ? FontWeight.w800
                                                : FontWeight.w700,
                                            color: selected
                                                ? tokens.textPrimary
                                                : tokens.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 1),
                                        Text(
                                          sub,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: tokens.tabularStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: live
                                                ? tone
                                                : tokens.textTertiary,
                                          ),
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
                    ],
                  ],
                ),
              );
            },
          );
        }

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
                              l10n?.linkageHubTitle ?? '3D 环境联动中枢',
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
                                      ? '$onlineCount/3 LINK'
                                      : '$onlineCount/3 · SIM · PROXY · GNSS',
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
                        buildTriNodeBridge(),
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
