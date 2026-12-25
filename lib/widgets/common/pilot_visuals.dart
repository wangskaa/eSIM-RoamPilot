import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/pilot_theme_tokens.dart';
import '../../utils/mcc_mapper.dart';

/// Vector 8-contact eUICC chip gold-finger emblem (1.75px stroke precision).
class EuiccGoldChipIcon extends StatelessWidget {
  const EuiccGoldChipIcon({
    super.key,
    this.size = 34,
    this.active = false,
    this.tint,
  });

  final double size;
  final bool active;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final strokeColor =
        tint ??
        (active
            ? (tokens.preset == RoamThemePreset.nomad
                  ? const Color(0xFFF59E0B)
                  : tokens.primary)
            : tokens.textSecondary.withValues(alpha: 0.72));
    final fillColor = active
        ? strokeColor.withValues(alpha: tokens.isDark ? 0.16 : 0.11)
        : tokens.surfaceElevated;

    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size * 0.78,
        child: CustomPaint(
          painter: _EuiccChipPainter(
            strokeColor: strokeColor,
            fillColor: fillColor,
            active: active,
          ),
        ),
      ),
    );
  }
}

class _EuiccChipPainter extends CustomPainter {
  const _EuiccChipPainter({
    required this.strokeColor,
    required this.fillColor,
    required this.active,
  });

  final Color strokeColor;
  final Color fillColor;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.9), const Radius.circular(5));

    final bgPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = fillColor;
    canvas.drawRRect(rrect, bgPaint);

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = strokeColor;
    canvas.drawRRect(rrect, stroke);

    // Central silicon die cavity + 8 contact pads (4 left + 4 right)
    final w = size.width;
    final h = size.height;
    final dieRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(w * 0.5, h * 0.5),
        width: w * 0.32,
        height: h * 0.56,
      ),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(dieRect, stroke);

    // Horizontal 3 contact dividers -> 4 pads left + 4 pads right = 8 contacts
    for (final ratio in const [0.30, 0.50, 0.70]) {
      final y = h * ratio;
      canvas.drawLine(Offset(1.4, y), Offset(w * 0.34, y), stroke);
      canvas.drawLine(Offset(w * 0.66, y), Offset(w - 1.4, y), stroke);
    }
  }

  @override
  bool shouldRepaint(covariant _EuiccChipPainter oldDelegate) =>
      oldDelegate.strokeColor != strokeColor ||
      oldDelegate.fillColor != fillColor ||
      oldDelegate.active != active;
}

/// Geometric ISO 2-letter country / region badge (zero emoji reliance).
class IsoCountryBadge extends StatelessWidget {
  const IsoCountryBadge({
    super.key,
    this.isoCode,
    this.mcc,
    this.mnc,
    this.iccid,
    this.carrierHint,
    this.compact = false,
  });

  final String? isoCode;
  final String? mcc;
  final String? mnc;
  final String? iccid;
  final String? carrierHint;
  final bool compact;

  static String resolveIso({
    String? isoCode,
    String? mcc,
    String? mnc,
    String? iccid,
    String? carrierHint,
  }) {
    final direct = isoCode?.trim().toUpperCase() ?? '';
    if (direct.length == 2 && direct != 'UN') return direct;

    final fromMcc = MccMapper.mccToCountryCode(mcc, mnc: mnc, iccid: iccid);
    if (fromMcc.length == 2 && fromMcc != 'UN') return fromMcc;

    final digits = (iccid ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('89852')) return 'HK';
    if (digits.startsWith('89853')) return 'MO';
    if (digits.startsWith('89886')) return 'TW';
    if (digits.startsWith('89372')) return 'EE';
    if (digits.startsWith('8944')) return 'GB';
    if (digits.startsWith('8901')) return 'US';
    if (digits.startsWith('8981')) return 'JP';
    if (digits.startsWith('8965')) return 'SG';
    if (digits.startsWith('8986')) return 'CN';
    if (digits.startsWith('8949')) return 'DE';
    if (digits.startsWith('8933')) return 'FR';
    if (digits.startsWith('8961')) return 'AU';
    if (digits.startsWith('8931')) return 'NL';

    final hint = (carrierHint ?? '').toUpperCase();
    if (hint.contains('VOXI') ||
        hint.contains('GIFFGAFF') ||
        hint.contains('VODAFONE UK') ||
        hint.contains('THREE UK')) {
      return 'GB';
    }
    if (hint.contains('CLUB') || hint.contains('CSL') || hint.contains('3HK')) {
      return 'HK';
    }
    if (hint.contains('T-MOBILE') || hint.contains('VERIZON') || hint.contains('AT&T')) {
      return 'US';
    }
    return 'GLB';
  }

