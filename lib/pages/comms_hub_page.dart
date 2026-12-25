import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../vowifi/vowifi_console_page.dart';
import '../widgets/glass/glass_surface.dart';
import '../widgets/lazy_tab_body.dart';
import 'sms_relay_page.dart';

/// Golden Primary Tab 3: Communications & OTP Hub (`Wi-Fi 通话 ⇄ 短信与远控网关`).
class CommsHubPage extends StatefulWidget {
  const CommsHubPage({
    super.key,
    this.smsRelayAvailable = true,
    this.initialSubTab = 0,
  });

  final bool smsRelayAvailable;
  final int initialSubTab;

  @override
  State<CommsHubPage> createState() => _CommsHubPageState();
}

class _CommsHubPageState extends State<CommsHubPage> {
  late int _index = widget.initialSubTab;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isGlass = AppSettings().enableGlassUi || tokens.isGlass;
    final hasVoWifi = PlatformX.isAndroid || PlatformX.isIOS;
    final entries = <({String id, String label, IconData icon, WidgetBuilder builder})>[
      if (hasVoWifi)
        (
          id: 'vowifi',
          label: 'Wi-Fi 通话与 USSD',
          icon: Icons.wifi_calling_3_rounded,
          builder: (_) => const VoWifiConsolePage(embeddedInMainTab: true),
        ),
      if (widget.smsRelayAvailable)
        (
          id: 'sms-gateway',
          label: '短信接码与远控网关',
          icon: Icons.mark_chat_unread_rounded,
          builder: (_) => const SmsRelayPage(embeddedInHub: true),
        ),
    ];

    if (entries.isEmpty) {
      return const SmsRelayPage();
    }
    if (entries.length == 1) {
      return entries.single.builder(context);
    }

    final activeIdx = _index.clamp(0, entries.length - 1);

    final switcherBar = Container(
      padding: EdgeInsets.fromLTRB(
        16,
        8 + MediaQuery.of(context).padding.top,
        16,
        8,
      ),
      decoration: BoxDecoration(
        color: isGlass ? Colors.transparent : tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Container(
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
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: i == activeIdx
                              ? tokens.primary
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(tokens.smallRadius),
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
    );

    return Scaffold(
      backgroundColor: isGlass ? Colors.transparent : tokens.background,
      body: Column(
        children: [
          if (isGlass)
            GlassSurface(borderRadius: BorderRadius.zero, child: switcherBar)
          else
            switcherBar,
          Expanded(
            child: IndexedStack(
              index: activeIdx,
              children: [
                for (var i = 0; i < entries.length; i++)
                  LazyTabBody(
                    key: ValueKey('comms:${entries[i].id}'),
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
