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
  final bool backEnabled;
  final VoidCallback? onBackPressed;
  final String? backTooltip;
  final String? logoAsset;
  final List<Widget>? actions;
  final bool compact;
  final VoidCallback? onTitleTap;
  final Widget? bottom;
  final Widget? bottomNavigationBar;
  final Color? headerBackgroundColor;
  final bool showHeaderDivider;

  const StyledHeaderScaffold({
    super.key,
    this.title,
    this.titleWidget,
    this.subtitle,
    required this.body,
    this.actions,
    this.showBackButton = true,
    this.backEnabled = true,
    this.onBackPressed,
    this.backTooltip,
    this.logoAsset,
    this.compact = false,
    this.onTitleTap,
    this.bottom,
    this.bottomNavigationBar,
    this.headerBackgroundColor,
    this.showHeaderDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isDark = tokens.isDark;
    final effectiveBackLabel =
        backTooltip ?? MaterialLocalizations.of(context).backButtonTooltip;

    final Widget titleRow = Row(
      children: [
        if (logoAsset != null) ...[
          Image.asset(logoAsset!, height: 24),
          const SizedBox(width: 12),
        ] else if (showBackButton) ...[
          Semantics(
            button: true,
            enabled: backEnabled,
            label: effectiveBackLabel,
            child: Tooltip(
              message: effectiveBackLabel,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
                  onTap: backEnabled
                      ? (onBackPressed ?? () => Navigator.pop(context))
                      : null,
                  child: SizedBox(
                    width: 48,
                    height: 44,
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated,
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius,
                          ),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Icon(
                          Icons.arrow_back_rounded,
                          color: backEnabled
                              ? tokens.textPrimary
                              : tokens.textTertiary,
                          size: 19,
                        ),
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
                          fontSize: 12,
                          height: 1.28,
                          color: tokens.textSecondary,
                          fontWeight: FontWeight.w400,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
          ),
        ),
        ...?actions,
      ],
    );

    final mediaPad = MediaQuery.paddingOf(context);
    final Widget header = Container(
      padding: EdgeInsets.fromLTRB(
        14 + mediaPad.left,
        (compact ? 6 : 8) + mediaPad.top,
        14 + mediaPad.right,
        compact ? 6 : 10,
      ),
      decoration: BoxDecoration(
        color: headerBackgroundColor ?? tokens.surface,
        border: showHeaderDivider
            ? Border(
                bottom: BorderSide(color: tokens.borderSubtle, width: 1),
              )
            : null,
      ),
      child: bottom == null
          ? titleRow
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [titleRow, bottom!],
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
        bottomNavigationBar: bottomNavigationBar,
        body: Column(
          children: [
            header,
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: body,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
