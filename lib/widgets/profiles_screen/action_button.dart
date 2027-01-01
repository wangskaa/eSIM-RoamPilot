import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../common/loading_spinner.dart';

/// Compact Titanium Cockpit command button (`38dp` visual height inside
/// `>=44dp` touch target; supports primary CTA pill with optional short label).
class ActionButton extends StatelessWidget {
  final IconData icon;
  final Widget? iconWidget;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String label;
  final String? inlineText;
  final bool isPrimary;
  final bool isDestructive;
  final bool isLoading;
  final int badgeCount;

  const ActionButton({
    super.key,
    required this.icon,
    this.iconWidget,
    this.onPressed,
    this.onLongPress,
    required this.label,
    this.inlineText,
    this.isPrimary = false,
    this.isDestructive = false,
    this.isLoading = false,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isSmall = MediaQuery.sizeOf(context).width < 340;
    final boxHeight = isSmall ? 36.0 : 38.0;
    final radius = tokens.smallRadius;
    final enabled = !isLoading && onPressed != null;

    Color bgColor;
    Color borderColor;
    Color fgColor;
    if (isDestructive) {
      bgColor = tokens.danger.withValues(alpha: tokens.isDark ? 0.15 : 0.09);
      borderColor = tokens.danger.withValues(alpha: 0.35);
      fgColor = tokens.danger;
    } else if (isPrimary) {
      bgColor = enabled
          ? tokens.primarySolid
          : tokens.primarySolid.withValues(alpha: 0.42);
      borderColor = enabled ? tokens.primarySolid : Colors.transparent;
      fgColor = tokens.switchThumbOn;
    } else {
      bgColor = tokens.surface;
      borderColor = tokens.border;
      fgColor = tokens.textPrimary;
    }

    final showInlineLabel =
        inlineText != null && inlineText!.isNotEmpty && !isSmall;

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Tooltip(
        message: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(radius),
            onTap: isLoading ? null : onPressed,
            onLongPress: isLoading ? null : onLongPress,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Center(
                widthFactor: 1.0,
                heightFactor: 1.0,
                child: Container(
                  height: boxHeight,
                  width: showInlineLabel ? null : boxHeight,
                  padding: showInlineLabel
                      ? const EdgeInsets.symmetric(horizontal: 11)
                      : EdgeInsets.zero,
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(color: borderColor),
                    boxShadow: (isPrimary && enabled)
                        ? [
                            BoxShadow(
                              color: tokens.primarySolid.withValues(
                                alpha: tokens.isDark ? 0.32 : 0.22,
                              ),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    clipBehavior: Clip.none,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          isLoading
                              ? LoadingSpinner(
                                  size: 16,
                                  strokeWidth: 2,
                                  color: fgColor,
                                )
                              : (iconWidget ??
                                    Icon(
                                      icon,
                                      color: onPressed == null
                                          ? (isPrimary
                                                ? tokens.switchThumbOn
                                                      .withValues(alpha: 0.85)
                                                : tokens.textDisabled)
                                          : fgColor,
                                      size: 18,
                                    )),
                          if (showInlineLabel) ...[
                            const SizedBox(width: 4),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 88),
                              child: Text(
                                inlineText!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: onPressed == null
                                      ? (isPrimary
                                            ? tokens.switchThumbOn.withValues(
                                                alpha: 0.85,
                                              )
                                            : tokens.textDisabled)
                                      : fgColor,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (badgeCount > 0 && !isLoading)
                        Positioned(
                          top: -5,
                          right: showInlineLabel ? -8 : -5,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.dangerSolid,
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(
                                color: tokens.cockpitSurface,
                                width: 1.5,
                              ),
                            ),
                            constraints: const BoxConstraints(
                              minWidth: 16,
                              minHeight: 16,
                            ),
                            child: Center(
                              child: Text(
                                badgeCount > 99 ? '99+' : '$badgeCount',
                                style: tokens.tabularStyle(
                                  color: tokens.switchThumbOn,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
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
      ),
    );
  }
}
