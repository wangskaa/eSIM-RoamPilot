import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/remote_gateway_service.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/pilot_visuals.dart';
import '../glass/glass_surface.dart';

/// Live 5-minute temporary OTP / Keep-Alive session banner with circular
/// tabular countdown ring and 1-tap rollback to the default primary card.
class TemporaryOtpSessionBanner extends StatefulWidget {
  const TemporaryOtpSessionBanner({super.key, this.onReverted});

  final Future<void> Function()? onReverted;

  @override
  State<TemporaryOtpSessionBanner> createState() =>
      _TemporaryOtpSessionBannerState();
}

class _TemporaryOtpSessionBannerState extends State<TemporaryOtpSessionBanner> {
  Timer? _ticker;
  bool _reverting = false;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _handleRevertNow() async {
    if (_reverting) return;
    setState(() => _reverting = true);
    try {
      await RemoteGatewayService.instance.revertProfile();
      if (widget.onReverted != null) {
        await widget.onReverted!();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已切回默认主卡并恢复网络状态')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('切回默认主卡失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _reverting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snap = RemoteGatewayService.instance.activeTemporarySession;
    if (snap == null) return const SizedBox.shrink();

    final tokens = PilotThemeTokens.of(context);
    final isGlass = AppSettings().enableGlassUi || tokens.isGlass;
    final target = (snap['target']?.toString() ?? '临时接码卡').trim();
    final returnTo = (snap['returnTo']?.toString() ?? '默认主卡').trim();
    final state = snap['state']?.toString() ?? 'ready';
    final remainSec = (snap['remainingSeconds'] as int?) ?? 0;
    final totalSec = math.max(300, remainSec);
    final progress = (remainSec / totalSec).clamp(0.02, 1.0);
    final mm = (remainSec ~/ 60).toString().padLeft(2, '0');
    final ss = (remainSec % 60).toString().padLeft(2, '0');

    final stateLabel = switch (state) {
      'waiting_for_service' => '基带搜网握手中',
      'ready' => '临时接码就绪',
      _ => '切卡同步中',
    };

    final content = Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: isGlass ? Colors.transparent : tokens.surfaceActive,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: isGlass
            ? null
            : Border.all(color: tokens.warning.withValues(alpha: 0.6), width: 1.4),
      ),
      child: Row(
        children: [
          KeepAliveRingDial(
            progress: progress,
            centerText: '$mm:$ss',
            subText: '倒计时',
            size: 50,
            accentColor: tokens.warning,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.warning.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        stateLabel,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: tokens.warning,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        target,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '到期后自动回滚至主卡：$returnTo',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 44,
            child: FilledButton.tonalIcon(
              onPressed: _reverting ? null : _handleRevertNow,
              icon: _reverting
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.undo_rounded, size: 16),
              label: const Text('切回主卡'),
            ),
          ),
        ],
      ),
    );

    if (isGlass) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: GlassSurface(
          radius: tokens.cardRadius,
          accentColor: tokens.warning,
          child: content,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: content,
    );
  }
}
