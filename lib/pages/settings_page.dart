import 'dart:async';
import 'dart:io' as io;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as path;

import '../l10n/app_localizations.dart';
import '../plugins/plugin_base.dart';
import '../plugins/plugin_manager.dart';
import '../services/card_ledger_service.dart';
import '../services/database_service.dart';
import '../services/rsp_proxy_config.dart';
import '../services/storage_maintenance_service.dart';
import '../services/update_service.dart';
import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../utils/imei_codec.dart';
import '../utils/platform_adapter.dart';
import '../utils/swallowed_error.dart';
import '../utils/update_utils.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/glass/glass_surface.dart';
import '../widgets/styled_header_scaffold.dart';
import 'adb_bridge_connect_page.dart';
import 'app_logs_page.dart';
import 'aram_info_page.dart';
import 'card_tools_hub_page.dart';
import 'notification_history_page.dart';
import 'settings/aid_settings_page.dart';
import 'settings/ble_devices_settings_page.dart';
import 'settings/display_settings_page.dart';
import 'settings/notifications_settings_page.dart';
import 'settings/reader_types_settings_page.dart';
import 'settings/redaction_settings_page.dart';
import 'settings/stats_settings_page.dart';
import 'settings/tags_and_reminders_page.dart';

mixin _SettingsTileHelpers {
  Widget buildAdaptiveDropdown<T>({
    required BuildContext context,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    final theme = Theme.of(context);
    final tokens = PilotThemeTokens.of(context);
    final currentItem = items.firstWhere(
      (item) => item.value == value,
      orElse: () => items.firstWhere(
        (item) => item.value == 'null',
        orElse: () => items.first,
      ),
    );
    final safeValue = currentItem.value;

    return Theme(
      data: theme.copyWith(
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: PopupMenuButton<T>(
        initialValue: safeValue,
        offset: const Offset(0, 44),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          side: BorderSide(color: tokens.border),
        ),
        color: tokens.surface,
        elevation: 8,
        onSelected: onChanged,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, maxWidth: 168),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.cockpitSurface,
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: DefaultTextStyle.merge(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                  child: currentItem.child,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: tokens.textSecondary,
              ),
            ],
          ),
        ),
        itemBuilder: (context) {
          return items.map((item) {
            final isSelected = item.value == safeValue;
            return PopupMenuItem<T>(
              value: item.value,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: isSelected
                    ? BoxDecoration(
                        color: tokens.surfaceActive,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: tokens.borderActive.withValues(alpha: 0.60),
                        ),
                      )
                    : null,
                child: Row(
                  children: [
                    Expanded(
                      child: DefaultTextStyle.merge(
                        style: TextStyle(
                          color: isSelected
                              ? tokens.primary
                              : tokens.textPrimary,
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          fontSize: 13.5,
                        ),
                        child: item.child,
                      ),
                    ),
                    if (isSelected)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: tokens.primary,
                      ),
                  ],
                ),
              ),
            );
          }).toList();
        },
      ),
    );
  }

  Widget buildResponsiveTile(
    BuildContext context, {
    required IconData iconData,
    required Color iconTone,
    required String title,
    String? subtitle,
    required Widget child,
    VoidCallback? onTap,
    required double screenWidth,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 12.5,
    ),
  }) {
    final tokens = PilotThemeTokens.of(context);
    final showIcon = screenWidth >= 300;
    final isVertical = screenWidth < 300;
    final styledIcon = PilotIconBox(
      icon: iconData,
      tone: iconTone,
      size: 36,
      iconSize: 18,
    );

    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.defaultFont(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.15,
            color: tokens.textPrimary,
          ),
        ),
        if (subtitle != null && subtitle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTheme.defaultFont(
              fontSize: 12,
              height: 1.35,
              color: tokens.textSecondary,
            ),
          ),
        ],
      ],
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: padding,
          child: isVertical
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (showIcon) ...[
                          styledIcon,
                          const SizedBox(width: 14),
                        ],
                        Expanded(child: titleColumn),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Align(alignment: Alignment.centerRight, child: child),
                  ],
                )
              : Row(
                  children: [
                    if (showIcon) ...[styledIcon, const SizedBox(width: 14)],
                    Expanded(child: titleColumn),
                    const SizedBox(width: 10),
                    child,
                  ],
                ),
        ),
      ),
    );
  }

  Widget buildSection(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final isGlass = AppSettings().enableGlassUi || tokens.isGlass;
    final content = Container(
      decoration: BoxDecoration(
        color: isGlass ? Colors.transparent : tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: isGlass ? null : Border.all(color: tokens.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: Column(
          children: [
            for (int i = 0; i < children.length; i++) ...[
              RepaintBoundary(child: children[i]),
              if (i < children.length - 1)
                Divider(height: 1, indent: 66, color: tokens.borderSubtle),
            ],
          ],
        ),
      ),
    );

    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title.toUpperCase(),
              style: AppTheme.defaultFont(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: tokens.textSecondary,
                letterSpacing: 1.0,
              ),
            ),
          ),
          if (isGlass)
            GlassSurface(radius: tokens.cardRadius, child: content)
          else
            content,
        ],
      ),
    );
  }

  Widget buildChevron(PilotThemeTokens tokens) =>
      Icon(Icons.chevron_right_rounded, color: tokens.textTertiary);

  Widget buildValueChevron(
    PilotThemeTokens tokens,
    String valueLabel, {
    bool highlight = false,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 112),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
            decoration: highlight
                ? BoxDecoration(
                    color: tokens.surfaceActive,
                    borderRadius: BorderRadius.circular(6.5),
                    border: Border.all(
                      color: tokens.borderActive.withValues(alpha: 0.65),
                    ),
                  )
                : tokens.neutralPillDecoration(radius: 6.5),
            child: Text(
              valueLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.tabularStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: highlight ? tokens.primary : tokens.textSecondary,
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Icon(Icons.chevron_right_rounded, color: tokens.textTertiary),
      ],
    );
  }

  Widget buildStorageCleanupTile(BuildContext context, double screenWidth) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.cleaning_services_outlined,
      iconTone: tokens.gold,
      title: isZh ? '存储空间与缓存清理' : 'Storage & cache cleanup',
      subtitle: isZh
          ? '清理运行日志、临时缓存并压缩数据库体积'
          : 'Clear logs, temp caches, and compact SQLite database',
      child: buildChevron(tokens),
      onTap: () => showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: isZh ? '关闭' : 'Close',
        barrierColor: tokens.scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (_, anim1, anim2) => const _StorageCleanupDialog(),
      ),
    );
  }
}

