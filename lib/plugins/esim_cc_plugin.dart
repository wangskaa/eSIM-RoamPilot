import '../l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'plugin_base.dart';
import '../models/euicc_profile.dart';
import '../theme/pilot_theme_tokens.dart';

class EsimCcPlugin extends ProfilePlugin {
  @override
  String get id => 'esim_cc';

  @override
  String get name => 'eSIM.cc';

  @override
  bool isMatch(EuiccProfile profile) {
    return profile.iccid.startsWith('8985223');
  }

  @override
  Widget? buildHeader(BuildContext context, String? eid) {
    return null; // No special global header for now
  }

  @override
  Widget? buildProfileCardExtra(BuildContext context, EuiccProfile profile) {
    if (!isMatch(profile)) return null;
    final tokens = PilotThemeTokens.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: 4.0),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => _launchUrl('https://www.esim.cc/card-bonus'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: tokens.neutralPillDecoration(radius: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.card_giftcard_rounded,
                    size: 13,
                    color: tokens.gold,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    AppLocalizations.of(context)!.pluginEsimCcRewards,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: tokens.textSecondary,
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

  @override
  List<PluginAction> getProfileActions(
    BuildContext context,
    EuiccProfile profile, {
    ReaderActionContext? actionContext,
  }) {
    if (!isMatch(profile)) return [];

    return [
      PluginAction(
        label: AppLocalizations.of(context)!.pluginEsimCcPortal,
        icon: Icons.language_rounded,
        onTap: () => _launchUrl('https://www.esim.cc/'),
      ),
    ];
  }

  Future<void> _launchUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }
}
