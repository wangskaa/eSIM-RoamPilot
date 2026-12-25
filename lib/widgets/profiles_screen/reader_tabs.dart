// ignore_for_file: avoid_unnecessary_containers
import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../adapter/euicc_adapter.dart';
import '../common/reader_api_icon.dart';
import 'reader_helper.dart';
import '../glass/glass_surface.dart';
import '../../settings/app_settings.dart';

class ReaderTabs extends StatelessWidget implements PreferredSizeWidget {
  final TabController tabController;
  final List<Reader> readers;

  const ReaderTabs({
    super.key,
    required this.tabController,
    required this.readers,
  });

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isExtremelySmall = MediaQuery.of(context).size.width < 300;
    final glass = AppSettings().enableGlassUi || tokens.isGlass;
    final outerRadius = tokens.smallRadius + 2;
    final innerRadius = tokens.smallRadius;

    final tabContainer = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: glass
            ? Colors.white.withValues(alpha: tokens.isDark ? 0.06 : 0.45)
            : tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(outerRadius),
        border: Border.all(color: tokens.border),
      ),
      child: TabBar(
        controller: tabController,
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        indicator: BoxDecoration(
          borderRadius: BorderRadius.circular(innerRadius),
          color: glass
              ? tokens.primary.withValues(alpha: tokens.isDark ? 0.24 : 0.14)
              : tokens.surface,
          border: Border.all(
            color: tokens.primary.withValues(alpha: tokens.isDark ? 0.45 : 0.28),
          ),
          boxShadow: (tokens.isDark || glass)
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ],
        ),
        labelColor: tokens.primary,
        unselectedLabelColor: tokens.textSecondary,
        labelStyle: AppTheme.defaultFont(
          fontWeight: FontWeight.w700,
          fontSize: isExtremelySmall ? 11 : 13,
          letterSpacing: -0.1,
        ),
        unselectedLabelStyle: AppTheme.defaultFont(
          fontWeight: FontWeight.w600,
          fontSize: isExtremelySmall ? 11 : 13,
          letterSpacing: -0.1,
        ),
        tabs: readers.map((r) {
          final displayName = r.name;
          final parts = displayName.split('|');
          final isSelected = tabController.index == readers.indexOf(r);

          return Tab(
            height: 38,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isExtremelySmall) ...[
                  _buildReaderIcon(context, r.id, isSelected),
                  SizedBox(width: isExtremelySmall ? 3 : 6),
                ],
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        parts[0].trim(),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                      if (parts.length > 1)
                        Text(
                          parts[1].trim(),
                          style: TextStyle(
                            fontSize: isExtremelySmall ? 9 : 10,
                            fontWeight: FontWeight.w500,
                            color:
                                (isSelected
                                        ? tokens.primary
                                        : tokens.textSecondary)
                                    .withValues(alpha: 0.78),
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );

    if (glass) {
      return GlassSurface(
        radius: outerRadius,
        child: tabContainer,
      );
    }
    return tabContainer;
  }

  Widget _buildReaderIcon(
    BuildContext context,
    String readerId,
    bool isSelected,
  ) {
    final theme = Theme.of(context);
    final color = ReaderHelper.getIconColor(
      readerId,
      context,
      overrideColor: isSelected ? theme.colorScheme.primary : null,
    );
    final apiIcon = ReaderApiIcon.forReaderId(
      readerId,
      context: context,
      size: 14,
      color: color,
    );
    if (apiIcon != null) return apiIcon;

    return Icon(ReaderHelper.getIconData(readerId), size: 14, color: color);
  }
}
