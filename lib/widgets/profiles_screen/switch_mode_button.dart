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
    final isSmall = MediaQuery.of(context).size.width < 350;
    final radius = tokens.smallRadius;

    return Tooltip(
      message: '$topLabel ⇄ $bottomLabel',
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 46, minHeight: 44),
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(radius),
              onTap: isLoading ? null : onPressed,
              child: Ink(
                height: isSmall ? 36 : 38,
                padding: EdgeInsets.symmetric(horizontal: isSmall ? 8 : 10),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: tokens.border),
                ),
                child: Center(
                  child: isLoading
                      ? SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: tokens.primary,
                          ),
                        )
                      : Text(
                          topLabel,
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: onPressed == null
                                ? tokens.textDisabled
                                : tokens.textSecondary,
                            letterSpacing: 0.3,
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
