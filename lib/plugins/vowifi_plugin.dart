import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/euicc_profile.dart';
import '../pages/vowifi_sms_page.dart';
import '../services/vowifi_sms_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/profiles_screen/action_button.dart';
import '../settings/app_settings.dart';
import '../utils/vowifi_reader_support.dart';
import 'plugin_base.dart';

class VowifiPlugin extends ProfilePlugin {
  @override
  String get id => 'vowifi';

  @override
  String get name => 'VoWiFi';

  @override
  bool isMatch(EuiccProfile profile) => false;

  @override
  List<PluginSettingsToggle> settingsToggles(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    return [
      PluginSettingsToggle(
        icon: Icons.wifi_calling_3_outlined,
        color: tokens.primary,
        title: l10n.vowifi,
        subtitle: l10n.vowifiSubtitle,
        value: AppSettings().vowifiEnabled,
        onChanged: _setEnabled,
      ),
    ];
  }

  Future<void> _setEnabled(BuildContext context, bool enabled) async {
    final settings = AppSettings();
    if (!enabled) {
      await settings.setVowifiEnabled(false);
      await VowifiSmsService().disableAndDisconnect();
      return;
    }

    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final tokens = PilotThemeTokens.of(dialogContext);
        return SimpleDialogContainer(
          title: l10n.vowifiDisclaimerTitle,
          secondaryActionLabel: l10n.cancel,
          onSecondaryAction: () => Navigator.pop(dialogContext, false),
          primaryActionLabel: l10n.enable,
          onPrimaryAction: () => Navigator.pop(dialogContext, true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              l10n.vowifiDisclaimerBody,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: tokens.textSecondary,
              ),
            ),
          ),
        );
      },
    );

    if (confirmed == true) {
      await settings.setVowifiEnabled(true, disclaimerAccepted: true);
    }
  }

  @override
  List<Widget> buildReaderActions(
    BuildContext context,
    ReaderActionContext actionContext,
  ) {
    final settings = AppSettings();
    if (!settings.vowifiEnabled) return [];
    final reader = actionContext.reader;
    final supportedReader = supportsVowifiReader(
      reader,
      adapter: actionContext.adapter,
    );
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return <Widget>[
      ActionButton(
        icon: Icons.wifi_calling_3_rounded,
        onPressed: !supportedReader
            ? null
            : () => _loadCurrentSimToVowifi(context, actionContext),
        label: isZh ? '载入当前 SIM 至 VoWiFi' : 'Load current SIM to VoWiFi',
      ),
    ];
  }

  @override
  AppTabSpec get appTab => const AppTabSpec(
    id: 'vowifi',
    label: 'VoWiFi',
    icon: Icons.wifi_calling_3_outlined,
    activeIcon: Icons.wifi_calling_3_rounded,
    builder: _buildPage,
  );

  static Widget _buildPage(BuildContext context) {
    return const VowifiSmsPage();
  }

  Future<void> _loadCurrentSimToVowifi(
    BuildContext context,
    ReaderActionContext actionContext,
  ) async {
    final reader = actionContext.reader;
    if (reader == null) {
      return;
    }
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final activeProfile = actionContext.profiles
        ?.where((profile) => profile.enabled)
        .firstOrNull;
    final logs = ValueNotifier<List<String>>(<String>[]);
    final done = ValueNotifier<bool>(false);
    final title = ValueNotifier<String>(
      isZh ? '正在载入当前 SIM 至 VoWiFi' : 'Loading current SIM to VoWiFi',
    );
    final scrollController = ScrollController();
    var dialogClosed = false;

    void appendLog(String line) {
      if (dialogClosed) return;
      logs.value = <String>[...logs.value, line];
    }

    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    void scrollToBottom() {
      if (dialogClosed || !scrollController.hasClients) {
        return;
      }
      if (reduceMotion) {
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
      } else {
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
    }

    void onLogsChanged() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scrollToBottom();
      });
    }

    logs.addListener(onLogsChanged);

    unawaited(
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierLabel: isZh ? '关闭' : 'Close',
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogContext, anim1, anim2) {
          final isQitta = AppSettings().variant == 'qitta';
          final tokens = PilotThemeTokens.of(dialogContext);
          return ValueListenableBuilder<bool>(
            valueListenable: done,
            builder: (context, isDone, _) => ValueListenableBuilder<String>(
              valueListenable: title,
              builder: (context, titleVal, _) => SimpleDialogContainer(
                title: titleVal,
                maxWidth: isQitta ? 640 : 412,
                primaryActionLabel: isZh ? '关闭' : 'Close',
                onPrimaryAction: isDone
                    ? () => Navigator.of(dialogContext).pop()
                    : null,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: ValueListenableBuilder<List<String>>(
                    valueListenable: logs,
                    builder: (context, value, _) {
                      final startingText = isZh ? '正在启动…' : 'Starting...';
                      if (isQitta) {
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: tokens.cockpitSurface,
                            borderRadius: BorderRadius.circular(
                              tokens.mediumRadius,
                            ),
                            border: Border.all(color: tokens.border),
                          ),
                          child: SingleChildScrollView(
                            controller: scrollController,
                            child: SelectableText(
                              value.isEmpty ? startingText : value.join('\n'),
                              style: tokens.monoStyle(
                                fontSize: 11.5,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        );
                      }
                      final lastLine = value.isEmpty
                          ? startingText
                          : value.last;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!isDone) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                minHeight: 5,
                                backgroundColor: tokens.borderSubtle,
                                color: tokens.primary,
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                          Text(
                            lastLine,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ).whenComplete(() {
        dialogClosed = true;
        logs.removeListener(onLogsChanged);
        scrollController.dispose();
        logs.dispose();
        done.dispose();
        title.dispose();
      }),
    );

    try {
      appendLog(
        isZh ? '已选读卡器：${reader.name}' : 'Selected reader: ${reader.name}',
      );
      await VowifiSmsService().connectCurrentCard(
        adapter: actionContext.adapter,
        reader: reader,
        activeProfile: activeProfile,
        onLog: appendLog,
      );
      if (!dialogClosed) {
        title.value = isZh ? 'VoWiFi 载入完成' : 'VoWiFi load complete';
        appendLog(isZh ? '会话已成功创建。' : 'Session created successfully.');
        done.value = true;
      }
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '已将 ${reader.name} 的当前 SIM 载入 VoWiFi。'
                : 'Loaded current SIM from ${reader.name} into VoWiFi.',
          ),
        ),
      );
    } catch (error) {
      if (!dialogClosed) {
        title.value = isZh ? 'VoWiFi 载入失败' : 'VoWiFi load failed';
        appendLog('${isZh ? '错误' : 'ERROR'}: $error');
        done.value = true;
      }
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: PilotThemeTokens.of(context).dangerSolid,
          content: Text(
            isZh
                ? 'VoWiFi 载入失败：$error'
                : 'VoWiFi load failed: $error',
          ),
        ),
      );
    }
  }
}
