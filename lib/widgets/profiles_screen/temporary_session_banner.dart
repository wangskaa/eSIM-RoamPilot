import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/remote_gateway_service.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/loading_spinner.dart';

/// Live 5-minute temporary OTP / Keep-Alive session banner with unobstructed
/// tabular countdown keycap, full-width card route strip, linear progress drain,
/// and 1-tap rollback to the default primary card.
class TemporaryOtpSessionBanner extends StatefulWidget {
  const TemporaryOtpSessionBanner({
    super.key,
    this.onReverted,
    @visibleForTesting this.debugSessionSnapshot,
  });

  final Future<void> Function()? onReverted;
  @visibleForTesting
  final Map<String, Object?>? debugSessionSnapshot;

  @override
  State<TemporaryOtpSessionBanner> createState() =>
      _TemporaryOtpSessionBannerState();
}

class _TemporaryOtpSessionBannerState extends State<TemporaryOtpSessionBanner>
    with WidgetsBindingObserver {
  final ValueNotifier<int> _tickNotifier = ValueNotifier<int>(0);
  Timer? _ticker;
  bool _reverting = false;
  bool _tabActive = true;
  bool? _lastHealthyTone;
  bool _isForeground = _isLifecycleForeground(
    WidgetsBinding.instance.lifecycleState,
  );

  static bool _isLifecycleForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RemoteGatewayService.instance.hasActiveTemporarySession.addListener(
      _onSessionPresenceChanged,
    );
    RemoteGatewayService.instance.temporarySessionRevision.addListener(
      _onSessionPresenceChanged,
    );
    _syncTicker();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextTabActive = TickerMode.valuesOf(context).enabled;
    if (_tabActive == nextTabActive) return;
    _tabActive = nextTabActive;
    _syncTicker();
    if (_tabActive &&
        _isForeground &&
        RemoteGatewayService.instance.activeTemporarySession != null) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _ticker = null;
    _tickNotifier.dispose();
    RemoteGatewayService.instance.hasActiveTemporarySession.removeListener(
      _onSessionPresenceChanged,
    );
    RemoteGatewayService.instance.temporarySessionRevision.removeListener(
      _onSessionPresenceChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextForeground = _isLifecycleForeground(state);
    if (_isForeground == nextForeground) return;
    _isForeground = nextForeground;
    _syncTicker();
    if (_isForeground &&
        _tabActive &&
        mounted &&
        RemoteGatewayService.instance.activeTemporarySession != null) {
      setState(() {});
    }
  }

  void _onSessionPresenceChanged() {
    if (!mounted) return;
    _syncTicker();
    setState(() {});
  }

  Map<String, Object?>? get _effectiveSession =>
      widget.debugSessionSnapshot ??
      RemoteGatewayService.instance.activeTemporarySession;

  void _syncTicker() {
    final hasSession = _effectiveSession != null;
    final shouldTick =
        widget.debugSessionSnapshot == null &&
        _isForeground &&
        _tabActive &&
        hasSession;
    if (shouldTick && _ticker == null) {
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final snap = _effectiveSession;
        if (snap == null) {
          _syncTicker();
          setState(() {});
          return;
        }
        final state = snap['state']?.toString() ?? 'ready';
        final remainSec = math.max(0, (snap['remainingSeconds'] as int?) ?? 0);
        final healthyTone = state == 'ready' && remainSec > 45;
        if (_lastHealthyTone != null && _lastHealthyTone != healthyTone) {
          setState(() {});
          return;
        }
        _tickNotifier.value++;
      });
    } else if (!shouldTick && _ticker != null) {
      _ticker?.cancel();
      _ticker = null;
    }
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
    final snap = _effectiveSession;
    if (snap == null) return const SizedBox.shrink();

    final tokens = PilotThemeTokens.of(context);
    final target = (snap['target']?.toString() ?? '临时接码卡').trim();
    final returnTo = (snap['returnTo']?.toString() ?? '默认主卡').trim();
    final state = snap['state']?.toString() ?? 'ready';
    final remainSec = math.max(0, (snap['remainingSeconds'] as int?) ?? 0);
    final isReady = state == 'ready';
    final healthyTone = isReady && remainSec > 45;
    _lastHealthyTone = healthyTone;
    final accentTone = healthyTone ? tokens.success : tokens.warning;
    final mm = (remainSec ~/ 60).toString().padLeft(2, '0');
    final ss = (remainSec % 60).toString().padLeft(2, '0');

    final stateLabel = switch (state) {
      'waiting_for_service' => '基带搜网握手中',
      'ready' => '临时接码就绪',
      _ => '切卡同步中',
    };

    return Semantics(
      container: true,
      label: '$stateLabel，剩余 $mm 分 $ss 秒，当前驻留 $target，到期回滚主卡 $returnTo',
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Container(
          key: const ValueKey('temporary-otp-session-banner'),
          padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
          decoration: BoxDecoration(
            color: tokens.surfaceActive,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(
              color: accentTone.withValues(alpha: 0.65),
              width: 1.4,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Row 1: Semantic live badge + unobstructed tabular countdown keycap + 1-tap rollback CTA
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: tokens.semanticPillDecoration(
                            accentTone,
                            radius: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: accentTone,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                stateLabel,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: accentTone,
                                ),
                              ),
                            ],
                          ),
                        ),
                        RepaintBoundary(
                          child: ValueListenableBuilder<int>(
                            valueListenable: _tickNotifier,
                            builder: (context, _, _) {
                              final liveSnap = _effectiveSession ?? snap;
                              final sec = math.max(
                                0,
                                (liveSnap['remainingSeconds'] as int?) ?? 0,
                              );
                              final liveMm =
                                  (sec ~/ 60).toString().padLeft(2, '0');
                              final liveSs =
                                  (sec % 60).toString().padLeft(2, '0');
                              return Container(
                                key: const ValueKey(
                                  'temporary-session-countdown-pill',
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3.5,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.keycapBg,
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: accentTone.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.timer_outlined,
                                      size: 13.5,
                                      color: accentTone,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      '$liveMm:$liveSs',
                                      style: tokens.tabularStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: accentTone,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Center(
                      child: SizedBox(
                        height: 36,
                        child: FilledButton.tonalIcon(
                          onPressed: _reverting ? null : _handleRevertNow,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 11),
                            visualDensity: VisualDensity.compact,
                            tapTargetSize: MaterialTapTargetSize.padded,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                tokens.smallRadius,
                              ),
                            ),
                          ),
                          icon: _reverting
                              ? LoadingSpinner(
                                  size: 13.5,
                                  strokeWidth: 2,
                                  color: tokens.primary,
                                )
                              : const Icon(Icons.undo_rounded, size: 15),
                          label: const Text(
                            '切回主卡',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Row 2: Full-width Card Route Strip (both current temporary card & rollback primary card visible!)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6.5,
                ),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final compactRoute = box.maxWidth < 250;
                    if (compactRoute) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildRouteSegment(
                            icon: Icons.sim_card_rounded,
                            iconColor: accentTone,
                            prefix: '当前驻留',
                            cardName: target,
                            nameColor: tokens.textPrimary,
                          ),
                          const SizedBox(height: 4),
                          _buildRouteSegment(
                            icon: Icons.home_rounded,
                            iconColor: tokens.primary,
                            prefix: '到期回主卡',
                            cardName: returnTo,
                            nameColor: tokens.primary,
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(
                          child: _buildRouteSegment(
                            icon: Icons.sim_card_rounded,
                            iconColor: accentTone,
                            prefix: '当前',
                            cardName: target,
                            nameColor: tokens.textPrimary,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            Icons.trending_flat_rounded,
                            size: 16,
                            color: tokens.textTertiary,
                          ),
                        ),
                        Expanded(
                          child: _buildRouteSegment(
                            icon: Icons.home_rounded,
                            iconColor: tokens.primary,
                            prefix: '到期回',
                            cardName: returnTo,
                            nameColor: tokens.primary,
                            alignEnd: true,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              // Row 3: Full-width Precision Countdown Drain Track
              RepaintBoundary(
                child: ValueListenableBuilder<int>(
                  valueListenable: _tickNotifier,
                  builder: (context, _, _) {
                    final liveSnap = _effectiveSession ?? snap;
                    final sec = math.max(
                      0,
                      (liveSnap['remainingSeconds'] as int?) ?? 0,
                    );
                    final reportedTotal =
                        (liveSnap['totalSeconds'] as int?) ?? 300;
                    final totalSec = math.max(
                      reportedTotal,
                      math.max(1, sec),
                    );
                    final liveProgress = (sec / totalSec).clamp(0.02, 1.0);
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: liveProgress,
                        minHeight: 4.5,
                        backgroundColor: tokens.border.withValues(alpha: 0.45),
                        valueColor: AlwaysStoppedAnimation<Color>(accentTone),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRouteSegment({
    required IconData icon,
    required Color iconColor,
    required String prefix,
    required String cardName,
    required Color nameColor,
    bool alignEnd = false,
  }) {
    final tokens = PilotThemeTokens.of(context);
    return Row(
      mainAxisAlignment: alignEnd
          ? MainAxisAlignment.end
          : MainAxisAlignment.start,
      children: [
        Icon(icon, size: 13.5, color: iconColor),
        const SizedBox(width: 4),
        Text(
          '$prefix ',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: tokens.textSecondary,
          ),
        ),
        Flexible(
          child: Text(
            cardName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: nameColor,
            ),
          ),
        ),
      ],
    );
  }
}
