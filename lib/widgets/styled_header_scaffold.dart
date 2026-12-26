import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Reusable Titanium Cockpit scaffold with safe-area-compliant header,
/// >=48x48dp tonal back squircle, and crisp 1px hairline separation.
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
    final tokens = PilotThemeTokens.of(context);
    final isDark = tokens.isDark;

    final Widget header = Container(
      padding: EdgeInsets.fromLTRB(
        14,
        (compact ? 6 : 8) + MediaQuery.of(context).padding.top,
        14,
        compact ? 6 : 10,
      ),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(
          bottom: BorderSide(color: tokens.borderSubtle, width: 1),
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
                  borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
                  onTap: () => Navigator.pop(context),
                  child: SizedBox(
                    width: 48,
                    height: 44,
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated,
                          borderRadius: BorderRadius.circular(tokens.smallRadius),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Icon(
                          Icons.arrow_back_rounded,
                          color: tokens.textPrimary,
                          size: 19,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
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
                            fontSize: compact ? 16 : 18,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                            letterSpacing: -0.35,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 1.5),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.28,
                            color: tokens.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
            ),
          ),
          ...?actions,
        ],
      ),
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: tokens.background,
        body: Column(
          children: [
            header,
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
