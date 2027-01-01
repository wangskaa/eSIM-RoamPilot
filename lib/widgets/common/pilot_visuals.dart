import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/pilot_theme_tokens.dart';
import '../../utils/otp.dart';
import '../../utils/mcc_mapper.dart';

/// Vector 8-contact eUICC chip gold-finger emblem (1.6px stroke precision).
class EuiccGoldChipIcon extends StatelessWidget {
  const EuiccGoldChipIcon({
    super.key,
    this.size = 34,
    this.active = false,
    this.tint,
  });

  final double size;
  final bool active;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final strokeColor =
        tint ?? (active ? tokens.gold : tokens.textTertiary);
    final fillColor = active
        ? strokeColor.withValues(alpha: tokens.isDark ? 0.16 : 0.12)
        : tokens.surfaceElevated;

    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size * 0.78,
        child: CustomPaint(
          painter: _EuiccChipPainter(
            strokeColor: strokeColor,
            fillColor: fillColor,
            active: active,
          ),
        ),
      ),
    );
  }
}

class _EuiccChipPainter extends CustomPainter {
  const _EuiccChipPainter({
    required this.strokeColor,
    required this.fillColor,
    required this.active,
  });

  final Color strokeColor;
  final Color fillColor;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.9),
      const Radius.circular(5),
    );

    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = fillColor,
    );

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeCap = StrokeCap.round
      ..color = strokeColor;
    canvas.drawRRect(rrect, stroke);

    final w = size.width;
    final h = size.height;
    final dieRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.5),
        width: w * 0.32,
        height: h * 0.56,
      ),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(dieRect, stroke);

    for (final ratio in const [0.30, 0.50, 0.70]) {
      final y = h * ratio;
      canvas.drawLine(Offset(1.4, y), Offset(w * 0.34, y), stroke);
      canvas.drawLine(Offset(w * 0.66, y), Offset(w - 1.4, y), stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _EuiccChipPainter oldDelegate) =>
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.active != active;
}

/// Calm Monochrome Titanium ISO 2-letter country micro-keycap (zero rainbow clutter,
/// zero emoji reliance — adheres to the 90-8-2 Dark-Cockpit color discipline).
class IsoCountryBadge extends StatelessWidget {
  const IsoCountryBadge({
    super.key,
    this.isoCode,
    this.mcc,
    this.mnc,
    this.iccid,
    this.carrierHint,
    this.compact = false,
  });

  final String? isoCode;
  final String? mcc;
  final String? mnc;
  final String? iccid;
  final String? carrierHint;
  final bool compact;

  static final RegExp _nonDigitPattern = RegExp(r'[^0-9]');
  static final RegExp _physSlotPlmnPattern = RegExp(
    r'^PHYS_SLOT_\d+_(\d{3})(\d{2,3})(?:_|$)',
    caseSensitive: false,
  );

  static String resolveIso({
    String? isoCode,
    String? mcc,
    String? mnc,
    String? iccid,
    String? carrierHint,
  }) {
    final direct = isoCode?.trim().toUpperCase() ?? '';
    if (direct.length == 2 && direct != 'UN' && direct != 'GL') return direct;

    final fromMcc = MccMapper.mccToCountryCode(mcc, mnc: mnc, iccid: iccid);
    if (fromMcc.length == 2 && fromMcc != 'UN' && fromMcc != 'GL') {
      return fromMcc;
    }

    final rawIccid = (iccid ?? '').trim();
    final physMatch = _physSlotPlmnPattern.firstMatch(rawIccid);
    if (physMatch != null) {
      final physMcc = physMatch.group(1);
      final physMnc = physMatch.group(2);
      if (physMcc != null && physMcc != '000') {
        final physIso = MccMapper.mccToCountryCode(physMcc, mnc: physMnc);
        if (physIso.length == 2 && physIso != 'UN' && physIso != 'GL') {
          return physIso;
        }
      }
    }

    final digits = rawIccid.replaceAll(_nonDigitPattern, '');
    if (digits.startsWith('89852')) return 'HK';
    if (digits.startsWith('89853')) return 'MO';
    if (digits.startsWith('89886')) return 'TW';
    if (digits.startsWith('89372')) return 'EE';
    if (digits.startsWith('89995')) return 'GE';
    if (digits.startsWith('89351')) return 'PT';
    if (digits.startsWith('89353')) return 'IE';
    if (digits.startsWith('89358')) return 'FI';
    if (digits.startsWith('89971')) return 'AE';
    if (digits.startsWith('8944')) return 'GB';
    if (digits.startsWith('8965')) return 'SG';
    if (digits.startsWith('8948')) return 'PL';
    if (digits.startsWith('8949')) return 'DE';
    if (digits.startsWith('8981')) return 'JP';
    if (digits.startsWith('8982')) return 'KR';
    if (digits.startsWith('8963')) return 'PH';
    if (digits.startsWith('8986')) return 'CN';
    if (digits.startsWith('8966')) return 'TH';
    if (digits.startsWith('8960')) return 'MY';
    if (digits.startsWith('8984')) return 'VN';
    if (digits.startsWith('8962')) return 'ID';
    if (digits.startsWith('8961')) return 'AU';
    if (digits.startsWith('8964')) return 'NZ';
    if (digits.startsWith('8933')) return 'FR';
    if (digits.startsWith('8931')) return 'NL';
    if (digits.startsWith('8934')) return 'ES';
    if (digits.startsWith('8939')) return 'IT';
    if (digits.startsWith('8941')) return 'CH';
    if (digits.startsWith('8943')) return 'AT';
    if (digits.startsWith('8901')) return 'US';

    final hint = (carrierHint ?? '').toUpperCase();
    if (hint.contains('ELISA') || hint.contains('ESIM.GG')) {
      return 'EE';
    }
    if (hint.contains('ESTK') || hint.contains('PLAY PL')) {
      return 'PL';
    }
    if (hint.contains('SINGTEL') || hint.contains('ESKIMO')) {
      return 'SG';
    }
    if (hint.contains('VOXI') ||
        hint.contains('GIFFGAFF') ||
        hint.contains('VODAFONE UK') ||
        hint.contains('THREE UK') ||
        hint.contains('EE UK') ||
        (RegExp(r'\bEE\b').hasMatch(hint) && !hint.contains('ESTONIA'))) {
      return 'GB';
    }
    if (hint.contains('CLUB') || hint.contains('CSL') || hint.contains('3HK')) {
      return 'HK';
    }
    if (hint.contains('SKINNY') ||
        hint.contains('SPARK') ||
        hint.contains('ONE NZ') ||
        hint.contains('2DEGREES')) {
      return 'NZ';
    }
    if (hint.contains('DITO') ||
        hint.contains('GLOBE PH') ||
        hint.contains('SMART PH')) {
      return 'PH';
    }
    if (hint.contains('VODAFONE DE') ||
        hint.contains('TELEKOM DE') ||
        hint.contains('O2 DE')) {
      return 'DE';
    }
    if (hint.contains('T-MOBILE') ||
        hint.contains('VERIZON') ||
        hint.contains('AT&T') ||
        hint.contains('GOOGLE VOICE') ||
        hint.contains('谷歌 VOICE') ||
        hint.contains('谷歌VOICE')) {
      return 'US';
    }
    return 'GLB';
  }