  static Color _accentForIso(String code, PilotThemeTokens tokens) {
    return switch (code) {
      'GB' => const Color(0xFF3B82F6),
      'US' => const Color(0xFF06B6D4),
      'HK' => const Color(0xFFEF4444),
      'JP' => const Color(0xFFF43F5E),
      'SG' => const Color(0xFF10B981),
      'DE' => const Color(0xFFF59E0B),
      'EE' => const Color(0xFF38BDF8),
      'CN' => const Color(0xFFDC2626),
      _ => tokens.primary,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final code = resolveIso(
      isoCode: isoCode,
      mcc: mcc,
      mnc: mnc,
      iccid: iccid,
      carrierHint: carrierHint,
    );
    final accent = _accentForIso(code, tokens);

    return UnconstrainedBox(
      child: Container(
        constraints: BoxConstraints(
          minWidth: compact ? 28 : 34,
          minHeight: compact ? 18 : 22,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 5 : 6,
          vertical: 2,
        ),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: tokens.isDark ? 0.18 : 0.10),
          borderRadius: BorderRadius.circular(compact ? 4 : 6),
          border: Border.all(
            color: accent.withValues(alpha: tokens.isDark ? 0.55 : 0.38),
            width: 1,
          ),
        ),
        child: Center(
          widthFactor: 1.0,
          child: Text(
            code,
            style: tokens.tabularStyle(
              fontSize: compact ? 9.5 : 10.5,
              fontWeight: FontWeight.w800,
              color: tokens.isDark
                  ? accent
                  : Color.lerp(accent, Colors.black, 0.25),
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    );
  }
}

/// 12-segment illuminated NVRAM capacity bar with tabular KB readout.
class NvramSegmentedBar extends StatelessWidget {
  const NvramSegmentedBar({
    super.key,
    required this.freeBytes,
    this.totalReferenceBytes = 512 * 1024,
    this.segments = 12,
    this.compact = false,
  });

  final int freeBytes;
  final int totalReferenceBytes;
  final int segments;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final denom = math.max(totalReferenceBytes, freeBytes);
    final ratio = denom <= 0 ? 0.0 : (freeBytes / denom).clamp(0.0, 1.0);
    final litCount = freeBytes <= 0
        ? 0
        : (ratio * segments).round().clamp(1, segments);
    final barColor = ratio < 0.18
        ? tokens.danger
        : (ratio < 0.35 ? tokens.warning : tokens.secondary);

    return Semantics(
      label: '芯片剩余闪存 ${(freeBytes / 1024.0).toStringAsFixed(1)} KB',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < segments; i++) ...[
            if (i > 0) SizedBox(width: compact ? 2 : 2.5),
            Container(
              width: compact ? 4.5 : 6,
              height: compact ? 8 : 10,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: i < litCount
                    ? barColor
                    : tokens.border.withValues(alpha: tokens.isDark ? 0.55 : 0.7),
                boxShadow: (i < litCount && tokens.preset == RoamThemePreset.tactical)
                    ? [
                        BoxShadow(
                          color: barColor.withValues(alpha: 0.45),
                          blurRadius: 4,
                        ),
                      ]
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Overlays the active theme's signature industrial geometry onto an active card:
/// - Tactical: 4 corner tactical reticles (`┌ ┐ └ ┘`)
/// - Bento Swiss: top-right 20px physical SIM diagonal bevel accent
/// - Nomad Passport: left/right semicircular boarding-pass notches + gold perf line
class ThemeIndustrialOverlay extends StatelessWidget {
  const ThemeIndustrialOverlay({
    super.key,
    required this.child,
    this.active = false,
  });

  final Widget child;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    if (!active) return child;
    return CustomPaint(
      foregroundPainter: _IndustrialCardOverlayPainter(tokens: tokens),
      child: child,
    );
  }
}

class _IndustrialCardOverlayPainter extends CustomPainter {
  const _IndustrialCardOverlayPainter({required this.tokens});

  final PilotThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    if (tokens.hasCornerReticles) {
      final paint = Paint()
        ..color = tokens.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.square;
      const inset = 6.0;
      const arm = 9.0;
      // Top-left
      canvas.drawLine(const Offset(inset, inset + arm), const Offset(inset, inset), paint);
      canvas.drawLine(const Offset(inset, inset), const Offset(inset + arm, inset), paint);
      // Top-right
      canvas.drawLine(Offset(size.width - inset - arm, inset), Offset(size.width - inset, inset), paint);
      canvas.drawLine(Offset(size.width - inset, inset), Offset(size.width - inset, inset + arm), paint);
      // Bottom-left
      canvas.drawLine(Offset(inset, size.height - inset - arm), Offset(inset, size.height - inset), paint);
      canvas.drawLine(Offset(inset, size.height - inset), Offset(inset + arm, size.height - inset), paint);
      // Bottom-right
      canvas.drawLine(Offset(size.width - inset - arm, size.height - inset), Offset(size.width - inset, size.height - inset), paint);
      canvas.drawLine(Offset(size.width - inset, size.height - inset - arm), Offset(size.width - inset, size.height - inset), paint);
    } else if (tokens.hasSimBevel) {
      // Subtle SIM bevel corner triangle in top-right
      const cut = 18.0;
      final path = Path()
        ..moveTo(size.width - cut, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, cut)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = tokens.primary.withValues(alpha: tokens.isDark ? 0.22 : 0.14),
      );
      canvas.drawLine(
        Offset(size.width - cut, 1),
        Offset(size.width - 1, cut),
        Paint()
          ..color = tokens.primary.withValues(alpha: 0.55)
          ..strokeWidth = 1.4,
      );
    } else if (tokens.hasPassportNotch) {
      // Semicircular punch notches on left & right midpoints
      final midY = size.height * 0.5;
      final notchFill = Paint()..color = tokens.background;
      final notchStroke = Paint()
        ..color = tokens.borderActive.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3;
      canvas.drawArc(
        Rect.fromCircle(center: Offset(0, midY), radius: 6.5),
        -math.pi / 2,
        math.pi,
        true,
        notchFill,
      );
      canvas.drawArc(
        Rect.fromCircle(center: Offset(0, midY), radius: 6.5),
        -math.pi / 2,
        math.pi,
        false,
        notchStroke,
      );
      canvas.drawArc(
        Rect.fromCircle(center: Offset(size.width, midY), radius: 6.5),
        math.pi / 2,
        math.pi,
        true,
        notchFill,
      );
      canvas.drawArc(
        Rect.fromCircle(center: Offset(size.width, midY), radius: 6.5),
        math.pi / 2,
        math.pi,
        false,
        notchStroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _IndustrialCardOverlayPainter oldDelegate) =>
      oldDelegate.tokens.preset != tokens.preset ||
      oldDelegate.tokens.isDark != tokens.isDark;
}

/// 3-3 Dimensional Split Keycap OTP Cabin (`[4][8][2] • [9][1][0]`)
/// with 10-minute OTP freshness decay progress bar and 1-tap copy button.
class SplitKeycapOtpCabin extends StatelessWidget {
  const SplitKeycapOtpCabin({
    super.key,
    required this.otp,
    this.receivedAtMillis,
    this.onCopied,
  });

  final String otp;
  final int? receivedAtMillis;
  final VoidCallback? onCopied;

  static const int _freshWindowMs = 10 * 60 * 1000;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final chars = otp.trim().split('');
    final splitIndex = chars.length >= 4 ? (chars.length / 2).ceil() : chars.length;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedMs = receivedAtMillis == null
        ? 0
        : math.max(0, nowMs - receivedAtMillis!);
    final remainRatio = receivedAtMillis == null
        ? 1.0
        : ((_freshWindowMs - elapsedMs) / _freshWindowMs).clamp(0.0, 1.0);
    final remainSec = ((_freshWindowMs - elapsedMs) / 1000).ceil().clamp(0, 600);
    final freshLabel = receivedAtMillis == null
        ? '验证码已提取'
        : (remainSec <= 0
              ? '已超过 10m 鲜活期'
              : '鲜活余量 ${(remainSec ~/ 60).toString().padLeft(2, '0')}:${(remainSec % 60).toString().padLeft(2, '0')}');
    final barColor = remainRatio <= 0
        ? tokens.textSecondary.withValues(alpha: 0.4)
        : (remainRatio < 0.35 ? tokens.warning : tokens.secondary);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (var i = 0; i < chars.length; i++) ...[
                    if (i == splitIndex && chars.length >= 4)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Text(
                          '•',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    Container(
                      width: 32,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: tokens.keycapBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: tokens.keycapBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: tokens.isDark ? 0.42 : 0.08,
                            ),
                            offset: const Offset(0, 2),
                            blurRadius: 0,
                          ),
                        ],
                      ),
                      child: Text(
                        chars[i],
                        style: tokens.tabularStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: tokens.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              SizedBox(
                height: 44,
                child: FilledButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: otp.trim()));
                    HapticFeedback.lightImpact();
                    if (onCopied != null) {
                      onCopied!();
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已复制验证码 ${otp.trim()}')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text('复制验证码 ${otp.trim()}'),
                ),
              ),
            ],
          ),
          if (receivedAtMillis != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '10 分钟验证码鲜活度',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: tokens.textSecondary),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  freshLabel,
                  style: tokens.tabularStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: math.max(0.03, remainRatio),
                minHeight: 4,
                backgroundColor: tokens.border.withValues(alpha: 0.4),
                valueColor: AlwaysStoppedAnimation<Color>(barColor),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Circular Keep-Alive Ring Dial for Keep-Alive Ledger & Temporary 5m Session.
class KeepAliveRingDial extends StatelessWidget {
  const KeepAliveRingDial({
    super.key,
    required this.progress,
    required this.centerText,
    this.subText,
    this.size = 52,
    this.accentColor,
  });

  final double progress;
  final String centerText;
  final String? subText;
  final double size;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final color =
        accentColor ??
        (progress <= 0.08
            ? tokens.danger
            : (progress <= 0.22 ? tokens.warning : tokens.primary));

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _RingDialPainter(
          progress: progress.clamp(0.0, 1.0),
          trackColor: tokens.border.withValues(alpha: tokens.isDark ? 0.55 : 0.8),
          arcColor: color,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                centerText,
                style: tokens.tabularStyle(
                  fontSize: size * 0.23,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              if (subText != null)
                Text(
                  subText!,
                  style: TextStyle(
                    fontSize: size * 0.16,
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingDialPainter extends CustomPainter {
  const _RingDialPainter({
    required this.progress,
    required this.trackColor,
    required this.arcColor,
  });

  final double progress;
  final Color trackColor;
  final Color arcColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 3.5;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..color = arcColor;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _RingDialPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.arcColor != arcColor ||
      oldDelegate.trackColor != trackColor;
}

/// 3D Linkage Consistency Ring & Real-Time Signal Area Sparkline for 3D Linkage Hub.
class SignalAreaSparkline extends StatelessWidget {
  const SignalAreaSparkline({
    super.key,
    required this.samplesDbm,
    this.height = 46,
  });

  final List<int> samplesDbm;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _SparklinePainter(
            samples: samplesDbm,
            lineColor: tokens.primary,
            fillColor: tokens.primary.withValues(alpha: 0.18),
            gridColor: tokens.border.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.samples,
    required this.lineColor,
    required this.fillColor,
    required this.gridColor,
  });

  final List<int> samples;
  final Color lineColor;
  final Color fillColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    canvas.drawLine(
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      gridPaint,
    );

    if (samples.isEmpty) return;
    final pts = <Offset>[];
    final count = samples.length;
    for (var i = 0; i < count; i++) {
      final x = count == 1 ? size.width * 0.5 : (i / (count - 1)) * size.width;
      // Map -120..-55 dBm -> 0.1..0.9 height
      final normalized = ((samples[i].clamp(-120, -55) + 120) / 65.0).clamp(0.08, 0.92);
      final y = size.height * (1.0 - normalized);
      pts.add(Offset(x, y));
    }
    if (pts.length == 1) {
      pts.insert(0, Offset(0, pts.first.dy));
      pts.add(Offset(size.width, pts.last.dy));
    }

    final areaPath = Path()..moveTo(pts.first.dx, size.height);
    for (final p in pts) {
      areaPath.lineTo(p.dx, p.dy);
    }
    areaPath
      ..lineTo(pts.last.dx, size.height)
      ..close();
    canvas.drawPath(areaPath, Paint()..color = fillColor);

    final linePath = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      linePath.lineTo(pts[i].dx, pts[i].dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) =>
      oldDelegate.samples != samples || oldDelegate.lineColor != lineColor;
}

/// Vector SimPilot brand emblem (chamfered eUICC SIM silhouette + 45° compass
/// flight vector + gold micro-pads), adapting seamlessly to all 4 themes.
class SimPilotBrandMark extends StatelessWidget {
  const SimPilotBrandMark({
    super.key,
    this.size = 30,
  });

  final double size;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _SimPilotBrandPainter(tokens: tokens),
        ),
      ),
    );
  }
}

class _SimPilotBrandPainter extends CustomPainter {
  const _SimPilotBrandPainter({required this.tokens});

  final PilotThemeTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final rect = Offset.zero & Size(s, s);
    final plateRadius = Radius.circular(s * 0.26);
    final plateRRect = RRect.fromRectAndRadius(rect, plateRadius);

    // Architectural dark instrument plate so the brand emblem stays iconic in both modes
    final plateBg = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: tokens.isDark
          ? [tokens.surfaceElevated, tokens.background]
          : [const Color(0xFF0F1B33), const Color(0xFF17294A)],
    );
    canvas.drawRRect(
      plateRRect,
      Paint()..shader = plateBg.createShader(rect),
    );
    canvas.drawRRect(
      plateRRect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = tokens.primary.withValues(alpha: tokens.isDark ? 0.55 : 0.45),
    );

    // Chamfered SIM outline inside plate
    double sx(double v) => (v / 108.0) * s;
    final simPath = Path()
      ..moveTo(sx(36), sx(23))
      ..lineTo(sx(62), sx(23))
      ..lineTo(sx(78), sx(39))
      ..lineTo(sx(78), sx(79))
      ..quadraticBezierTo(sx(78), sx(85), sx(72), sx(85))
      ..lineTo(sx(36), sx(85))
      ..quadraticBezierTo(sx(30), sx(85), sx(30), sx(79))
      ..lineTo(sx(30), sx(29))
      ..quadraticBezierTo(sx(30), sx(23), sx(36), sx(23))
      ..close();

    final accent = tokens.isDark ? tokens.primary : const Color(0xFF60A5FA);
    canvas.drawPath(
      simPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.3, s * 0.048)
        ..strokeJoin = StrokeJoin.round
        ..color = accent,
    );

