import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/asn1/rsp_definitions.g.dart';
import '../../services/remote_gateway_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../utils/profile_redaction.dart';
import '../../utils/size_formatter.dart';
import '../common/pilot_visuals.dart';

/// Embedded EID & NVRAM telemetry readout inside the integrated Titanium Cockpit.
class EidContainer extends StatelessWidget {
  final String? eid;
  final String? status;
  final ExtendedCardResource? extCardResource;
  final bool showFullEid;
  final VoidCallback onToggleEidVisibility;
  final Function(GlobalKey anchorKey) onContextMenu;

  EidContainer({
    super.key,
    this.eid,
    this.status,
    this.extCardResource,
    required this.showFullEid,
    required this.onToggleEidVisibility,
    required this.onContextMenu,
  });

  final GlobalKey _eidKey = GlobalKey();

  /// Formats the EID according to privacy settings AND available horizontal
  /// cockpit space so distinguishing tail digits (`SE0` vs `SE1`) are never
  /// silently chopped off by `89033023**...`.
  ({String text, bool twoLineFull}) _formatEidForWidth(
    String rawEid,
    double maxWidth,
  ) {
    final settings = AppSettings();
    final revealAll = showFullEid || settings.revealSensitiveProfileData;
    if (revealAll) {
      if (maxWidth >= 265 || rawEid.length <= 18) {
        return (text: rawEid, twoLineFull: false);
      }
      final mid = (rawEid.length / 2).ceil();
      return (
        text: '${rawEid.substring(0, mid)}\n${rawEid.substring(mid)}',
        twoLineFull: true,
      );
    }

    if (maxWidth >= 235 || rawEid.length <= 14) {
      return (
        text: ProfileRedaction.redactEid(rawEid, revealFull: false),
        twoLineFull: false,
      );
    }

    // Compact mobile cockpit mode (< 235dp): preserve prefix + distinguishing
    // tail 4 digits using pure half-width ASCII '..' (avoiding double-width CJK
    // '••' glyphs) while honoring the user's EID redaction segment flags.
    final showHead = settings.redactEidFirst;
    final showTail = settings.redactEidLast;
    final head = showHead
        ? rawEid.substring(0, rawEid.length >= 6 ? 6 : rawEid.length)
        : '******';
    final tail = showTail && rawEid.length >= 4
        ? rawEid.substring(rawEid.length - 4)
        : '****';
    if (!showHead && !showTail) {
      return (text: '************', twoLineFull: false);
    }
    return (text: '$head..$tail', twoLineFull: false);
  }

