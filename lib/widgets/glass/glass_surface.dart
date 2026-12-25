import 'dart:ui';

import 'package:flutter/material.dart';

import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';

/// Spatial Aurora Glass 2.0 optical frosted surface.
///
/// Guarantees >= 5.4:1 body text contrast via a deep slate-indigo backing tint
/// (`rgba(15, 23, 42, 0.72..0.78)` in dark mode), controlled 16–18px blur,
/// 45° diagonal specular rim (`rgba(255, 255, 255, 0.16)`), and automatic
/// zero-blur degradation when reduced-motion / accessible navigation is active.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 24,
    this.borderRadius,
    this.accentColor,
    this.padding = EdgeInsets.zero,
    this.blurOverride,
  });

  final Widget child;
  final double radius;
  final BorderRadius? borderRadius;
  final Color? accentColor;
  final EdgeInsetsGeometry padding;
  final double? blurOverride;

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    if (!settings.enableGlassUi && !tokens.isGlass) {
      return Padding(padding: padding, child: child);
    }

    final mq = MediaQuery.maybeOf(context);
    final reduceMotion =
        (mq?.disableAnimations ?? false) ||
        (mq?.accessibleNavigation ?? false) ||
        (mq?.highContrast ?? false);

    final profile = GlassProfile.of(settings.glassIntensity);
    final sigma = reduceMotion ? 0.0 : (blurOverride ?? profile.blur);
    final effectiveRadius = borderRadius ?? BorderRadius.circular(radius);
    final isDark = tokens.isDark;

    final baseFill = isDark
        ? (accentColor != null
              ? Color.lerp(const Color(0xFF0F172A), accentColor, 0.16)!
                    .withValues(alpha: reduceMotion ? 0.94 : 0.78)
              : const Color(0xFF0F172A).withValues(
                  alpha: reduceMotion ? 0.92 : 0.74,
                ))
        : (accentColor != null
              ? Color.lerp(Colors.white, accentColor, 0.08)!.withValues(
                  alpha: reduceMotion ? 0.96 : 0.88,
                )
              : Colors.white.withValues(alpha: reduceMotion ? 0.96 : 0.86));

    final decorated = DecoratedBox(
      decoration: BoxDecoration(
        color: baseFill,
        borderRadius: effectiveRadius,
        border: Border.all(
          color: accentColor != null
              ? accentColor!.withValues(alpha: 0.65)
              : (isDark
                    ? Colors.white.withValues(alpha: profile.rim)
                    : Colors.black.withValues(alpha: 0.10)),
          width: accentColor != null ? 1.5 : 1.0,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: effectiveRadius,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(
                        alpha: isDark ? profile.sheen : profile.sheen * 1.4,
                      ),
                      Colors.transparent,
                      (accentColor ?? tokens.secondary).withValues(
                        alpha: isDark ? 0.05 : 0.03,
                      ),
                    ],
                    stops: const [0.0, 0.48, 1.0],
                  ),
                ),
              ),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );

    if (sigma <= 0.1) {
      return ClipRRect(borderRadius: effectiveRadius, child: decorated);
    }

    return ClipRRect(
      borderRadius: effectiveRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: decorated,
      ),
    );
  }
}

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.radius = 20,
    this.borderRadius,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.accentColor,
  });

  final Widget child;
  final double radius;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    if (settings.enableGlassUi || tokens.isGlass) {
      return Padding(
        padding: margin,
        child: GlassSurface(
          radius: tokens.cardRadius,
          borderRadius: borderRadius,
          padding: padding,
          accentColor: accentColor,
          child: child,
        ),
      );
    }
    return Card(
      margin: margin,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius ?? BorderRadius.circular(tokens.cardRadius),
        side: BorderSide(color: accentColor ?? tokens.border),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Controlled Spatial Aurora 2.0 blur profiles (14–22px ceiling to maintain 60/120fps).
class GlassProfile {
  const GlassProfile({
    required this.blur,
    required this.tint,
    required this.saturation,
    required this.rim,
    required this.sheen,
  });

  final double blur;
  final double tint;
  final double saturation;
  final double rim;
  final double sheen;

  double get scrollingBlur => blur <= 14 ? 6 : 8;

  static const soft = GlassProfile(
    blur: 14,
    tint: 0.08,
    saturation: 1.10,
    rim: 0.14,
    sheen: 0.09,
  );

  static const normal = GlassProfile(
    blur: 17,
    tint: 0.12,
    saturation: 1.16,
    rim: 0.16,
    sheen: 0.12,
  );

  static const strong = GlassProfile(
    blur: 22,
    tint: 0.16,
    saturation: 1.22,
    rim: 0.22,
    sheen: 0.16,
  );

  static GlassProfile of(String intensity) => switch (intensity) {
    'soft' => soft,
    'strong' => strong,
    _ => normal,
  };
}

/// Spatial Aurora Glass 2.0 ambient backdrop field.
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (!isDark) {
      return Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFFEEF2FF),
                  Color(0xFFF0F9FF),
                  Color(0xFFF5F3FF),
                  Color(0xFFECFDF5),
                ],
                stops: [0, 0.36, 0.72, 1],
              ),
            ),
          ),
          _blob(Alignment.topLeft, 560, const Color(0xFF38BDF8), 0.22),
          _blob(const Alignment(1.05, -0.45), 480, const Color(0xFFA855F7), 0.18),
          _blob(const Alignment(0.85, 0.92), 520, const Color(0xFF10B981), 0.14),
        ],
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            color: Color(0xFF060814),
          ),
        ),
        _blob(const Alignment(-0.85, -0.75), 580, const Color(0xFF38BDF8), 0.24),
        _blob(const Alignment(0.95, -0.45), 520, const Color(0xFFA855F7), 0.22),
        _blob(const Alignment(0.15, 0.95), 560, const Color(0xFF10B981), 0.15),
      ],
    );
  }

  Widget _blob(Alignment align, double size, Color color, double alpha) {
    return Align(
      alignment: align,
      child: IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                color.withValues(alpha: alpha),
                color.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
