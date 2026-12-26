import 'package:flutter/material.dart';

import '../../adapter/omapi/omapi_safety.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/apdu_exception.dart';
import '../../utils/error_codes.dart';

/// Base Titanium Cockpit state panel for empty, disconnected, or error views.
class ColumnStateMessage extends StatelessWidget {
  final Widget icon;
  final String title;
  final String? subtitle;
  final List<Widget>? actions;
  final Color? iconContainerColor;

  const ColumnStateMessage({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actions,
    this.iconContainerColor,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 92;

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 24, 24, bottomPad),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: iconContainerColor ?? tokens.surfaceElevated,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: icon,
                ),
                const SizedBox(height: 18),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    subtitle!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: tokens.textSecondary,
                      height: 1.48,
                    ),
                  ),
                ],
                if (actions != null && actions!.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: actions!,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

bool _needsReplug(Object error) {
  if (error is ConditionOfUseNotSatisfiedException) return true;
  if (error is AppException &&
      error.code == AppErrorCode.ERROR_CONDITION_OF_USE_NOT_SATISFIED) {
    return true;
  }
  final text = error.toString();
  return text.contains('SW=6985') ||
      text.contains('SW=6999') ||
      text.contains('temporarily unavailable');
}

class ErrorState extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  final VoidCallback? onResetOmapiSafetyGuard;

  const ErrorState({
    super.key,
    required this.error,
    required this.onRetry,
    this.onResetOmapiSafetyGuard,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isOmapiCorrupted = isOmapiSessionCorruptedError(error);

    String title;
    String? subtitle;
    IconData icon;
    Color iconColor;

    if (isOmapiCorrupted) {
      title = 'OMAPI 安全保护锁已触发';
      subtitle =
          '上次应用非正常退出（如覆盖安装更新或系统后台回收）触发了内置卡槽通道保护锁。'
          '如果你确认并非在切卡途中闪退，可点击下方按钮手动重置安全锁并重新读取，无需重启手机；'
          '若确为切卡途中异常，建议先重启手机。\n\n$error';
      icon = Icons.shield_outlined;
      iconColor = tokens.warning;
    } else if (_needsReplug(error)) {
      title = l10n.cardNeedsReplugTitle;
      subtitle = l10n.cardNeedsReplugMessage;
      icon = Icons.sim_card_download_rounded;
      iconColor = tokens.warning;
    } else if (error is AppException) {
      final appError = error as AppException;
      switch (appError.code) {
        case AppErrorCode.ERROR_CARD_NOT_PRESENT:
          title = l10n.noCardDetected;
          subtitle = l10n.noCardDetectedSubtitle;
          icon = Icons.sim_card_alert_outlined;
          iconColor = tokens.textSecondary;
          break;
        case AppErrorCode.ERROR_BLUETOOTH_TIMEOUT:
          title = l10n.bluetoothConnectionFailed;
          subtitle = l10n.errorBluetoothTimeout;
          icon = Icons.bluetooth_disabled_rounded;
          iconColor = tokens.danger;
          break;
        case AppErrorCode.ERROR_OMAPI_SECURITYEXCEPTION:
        case AppErrorCode.ERROR_OMAPI_PERMISSION_DENIED:
          title = l10n.accessDenied;
          subtitle = l10n.errorOmapiSecurity;
          icon = Icons.lock_person_outlined;
          iconColor = tokens.warning;
          break;
        case AppErrorCode.ERROR_APPLICATION_NOT_FOUND:
          title = l10n.cardUnsupported;
          subtitle = l10n.errorApplicationNotFound;
          icon = Icons.sd_card_alert_rounded;
          iconColor = tokens.danger;
          break;
        case AppErrorCode.ERROR_CONDITION_OF_USE_NOT_SATISFIED:
          title = l10n.cardRefreshingTitle;
          subtitle = l10n.cardStuckRefreshingMessage;
          icon = Icons.sync_problem_rounded;
          iconColor = tokens.warning;
          break;
        default:
          title = l10n.failed;
          subtitle = appError.message ?? error.toString();
          icon = Icons.error_outline_rounded;
          iconColor = tokens.danger;
      }
    } else {
      title = l10n.failed;
      subtitle = error.toString();
      icon = Icons.error_outline_rounded;
      iconColor = tokens.danger;
    }

    return ColumnStateMessage(
      icon: Icon(icon, size: 44, color: iconColor),
      iconContainerColor: iconColor.withValues(alpha: 0.12),
      title: title,
      subtitle: subtitle,
      actions: [
        if (isOmapiCorrupted && onResetOmapiSafetyGuard != null)
          FilledButton.icon(
            onPressed: onResetOmapiSafetyGuard,
            icon: const Icon(Icons.lock_open_rounded, size: 18),
            label: const Text('重置安全锁并重试'),
          ),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.retry),
        ),
      ],
    );
  }
}
