import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class AramInfoPage extends StatefulWidget {
  const AramInfoPage({super.key});

  @override
  State<AramInfoPage> createState() => _AramInfoPageState();
}

class _AramInfoPageState extends State<AramInfoPage> {
  static const _channel = MethodChannel('ee.nekoko.certificate_plugin');

  List<String>? _sha1;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadHashes();
  }

  Future<void> _loadHashes() async {
    try {
      final Map<dynamic, dynamic>? result = await _channel.invokeMethod(
        'getCertificateHashes',
      );
      if (mounted) {
        final aramHashes = result?['aramSha1'] as List?;
        final currentHashes = result?['sha1'] as List?;
        final hashes = aramHashes?.isNotEmpty == true
            ? aramHashes
            : currentHashes;
        setState(() {
          _sha1 = hashes?.isNotEmpty == true
              ? hashes!.map((hash) => hash.toString()).toSet().toList()
              : null;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final certCount = _sha1?.length ?? 0;

    return StyledHeaderScaffold(
      title: l10n.aramInfoTitle,
      subtitle: l10n.aramInfoSubtitle,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: tokens.heroCockpitDecoration(
                radius: tokens.cardRadius,
                active: true,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isZh
                              ? 'APK v2 三证书联合签名印章'
                              : 'APK v2 3-Cert Joint Signature Stamp',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2.5,
                        ),
                        decoration: tokens.semanticPillDecoration(
                          tokens.success,
                          radius: 999,
                        ),
                        child: Text(
                          certCount >= 3
                              ? (isZh ? '3 / 3 完备' : '3 / 3 Ready')
                              : (isZh ? '多证书架构' : 'Multi-Cert'),
                          style: tokens.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: tokens.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, box) {
                      const stamps = ['9eSIM', 'SakuraSIM', 'Community'];
                      Widget buildStamp(String name, int idx) {
                        final verified = _sha1 == null || certCount > idx;
                        final tone = verified
                            ? tokens.success
                            : tokens.textSecondary;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          decoration: tokens.recessedBayDecoration(
                            inHero: true,
                            radius: 10,
                            borderColor: tone.withValues(alpha: 0.32),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.verified_rounded,
                                    size: 13.5,
                                    color: tone,
                                  ),
                                  const SizedBox(width: 3.5),
                                  Flexible(
                                    child: Text(
                                      'ARA-M',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tokens.tabularStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: tone,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      if (box.maxWidth < 280) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < stamps.length; i++) ...[
                              if (i > 0) const SizedBox(height: 6),
                              buildStamp(stamps[i], i),
                            ],
                          ],
                        );
                      }
                      return Row(
                        children: [
                          for (var i = 0; i < stamps.length; i++) ...[
                            if (i > 0) const SizedBox(width: 7),
                            Expanded(child: buildStamp(stamps[i], i)),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PilotIconBox(
                        icon: Icons.verified_user_outlined,
                        tone: tokens.primary,
                        size: 36,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildSectionHeader(context, l10n.whatIsAram),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.aramDescription,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PilotIconBox(
                        icon: Icons.key_rounded,
                        tone: tokens.secondary,
                        size: 36,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildSectionHeader(context, l10n.appCertHashes),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.aramSigningHistoryInstruction,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.textSecondary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ...(_sha1?.map(
                        (hash) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _buildHashCard(
                            context,
                            l10n.certSha1Hash,
                            hash,
                          ),
                        ),
                      ) ??
                      [
                        _buildHashCard(
                          context,
                          l10n.certSha1Hash,
                          _loading ? l10n.initializing : l10n.unavailable,
                          isLoading: _loading,
                        ),
                      ]),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PilotIconBox(
                        icon: Icons.troubleshoot_rounded,
                        tone: tokens.gold,
                        size: 36,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildSectionHeader(
                          context,
                          l10n.troubleshooting,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _buildBulletPoint(
                    context,
                    l10n.troubleStep1,
                    Icons.usb_rounded,
                    tone: tokens.cyan,
                  ),
                  _buildBulletPoint(
                    context,
                    l10n.troubleStep2,
                    Icons.sim_card_rounded,
                    tone: tokens.secondary,
                  ),
                  _buildBulletPoint(
                    context,
                    l10n.troubleStep3,
                    Icons.build_circle_outlined,
                    tone: tokens.gold,
                  ),
                  _buildBulletPoint(
                    context,
                    l10n.troubleStep4,
                    Icons.shield_rounded,
                    tone: tokens.primary,
                    isLast: true,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    final tokens = PilotThemeTokens.of(context);
    return Text(
      title,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: tokens.textPrimary,
        letterSpacing: -0.3,
      ),
    );
  }

  Widget _buildHashCard(
    BuildContext context,
    String label,
    String hash, {
    bool isLoading = false,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: tokens.primary,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  hash,
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              if (!isLoading && hash != l10n.unavailable)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(tokens.smallRadius),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: hash));
                      HapticFeedback.lightImpact();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(l10n.hashCopied)),
                      );
                    },
                    child: SizedBox(
                      width: 48,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: tokens.surfaceElevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: tokens.borderSubtle),
                          ),
                          child: Icon(
                            Icons.copy_rounded,
                            size: 16,
                            color: tokens.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBulletPoint(
    BuildContext context,
    String text,
    IconData icon, {
    Color? tone,
    bool isLast = false,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PilotIconBox(
            icon: icon,
            tone: tone ?? tokens.primary,
            size: 32,
            iconSize: 16,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: tokens.textSecondary,
                height: 1.48,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
