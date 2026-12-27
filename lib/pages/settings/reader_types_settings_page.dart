import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../config.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../utils/platform_adapter.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/common/reader_api_icon.dart';
import '../../widgets/common/simple_dialog_container.dart';
import '../../widgets/settings/shizuku_status_tile.dart';
import '../../widgets/styled_header_scaffold.dart';
import 'remote_settings_page.dart';

class ReaderTypesSettingsPage extends StatelessWidget {
  const ReaderTypesSettingsPage({super.key});

  Future<void> _toggleSeHalBorrowSlot(
    BuildContext context, {
    required int slot,
    required bool value,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    if (value) {
      final tokens = PilotThemeTokens.of(context);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => SimpleDialogContainer(
          title: l10n.seHalBorrowTitle,
          secondaryActionLabel: l10n.cancel,
          onSecondaryAction: () => Navigator.pop(dialogCtx, false),
          primaryActionLabel: l10n.seHalBorrowConfirm,
          onPrimaryAction: () => Navigator.pop(dialogCtx, true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              l10n.seHalBorrowWarning(slot),
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ),
      );
      if (confirmed != true) return;
    }
    await AppSettings().setHalUseBorrowed(slot, value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final tokens = PilotThemeTokens.of(context);
        final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

        return StyledHeaderScaffold(
          title: l10n.readerTypes,
          subtitle: l10n.enabledReaderTypesSubtitle,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              final int colCount = (width / 450).floor().clamp(1, 10);

              final List<Widget> sections = [
                if (PlatformX.isAndroid) const ShizukuStatusTile(),
                _buildSection(
                  context,
                  title: l10n.enabledReaderTypes,
                  children: [
                    if (!PlatformX.isWeb) _buildCcidConnectorSwitcher(context),
                    if (!PlatformX.isLinux) _buildBleConnectorSwitcher(context),
                    _buildRemoteConnectorSwitcher(context),
                    if (PlatformX.isAndroid) ...[
                      _buildQrtrConnectorSwitcher(context),
                      _buildSeHalConnectorSwitcher(context),
                      if (AppSettings().enableSeHalConnector)
                        Material(
                          type: MaterialType.transparency,
                          child: Theme(
                            data: Theme.of(
                              context,
                            ).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 2,
                              ),
                              leading: PilotIconBox(
                                icon: Icons.tune_rounded,
                                tone: tokens.warning,
                                size: 36,
                                iconSize: 18,
                              ),
                              iconColor: tokens.textSecondary,
                              collapsedIconColor: tokens.textSecondary,
                              title: Text(
                                l10n.seHalAdvancedSettings,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              children: [
                                for (final slot in [1, 2]) ...[
                                  Divider(
                                    height: 1,
                                    indent: 66,
                                    color: tokens.borderSubtle,
                                  ),
                                  _buildSeHalBorrowRow(context, slot),
                                ],
                              ],
                            ),
                          ),
                        ),
                      _buildOmapiConnectorSwitcher(context),
                      if (kIsPrivileged) _buildTmapiConnectorSwitcher(context),
                    ],
                  ],
                ),
                if (AppSettings().enableRemoteConnector)
                  _buildSection(
                    context,
                    title: l10n.remoteReaderSettings,
                    subtitle: l10n.remoteReaderSettingsSubtitle,
                    children: [_buildRemoteSettingsLink(context)],
                  ),
              ];

              return MasonryGridView.count(
                padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
                crossAxisCount: colCount,
                mainAxisSpacing: 20,
                crossAxisSpacing: 20,
                itemCount: sections.length,
                itemBuilder: (context, index) => sections[index],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSeHalBorrowRow(BuildContext context, int slot) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final current = AppSettings().halUseBorrowed(slot);

    return InkWell(
      onTap: () => _toggleSeHalBorrowSlot(
        context,
        slot: slot,
        value: !current,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(66, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.seHalBorrowSlot(slot),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    l10n.seHalBorrowHint,
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            PilotSwitch(
              value: current,
              onChanged: (val) =>
                  _toggleSeHalBorrowSlot(context, slot: slot, value: val),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(
    BuildContext context, {
    required String title,
    String? subtitle,
    required List<Widget> children,
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title.toUpperCase(),
                style: AppTheme.defaultFont(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: tokens.textSecondary,
                  letterSpacing: 1.0,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: AppTheme.defaultFont(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.border),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            child: Column(
              children: [
                for (int i = 0; i < children.length; i++) ...[
                  RepaintBoundary(child: children[i]),
                  if (i < children.length - 1) _buildDivider(context),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDivider(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Divider(height: 1, indent: 66, color: tokens.borderSubtle);
  }

  Widget _buildApiSquircle(
    BuildContext context, {
    required Color tone,
    required Widget child,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tone.withValues(alpha: tokens.isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: tone.withValues(alpha: tokens.isDark ? 0.28 : 0.18),
        ),
      ),
      child: child,
    );
  }

  Widget _buildResponsiveTile(
    BuildContext context, {
    required Widget icon,
    required String title,
    String? subtitle,
    required Widget child,
    VoidCallback? onTap,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 13,
    ),
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              icon,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTheme.defaultFont(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.15,
                        color: tokens.textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: AppTheme.defaultFont(
                          fontSize: 12,
                          height: 1.35,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              child,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCustomSwitch(
    BuildContext context,
    bool value,
    Function(bool) onChanged, {
    bool enabled = true,
  }) {
    return PilotSwitch(value: value, onChanged: enabled ? onChanged : null);
  }

  Widget _buildCcidConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.usb_rounded,
        tone: tokens.primary,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.ccidReaderTitle,
      subtitle: l10n.ccidReaderSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableCcidConnector,
        (v) => settings.setEnableCcidConnector(v),
      ),
      onTap: () =>
          settings.setEnableCcidConnector(!settings.enableCcidConnector),
    );
  }

  Widget _buildQrtrConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.memory_rounded,
        tone: tokens.secondary,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.qrtrReaderTitle,
      subtitle: l10n.qrtrReaderSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableQrtrConnector,
        (v) => settings.setEnableQrtrConnector(v),
      ),
      onTap: () =>
          settings.setEnableQrtrConnector(!settings.enableQrtrConnector),
    );
  }

  Widget _buildSeHalConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.developer_board_rounded,
        tone: tokens.gold,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.seHalReaderTitle,
      subtitle: l10n.seHalReaderSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableSeHalConnector,
        (v) => settings.setEnableSeHalConnector(v),
      ),
      onTap: () =>
          settings.setEnableSeHalConnector(!settings.enableSeHalConnector),
    );
  }

  Widget _buildBleConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.bluetooth_rounded,
        tone: tokens.cyan,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.bluetoothReaderTitle,
      subtitle: l10n.bluetoothReaderSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableBleConnector,
        (v) => settings.setEnableBleConnector(v),
      ),
      onTap: () => settings.setEnableBleConnector(!settings.enableBleConnector),
    );
  }

  Widget _buildRemoteConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.cloud_rounded,
        tone: tokens.violet,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.remoteReadersTitle,
      subtitle: l10n.remoteReadersConnectorSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableRemoteConnector,
        (v) => settings.setEnableRemoteConnector(v),
      ),
      onTap: () =>
          settings.setEnableRemoteConnector(!settings.enableRemoteConnector),
    );
  }

  Widget _buildOmapiConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _buildApiSquircle(
        context,
        tone: tokens.success,
        child: ReaderApiIcon(
          type: ReaderApiIconType.omapi,
          size: 18,
          color: tokens.success,
        ),
      ),
      title: l10n.omapiReaderTitle,
      subtitle: l10n.omapiReaderSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableOmapiConnector,
        (v) => settings.setEnableOmapiConnector(v),
      ),
      onTap: () =>
          settings.setEnableOmapiConnector(!settings.enableOmapiConnector),
    );
  }

  Widget _buildTmapiConnectorSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _buildApiSquircle(
        context,
        tone: tokens.gold,
        child: ReaderApiIcon(
          type: ReaderApiIconType.telephony,
          size: 18,
          color: tokens.gold,
        ),
      ),
      title: l10n.tmapiReaderTitle,
      subtitle: l10n.tmapiReaderSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableTmapiConnector,
        (v) => settings.setEnableTmapiConnector(v),
      ),
      onTap: () =>
          settings.setEnableTmapiConnector(!settings.enableTmapiConnector),
    );
  }

  Widget _buildRemoteSettingsLink(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: PilotIconBox(
        icon: Icons.settings_remote_rounded,
        tone: tokens.primary,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.remoteServerConfiguration,
      subtitle: l10n.remoteServerConfigurationSubtitle,
      child: Icon(Icons.chevron_right_rounded, color: tokens.textTertiary),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const RemoteSettingsPage()),
      ),
    );
  }
}
