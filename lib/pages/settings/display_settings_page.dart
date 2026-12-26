import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/platform_adapter.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/styled_header_scaffold.dart';

class DisplaySettingsPage extends StatelessWidget {
  const DisplaySettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final l10n = AppLocalizations.of(context)!;
        return StyledHeaderScaffold(
          title: l10n.displaySettings,
          subtitle: '钛金座舱视觉 · 明暗双模 · 等宽数值排版',
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              final int colCount = (width / 460).floor().clamp(1, 10);
              final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

              final List<Widget> sections = [
                _buildTitaniumAppearanceHero(context),
                _buildSection(
                  context,
                  title: l10n.general,
                  children: [
                    _buildCompactCardSwitcher(context),
                    _buildThemeTypeSwitcher(context),
                    if (PlatformX.isMobile)
                      _buildForceDeviceDropdownSwitcher(context),
                    _buildUseWaterfallLayoutSwitcher(context),
                    _buildEnableBrowserSwitcher(context),
                    _buildSizeUnitSelector(context),
                    _buildEstimateProfileSizeSwitcher(context),
                    _buildUseNekokoIconsSwitcher(context),
                    _buildPhoneFormatSelector(context),
                  ],
                ),
                _buildSection(
                  context,
                  title: l10n.ui,
                  children: [
                    _buildAutoLoadSwitcher(context),
                    _buildShowProfileSearchSwitcher(context),
                  ],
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

  Widget _buildTitaniumAppearanceHero(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    final selectedIdx = switch (settings.themeMode) {
      ThemeMode.system => 0,
      ThemeMode.light => 1,
      ThemeMode.dark => 2,
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: tokens.heroCardGradient,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.borderActive, width: 1.4),
        boxShadow: [
          BoxShadow(
            color: tokens.primarySolid.withValues(
              alpha: tokens.isDark ? 0.14 : 0.06,
            ),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              EuiccGoldChipIcon(size: 30, active: true, tint: tokens.primary),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TITANIUM COCKPIT',
                      style: tokens.tabularStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: tokens.primary,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '钛金座舱 · 精工明暗双模',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: tokens.textPrimary,
                        letterSpacing: -0.25,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: tokens.semanticPillDecoration(
                  tokens.primary,
                  radius: 6,
                ),
                child: Text(
                  'WCAG AAA',
                  style: tokens.tabularStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: tokens.primary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '日间陶瓷白钛提供 16.5:1 户外阳光高对比可读性；夜间黑曜暗钛遵循 90-8-2 航空暗舱色律，消除杂色光污染。',
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          PilotSegmentedBar(
            selectedIndex: selectedIdx,
            onChanged: (idx) {
              final next = switch (idx) {
                0 => ThemeMode.system,
                1 => ThemeMode.light,
                _ => ThemeMode.dark,
              };
              settings.setThemeMode(next);
            },
            items: const [
              PilotSegmentItem(
                label: '跟随系统',
                icon: Icons.brightness_auto_rounded,
              ),
              PilotSegmentItem(
                label: '陶瓷白钛',
                icon: Icons.light_mode_rounded,
              ),
              PilotSegmentItem(
                label: '黑曜暗钛',
                icon: Icons.dark_mode_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCompactCardSwitcher(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.secondary, Icons.view_headline_rounded),
      title: '高密度单行卡片模式',
      subtitle: '适合多卡囤卡用户在同屏浏览更多 eSIM Profile（也可在主页顶栏一键切换）',
      child: _buildCustomSwitch(
        context,
        settings.compactProfileCards,
        (v) => settings.setCompactProfileCards(v),
      ),
      onTap: () =>
          settings.setCompactProfileCards(!settings.compactProfileCards),
    );
  }

  Widget _sectionIcon(Color accent, IconData iconData) {
    return PilotIconBox(icon: iconData, tone: accent, size: 38, iconSize: 19);
  }

  Widget _buildSection(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final tokens = PilotThemeTokens.of(context);

    final visibleChildren = children
        .where((w) => w is! SizedBox || w.width != 0.0 || w.height != 0.0)
        .toList();

    final content = Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: Column(
          children: [
            for (int i = 0; i < visibleChildren.length; i++) ...[
              RepaintBoundary(child: visibleChildren[i]),
              if (i < visibleChildren.length - 1) _buildDivider(context),
            ],
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 8),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: tokens.textSecondary,
              letterSpacing: 1.0,
            ),
          ),
        ),
        content,
      ],
    );
  }

  Widget _buildDivider(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Divider(height: 1, indent: 68, color: tokens.borderSubtle);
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
      vertical: 14,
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
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                          height: 1.35,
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
      orElse: () => items.first,
    );

    return Theme(
      data: theme.copyWith(
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: PopupMenuButton<T>(
        initialValue: value,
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
                    fontSize: 13,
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
            final isSelected = item.value == value;
            return PopupMenuItem<T>(
              value: item.value,
              child: Row(
                children: [
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        color: isSelected ? tokens.primary : tokens.textPrimary,
                        fontWeight: isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        fontSize: 13.5,
                      ),
                      child: item.child,
                    ),
                  ),
                  if (isSelected)
                    Icon(Icons.check_rounded, size: 16, color: tokens.primary),
                ],
              ),
            );
          }).toList();
        },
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

  Widget _buildThemeTypeSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.palette_outlined),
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

  Widget _buildForceDeviceDropdownSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.arrow_drop_down_circle_outlined),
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

  Widget _buildSizeUnitSelector(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    final Map<String, String> options = {
      'settings_item_unit_b': l10n.settings_item_unit_b,
      'settings_item_unit_kb': l10n.settings_item_unit_kb,
      'settings_item_unit_kib': l10n.settings_item_unit_kib,
      'settings_item_unit_adaptive_si': l10n.settings_item_unit_adaptive_si,
      'settings_item_unit_adaptive_bi': l10n.settings_item_unit_adaptive_bi,
    };

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.secondary, Icons.data_usage_rounded),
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

  Widget _buildEstimateProfileSizeSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.warning, Icons.analytics_outlined),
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

  Widget _buildPhoneFormatSelector(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    final Map<PhoneFormatStrategy, String> options = {
      PhoneFormatStrategy.internationalOnly: l10n.phoneFormatInternationalOnly,
      PhoneFormatStrategy.internationalAndMobile:
          l10n.phoneFormatInternationalAndMobile,
      PhoneFormatStrategy.internationalAndAll:
          l10n.phoneFormatInternationalAndAll,
      PhoneFormatStrategy.off: l10n.phoneFormatOff,
    };

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.secondary, Icons.phone_iphone_rounded),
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

  Widget _buildUseWaterfallLayoutSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.dashboard_rounded),
      title: l10n.waterfallLayout,
      subtitle: l10n.waterfallLayoutSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.useWaterfallLayout,
        (v) => settings.setUseWaterfallLayout(v),
      ),
      onTap: () => settings.setUseWaterfallLayout(!settings.useWaterfallLayout),
    );
  }

  Widget _buildEnableBrowserSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    if (settings.variantTabs.isEmpty) {
      return const SizedBox(width: 0, height: 0);
    }

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.secondary, Icons.tab_rounded),
      title: l10n.enableBrowser,
      subtitle: l10n.enableBrowserSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.enableBrowser,
        (v) => settings.setEnableBrowser(v),
      ),
      onTap: () => settings.setEnableBrowser(!settings.enableBrowser),
    );
  }

  Widget _buildUseNekokoIconsSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.auto_awesome_rounded),
      title: l10n.useNekokoIcons,
      subtitle: l10n.useNekokoIconsSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.useNekokoIcons,
        (v) => settings.setUseNekokoIcons(v),
      ),
      onTap: () => settings.setUseNekokoIcons(!settings.useNekokoIcons),
    );
  }

  Widget _buildAutoLoadSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.sync_rounded),
      title: l10n.autoLoadProfiles,
      subtitle: l10n.autoLoadProfilesSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.autoLoadProfiles,
        (v) => settings.setAutoLoadProfiles(v),
      ),
      onTap: () => settings.setAutoLoadProfiles(!settings.autoLoadProfiles),
    );
  }

  Widget _buildShowProfileSearchSwitcher(BuildContext context) {
    final settings = AppSettings();
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.secondary, Icons.search_rounded),
      title: l10n.showProfileSearch,
      subtitle: l10n.showProfileSearchSubtitle,
      child: _buildCustomSwitch(
        context,
        settings.showProfileSearch,
        (v) => settings.setShowProfileSearch(v),
      ),
      onTap: () => settings.setShowProfileSearch(!settings.showProfileSearch),
    );
  }
}