  static Color _regionalTone(String code, PilotThemeTokens tokens) {
    switch (code) {
      case 'HK':
      case 'CN':
      case 'TW':
      case 'MO':
      case 'SG':
      case 'JP':
      case 'KR':
        return tokens.primary;
      case 'GB':
      case 'EE':
      case 'FI':
      case 'NL':
      case 'FR':
      case 'US':
        return tokens.info;
      case 'DE':
      case 'PL':
      case 'AT':
      case 'CH':
      case 'ES':
      case 'IT':
      case 'PT':
        return tokens.warning;
      case 'AU':
      case 'NZ':
      case 'IE':
      case 'TH':
      case 'MY':
      case 'PH':
      case 'VN':
      case 'ID':
        return tokens.secondary;
      default:
        return tokens.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final code = resolveIso(
      isoCode: isoCode,
      mcc: mcc,
      mnc: mnc,
      iccid: iccid,
      carrierHint: carrierHint,
    );
    final accent = _regionalTone(code, tokens);

    return UnconstrainedBox(
      child: Container(
        constraints: BoxConstraints(
          minWidth: compact ? 29 : 35,
          minHeight: compact ? 18.5 : 21.5,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 5.5 : 6.5,
          vertical: 1.5,
        ),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: tokens.isDark ? 0.16 : 0.09),
          borderRadius: BorderRadius.circular(compact ? 5.5 : 6.5),
          border: Border.all(
            color: accent.withValues(alpha: tokens.isDark ? 0.38 : 0.28),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: tokens.isDark ? 0.18 : 0.10),
              offset: const Offset(0, 1.5),
              blurRadius: 0,
            ),
          ],
        ),
        child: Center(
          widthFactor: 1.0,
          child: Text(
            code,
            style: tokens.tabularStyle(
              fontSize: compact ? 10 : 10.5,
              fontWeight: FontWeight.w800,
              color: accent,
              letterSpacing: 0.45,
            ),
          ),
        ),
      ),
    );
  }
}

/// 10/12-segment NVRAM capacity bar following the 90-8-2 Dark-Cockpit rule:
/// calm slate-silver when healthy (>=35%), surgical amber when <35%, coral-red when <18%.
class NvramSegmentedBar extends StatelessWidget {
  const NvramSegmentedBar({
    super.key,
    required this.freeBytes,
    this.totalReferenceBytes = 512 * 1024,
    this.segments = 12,
    this.compact = false,
  });

  final int freeBytes;
  final int totalReferenceBytes;
  final int segments;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final denom = math.max(totalReferenceBytes, freeBytes);
    final ratio = denom <= 0 ? 0.0 : (freeBytes / denom).clamp(0.0, 1.0);
    final litCount = freeBytes <= 0
        ? 0
        : (ratio * segments).round().clamp(1, segments);
    final barColor = ratio < 0.18
        ? tokens.danger
        : (ratio < 0.35 ? tokens.warning : tokens.secondary);

