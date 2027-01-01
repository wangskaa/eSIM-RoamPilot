import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import '../adapter/composite_adapter.dart';
import '../l10n/app_localizations.dart';
import '../services/diagnostics_service.dart';
import '../services/log_buffer.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class AppLogsPage extends StatefulWidget {
  const AppLogsPage({super.key});

  @override
  State<AppLogsPage> createState() => _AppLogsPageState();
}

class _AppLogsPageState extends State<AppLogsPage> {
  final List<LogRecord> _logs = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  StreamSubscription<LogRecord>? _subscription;
  StreamSubscription<void>? _clearSubscription;
  Timer? _flushTimer;
  bool _autoScroll = true;
  String _levelFilter = 'ALL'; // 'ALL' | 'WARN' | 'ERR'

  static const Duration _flushInterval = Duration(milliseconds: 100);

  @override
  void initState() {
    super.initState();
    _loadLogs();
    _subscription = Logger.root.onRecord.listen(_onRecord);
    _clearSubscription = LogBuffer().onCleared.listen((_) {
      if (mounted) setState(_logs.clear);
    });
  }

  void _onRecord(LogRecord record) {
    if (!mounted) return;
    _logs.add(record);
    if (_logs.length > 1000) {
      _logs.removeRange(0, _logs.length - 1000);
    }
    _flushTimer ??= Timer(_flushInterval, _flush);
  }