class SettingsPage extends StatelessWidget with _SettingsTileHelpers {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final l10n = AppLocalizations.of(context)!;
        final tokens = PilotThemeTokens.of(context);
        return StyledHeaderScaffold(
          title: l10n.settingsTitle,
          subtitle: AppSettings().versionDisplay,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              final int colCount = (width / 450).floor().clamp(1, 10);
              final isZh = Localizations.localeOf(
                context,
              ).languageCode.startsWith('zh');
              final settings = AppSettings();
              final modeLabel = switch (settings.themeMode) {
                ThemeMode.system => l10n.themeFollowSystem,
                ThemeMode.light => l10n.themeCeramicLight,
                ThemeMode.dark => l10n.themeObsidianDark,
              };
              final redactionCount =
                  (settings.redactEidFirst ||
                          settings.redactEidMiddle ||
                          settings.redactEidLast
                      ? 1
                      : 0) +
                  (settings.redactIccidFirst ||
                          settings.redactIccidMiddle ||
                          settings.redactIccidLast
                      ? 1
                      : 0) +
                  (settings.nicknameRedactionMode != NicknameRedactionMode.none
                      ? 1
                      : 0) +
                  (settings.operatorRedactionMode != OperatorRedactionMode.none
                      ? 1
                      : 0) +
                  (settings.tagsRedactionMode != TagsRedactionMode.none
                      ? 1
                      : 0) +
                  (settings.iconRedactionMode != IconRedactionMode.none
                      ? 1
                      : 0) +
                  (settings.flagRedactionMode != FlagRedactionMode.none
                      ? 1
                      : 0);
              final redactionBadge = redactionCount > 0
                  ? (isZh ? '已开 $redactionCount 项' : '$redactionCount on')
                  : (isZh ? '未遮蔽' : 'Off');

              // Common settings first; low-frequency DB / AID / TAC / Developer
              // items are consolidated inside AdvancedSettingsPage.
              final List<Widget> allSections = [
                _buildHardwareBusBanner(context, tokens, isZh),
                buildSection(
                  context,
                  title: l10n.appearance,
                  children: [
                    _buildLanguageSelector(context, tokens, width),
                    buildResponsiveTile(
                      context,
                      screenWidth: width,
                      iconData: Icons.palette_outlined,
                      iconTone: tokens.violet,
                      title: l10n.displaySettings,
                      subtitle: l10n.displaySettingsSubtitle,
                      child: buildValueChevron(tokens, modeLabel),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const DisplaySettingsPage(),
                        ),
                      ),
                    ),
                    buildResponsiveTile(
                      context,
                      screenWidth: width,
                      iconData: Icons.visibility_off_outlined,
                      iconTone: tokens.rose,
                      title: isZh ? '隐私脱敏细项' : 'Redaction',
                      subtitle: isZh
                          ? '卡片列表、通知与日志标识符脱敏策略'
                          : 'Control on-screen privacy for profile data',
                      child: buildValueChevron(
                        tokens,
                        redactionBadge,
                        highlight: redactionCount > 0,
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const RedactionSettingsPage(),
                        ),
                      ),
                    ),
                  ],
                ),
                buildSection(
                  context,
                  title: l10n.connectivity,
                  children: [
                    _buildReaderTypesLink(context, tokens, width),
                    _buildBleDevicesLink(context, tokens, width),
                    if (PlatformX.isAndroid && AppSettings().rootDetected)
                      _buildOtBridgeHintTile(context, tokens, width),
                    if (PlatformX.isAndroid)
                      _buildAdbBridgeTile(context, tokens, width),
                    for (final toggle in PluginManager().settingsToggles(
                      context,
                    ))
                      _buildPluginToggle(context, tokens, width, toggle),
                  ],
                ),
                _buildNotificationsAndToolsSection(context, tokens, width),
                buildSection(
                  context,
                  title: l10n.transport,
                  children: [
                    _buildLoadProfileIconsSwitcher(context, tokens, width),
                    _buildRspProxyTile(context, tokens, width),
                    _buildStrictSmdpTlsSwitcher(context, tokens, width),
                    _buildStatsLink(context, tokens, width),
                  ],
                ),
                buildSection(
                  context,
                  title: l10n.about,
                  children: [
                    _buildVersionTile(context, tokens, width),
                    _buildUpdateCheckSwitcher(context, tokens, width),
                  ],
                ),
                buildSection(
                  context,
                  title: l10n.advancedSettings,
                  children: [
                    buildResponsiveTile(
                      context,
                      screenWidth: width,
                      iconData: Icons.tune_rounded,
                      iconTone: tokens.primary,
                      title: l10n.advancedSettings,
                      subtitle: l10n.advancedSettingsSubtitle,
                      child: buildValueChevron(
                        tokens,
                        isZh
                            ? '${AppSettings().aids.length} 项 AID'
                            : '${AppSettings().aids.length} AIDs',
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AdvancedSettingsPage(),
                        ),
                      ),
                    ),
                  ],
                ),
              ];

              return MasonryGridView.count(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  28 + MediaQuery.paddingOf(context).bottom,
                ),
                crossAxisCount: colCount,
                mainAxisSpacing: 18,
                crossAxisSpacing: 20,
                itemCount: allSections.length,
                itemBuilder: (context, index) => allSections[index],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildNotificationsAndToolsSection(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return buildSection(
      context,
      title: l10n.notifications,
      children: [
        buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          iconData: Icons.label_outline_rounded,
          iconTone: tokens.gold,
          title: l10n.tagsAndReminders,
          subtitle: l10n.manageTagsAndRemindersSubtitle,
          child: buildChevron(tokens),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const TagsAndRemindersPage()),
          ),
        ),
        buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          iconData: Icons.history_rounded,
          iconTone: tokens.cyan,
          title: l10n.notificationHistory,
          subtitle: l10n.notificationHistorySubtitle,
          child: buildChevron(tokens),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const NotificationHistoryPage()),
          ),
        ),
        if (AppSettings().developerModeEnabled)
          buildResponsiveTile(
            context,
            screenWidth: screenWidth,
            iconData: Icons.notifications_active_outlined,
            iconTone: tokens.info,
            title: l10n.notificationSettings,
            subtitle: l10n.notificationSettingsSubtitle,
            child: buildChevron(tokens),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const NotificationSettingsPage(),
              ),
            ),
          ),
        buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          iconData: Icons.widgets_outlined,
          iconTone: tokens.secondary,
          title: isZh ? '卡务与离线工具箱' : 'Card & Offline Toolbox',
          subtitle: isZh
              ? '保号账本、囤卡保险箱、服务绑定与运营商查询'
              : 'Keep-alive ledger, LPA vault, bindings, and PLMN directory',
          child: buildChevron(tokens),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CardToolsHubPage()),
          ),
        ),
      ],
    );
  }

  Widget _buildLanguageSelector(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    final List<Map<String, String>> languages = [
      {'code': 'null', 'name': l10n.systemLanguage},
      {'code': 'en', 'name': 'English'},
      {'code': 'de', 'name': 'Deutsch'},
      {'code': 'es', 'name': 'Español'},
      {'code': 'fr', 'name': 'Français'},
      {'code': 'it', 'name': 'Italiano'},
      {'code': 'ja', 'name': '日本語'},
      {'code': 'ko', 'name': '한국어'},
      {'code': 'ru', 'name': 'Русский'},
      {'code': 'zh', 'name': '简体中文'},
      {'code': 'zh_TW', 'name': '繁體中文'},
    ];

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.language_rounded,
      iconTone: tokens.violet,
      title: l10n.language,
      child: buildAdaptiveDropdown<String>(
        context: context,
        value: settings.locale ?? 'null',
        items: languages
            .map(
              (lang) => DropdownMenuItem(
                value: lang['code']!,
                child: Text(lang['name']!),
              ),
            )
            .toList(),
        onChanged: (newValue) {
          if (newValue != null) {
            settings.setLocale(newValue == 'null' ? null : newValue);
          }
        },
      ),
    );
  }

  Widget _buildHardwareBusBanner(
    BuildContext context,
    PilotThemeTokens tokens,
    bool isZh,
  ) {
    final settings = AppSettings();
    final activeBuses = [
      settings.enableOmapiConnector,
      settings.enableTmapiConnector,
      settings.enableBleConnector,
      settings.enableCcidConnector,
      settings.enableRemoteConnector,
      settings.enableQrtrConnector,
      settings.enableSeHalConnector,
    ].where((x) => x).length;

    return Container(
      decoration: tokens.heroCockpitDecoration(
        radius: tokens.cardRadius,
        active: true,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(builder: (_) => const AramInfoPage()),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                PilotIconBox(
                  icon: Icons.verified_user_rounded,
                  tone: tokens.success,
                  size: 38,
                  iconSize: 19,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isZh
                            ? 'OMAPI / Shizuku 总线'
                            : 'OMAPI & Hardware Bus',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: tokens.textPrimary,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2.5),
                      Text(
                        isZh
                            ? '已激活 $activeBuses 条通道 · 三证书联签'
                            : '$activeBuses buses active · 3-Cert ARA-M',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.5,
                    vertical: 3.5,
                  ),
                  decoration: tokens.semanticPillDecoration(
                    tokens.success,
                    radius: 999,
                  ),
                  child: Text(
                    'READY',
                    style: tokens.tabularStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: tokens.success,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReaderTypesLink(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final settings = AppSettings();
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final activeBuses = [
      settings.enableOmapiConnector,
      settings.enableTmapiConnector,
      settings.enableBleConnector,
      settings.enableCcidConnector,
      settings.enableRemoteConnector,
      settings.enableQrtrConnector,
      settings.enableSeHalConnector,
    ].where((x) => x).length;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.devices_rounded,
      iconTone: tokens.primary,
      title: l10n.readerTypes,
      subtitle: l10n.readerTypesSubtitle,
      child: buildValueChevron(
        tokens,
        isZh ? '$activeBuses 通道' : '$activeBuses on',
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const ReaderTypesSettingsPage()),
      ),
    );
  }

  Widget _buildBleDevicesLink(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.bluetooth_connected_rounded,
      iconTone: tokens.info,
      title: l10n.savedBleDevices,
      subtitle: l10n.savedBleDevicesSubtitle,
      child: buildChevron(tokens),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const BleDevicesSettingsPage()),
      ),
    );
  }

  Widget _buildAdbBridgeTile(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.usb_rounded,
      iconTone: tokens.slate,
      title: l10n.adbBridgeTitle,
      subtitle: l10n.adbBridgeSubtitle,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AdbBridgeConnectPage()),
      ),
      child: buildChevron(tokens),
    );
  }

  Widget _buildOtBridgeHintTile(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final subtitle = isZh
        ? (settings.nbridgeProviderAvailable
              ? 'OTBridge 已就绪，支持 Telephony 与 OMAPI 直通'
              : '已检测到 Root，可配合 OTBridge 启用特权通道')
        : (settings.nbridgeProviderAvailable
              ? 'OTBridge ready for Telephony & OMAPI bypass'
              : 'Root detected; install OTBridge for privileged readers');

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.shield_outlined,
      iconTone: tokens.success,
      title: isZh ? 'OTBridge 特权桥接' : 'OTBridge',
      subtitle: subtitle,
      child: Icon(
        settings.nbridgeProviderAvailable
            ? Icons.check_circle_outline_rounded
            : Icons.info_outline_rounded,
        color: settings.nbridgeProviderAvailable
            ? tokens.success
            : tokens.textTertiary,
      ),
    );
  }

  Widget _buildPluginToggle(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
    PluginSettingsToggle toggle,
  ) {
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: toggle.icon,
      iconTone: tokens.clampReadableAccent(toggle.color),
      title: toggle.title,
      subtitle: toggle.subtitle,
      child: PilotSwitch(
        value: toggle.value,
        onChanged: (value) => toggle.onChanged(context, value),
      ),
      onTap: () => toggle.onChanged(context, !toggle.value),
    );
  }

  Widget _buildLoadProfileIconsSwitcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.image_outlined,
      iconTone: tokens.gold,
      title: l10n.loadProfileIcons,
      subtitle: l10n.loadProfileIconsSubtitle,
      child: PilotSwitch(
        value: settings.loadProfileIcons,
        onChanged: (v) => settings.setLoadProfileIcons(v),
      ),
      onTap: () => settings.setLoadProfileIcons(!settings.loadProfileIcons),
    );
  }

  Widget _buildRspProxyTile(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final proxyConfig = settings.rspProxyConfig;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final subLabel = !isZh
        ? proxyConfig.displayLabel
        : switch (proxyConfig.mode) {
            RspProxyMode.direct => '直连 SM-DP+ 服务器',
            RspProxyMode.forward => proxyConfig.usesForwardProxy
                ? '正向代理：${proxyConfig.forwardProtocol.toUpperCase()} ${proxyConfig.forwardHost.trim()}:${proxyConfig.forwardPort}'
                : '正向代理（未配置）',
            RspProxyMode.reverse => proxyConfig.usesReverseProxy
                ? '反向代理：${proxyConfig.reverseUrlPrefix.trim()}'
                : '反向代理（未配置）',
          };

    final proxyBadge = switch (proxyConfig.mode) {
      RspProxyMode.direct => isZh ? '直连' : 'Direct',
      RspProxyMode.forward => isZh ? '正向代理' : 'Forward',
      RspProxyMode.reverse => isZh ? '反向代理' : 'Reverse',
    };

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.hub_outlined,
      iconTone: tokens.secondary,
      title: isZh ? 'RSP 写卡网络代理' : 'RSP proxy',
      subtitle: subLabel,
      child: buildValueChevron(
        tokens,
        proxyBadge,
        highlight: proxyConfig.mode != RspProxyMode.direct,
      ),
      onTap: () => showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: isZh ? '取消' : 'Cancel',
        barrierColor: tokens.scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (_, anim1, anim2) => const _RspProxyDialog(),
      ),
    );
  }

  Widget _buildStrictSmdpTlsSwitcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final strictOn = settings.strictSmdpTlsVerification;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: strictOn
          ? Icons.verified_user_rounded
          : Icons.verified_user_outlined,
      iconTone: tokens.secondary,
      title: l10n.strictSmdpTlsTitle,
      subtitle: l10n.strictSmdpTlsSubtitle,
      child: PilotSwitch(
        value: strictOn,
        onChanged: (v) => settings.setStrictSmdpTlsVerification(v),
      ),
      onTap: () => settings.setStrictSmdpTlsVerification(!strictOn),
    );
  }

  Widget _buildStatsLink(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.analytics_outlined,
      iconTone: tokens.cyan,
      title: l10n.nekokoCloud,
      subtitle: l10n.nekokoCloudSubtitle,
      child: buildChevron(tokens),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StatsSettingsPage()),
      ),
    );
  }

  Widget _buildUpdateCheckSwitcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.update_rounded,
      iconTone: tokens.primary,
      title: l10n.checkUpdates,
      subtitle: l10n.checkUpdatesSubtitle,
      child: PilotSwitch(
        value: AppSettings().enableUpdateCheck,
        onChanged: (val) => AppSettings().setEnableUpdateCheck(val),
      ),
      onTap: () async {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.checkUpdates),
            duration: const Duration(seconds: 1),
          ),
        );
        final update = await UpdateService().checkForUpdates();
        if (context.mounted) {
          if (update != null) {
            unawaited(showUpdateDialog(context, update));
          } else {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(l10n.noUpdatesFound)));
          }
        }
      },
    );
  }

  Widget _buildVersionTile(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.info_outline_rounded,
      iconTone: tokens.info,
      title: '${l10n.version} / ${l10n.build}',
      subtitle: '${settings.version} build ${settings.buildNumber}',
      child: buildChevron(tokens),
      onTap: () {
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: l10n.ok,
          barrierColor: tokens.scrim,
          transitionDuration: PilotThemeTokens.motionDuration(context),
          pageBuilder: (dialogContext, anim1, anim2) {
            final dTokens = PilotThemeTokens.of(dialogContext);
            return SimpleDialogContainer(
              title: isZh ? '构建版本信息' : 'Build Information',
              primaryActionLabel: l10n.ok,
              onPrimaryAction: () => Navigator.pop(dialogContext),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: dTokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(dTokens.mediumRadius),
                    border: Border.all(color: dTokens.borderSubtle),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${isZh ? '软件版本' : 'Version'}: ${settings.version}',
                        style: dTokens.tabularStyle(
                          fontSize: 13,
                          weight: FontWeight.w700,
                          color: dTokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${isZh ? '构建编号' : 'Build'}: ${settings.buildNumber}',
                        style: dTokens.tabularStyle(
                          fontSize: 13,
                          color: dTokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        '${isZh ? '提交指纹' : 'Commit'}: ${settings.commitHash}',
                        style: dTokens.monoStyle(
                          fontSize: 12,
                          color: dTokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Level-3 subpage consolidating low-frequency & expert configuration:
/// Database backup/restore, ISD-R AID list, Device IMEI/TAC, APDU MSS, and Developer Mode.
class AdvancedSettingsPage extends StatelessWidget with _SettingsTileHelpers {
  const AdvancedSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final l10n = AppLocalizations.of(context)!;
        final tokens = PilotThemeTokens.of(context);
        return StyledHeaderScaffold(
          title: l10n.advancedSettings,
          subtitle: l10n.advancedSettingsSubtitle,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              final int colCount = (width / 450).floor().clamp(1, 10);

              final sections = <Widget>[
                buildSection(
                  context,
                  title: l10n.database,
                  children: [
                    _buildExportDatabase(context, tokens, width),
                    _buildImportDatabase(context, tokens, width),
                    buildStorageCleanupTile(context, width),
                    if (AppSettings().developerModeEnabled)
                      _buildResetDatabase(context, tokens, width),
                    if (PlatformX.isWindows ||
                        PlatformX.isMacOS ||
                        PlatformX.isLinux)
                      _buildOpenDatabaseFolder(context, tokens, width),
                  ],
                ),
                buildSection(
                  context,
                  title: '${l10n.transport} · ${l10n.downloadProfile}',
                  children: [
                    _buildManageAidsLink(context, tokens, width),
                    _buildImeiSelector(context, tokens, width),
                    if (AppSettings().developerModeEnabled) ...[
                      _buildDisableRefreshFlagsSwitcher(context, tokens, width),
                      _buildMssSlider(context, tokens, width),
                    ],
                  ],
                ),
                buildSection(
                  context,
                  title: l10n.developer,
                  children: [
                    _buildDeveloperModeSwitcher(context, tokens, width),
                    if (AppSettings().developerModeEnabled) ...[
                      _buildDecodeAsn1Switcher(context, tokens, width),
                      _buildLogConsoleSwitcher(context, tokens, width),
                      _buildLogsLink(context, tokens, width),
                    ],
                  ],
                ),
              ];

              return MasonryGridView.count(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  28 + MediaQuery.paddingOf(context).bottom,
                ),
                crossAxisCount: colCount,
                mainAxisSpacing: 18,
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

  Widget _buildManageAidsLink(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final aidCount = AppSettings().aids.length;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.nfc_rounded,
      iconTone: tokens.secondary,
      title: l10n.manageIsdR,
      subtitle: l10n.manageIsdRSubtitle,
      child: buildValueChevron(
        tokens,
        isZh ? '$aidCount 项启用' : '$aidCount enabled',
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AidSettingsPage()),
      ),
    );
  }

  Widget _buildImeiSelector(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return FutureBuilder<String>(
      future: settings.getDisplayedImeiDigits(),
      builder: (context, snapshot) {
        final imeiDigits = snapshot.data ?? '........';

        return buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          iconData: Icons.fingerprint_rounded,
          iconTone: tokens.slate,
          title: l10n.deviceImei,
          subtitle: l10n.deviceImeiSubtitle,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: tokens.cockpitSurface,
              borderRadius: BorderRadius.circular(tokens.smallRadius),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Text(
              imeiDigits,
              style: tokens.monoStyle(
                fontSize: 12,
                weight: FontWeight.w700,
                color: tokens.primary,
              ),
            ),
          ),
          onTap: () => _showImeiEditDialog(context, imeiDigits),
        );
      },
    );
  }

  void _showImeiEditDialog(BuildContext context, String currentTac) {
    final controller = TextEditingController(text: currentTac);
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.cancel,
      barrierColor: tokens.scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final dTokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: l10n.editDeviceImei,
          secondaryActionLabel: l10n.cancel,
          onSecondaryAction: () => Navigator.pop(dialogCtx),
          primaryActionLabel: l10n.save,
          onPrimaryAction: () async {
            try {
              await AppSettings().setImeiString(controller.text);
              if (dialogCtx.mounted) Navigator.pop(dialogCtx);
            } catch (e) {
              if (!dialogCtx.mounted) return;
              ScaffoldMessenger.of(
                dialogCtx,
              ).showSnackBar(SnackBar(content: Text(e.toString())));
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.editDeviceImeiInfo,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.48,
                    color: dTokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                PilotLabeledField(
                  label: l10n.imeiDigits,
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    style: dTokens.monoStyle(fontSize: 13.5),
                    maxLength: 15,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      hintText: defaultDeviceTac,
                      suffixIcon: IconButton(
                        tooltip: l10n.reset,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        onPressed: () {
                          controller.text = defaultDeviceTac;
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).whenComplete(
      () => Future<void>.delayed(
        const Duration(milliseconds: 350),
        controller.dispose,
      ),
    );
  }

  Widget _buildMssSlider(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.settings_ethernet_rounded,
      iconTone: tokens.violet,
      title: l10n.apduMaxSegmentSize,
      subtitle: '${l10n.apduMaxSegmentSizeSubtitle} (${settings.mss})',
      child: buildChevron(tokens),
      onTap: () {
        showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: l10n.cancel,
          barrierColor: tokens.scrim,
          transitionDuration: PilotThemeTokens.motionDuration(context),
          pageBuilder: (_, anim1, anim2) =>
              _MssSliderDialog(settings: settings),
        );
      },
    );
  }

  Widget _buildDisableRefreshFlagsSwitcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.power_settings_new_rounded,
      iconTone: tokens.danger,
      title: l10n.disableRefreshFlags,
      subtitle: l10n.disableRefreshFlagsSubtitle,
      child: PilotSwitch(
        value: settings.disableRefreshFlags,
        onChanged: (v) => settings.setDisableRefreshFlags(v),
      ),
      onTap: () =>
          settings.setDisableRefreshFlags(!settings.disableRefreshFlags),
    );
  }

  static final Logger _dbOpsLog = Logger('SettingsDatabaseOps');

  static String _friendlyDatabaseError(BuildContext context, Object e) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final raw = e.toString().trim();
    if (e is FormatException) {
      return isZh
          ? '所选备份文件格式不受支持或已损坏，请选择有效的数据库备份文件。'
          : 'The selected backup file format is invalid or unsupported.';
    }
    final cleaned = raw
        .replaceFirst(
          RegExp(r'^(Exception|StateError|FileSystemException|DatabaseException):\s*'),
          '',
        )
        .trim();
    if (cleaned.isNotEmpty && cleaned.length <= 120) {
      return cleaned;
    }
    return isZh ? '本地数据库读写异常，请检查存储空间后重试' : 'Database operation failed.';
  }

  Widget _buildExportDatabase(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.ios_share_rounded,
      iconTone: tokens.cyan,
      title: l10n.exportDatabase,
      subtitle: l10n.exportDatabaseSubtitle,
      child: buildChevron(tokens),
      onTap: () async {
        try {
          final bytes = await DatabaseService().exportDatabase();
          final String timestamp = DateTime.now()
              .toIso8601String()
              .replaceAll(':', '-')
              .split('.')
              .first;
          final fileName = 'kasutera_backup_$timestamp.db';
          final outputPath = await FilePicker.platform.saveFile(
            dialogTitle: l10n.exportDatabase,
            fileName: fileName,
            type: FileType.custom,
            allowedExtensions: const ['db'],
            bytes: PlatformX.isMobile ? bytes : null,
          );

          if (outputPath != null) {
            if (!PlatformX.isMobile) {
              await io.File(outputPath).writeAsBytes(bytes, flush: true);
            }
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.exportSuccess(outputPath))),
              );
            }
          }
        } catch (e, st) {
          logSwallowed(_dbOpsLog, 'exportDatabase', e, st);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  l10n.exportFailed(_friendlyDatabaseError(context, e)),
                ),
              ),
            );
          }
        }
      },
    );
  }

  Widget _buildImportDatabase(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.file_download_rounded,
      iconTone: tokens.info,
      title: l10n.importDatabase,
      subtitle: l10n.importDatabaseSubtitle,
      child: buildChevron(tokens),
      onTap: () async {
        try {
          final result = await FilePicker.platform.pickFiles(
            type: FileType.any,
            dialogTitle: l10n.importDatabaseDialogTitle,
            withData: PlatformX.isMobile,
          );

          if (result != null) {
            final selectedFile = result.files.single;
            if (context.mounted) {
              final confirmed = await showGeneralDialog<bool>(
                context: context,
                barrierDismissible: true,
                barrierLabel: l10n.cancel,
                barrierColor: PilotThemeTokens.of(context).scrim,
                transitionDuration: PilotThemeTokens.motionDuration(context),
                pageBuilder: (dialogCtx, anim1, anim2) {
                  final dTokens = PilotThemeTokens.of(dialogCtx);
                  return SimpleDialogContainer(
                    title: l10n.importDatabaseTitle,
                    secondaryActionLabel: l10n.cancel,
                    onSecondaryAction: () => Navigator.pop(dialogCtx, false),
                    primaryActionLabel: l10n.importAction,
                    onPrimaryAction: () => Navigator.pop(dialogCtx, true),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Text(
                        l10n.importDatabaseContent,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.5,
                          color: dTokens.textSecondary,
                        ),
                      ),
                    ),
                  );
                },
              );
              if (confirmed == true) {
                if (PlatformX.isMobile) {
                  final selectedPath = selectedFile.path;
                  final bytes =
                      selectedFile.bytes ??
                      (selectedPath == null
                          ? throw StateError(
                              'The selected file has no readable data.',
                            )
                          : await io.File(selectedPath).readAsBytes());
                  await DatabaseService().importDatabaseBytes(bytes);
                } else {
                  final selectedPath = selectedFile.path;
                  if (selectedPath == null) {
                    throw StateError('The selected file has no readable path.');
                  }
                  await DatabaseService().importDatabase(selectedPath);
                }
                await CardLedgerService().warmCache();
                if (context.mounted) {
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(l10n.importSuccess)));
                }
              }
            }
          }
        } catch (e, st) {
          logSwallowed(_dbOpsLog, 'importDatabase', e, st);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  l10n.importFailed(_friendlyDatabaseError(context, e)),
                ),
              ),
            );
          }
        }
      },
    );
  }

  Widget _buildResetDatabase(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.delete_forever_rounded,
      iconTone: tokens.danger,
      title: l10n.resetDatabase,
      subtitle: l10n.resetDatabaseSubtitle,
      child: buildChevron(tokens),
      onTap: () async {
        if (!context.mounted) return;
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        final extraScopeWarning = isZh
            ? '注意：除卡片本地备注、图标缓存与通知记录外，「保号账本（Keep-Alive Ledger）」、「服务绑定防误删台账」与「未启用 LPA 卡片保险箱」中的本地数据也会一并永久清空且不可恢复！\n\n建议操作前先执行「导出数据库」备份。'
            : 'Warning: In addition to profile metadata and notification logs, all Keep-Alive Ledger records, Service Bindings, and Pending LPA Vault entries will also be permanently wiped. Export a database backup first if needed.';
        final fullWarning = '${l10n.resetDatabaseContent}\n\n$extraScopeWarning';

        final confirmed = await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: false,
          barrierLabel: l10n.cancel,
          barrierColor: PilotThemeTokens.of(context).scrim,
          transitionDuration: PilotThemeTokens.motionDuration(context),
          pageBuilder: (dialogCtx, anim1, anim2) {
            final dTokens = PilotThemeTokens.of(dialogCtx);
            return SimpleDialogContainer(
              title: l10n.resetDatabaseTitle,
              secondaryActionLabel: l10n.cancel,
              onSecondaryAction: () => Navigator.pop(dialogCtx, false),
              primaryActionLabel: l10n.resetDatabase,
              isPrimaryDestructive: true,
              onPrimaryAction: () => Navigator.pop(dialogCtx, true),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  fullWarning,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: dTokens.textSecondary,
                  ),
                ),
              ),
            );
          },
        );
        if (confirmed != true || !context.mounted) return;

        final secondConfirmed = await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: false,
          barrierLabel: l10n.cancel,
          barrierColor: PilotThemeTokens.of(context).scrim,
          transitionDuration: PilotThemeTokens.motionDuration(context),
          pageBuilder: (dialogCtx, anim1, anim2) {
            final dTokens = PilotThemeTokens.of(dialogCtx);
            return SimpleDialogContainer(
              title: isZh ? '最终确认：立即清空本地数据库' : l10n.resetDatabaseTitle,
              secondaryActionLabel: l10n.resetDatabase,
              isSecondaryDestructive: true,
              onSecondaryAction: () => Navigator.pop(dialogCtx, true),
              primaryActionLabel: l10n.cancel,
              isPrimaryDestructive: false,
              onPrimaryAction: () => Navigator.pop(dialogCtx, false),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  fullWarning,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: dTokens.textSecondary,
                  ),
                ),
              ),
            );
          },
        );
        if (secondConfirmed != true || !context.mounted) return;

        try {
          await DatabaseService().resetDatabase();
          await CardLedgerService().warmCache();
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(l10n.success)));
          }
        } catch (e, st) {
          logSwallowed(_dbOpsLog, 'resetDatabase', e, st);
          if (context.mounted) {
            final errSummary = _friendlyDatabaseError(context, e);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  isZh ? '重置数据库失败：$errSummary' : 'Reset failed: $errSummary',
                ),
              ),
            );
          }
        }
      },
    );
  }

  Widget _buildOpenDatabaseFolder(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.folder_open_rounded,
      iconTone: tokens.success,
      title: l10n.openDatabaseFolder,
      subtitle: l10n.openDatabaseFolderSubtitle,
      child: buildChevron(tokens),
      onTap: () async {
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        try {
          final dbPath = await DatabaseService().getDatabasePath();
          final dbFile = io.File(dbPath);
          if (!dbFile.existsSync()) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    isZh ? '未找到本地数据库文件。' : 'Database file not found.',
                  ),
                ),
              );
            }
            return;
          }
          final dbDirectory = path.dirname(dbPath);
          if (!io.Directory(dbDirectory).existsSync()) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    isZh ? '未找到本地数据库目录。' : 'Database folder not found.',
                  ),
                ),
              );
            }
            return;
          }
          if (PlatformX.isWindows) {
            await io.Process.run('explorer.exe', [
              dbDirectory,
            ], runInShell: false);
          } else if (PlatformX.isMacOS) {
            await io.Process.run('open', [dbDirectory], runInShell: false);
          } else if (PlatformX.isLinux) {
            await io.Process.run('xdg-open', [dbDirectory], runInShell: false);
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  isZh ? '打开数据库目录失败：$e' : 'Failed to open database folder: $e',
                ),
              ),
            );
          }
        }
      },
    );
  }

  Widget _buildDeveloperModeSwitcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.terminal_rounded,
      iconTone: tokens.violet,
      title: l10n.developerMode,
      subtitle: l10n.developerModeSubtitle,
      child: PilotSwitch(
        value: settings.developerModeEnabled,
        onChanged: (v) => settings.setDeveloperModeEnabled(v),
      ),
      onTap: () =>
          settings.setDeveloperModeEnabled(!settings.developerModeEnabled),
    );
  }

  Widget _buildDecodeAsn1Switcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.code_rounded,
      iconTone: tokens.success,
      title: l10n.decodeAsn1,
      subtitle: l10n.decodeAsn1Subtitle,
      child: PilotSwitch(
        value: settings.decodeAsn1,
        onChanged: (v) => settings.setDecodeAsn1(v),
      ),
      onTap: () => settings.setDecodeAsn1(!settings.decodeAsn1),
    );
  }

  Widget _buildLogConsoleSwitcher(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.dvr_rounded,
      iconTone: tokens.slate,
      title: isZh ? '实时日志浮窗' : 'Log console',
      subtitle: isZh
          ? '在首页卡片列表下方展示实时运行日志流'
          : 'Show a live log tail under the profile list',
      child: PilotSwitch(
        value: settings.showLogConsole,
        onChanged: (v) => settings.setShowLogConsole(v),
      ),
      onTap: () => settings.setShowLogConsole(!settings.showLogConsole),
    );
  }

  Widget _buildLogsLink(
    BuildContext context,
    PilotThemeTokens tokens,
    double screenWidth,
  ) {
    final l10n = AppLocalizations.of(context)!;
    return buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      iconData: Icons.receipt_long_rounded,
      iconTone: tokens.gold,
      title: l10n.viewAppLogs,
      subtitle: l10n.viewAppLogsSubtitle,
      child: buildChevron(tokens),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AppLogsPage()),
      ),
    );
  }
}

