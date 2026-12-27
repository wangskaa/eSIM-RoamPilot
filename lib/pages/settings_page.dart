import 'dart:async';
import 'package:flutter/material.dart';
import '../settings/app_settings.dart';
import '../plugins/plugin_base.dart';
import '../plugins/plugin_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';
import '../widgets/glass/glass_surface.dart';
import 'dart:io' as io;
import 'package:path/path.dart' as path;
import '../services/card_ledger_service.dart';
import '../services/database_service.dart';
import '../services/rsp_proxy_config.dart';
import '../services/storage_maintenance_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import 'notification_history_page.dart';
import 'settings/aid_settings_page.dart';
import 'settings/notifications_settings_page.dart';
import 'settings/stats_settings_page.dart';
import 'settings/display_settings_page.dart';
import 'settings/redaction_settings_page.dart';
import 'settings/reader_types_settings_page.dart';
import 'settings/ble_devices_settings_page.dart';
import 'app_logs_page.dart';
import 'adb_bridge_connect_page.dart';
import 'settings/tags_and_reminders_page.dart';
import 'card_tools_hub_page.dart';

import '../l10n/app_localizations.dart';
import '../utils/platform_adapter.dart';
import '../utils/imei_codec.dart';
import '../services/update_service.dart';
import '../utils/update_utils.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  Widget _buildAdaptiveDropdown<T>({
    required BuildContext context,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required Function(T?) onChanged,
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
          constraints: const BoxConstraints(minHeight: 42),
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
                              : FontWeight.w500,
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

  Widget _normalizeSettingIcon(BuildContext context, Widget rawIcon) {
    final tokens = PilotThemeTokens.of(context);
    if (rawIcon is Container && rawIcon.child is Icon) {
      final inner = rawIcon.child! as Icon;
      final rawColor = inner.color;
      final iconData = inner.icon ?? Icons.tune_rounded;
      final isDanger =
          rawColor == Colors.red ||
          rawColor == Colors.redAccent ||
          iconData == Icons.delete_forever ||
          iconData == Icons.delete_forever_outlined ||
          iconData == Icons.delete_outline ||
          iconData == Icons.restore;
      final isRose =
          rawColor == Colors.pink ||
          rawColor == Colors.pinkAccent ||
          iconData == Icons.visibility_off_outlined ||
          iconData == Icons.privacy_tip_outlined;
      final isViolet =
          rawColor == Colors.purple ||
          rawColor == Colors.deepPurple ||
          rawColor == Colors.purpleAccent ||
          iconData == Icons.palette_outlined ||
          iconData == Icons.palette_rounded;
      final isSuccess =
          rawColor == Colors.green || rawColor == Colors.lightGreen;
      final isGold =
          rawColor == Colors.amber ||
          rawColor == Colors.amber.shade800 ||
          rawColor == Colors.orange ||
          rawColor == Colors.deepOrange ||
          rawColor == Colors.brown;
      final isTeal = rawColor == Colors.teal;
      final isCyan =
          rawColor == Colors.cyan ||
          rawColor == Colors.lightBlue ||
          rawColor == Colors.blueAccent;
      final isSlate = rawColor == Colors.blueGrey || rawColor == Colors.grey;
      final isInfo = rawColor == Colors.blue;
      final Color tone = isDanger
          ? tokens.danger
          : isRose
          ? tokens.rose
          : isViolet
          ? tokens.violet
          : isSuccess
          ? tokens.success
          : isGold
          ? tokens.gold
          : isTeal
          ? tokens.secondary
          : isCyan
          ? tokens.cyan
          : isSlate
          ? tokens.slate
          : isInfo
          ? tokens.info
          : (rawColor != null && rawColor != Colors.indigo
                ? tokens.clampReadableAccent(rawColor)
                : tokens.primary);
      final normalizedGlyph = switch (iconData) {
        Icons.history => Icons.history_rounded,
        Icons.language => Icons.language_rounded,
        Icons.light_mode => Icons.light_mode_rounded,
        Icons.dark_mode => Icons.dark_mode_rounded,
        Icons.settings_ethernet => Icons.settings_ethernet_rounded,
        Icons.power_settings_new => Icons.power_settings_new_rounded,
        Icons.nfc => Icons.nfc_rounded,
        Icons.code => Icons.code_rounded,
        Icons.terminal => Icons.terminal_rounded,
        Icons.receipt_long => Icons.receipt_long_rounded,
        Icons.update => Icons.update_rounded,
        Icons.info_outline => Icons.info_outline_rounded,
        _ => iconData,
      };
      return PilotIconBox(
        icon: normalizedGlyph,
        tone: tone,
        size: 36,
        iconSize: 18,
      );
    }
    return rawIcon;
  }

  Widget _buildResponsiveTile(
    BuildContext context, {
    required Widget icon,
    required String title,
    String? subtitle,
    required Widget child,
    VoidCallback? onTap,
    required double screenWidth,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 13,
    ),
  }) {
    final tokens = PilotThemeTokens.of(context);
    final showIcon = screenWidth >= 300;
    final isVertical = screenWidth < 300;
    final styledIcon = _normalizeSettingIcon(context, icon);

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
                        if (showIcon) ...[styledIcon, const SizedBox(width: 14)],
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
                      ],
                    ),
                    const SizedBox(height: 10),
                    Align(alignment: Alignment.centerRight, child: child),
                  ],
                )
              : Row(
                  children: [
                    if (showIcon) ...[styledIcon, const SizedBox(width: 14)],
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
                    const SizedBox(width: 10),
                    child,
                  ],
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final l10n = AppLocalizations.of(context)!;
        return StyledHeaderScaffold(
          title: l10n.settingsTitle,
          subtitle: AppSettings().versionDisplay,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              // "for every 450px add 1 more column"
              final int colCount = (width / 450).floor().clamp(1, 10);

              // Define all sections in order
              final List<Widget> allSections = [
                _buildSection(
                  context,
                  title: l10n.appearance,
                  children: [
                    _buildLanguageSelector(context, width),
                    _buildThemeSwitcher(context, width),
                    _buildResponsiveTile(
                      context,
                      screenWidth: width,
                      icon: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.purple.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.palette_outlined,
                          size: 20,
                          color: Colors.purple,
                        ),
                      ),
                      title: l10n.displaySettings,
                      subtitle: l10n.appearanceSubtitle,
                      child: Icon(
                        Icons.chevron_right_rounded,
                        color: AppTheme.onSurfaceVerySubtle(context),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const DisplaySettingsPage(),
                        ),
                      ),
                    ),
                    _buildResponsiveTile(
                      context,
                      screenWidth: width,
                      icon: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.visibility_off_outlined,
                          size: 20,
                          color: Colors.red,
                        ),
                      ),
                      title: Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                          ? '隐私脱敏细项'
                          : 'Redaction',
                      subtitle: Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                          ? '配置卡片列表、通知与日志中的标识符脱敏策略'
                          : 'Control on-screen privacy for profile data',
                      child: Icon(
                        Icons.chevron_right_rounded,
                        color: AppTheme.onSurfaceVerySubtle(context),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const RedactionSettingsPage(),
                        ),
                      ),
                    ),
                  ],
                ),
                _buildNotificationsSection(context, width),
                _buildTagsAndRemindersLink(context, width),
                _buildSection(
                  context,
                  title: l10n.connectivity,
                  children: [
                    _buildReaderTypesLink(context, width),
                    _buildBleDevicesLink(context, width),
                    if (PlatformX.isAndroid && AppSettings().rootDetected)
                      _buildOtBridgeHintTile(context, width),
                    if (PlatformX.isAndroid)
                      _buildAdbBridgeTile(context, width),
                    for (final toggle in PluginManager().settingsToggles(
                      context,
                    ))
                      _buildPluginToggle(context, width, toggle),
                  ],
                ),
                _buildSection(
                  context,
                  title: l10n.transport,
                  children: [
                    _buildLoadProfileIconsSwitcher(context, width),
                    _buildRspProxyTile(context, width),
                    _buildStrictSmdpTlsSwitcher(context, width),
                    _buildManageAidsLink(context, width),
                    if (AppSettings().developerModeEnabled) ...[
                      _buildDisableRefreshFlagsSwitcher(context, width),
                      _buildMssSlider(context, width),
                    ],
                  ],
                ),
                _buildSection(
                  context,
                  title: l10n.analytics,
                  children: [_buildStatsLink(context, width)],
                ),
                _buildSection(
                  context,
                  title: l10n.downloadProfile,
                  children: [_buildImeiSelector(context, width)],
                ),
                _buildSection(
                  context,
                  title: l10n.database,
                  children: [
                    _buildExportDatabase(context, width),
                    _buildImportDatabase(context, width),
                    _buildStorageCleanupTile(context, width),
                    if (AppSettings().developerModeEnabled)
                      _buildResetDatabase(context, width),
                    if (PlatformX.isWindows ||
                        PlatformX.isMacOS ||
                        PlatformX.isLinux)
                      _buildOpenDatabaseFolder(context, width),
                  ],
                ),
                _buildSection(
                  context,
                  title: l10n.developer,
                  children: [
                    _buildDeveloperModeSwitcher(context, width),
                    if (AppSettings().developerModeEnabled) ...[
                      _buildDecodeAsn1Switcher(context, width),
                      _buildLogConsoleSwitcher(context, width),
                      _buildLogsLink(context, width),
                    ],
                  ],
                ),
                _buildSection(
                  context,
                  title: l10n.about,
                  children: [
                    _buildVersionTile(context, width),
                    _buildUpdateCheckSwitcher(context, width),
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
                mainAxisSpacing: 20,
                crossAxisSpacing: 20,
                itemCount: allSections.length,
                itemBuilder: (context, index) {
                  return allSections[index];
                },
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSection(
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
              if (i < children.length - 1) _buildDivider(context),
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

  Widget _buildNotificationsSection(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildSection(
      context,
      title: l10n.notifications,
      children: [
        if (AppSettings().developerModeEnabled)
          _buildResponsiveTile(
            context,
            screenWidth: screenWidth,
            icon: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.blue.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.notifications_active_outlined,
                size: 20,
                color: Colors.blue,
              ),
            ),
            title: l10n.notificationSettings,
            subtitle: l10n.notificationSettingsSubtitle,
            child: Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.onSurfaceVerySubtle(context),
            ),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => const NotificationSettingsPage(),
              ),
            ),
          ),
        _buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          icon: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blueAccent.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.history,
              size: 20,
              color: Colors.blueAccent,
            ),
          ),
          title: l10n.notificationHistory,
          subtitle: l10n.notificationHistorySubtitle,
          child: Icon(
            Icons.chevron_right_rounded,
            color: AppTheme.onSurfaceVerySubtle(context),
          ),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const NotificationHistoryPage(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTagsAndRemindersLink(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;

    return _buildSection(
      context,
      title: l10n.tagsAndReminders,
      children: [
        _buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          icon: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blue.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.label_outline_rounded,
              size: 20,
              color: Colors.blue,
            ),
          ),
          title: l10n.tagsAndReminders,
          subtitle: l10n.manageTagsAndRemindersSubtitle,
          child: Icon(
            Icons.chevron_right_rounded,
            color: AppTheme.onSurfaceVerySubtle(context),
          ),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const TagsAndRemindersPage(),
            ),
          ),
        ),
        _buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          icon: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.teal.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.widgets_outlined,
              size: 20,
              color: Colors.teal,
            ),
          ),
          title: '卡务与离线工具箱',
          subtitle: 'Wi-Fi 通话控制台、未启用 LPA 卡片库、保号账本、服务绑定台账、MCC-MNC/APN/容量查询',
          child: Icon(
            Icons.chevron_right_rounded,
            color: AppTheme.onSurfaceVerySubtle(context),
          ),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const CardToolsHubPage(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDivider(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Divider(height: 1, indent: 68, color: tokens.borderSubtle);
  }

  Widget _buildLanguageSelector(BuildContext context, double screenWidth) {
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

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.purple.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.language, size: 20, color: Colors.purple),
      ),
      title: l10n.language,
      child: _buildAdaptiveDropdown<String>(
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

  Widget _buildAdbBridgeTile(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blueGrey.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.usb_rounded, size: 20, color: Colors.blueGrey),
      ),
      title: l10n.adbBridgeTitle,
      subtitle: l10n.adbBridgeSubtitle,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AdbBridgeConnectPage()),
      ),
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
    );
  }

  Widget _buildOtBridgeHintTile(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final subtitle = isZh
        ? (settings.nbridgeProviderAvailable
              ? '已检测到 Root：OTBridge 已就绪，支持 Telephony 与 OMAPI ARA-M 直通'
              : '已检测到 Root：可配合 OTBridge 启用 Telephony 支持并绕过 OMAPI ARA-M 限制')
        : (settings.nbridgeProviderAvailable
              ? 'Root detected. OTBridge is available for Telephony support and OMAPI ARA-M bypass.'
              : 'Root detected. OTBridge can be used to enable Telephony support and bypass OMAPI ARA-M restrictions.');

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.12),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.shield_outlined, size: 20, color: Colors.green),
      ),
      title: isZh ? 'OTBridge 特权桥接' : 'OTBridge',
      subtitle: subtitle,
      child: Icon(
        settings.nbridgeProviderAvailable
            ? Icons.check_circle_outline
            : Icons.info_outline,
        color: settings.nbridgeProviderAvailable
            ? Colors.green
            : AppTheme.onSurfaceVerySubtle(context),
      ),
    );
  }

  Widget _buildThemeSwitcher(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    IconData getThemeIcon(ThemeMode mode) {
      switch (mode) {
        case ThemeMode.system:
          return Icons.brightness_auto_rounded;
        case ThemeMode.light:
          return Icons.light_mode;
        case ThemeMode.dark:
          return Icons.dark_mode;
      }
    }

    Color getThemeColor(ThemeMode mode) {
      switch (mode) {
        case ThemeMode.system:
          return Colors.blue;
        case ThemeMode.light:
          return Colors.orange;
        case ThemeMode.dark:
          return Colors.amber;
      }
    }

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: getThemeColor(settings.themeMode).withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(
          getThemeIcon(settings.themeMode),
          size: 20,
          color: getThemeColor(settings.themeMode),
        ),
      ),
      title: l10n.darkMode,
      child: _buildAdaptiveDropdown<ThemeMode>(
        context: context,
        value: settings.themeMode,
        items: [
          DropdownMenuItem(value: ThemeMode.system, child: Text(l10n.system)),
          DropdownMenuItem(value: ThemeMode.light, child: Text(l10n.light)),
          DropdownMenuItem(value: ThemeMode.dark, child: Text(l10n.dark)),
        ],
        onChanged: (mode) {
          if (mode != null) settings.setThemeMode(mode);
        },
      ),
      onTap: () => settings.toggleDarkMode(),
    );
  }

  // ignore: unused_element
  Widget _buildThemeTypeSwitcher(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.indigo.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.color_lens_outlined,
          size: 20,
          color: Colors.indigo,
        ),
      ),
      title: l10n.themeStyle,
      subtitle: l10n.themeStyleSubtitle,
      child: _buildAdaptiveDropdown<AppThemeType>(
        context: context,
        value: settings.themeType,
        items: [
          DropdownMenuItem(
            value: AppThemeType.custom,
            child: Text(l10n.customDesign),
          ),
          DropdownMenuItem(
            value: AppThemeType.stock,
            child: Text(l10n.stockMD3),
          ),
        ],
        onChanged: (type) {
          if (type != null) settings.setThemeType(type);
        },
      ),
    );
  }

  Widget _buildLoadProfileIconsSwitcher(
    BuildContext context,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.image_rounded, size: 20, color: Colors.orange),
      ),
      title: l10n.loadProfileIcons,
      subtitle: l10n.loadProfileIconsSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.loadProfileIcons,
        (v) => settings.setLoadProfileIcons(v),
      ),
      onTap: () => settings.setLoadProfileIcons(!settings.loadProfileIcons),
    );
  }

  Widget _buildRspProxyTile(BuildContext context, double screenWidth) {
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

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.teal.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.hub_outlined, size: 20, color: Colors.teal),
      ),
      title: isZh ? 'RSP 写卡网络代理' : 'RSP proxy',
      subtitle: subLabel,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: isZh ? '取消' : 'Cancel',
        barrierColor: Colors.black.withValues(alpha: 0.62),
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (context, anim1, anim2) => const _RspProxyDialog(),
      ),
    );
  }

  Widget _buildStrictSmdpTlsSwitcher(
    BuildContext context,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final strictOn = settings.strictSmdpTlsVerification;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: PilotIconBox(
        icon: strictOn
            ? Icons.verified_user_rounded
            : Icons.verified_user_outlined,
        tone: tokens.secondary,
        size: 36,
        iconSize: 18,
      ),
      title: l10n.strictSmdpTlsTitle,
      subtitle: l10n.strictSmdpTlsSubtitle,
      child: _buildCustomSwitch(
        context,
        strictOn,
        (v) => settings.setStrictSmdpTlsVerification(v),
      ),
      onTap: () => settings.setStrictSmdpTlsVerification(!strictOn),
    );
  }

  // ignore: unused_element
  Widget _buildForceDeviceDropdownSwitcher(
    BuildContext context,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blue.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.arrow_drop_down_circle_outlined,
          size: 20,
          color: Colors.blue,
        ),
      ),
      title: l10n.forceDeviceDropdown,
      subtitle: l10n.forceDeviceDropdownSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.forceDeviceDropdown,
        (v) => settings.setForceDeviceDropdown(v),
      ),
      onTap: () =>
          settings.setForceDeviceDropdown(!settings.forceDeviceDropdown),
    );
  }

  // ignore: unused_element
  Widget _buildNotificationHistoryLink(
    BuildContext context,
    double screenWidth,
  ) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isGlass = AppSettings().enableGlassUi;

    final card = Container(
      decoration: BoxDecoration(
        color: isGlass
            ? Colors.white.withValues(alpha: 0.04)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: isGlass
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: theme.brightness == Brightness.dark ? 0.3 : 0.04,
                  ),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: _buildResponsiveTile(
        context,
        screenWidth: screenWidth,
        icon: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.blueAccent.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.history, size: 20, color: Colors.blueAccent),
        ),
        title: l10n.notificationHistory,
        subtitle: l10n.notificationHistorySubtitle,
        child: Icon(
          Icons.chevron_right_rounded,
          color: AppTheme.onSurfaceVerySubtle(context),
        ),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const NotificationHistoryPage(),
          ),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 20,
        ), // Reuse styles
      ),
    );
    return isGlass ? GlassSurface(radius: 20, child: card) : card;
  }

  Widget _buildCustomSwitch(
    BuildContext context,
    bool value,
    Function(bool) onChanged, {
    bool enabled = true,
  }) {
    return PilotSwitch(value: value, onChanged: enabled ? onChanged : null);
  }

  Widget _buildMssSlider(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.deepPurple.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.settings_ethernet,
          size: 20,
          color: Colors.deepPurple,
        ),
      ),
      title: l10n.apduMaxSegmentSize,
      subtitle: "${l10n.apduMaxSegmentSizeSubtitle} (${settings.mss})",
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () {
        showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: l10n.cancel,
          barrierColor: Colors.black.withValues(alpha: 0.62),
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (context, anim1, anim2) =>
              _MssSliderDialog(settings: settings),
        );
      },
    );
  }

  Widget _buildDisableRefreshFlagsSwitcher(
    BuildContext context,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.power_settings_new,
          size: 20,
          color: Colors.redAccent,
        ),
      ),
      title: l10n.disableRefreshFlags,
      subtitle: l10n.disableRefreshFlagsSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.disableRefreshFlags,
        (v) => settings.setDisableRefreshFlags(v),
      ),
      onTap: () =>
          settings.setDisableRefreshFlags(!settings.disableRefreshFlags),
    );
  }

  // ignore: unused_element
  Widget _buildEstimateProfileSizeSwitcher(
    BuildContext context,
    double screenWidth,
  ) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.analytics_outlined,
          size: 20,
          color: Colors.amber,
        ),
      ),
      title: l10n.estimateProfileSize,
      subtitle: l10n.estimateProfileSizeSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.estimateProfileSize,
        (v) => settings.setEstimateProfileSize(v),
      ),
      onTap: () =>
          settings.setEstimateProfileSize(!settings.estimateProfileSize),
    );
  }

  // ignore: unused_element
  Widget _buildSizeUnitSelector(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    final Map<String, String> options = {
      "settings_item_unit_b": "Bytes",
      "settings_item_unit_kb": "kB (1,000 Bytes)",
      "settings_item_unit_kib": "kiB (1,024 Bytes)",
      "settings_item_unit_adaptive_si": "B / kB Adaptive",
      "settings_item_unit_adaptive_bi": "B / kiB Adaptive",
    };

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blueGrey.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.data_usage_rounded, size: 20, color: Colors.blueGrey),
      ),
      title: l10n.sizeDisplayUnit,
      subtitle: l10n.sizeDisplayUnitSubtitle,
      child: _buildAdaptiveDropdown<String>(
        context: context,
        value: settings.sizeUnit,
        items: options.entries
            .map(
              (entry) =>
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            )
            .toList(),
        onChanged: (newValue) {
          if (newValue != null) {
            settings.setSizeUnit(newValue);
          }
        },
      ),
    );
  }

  // ignore: unused_element
  Widget _buildPhoneFormatSelector(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    final Map<PhoneFormatStrategy, String> options = {
      PhoneFormatStrategy.internationalOnly: "E.164 Int'l Only",
      PhoneFormatStrategy.internationalAndMobile: "Int'l & Mobile",
      PhoneFormatStrategy.internationalAndAll: "Int'l & National",
      PhoneFormatStrategy.off: "Off",
    };

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.phone_iphone_rounded, size: 20, color: Colors.green),
      ),
      title: l10n.phoneFormat,
      subtitle: l10n.phoneFormatSubtitle,
      child: _buildAdaptiveDropdown<PhoneFormatStrategy>(
        context: context,
        value: settings.phoneFormatStrategy,
        items: options.entries
            .map(
              (entry) =>
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            )
            .toList(),
        onChanged: (newValue) {
          if (newValue != null) {
            settings.setPhoneFormatStrategy(newValue);
          }
        },
      ),
    );
  }

  Widget _buildDeveloperModeSwitcher(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.purple.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.terminal_rounded,
          size: 20,
          color: Colors.purple,
        ),
      ),
      title: l10n.developerMode,
      subtitle: l10n.developerModeSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.developerModeEnabled,
        (v) => settings.setDeveloperModeEnabled(v),
      ),
      onTap: () =>
          settings.setDeveloperModeEnabled(!settings.developerModeEnabled),
    );
  }

  Widget _buildStorageCleanupTile(BuildContext context, double screenWidth) {
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.cleaning_services_outlined,
          size: 20,
          color: Colors.amber.shade800,
        ),
      ),
      title: '存储空间与日志缓存清理',
      subtitle: '清理运行日志、临时缓存、运营商图标缓存并压缩 SQLite 数据库体积（不影响卡片与账本数据）',
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '关闭',
        barrierColor: Colors.black.withValues(alpha: 0.62),
        transitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, anim1, anim2) => const _StorageCleanupDialog(),
      ),
    );
  }

  Widget _buildExportDatabase(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blueGrey.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.save_alt_rounded,
          size: 20,
          color: Colors.blueGrey,
        ),
      ),
      title: l10n.exportDatabase,
      subtitle: l10n.exportDatabaseSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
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
            // Mobile file providers consume [bytes] themselves. Desktop
            // pickers return a normal path and leave writing to the app.
            if (!PlatformX.isMobile) {
              await io.File(outputPath).writeAsBytes(bytes, flush: true);
            }

            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(l10n.exportSuccess(outputPath))),
              );
            }
          }
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l10n.exportFailed(e.toString()))),
            );
          }
        }
      },
    );
  }

  Widget _buildImportDatabase(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blue.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.file_download_outlined,
          size: 20,
          color: Colors.blue,
        ),
      ),
      title: l10n.importDatabase,
      subtitle: l10n.importDatabaseSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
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
                barrierColor: Colors.black.withValues(alpha: 0.62),
                transitionDuration: const Duration(milliseconds: 180),
                pageBuilder: (dialogCtx, anim1, anim2) {
                  final tokens = PilotThemeTokens.of(dialogCtx);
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
                          color: tokens.textSecondary,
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
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l10n.importFailed(e.toString()))),
            );
          }
        }
      },
    );
  }

  Widget _buildResetDatabase(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.red.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.delete_forever_outlined,
          size: 20,
          color: Colors.red,
        ),
      ),
      title: l10n.resetDatabase,
      subtitle: l10n.resetDatabaseSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () async {
        if (context.mounted) {
          final confirmed = await showGeneralDialog<bool>(
            context: context,
            barrierDismissible: true,
            barrierLabel: l10n.cancel,
            barrierColor: Colors.black.withValues(alpha: 0.62),
            transitionDuration: const Duration(milliseconds: 180),
            pageBuilder: (dialogCtx, anim1, anim2) {
              final tokens = PilotThemeTokens.of(dialogCtx);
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
                    l10n.resetDatabaseContent,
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
            await DatabaseService().resetDatabase();
            await CardLedgerService().warmCache();
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(l10n.success)));
            }
          }
        }
      },
    );
  }

  Widget _buildOpenDatabaseFolder(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.folder_open_rounded,
          size: 20,
          color: Colors.green,
        ),
      ),
      title: l10n.openDatabaseFolder,
      subtitle: l10n.openDatabaseFolderSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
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

          // Get the directory containing the database file
          final dbDirectory = path.dirname(dbPath);
          final directory = io.Directory(dbDirectory);

          if (!directory.existsSync()) {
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

          // Open folder using platform-specific commands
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
                  isZh
                      ? '打开数据库目录失败：$e'
                      : 'Failed to open database folder: $e',
                ),
              ),
            );
          }
        }
      },
    );
  }

  Widget _buildManageAidsLink(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.teal.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.nfc, size: 20, color: Colors.teal),
      ),
      title: l10n.manageIsdR,
      subtitle: l10n.manageIsdRSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const AidSettingsPage()),
      ),
    );
  }

  Widget _buildStatsLink(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.teal.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.analytics_outlined,
          size: 20,
          color: Colors.teal,
        ),
      ),
      title: l10n.nekokoCloud,
      subtitle: l10n.nekokoCloudSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const StatsSettingsPage()),
      ),
    );
  }

  Widget _buildDecodeAsn1Switcher(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.green.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.code, size: 20, color: Colors.green),
      ),
      title: l10n.decodeAsn1,
      subtitle: l10n.decodeAsn1Subtitle,
      child: _buildCustomSwitch(
        context,
        settings.decodeAsn1,
        (v) => settings.setDecodeAsn1(v),
      ),
      onTap: () => settings.setDecodeAsn1(!settings.decodeAsn1),
    );
  }

  Widget _buildLogConsoleSwitcher(BuildContext context, double screenWidth) {
    final settings = AppSettings();

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blueGrey.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.terminal, size: 20, color: Colors.blueGrey),
      ),
      title: Localizations.localeOf(context).languageCode.startsWith('zh')
          ? '实时日志浮窗'
          : 'Log console',
      subtitle: Localizations.localeOf(context).languageCode.startsWith('zh')
          ? '在首页卡片列表下方展示实时运行日志流'
          : 'Show a live log tail under the profile list',
      child: _buildCustomSwitch(
        context,
        settings.showLogConsole,
        (v) => settings.setShowLogConsole(v),
      ),
      onTap: () => settings.setShowLogConsole(!settings.showLogConsole),
    );
  }

  Widget _buildLogsLink(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.brown.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.receipt_long, size: 20, color: Colors.brown),
      ),
      title: l10n.viewAppLogs,
      subtitle: l10n.viewAppLogsSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const AppLogsPage()),
      ),
    );
  }

  Widget _buildReaderTypesLink(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.indigo.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.devices_rounded,
          size: 20,
          color: Colors.indigo,
        ),
      ),
      title: l10n.readerTypes,
      subtitle: l10n.readerTypesSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => const ReaderTypesSettingsPage(),
        ),
      ),
    );
  }

  Widget _buildBleDevicesLink(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.indigo.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.bluetooth_connected_rounded,
          size: 20,
          color: Colors.indigo,
        ),
      ),
      title: l10n.savedBleDevices,
      subtitle: l10n.savedBleDevicesSubtitle,
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const BleDevicesSettingsPage()),
      ),
    );
  }

  Widget _buildPluginToggle(
    BuildContext context,
    double screenWidth,
    PluginSettingsToggle toggle,
  ) {
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: toggle.color.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: Icon(toggle.icon, size: 20, color: toggle.color),
      ),
      title: toggle.title,
      subtitle: toggle.subtitle,
      child: _buildCustomSwitch(
        context,
        toggle.value,
        (value) => _applyPluginToggle(context, toggle, value),
      ),
      onTap: () => _applyPluginToggle(context, toggle, !toggle.value),
    );
  }

  Future<void> _applyPluginToggle(
    BuildContext context,
    PluginSettingsToggle toggle,
    bool enabled,
  ) async {
    // The page rebuilds from the settings the plugin changes.
    await toggle.onChanged(context, enabled);
  }

  Widget _buildUpdateCheckSwitcher(BuildContext context, double screenWidth) {
    final l10n = AppLocalizations.of(context)!;
    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blue.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.update, size: 20, color: Colors.blue),
      ),
      title: l10n.checkUpdates,
      subtitle: l10n.checkUpdatesSubtitle,
      child: _buildCustomSwitch(
        context,
        AppSettings().enableUpdateCheck,
        (val) => AppSettings().setEnableUpdateCheck(val),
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

  Widget _buildImeiSelector(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return FutureBuilder<String>(
      future: settings.getDisplayedImeiDigits(),
      builder: (context, snapshot) {
        final imeiDigits = snapshot.data ?? '........';

        return _buildResponsiveTile(
          context,
          screenWidth: screenWidth,
          icon: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blueGrey.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.fingerprint_rounded,
              size: 20,
              color: Colors.blueGrey,
            ),
          ),
          title: l10n.deviceImei,
          subtitle: l10n.deviceImeiSubtitle,
          child: Builder(
            builder: (context) {
              final tokens = PilotThemeTokens.of(context);
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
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
              );
            },
          ),
          onTap: () => _showImeiEditDialog(context, imeiDigits),
        );
      },
    );
  }

  void _showImeiEditDialog(BuildContext context, String currentTac) {
    final controller = TextEditingController(text: currentTac);
    final l10n = AppLocalizations.of(context)!;

    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.cancel,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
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
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                PilotLabeledField(
                  label: l10n.imeiDigits,
                  child: TextField(
                    controller: controller,
                    autofocus: true,
                    style: tokens.monoStyle(fontSize: 13.5),
                    maxLength: 15,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      hintText: defaultDeviceTac,
                      suffixIcon: IconButton(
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

  Widget _buildVersionTile(BuildContext context, double screenWidth) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;

    return _buildResponsiveTile(
      context,
      screenWidth: screenWidth,
      icon: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.blue.withValues(alpha: 0.1),
          shape: BoxShape.circle,
        ),
        child: const Icon(Icons.info_outline, size: 20, color: Colors.blue),
      ),
      title: "${l10n.version} / ${l10n.build}",
      subtitle: "${settings.version} build ${settings.buildNumber}",
      child: Icon(
        Icons.chevron_right,
        color: AppTheme.onSurfaceVerySubtle(context),
      ),
      onTap: () {
        final isZh = Localizations.localeOf(
          context,
        ).languageCode.startsWith('zh');
        showGeneralDialog<void>(
          context: context,
          barrierDismissible: true,
          barrierLabel: l10n.ok,
          barrierColor: Colors.black.withValues(alpha: 0.62),
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (dialogContext, anim1, anim2) {
            final tokens = PilotThemeTokens.of(dialogContext);
            return SimpleDialogContainer(
              title: isZh ? '构建版本信息' : 'Build Information',
              primaryActionLabel: l10n.ok,
              onPrimaryAction: () => Navigator.pop(dialogContext),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.mediumRadius),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${isZh ? '软件版本' : 'Version'}: ${settings.version}',
                        style: tokens.tabularStyle(
                          fontSize: 13,
                          weight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${isZh ? '构建编号' : 'Build'}: ${settings.buildNumber}',
                        style: tokens.tabularStyle(
                          fontSize: 13,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        '${isZh ? '提交指纹' : 'Commit'}: ${settings.commitHash}',
                        style: tokens.monoStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 68,
                    child: PilotLabeledField(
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
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 32,
                    child: PilotLabeledField(
                      label: isZh ? '端口' : 'Port',
                      child: TextField(
                        controller: _forwardPortController,
                        style: tokens.tabularStyle(fontSize: 13),
                        decoration: const InputDecoration(hintText: '8080'),
                        keyboardType: TextInputType.number,
                      ),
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

  bool _cleanupFailed = false;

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
