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

class AdaptiveContextMenu {
  static Future<T?> show<T>({
    required BuildContext context,
    required List<AdaptiveContextMenuItem> items,
    GlobalKey? anchorKey,
    Offset? position,
    String? title,
  }) async {
    final tokens = PilotThemeTokens.of(context);
    final opaqueBg = tokens.isDark
        ? Color.alphaBlend(tokens.surface, tokens.background)
        : Color.alphaBlend(tokens.surface, Colors.white);
    final isSmallScreen = MediaQuery.of(context).size.width < 600;

    if (isSmallScreen) {
      return showModalBottomSheet<T>(
        context: context,
        backgroundColor: opaqueBg,
        showDragHandle: true,
        barrierColor: Colors.black.withValues(alpha: tokens.isDark ? 0.62 : 0.42),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(tokens.cardRadius + 4),
          ),
          side: BorderSide(color: tokens.border),
        ),
        isScrollControlled: true,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.74,
        ),
        builder: (sheetCtx) {
          final st = PilotThemeTokens.of(sheetCtx);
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
                    Divider(height: 1, color: st.border),
                  ],
                  const SizedBox(height: 6),
                  ...items.map((item) {
                    final tone = !item.enabled
                        ? st.textSecondary.withValues(alpha: 0.45)
                        : (item.isDestructive
                              ? st.danger
                              : (item.color ?? st.primary));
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
                              ? st.textSecondary.withValues(alpha: 0.45)
                              : (item.isDestructive
                                    ? st.danger
                                    : st.textPrimary),
                        ),
                      ),
                      onTap: () => Navigator.pop(sheetCtx, item.value as T),
                    );
                  }),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          );
        },
      );
    } else {
      RelativeRect? popupPosition;

      if (anchorKey != null) {
        final renderBox =
            anchorKey.currentContext?.findRenderObject() as RenderBox?;
        if (renderBox != null) {
          final offset = renderBox.localToGlobal(Offset.zero);
          final size = renderBox.size;
          popupPosition = RelativeRect.fromLTRB(
            offset.dx,
            offset.dy + size.height * 0.5,
            offset.dx + size.width,
            offset.dy + size.height,
          );
        }
      } else if (position != null) {
        popupPosition = RelativeRect.fromLTRB(
          position.dx,
          position.dy,
          position.dx,
          position.dy,
        );
      }

      if (popupPosition == null) return null;

      return showMenu<T>(
        context: context,
        position: popupPosition,
        color: opaqueBg,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.smallRadius + 4),
          side: BorderSide(color: tokens.border),
        ),
        items: items
            .map(
              (item) => PopupMenuItem<T>(
                value: item.value as T,
                enabled: item.enabled,
                height: 46,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      item.icon,
                      size: 18,
                      color: !item.enabled
                          ? tokens.textSecondary.withValues(alpha: 0.4)
                          : (item.isDestructive
                                ? tokens.danger
                                : (item.color ?? tokens.primary)),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      item.label,
                      style: AppTheme.defaultFont(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: !item.enabled
                            ? tokens.textSecondary.withValues(alpha: 0.4)
                            : (item.isDestructive
                                  ? tokens.danger
                                  : tokens.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            )
            .toList(),
      );
    }
  }
}
