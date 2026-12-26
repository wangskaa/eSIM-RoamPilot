import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../adapter/composite_adapter.dart';
import '../../pages/app_logs_page.dart';
import '../../services/diagnostics_service.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/loading_spinner.dart';
import '../common/pilot_visuals.dart';

/// Embedded diagnostics view displayed on empty reader or card detection screens.
class ReaderDiagnosticsView extends StatefulWidget {
  const ReaderDiagnosticsView({
    super.key,
    this.initiallyExpanded = true,
    this.onRescanRequested,
  });

  final bool initiallyExpanded;
  final Future<void> Function()? onRescanRequested;

  @override
  State<ReaderDiagnosticsView> createState() => _ReaderDiagnosticsViewState();
}

class _ReaderDiagnosticsViewState extends State<ReaderDiagnosticsView> {
  DiagnosticsSnapshot? _snapshot;
  bool _loading = true;
  String? _error;
  bool _showFullReport = false;

  @override
  void initState() {
    super.initState();
    _loadDiagnostics();
  }

  Future<void> _loadDiagnostics() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snap = await DiagnosticsService.collect(
        adapter: CompositeAdapter(),
        maxLogLines: 60,
      );
      if (mounted) {
        setState(() {
          _snapshot = snap;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _handleRescan() async {
    if (widget.onRescanRequested != null) {
      await widget.onRescanRequested!();
    } else {
      try {
        await CompositeAdapter().listReaders(force: true);
      } catch (_) {}
    }
    await _loadDiagnostics();
  }

  void _copyReport(BuildContext context) {
    final text = _snapshot?.reportText;
    if (text == null || text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('完整诊断报告已复制到剪贴板，可直接粘贴发送给开发者排查'),
        duration: Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
              child: Row(
                children: [
                  PilotIconBox(
                    icon: Icons.troubleshoot_rounded,
                    tone: tokens.primary,
                    size: 38,
                    iconSize: 19,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '硬件与接口诊断报告',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: tokens.semanticPillDecoration(
                                tokens.primary,
                                radius: 5,
                              ),
                              child: Text(
                                'v1.3',
                                style: tokens.tabularStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: tokens.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '未检测到读卡器时的底层状态排查',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_loading)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: LoadingSpinner(size: 18, color: tokens.primary),
                    )
                  else
                    IconButton(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: tokens.textPrimary,
                      ),
                      tooltip: '刷新诊断',
                      onPressed: _handleRescan,
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.borderSubtle),
            if (_loading && _snapshot == null)
              Padding(
                padding: const EdgeInsets.all(28),
                child: Center(
                  child: Column(
                    children: [
                      LoadingSpinner(size: 26, color: tokens.primary),
                      const SizedBox(height: 12),
                      Text(
                        '正在采集底层 Telephony / OMAPI / 系统特性诊断数据...',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (_error != null && _snapshot == null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: tokens.semanticPillDecoration(
                    tokens.danger,
                    radius: tokens.smallRadius,
                  ),
                  child: Text(
                    '采集诊断失败: $_error',
                    style: TextStyle(fontSize: 12.5, color: tokens.danger),
                  ),
                ),
              )
            else if (_snapshot != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ..._snapshot!.hints.map((h) => _buildHintCard(context, h)),
                    if (_snapshot!.hints.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: tokens.semanticPillDecoration(
                          tokens.success,
                          radius: tokens.smallRadius,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              color: tokens.success,
                              size: 19,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '各硬件接口配置正常。如需外接读卡器请检查物理连接。',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.success,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: _showFullReport ? 440 : 196,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.mediumRadius),
                    border: Border.all(color: tokens.border),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      _snapshot!.reportText,
                      style: tokens.monoStyle(
                        fontSize: 11,
                        height: 1.48,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Text(
                      '已脱敏 (ICCID/EID 已隐藏)',
                      style: TextStyle(
                        fontSize: 11,
                        color: tokens.textTertiary,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () =>
                          setState(() => _showFullReport = !_showFullReport),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: tokens.primary,
                      ),
                      child: Text(
                        _showFullReport ? '收起报告' : '展开完整报告',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton.icon(
                          icon: const Icon(Icons.copy_rounded, size: 17),
                          label: const Text(
                            '一键复制完整诊断报告',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.primarySolid,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                tokens.smallRadius,
                              ),
                            ),
                          ),
                          onPressed: () => _copyReport(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 44,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.terminal_rounded, size: 17),
                        label: const Text(
                          '运行日志',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: tokens.textPrimary,
                          backgroundColor: tokens.surfaceElevated,
                          side: BorderSide(color: tokens.border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              tokens.smallRadius,
                            ),
                          ),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const AppLogsPage(),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHintCard(BuildContext context, DiagnosticHint hint) {
    final tokens = PilotThemeTokens.of(context);
    final (color, iconData) = switch (hint.severity) {
      DiagnosticSeverity.error => (tokens.danger, Icons.error_outline_rounded),
      DiagnosticSeverity.warning => (
        tokens.warning,
        Icons.warning_amber_rounded,
      ),
      DiagnosticSeverity.info => (tokens.primary, Icons.info_outline_rounded),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: tokens.semanticPillDecoration(
        color,
        radius: tokens.smallRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(iconData, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${hint.titleZh} (${hint.titleEn})',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          if (hint.detailZh != null || hint.detailEn != null) ...[
            const SizedBox(height: 6),
            Text(
              hint.detailZh ?? hint.detailEn!,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: tokens.textSecondary,
              ),
            ),
          ],
          if (hint.actionZh != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: color.withValues(alpha: tokens.isDark ? 0.22 : 0.14),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '解决建议: ${hint.actionZh}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
