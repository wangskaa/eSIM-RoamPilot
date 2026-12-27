import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/remote_gateway_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../vowifi/session_owner.dart';
import '../vowifi/vowifi_console_page.dart';
import '../widgets/common/pilot_visuals.dart';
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
    final hasVoWifi = PlatformX.isAndroid || PlatformX.isIOS;
    final entries =
        <({String id, String label, IconData icon, WidgetBuilder builder})>[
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
              label: '短信接码与远控',
              icon: Icons.mark_chat_unread_rounded,
              builder: (_) => const SmsRelayPage(embeddedInHub: true),
            ),
        ];

    if (entries.isEmpty) {
      return const SmsRelayPage();
    }

    final activeIdx = _index.clamp(0, entries.length - 1);

    return ListenableBuilder(
      listenable: Listenable.merge([
        VoWifiSessionOwner.instance,
        RemoteGatewayService.instance.runningState,
      ]),
      builder: (context, _) {
        final activeSvc = VoWifiSessionOwner.instance.activeService;
        final imsLive = activeSvc?.registered == true;
        final botLive = RemoteGatewayService.instance.isRunning;
        final anyLive = imsLive || botLive;
        final statusTone = anyLive ? tokens.success : tokens.textSecondary;
        final pillText = imsLive && botLive
            ? 'IMS · BOT LIVE'
            : (imsLive
                  ? 'IMS LIVE · SMS'
                  : (botLive ? 'BOT LIVE · SMS' : 'IMS · SMS · BOT'));

        final activeId = entries.isEmpty ? '' : entries[activeIdx].id;
        final headerTone = anyLive
            ? tokens.success
            : (activeId == 'sms-gateway' ? tokens.cyan : tokens.violet);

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
                            icon: Icons.perm_phone_msg_rounded,
                            tone: headerTone,
                            size: 32,
                            iconSize: 17,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '通信与接码中枢',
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
                            decoration: anyLive
                                ? tokens.semanticPillDecoration(
                                    statusTone,
                                    radius: 999,
                                  )
                                : tokens.neutralPillDecoration(radius: 999),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: statusTone,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  pillText,
                                  style: tokens.tabularStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: statusTone,
                                    letterSpacing: 0.4,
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
                            for (var i = 0; i < entries.length; i++)
                              PilotSegmentItem(
                                label: entries[i].label,
                                icon: entries[i].icon,
                                accentColor: entries[i].id == 'sms-gateway'
                                    ? tokens.cyan
                                    : tokens.secondary,
                                showLiveDot:
                                    (entries[i].id == 'vowifi' && imsLive) ||
                                    (entries[i].id == 'sms-gateway' && botLive),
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
                          key: ValueKey('comms:${entries[i].id}'),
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
