import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../adapter/euicc_adapter.dart';
import '../../theme/app_theme.dart';
import '../../utils/profile_redaction.dart';
import '../common/reader_api_icon.dart';
import 'reader_helper.dart';

/// Titanium Cockpit device dropdown selector (100% token-driven).
Widget buildReaderDropdown({
  required BuildContext context,
  required Reader? selectedReader,
  required List<Reader> readers,
  required bool showFullEid,
  void Function(Reader?)? onChanged,
  Function(Reader)? onRemove,
  VoidCallback? onOpen,
}) {
  final theme = Theme.of(context);
  final tokens = PilotThemeTokens.of(context);

  return Container(
    width: double.infinity,
    constraints: const BoxConstraints(minHeight: 42),
    decoration: BoxDecoration(
      color: tokens.surface,
      borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
      border: Border.all(color: tokens.border),
    ),
    child: LayoutBuilder(
      builder: (context, c) {
        return Theme(
          data: theme.copyWith(
            hoverColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
          ),
          child: PopupMenuButton<Reader>(
            enabled: onChanged != null,
            initialValue: selectedReader,
            tooltip: '选择读卡设备',
            offset: const Offset(0, 46),
            constraints: BoxConstraints.tightFor(width: c.maxWidth),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.mediumRadius),
              side: BorderSide(color: tokens.border),
            ),
            color: tokens.surfaceElevated,
            elevation: 10,
            onSelected: onChanged,
            child: GestureDetector(
              onLongPress: () {
                if (selectedReader != null) {
                  final eid = _formatReaderEid(
                    selectedReader,
                    showFullEid: true,
                  );
                  if (eid != null) {
                    Clipboard.setData(ClipboardData(text: eid));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制读卡器 EID'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  }
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: selectedReader != null
                            ? tokens.success
                            : tokens.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _getReaderIcon(
                      selectedReader,
                      context,
                      size: 16,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        selectedReader?.name.split('|').first.trim() ??
                            '选择读卡器 / 卡槽',
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    if (readers.length > 1) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: tokens.neutralPillDecoration(radius: 6),
                        child: Text(
                          '${readers.length}',
                          style: tokens.tabularStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 17,
                      color: tokens.textTertiary,
                    ),
                  ],
                ),
              ),
            ),
            itemBuilder: (context) {
              onOpen?.call();
              return readers.map((r) {
                final isSelected = r == selectedReader;
                final isPersistent = ReaderHelper.isPersistent(r.id);

                final transportTone =
                    ReaderHelper.getIconColor(r.id, context) ?? tokens.primary;
                return PopupMenuItem<Reader>(
                  value: r,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    decoration: isSelected
                        ? BoxDecoration(
                            color: tokens.surfaceActive,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: tokens.borderActive.withValues(alpha: 0.65),
                              width: 1.2,
                            ),
                          )
                        : null,
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: transportTone.withValues(
                              alpha: tokens.isDark ? 0.18 : 0.11,
                            ),
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: transportTone.withValues(
                                alpha: tokens.isDark ? 0.40 : 0.28,
                              ),
                            ),
                          ),
                          child: Center(
                            child: _getReaderIcon(
                              r,
                              context,
                              size: 15,
                              color: transportTone,
                            ),
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                r.name,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isSelected
                                      ? tokens.primary
                                      : tokens.textPrimary,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontSize: 13.5,
                                ),
                              ),
                              if (_formatReaderEid(
                                    r,
                                    showFullEid: showFullEid,
                                  ) !=
                                  null)
                                Text(
                                  _formatReaderEid(
                                    r,
                                    showFullEid: showFullEid,
                                  )!,
                                  style: tokens.tabularStyle(
                                    fontSize: 10.5,
                                    color: tokens.textTertiary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (isSelected)
                          Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: tokens.primary,
                          )
                        else if (isPersistent && onRemove != null)
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            tooltip: '移除设备',
                            onPressed: () {
                              Navigator.pop(context);
                              onRemove(r);
                            },
                            color: tokens.danger,
                          ),
                      ],
                    ),
                  ),
                );
              }).toList();
            },
          ),
        );
      },
    ),
  );
}

Widget _getReaderIcon(
  Reader? reader,
  BuildContext context, {
  double size = 18,
  Color? color,
}) {
  final iconColor = ReaderHelper.getIconColor(
    reader?.id,
    context,
    overrideColor: color,
  );
  final apiIcon = ReaderApiIcon.forReaderId(
    reader?.id,
    context: context,
    size: size,
    color: iconColor,
  );
  if (apiIcon != null) return apiIcon;

  return Icon(
    ReaderHelper.getIconData(reader?.id),
    size: size,
    color: iconColor,
  );
}

String? _formatReaderEid(Reader? reader, {required bool showFullEid}) {
  if (reader == null) return null;
  final eid = reader.eid;
  if (eid == null || eid.isEmpty) return null;
  return ProfileRedaction.redactEid(eid, revealFull: showFullEid);
}
