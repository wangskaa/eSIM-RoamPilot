import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'pilot_visuals.dart';

class AdaptiveContextMenuItem {
  final String label;
  final IconData icon;
  final dynamic value;
  final bool enabled;
  final bool isDestructive;
  final Color? color;
  final String? trailingBadge;

  AdaptiveContextMenuItem({
    required this.label,
    required this.icon,
    required this.value,
    this.enabled = true,
    this.isDestructive = false,
    this.color,
    this.trailingBadge,
  });
}

/// Adaptive bottom-sheet (mobile) & cursor-anchored popup menu (desktop)
/// enforcing physical anti-mistap separation for destructive actions.
///
/// Supports optional V3 Gold-Balance `headerPod` (e.g. Single-Card Identity Pod
/// with 1-tap ICCID keycap) and `quickActions` (3 high-frequency colored capsules).
class AdaptiveContextMenu {
  static Future<T?> show<T>({
    required BuildContext context,
    required List<AdaptiveContextMenuItem> items,
    GlobalKey? anchorKey,
    Offset? position,
    String? title,
    Widget? headerPod,
    List<AdaptiveContextMenuItem> quickActions = const [],
  }) async {
    final tokens = PilotThemeTokens.of(context);
    final viewportSize = MediaQuery.sizeOf(context);
    final isSmallScreen = viewportSize.width < 600;

    final normalItems = items.where((i) => !i.isDestructive).toList();
    final destructiveItems = items.where((i) => i.isDestructive).toList();

    if (isSmallScreen) {
      return showModalBottomSheet<T>(
        context: context,
        backgroundColor: tokens.surface,
        showDragHandle: true,
        barrierColor: tokens.scrim,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          side: BorderSide(color: tokens.border),
        ),
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxHeight: viewportSize.height * 0.80,
        ),
        builder: (sheetCtx) {
          final st = PilotThemeTokens.of(sheetCtx);
          final isZh = Localizations.localeOf(
            sheetCtx,
          ).languageCode.startsWith('zh');

          Widget buildTile(AdaptiveContextMenuItem item) {
            final tone = !item.enabled
                ? st.textDisabled
                : (item.isDestructive
                      ? st.danger
                      : st.clampReadableAccent(item.color ?? st.primary));

            if (item.isDestructive) {
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                child: Material(
                  color: item.enabled
                      ? st.danger.withValues(alpha: st.isDark ? 0.12 : 0.07)
                      : st.cockpitSurface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(st.mediumRadius),
                    side: BorderSide(
                      color: item.enabled
                          ? st.danger.withValues(alpha: 0.36)
                          : st.borderSubtle,
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(st.mediumRadius),
                    onTap: item.enabled
                        ? () => Navigator.pop(sheetCtx, item.value as T)
                        : null,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            PilotIconBox(
                              icon: item.icon,
                              tone: tone,
                              size: 32,
                              iconSize: 16,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.defaultFont(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: !item.enabled
                                      ? st.textDisabled
                                      : st.danger,
                                ),
                              ),
                            ),
                            if (item.trailingBadge != null ||
                                item.isDestructive) ...[
                              const SizedBox(width: 8),
                              Text(
                                item.trailingBadge ??
                                    (!item.enabled
                                        ? (isZh ? '使用中禁删' : 'Active')
                                        : (isZh ? '双步保护' : '2-Step')),
                                style: st.tabularStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: !item.enabled
                                      ? st.textDisabled
                                      : st.danger.withValues(alpha: 0.85),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            return ListTile(
              enabled: item.enabled,
              minTileHeight: 48,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 1,
              ),
              leading: PilotIconBox(
                icon: item.icon,
                tone: tone,
                size: 34,
                iconSize: 17,
              ),
              title: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.defaultFont(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: !item.enabled ? st.textDisabled : st.textPrimary,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.trailingBadge != null &&
                      item.trailingBadge!.isNotEmpty) ...[
                    Container(
                      constraints: const BoxConstraints(maxWidth: 120),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: st.neutralPillDecoration(radius: 6),
                      child: Text(
                        item.trailingBadge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: st.tabularStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: st.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: st.textTertiary,
                  ),
                ],
              ),
              onTap: () => Navigator.pop(sheetCtx, item.value as T),
            );
          }

          Widget buildQuickCapsule(AdaptiveContextMenuItem item) {
            final tone = item.enabled
                ? st.clampReadableAccent(item.color ?? st.primary)
                : st.textDisabled;
            return Material(
              color: item.enabled
                  ? tone.withValues(alpha: st.isDark ? 0.15 : 0.09)
                  : st.cockpitSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: item.enabled
                      ? tone.withValues(alpha: st.isDark ? 0.42 : 0.28)
                      : st.borderSubtle,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: item.enabled
                    ? () => Navigator.pop(sheetCtx, item.value as T)
                    : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(item.icon, size: 15.5, color: tone),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.defaultFont(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tone,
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

          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (headerPod != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: headerPod,
                    )
                  else if (title != null) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                      child: Text(
                        title,
                        style: AppTheme.defaultFont(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: st.textPrimary,
                          letterSpacing: -0.2,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Divider(height: 1, color: st.borderSubtle),
                  ],
                  if (quickActions.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final textScale = MediaQuery.textScalerOf(
                            context,
                          ).scale(1.0);
                          if (box.maxWidth < 310 || textScale > 1.28) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var i = 0; i < quickActions.length; i++) ...[
                                  if (i > 0) const SizedBox(height: 6),
                                  buildQuickCapsule(quickActions[i]),
                                ],
                              ],
                            );
                          }
                          return Row(
                            children: [
                              for (var i = 0; i < quickActions.length; i++) ...[
                                if (i > 0) const SizedBox(width: 7),
                                Expanded(
                                  child: buildQuickCapsule(quickActions[i]),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: st.borderSubtle,
                    ),
                  ],
                  const SizedBox(height: 4),
                  ...normalItems.map(buildTile),
                  if ((normalItems.isNotEmpty || quickActions.isNotEmpty) &&
                      destructiveItems.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: st.borderSubtle,
                    ),
                    const SizedBox(height: 6),
                  ],
                  ...destructiveItems.map(buildTile),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          );
        },
      );
    }

    // Desktop / Wide Screen: prioritize exact cursor position when right-clicking
    // so menus do not jump away from the pointer on wide cards.
    final overlaySize = MediaQuery.sizeOf(context);
    RelativeRect? popupPosition;
    if (position != null) {
      popupPosition = RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        overlaySize.width - position.dx,
        overlaySize.height - position.dy,
      );
    } else if (anchorKey != null) {
      final renderBox =
          anchorKey.currentContext?.findRenderObject() as RenderBox?;
      if (renderBox != null) {
        final offset = renderBox.localToGlobal(Offset.zero);
        final size = renderBox.size;
        popupPosition = RelativeRect.fromLTRB(
          offset.dx + size.width * 0.5,
          offset.dy + size.height * 0.6,
          overlaySize.width - (offset.dx + size.width),
          overlaySize.height - (offset.dy + size.height),
        );
      }
    }

    if (popupPosition == null) return null;

    PopupMenuEntry<T> buildPopupItem(AdaptiveContextMenuItem item) {
      return PopupMenuItem<T>(
        value: item.value as T,
        enabled: item.enabled,
        height: 44,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              item.icon,
              size: 17.5,
              color: !item.enabled
                  ? tokens.textDisabled
                  : (item.isDestructive
                        ? tokens.danger
                        : tokens.clampReadableAccent(
                            item.color ?? tokens.primary,
                            onSurface: tokens.surfaceElevated,
                          )),
            ),
            const SizedBox(width: 11),
            Flexible(
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.defaultFont(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: !item.enabled
                      ? tokens.textDisabled
                      : (item.isDestructive ? tokens.danger : tokens.textPrimary),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final menuEntries = <PopupMenuEntry<T>>[
      ...quickActions.map(buildPopupItem),
      if (quickActions.isNotEmpty && normalItems.isNotEmpty)
        const PopupMenuDivider(height: 10),
      ...normalItems.map(buildPopupItem),
      if ((normalItems.isNotEmpty || quickActions.isNotEmpty) &&
          destructiveItems.isNotEmpty)
        const PopupMenuDivider(height: 10),
      ...destructiveItems.map(buildPopupItem),
    ];

    return showMenu<T>(
      context: context,
      position: popupPosition,
      color: tokens.surfaceElevated,
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.mediumRadius),
        side: BorderSide(color: tokens.border),
      ),
      items: menuEntries,
    );
  }
}
