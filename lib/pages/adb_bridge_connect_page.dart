import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../services/adb_bridge_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

/// Walks a person through connecting the card over a one-time ADB session.
class AdbBridgeConnectPage extends StatefulWidget {
  const AdbBridgeConnectPage({super.key});

  @override
  State<AdbBridgeConnectPage> createState() => _AdbBridgeConnectPageState();
}

class _AdbBridgeConnectPageState extends State<AdbBridgeConnectPage> {
  String _command = '';
  bool _connected = false;
  int _secondsLeft = 0;
  int _windowTotalSeconds = 60;
  Timer? _countdown;
  StreamSubscription<bool>? _connectionSub;

  @override
  void initState() {
    super.initState();
    _load();
    _connectionSub = AdbBridgeService.connectionState.listen((connected) {
      if (!mounted) return;
      setState(() {
        _connected = connected;
        if (connected) _stopCountdown();
      });
    });
  }

  Future<void> _load() async {
    final command = await AdbBridgeService.connectCommand();
    final connected = await AdbBridgeService.isConnected();
    if (!mounted) return;
    setState(() {
      _command = command;
      _connected = connected;
    });
  }

  @override
  void dispose() {
    _countdown?.cancel();
    _connectionSub?.cancel();
    if (!_connected && _secondsLeft > 0) {
      AdbBridgeService.cancelConnect();
    }
    super.dispose();
  }

  Future<void> _startWindow() async {
    try {
      final window = await AdbBridgeService.beginConnect();
      if (!mounted) return;
      _stopCountdown();
      setState(() {
        _secondsLeft = window.inSeconds;
        _windowTotalSeconds = window.inSeconds > 0 ? window.inSeconds : 60;
      });
      _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) return;
        setState(() {
          _secondsLeft -= 1;
          if (_secondsLeft <= 0) {
            _secondsLeft = 0;
            timer.cancel();
          }
        });
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('开启 ADB 配对窗口失败，请重试')),
      );
    }
  }

  void _stopCountdown() {
    _countdown?.cancel();
    _countdown = null;
    _secondsLeft = 0;
  }

  Future<void> _copy(AppLocalizations l10n) async {
    await Clipboard.setData(ClipboardData(text: _command));
    unawaited(HapticFeedback.lightImpact());
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l10n.adbBridgeCopied)));
  }

  Future<void> _disconnect() async {
    try {
      await AdbBridgeService.disconnect();
      if (!mounted) return;
      setState(() => _connected = false);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('断开 ADB 桥接失败，请重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final windowOpen = _secondsLeft > 0;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return StyledHeaderScaffold(
      title: l10n.adbBridgeTitle,
      subtitle: '免 Root · 免 Shizuku · 一次性 Shell 桥接',
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
        children: [
          _StatusCard(
            connected: _connected,
            windowOpen: windowOpen,
            secondsLeft: _secondsLeft,
            l10n: l10n,
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PilotIconBox(
                      icon: Icons.terminal_rounded,
                      tone: tokens.cyan,
                      size: 36,
                      iconSize: 18,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        Localizations.localeOf(
                                  context,
                                ).languageCode.startsWith('zh')
                            ? 'Shell 免密配对指令'
                            : 'ADB Shell Pairing Command',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  l10n.adbBridgeDescription,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                PilotLabeledField(
                  label: Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                      ? 'ADB 终端执行命令'
                      : 'ADB SHELL COMMAND',
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.mediumRadius),
                      border: Border.all(color: tokens.border),
                    ),
                    child: SelectableText(
                      _command.isEmpty ? '…' : _command,
                      style: tokens.monoStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 52,
                      child: SizedBox(
                        height: 46,
                        child: OutlinedButton.icon(
                          onPressed: _command.isEmpty
                              ? null
                              : () => _copy(l10n),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            foregroundColor: tokens.textPrimary,
                            backgroundColor: tokens.surfaceElevated,
                            side: BorderSide(color: tokens.border),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                tokens.smallRadius + 1,
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: Text(
                            l10n.adbBridgeCopy,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 48,
                      child: SizedBox(
                        height: 46,
                        child: _connected
                            ? FilledButton.tonalIcon(
                                onPressed: _disconnect,
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  foregroundColor: tokens.danger,
                                  backgroundColor: tokens.danger.withValues(
                                    alpha: tokens.isDark ? 0.16 : 0.10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      tokens.smallRadius + 1,
                                    ),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.link_off_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  l10n.adbBridgeDisconnect,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              )
                            : FilledButton.icon(
                                onPressed: _startWindow,
                                style: FilledButton.styleFrom(
                                  backgroundColor: tokens.primarySolid,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      tokens.smallRadius + 1,
                                    ),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 19,
                                ),
                                label: Text(
                                  windowOpen
                                      ? l10n.adbBridgeRestart
                                      : l10n.adbBridgeStart,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
                if (windowOpen && !_connected) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                    decoration: tokens.semanticPillDecoration(
                      tokens.gold,
                      radius: tokens.smallRadius,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.hourglass_top_rounded,
                              size: 15,
                              color: tokens.gold,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                l10n.adbBridgeWindow(_secondsLeft),
                                style: tokens.tabularStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.gold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            value: (_secondsLeft / _windowTotalSeconds).clamp(
                              0.02,
                              1.0,
                            ),
                            minHeight: 4,
                            backgroundColor: tokens.border.withValues(
                              alpha: 0.45,
                            ),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              tokens.gold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PilotIconBox(
                  icon: Icons.verified_user_outlined,
                  tone: tokens.secondary,
                  size: 36,
                  iconSize: 18,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        Localizations.localeOf(
                                  context,
                                ).languageCode.startsWith('zh')
                            ? '系统 Shell UID 级一次性握手隔离'
                            : 'System Shell UID-Isolated ADB Handshake',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        Localizations.localeOf(
                                  context,
                                ).languageCode.startsWith('zh')
                            ? '仅授权 ADB Shell 与电脑端 esim-hub 签发一次性配对票据；手机本机其它第三方应用无法通过 127.0.0.1 回路伪造网关接入。'
                            : 'Only the ADB shell user and desktop esim-hub can obtain a one-time bootstrap ticket; untrusted apps on 127.0.0.1 cannot hijack the gateway.',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.48,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.connected,
    required this.windowOpen,
    required this.secondsLeft,
    required this.l10n,
  });

  final bool connected;
  final bool windowOpen;
  final int secondsLeft;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final (tone, icon, label) = connected
        ? (tokens.success, Icons.check_circle_rounded, l10n.adbBridgeConnected)
        : windowOpen
        ? (tokens.primary, Icons.hourglass_top_rounded, l10n.adbBridgeWaiting)
        : (
            tokens.textSecondary,
            Icons.link_off_rounded,
            l10n.adbBridgeDisconnected,
          );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: connected || windowOpen
              ? tone.withValues(alpha: 0.45)
              : tokens.border,
          width: connected ? 1.4 : 1.0,
        ),
      ),
      child: Row(
        children: [
          PilotIconBox(
            icon: icon,
            tone: tone,
            size: 40,
            iconSize: 20,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
          ),
          if (windowOpen && !connected)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: tokens.semanticPillDecoration(tone, radius: 6),
              child: Text(
                '${secondsLeft}s',
                style: tokens.tabularStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: tone,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