    return Semantics(
      label: '芯片剩余闪存 ${(freeBytes / 1024.0).toStringAsFixed(1)} KB',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < segments; i++) ...[
            if (i > 0) SizedBox(width: compact ? 2 : 2.5),
            Container(
              width: compact ? 4.5 : 5.5,
              height: compact ? 8 : 9.5,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: i < litCount
                    ? barColor
                    : tokens.border.withValues(alpha: tokens.isDark ? 0.55 : 0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Subtle top specular micro-rim overlay for active Titanium cards.
class ThemeIndustrialOverlay extends StatelessWidget {
  const ThemeIndustrialOverlay({
    super.key,
    required this.child,
    this.active = false,
  });

  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) => child;
}

/// Unified 46×26dp Precision Hardware Toggle Switch (`PilotSwitch`)
/// inside a >=48×48dp accessible hit target, featuring internal `✓` / `🔒` / spinner
/// state glyphs so color is never the sole indicator.
class PilotSwitch extends StatefulWidget {
  const PilotSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.isLoading = false,
    this.isLocked = false,
    this.activeColor,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isLoading;
  final bool isLocked;
  final Color? activeColor;
  final String? semanticLabel;

  @override
  State<PilotSwitch> createState() => _PilotSwitchState();
}

class _PilotSwitchState extends State<PilotSwitch> {
  bool _focused = false;

  void _trigger() {
    if (widget.isLoading || widget.onChanged == null) return;
    HapticFeedback.lightImpact();
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = Duration(milliseconds: reduceMotion ? 0 : 180);
    final effectiveActive = widget.activeColor ?? tokens.primarySolid;
    final interactive = !widget.isLoading && widget.onChanged != null;

    final trackColor = widget.value
        ? effectiveActive.withValues(
            alpha: (widget.isLocked || !interactive) ? 0.72 : 1.0,
          )
        : tokens.switchTrackOff;
    final borderColor = _focused
        ? tokens.borderActive
        : (widget.value
              ? effectiveActive.withValues(alpha: 0.85)
              : tokens.switchBorderOff);
    final thumbColor = widget.value
        ? tokens.switchThumbOn
        : tokens.switchThumbOff;

    return Semantics(
      button: true,
      toggled: widget.value,
      enabled: interactive,
      label: widget.semanticLabel,
      excludeSemantics: true,
      onTap: interactive ? _trigger : null,
      child: FocusableActionDetector(
        enabled: interactive,
        mouseCursor: interactive
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowFocusHighlight: (focused) {
          if (_focused != focused) {
            setState(() => _focused = focused);
          }
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _trigger();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: interactive ? _trigger : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(
              child: AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                width: 46,
                height: 26,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: trackColor,
                  border: Border.all(
                    color: borderColor,
                    width: _focused ? 1.8 : 1.25,
                  ),
                  boxShadow: _focused
                      ? [
                          BoxShadow(
                            color: tokens.borderActive.withValues(alpha: 0.32),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
                child: widget.isLoading
                    ? Center(
                        child: SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            value: duration == Duration.zero ? 0.72 : null,
                            strokeWidth: 2.0,
                            color: widget.value
                                ? tokens.switchThumbOn
                                : tokens.primary,
                          ),
                        ),
                      )
                    : AnimatedAlign(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        alignment: widget.value
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          width: 19,
                          height: 19,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: thumbColor,
                            border: widget.value
                                ? null
                                : Border.all(
                                    color: tokens.switchBorderOff.withValues(
                                      alpha: 0.42,
                                    ),
                                    width: 0.8,
                                  ),
                            boxShadow: [
                              BoxShadow(
                                color: tokens.switchThumbShadow,
                                blurRadius: 3,
                                offset: const Offset(0, 1.5),
                              ),
                            ],
                          ),
                          child: Center(
                            child: widget.isLocked
                                ? Icon(
                                    Icons.lock_rounded,
                                    size: 10.5,
                                    color: widget.value
                                        ? effectiveActive
                                        : tokens.textSecondary,
                                  )
                                : (widget.value
                                      ? Icon(
                                          Icons.check_rounded,
                                          size: 12,
                                          color: effectiveActive,
                                        )
                                      : Container(
                                          width: 4.5,
                                          height: 4.5,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: tokens.switchBorderOff,
                                          ),
                                        )),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Item descriptor for [PilotSegmentedBar].
class PilotSegmentItem {
  const PilotSegmentItem({
    this.key,
    required this.label,
    this.icon,
    this.iconWidget,
    this.showLiveDot = false,
    this.badgeText,
    this.accentColor,
  });

  final Key? key;
  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final bool showLiveDot;
  final String? badgeText;
  final Color? accentColor;
}

/// Unified Sliding Ceramic Capsule Switcher (`PilotSegmentedBar`) replacing
/// disparate full-primary blocks and raw underline TabBars across all hubs.
class PilotSegmentedBar extends StatelessWidget {
  const PilotSegmentedBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
    this.compact = false,
  });

  final List<PilotSegmentItem> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final outerRadius = tokens.mediumRadius;
    final innerRadius = tokens.smallRadius;

    return Container(
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(outerRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            Expanded(
              child: _buildSegment(
                context,
                tokens: tokens,
                item: items[i],
                index: i,
                isSelected: i == selectedIndex,
                innerRadius: innerRadius,
                reduceMotion: reduceMotion,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSegment(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required PilotSegmentItem item,
    required int index,
    required bool isSelected,
    required double innerRadius,
    required bool reduceMotion,
  }) {
    final activeAccent = item.accentColor != null
        ? tokens.clampReadableAccent(item.accentColor!)
        : tokens.primary;
    final fg = isSelected ? activeAccent : tokens.textSecondary;
    final dense4 = items.length >= 4;
    final dense3 = items.length == 3;
    final hPad = dense4
        ? 4.0
        : (dense3 ? (compact ? 5.0 : 6.0) : (compact ? 7.0 : 10.0));
    final iconSize = dense4 ? 13.5 : (dense3 ? 14.0 : 15.5);
    final iconGap = dense4 ? 3.0 : (dense3 ? 4.0 : 5.0);
    final labelSize = dense4
        ? 11.5
        : (dense3 ? (compact ? 11.5 : 12.0) : (compact ? 12.0 : 13.0));

    return Semantics(
      key: item.key,
      button: true,
      selected: isSelected,
      label: item.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(innerRadius),
          onTap: () {
            if (index != selectedIndex) {
              HapticFeedback.selectionClick();
              onChanged(index);
            }
          },
          child: AnimatedContainer(
            duration: Duration(milliseconds: reduceMotion ? 0 : 170),
            curve: Curves.easeOutCubic,
            constraints: BoxConstraints(minHeight: compact ? 33 : 40),
            padding: EdgeInsets.symmetric(
              horizontal: hPad,
              vertical: compact ? 4 : 7,
            ),
            decoration: BoxDecoration(
              gradient: isSelected
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.alphaBlend(
                          activeAccent.withValues(
                            alpha: tokens.isDark ? 0.28 : 0.14,
                          ),
                          tokens.surface,
                        ),
                        Color.alphaBlend(
                          activeAccent.withValues(
                            alpha: tokens.isDark ? 0.16 : 0.08,
                          ),
                          tokens.surface,
                        ),
                      ],
                    )
                  : null,
              borderRadius: BorderRadius.circular(innerRadius),
              border: Border.all(
                color: isSelected
                    ? activeAccent.withValues(
                        alpha: tokens.isDark ? 0.75 : 0.55,
                      )
                    : Colors.transparent,
                width: isSelected ? 1.4 : 1.0,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: activeAccent.withValues(
                          alpha: tokens.isDark ? 0.22 : 0.10,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (item.iconWidget != null) ...[
                  item.iconWidget!,
                  SizedBox(width: iconGap),
                ] else if (item.icon != null) ...[
                  Icon(item.icon, size: iconSize, color: fg),
                  SizedBox(width: iconGap),
                ],
                if (item.showLiveDot) ...[
                  Container(
                    width: 6.5,
                    height: 6.5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tokens.success,
                      boxShadow: [
                        BoxShadow(
                          color: tokens.success.withValues(alpha: 0.45),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: iconGap),
                ],
                Flexible(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: labelSize,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                      color: fg,
                      letterSpacing: dense4 ? -0.2 : -0.1,
                    ),
                  ),
                ),
                if (item.badgeText != null) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: fg.withValues(alpha: isSelected ? 0.20 : 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      item.badgeText!,
                      style: tokens.tabularStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Standardized external field label + child container for business-proportional
/// 44dp / 74dp form grids.
class PilotLabeledField extends StatelessWidget {
  const PilotLabeledField({
    super.key,
    required this.label,
    required this.child,
    this.trailing,
  });

  final String label;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textSecondary,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
        const SizedBox(height: 5),
        child,
      ],
    );
  }
}

/// 3-3 Dimensional Split Keycap OTP Cabin (`[4][8][2] • [9][1][0]`)
/// with 10-minute OTP freshness decay progress bar and 1-tap copy button.
class SplitKeycapOtpCabin extends StatelessWidget {
  const SplitKeycapOtpCabin({
    super.key,
    required this.otp,
    this.receivedAtMillis,
    this.onCopied,
  });

  final String otp;
  final int? receivedAtMillis;
  final VoidCallback? onCopied;

  static const int _freshWindowMs = 10 * 60 * 1000;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final rawOtp = otp.trim();
    final dashIdx = rawOtp.indexOf('-');
    final hasPrefix = dashIdx > 0 && dashIdx < rawOtp.length - 1;
    final prefixText = hasPrefix ? rawOtp.substring(0, dashIdx + 1) : '';
    final digitsBody = hasPrefix ? rawOtp.substring(dashIdx + 1) : rawOtp;
    final chars = digitsBody.split('');
    final splitIndex = chars.length >= 4
        ? (chars.length / 2).ceil()
        : chars.length;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedMs = receivedAtMillis == null
        ? 0
        : math.max(0, nowMs - receivedAtMillis!);
    final remainRatio = receivedAtMillis == null
        ? 1.0
        : ((_freshWindowMs - elapsedMs) / _freshWindowMs).clamp(0.0, 1.0);
    final remainSec = ((_freshWindowMs - elapsedMs) / 1000).ceil().clamp(0, 600);
    final freshLabel = receivedAtMillis == null
        ? '验证码已提取'
        : (remainSec <= 0
              ? '已超过 10m 鲜活期'
              : '鲜活余量 ${(remainSec ~/ 60).toString().padLeft(2, '0')}:${(remainSec % 60).toString().padLeft(2, '0')}');
    final barColor = remainRatio <= 0
        ? tokens.textTertiary.withValues(alpha: 0.4)
        : (remainRatio < 0.35 ? tokens.warning : tokens.success);

    final copyDigits = stripOtpPrefix(rawOtp);

    Widget buildKeycaps() {
      return Semantics(
        label: '验证码 $copyDigits',
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasPrefix) ...[
                Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.center,
                  decoration: tokens.keycapDecoration(
                    radius: 8,
                    active: true,
                    accent: tokens.borderActive,
                  ),
                  child: Text(
                    prefixText,
                    style: tokens.monoStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: tokens.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
              ],
              for (var i = 0; i < chars.length; i++) ...[
                if (i > 0 && !(i == splitIndex && chars.length >= 4))
                  const SizedBox(width: 4),
                if (i == splitIndex && chars.length >= 4)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: Text(
                      '•',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: tokens.textTertiary,
                      ),
                    ),
                  ),
                Container(
                  width: 30,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: tokens.keycapDecoration(radius: 8),
                  child: Text(
                    chars[i],
                    style: tokens.tabularStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: tokens.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    Widget buildCopyButton({bool fullWidth = false}) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: SizedBox(
          width: fullWidth ? double.infinity : null,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: copyDigits)));
              unawaited(HapticFeedback.lightImpact());
              if (onCopied != null) {
                onCopied!();
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已复制验证码 $copyDigits')),
                );
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: Text(
              '复制验证码 $copyDigits',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      );
    }

    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final minInlineWidth =
        348.0 +
        (rawOtp.length > 6 ? (rawOtp.length - 6) * 24.0 : 0.0) +
        (textScale > 1.05 ? (textScale - 1.0) * 140.0 : 0.0);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final stackCopyBtn = box.maxWidth < minInlineWidth;
              if (stackCopyBtn) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    buildKeycaps(),
                    const SizedBox(height: 8),
                    buildCopyButton(fullWidth: true),
                  ],
                );
              }
              return Row(
                children: [
                  Flexible(child: buildKeycaps()),
                  const SizedBox(width: 10),
                  buildCopyButton(),
                ],
              );
            },
          ),
          if (receivedAtMillis != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '10 分钟验证码鲜活度',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: tokens.textSecondary),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  freshLabel,
                  style: tokens.tabularStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: math.max(0.03, remainRatio),
                minHeight: 4,
                backgroundColor: tokens.border.withValues(alpha: 0.4),
                valueColor: AlwaysStoppedAnimation<Color>(barColor),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Circular Keep-Alive Ring Dial for Keep-Alive Ledger & 3D Consistency.
/// Enforces inner-chord safe padding + `FittedBox` so center metrics can never
/// touch or collide with the circular arc stroke at any text length or font scale.
class KeepAliveRingDial extends StatelessWidget {
  const KeepAliveRingDial({
    super.key,
    required this.progress,
    required this.centerText,
    this.subText,
    this.size = 54,
    this.accentColor,
  });

  final double progress;
  final String centerText;
  final String? subText;
  final double size;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final color =
        accentColor ??
        (progress <= 0.08
            ? tokens.danger
            : (progress <= 0.22 ? tokens.warning : tokens.primary));
    final strokeWidth = (size * 0.064).clamp(2.8, 3.6);
    final chordInset = (size * 0.175).clamp(7.5, 12.0);

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RingDialPainter(
          progress: progress.clamp(0.0, 1.0),
          trackColor: tokens.border.withValues(
            alpha: tokens.isDark ? 0.55 : 0.8,
          ),
          arcColor: color,
          strokeWidth: strokeWidth,
        ),
        child: Padding(
          padding: EdgeInsets.all(chordInset),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerText,
                    style: tokens.tabularStyle(
                      fontSize: (size * 0.24).clamp(11.0, 15.0),
                      fontWeight: FontWeight.w800,
                      color: color,
                      height: 1.08,
                    ),
                  ),
                  if (subText != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subText!,
                      style: TextStyle(
                        fontSize: 11,
                        color: tokens.textSecondary,
                        fontWeight: FontWeight.w600,
                        height: 1.08,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingDialPainter extends CustomPainter {
  const _RingDialPainter({
    required this.progress,
    required this.trackColor,
    required this.arcColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color arcColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius =
        (math.min(size.width, size.height) / 2) - (strokeWidth / 2) - 0.5;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = arcColor;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _RingDialPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.arcColor != arcColor ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// Real-Time Signal Area Sparkline for 3D Linkage Hub.
class SignalAreaSparkline extends StatelessWidget {
  const SignalAreaSparkline({
    super.key,
    required this.samplesDbm,
    this.height = 48,
  });

  final List<int> samplesDbm;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _SparklinePainter(
            samples: samplesDbm,
            lineColor: tokens.primary,
            gridColor: tokens.borderSubtle,
          ),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.samples,
    required this.lineColor,
    required this.gridColor,
  });

  final List<int> samples;
  final Color lineColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      gridPaint,
    );

    if (samples.isEmpty) return;
    final pts = <Offset>[];
    final count = samples.length;
    for (var i = 0; i < count; i++) {
      final x = count == 1 ? size.width * 0.5 : (i / (count - 1)) * size.width;
      final normalized =
          ((samples[i].clamp(-120, -55) + 120) / 65.0).clamp(0.08, 0.92);
      final y = size.height * (1.0 - normalized);
      pts.add(Offset(x, y));
    }
    if (pts.length == 1) {
      pts.insert(0, Offset(0, pts.first.dy));
      pts.add(Offset(size.width, pts.last.dy));
    }

    final areaPath = Path()..moveTo(pts.first.dx, size.height);
    for (final p in pts) {
      areaPath.lineTo(p.dx, p.dy);
    }
    areaPath
      ..lineTo(pts.last.dx, size.height)
      ..close();
    final rect = Offset.zero & size;
    canvas.drawPath(
      areaPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            lineColor.withValues(alpha: 0.28),
            lineColor.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );

    final linePath = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      linePath.lineTo(pts[i].dx, pts[i].dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.samples != samples || oldDelegate.lineColor != lineColor;
}

/// Vector SimPilot brand emblem (chamfered Titanium SIM silhouette + 45° compass
/// flight vector + gold micro-pads).
class SimPilotBrandMark extends StatelessWidget {
  const SimPilotBrandMark({
    super.key,
    this.size = 30,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _SimPilotBrandPainter(tokens: tokens),
        ),
      ),
    );
  }
}

class _SimPilotBrandPainter extends CustomPainter {
  const _SimPilotBrandPainter({required this.tokens});

  final PilotThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final rect = Offset.zero & Size(s, s);
    final plateRadius = Radius.circular(s * 0.26);
    final plateRRect = RRect.fromRectAndRadius(rect, plateRadius);

    final plateBg = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: tokens.isDark
          ? [tokens.surfaceElevated, const Color(0xFF0A0E1A)]
          : [const Color(0xFF141B30), const Color(0xFF1F2A48)],
    );
    canvas.drawRRect(
      plateRRect,
      Paint()..shader = plateBg.createShader(rect),
    );
    canvas.drawRRect(
      plateRRect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = const Color(0xFF818CF8).withValues(alpha: 0.50),
    );

    double sx(double v) => (v / 108.0) * s;
    final simPath = Path()
      ..moveTo(sx(36), sx(23))
      ..lineTo(sx(62), sx(23))
      ..lineTo(sx(78), sx(39))
      ..lineTo(sx(78), sx(79))
      ..quadraticBezierTo(sx(78), sx(85), sx(72), sx(85))
      ..lineTo(sx(36), sx(85))
      ..quadraticBezierTo(sx(30), sx(85), sx(30), sx(79))
      ..lineTo(sx(30), sx(29))
      ..quadraticBezierTo(sx(30), sx(23), sx(36), sx(23))
      ..close();

    const accent = Color(0xFF818CF8);
    canvas.drawPath(
      simPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.3, s * 0.048)
        ..strokeJoin = StrokeJoin.round
        ..color = accent,
    );

    final goldPaint = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(sx(38), sx(63), sx(8), sx(6.5)),
        Radius.circular(sx(1.5)),
      ),
      goldPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(sx(38), sx(72), sx(8), sx(5.5)),
        Radius.circular(sx(1.5)),
      ),
      goldPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(sx(48.5), sx(72), sx(7.5), sx(5.5)),
        Radius.circular(sx(1.5)),
      ),
      Paint()..color = const Color(0xFFFBBF24),
    );

    final upperWing = Path()
      ..moveTo(sx(69), sx(37))
      ..lineTo(sx(45), sx(48.5))
      ..lineTo(sx(54), sx(52.5))
      ..close();
    final lowerWing = Path()
      ..moveTo(sx(69), sx(37))
      ..lineTo(sx(57.5), sx(61))
      ..lineTo(sx(54), sx(52.5))
      ..close();
    canvas.drawPath(upperWing, Paint()..color = Colors.white);
    canvas.drawPath(lowerWing, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _SimPilotBrandPainter oldDelegate) =>
      oldDelegate.tokens != tokens;
}

/// Restrained tonal squircle icon badge for settings rows, tool hubs, and menus.
class PilotIconBox extends StatelessWidget {
  const PilotIconBox({
    super.key,
    required this.icon,
    this.tone,
    this.size = 36,
    this.iconSize = 18,
  });

  final IconData icon;
  final Color? tone;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final effective = tone ?? tokens.primary;
    final radius = math.min(tokens.smallRadius + 1, size * 0.28);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            effective.withValues(alpha: tokens.isDark ? 0.22 : 0.13),
            effective.withValues(alpha: tokens.isDark ? 0.12 : 0.06),
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: effective.withValues(alpha: tokens.isDark ? 0.38 : 0.26),
          width: 1,
        ),
      ),
      child: Icon(
        icon,
        size: iconSize,
        color: effective,
      ),
    );
  }
}

/// Unified Titanium Cockpit empty/placeholder state panel.
class PilotEmptyState extends StatelessWidget {
  const PilotEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.tone,
    this.action,
    this.actions = const <Widget>[],
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? tone;
  final Widget? action;
  final List<Widget> actions;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final card = Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 24,
        vertical: compact ? 18 : 26,
      ),
      decoration: BoxDecoration(
        color: compact ? tokens.cockpitSurface : tokens.surface,
        borderRadius: BorderRadius.circular(
          compact ? tokens.mediumRadius : tokens.cardRadius,
        ),
        border: Border.all(
          color: compact ? tokens.borderSubtle : tokens.border,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PilotIconBox(
            icon: icon,
            tone: tone ?? tokens.textTertiary,
            size: compact ? 40 : 48,
            iconSize: compact ? 19 : 22,
          ),
          SizedBox(height: compact ? 10 : 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 14 : 15.5,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              subtitle!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: compact ? 12.5 : 13,
                height: 1.48,
                color: tokens.textSecondary,
              ),
            ),
          ],
          if (action != null || actions.isNotEmpty) ...[
            SizedBox(height: compact ? 12 : 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ?action,
                ...actions,
              ],
            ),
          ],
        ],
      ),
    );

    if (compact) return card;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: card,
      ),
    );
  }
}

