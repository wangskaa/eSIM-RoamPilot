import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../settings/app_settings.dart';

class SwitchModeButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String topLabel; // Current mode (Large/Primary)
  final String bottomLabel; // Alternative mode (Small/Muted)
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
    final isSmall = MediaQuery.of(context).size.width < 350;
    final buttonWidth = isSmall ? 56.0 : 66.0;
    final buttonHeight = isSmall ? 44.0 : 54.0;
    final glass = AppSettings().enableGlassUi || tokens.isGlass;
    final radius = tokens.smallRadius + 2;

    return SizedBox(
      width: buttonWidth,
      height: buttonHeight,
      child: Container(
        decoration: BoxDecoration(
          color: glass
              ? Colors.white.withValues(alpha: tokens.isDark ? 0.06 : 0.65)
              : tokens.surface,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: tokens.primary.withValues(alpha: tokens.isDark ? 0.35 : 0.25),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(radius),
            onTap: isLoading ? null : onPressed,
            child: Center(
              child: isLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tokens.primary,
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          topLabel,
                          style: tokens.tabularStyle(
                            fontSize: isSmall ? 12.5 : 14,
                            fontWeight: FontWeight.w800,
                            color: tokens.primary,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          bottomLabel,
                          style: tokens.tabularStyle(
                            fontSize: isSmall ? 9 : 10,
                            fontWeight: FontWeight.w600,
                            color: tokens.textSecondary.withValues(alpha: 0.72),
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
}
