import 'package:flutter/material.dart';

import '../../theme/pilot_theme_tokens.dart';

/// Hardware-accelerated Titanium Cockpit surface wrapper.
///
/// Replaces per-card offscreen `BackdropFilter` passes with crisp 120fps
/// pure-GPU ceramic/titanium surfaces and hairline borders.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 18,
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
    return Padding(padding: padding, child: child);
  }
}

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.radius = 18,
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
    final tokens = PilotThemeTokens.of(context);
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: borderRadius ?? BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: accentColor != null
              ? accentColor!.withValues(alpha: 0.55)
              : tokens.border,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: tokens.isDark ? 0.20 : 0.03),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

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

  double get scrollingBlur => 0;

  static const soft = GlassProfile(
    blur: 0,
    tint: 0,
    saturation: 1,
    rim: 0.12,
    sheen: 0.06,
  );

  static const normal = soft;
  static const strong = soft;

  static GlassProfile of(String intensity) => soft;
}

class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return ColoredBox(color: tokens.background);
  }
}