class _RspProxyDialog extends StatefulWidget {
  const _RspProxyDialog();

  @override
  State<_RspProxyDialog> createState() => _RspProxyDialogState();
}

class _RspProxyDialogState extends State<_RspProxyDialog> {
  late RspProxyMode _mode;
  late String _forwardProtocol;
  late final TextEditingController _forwardHostController;
  late final TextEditingController _forwardPortController;
  late final TextEditingController _reversePrefixController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final config = AppSettings().rspProxyConfig;
    _mode = config.mode;
    _forwardProtocol = config.forwardProtocol;
    _forwardHostController = TextEditingController(text: config.forwardHost);
    _forwardPortController = TextEditingController(
      text: config.forwardPort?.toString() ?? '',
    );
    _reversePrefixController = TextEditingController(
      text: config.reverseUrlPrefix,
    );
  }

  @override
  void dispose() {
    _forwardHostController.dispose();
    _forwardPortController.dispose();
    _reversePrefixController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final modeIdx = switch (_mode) {
      RspProxyMode.direct => 0,
      RspProxyMode.forward => 1,
      RspProxyMode.reverse => 2,
    };

    return SimpleDialogContainer(
      title: isZh ? 'RSP 写卡网络代理' : 'RSP proxy',
      secondaryActionLabel: isZh ? '取消' : 'Cancel',
      onSecondaryAction: () => Navigator.of(context).pop(),
      primaryActionLabel: isZh ? '保存' : 'Save',
      onPrimaryAction: _save,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PilotSegmentedBar(
              compact: true,
              selectedIndex: modeIdx,
              onChanged: (idx) {
                setState(() {
                  _mode = RspProxyMode.values[idx];
                  _errorText = null;
                });
              },
              items: [
                PilotSegmentItem(
                  icon: Icons.public_rounded,
                  label: isZh ? '直连' : 'Direct',
                ),
                PilotSegmentItem(
                  icon: Icons.route_outlined,
                  label: isZh ? '正向代理' : 'Forward',
                ),
                PilotSegmentItem(
                  icon: Icons.alt_route_rounded,
                  label: isZh ? '反向代理' : 'Reverse',
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_mode == RspProxyMode.forward) ...[
              PilotLabeledField(
                label: isZh ? '代理协议' : 'Protocol',
                child: PilotSegmentedBar(
                  compact: true,
                  selectedIndex: _forwardProtocol == 'socks' ? 1 : 0,
                  onChanged: (idx) {
                    setState(
                      () => _forwardProtocol = idx == 1 ? 'socks' : 'http',
                    );
                  },
                  items: const [
                    PilotSegmentItem(label: 'HTTP'),
                    PilotSegmentItem(label: 'SOCKS5'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              PilotAdaptiveRow(
                minWidth: 280,
                flexes: const [72, 28],
                children: [
                  PilotLabeledField(
                    label: isZh ? '代理主机' : 'Proxy host',
                    child: TextField(
                      controller: _forwardHostController,
                      style: tokens.tabularStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        hintText: '127.0.0.1',
                      ),
                      textInputAction: TextInputAction.next,
                    ),
                  ),
                  PilotLabeledField(
                    label: isZh ? '端口' : 'Port',
                    child: TextField(
                      controller: _forwardPortController,
                      style: tokens.tabularStyle(fontSize: 13),
                      decoration: const InputDecoration(hintText: '8080'),
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
            ] else if (_mode == RspProxyMode.reverse) ...[
              PilotLabeledField(
                label: isZh ? '反向代理 URL 前缀' : 'URL prefix',
                child: TextField(
                  controller: _reversePrefixController,
                  style: tokens.tabularStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: 'https://proxy.example/rsp',
                  ),
                  keyboardType: TextInputType.url,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isZh
                    ? '实际请求路径：前缀 / RSP 域名 / gsma/rsp2/es9plus / 接口名'
                    : 'Requests become: prefix / RSP host / gsma/rsp2/es9plus / endpoint',
                style: TextStyle(fontSize: 12, color: tokens.textSecondary),
              ),
            ] else
              Text(
                isZh
                    ? '写卡与通知上报将直接连接运营商 SM-DP+ / SM-DS 服务器。'
                    : 'RSP requests connect directly to the SM-DP+ or SM-DS host.',
                style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
              ),
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(9),
                decoration: tokens.semanticPillDecoration(
                  tokens.danger,
                  radius: tokens.smallRadius,
                ),
                child: Text(
                  _errorText!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tokens.danger,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final forwardHost = _forwardHostController.text.trim();
    final forwardPort = RspProxyConfig.parsePort(_forwardPortController.text);
    final reversePrefix = _reversePrefixController.text.trim();

    if (_mode == RspProxyMode.forward) {
      if (forwardHost.isEmpty) {
        setState(
          () => _errorText = isZh
              ? '请填写正向代理主机地址。'
              : 'Proxy host is required.',
        );
        return;
      }
      if (forwardPort == null) {
        setState(
          () => _errorText = isZh
              ? '代理端口必须是 1 - 65535 之间的整数。'
              : 'Proxy port must be 1-65535.',
        );
        return;
      }
    }

    if (_mode == RspProxyMode.reverse) {
      final uri = Uri.tryParse(reversePrefix);
      final valid =
          uri != null &&
          uri.hasScheme &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty;
      if (!valid) {
        setState(
          () => _errorText = isZh
              ? '请输入以 http:// 或 https:// 开头的完整反向代理 URL。'
              : 'Enter an absolute HTTP or HTTPS URL.',
        );
        return;
      }
    }

    await AppSettings().setRspProxyConfig(
      RspProxyConfig(
        mode: _mode,
        forwardProtocol: _forwardProtocol,
        forwardHost: forwardHost,
        forwardPort: forwardPort,
        reverseUrlPrefix: reversePrefix,
      ),
    );

    if (mounted) Navigator.of(context).pop();
  }
}

class _MssSliderDialog extends StatefulWidget {
  final AppSettings settings;
  const _MssSliderDialog({required this.settings});

  @override
  State<_MssSliderDialog> createState() => _MssSliderDialogState();
}

class _MssSliderDialogState extends State<_MssSliderDialog> {
  late int _value;

  @override
  void initState() {
    super.initState();
    _value = widget.settings.mss;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return SimpleDialogContainer(
      title: l10n.apduMaxSegmentSize,
      secondaryActionLabel: l10n.cancel,
      onSecondaryAction: () => Navigator.pop(context),
      primaryActionLabel: l10n.save,
      onPrimaryAction: () {
        widget.settings.setMss(_value);
        Navigator.pop(context);
      },
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.apduMaxSegmentSizeSubtitle,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Text(
                '$_value',
                style: tokens.tabularStyle(
                  fontSize: 24,
                  weight: FontWeight.w800,
                  color: tokens.primary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Slider(
              value: _value.toDouble(),
              min: 128,
              max: 255,
              divisions: 127,
              activeColor: tokens.primary,
              onChanged: (v) {
                setState(() {
                  _value = v.toInt();
                });
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _StorageCleanupDialog extends StatefulWidget {
  const _StorageCleanupDialog();

  @override
  State<_StorageCleanupDialog> createState() => _StorageCleanupDialogState();
}

class _StorageCleanupDialogState extends State<_StorageCleanupDialog> {
  final StorageMaintenanceService _service = StorageMaintenanceService();
  StorageUsageReport? _report;
  bool _loading = true;
  bool _cleaning = false;
  bool _clearLogs = true;
  bool _clearTemp = true;
  bool _clearIconsAndStatus = true;
  bool _compactDb = true;
  bool _clearSmsRelayHistory = false;
  bool _cleanupFailed = false;
  String? _resultSummary;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_loadReport());
  }

  Future<void> _loadReport() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });
    try {
      final rep = await _service.inspect();
      if (!mounted) return;
      setState(() {
        _report = rep;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _cleanupFailed = false;
          _errorMessage = '读取本地存储统计失败，可点击下方立即清理或重试。';
        });
      }
    }
  }

  Future<void> _runCleanup() async {
    setState(() {
      _cleaning = true;
      _cleanupFailed = false;
      _resultSummary = null;
      _errorMessage = null;
    });
    try {
      final res = await _service.clean(
        clearLogs: _clearLogs,
        clearTempFiles: _clearTemp,
        clearIconAndStatusCache: _clearIconsAndStatus,
        compactDatabase: _compactDb,
        clearSmsRelayHistory: _clearSmsRelayHistory,
      );
      final rep = await _service.inspect();
      if (!mounted) return;
      setState(() {
        _report = rep;
        _resultSummary =
            '清理完成：已释放 ${StorageUsageReport.formatBytes(res.reclaimedBytes)}'
            '（清理缓存/残余记录 ${res.purgedRows} 条，临时项 ${res.deletedTempFiles} 个），'
            '当前总占用 ${StorageUsageReport.formatBytes(res.afterBytes)}。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cleanupFailed = true;
        _errorMessage = '执行存储清理时发生异常，请关闭正在运行的读写任务后重试。';
      });
    } finally {
      if (mounted) setState(() => _cleaning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final rep = _report;
    final canClean =
        !_cleaning &&
        (_clearLogs ||
            _clearTemp ||
            _clearIconsAndStatus ||
            _compactDb ||
            _clearSmsRelayHistory);

    Widget buildCleanRow({
      required bool value,
      required ValueChanged<bool>? onChanged,
      required String title,
      required String subtitle,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: value ? tokens.surfaceActive : tokens.cockpitSurface,
            borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
            border: Border.all(
              color: value
                  ? tokens.borderActive.withValues(alpha: 0.72)
                  : tokens.borderSubtle,
              width: value ? 1.3 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: tokens.tabularStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              PilotSwitch(
                value: value,
                semanticLabel: title,
                onChanged: onChanged,
              ),
            ],
          ),
        ),
      );
    }

    return SimpleDialogContainer(
      title: '存储空间与缓存清理',
      maxWidth: 440,
      headerAction: TextButton.icon(
        onPressed: _cleaning
            ? null
            : () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const AppLogsPage(),
                  ),
                );
              },
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        icon: const Icon(Icons.article_outlined, size: 15),
        label: const Text('运行日志', style: TextStyle(fontSize: 12)),
      ),
      isLoading: _cleaning,
      secondaryActionLabel: '关闭',
      onSecondaryAction: _cleaning ? null : () => Navigator.of(context).pop(),
      primaryActionLabel: '立即清理',
      onPrimaryAction: canClean ? _runCleanup : null,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: LoadingSpinner(size: 28, color: tokens.primary),
                ),
              )
            else if (rep != null)
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.mediumRadius),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '当前本地占用：${StorageUsageReport.formatBytes(rep.totalFootprintBytes)}',
                      style: tokens.tabularStyle(
                        fontSize: 13.5,
                        weight: FontWeight.w800,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '• 数据库文件：${StorageUsageReport.formatBytes(rep.databaseBytes)}\n'
                      '• 临时文件与图片缓存：${StorageUsageReport.formatBytes(rep.tempCacheBytes)}\n'
                      '• 日志缓冲：内存 ${rep.inMemoryLogCount} 条 · 文件 ${StorageUsageReport.formatBytes(rep.logFileBytes)}',
                      style: tokens.tabularStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            buildCleanRow(
              value: _clearLogs,
              onChanged: _cleaning
                  ? null
                  : (v) => setState(() => _clearLogs = v),
              title: '清空应用日志与 VoWiFi 连接日志',
              subtitle: rep == null
                  ? '内存环形缓冲与会话日志文件'
                  : '内存 ${rep.inMemoryLogCount} 条 · 文件 ${StorageUsageReport.formatBytes(rep.logFileBytes)}',
            ),
            buildCleanRow(
              value: _clearTemp,
              onChanged: _cleaning
                  ? null
                  : (v) => setState(() => _clearTemp = v),
              title: '清理临时文件与网络图片缓存',
              subtitle: rep == null
                  ? '扫码选图临时副本与图片缓存'
                  : '当前 ${StorageUsageReport.formatBytes(rep.tempCacheBytes)}',
            ),
            buildCleanRow(
              value: _clearIconsAndStatus,
              onChanged: _cleaning
                  ? null
                  : (v) => setState(() => _clearIconsAndStatus = v),
              title: '清理运营商图标与卡片状态缓存',
              subtitle: rep == null
                  ? '下次联网自动按需重新缓存'
                  : '图标 ${rep.cachedIconCount} 个 · 状态缓存 ${rep.cachedStatusCount} 条',
            ),
            buildCleanRow(
              value: _compactDb,
              onChanged: _cleaning
                  ? null
                  : (v) => setState(() => _compactDb = v),
              title: '物理清除已删残余并压缩数据库 (VACUUM)',
              subtitle: rep == null
                  ? '释放 SQLite 闲置页与 WAL 日志体积'
                  : '待回收已删残余 ${rep.softDeletedRecordCount} 条',
            ),
            if (PlatformX.isAndroid)
              buildCleanRow(
                value: _clearSmsRelayHistory,
                onChanged: _cleaning
                    ? null
                    : (v) => setState(() => _clearSmsRelayHistory = v),
                title: '同时清空短信转发历史记录（可选）',
                subtitle: '仅清空历史列表，保留 Bot / Webhook 配置',
              ),
            const SizedBox(height: 6),
            Text(
              '安全说明：清理操作不会删除任何 eSIM 卡片、别名标签、未启用 LPA 卡片库、保号账本、服务绑定台账或未删除的 VoWiFi 短信/通话记录。',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: tokens.textTertiary,
              ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: tokens.semanticPillDecoration(
                  tokens.danger,
                  radius: tokens.smallRadius + 1,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: tokens.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: tokens.danger,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _cleaning
                          ? null
                          : (_cleanupFailed ? _runCleanup : _loadReport),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('重试', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ],
            if (_resultSummary != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: tokens.semanticPillDecoration(
                  tokens.success,
                  radius: tokens.smallRadius + 1,
                ),
                child: Text(
                  _resultSummary!,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: tokens.success,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
