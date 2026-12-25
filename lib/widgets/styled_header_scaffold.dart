import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_settings.dart';
import '../theme/app_theme.dart';
import 'glass/glass_surface.dart';

/// Reusable scaffold with safe-area-compliant header, >=48x48dp back target,
/// and automatic 4-theme surface/backdrop integration.
class StyledHeaderScaffold extends StatelessWidget {
  final String? title;
  final Widget? titleWidget;
  final String? subtitle;
  final Widget body;
  final bool showBackButton;
  final String? logoAsset;
  final List<Widget>? actions;
  final bool compact;
  final VoidCallback? onTitleTap;

  const StyledHeaderScaffold({
    super.key,
    this.title,
    this.titleWidget,
    this.subtitle,
    required this.body,
    this.actions,
    this.showBackButton = true,
    this.logoAsset,
    this.compact = false,
    this.onTitleTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = PilotThemeTokens.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glass = AppSettings().enableGlassUi || tokens.isGlass;

    final Widget headerContent = Container(
      padding: EdgeInsets.fromLTRB(
        12,
        (compact ? 6 : 10) + MediaQuery.of(context).padding.top,
        16,
        compact ? 6 : 10,
      ),
      decoration: BoxDecoration(
        color: glass ? Colors.transparent : tokens.surface,
        border: Border(
          bottom: BorderSide(color: tokens.border, width: 1),
        ),
      ),
      child: Row(
        children: [
          if (logoAsset != null) ...[
            Image.asset(logoAsset!, height: 24),
            const SizedBox(width: 12),
          ] else if (showBackButton) ...[
            Semantics(
              button: true,
              label: MaterialLocalizations.of(context).backButtonTooltip,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(tokens.smallRadius),
                  onTap: () => Navigator.pop(context),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(
                      Icons.arrow_back_rounded,
                      color: tokens.textPrimary,
                      size: 21,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ] else
            const SizedBox(width: 4),
          Expanded(
            child: GestureDetector(
              onTap: onTitleTap,
              behavior: HitTestBehavior.opaque,
              child:
                  titleWidget ??
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (title != null)
                        Text(
                          title!,
                          style: TextStyle(
                            fontSize: compact ? 16 : 19,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                            letterSpacing: -0.3,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
            ),
          ),
          ...?actions,
        ],
      ),
    );

    final header = glass
        ? GlassSurface(borderRadius: BorderRadius.zero, child: headerContent)
        : headerContent;

    Widget contentBody = body;
    if (tokens.hasDotGrid && !glass) {
      contentBody = CustomPaint(
        painter: _TacticalDotGridPainter(
          dotColor: tokens.primary.withValues(alpha: isDark ? 0.12 : 0.14),
        ),
        child: body,
      );
    }

    final scaffold = Scaffold(
      backgroundColor: glass ? Colors.transparent : tokens.background,
      body: Column(
        children: [
          header,
          Expanded(child: contentBody),
        ],
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      ),
      child: glass
          ? Stack(
              children: [
                const Positioned.fill(child: GlassBackdrop()),
                scaffold,
              ],
            )
          : scaffold,
    );
  }
}

class _TacticalDotGridPainter extends CustomPainter {
  const _TacticalDotGridPainter({required this.dotColor});

  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 22.0;
    final paint = Paint()
      ..color = dotColor
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final points = <Offset>[];
    for (double y = 10; y < size.height; y += step) {
      for (double x = 10; x < size.width; x += step) {
        points.add(Offset(x, y));
      }
    }
    if (points.isNotEmpty) {
      canvas.drawPoints(PointMode.points, points, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TacticalDotGridPainter oldDelegate) =>
      oldDelegate.dotColor != dotColor;
}