  @override
  Widget build(BuildContext context) {
    if (eid == null && status == null) return const SizedBox.shrink();

    final tokens = PilotThemeTokens.of(context);
    final isTinyScreen = MediaQuery.sizeOf(context).width < 360;
    final freeBytes = extCardResource?.freeNonVolatileMemory ?? 0;

    return Material(
      key: _eidKey,
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onContextMenu(_eidKey),
        onSecondaryTapDown: (_) => onContextMenu(_eidKey),
        onLongPress: () => onContextMenu(_eidKey),
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: LayoutBuilder(
              builder: (context, box) {
                final formatted = eid != null
                    ? _formatEidForWidth(eid!, box.maxWidth)
                    : null;
                final showEidPrefix =
                    !isTinyScreen && eid != null && box.maxWidth >= 125;

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: formatted?.twoLineFull == true
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.center,
                      children: [
                        if (eid != null)
                          Padding(
                            padding: EdgeInsets.only(
                              top: formatted?.twoLineFull == true ? 1.5 : 0,
                            ),
                            child: Icon(
                              Icons.memory_rounded,
                              size: 15,
                              color: tokens.gold,
                            ),
                          )
                        else
                          Icon(
                            Icons.info_outline_rounded,
                            size: 15,
                            color: tokens.danger,
                          ),
                        const SizedBox(width: 6),
                        if (showEidPrefix)
                          Padding(
                            padding: EdgeInsets.only(
                              top: formatted?.twoLineFull == true ? 1.0 : 0,
                            ),
                            child: Text(
                              'EID ',
                              style: tokens.tabularStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: tokens.textTertiary,
                              ),
                            ),
                          ),
                        Flexible(
                          child: eid != null && formatted?.twoLineFull != true
                              ? FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    formatted!.text,
                                    style: tokens.tabularStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.textPrimary,
                                    ),
                                    maxLines: 1,
                                  ),
                                )
                              : Text(
                                  formatted != null
                                      ? formatted.text
                                      : (status ?? ''),
                                  style: eid != null
                                      ? tokens.tabularStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w600,
                                          color: tokens.textPrimary,
                                          height: 1.18,
                                        )
                                      : TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: tokens.danger,
                                        ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines:
                                      formatted?.twoLineFull == true ? 2 : 1,
                                ),
                        ),
                      ],
                    ),
                    if (eid != null && extCardResource != null) ...[
                      const SizedBox(height: 4),
                      Builder(
                        builder: (context) {
                          final showGuard = box.maxWidth >= 185;
                          final showGuardText = box.maxWidth >= 230;
                          final showRam = box.maxWidth >= 325;
                          final showEstCards = box.maxWidth >= 255;
                          final showPct = box.maxWidth >= 205;
                          final segCount = box.maxWidth >= 290
                              ? 12
                              : (box.maxWidth >= 185 ? 8 : 6);
                          final denom = math.max(512 * 1024, freeBytes);
                          final pct = freeBytes <= 0
                              ? 0
                              : ((freeBytes / denom) * 100)
                                    .round()
                                    .clamp(1, 100);
                          final estCards = (freeBytes / (145 * 1024)).floor();
                          final isZh = Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh');
                          return Row(
                            children: [
                              NvramSegmentedBar(
                                freeBytes: freeBytes,
                                segments: segCount,
                                compact: true,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: SizeFormatter.format(freeBytes),
                                        style: tokens.tabularStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                      if (showPct && pct > 0)
                                        TextSpan(
                                          text: ' · $pct%',
                                          style: tokens.tabularStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: pct < 18
                                                ? tokens.danger
                                                : (pct < 35
                                                      ? tokens.warning
                                                      : tokens.secondary),
                                          ),
                                        ),
                                      if (showEstCards && estCards >= 1)
                                        TextSpan(
                                          text: isZh
                                              ? ' (约可写$estCards张)'
                                              : ' (~$estCards cards)',
                                          style: tokens.tabularStyle(
                                            fontSize: 11,
                                            color: tokens.textTertiary,
                                          ),
                                        ),
                                      if (showRam) ...[
                                        TextSpan(
                                          text: ' · RAM ',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: tokens.textTertiary,
                                          ),
                                        ),
                                        TextSpan(
                                          text: SizeFormatter.format(
                                            extCardResource!
                                                    .freeVolatileMemory ??
                                                0,
                                          ),
                                          style: tokens.tabularStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (showGuard)
                                ListenableBuilder(
                                  listenable: Listenable.merge([
                                    AppSettings(),
                                    RemoteGatewayService
                                        .instance
                                        .hasActiveTemporarySession,
                                  ]),
                                  builder: (context, _) {
                                    if (!AppSettings().dataGuardEnabled) {
                                      return const SizedBox.shrink();
                                    }
                                    final tempActive = RemoteGatewayService
                                        .instance
                                        .hasActiveTemporarySession
                                        .value;
                                    final l10n = AppLocalizations.of(context);
                                    final guardLabel =
                                        l10n?.roamingDataGuardActivePill ??
                                        '流量卫士';
                                    return Padding(
                                      padding: const EdgeInsets.only(left: 5),
                                      child: Tooltip(
                                        message: guardLabel,
                                        child: Container(
                                          key: const ValueKey(
                                            'eid-roaming-data-guard-pill',
                                          ),
                                          padding: EdgeInsets.symmetric(
                                            horizontal: showGuardText ? 6 : 4.5,
                                            vertical: 2,
                                          ),
                                          decoration: tempActive
                                              ? tokens.semanticPillDecoration(
                                                  tokens.warning,
                                                  radius: 6,
                                                )
                                              : tokens.neutralPillDecoration(
                                                  radius: 6,
                                                ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                tempActive
                                                    ? Icons.shield_rounded
                                                    : Icons.shield_outlined,
                                                size: 11,
                                                color: tempActive
                                                    ? tokens.warning
                                                    : tokens.textSecondary,
                                              ),
                                              if (showGuardText) ...[
                                                const SizedBox(width: 3),
                                                Text(
                                                  guardLabel,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    height: 1.1,
                                                    color: tempActive
                                                        ? tokens.warning
                                                        : tokens.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
