import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'loading_spinner.dart';
import 'simple_dialog_container.dart';

class PremiumDialogs {
  static Future<bool?> showConfirmDialog({
    required BuildContext context,
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
    String cancelLabel = 'Cancel',
    bool isDestructive = false,
  }) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.58),
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (context, anim1, anim2) {
        final tokens = PilotThemeTokens.of(context);
        return SimpleDialogContainer(
          title: title,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 15.5,
                    color: tokens.textSecondary,
                    height: 1.52,
                  ),
                ),
                const SizedBox(height: 28),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          style: TextButton.styleFrom(
                            backgroundColor: tokens.surfaceElevated,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(tokens.smallRadius),
                              side: BorderSide(color: tokens.border),
                            ),
                          ),
                          child: Text(
                            cancelLabel,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 48,
                        child: FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          style: FilledButton.styleFrom(
                            backgroundColor: isDestructive
                                ? tokens.danger
                                : tokens.primary,
                            foregroundColor: isDestructive
                                ? Colors.white
                                : tokens.onPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(tokens.smallRadius),
                            ),
                          ),
                          child: Text(
                            confirmLabel,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static void showLoadingDialog({
    required BuildContext context,
    required String message,
  }) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'Loading',
      barrierColor: Colors.black.withValues(alpha: 0.58),
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (context, anim1, anim2) {
        final tokens = PilotThemeTokens.of(context);
        return SimpleDialogContainer(
          title: 'Processing',
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 40,
                  height: 40,
                  child: LoadingSpinner(strokeWidth: 3),
                ),
                const SizedBox(height: 20),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
