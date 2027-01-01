import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Compact Titanium dual-core slot pill (`SE0 ⇄ SE1`) inside >=44dp hit target.
class SwitchModeButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String topLabel;
  final String bottomLabel;
  final bool isLoading;

  const SwitchModeButton({
    super.key,
    this.onPressed,
    required this.topLabel,
    required this.bottomLabel,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isSmall = MediaQuery.sizeOf(context).width < 350;
    final radius = tokens.smallRadius;
    final activeTone = tokens.secondary;
    final enabled = onPressed != null && !isLoading;

    return Tooltip(
      message: '$topLabel ⇄ $bottomLabel',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: isLoading ? null : onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 50, minHeight: 44),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Container(
                height: isSmall ? 36 : 38,
                padding: EdgeInsets.symmetric(horizontal: isSmall ? 7.5 : 9.5),
                decoration: BoxDecoration(
                  color: enabled
                      ? activeTone.withValues(alpha: tokens.isDark ? 0.16 : 0.09)
                      : tokens.surface,
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: enabled
                        ? activeTone.withValues(
                            alpha: tokens.isDark ? 0.48 : 0.34,
                          )
                        : tokens.border,
                    width: 1.2,
                  ),
                ),
                child: Center(
                  child: isLoading
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: activeTone,
                          ),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.swap_horiz_rounded,
                              size: 13.5,
                              color: onPressed == null
                                  ? tokens.textDisabled
                                  : activeTone,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              topLabel,
                              style: tokens.tabularStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: onPressed == null
                                    ? tokens.textDisabled
                                    : activeTone,
                                letterSpacing: 0.3,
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
