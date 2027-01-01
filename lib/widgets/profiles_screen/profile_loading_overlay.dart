import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/loading_spinner.dart';

class ProfileLoadingOverlay extends StatefulWidget {
  final bool isVisible;
  final String? message;
  final bool isFetchingNotifications;
  final bool isProcessingNotifications;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;

  const ProfileLoadingOverlay({
    super.key,
    required this.isVisible,
    this.message,
    this.isFetchingNotifications = false,
    this.isProcessingNotifications = false,
    this.onCancel,
    this.onRetry,
  });

  @override
  State<ProfileLoadingOverlay> createState() => _ProfileLoadingOverlayState();
}

class _ProfileLoadingOverlayState extends State<ProfileLoadingOverlay> {
  bool _showActions = false;
  Timer? _timer;
  final FocusScopeNode _overlayFocusScope = FocusScopeNode(
    debugLabel: 'ProfileLoadingOverlayScope',
  );
  final FocusNode _sentinelFocusNode = FocusNode(
    debugLabel: 'ProfileLoadingOverlaySentinel',
  );

  void _trapFocusInOverlay() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isVisible) {
        _sentinelFocusNode.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(ProfileLoadingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isVisible && !oldWidget.isVisible) {
      _startTimer();
      _trapFocusInOverlay();
    } else if (!widget.isVisible && oldWidget.isVisible) {
      _stopTimer();
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.isVisible) {
      _startTimer();
      _trapFocusInOverlay();
    }
  }

  @override
  void dispose() {
    _stopTimer();
    _sentinelFocusNode.dispose();
    _overlayFocusScope.dispose();
    super.dispose();
  }

  void _startTimer() {
    _stopTimer();
    _showActions = false;
    _timer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _showActions = true);
      }
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    _showActions = false;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isVisible) return const SizedBox.shrink();

    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context);
    final statusText = widget.isFetchingNotifications
        ? '正在同步通知回执…'
        : (widget.message ?? '正在与芯片通信…');

    return BlockSemantics(
      child: FocusScope(
        node: _overlayFocusScope,
        autofocus: true,
        canRequestFocus: true,
        child: Focus(
          focusNode: _sentinelFocusNode,
          autofocus: true,
          child: Semantics(
            container: true,
            liveRegion: true,
            label: statusText,
            child: Material(
              color: tokens.background.withValues(
                alpha: tokens.isDark ? 0.76 : 0.78,
              ),
              child: Center(
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 320),
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 22,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(tokens.cardRadius),
                    border: Border.all(color: tokens.border),
                    boxShadow: [
                      BoxShadow(
                        color: tokens.cardShadow,
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LoadingSpinner(color: tokens.primary),
                      const SizedBox(height: 14),
                      ExcludeSemantics(
                        child: Text(
                          statusText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      if (_showActions && !widget.isFetchingNotifications) ...[
                        const SizedBox(height: 18),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.onCancel != null)
                              OutlinedButton.icon(
                                onPressed: widget.onCancel,
                                icon: const Icon(Icons.close_rounded, size: 16),
                                label: Text(l10n?.cancel ?? '取消'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: tokens.danger,
                                  side: BorderSide(
                                    color: tokens.danger.withValues(
                                      alpha: 0.45,
                                    ),
                                  ),
                                ),
                              ),
                            if (widget.onCancel != null &&
                                widget.onRetry != null)
                              const SizedBox(width: 10),
                            if (widget.onRetry != null)
                              FilledButton.icon(
                                onPressed: widget.onRetry,
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: Text(l10n?.retry ?? '重试'),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
