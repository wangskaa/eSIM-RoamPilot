import 'package:flutter/material.dart';

import '../../theme/pilot_theme_tokens.dart';
import 'loading_spinner.dart';
import 'simple_dialog_container.dart';

class PremiumDialogs {
  static Future<bool?> showConfirmDialog({
    required BuildContext context,
    required String title,
    required String message,
    String? confirmLabel,
    String? cancelLabel,
    bool isDestructive = false,
  }) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final resolvedConfirm = confirmLabel ?? (isZh ? '确定' : 'Confirm');
    final resolvedCancel = cancelLabel ?? (isZh ? '取消' : 'Cancel');
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: isZh ? '关闭' : 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: title,
          secondaryActionLabel: resolvedCancel,
          onSecondaryAction: () => Navigator.pop(dialogCtx, false),
          primaryActionLabel: resolvedConfirm,
          isPrimaryDestructive: isDestructive,
          onPrimaryAction: () => Navigator.pop(dialogCtx, true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              message,
              style: TextStyle(
                fontSize: 14,
                color: tokens.textSecondary,
                height: 1.5,
              ),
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
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: isZh ? '加载中' : 'Loading',
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: isZh ? '正在处理' : 'Processing',
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LoadingSpinner(
                  size: 36,
                  strokeWidth: 2.8,
                  color: tokens.primary,
                ),
                const SizedBox(height: 18),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.textSecondary,
                    height: 1.45,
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
