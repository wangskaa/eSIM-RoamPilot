import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../utils/platform_adapter.dart';
import 'loading_spinner.dart';

/// Unified Titanium Cockpit Modal Dialog Shell (`20dp` radius, `44% : 56%`
/// proportional dual-action footer, measured `64%` high-contrast backdrop).
class SimpleDialogContainer extends StatelessWidget {
  final String title;
  final Widget child;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final String? primaryActionLabel;
  final VoidCallback? onPrimaryAction;
  final bool isLoading;
  final bool isPrimaryDestructive;
  final bool isSecondaryDestructive;
  final Widget? headerAction;
  final double maxWidth;

  const SimpleDialogContainer({
    super.key,
    required this.title,
    required this.child,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.isLoading = false,
    this.isPrimaryDestructive = false,
    this.isSecondaryDestructive = false,
    this.headerAction,
    this.maxWidth = 412,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final mediaQuery = MediaQuery.of(context);
    final isSmallScreen = mediaQuery.size.width < 600;
    final keyboardInset = mediaQuery.viewInsets.bottom;
    final useAnimate =
        PlatformX.isMobile &&
        keyboardInset > 0 &&
        !mediaQuery.disableAnimations;

    const dialogRadius = 20.0;
    final hasBothActions =
        secondaryActionLabel != null && primaryActionLabel != null;

    final Widget contentColumn = Container(
      width: isSmallScreen ? double.infinity : maxWidth,
      constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 620),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(dialogRadius),
        border: Border.all(color: tokens.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: tokens.isDark ? 0.50 : 0.16),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              isSmallScreen ? 18 : 22,
              isSmallScreen ? 16 : 20,
              isSmallScreen ? 14 : 18,
              isSmallScreen ? 12 : 14,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                ?headerAction,
              ],
            ),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          Flexible(
            child: RepaintBoundary(
              child: Material(
                type: MaterialType.transparency,
                child: SingleChildScrollView(child: child),
              ),
            ),
          ),
          if (secondaryActionLabel != null || primaryActionLabel != null) ...[
            Divider(height: 1, color: tokens.borderSubtle),
            RepaintBoundary(
              child: Padding(
                padding: EdgeInsets.all(isSmallScreen ? 14 : 18),
                child: Row(
                  children: [
                    if (secondaryActionLabel != null)
                      Expanded(
                        flex: hasBothActions ? 44 : 1,
                        child: SizedBox(
                          height: 46,
                          child: TextButton(
                            onPressed: isLoading
                                ? null
                                : (onSecondaryAction ??
                                      () => Navigator.pop(context)),
                            style: TextButton.styleFrom(
                              backgroundColor: tokens.surfaceElevated,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius + 1,
                                ),
                                side: BorderSide(color: tokens.border),
                              ),
                            ),
                            child: Text(
                              secondaryActionLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: isSecondaryDestructive
                                    ? tokens.danger
                                    : tokens.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (hasBothActions) const SizedBox(width: 10),
                    if (primaryActionLabel != null)
                      Expanded(
                        flex: hasBothActions ? 56 : 1,
                        child: SizedBox(
                          height: 46,
                          child: FilledButton(
                            onPressed: isLoading ? null : onPrimaryAction,
                            style: FilledButton.styleFrom(
                              backgroundColor: isPrimaryDestructive
                                  ? tokens.danger
                                  : tokens.primarySolid,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius + 1,
                                ),
                              ),
                            ),
                            child: isLoading
                                ? const LoadingSpinner(
                                    size: 19,
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  )
                                : Text(
                                    primaryActionLabel!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
            ),
          ],
        ],
      ),
    );

    final Widget dialogBody = Center(
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isSmallScreen ? 18 : 24,
            vertical: isSmallScreen ? 16 : 24,
          ),
          child: contentColumn,
        ),
      ),
    );

    if (useAnimate) {
      return AnimatedPadding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: dialogBody,
      );
    }
    return dialogBody;
  }
}
