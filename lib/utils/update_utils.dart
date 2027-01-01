import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/update_notifier.dart';
import '../services/update_service.dart';
import '../l10n/app_localizations.dart';
import '../config.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import 'platform_adapter.dart';

const MethodChannel _installerChannel = MethodChannel(
  'ee.nekoko.shizuku_installer',
);

Future<void> showUpdateDialog(BuildContext context, UpdateInfo update) async {
  final l10n = AppLocalizations.of(context)!;
  final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  var downloading = false;

  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: isZh ? '关闭' : 'Dismiss',
    barrierColor: PilotThemeTokens.of(context).scrim,
    transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
    pageBuilder: (dialogContext, anim1, anim2) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        final tokens = PilotThemeTokens.of(dialogContext);
        return SimpleDialogContainer(
          title: l10n.updateAvailable,
          headerAction: PilotIconBox(
            icon: Icons.system_update_rounded,
            tone: tokens.primary,
            size: 32,
            iconSize: 16,
          ),
          isLoading: downloading,
          secondaryActionLabel: l10n.later,
          onSecondaryAction: downloading
              ? null
              : () {
                  unawaited(UpdateNotifier.markDismissed(update));
                  Navigator.pop(dialogContext);
                },
          primaryActionLabel: l10n.updateAction,
          onPrimaryAction: () async {
            final downloadUrl = update.downloadUrl;
            final expectedSha256 = update.sha256;
            if (PlatformX.isAndroid) {
              if (expectedSha256 == null ||
                  !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(expectedSha256) ||
                  downloadUrl == null ||
                  downloadUrl.isEmpty ||
                  !UpdateService.isTrustedUpdateUrl(
                    downloadUrl,
                    forAndroidApk: true,
                  )) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(
                    backgroundColor: tokens.dangerSolid,
                    content: Text(
                      isZh
                          ? '更新源缺少有效的 SHA-256 校验摘要或下载地址不受信任，已拒绝安装'
                          : 'Update rejected: missing valid SHA-256 digest or untrusted download URL.',
                      style: TextStyle(color: tokens.onPrimary),
                    ),
                  ),
                );
                return;
              }
              setDialogState(() => downloading = true);
              try {
                final args = <String, Object?>{
                  'downloadUrl': downloadUrl,
                  'sha256': expectedSha256.toLowerCase(),
                  'feedUrl': update.sourceFeedUrl ?? UpdateService.configUrl,
                  if (update.fallbackDownloadUrl != null &&
                      update.fallbackDownloadUrl!.isNotEmpty) ...{
                    'fallbackDownloadUrl': update.fallbackDownloadUrl,
                    'fallbackFeedUrl':
                        update.fallbackFeedUrl ??
                        UpdateService.fallbackGithubFeedUrl,
                  },
                };
                final outcome = await _installerChannel.invokeMethod<String>(
                  'installAppUpdate',
                  args,
                );
                if (!dialogContext.mounted) return;
                if (outcome == 'settings_opened') {
                  setDialogState(() => downloading = false);
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(
                      backgroundColor: tokens.warningSolid,
                      content: Text(
                        isZh
                            ? '请先开启「允许安装未知应用」权限后再次点击更新'
                            : 'Please grant "Install unknown apps" permission first, then tap Update again.',
                        style: TextStyle(color: tokens.onPrimary),
                      ),
                    ),
                  );
                  return;
                }
                Navigator.pop(dialogContext);
                return;
              } on PlatformException catch (e) {
                if (!dialogContext.mounted) return;
                setDialogState(() => downloading = false);
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  SnackBar(
                    backgroundColor: tokens.dangerSolid,
                    content: Text(
                      isZh
                          ? '更新包校验或下载失败（${e.code}），已拒绝安装未通过校验的安装包'
                          : 'Update package verification or download failed (${e.code}).',
                      style: TextStyle(color: tokens.onPrimary),
                    ),
                  ),
                );
                return;
              }
            }

            final candidate = update.downloadUrl ?? update.url;
            final targetUrl = UpdateService.isTrustedUpdateUrl(candidate)
                ? candidate
                : (UpdateService.isTrustedUpdateUrl(update.url)
                      ? update.url
                      : '');
            final uri = Uri.tryParse(targetUrl);
            if (uri != null && UpdateService.isTrustedUpdateUrl(targetUrl)) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
            if (dialogContext.mounted) Navigator.pop(dialogContext);
          },
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.updateAvailableSubtitle(
                    AppConfig.appName,
                    update.version,
                    update.build.toString(),
                  ),
                  style: TextStyle(
                    fontSize: 13.5,
                    color: tokens.textSecondary,
                    height: 1.5,
                  ),
                ),
                if (update.changelog != null &&
                    update.changelog!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    l10n.changelog,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.mediumRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Text(
                      update.changelog!,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                        height: 1.48,
                      ),
                    ),
                  ),
                ],
                if (update.sha256 != null && update.sha256!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: SelectableText(
                      'SHA-256: ${update.sha256}',
                      style: tokens.monoStyle(
                        fontSize: 11,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}
