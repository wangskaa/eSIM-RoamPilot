import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/pilot_theme_tokens.dart';

/// Shared short transitions; accessibility must never depend on motion.
Duration communicationMotion(BuildContext context, [int milliseconds = 140]) =>
    MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context)
    ? Duration.zero
    : Duration(milliseconds: milliseconds);

/// Titanium Cockpit 120Hz zero-blur card surface (1px border + RepaintBoundary,
/// keeping zero BackdropFilter in scrolling VoWiFi views).
class CommunicationGlass extends StatefulWidget {
  const CommunicationGlass({super.key, required this.child, this.radius = 28});
  final Widget child;
  final double radius;

  @override
  State<CommunicationGlass> createState() => _CommunicationGlassState();
}

class _CommunicationGlassState extends State<CommunicationGlass>
    with WidgetsBindingObserver {
  bool reduceTransparency = true;
  int _appearanceRequest = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  Future<void> _refresh() async {
    final request = ++_appearanceRequest;
    var opaque = true;
    try {
      final value = await const MethodChannel(
        'proletarius/vowifi',
      ).invokeMethod<bool>('reduceTransparency');
      opaque = value ?? true;
    } on PlatformException {
      /* Keep opaque fallback. */
    } on MissingPluginException {
      /* Unsupported platforms stay opaque. */
    }
    if (mounted &&
        request == _appearanceRequest &&
        reduceTransparency != opaque) {
      setState(() => reduceTransparency = opaque);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final opaque =
        reduceTransparency ||
        MediaQuery.accessibleNavigationOf(context) ||
        MediaQuery.highContrastOf(context);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: opaque ? tokens.surface : tokens.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(widget.radius),
        border: Border.all(
          color: tokens.border,
          width: 1,
        ),
      ),
      child: RepaintBoundary(child: widget.child),
    );
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: surface,
      ),
    );
  }
}