  void _flush() {
    _flushTimer = null;
    if (!mounted) return;
    setState(() {});
    if (_autoScroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      });
    }
  }

  void _loadLogs() {
    setState(() {
      _logs.clear();
      _logs.addAll(LogBuffer().logs);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _clearSubscription?.cancel();
    _flushTimer?.cancel();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Color _levelColor(PilotThemeTokens tokens, Level level) {
    if (level >= Level.SEVERE) return tokens.danger;
    if (level >= Level.WARNING) return tokens.warning;
    if (level >= Level.INFO) return tokens.secondary;
    return tokens.textSecondary;
  }

  String _levelBadge(Level level) {
    if (level >= Level.SEVERE) return 'ERR';
    if (level >= Level.WARNING) return 'WARN';
    return 'INFO';
  }

  List<LogRecord> get _filteredLogs {
    final query = _searchController.text.trim().toLowerCase();
    return _logs.where((l) {
      if (_levelFilter == 'WARN' &&
          !(l.level >= Level.WARNING && l.level < Level.SEVERE)) {
        return false;
      }
      if (_levelFilter == 'ERR' && l.level < Level.SEVERE) {
        return false;
      }
      if (query.isEmpty) return true;
      return l.loggerName.toLowerCase().contains(query) ||
          l.message.toLowerCase().contains(query) ||
          (l.error?.toString().toLowerCase().contains(query) ?? false);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 10;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final warnCount = _logs
        .where((l) => l.level >= Level.WARNING && l.level < Level.SEVERE)
        .length;
    final errCount = _logs.where((l) => l.level >= Level.SEVERE).length;
    final visibleLogs = _filteredLogs;

    Widget buildFilterCard({
      required String id,
      required String label,
      required int count,
      required Color tone,
    }) {
      final selected = _levelFilter == id;
      return Semantics(
        button: true,
        selected: selected,
        label: '$label $count',
        child: Material(
          color: selected
              ? Color.alphaBlend(
                  tone.withValues(alpha: tokens.isDark ? 0.20 : 0.10),
                  tokens.surface,
                )
              : tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            side: BorderSide(
              color: selected ? tone : tokens.border,
              width: selected ? 1.4 : 1.0,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            onTap: () => setState(() => _levelFilter = id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$count',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.tabularStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: tone,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return StyledHeaderScaffold(
      title: l10n.applicationLogs,
      subtitle: '${_logs.length} 条内存环形日志 · 实时脱敏追踪',
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: buildFilterCard(
                        id: 'ALL',
                        label: isZh ? '全部日志' : 'ALL',
                        count: _logs.length,
                        tone: tokens.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: buildFilterCard(
                        id: 'WARN',
                        label: isZh ? '告警 WARN' : 'WARN',
                        count: warnCount,
                        tone: tokens.warning,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: buildFilterCard(
                        id: 'ERR',
                        label: isZh ? '错误 ERR' : 'ERR',
                        count: errCount,
                        tone: tokens.danger,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 38,
                  child: TextField(
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    style: tokens.tabularStyle(
                      fontSize: 12.5,
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: isZh
                          ? '筛选模块名或日志关键字…'
                          : 'Filter logger or keyword…',
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 17,
                        color: tokens.textSecondary,
                      ),
                      contentPadding: EdgeInsets.zero,
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l10n.clear,
                              icon: const Icon(Icons.close_rounded, size: 16),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: visibleLogs.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PilotIconBox(
                            icon: Icons.terminal_rounded,
                            tone: tokens.textTertiary,
                            size: 48,
                            iconSize: 22,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _logs.isEmpty ? '暂无运行日志记录' : '当前筛选条件下无匹配日志',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(tokens.cardRadius),
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.all(10),
                        itemCount: visibleLogs.length,
                        itemBuilder: (context, index) {
                          final log = visibleLogs[index];
                          final levelTone = _levelColor(tokens, log.level);
                          final badge = _levelBadge(log.level);
                          final ms = (log.time.millisecond ~/ 10)
                              .toString()
                              .padLeft(2, '0');
                          final ts =
                              '${log.time.hour.toString().padLeft(2, '0')}:'
                              '${log.time.minute.toString().padLeft(2, '0')}:'
                              '${log.time.second.toString().padLeft(2, '0')}.$ms';
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: tokens.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: tokens.borderSubtle),
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(color: levelTone, width: 3),
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '[$badge] ${log.loggerName}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: tokens.monoStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: levelTone,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        ts,
                                        style: tokens.tabularStyle(
                                          fontSize: 11,
                                          color: tokens.textTertiary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  SelectableText.rich(
                                    TextSpan(
                                      style: tokens.monoStyle(
                                        fontSize: 11.5,
                                        height: 1.44,
                                        color: log.level >= Level.WARNING
                                            ? levelTone
                                            : tokens.textPrimary,
                                      ),
                                      children: [
                                        TextSpan(
                                          text: DiagnosticsService.redact(
                                            log.message,
                                          ),
                                        ),
                                        if (log.error != null)
                                          TextSpan(
                                            text:
                                                '\nERR: ${DiagnosticsService.redact('${log.error}')}',
                                            style: TextStyle(
                                              color: tokens.danger,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        if (log.stackTrace != null)
                                          TextSpan(
                                            text:
                                                '\n${DiagnosticsService.redact('${log.stackTrace}')}',
                                            style: TextStyle(
                                              color: tokens.danger,
                                              fontSize: 10.5,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(10, 8, 10, bottomPad),
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(top: BorderSide(color: tokens.borderSubtle)),
            ),
            child: Row(
              children: [
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 44,
                  ),
                  icon: Icon(
                    Icons.refresh_rounded,
                    color: tokens.textPrimary,
                    size: 20,
                  ),
                  onPressed: _loadLogs,
                  tooltip: l10n.refreshReload,
                ),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 44,
                  ),
                  style: _autoScroll
                      ? IconButton.styleFrom(
                          backgroundColor: tokens.surfaceActive,
                          side: BorderSide(
                            color: tokens.borderActive.withValues(alpha: 0.65),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        )
                      : null,
                  icon: Icon(
                    _autoScroll
                        ? Icons.vertical_align_bottom_rounded
                        : Icons.vertical_align_center_rounded,
                    color: _autoScroll ? tokens.primary : tokens.textSecondary,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _autoScroll = !_autoScroll),
                  tooltip: l10n.toggleAutoScroll,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      height: 38,
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.troubleshoot_rounded, size: 16),
                        label: const Text(
                          '复制排查报告',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              tokens.smallRadius,
                            ),
                          ),
                        ),
                        onPressed: () async {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('正在收集底层硬件与读卡器诊断信息...'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                          try {
                            final snap = await DiagnosticsService.collect(
                          adapter: CompositeAdapter(),
                          maxLogLines: 120,
                        );
                        await Clipboard.setData(
                          ClipboardData(text: snap.reportText),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('完整硬件与读卡器排查报告已复制到剪贴板'),
                              duration: Duration(seconds: 4),
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('生成报告失败: $e')),
                          );
                        }
                      }
                    },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 46,
                    minHeight: 44,
                  ),
                  icon: Icon(
                    Icons.delete_sweep_outlined,
                    size: 20,
                    color: _logs.isEmpty ? tokens.textDisabled : tokens.danger,
                  ),
                  tooltip: '清空日志',
                  onPressed: _logs.isEmpty
                      ? null
                      : () async {
                          await LogBuffer().clear();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已清空本地应用日志')),
                            );
                          }
                        },
                ),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: 46,
                    minHeight: 44,
                  ),
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 19,
                    color: tokens.textPrimary,
                  ),
                  tooltip: '复制脱敏日志',
                  onPressed: () {
                    final text = _logs
                        .map(
                          (l) => DiagnosticsService.redact(
                            '${l.time} [${l.loggerName}] ${l.level}: ${l.message}',
                          ),
                        )
                        .join('\n');
                    Clipboard.setData(ClipboardData(text: text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.appLogsCopied)),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