    // Gold micro-pads (bottom-left)
    final goldPaint = Paint()..color = const Color(0xFFF59E0B);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(sx(38), sx(63), sx(8), sx(6.5)),
        Radius.circular(sx(1.5)),
      ),
      goldPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(sx(38), sx(72), sx(8), sx(5.5)),
        Radius.circular(sx(1.5)),
      ),
      goldPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(sx(48.5), sx(72), sx(7.5), sx(5.5)),
        Radius.circular(sx(1.5)),
      ),
      Paint()..color = const Color(0xFFFBBF24),
    );

    // Dual-facet Pilot flight vector
    final upperWing = Path()
      ..moveTo(sx(69), sx(37))
      ..lineTo(sx(45), sx(48.5))
      ..lineTo(sx(54), sx(52.5))
      ..close();
    final lowerWing = Path()
      ..moveTo(sx(69), sx(37))
      ..lineTo(sx(57.5), sx(61))
      ..lineTo(sx(54), sx(52.5))
      ..close();
    canvas.drawPath(upperWing, Paint()..color = Colors.white);
    canvas.drawPath(lowerWing, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _SimPilotBrandPainter oldDelegate) =>
      oldDelegate.tokens != tokens;
}

/// Restrained tonal squircle icon badge for settings rows, tool hubs, and menus.
/// Replaces rainbow circle icons with cohesive theme-driven instrument styling.
class PilotIconBox extends StatelessWidget {
  const PilotIconBox({
    super.key,
    required this.icon,
    this.tone,
    this.size = 36,
    this.iconSize = 18,
  });

  final IconData icon;
  final Color? tone;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final effective = tone ?? tokens.primary;
    final radius = math.min(tokens.smallRadius, size * 0.28);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: effective.withValues(alpha: tokens.isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: effective.withValues(alpha: tokens.isDark ? 0.28 : 0.18),
          width: 1,
        ),
      ),
      child: Icon(
        icon,
        size: iconSize,
        color: effective,
      ),
    );
  }
}
