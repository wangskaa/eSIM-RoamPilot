import 'package:flutter/material.dart';

import '../../adapter/euicc_adapter.dart';
import '../../theme/app_theme.dart';
import '../common/reader_api_icon.dart';
import 'reader_helper.dart';

/// Sliding Ceramic Capsule Slot Switcher inside the Titanium Cockpit Pod.
class ReaderTabs extends StatelessWidget implements PreferredSizeWidget {
  final TabController tabController;
  final List<Reader> readers;

  const ReaderTabs({
    super.key,
    required this.tabController,
    required this.readers,
  });

  @override
  Size get preferredSize => const Size.fromHeight(42);

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isExtremelySmall = MediaQuery.of(context).size.width < 320;
    final outerRadius = tokens.smallRadius + 2;
    final innerRadius = tokens.smallRadius - 1;

    return AnimatedBuilder(
      animation: tabController,
      builder: (context, _) {
        return Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: tokens.cockpitSurface,
            borderRadius: BorderRadius.circular(outerRadius),
            border: Border.all(color: tokens.border),
          ),
          child: TabBar(
            controller: tabController,
            dividerColor: Colors.transparent,
            indicatorSize: TabBarIndicatorSize.tab,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            splashFactory: NoSplash.splashFactory,
            indicator: BoxDecoration(
              borderRadius: BorderRadius.circular(innerRadius),
              color: tokens.surfaceActive,
              border: Border.all(
                color: tokens.borderActive.withValues(
                  alpha: tokens.isDark ? 0.80 : 0.62,
                ),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: tokens.primarySolid.withValues(
                    alpha: tokens.isDark ? 0.22 : 0.10,
                  ),
                  blurRadius: 6,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
            labelColor: tokens.primary,
            unselectedLabelColor: tokens.textSecondary,
            labelStyle: AppTheme.defaultFont(
              fontWeight: FontWeight.w700,
              fontSize: isExtremelySmall ? 11 : 12.5,
              letterSpacing: -0.1,
            ),
            unselectedLabelStyle: AppTheme.defaultFont(
              fontWeight: FontWeight.w600,
              fontSize: isExtremelySmall ? 11 : 12.5,
              letterSpacing: -0.1,
            ),
            tabs: readers.map((r) {
              final parts = r.name.split('|');
              final isSelected = tabController.index == readers.indexOf(r);

              return Tab(
                height: 34,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: isSelected ? 7 : 6,
                      height: isSelected ? 7 : 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSelected
                            ? tokens.success
                            : tokens.textTertiary.withValues(alpha: 0.45),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: tokens.success.withValues(alpha: 0.5),
                                  blurRadius: 4,
                                ),
                              ]
                            : null,
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (!isExtremelySmall) ...[
                      _buildReaderIcon(context, r.id, isSelected),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        parts.first.trim(),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _buildReaderIcon(
    BuildContext context,
    String readerId,
    bool isSelected,
  ) {
    final tokens = PilotThemeTokens.of(context);
    final transportColor =
        ReaderHelper.getIconColor(readerId, context) ?? tokens.primary;
    final color = isSelected
        ? transportColor
        : transportColor.withValues(alpha: 0.72);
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
