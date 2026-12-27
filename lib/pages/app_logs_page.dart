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
  StreamSubscription<LogRecord>? _subscription;
  StreamSubscription<void>? _clearSubscription;
  Timer? _flushTimer;
  bool _autoScroll = true;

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
    super.dispose();
  }

  Color _levelColor(PilotThemeTokens tokens, Level level) {
    if (level >= Level.SEVERE) return tokens.danger;
    if (level >= Level.WARNING) return tokens.warning;
    if (level >= Level.INFO) return tokens.textPrimary;
    return tokens.textSecondary;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 10;

    return StyledHeaderScaffold(
      title: l10n.applicationLogs,
      subtitle: '${_logs.length} 条内存环形日志 · 实时脱敏追踪',
      body: Column(
        children: [
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 12, 12, 10),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: _logs.isEmpty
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
                            '暂无运行日志记录',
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
                        padding: const EdgeInsets.all(12),
                        itemCount: _logs.length,
                        itemBuilder: (context, index) {
                          final log = _logs[index];
                          final levelTone = _levelColor(tokens, log.level);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: SelectableText.rich(
                              TextSpan(
                                style: tokens.monoStyle(
                                  fontSize: 11.5,
                                  height: 1.48,
                                ),
                                children: [
                                  TextSpan(
                                    text:
                                        '${log.time.hour.toString().padLeft(2, '0')}:'
                                        '${log.time.minute.toString().padLeft(2, '0')}:'
                                        '${log.time.second.toString().padLeft(2, '0')} ',
                                    style: TextStyle(
                                      color: tokens.textTertiary,
                                      fontSize: 11,
                                    ),
                                  ),
                                  TextSpan(
                                    text: '[${log.loggerName}] ',
                                    style: TextStyle(
                                      color: tokens.accentForKey(log.loggerName),
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  TextSpan(
                                    text: log.message,
                                    style: TextStyle(
                                      color: levelTone,
                                      fontWeight: log.level >= Level.WARNING
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  if (log.error != null)
                                    TextSpan(
                                      text: '\nERR: ${log.error}',
                                      style: TextStyle(
                                        color: tokens.danger,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  if (log.stackTrace != null)
                                    TextSpan(
                                      text: '\n${log.stackTrace}',
                                      style: TextStyle(
                                        color: tokens.danger,
                                        fontSize: 10.5,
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
                  tooltip: '复制原始日志',
                  onPressed: () {
                    final text = _logs
                        .map(
                          (l) =>
                              '${l.time} [${l.loggerName}] ${l.level}: ${l.message}',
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
