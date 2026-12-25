import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../common/loading_spinner.dart';
import '../../settings/app_settings.dart';

class ActionButton extends StatelessWidget {
  final IconData icon;
  final Widget? iconWidget;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final String label;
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
    this.isPrimary = false,
    this.isDestructive = false,
    this.isLoading = false,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isSmall = MediaQuery.of(context).size.width < 300;
    final buttonSize = isSmall ? 44.0 : 54.0;
    final glass = AppSettings().enableGlassUi || tokens.isGlass;
    final radius = tokens.smallRadius + 2;

    Color bgColor;
    Color borderColor;
    Color iconColor;
    if (isDestructive) {
      bgColor = tokens.danger.withValues(alpha: tokens.isDark ? 0.16 : 0.08);
      borderColor = tokens.danger.withValues(alpha: 0.35);
      iconColor = tokens.danger;
    } else if (isPrimary) {
      bgColor = glass
          ? tokens.primary.withValues(alpha: 0.88)
          : tokens.primary;
      borderColor = tokens.primary;
      iconColor = tokens.onPrimary;
    } else {
      bgColor = glass
          ? Colors.white.withValues(alpha: tokens.isDark ? 0.06 : 0.65)
          : tokens.surface;
      borderColor = tokens.border;
      iconColor = tokens.textPrimary;
    }

    return SizedBox(
      width: buttonSize,
      height: buttonSize,
      child: Container(
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: borderColor),
        ),
        child: Tooltip(
          message: label,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(radius),
              onTap: isLoading ? null : onPressed,
              onLongPress: isLoading ? null : onLongPress,
              child: Center(
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    isLoading
                        ? LoadingSpinner(
                            size: 19,
                            strokeWidth: 2,
                            color: iconColor,
                          )
                        : (iconWidget ??
                              Icon(
                                icon,
                                color: onPressed == null
                                    ? tokens.textSecondary.withValues(
                                        alpha: 0.45,
                                      )
                                    : iconColor,
                                size: 20,
                              )),
                    if (badgeCount > 0 && !isLoading)
                      Positioned(
                        top: -5,
                        right: -5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.danger,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: tokens.surface,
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
                                color: Colors.white,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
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
    );
  }
}
