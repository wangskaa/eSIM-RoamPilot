import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../utils/platform_adapter.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/glass/glass_surface.dart';
import '../../widgets/styled_header_scaffold.dart';
import '../glass_preview_page.dart';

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
          subtitle: '四套工业材质主题 · 明暗双模 · 等宽数值与高对比排版',
          body: LayoutBuilder(
            builder: (context, constraints) {
              final double width = constraints.maxWidth;
              final int colCount = (width / 460).floor().clamp(1, 10);

              final List<Widget> sections = [
                _buildThemeShowcaseSection(context),
                _buildSection(
                  context,
                  title: l10n.general,
                  children: [
                    _buildThemeModeSelector(context),
                    _buildThemeTypeSwitcher(context),
                    _buildCompactCardSwitcher(context),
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
                if (AppSettings().enableGlassUi)
                  _buildSection(
                    context,
                    title: '空间极光 · 光学玻璃参数',
                    children: [
                      _buildGlassIntensitySelector(context),
                      _buildGlassDegradeSwitcher(context),
                      _buildGlassPreviewButton(context),
                    ],
                  ),
              ];

              return MasonryGridView.count(
                padding: const EdgeInsets.all(20),
                crossAxisCount: colCount,
                mainAxisSpacing: 24,
                crossAxisSpacing: 24,
                itemCount: sections.length,
                itemBuilder: (context, index) => sections[index],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildThemeShowcaseSection(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 12),
          child: Text(
            'V3 旗舰工业主题系统',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: tokens.primary,
              letterSpacing: 1.6,
            ),
          ),
        ),
        GridView.count(
          crossAxisCount: MediaQuery.of(context).size.width >= 640 ? 2 : 1,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: MediaQuery.of(context).size.width >= 640 ? 2.15 : 2.55,
          children: [
            for (final preset in RoamThemePreset.values)
              _ThemePresetPreviewCard(
                preset: preset,
                isDark: isDark,
                selected: settings.themePreset == preset,
                onSelect: () => settings.setThemePreset(preset),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildThemeModeSelector(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.contrast_rounded),
      title: '明暗外观模式',
      subtitle: '支持跟随系统、日间高对比精工或夜间 OLED 护眼模式',
      child: SegmentedButton<ThemeMode>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(
            value: ThemeMode.system,
            label: Text('自动'),
          ),
          ButtonSegment(
            value: ThemeMode.light,
            label: Text('浅色'),
          ),
          ButtonSegment(
            value: ThemeMode.dark,
            label: Text('深色'),
          ),
        ],
        selected: {settings.themeMode},
        onSelectionChanged: (next) {
          if (next.isNotEmpty) settings.setThemeMode(next.first);
        },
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
    return Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(iconData, size: 20, color: accent),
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
        boxShadow: isGlass
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: tokens.isDark ? 0.28 : 0.04,
                  ),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 12),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: tokens.primary,
              letterSpacing: 1.6,
            ),
          ),
        ),
        if (isGlass)
          GlassSurface(radius: tokens.cardRadius, child: content)
        else
          content,
      ],
    );
  }

  Widget _buildDivider(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Divider(
      height: 1,
      indent: 72,
      color: tokens.border.withValues(alpha: 0.65),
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
      horizontal: 18,
      vertical: 16,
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
                        fontSize: 15.5,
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
          borderRadius: BorderRadius.circular(tokens.smallRadius + 2),
          side: BorderSide(color: tokens.border),
        ),
        color: tokens.surfaceElevated,
        elevation: 8,
        onSelected: onChanged,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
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
            final isSelected = item.value == value;
            return PopupMenuItem<T>(
              value: item.value,
              child: Row(
                children: [
                  Expanded(
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        color: isSelected
                            ? tokens.textPrimary
                            : tokens.textSecondary,
                        fontWeight: isSelected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        fontSize: 14,
                      ),
                      child: item.child,
                    ),
                  ),
                  if (isSelected)
                    Icon(
                      Icons.check_rounded,
                      size: 16,
                      color: tokens.primary,
                    ),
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
    return Switch(value: value, onChanged: enabled ? onChanged : null);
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
      return const SizedBox.shrink();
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

  Widget _buildGlassIntensitySelector(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    final current = settings.glassIntensity;
    const options = [
      ('soft', '柔和'),
      ('normal', '标准'),
      ('strong', '强烈'),
    ];

    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.secondary, Icons.opacity_rounded),
      title: '光学模糊强度',
      subtitle:
          '当前：${switch (current) { 'soft' => '柔和 (14px)', 'strong' => '强烈 (22px)', _ => '标准 (17px)' }}',
      child: Wrap(
        spacing: 6,
        children: options.map((opt) {
          final isSelected = current == opt.$1;
          return ChoiceChip(
            label: Text(opt.$2),
            selected: isSelected,
            onSelected: (selected) {
              if (selected) settings.setGlassIntensity(opt.$1);
            },
            visualDensity: VisualDensity.compact,
          );
        }).toList(),
      ),
    );
  }

  Widget _buildGlassDegradeSwitcher(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.warning, Icons.speed_rounded),
      title: '滚动与省电自动降级',
      subtitle: '列表高速滚动或系统开启减少动态效果时自动降低模糊半径',
      child: _buildCustomSwitch(
        context,
        settings.glassDegradeOnScroll,
        (v) => settings.setGlassDegradeOnScroll(v),
      ),
      onTap: () => settings.setGlassDegradeOnScroll(
        !settings.glassDegradeOnScroll,
      ),
    );
  }

  Widget _buildGlassPreviewButton(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return _buildResponsiveTile(
      context,
      icon: _sectionIcon(tokens.primary, Icons.visibility_outlined),
      title: '预览光学液态玻璃样例',
      subtitle: '实时查看卡片、分段控件与底部浮层折射高光效果',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const GlassPreviewPage()),
      ),
      child: Icon(Icons.chevron_right_rounded, color: tokens.textSecondary),
    );
  }
}

class _ThemePresetPreviewCard extends StatelessWidget {
  const _ThemePresetPreviewCard({
    required this.preset,
    required this.isDark,
    required this.selected,
    required this.onSelect,
  });

  final RoamThemePreset preset;
  final bool isDark;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final preview = PilotThemeTokens.resolve(preset: preset, isDark: isDark);

    return Semantics(
      button: true,
      selected: selected,
      label: '${preset.titleZh}，${preset.subtitleZh}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(preview.cardRadius),
          onTap: onSelect,
          child: ThemeIndustrialOverlay(
            active: selected,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: selected ? preview.surfaceActive : preview.surface,
                borderRadius: BorderRadius.circular(preview.cardRadius),
                border: Border.all(
                  color: selected ? preview.borderActive : preview.border,
                  width: selected ? 2.0 : 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.05),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      EuiccGoldChipIcon(
                        size: 28,
                        active: true,
                        tint: preview.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              preset.codeLabel,
                              style: preview.tabularStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: preview.primary,
                                letterSpacing: 0.6,
                              ),
                            ),
                            Text(
                              preset.titleZh,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: preview.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: selected ? preview.primary : preview.textSecondary,
                        size: 21,
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          preset.subtitleZh,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: preview.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _swatchDot(preview.primary),
                      const SizedBox(width: 4),
                      _swatchDot(preview.secondary),
                      const SizedBox(width: 4),
                      _swatchDot(preview.surfaceElevated, border: preview.border),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _swatchDot(Color c, {Color? border}) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: c,
      shape: BoxShape.circle,
      border: Border.all(color: border ?? Colors.white.withValues(alpha: 0.25)),
    ),
  );
}
