import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/asn1/rsp_definitions.g.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/euicc_ci_registry.dart';
import '../utils/hex_utils.dart';
import 'common/pilot_visuals.dart';

class EuiccInfoDialog {
  static void show(
    BuildContext context,
    EUICCInfo2 info2, {
    EuiccConfiguredDataResponse? configured,
  }) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.dismiss,
      barrierColor: Colors.black.withValues(alpha: 0.64),
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (context, anim1, anim2) {
        final tokens = PilotThemeTokens.of(context);
        final l10n = AppLocalizations.of(context)!;

        String formatVer(Uint8List? data) {
          if (data == null || data.isEmpty) return l10n.unavailable;
          return data.map((b) => b.toString()).join('.');
        }

        String formatCiList(List<SubjectKeyIdentifier>? list) {
          if (list == null || list.isEmpty) return l10n.unavailable;
          return l10n.keysCount(list.length);
        }

        Widget sectionTitle(String text) => Text(
          text.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
            color: tokens.primary,
          ),
        );

        Widget row(String label, String value, {bool isMono = true}) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 55,
                  child: Text(
                    label,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 45,
                  child: Text(
                    value,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: isMono
                        ? tokens.tabularStyle(
                            color: tokens.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          )
                        : TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                  ),
                ),
              ],
            ),
          );
        }

        final svn = info2.highestSvn ?? info2.lowestSvn;

        final dialogCard = Container(
          width: 400,
          margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 20),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: tokens.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: tokens.isDark ? 0.48 : 0.14,
                ),
                blurRadius: 36,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PilotIconBox(
                      icon: Icons.memory_rounded,
                      tone: tokens.primary,
                      size: 38,
                      iconSize: 19,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        l10n.euiccInfo,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: tokens.textPrimary,
                          letterSpacing: -0.35,
                        ),
                      ),
                    ),
                    // Full >=44×44dp accessible hit area around a 34×34dp tonal close squircle
                    Tooltip(
                      message: l10n.close,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => Navigator.pop(context),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: tokens.cockpitSurface,
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: tokens.borderSubtle),
                              ),
                              child: Icon(
                                Icons.close_rounded,
                                size: 17,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(height: 1, color: tokens.borderSubtle),
                const SizedBox(height: 14),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(right: 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        sectionTitle(l10n.euiccSpecifications),
                        const SizedBox(height: 6),
                        row(
                          l10n.sasAccreditation,
                          (info2.sasAcreditationNumber ?? l10n.unavailable)
                              .trim(),
                          isMono: false,
                        ),
                        row(
                          l10n.firmwareVersion,
                          formatVer(info2.euiccFirmwareVersion),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Divider(height: 1, color: tokens.borderSubtle),
                        ),
                        sectionTitle(l10n.platformSupport),
                        const SizedBox(height: 6),
                        row(l10n.rspVersion, formatVer(svn)),
                        row(
                          l10n.bppVersion,
                          formatVer(info2.baseProfilePackageVersion),
                        ),
                        row(
                          l10n.gpVersion,
                          formatVer(info2.globalplatformVersion),
                        ),
                        row(
                          'ETSI TS 102 241',
                          formatVer(info2.ts102241Version),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Divider(height: 1, color: tokens.borderSubtle),
                        ),
                        sectionTitle(l10n.certInfrastructure),
                        const SizedBox(height: 6),
                        _CiExpandableRow(
                          label: l10n.euiccSignCi,
                          items: info2.euiccCiPKIdListForSigning,
                          countValue: formatCiList(
                            info2.euiccCiPKIdListForSigning,
                          ),
                        ),
                        _CiExpandableRow(
                          label: l10n.euiccVerifyCi,
                          items: info2.euiccCiPKIdListForVerification,
                          countValue: formatCiList(
                            info2.euiccCiPKIdListForVerification,
                          ),
                        ),
                        if (configured != null) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Divider(
                              height: 1,
                              color: tokens.borderSubtle,
                            ),
                          ),
                          sectionTitle(l10n.configuredAddresses),
                          const SizedBox(height: 6),
                          _AddressRow(
                            label: l10n.defaultSmdpAddress,
                            value:
                                configured.defaultDpAddress
                                        ?.trim()
                                        .isNotEmpty ==
                                    true
                                ? configured.defaultDpAddress!.trim()
                                : l10n.unavailable,
                          ),
                          _AddressRow(
                            label: l10n.rootDsAddress,
                            value:
                                configured.rootDsAddress?.trim().isNotEmpty ==
                                    true
                                ? configured.rootDsAddress!.trim()
                                : l10n.unavailable,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context),
                      style: FilledButton.styleFrom(
                        backgroundColor: tokens.primarySolid,
                        foregroundColor: tokens.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius + 1,
                          ),
                        ),
                      ),
                      child: Text(
                        l10n.done,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return Center(
          child: ScaleTransition(
            scale: CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic),
            child: dialogCard,
          ),
        );
      },
    );
  }
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: tokens.cockpitSurface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: SelectableText(
              value,
              style: tokens.tabularStyle(
                color: tokens.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CiExpandableRow extends StatefulWidget {
  final String label;
  final List<Uint8List>? items;
  final String countValue;

  const _CiExpandableRow({
    required this.label,
    required this.items,
    required this.countValue,
  });

  @override
  State<_CiExpandableRow> createState() => _CiExpandableRowState();
}

class _CiExpandableRowState extends State<_CiExpandableRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final hasItems = widget.items != null && widget.items!.isNotEmpty;

    return Column(
      children: [
        InkWell(
          onTap: hasItems
              ? () {
                  HapticFeedback.selectionClick();
                  setState(() => _expanded = !_expanded);
                }
              : null,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.countValue,
                    style: tokens.tabularStyle(
                      color: tokens.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (hasItems) ...[
                    const SizedBox(width: 6),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: tokens.primary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (_expanded && hasItems)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: tokens.cockpitSurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: widget.items!.map((ski) {
                final skiHex = HexUtils.bytesToHex(ski).toUpperCase();
                final ciInfo = EuiccCiRegistry.lookupHex(skiHex);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4.5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (ciInfo != null) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Icon(
                              ciInfo.isTestCi
                                  ? Icons.science_outlined
                                  : Icons.verified_outlined,
                              size: 13,
                              color: tokens.primary,
                            ),
                            Text(
                              ciInfo.displayName,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: tokens.neutralPillDecoration(
                                radius: 5,
                              ),
                              child: Text(
                                ciInfo.tierTag,
                                style: tokens.tabularStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textSecondary,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                      ],
                      Row(
                        children: [
                          Icon(
                            Icons.key_outlined,
                            size: 12,
                            color: tokens.textTertiary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SelectableText(
                              skiHex,
                              style: tokens.tabularStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
      ],
    );
  }
}
