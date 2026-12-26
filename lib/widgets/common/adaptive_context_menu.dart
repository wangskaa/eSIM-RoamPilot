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

  AdaptiveContextMenuItem({
    required this.label,
    required this.icon,
    required this.value,
    this.enabled = true,
    this.isDestructive = false,
    this.color,
  });
}

/// Adaptive bottom-sheet (mobile) & cursor-anchored popup menu (desktop)
/// enforcing physical anti-mistap separation for destructive actions.
class AdaptiveContextMenu {
  static Future<T?> show<T>({
    required BuildContext context,
    required List<AdaptiveContextMenuItem> items,
    GlobalKey? anchorKey,
    Offset? position,
    String? title,
  }) async {
    final tokens = PilotThemeTokens.of(context);
    final isSmallScreen = MediaQuery.of(context).size.width < 600;

    final normalItems = items.where((i) => !i.isDestructive).toList();
    final destructiveItems = items.where((i) => i.isDestructive).toList();

    if (isSmallScreen) {
      return showModalBottomSheet<T>(
        context: context,
        backgroundColor: tokens.surface,
        showDragHandle: true,
        barrierColor: Colors.black.withValues(alpha: 0.64),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          side: BorderSide(color: tokens.border),
        ),
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.76,
        ),
        builder: (sheetCtx) {
          final st = PilotThemeTokens.of(sheetCtx);
          Widget buildTile(AdaptiveContextMenuItem item) {
            final tone = !item.enabled
                ? st.textDisabled
                : (item.isDestructive ? st.danger : (item.color ?? st.primary));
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
                style: AppTheme.defaultFont(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: !item.enabled
                      ? st.textDisabled
                      : (item.isDestructive ? st.danger : st.textPrimary),
                ),
              ),
              onTap: () => Navigator.pop(sheetCtx, item.value as T),
            );
          }

          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null) ...[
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
                  const SizedBox(height: 6),
                  ...normalItems.map(buildTile),
                  if (normalItems.isNotEmpty && destructiveItems.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Divider(height: 1, indent: 20, endIndent: 20, color: st.border),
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
    final overlaySize = MediaQuery.of(context).size;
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
                        : (item.color ?? tokens.primary)),
            ),
            const SizedBox(width: 11),
            Text(
              item.label,
              style: AppTheme.defaultFont(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: !item.enabled
                    ? tokens.textDisabled
                    : (item.isDestructive ? tokens.danger : tokens.textPrimary),
              ),
            ),
          ],
        ),
      );
    }

    final menuEntries = <PopupMenuEntry<T>>[
      ...normalItems.map(buildPopupItem),
      if (normalItems.isNotEmpty && destructiveItems.isNotEmpty)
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
