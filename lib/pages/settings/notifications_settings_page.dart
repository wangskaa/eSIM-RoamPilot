import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/styled_header_scaffold.dart';

class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  State<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        return StyledHeaderScaffold(
          title: l10n.notificationProcessing,
          subtitle: l10n.manageAutoNotification,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final columns = (constraints.maxWidth / 430).floor().clamp(1, 10);
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSectionHeader(context, l10n.automaticProcessing),
                    const SizedBox(height: 8),
                    _buildGrid(context, columns),
                    const SizedBox(height: 18),
                    _buildInfoBox(context, l10n.notificationProcessingHelp),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildGrid(BuildContext context, int columns) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final developerModeEnabled = settings.developerModeEnabled;

    final cards = [
      _buildTimingCard(
        context,
        icon: Icons.schedule_send_rounded,
        accent: tokens.primary,
        title: l10n.notificationProcessingTimings,
        description: l10n.notificationProcessingTimingsHelp,
        rows: [
          _TimingToggleRow(
            title: l10n.initialLoad,
            subtitle: l10n.processNotificationsOnInitialLoad,
            value: settings.notifProcessInitialLoad,
            onChanged: settings.setNotifProcessInitialLoad,
          ),
          _TimingToggleRow(
            title: l10n.afterSwitchingProfile,
            subtitle: l10n.processNotificationsAfterSwitchingProfile,
            value: settings.notifProcessAfterSwitch,
            onChanged: settings.setNotifProcessAfterSwitch,
          ),
          _TimingToggleRow(
            title: l10n.afterProfileDeletion,
            subtitle: l10n.processNotificationsAfterProfileDeletion,
            value: settings.notifProcessAfterDeletion,
            onChanged: settings.setNotifProcessAfterDeletion,
            disableRequiresDeveloperMode: true,
            developerModeEnabled: developerModeEnabled,
          ),
          _TimingToggleRow(
            title: l10n.beforeProfileDownload,
            subtitle: l10n.processNotificationsBeforeProfileDownload,
            value: settings.notifProcessBeforeDownload,
            onChanged: settings.setNotifProcessBeforeDownload,
            disableRequiresDeveloperMode: true,
            developerModeEnabled: developerModeEnabled,
          ),
          _TimingToggleRow(
            title: l10n.afterProfileInstalled,
            subtitle: l10n.processNotificationsAfterProfileInstalled,
            value: settings.notifProcessAfterInstall,
            onChanged: settings.setNotifProcessAfterInstall,
            disableRequiresDeveloperMode: true,
            developerModeEnabled: developerModeEnabled,
          ),
        ],
      ),
      _buildProcessCard(
        context,
        icon: Icons.check_circle_outline_rounded,
        accent: tokens.success,
        title: l10n.enabling,
        description: l10n.afterEnablingProfile,
        sendValue: settings.notifAutoSendEnable,
        removeValue: settings.notifAutoRemoveEnable,
        deleteWithoutSendingValue: settings.notifDeleteWithoutSendingEnable,
        onSendChanged: settings.setNotifAutoSendEnable,
        onRemoveChanged: settings.setNotifAutoRemoveEnable,
        onDeleteWithoutSendingChanged:
            settings.setNotifDeleteWithoutSendingEnable,
      ),
      _buildProcessCard(
        context,
        icon: Icons.pause_circle_outline_rounded,
        accent: tokens.secondary,
        title: l10n.disabling,
        description: l10n.afterDisablingProfile,
        sendValue: settings.notifAutoSendDisable,
        removeValue: settings.notifAutoRemoveDisable,
        deleteWithoutSendingValue: settings.notifDeleteWithoutSendingDisable,
        onSendChanged: settings.setNotifAutoSendDisable,
        onRemoveChanged: settings.setNotifAutoRemoveDisable,
        onDeleteWithoutSendingChanged:
            settings.setNotifDeleteWithoutSendingDisable,
      ),
      _buildProcessCard(
        context,
        icon: Icons.download_done_rounded,
        accent: tokens.primary,
        title: l10n.installation,
        description: l10n.afterProfileDownload,
        sendValue: settings.notifAutoSendInstall,
        removeValue: settings.notifAutoRemoveInstall,
        deleteWithoutSendingValue: null,
        onSendChanged: settings.setNotifAutoSendInstall,
        onRemoveChanged: settings.setNotifAutoRemoveInstall,
        onDeleteWithoutSendingChanged: null,
      ),
      _buildProcessCard(
        context,
        icon: Icons.delete_sweep_outlined,
        accent: tokens.warning,
        title: l10n.deletion,
        description: l10n.afterProfileDeletion,
        sendValue: settings.notifAutoSendDelete,
        removeValue: settings.notifAutoRemoveDelete,
        deleteWithoutSendingValue: null,
        onSendChanged: settings.setNotifAutoSendDelete,
        onRemoveChanged: settings.setNotifAutoRemoveDelete,
        onDeleteWithoutSendingChanged: null,
      ),
    ];

    return MasonryGridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: columns,
      mainAxisSpacing: 16,
      crossAxisSpacing: 16,
      itemCount: cards.length,
      itemBuilder: (context, index) => cards[index],
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    final tokens = PilotThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: tokens.textSecondary,
          letterSpacing: 1.0,
        ),
      ),
    );
  }

  Widget _buildTimingCard(
    BuildContext context, {
    required IconData icon,
    required Color accent,
    required String title,
    required String description,
    required List<_TimingToggleRow> rows,
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(
                children: [
                  PilotIconBox(
                    icon: icon,
                    tone: accent,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.borderSubtle),
            for (int i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(height: 1, indent: 16, color: tokens.borderSubtle),
              _buildSwitchRow(
                context,
                title: rows[i].title,
                subtitle: rows[i].effectiveSubtitle(context),
                value: rows[i].value,
                isDisabled:
                    rows[i].disableRequiresDeveloperMode &&
                    !rows[i].developerModeEnabled,
                onChanged: (value) {
                  setState(() {});
                  unawaited(rows[i].onChanged(value));
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProcessCard(
    BuildContext context, {
    required IconData icon,
    required Color accent,
    required String title,
    required String description,
    required bool sendValue,
    required bool removeValue,
    required bool? deleteWithoutSendingValue,
    required Function(bool) onSendChanged,
    required Function(bool) onRemoveChanged,
    required Function(bool)? onDeleteWithoutSendingChanged,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isDangerMode = deleteWithoutSendingValue == true;

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: isDangerMode
              ? tokens.danger.withValues(alpha: 0.45)
              : tokens.border,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
              child: Row(
                children: [
                  PilotIconBox(
                    icon: icon,
                    tone: isDangerMode ? tokens.danger : accent,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.borderSubtle),
            if (!isDangerMode) ...[
              _buildSwitchRow(
                context,
                title: l10n.autoSend,
                subtitle: l10n.sendToServerAutomatically,
                value: sendValue,
                onChanged: (value) {
                  setState(() {});
                  onSendChanged(value);
                },
              ),
              if (sendValue) ...[
                Divider(height: 1, indent: 16, color: tokens.borderSubtle),
                _buildSwitchRow(
                  context,
                  title: l10n.autoRemove,
                  subtitle: l10n.removeFromCardAfterSending,
                  value: removeValue,
                  onChanged: (value) {
                    setState(() {});
                    onRemoveChanged(value);
                  },
                ),
              ],
            ],
            if (deleteWithoutSendingValue != null &&
                onDeleteWithoutSendingChanged != null) ...[
              if (!isDangerMode)
                Divider(height: 1, indent: 16, color: tokens.borderSubtle),
              _buildSwitchRow(
                context,
                title: l10n.removeWithoutSending,
                subtitle: l10n.removeWithoutSendingCaution,
                value: deleteWithoutSendingValue,
                onChanged: (value) {
                  setState(() {});
                  onDeleteWithoutSendingChanged(value);
                },
                isDanger: true,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchRow(
    BuildContext context, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool isDisabled = false,
    bool isDanger = false,
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: isDisabled ? null : () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Opacity(
            opacity: isDisabled ? 0.52 : 1.0,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isDanger ? tokens.danger : tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                PilotSwitch(
                  value: value,
                  isLocked: isDisabled,
                  activeColor: isDanger ? tokens.danger : null,
                  onChanged: isDisabled ? null : onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfoBox(BuildContext context, String text) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PilotIconBox(
            icon: Icons.info_outline_rounded,
            tone: tokens.primary,
            size: 34,
            iconSize: 17,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textSecondary,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimingToggleRow {
  final String title;
  final String subtitle;
  final bool value;
  final Future<void> Function(bool) onChanged;
  final bool disableRequiresDeveloperMode;
  final bool developerModeEnabled;

  const _TimingToggleRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.disableRequiresDeveloperMode = false,
    this.developerModeEnabled = true,
  });

  String effectiveSubtitle(BuildContext context) {
    if (!disableRequiresDeveloperMode || developerModeEnabled) {
      return subtitle;
    }

    return '$subtitle ${AppLocalizations.of(context)!.developerModeRequiredToDisableTiming}';
  }
}
