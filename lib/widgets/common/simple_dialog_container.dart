import 'package:flutter/material.dart';

import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../utils/platform_adapter.dart';
import '../glass/glass_surface.dart';
import 'loading_spinner.dart';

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

    final isGlass = AppSettings().enableGlassUi || tokens.isGlass;
    final dialogRadius = tokens.cardRadius;

    final Widget contentColumn = Container(
      width: isSmallScreen ? double.infinity : 420,
      constraints: const BoxConstraints(maxHeight: 620),
      decoration: BoxDecoration(
        color: isGlass ? Colors.transparent : tokens.surface,
        borderRadius: BorderRadius.circular(dialogRadius),
        border: isGlass ? null : Border.all(color: tokens.border),
        boxShadow: isGlass
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: tokens.isDark ? 0.42 : 0.14),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              isSmallScreen ? 18 : 24,
              isSmallScreen ? 16 : 22,
              isSmallScreen ? 18 : 24,
              isSmallScreen ? 12 : 16,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: isSmallScreen ? 17.5 : 19.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                ?headerAction,
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          Flexible(
            child: RepaintBoundary(
              child: SingleChildScrollView(child: child),
            ),
          ),
          if (secondaryActionLabel != null || primaryActionLabel != null) ...[
            Divider(height: 1, color: tokens.border),
            RepaintBoundary(
              child: Padding(
                padding: EdgeInsets.all(isSmallScreen ? 16 : 20),
                child: Row(
                  children: [
                    if (secondaryActionLabel != null)
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: TextButton(
                            onPressed: isLoading
                                ? null
                                : (onSecondaryAction ??
                                      () => Navigator.pop(context)),
                            style: TextButton.styleFrom(
                              backgroundColor: tokens.surfaceElevated,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                                side: BorderSide(color: tokens.border),
                              ),
                            ),
                            child: Text(
                              secondaryActionLabel!,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: isSecondaryDestructive
                                    ? tokens.danger
                                    : tokens.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (secondaryActionLabel != null &&
                        primaryActionLabel != null)
                      const SizedBox(width: 10),
                    if (primaryActionLabel != null)
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: FilledButton(
                            onPressed: isLoading ? null : onPrimaryAction,
                            style: FilledButton.styleFrom(
                              backgroundColor: isPrimaryDestructive
                                  ? tokens.danger
                                  : tokens.primary,
                              foregroundColor: isPrimaryDestructive
                                  ? Colors.white
                                  : tokens.onPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                              ),
                            ),
                            child: isLoading
                                ? LoadingSpinner(
                                    size: 20,
                                    strokeWidth: 2,
                                    color: isPrimaryDestructive
                                        ? Colors.white
                                        : tokens.onPrimary,
                                  )
                                : Text(
                                    primaryActionLabel!,
                                    style: const TextStyle(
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
          padding: EdgeInsets.all(isSmallScreen ? 12 : 24),
          child: isGlass
              ? GlassSurface(radius: dialogRadius, child: contentColumn)
              : contentColumn,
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
