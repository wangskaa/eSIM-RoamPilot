import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import '../services/diagnostics_service.dart';
import '../services/log_buffer.dart';
import '../theme/pilot_theme_tokens.dart';

const List<String> _monoFallback = <String>[
  'IBMPlexMono',
  'Menlo',
  'SF Mono',
  'Monaco',
  'Consolas',
  'DejaVu Sans Mono',
  'Roboto Mono',
  'Courier New',
  'monospace',
];

const TextStyle _monoStyle = TextStyle(
  fontFamily: 'IBMPlexMono',
  fontFamilyFallback: _monoFallback,
  fontSize: 11.5,
  height: 1.45,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Titanium-styled live APDU & runtime log tail docked under the Home Cockpit
/// when Developer Mode is enabled, with bottom safe clearance for the mobile
/// Floating Island Dock.
class LogConsole extends StatefulWidget {
  const LogConsole({
    super.key,
    required this.onClose,
    this.onResize,
    this.maxLines = 1000,
  });

  final VoidCallback onClose;
  final ValueChanged<double>? onResize;
  final int maxLines;

  @override
  State<LogConsole> createState() => _LogConsoleState();
}

class _LogConsoleState extends State<LogConsole> {
  final List<LogRecord> _records = [];
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<LogRecord>? _subscription;
  Timer? _flushTimer;
  bool _follow = true;
  String _filter = '';
  Level _minLevel = Level.ALL;

  static const Duration _flushInterval = Duration(milliseconds: 100);

  @override
  void initState() {
    super.initState();
    final existing = LogBuffer().logs;
    _records.addAll(
      existing.length > widget.maxLines
          ? existing.sublist(existing.length - widget.maxLines)
          : existing,
    );
    _subscription = Logger.root.onRecord.listen(_onRecord);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
  }

  void _onRecord(LogRecord record) {
    if (!mounted) return;
    _records.add(record);
    final excess = _records.length - widget.maxLines;
    if (excess > 0) _records.removeRange(0, excess);
    _flushTimer ??= Timer(_flushInterval, _flush);
  }

  void _flush() {
    _flushTimer = null;
    if (!mounted) return;
    setState(() {});
    if (_follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEnd());
    }
  }

  void _scrollToEnd() {
    if (!_scrollController.hasClients) return;
    _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _flushTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  List<LogRecord> get _visible {
    final needle = _filter.toLowerCase();
    return _records.where((record) {
      if (record.level < _minLevel) return false;
      if (needle.isEmpty) return true;
      return record.message.toLowerCase().contains(needle) ||
          record.loggerName.toLowerCase().contains(needle);
    }).toList();
  }

  _LevelPalette _paletteFor(Level level, PilotThemeTokens tokens) {
    if (level >= Level.SEVERE) {
      return _LevelPalette(tokens.danger, 'ERR');
    }
    if (level >= Level.WARNING) {
      return _LevelPalette(tokens.warning, 'WRN');
    }
    if (level >= Level.INFO) {
      return _LevelPalette(tokens.textPrimary, 'INF');
    }
    return _LevelPalette(tokens.textTertiary, 'DBG');
  }

  Future<void> _copyAll() async {
    final text = _visible
        .map(
          (record) => DiagnosticsService.redact(
            '${record.time.toIso8601String()} ${record.level.name} '
            '${record.loggerName}: ${record.message}',
          ),
        )
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已复制 ${_visible.length} 行日志'),
        behavior: SnackBarBehavior.floating,
        width: 240,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final records = _visible;
    final isMobileWidth = MediaQuery.sizeOf(context).width < 840;
    final bottomClearance =
        MediaQuery.paddingOf(context).bottom + (isMobileWidth ? 76.0 : 10.0);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.onResize != null) _buildResizeHandle(tokens),
          _buildHeader(tokens, records.length),
          Expanded(
            child: records.isEmpty
                ? Center(
                    child: Text(
                      _records.isEmpty ? '等待日志流输出…' : '当前过滤条件下无匹配日志',
                      style: _monoStyle.copyWith(color: tokens.textSecondary),
                    ),
                  )
                : Scrollbar(
                    controller: _scrollController,
                    thumbVisibility: true,
                    child: ListView.builder(
                      controller: _scrollController,
                      primary: false,
                      padding: EdgeInsets.fromLTRB(4, 6, 12, bottomClearance),
                      itemCount: records.length,
                      itemBuilder: (context, index) =>
                          _buildRow(records[index], tokens),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(PilotThemeTokens tokens, int shown) {
    final actions = <Widget>[
      _IconAction(
        icon: _follow
            ? Icons.vertical_align_bottom_rounded
            : Icons.pause_rounded,
        tooltip: _follow ? '自动跟随新日志' : '已暂停滚动',
        active: _follow,
        onPressed: () => setState(() {
          _follow = !_follow;
          if (_follow) _scrollToEnd();
        }),
      ),
      _IconAction(
        icon: Icons.copy_rounded,
        tooltip: '复制当前日志',
        onPressed: _copyAll,
      ),
      _IconAction(
        icon: Icons.playlist_remove_rounded,
        tooltip: '清空控制台',
        onPressed: () => setState(_records.clear),
      ),
      _IconAction(
        icon: Icons.close_rounded,
        tooltip: '关闭控制台',
        onPressed: widget.onClose,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Container(
            padding: const EdgeInsets.fromLTRB(10, 2, 4, 6),
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(bottom: BorderSide(color: tokens.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.terminal_rounded,
                      size: 15,
                      color: tokens.primary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '控制台',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _Pill(
                      text: '$shown',
                      colour: tokens.primary.withValues(alpha: 0.14),
                      textColour: tokens.primary,
                    ),
                    const Spacer(),
                    ...actions,
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Expanded(child: _buildFilterField(tokens)),
                    const SizedBox(width: 8),
                    _buildLevelSelector(tokens),
                  ],
                ),
              ],
            ),
          );
        }

        return Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: tokens.surface,
            border: Border(bottom: BorderSide(color: tokens.border)),
          ),
          child: Row(
            children: [
              Icon(Icons.terminal_rounded, size: 15, color: tokens.primary),
              const SizedBox(width: 7),
              Text(
                '控制台',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              _Pill(
                text: '$shown',
                colour: tokens.primary.withValues(alpha: 0.14),
                textColour: tokens.primary,
              ),
              const SizedBox(width: 10),
              Expanded(child: _buildFilterField(tokens)),
              const SizedBox(width: 8),
              _buildLevelSelector(tokens),
              const SizedBox(width: 4),
              ...actions,
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterField(PilotThemeTokens tokens) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(7),
      borderSide: BorderSide(color: tokens.border),
    );
    return SizedBox(
      height: 28,
      child: TextField(
        style: _monoStyle.copyWith(
          fontSize: 11,
          height: 1.0,
          color: tokens.textPrimary,
        ),
        cursorHeight: 12,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          isCollapsed: true,
          hintText: '筛选日志或模块…',
          hintStyle: _monoStyle.copyWith(
            fontSize: 11,
            height: 1.0,
            color: tokens.textTertiary,
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 13,
            color: tokens.textSecondary,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 32,
            minHeight: 28,
          ),
          filled: true,
          fillColor: tokens.cockpitSurface,
          contentPadding: const EdgeInsets.fromLTRB(0, 7, 8, 7),
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(
            borderSide: BorderSide(color: tokens.primary, width: 1.2),
          ),
        ),
        onChanged: (value) => setState(() => _filter = value),
      ),
    );
  }

  Widget _buildResizeHandle(PilotThemeTokens tokens) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) =>
            widget.onResize?.call(details.delta.dy),
        child: SizedBox(
          height: 10,
          width: double.infinity,
          child: Center(
            child: Container(
              width: 44,
              height: 3.5,
              decoration: BoxDecoration(
                color: tokens.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLevelSelector(PilotThemeTokens tokens) {
    const levels = <(String, Level)>[
      ('全部', Level.ALL),
      ('信息', Level.INFO),
      ('警告', Level.WARNING),
      ('错误', Level.SEVERE),
    ];
    return Tooltip(
      message: '日志级别',
      child: DropdownButtonHideUnderline(
        child: DropdownButton<Level>(
          value: _minLevel,
          isDense: true,
          dropdownColor: tokens.surface,
          borderRadius: BorderRadius.circular(10),
          style: _monoStyle.copyWith(fontSize: 11, color: tokens.textPrimary),
          icon: Icon(
            Icons.arrow_drop_down_rounded,
            size: 16,
            color: tokens.textSecondary,
          ),
          items: [
            for (final (label, level) in levels)
              DropdownMenuItem(value: level, child: Text(label)),
          ],
          onChanged: (value) => setState(() => _minLevel = value ?? Level.ALL),
        ),
      ),
    );
  }

  Widget _buildRow(LogRecord record, PilotThemeTokens tokens) {
    final palette = _paletteFor(record.level, tokens);
    final stamp = record.time.toIso8601String().substring(11, 23);
    final highlight = record.level >= Level.WARNING;

    return Container(
      margin: const EdgeInsets.only(bottom: 1),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: highlight
            ? palette.colour.withValues(alpha: tokens.isDark ? 0.11 : 0.08)
            : null,
        borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 2, 6, 2),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: highlight ? palette.colour : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: SelectableText.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$stamp  ',
              style: TextStyle(color: tokens.textTertiary),
            ),
            TextSpan(
              text: '${palette.tag}  ',
              style: TextStyle(
                color: palette.colour,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text: '${record.loggerName}  ',
              style: TextStyle(color: tokens.primary),
            ),
            TextSpan(
              text: DiagnosticsService.redact(record.message),
              style: TextStyle(color: palette.colour),
            ),
          ],
        ),
        style: _monoStyle,
      ),
      ),
    );
  }
}

class _LevelPalette {
  const _LevelPalette(this.colour, this.tag);

  final Color colour;
  final String tag;
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.text,
    required this.colour,
    required this.textColour,
  });

  final String text;
  final Color colour;
  final Color textColour;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: colour,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: _monoStyle.copyWith(
          fontSize: 10.5,
          height: 1.1,
          color: textColour,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Center(
            child: Icon(
              icon,
              size: 16,
              color: active ? tokens.primary : tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
