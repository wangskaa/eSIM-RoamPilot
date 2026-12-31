import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/shizuku_bundle.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/pilot_visuals.dart';
import '../common/simple_dialog_container.dart';

/// Shizuku state plus the one action that is useful right now.
class ShizukuStatusTile extends StatefulWidget {
  const ShizukuStatusTile({super.key});

  @override
  State<ShizukuStatusTile> createState() => _ShizukuStatusTileState();
}

class _ShizukuStatusTileState extends State<ShizukuStatusTile>
    with WidgetsBindingObserver {
  ShizukuBundleStatus? _status;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await ShizukuBundle.status();
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (mounted) setState(() => _status = ShizukuBundleStatus.unknown);
    }
  }

  Future<void> _act() async {
    final status = _status;
    if (status == null || _busy) return;

    if (status.needsInstall) {
      setState(() => _busy = true);
      try {
        final outcome = await ShizukuBundle.install();
        if (!mounted) return;
        if (outcome == 'settings_opened') {
          _toast('请先允许本应用「安装未知应用」，再回来点一次安装');
        } else if (outcome == 'installer_opened') {
          _toast('下载完成，已打开安装程序，请确认安装 Shizuku');
        } else if (outcome == 'already_installed') {
          _toast('Shizuku 已安装');
        }
      } catch (e) {
        _toast('安装失败: $e');
      } finally {
        if (mounted) setState(() => _busy = false);
        await _refresh();
      }
      return;
    }

    if (status.needsStart) {
      await _showStartGuide(status);
      return;
    }

    await ShizukuBundle.launch();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 5)),
    );
  }

  Future<void> _showStartGuide(ShizukuBundleStatus status) async {
    final command = status.starterCommand;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: '启动 Shizuku',
          secondaryActionLabel: '关闭',
          onSecondaryAction: () => Navigator.pop(dialogCtx),
          primaryActionLabel: '打开 Shizuku',
          onPrimaryAction: () async {
            Navigator.pop(dialogCtx);
            await ShizukuBundle.launch();
          },
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Shizuku 已安装，但服务端没有运行。手机未 Root 时，每次重启后都需要从电脑执行一次下面的命令：',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.smallRadius),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (command != null) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'ADB SHELL',
                              style: tokens.tabularStyle(
                                fontSize: 10.5,
                                weight: FontWeight.w700,
                                color: tokens.textTertiary,
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: command),
                                );
                                _toast('启动命令已复制');
                              },
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 36,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.copy_rounded,
                                        size: 13.5,
                                        color: tokens.primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '复制命令',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                      ],
                      SelectableText(
                        command ?? '（未找到启动器，请在 Shizuku 应用内按提示启动）',
                        style: tokens.monoStyle(
                          fontSize: 11.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '1. 手机开启「USB 调试」并连接电脑\n'
                  '2. 在电脑终端粘贴上面的命令执行\n'
                  '3. 回到这里下拉刷新',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.6,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final status = _status;

    final (Color tone, String subtitle) = switch (status) {
      null => (tokens.textSecondary, '正在检查…'),
      final s when s.ready => (
        tokens.success,
        '运行中${s.versionName == null ? '' : ' · v${s.versionName}'}',
      ),
      final s when s.installed => (
        tokens.warning,
        '已安装${s.versionName == null ? '' : ' v${s.versionName}'}，服务端未运行 · 需要 ADB 启动',
      ),
      _ => (tokens.textSecondary, '未安装 · 点此从 GitHub 下载并安装'),
    };

    final actionLabel = switch (status) {
      null => null,
      final s when s.ready => '打开',
      final s when s.installed => '启动指引',
      _ => '安装',
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: status?.ready == true
              ? tokens.success.withValues(alpha: 0.45)
              : (status?.installed == true
                    ? tokens.warning.withValues(alpha: 0.45)
                    : tokens.border),
        ),
      ),
      child: Row(
        children: [
          PilotIconBox(
            icon: Icons.developer_mode_rounded,
            tone: tone,
            size: 38,
            iconSize: 19,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Shizuku（QRTR / SE HAL 必需）',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: tokens.tabularStyle(fontSize: 12, color: tone),
                ),
              ],
            ),
          ),
          if (_busy)
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: tokens.primary,
              ),
            )
          else if (actionLabel != null)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(64, 44),
              ),
              onPressed: _act,
              child: Text(actionLabel),
            ),
        ],
      ),
    );
  }
}