/// Zero-timer Titanium Cockpit skeleton placeholder card for initial loading.
/// Deliberately avoids continuous AnimationControllers to keep idle GPU load at
/// zero and preserve deterministic widget-test settling.
class PilotSkeletonCard extends StatelessWidget {
  const PilotSkeletonCard({
    super.key,
    this.lines = 2,
    this.showLeading = true,
    this.showTrailingPill = true,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  final int lines;
  final bool showLeading;
  final bool showTrailingPill;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final barPrimary = tokens.surfaceElevated;
    final barSecondary = tokens.cockpitSurface;

    return ExcludeSemantics(
      child: RepaintBoundary(
        child: Container(
          margin: margin,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (showLeading) ...[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: barPrimary,
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: 0.54,
                          child: Container(
                            height: 12,
                            decoration: BoxDecoration(
                              color: barPrimary,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                        const SizedBox(height: 7),
                        FractionallySizedBox(
                          widthFactor: 0.36,
                          child: Container(
                            height: 10,
                            decoration: BoxDecoration(
                              color: barSecondary,
                              borderRadius: BorderRadius.circular(5),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showTrailingPill) ...[
                    const SizedBox(width: 10),
                    Container(
                      width: 54,
                      height: 22,
                      decoration: BoxDecoration(
                        color: barSecondary,
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ],
                ],
              ),
              if (lines > 1) ...[
                const SizedBox(height: 12),
                for (var i = 1; i < lines; i++) ...[
                  if (i > 1) const SizedBox(height: 7),
                  FractionallySizedBox(
                    widthFactor: i == lines - 1 ? 0.72 : 0.92,
                    child: Container(
                      height: 10,
                      decoration: BoxDecoration(
                        color: barSecondary,
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Reusable Titanium Cockpit collapsible panel replacing raw Material ExpansionTile.
class PilotCollapsibleSection extends StatefulWidget {
  const PilotCollapsibleSection({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.icon,
    this.tone,
    this.initiallyExpanded = false,
    this.expanded,
    this.onExpansionChanged,
    this.flat = false,
    this.trailingActions = const <Widget>[],
    this.margin = const EdgeInsets.only(bottom: 12),
    this.contentPadding = const EdgeInsets.fromLTRB(14, 12, 14, 14),
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Color? tone;
  final bool initiallyExpanded;
  final bool? expanded;
  final ValueChanged<bool>? onExpansionChanged;
  final bool flat;
  final List<Widget> trailingActions;
  final List<Widget> children;
  final EdgeInsetsGeometry margin;
  final EdgeInsetsGeometry contentPadding;

  @override
  State<PilotCollapsibleSection> createState() =>
      _PilotCollapsibleSectionState();
}

class _PilotCollapsibleSectionState extends State<PilotCollapsibleSection> {
  late bool _internalExpanded = widget.initiallyExpanded;

  bool get _isExpanded => widget.expanded ?? _internalExpanded;

  void _toggle() {
    final next = !_isExpanded;
    if (widget.expanded == null) {
      setState(() => _internalExpanded = next);
    }
    widget.onExpansionChanged?.call(next);
    unawaited(HapticFeedback.selectionClick());
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isExpanded = _isExpanded;
    final radius = widget.flat ? tokens.mediumRadius : tokens.cardRadius;
    return Container(
      margin: widget.flat ? EdgeInsets.zero : widget.margin,
      decoration: widget.flat
          ? BoxDecoration(
              color: tokens.cockpitSurface,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: tokens.borderSubtle),
            )
          : BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: tokens.border),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: isExpanded
                  ? BorderRadius.vertical(top: Radius.circular(radius))
                  : BorderRadius.circular(radius),
              onTap: _toggle,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    widget.flat ? 12 : 14,
                    10,
                    12,
                    10,
                  ),
                  child: Row(
                    children: [
                      if (widget.icon != null) ...[
                        PilotIconBox(
                          icon: widget.icon!,
                          tone: widget.tone ?? tokens.primary,
                          size: 34,
                          iconSize: 17,
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: TextStyle(
                                fontSize: widget.flat ? 13.5 : 14,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                            if (widget.subtitle != null &&
                                widget.subtitle!.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                widget.subtitle!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      ...widget.trailingActions,
                      Icon(
                        isExpanded
                            ? Icons.expand_less_rounded
                            : Icons.expand_more_rounded,
                        color: tokens.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (isExpanded) ...[
            Divider(height: 1, color: tokens.borderSubtle),
            Padding(
              padding: widget.flat
                  ? const EdgeInsets.fromLTRB(12, 12, 12, 12)
                  : widget.contentPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.children,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Unified Titanium Cockpit secondary action button (`surfaceElevated` fill +
/// `1px` border, optional capsule shape, loading spinner, and >= 44dp touch area).
class PilotSecondaryButton extends StatelessWidget {
  const PilotSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.tone,
    this.compact = false,
    this.capsule = true,
    this.isLoading = false,
    this.expand = false,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final Color? tone;
  final bool compact;
  final bool capsule;
  final bool isLoading;
  final bool expand;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final enabled = onPressed != null && !isLoading;
    final accent = tone != null ? tokens.clampReadableAccent(tone!) : null;
    final fg = !enabled
        ? tokens.textDisabled
        : (accent ?? tokens.textPrimary);
    final borderColor = !enabled
        ? tokens.borderSubtle
        : (accent != null
              ? accent.withValues(alpha: tokens.isDark ? 0.42 : 0.32)
              : tokens.border);
    final bgColor = !enabled
        ? tokens.surfaceSubtle
        : (accent != null
              ? accent.withValues(alpha: tokens.isDark ? 0.12 : 0.07)
              : tokens.surfaceElevated);
    final radius = BorderRadius.circular(capsule ? 999 : tokens.smallRadius);
    final visualHeight = compact ? 38.0 : 44.0;

    Widget content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (isLoading) ...[
          SizedBox(
            width: compact ? 14 : 16,
            height: compact ? 14 : 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fg),
            ),
          ),
          const SizedBox(width: 7),
        ] else if (icon != null) ...[
          Icon(icon, size: compact ? 15.5 : 17.5, color: fg),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 12.5 : 13.0,
              fontWeight: FontWeight.w600,
              color: fg,
              height: 1.2,
            ),
          ),
        ),
      ],
    );

    Widget button = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: enabled
            ? () {
                unawaited(HapticFeedback.lightImpact());
                onPressed?.call();
              }
            : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 48),
          child: Center(
            widthFactor: expand ? null : 1.0,
            heightFactor: 1.0,
            child: Container(
              constraints: BoxConstraints(
                minHeight: visualHeight,
                minWidth: expand ? double.infinity : 0,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 12 : 14,
                vertical: compact ? 8 : 10,
              ),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: radius,
                border: Border.all(color: borderColor, width: 1),
              ),
              child: content,
            ),
          ),
        ),
      ),
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      button = Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

/// Dual-color NVRAM fitment progress bar (`[Existing Used | Projected Write | Remaining Free]`)
/// used in Vault Hub, Dormant Vault cards, and Pre-Write RSP Preview to visualize
/// exact chip memory consumption before writing an eSIM profile.
class DualColorNvramBar extends StatelessWidget {
  const DualColorNvramBar({
    super.key,
    required this.freeBytes,
    this.projectedBytes = 0,
    this.totalReferenceBytes = 512 * 1024,
    this.height = 7.5,
  });

  final int freeBytes;
  final int projectedBytes;
  final int totalReferenceBytes;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final total = math.max(
      math.max(totalReferenceBytes, freeBytes + projectedBytes),
      1,
    );
    final usedBytes = math.max(0, total - freeBytes);
    final usedFrac = (usedBytes / total).clamp(0.0, 1.0);
    final projFrac = projectedBytes <= 0
        ? 0.0
        : (projectedBytes / total).clamp(0.02, 1.0 - usedFrac);
    final overCapacity = projectedBytes > freeBytes;
    final projColor = overCapacity ? tokens.danger : tokens.primary;

    return Semantics(
      label:
          '闪存容量预检：剩余 ${(freeBytes / 1024).toStringAsFixed(1)} KB'
          '${projectedBytes > 0 ? "，预计占用 ${(projectedBytes / 1024).toStringAsFixed(1)} KB" : ""}',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: height,
          color: tokens.isDark
              ? tokens.border.withValues(alpha: 0.48)
              : tokens.border,
          child: LayoutBuilder(
            builder: (context, box) {
              final w = box.maxWidth;
              final usedW = (w * usedFrac).clamp(0.0, w);
              final gap = (usedW > 1 && projFrac > 0) ? 2.0 : 0.0;
              final projW =
                  ((w - usedW - gap) *
                          (projFrac / math.max(0.001, 1.0 - usedFrac)))
                      .clamp(0.0, math.max(0.0, w - usedW - gap));
              return Row(
                children: [
                  if (usedW > 0)
                    Container(width: usedW, color: tokens.secondary),
                  if (gap > 0) SizedBox(width: gap),
                  if (projW > 0)
                    Container(width: projW.toDouble(), color: projColor),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Responsive multi-column form/action row adhering to TITANIUM COCKPIT Rule 5.3:
/// automatically degrades to a vertical [Column] when container width falls below
/// [minWidth] or text scale exceeds [maxInlineScale], eliminating `< 40dp` crushed
/// inputs and `RenderFlex` overflows on `< 340dp` narrow screens or `1.35x` scale.
class PilotAdaptiveRow extends StatelessWidget {
  const PilotAdaptiveRow({
    super.key,
    required this.children,
    this.flexes,
    this.minWidth = 310,
    this.maxInlineScale = 1.24,
    this.spacing = 8,
    this.runSpacing = 10,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final List<Widget> children;
  final List<int>? flexes;
  final double minWidth;
  final double maxInlineScale;
  final double spacing;
  final double runSpacing;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    return LayoutBuilder(
      builder: (context, box) {
        final stack = box.maxWidth < minWidth || textScale > maxInlineScale;
        if (stack) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: runSpacing),
                children[i],
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(width: spacing),
              Expanded(
                flex: (flexes != null && i < flexes!.length) ? flexes![i] : 1,
                child: children[i],
              ),
            ],
          ],
        );
      },
    );
  }
}
