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
    final isSmallScreen = MediaQuery.sizeOf(context).width < 600;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final useAnimate =
        PlatformX.isMobile && keyboardInset > 0 && !disableAnimations;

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
            color: tokens.cardShadow,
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
                              backgroundColor: isSecondaryDestructive
                                  ? tokens.danger.withValues(
                                      alpha: tokens.isDark ? 0.15 : 0.09,
                                    )
                                  : tokens.surfaceElevated,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius + 1,
                                ),
                                side: BorderSide(
                                  color: isSecondaryDestructive
                                      ? tokens.danger.withValues(alpha: 0.52)
                                      : tokens.border,
                                  width: isSecondaryDestructive ? 1.3 : 1.0,
                                ),
                              ),
                            ),
                            child: Text(
                              secondaryActionLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: isSecondaryDestructive
                                    ? FontWeight.w700
                                    : FontWeight.w600,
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
                                  ? tokens.dangerSolid
                                  : tokens.primarySolid,
                              foregroundColor: tokens.switchThumbOn,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius + 1,
                                ),
                              ),
                            ),
                            child: isLoading
                                ? LoadingSpinner(
                                    size: 19,
                                    strokeWidth: 2,
                                    color: tokens.switchThumbOn,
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
        duration: PilotThemeTokens.motionDuration(context, 150),
        curve: Curves.easeOut,
        child: dialogBody,
      );
    }
    return dialogBody;
  }
}

/// Disposes [controllers] only after [routeAnimation] finishes its reverse exit
/// transition ([AnimationStatus.dismissed]), creating zero `Timer`s (safe for
/// `testWidgets`) while preventing mid-transition `used after being disposed` errors.
void disposeControllersAfterModal(
  Animation<double>? routeAnimation,
  List<ChangeNotifier> controllers,
) {
  var disposed = false;
  void disposeAll() {
    if (disposed) return;
    disposed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in controllers) {
        c.dispose();
      }
    });
  }

  if (routeAnimation == null ||
      routeAnimation.status == AnimationStatus.dismissed) {
    disposeAll();
    return;
  }
  late final AnimationStatusListener listener;
  listener = (status) {
    if (status == AnimationStatus.dismissed) {
      routeAnimation.removeStatusListener(listener);
      disposeAll();
    }
  };
  routeAnimation.addStatusListener(listener);
}
