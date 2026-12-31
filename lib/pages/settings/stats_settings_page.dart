import 'package:flutter/material.dart';

import '../../services/database_service.dart';
import '../../services/operator_icon_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/common/simple_dialog_container.dart';
import '../../widgets/styled_header_scaffold.dart';

class StatsSettingsPage extends StatefulWidget {
  const StatsSettingsPage({super.key});

  @override
  State<StatsSettingsPage> createState() => _StatsSettingsPageState();
}

class _StatsSettingsPageState extends State<StatsSettingsPage> {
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
          title: isZh ? '数据与缓存' : 'Data & Cache',
          subtitle: isZh
              ? '本地芯片容量估算、运营商图标缓存与可选匿名遥测'
              : 'Local size estimation, icon cache, and optional telemetry',
          body: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSectionHeader(
                  context,
                  isZh ? '可选兼容性遥测' : 'OPTIONAL TELEMETRY',
                ),
                const SizedBox(height: 8),
                _buildMainToggle(context, settings, isZh),
                const SizedBox(height: 20),
                _buildSectionHeader(
                  context,
                  isZh ? '本地估算与图标缓存' : 'LOCAL FEATURES & CACHE',
                ),
                const SizedBox(height: 8),
                _buildSecondaryOptions(context, settings, isZh),
                const SizedBox(height: 18),
                _buildInfoBox(
                  context,
                  isZh
                      ? '匿名安装兼容性遥测默认处于关闭状态。即便完全关闭遥测，本地 eSIM Profile 占用容量估算与运营商图标离线缓存仍可独立工作。'
                      : 'Anonymous installation telemetry is disabled by default. Local profile size estimation and operator icon cache work independently even when telemetry is turned off.',
                ),
              ],
            ),
          ),
        );
      },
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

  Widget _buildMainToggle(
    BuildContext context,
    AppSettings settings,
    bool isZh,
  ) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: _buildSwitchRow(
          context,
          icon: Icons.insights_rounded,
          tone: tokens.primary,
          title: isZh ? '分享匿名写卡兼容性统计' : 'Share Anonymous Install Telemetry',
          subtitle: isZh
              ? '自愿上报匿名写卡兼容指标（默认关闭，不含个人身份标识）'
              : 'Opt-in compatibility reporting (disabled by default)',
          value: settings.enableNekokoStats,
          onChanged: settings.setEnableNekokoStats,
        ),
      ),
    );
  }

  Widget _buildSecondaryOptions(
    BuildContext context,
    AppSettings settings,
    bool isZh,
  ) {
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
          children: [
            _buildSwitchRow(
              context,
              icon: Icons.memory_rounded,
              tone: tokens.secondary,
              title: isZh ? '本地估算 Profile 占用容量' : 'Estimate Profile Size',
              subtitle: isZh
                  ? '基于内置离线参考基准推算卡片写入芯片闪存空间'
                  : 'Predict storage usage locally using bundled reference data',
              value: settings.estimateProfileSize,
              onChanged: settings.setEstimateProfileSize,
            ),
            Divider(height: 1, indent: 66, color: tokens.borderSubtle),
            _buildClearCacheButton(context, true, isZh),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchRow(
    BuildContext context, {
    required IconData icon,
    required Color tone,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool isDisabled = false,
  }) {
    final tokens = PilotThemeTokens.of(context);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: isDisabled ? null : () => onChanged(!value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Opacity(
            opacity: isDisabled ? 0.5 : 1.0,
            child: Row(
              children: [
                PilotIconBox(
                  icon: icon,
                  tone: tone,
                  size: 36,
                  iconSize: 18,
                ),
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
                const SizedBox(width: 8),
                PilotSwitch(
                  value: isDisabled ? false : value,
                  onChanged: isDisabled ? null : onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildClearCacheButton(BuildContext context, bool enabled, bool isZh) {
    final tokens = PilotThemeTokens.of(context);

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: enabled ? () => _clearIconCache(context, isZh) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Opacity(
            opacity: enabled ? 1.0 : 0.5,
            child: Row(
              children: [
                PilotIconBox(
                  icon: Icons.cleaning_services_outlined,
                  tone: tokens.danger,
                  size: 36,
                  iconSize: 18,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isZh ? '清理运营商图标缓存' : 'Clear Icon Cache',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isZh
                            ? '移除本地已缓存的运营商徽标，按需重新获取'
                            : 'Remove all cached operator icons',
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: enabled ? tokens.danger : tokens.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _clearIconCache(BuildContext context, bool isZh) async {
    final tokens = PilotThemeTokens.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => SimpleDialogContainer(
        title: isZh ? '清理运营商图标缓存' : 'Clear Icon Cache',
        secondaryActionLabel: isZh ? '取消' : 'Cancel',
        onSecondaryAction: () => Navigator.pop(dialogCtx, false),
        primaryActionLabel: isZh ? '确认清理' : 'Clear',
        isPrimaryDestructive: true,
        onPrimaryAction: () => Navigator.pop(dialogCtx, true),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Text(
            isZh
                ? '将清除本地数据库中缓存的全部运营商图标，后续展示卡片时会自动按需重新缓存。'
                : 'This will remove all cached operator icons. They will be re-downloaded when needed.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.5,
              color: tokens.textSecondary,
            ),
          ),
        ),
      ),
    );

    if (confirmed == true && context.mounted) {
      try {
        await DatabaseService().clearOperatorIcons();
        OperatorIconService().clearMemoryCache();

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isZh ? '运营商图标缓存已清理' : 'Icon cache cleared successfully',
              ),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isZh ? '清理缓存失败：$e' : 'Failed to clear cache: $e',
              ),
              backgroundColor: tokens.dangerSolid,
            ),
          );
        }
      }
    }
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
            icon: Icons.analytics_rounded,
            tone: tokens.cyan,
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
                height: 1.48,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
