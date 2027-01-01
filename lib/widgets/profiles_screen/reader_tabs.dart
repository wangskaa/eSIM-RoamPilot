import 'package:flutter/material.dart';

import '../../adapter/euicc_adapter.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/pilot_visuals.dart';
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
    final isExtremelySmall = MediaQuery.sizeOf(context).width < 320;

    return AnimatedBuilder(
      animation: tabController,
      builder: (context, _) {
        final safeIndex = readers.isEmpty
            ? 0
            : tabController.index.clamp(0, readers.length - 1);
        return PilotSegmentedBar(
          compact: true,
          selectedIndex: safeIndex,
          onChanged: (index) {
            if (index >= 0 &&
                index < tabController.length &&
                index != tabController.index) {
              tabController.animateTo(index);
            }
          },
          items: [
            for (var i = 0; i < readers.length; i++)
              PilotSegmentItem(
                label: readers[i].name.split('|').first.trim(),
                showLiveDot: i == safeIndex,
                iconWidget: isExtremelySmall
                    ? null
                    : _buildReaderIcon(context, readers[i].id, i == safeIndex),
              ),
          ],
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
