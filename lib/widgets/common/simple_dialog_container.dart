import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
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
    final screenSize = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final isSmallScreen = screenSize.width < 600;
    final isKeyboardOpen = keyboardInset > 48;

    final topSafe = viewPadding.top;
    final bottomSafeOrIme = math.max(keyboardInset, viewPadding.bottom);
    final outerVerticalPad =
        isKeyboardOpen ? 8.0 : (isSmallScreen ? 16.0 : 24.0);
    final availableMaxHeight = math.max(
      180.0,
      math.min(
        620.0,
        screenSize.height - topSafe - bottomSafeOrIme - outerVerticalPad * 2,
      ),
    );

    const dialogRadius = 20.0;
    final hasBothActions =
        secondaryActionLabel != null && primaryActionLabel != null;

    // Keep an invariant widget tree hierarchy regardless of whether the soft
    // keyboard is closed (`keyboardInset == 0`) or animating open (`> 0`).
    // Conditionally wrapping/unwrapping a parent widget on `keyboardInset > 0`
    // would unmount EditableText mid-focus and abruptly cancel the Android IME!
    return Padding(
      padding: EdgeInsets.only(
        top: topSafe,
        bottom: bottomSafeOrIme,
      ),
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isSmallScreen ? 18 : 24,
              vertical: outerVerticalPad,
            ),
            child: Container(
              width: isSmallScreen ? double.infinity : maxWidth,
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: availableMaxHeight,
              ),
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
                      isKeyboardOpen ? 12 : (isSmallScreen ? 16 : 20),
                      isSmallScreen ? 14 : 18,
                      isKeyboardOpen ? 9 : (isSmallScreen ? 12 : 14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: isKeyboardOpen ? 16 : 17,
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
                        child: SingleChildScrollView(
                          padding: EdgeInsets.only(
                            bottom: isKeyboardOpen ? 16 : 0,
                          ),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.manual,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                  if (secondaryActionLabel != null ||
                      primaryActionLabel != null) ...[
                    Divider(height: 1, color: tokens.borderSubtle),
                    RepaintBoundary(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isSmallScreen ? 14 : 18,
                          vertical: isKeyboardOpen
                              ? 10
                              : (isSmallScreen ? 14 : 18),
                        ),
                        child: Row(
                          children: [
                            if (secondaryActionLabel != null)
                              Expanded(
                                flex: hasBothActions ? 44 : 1,
                                child: SizedBox(
                                  height: isKeyboardOpen ? 42 : 46,
                                  child: TextButton(
                                    onPressed: isLoading
                                        ? null
                                        : (onSecondaryAction ??
                                              () => Navigator.pop(context)),
                                    style: TextButton.styleFrom(
                                      backgroundColor: isSecondaryDestructive
                                          ? tokens.danger.withValues(
                                              alpha: tokens.isDark
                                                  ? 0.15
                                                  : 0.09,
                                            )
                                          : tokens.surfaceElevated,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          tokens.smallRadius + 1,
                                        ),
                                        side: BorderSide(
                                          color: isSecondaryDestructive
                                              ? tokens.danger.withValues(
                                                  alpha: 0.52,
                                                )
                                              : tokens.border,
                                          width: isSecondaryDestructive
                                              ? 1.3
                                              : 1.0,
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
                                  height: isKeyboardOpen ? 42 : 46,
                                  child: FilledButton(
                                    onPressed:
                                        isLoading ? null : onPrimaryAction,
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
            ),
          ),
        ),
      ),
    );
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
