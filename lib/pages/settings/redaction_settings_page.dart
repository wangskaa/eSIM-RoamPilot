import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/euicc_profile.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/profile_redaction.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/styled_header_scaffold.dart';

class RedactionSettingsPage extends StatelessWidget {
  const RedactionSettingsPage({super.key});

  static const String _sampleEid = '8904903200000000000000001234567890';
  static const String _sampleIccid = '89882810345678901234';

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  @override
  Widget build(BuildContext context) {
    final isZh = _isZh(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return ListenableBuilder(
      listenable: AppSettings(),
      builder: (context, _) {
        final settings = AppSettings();
        return StyledHeaderScaffold(
          title: isZh ? '隐私脱敏细项' : 'Redaction',
          subtitle: isZh
              ? '精细控制屏幕展示与截图分享时的敏感字段掩码'
              : 'Control what the app reveals on screen',
          body: ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
            children: [
              _buildLiveWysiwygCardPreview(context, settings),
              const SizedBox(height: 18),
              _buildSection(
                context,
                title: isZh ? '芯片与卡片标识符' : 'Identifiers',
                children: [
                  _buildSegmentPreviewTile(
                    context,
                    icon: Icons.sim_card_outlined,
                    title: 'EID',
                    preview: ProfileRedaction.redactEidPreview(_sampleEid),
                    toggles: [
                      _SegmentToggle(
                        label: isZh ? '前 8 位' : 'First 8',
                        value: settings.redactEidFirst,
                        onChanged: settings.setRedactEidFirst,
                      ),
                      _SegmentToggle(
                        label: isZh ? '中 16 位' : 'Mid 16',
                        value: settings.redactEidMiddle,
                        onChanged: settings.setRedactEidMiddle,
                      ),
                      _SegmentToggle(
                        label: isZh ? '后 10 位' : 'Last 10',
                        value: settings.redactEidLast,
                        onChanged: settings.setRedactEidLast,
                      ),
                    ],
                  ),
                  _buildSegmentPreviewTile(
                    context,
                    icon: Icons.pin_outlined,
                    title: 'ICCID',
                    preview: ProfileRedaction.redactIccidPreview(_sampleIccid),
                    toggles: [
                      _SegmentToggle(
                        label: isZh ? '前 8 位' : 'First 8',
                        value: settings.redactIccidFirst,
                        onChanged: settings.setRedactIccidFirst,
                      ),
                      _SegmentToggle(
                        label: isZh ? '中 6 位' : 'Mid 6',
                        value: settings.redactIccidMiddle,
                        onChanged: settings.setRedactIccidMiddle,
                      ),
                      _SegmentToggle(
                        label: isZh ? '后 6 位' : 'Last 6',
                        value: settings.redactIccidLast,
                        onChanged: settings.setRedactIccidLast,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _buildSection(
                context,
                title: isZh ? '卡片内容脱敏' : 'Profile Content',
                children: [
                  _buildDropdownTile<FlagRedactionMode>(
                    context,
                    icon: Icons.theater_comedy_rounded,
                    tone: PilotThemeTokens.of(context).violet,
                    isActive: settings.flagRedactionMode != FlagRedactionMode.none,
                    title: isZh ? '虚拟演示档案' : 'Fake Profile',
                    value: settings.flagRedactionMode,
                    items: {
                      FlagRedactionMode.none: isZh ? '不脱敏' : 'No redaction',
                      FlagRedactionMode.shuffledFlags: isZh
                          ? '使用本地虚拟演示卡'
                          : 'Use fake local profile',
                    },
                    onChanged: settings.setFlagRedactionMode,
                  ),
                  _buildDropdownTile<NicknameRedactionMode>(
                    context,
                    icon: Icons.badge_rounded,
                    tone: PilotThemeTokens.of(context).cyan,
                    isActive: settings.nicknameRedactionMode != NicknameRedactionMode.none,
                    title: isZh ? '卡片昵称与号码' : 'Nickname',
                    value: settings.nicknameRedactionMode,
                    items: {
                      NicknameRedactionMode.none: isZh ? '不脱敏' : 'No redaction',
                      NicknameRedactionMode.redactPhoneNumbers: isZh
                          ? '仅遮蔽手机号码'
                          : 'Redact phone numbers',
                      NicknameRedactionMode.hideNickname: isZh
                          ? '完全隐藏昵称'
                          : "Don't show nickname",
                    },
                    onChanged: settings.setNicknameRedactionMode,
                  ),
                  _buildDropdownTile<OperatorRedactionMode>(
                    context,
                    icon: Icons.cell_tower_rounded,
                    tone: PilotThemeTokens.of(context).success,
                    isActive: settings.operatorRedactionMode != OperatorRedactionMode.none,
                    title: isZh ? '运营商名称' : 'Redact Carrier',
                    value: settings.operatorRedactionMode,
                    items: {
                      OperatorRedactionMode.none: isZh ? '不脱敏' : 'No redaction',
                      OperatorRedactionMode.countryName: isZh
                          ? '仅显示国家/地区'
                          : 'Display country only',
                    },
                    onChanged: settings.setOperatorRedactionMode,
                  ),
                  _buildDropdownTile<TagsRedactionMode>(
                    context,
                    icon: Icons.label_rounded,
                    tone: PilotThemeTokens.of(context).gold,
                    isActive: settings.tagsRedactionMode != TagsRedactionMode.none,
                    title: isZh ? '卡片标签' : 'Tags',
                    value: settings.tagsRedactionMode,
                    items: {
                      TagsRedactionMode.none: isZh ? '不脱敏' : 'No redaction',
                      TagsRedactionMode.hideTags: isZh ? '隐藏全部标签' : 'Hide tags',
                    },
                    onChanged: settings.setTagsRedactionMode,
                  ),
                  _buildDropdownTile<IconRedactionMode>(
                    context,
                    icon: Icons.shield_rounded,
                    tone: PilotThemeTokens.of(context).rose,
                    isActive: settings.iconRedactionMode != IconRedactionMode.none,
                    title: isZh ? '运营商图标' : 'Icon',
                    value: settings.iconRedactionMode,
                    items: {
                      IconRedactionMode.none: isZh ? '不脱敏' : 'No redaction',
                      IconRedactionMode.hideIcon: isZh ? '隐藏图标' : 'Hide icon',
                      IconRedactionMode.randomIcon: isZh
                          ? '随机占位图标'
                          : 'Use random icon',
                    },
                    onChanged: settings.setIconRedactionMode,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLiveWysiwygCardPreview(
    BuildContext context,
    AppSettings settings,
  ) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = _isZh(context);
    final sample = EuiccProfile(
      iccid: _sampleIccid,
      name: 'ClubSim (+852 6892 9818)',
      nickname: 'ClubSim (+852 6892 9818)',
      serviceProviderName: 'CSL Hong Kong',
      mcc: '454',
      mnc: '00',
      tags: ['t:主力卡'],
      enabled: true,
    );
    final shownName = ProfileRedaction.displayName(sample);
    final shownIccid = ProfileRedaction.redactIccidPreview(_sampleIccid);
    final shownOperator = ProfileRedaction.operatorSummary(sample);
    final shownTags = ProfileRedaction.tags(sample.tags);
    final compact = settings.compactProfileCards;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: tokens.heroCockpitDecoration(
        radius: tokens.cardRadius,
        active: true,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  isZh ? '所见即所得 · 仿真主卡实时预览' : 'Live WYSIWYG Profile Card Preview',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: tokens.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                compact
                    ? (isZh ? '52dp 高密度' : '52dp Compact')
                    : (isZh ? '标准双层卡' : 'Standard Card'),
                style: tokens.tabularStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          AnimatedContainer(
            duration: PilotThemeTokens.motionDuration(context, 160),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: compact ? 8 : 11,
            ),
            decoration: tokens.elevatedCardDecoration(
              radius: tokens.mediumRadius,
            ),
            child: Row(
              children: [
                if (!ProfileRedaction.hideIcon) ...[
                  PilotIconBox(
                    icon: ProfileRedaction.randomIcon
                        ? Icons.public_rounded
                        : Icons.sim_card_rounded,
                    tone: tokens.primary,
                    size: compact ? 30 : 36,
                    iconSize: compact ? 15 : 18,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (!ProfileRedaction.hideFlag) ...[
                            IsoCountryBadge(
                              isoCode: ProfileRedaction.countryCode(sample),
                              mcc: '454',
                              mnc: '00',
                              compact: true,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              shownName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: compact ? 13.5 : 14.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 3),
                        Text(
                          '${shownOperator ?? ""}${(shownOperator?.isNotEmpty ?? false) ? " · " : ""}$shownIccid',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                      if (!compact && shownTags.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: tokens.neutralPillDecoration(radius: 5),
                          child: Text(
                            isZh ? '主力卡' : 'Primary',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: tokens.keycapDecoration(radius: 6),
                  child: Text(
                    shownIccid.length > 4
                        ? '…${shownIccid.substring(shownIccid.length - 4)}'
                        : shownIccid,
                    style: tokens.tabularStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSection(
    BuildContext context, {
    required String title,
    required List<Widget> children,
  }) {
    final tokens = PilotThemeTokens.of(context);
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
                for (var i = 0; i < children.length; i++) ...[
                  RepaintBoundary(child: children[i]),
                  if (i < children.length - 1)
                    Divider(height: 1, indent: 16, color: tokens.borderSubtle),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSegmentPreviewTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String preview,
    required List<_SegmentToggle> toggles,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final compact = MediaQuery.sizeOf(context).width < 420;
    final isZh = _isZh(context);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              PilotIconBox(
                icon: icon,
                tone: tokens.primary,
                size: 34,
                iconSize: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  isZh ? '点选掩码段' : 'Tap segments to mask',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: tokens.textTertiary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: tokens.cockpitSurface,
              borderRadius: BorderRadius.circular(tokens.smallRadius),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Text(
              preview,
              maxLines: compact ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: compact ? 11.5 : 12.5,
                fontWeight: FontWeight.w700,
                color: tokens.primary,
              ),
            ),
          ),
          const SizedBox(height: 10),
          _buildGroupedToggles(context, tokens, toggles, compact),
        ],
      ),
    );
  }

  Widget _buildGroupedToggles(
    BuildContext context,
    PilotThemeTokens tokens,
    List<_SegmentToggle> toggles,
    bool compact,
  ) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          for (var i = 0; i < toggles.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: _buildGroupedToggleButton(
                context,
                tokens: tokens,
                toggle: toggles[i],
                compact: compact,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupedToggleButton(
    BuildContext context, {
    required PilotThemeTokens tokens,
    required _SegmentToggle toggle,
    required bool compact,
  }) {
    final selected = toggle.value;
    final fg = selected ? tokens.primary : tokens.textSecondary;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        onTap: () {
          HapticFeedback.selectionClick();
          toggle.onChanged(!toggle.value);
        },
        child: Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minHeight: 44),
          padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10),
          decoration: BoxDecoration(
            color: selected ? tokens.surfaceActive : Colors.transparent,
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            border: Border.all(
              color: selected
                  ? tokens.borderActive.withValues(
                      alpha: tokens.isDark ? 0.78 : 0.56,
                    )
                  : Colors.transparent,
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                selected
                    ? Icons.visibility_off_rounded
                    : Icons.visibility_outlined,
                size: 14,
                color: fg,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  toggle.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDropdownTile<T>(
    BuildContext context, {
    required IconData icon,
    Color? tone,
    bool isActive = false,
    required String title,
    required T value,
    required Map<T, String> items,
    required Future<void> Function(T value) onChanged,
  }) {
    final tokens = PilotThemeTokens.of(context);

    final dropdown = _buildAdaptiveDropdown(
      context: context,
      value: value,
      isActive: isActive,
      items: items.entries
          .map(
            (entry) => DropdownMenuItem<T>(
              value: entry.key,
              child: Text(entry.value),
            ),
          )
          .toList(),
      onChanged: (next) {
        if (next != null) {
          onChanged(next);
        }
      },
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: LayoutBuilder(
        builder: (context, box) {
          final textScale = MediaQuery.textScalerOf(context).scale(1.0);
          final shouldStack = box.maxWidth < 330 || textScale > 1.22;
          final titleBlock = Column(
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
              const SizedBox(height: 2),
              Text(
                items[value] ?? '',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w400,
                  color: isActive ? tokens.primary : tokens.textSecondary,
                ),
              ),
            ],
          );
          if (shouldStack) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PilotIconBox(
                      icon: icon,
                      tone: tone ?? tokens.secondary,
                      size: 36,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 14),
                    Expanded(child: titleBlock),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 50, top: 10),
                  child: dropdown,
                ),
              ],
            );
          }
          return Row(
            children: [
              PilotIconBox(
                icon: icon,
                tone: tone ?? tokens.secondary,
                size: 36,
                iconSize: 18,
              ),
              const SizedBox(width: 14),
              Expanded(child: titleBlock),
              const SizedBox(width: 10),
              dropdown,
            ],
          );
        },
      ),
    );
  }

  Widget _buildAdaptiveDropdown<T>({
    required BuildContext context,
    required T value,
    bool isActive = false,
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
        initialValue: currentItem.value,
        offset: const Offset(0, 44),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.mediumRadius),
          side: BorderSide(color: tokens.border),
        ),
        color: tokens.surface,
        elevation: 8,
        onSelected: onChanged,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42, maxWidth: 168),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isActive ? tokens.surfaceActive : tokens.cockpitSurface,
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            border: Border.all(
              color: isActive
                  ? tokens.borderActive.withValues(alpha: 0.72)
                  : tokens.border,
              width: isActive ? 1.35 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: DefaultTextStyle.merge(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isActive ? tokens.primary : tokens.textPrimary,
                    fontSize: 13,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                  ),
                  child: currentItem.child,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: isActive ? tokens.primary : tokens.textSecondary,
              ),
            ],
          ),
        ),
        itemBuilder: (context) {
          return items.map((item) {
            final isSelected = item.value == currentItem.value;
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
}

class _SegmentToggle {
  final String label;
  final bool value;
  final Future<void> Function(bool value) onChanged;

  const _SegmentToggle({
    required this.label,
    required this.value,
    required this.onChanged,
  });
}
