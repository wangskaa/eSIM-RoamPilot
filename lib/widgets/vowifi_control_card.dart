import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/remote_profile_controller.dart';
import '../services/vowifi_platform_service.dart';
import '../theme/pilot_theme_tokens.dart';
import 'common/loading_spinner.dart';
import 'common/pilot_visuals.dart';

/// Controls the phone's own Wi-Fi Calling switch for the selected subscription.
class VowifiControlCard extends StatefulWidget {
  const VowifiControlCard({super.key, required this.controller});

  final RemoteProfileControl controller;

  @override
  State<VowifiControlCard> createState() => _VowifiControlCardState();
}

class _VowifiControlCardState extends State<VowifiControlCard> {
  final VowifiService _platform = const VowifiService();

  VowifiCapabilities? _capabilities;
  VowifiStatus? _status;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final capabilities = await _platform.capabilities();
      final status = await widget.controller.vowifiStatus();
      if (!mounted) return;
      setState(() {
        _capabilities = capabilities;
        _status = status;
        _loading = false;
        if (status == null) _error = 'no_subscription';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _apply(Future<VowifiStatus?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (status == null) {
          _error = 'write_failed';
        } else {
          _status = status;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _reload() async {
    setState(() => _busy = true);
    final ok = await widget.controller.reloadVowifi();
    if (!mounted) return;
    setState(() => _busy = false);
    final l10n = AppLocalizations.of(context)!;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? l10n.wfcReloaded : l10n.wfcWriteFailed)),
    );
    if (ok) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final capabilities = _capabilities;
    final status = _status;

    const modes = <VowifiCallingMode>[
      VowifiCallingMode.wifiOnly,
      VowifiCallingMode.wifiPreferred,
      VowifiCallingMode.cellularPreferred,
    ];
    final currentMode = status?.mode == VowifiCallingMode.unknown
        ? VowifiCallingMode.wifiOnly
        : (status?.mode ?? VowifiCallingMode.wifiOnly);
    final selectedModeIdx = modes.indexOf(currentMode).clamp(0, 2);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PilotIconBox(
                  icon: Icons.wifi_calling_3_rounded,
                  tone: tokens.primary,
                  size: 38,
                  iconSize: 19,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.wfcTitle,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n.wfcSubtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_busy)
                  LoadingSpinner(size: 18, strokeWidth: 2, color: tokens.primary),
              ],
            ),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(child: LoadingSpinner(color: tokens.primary)),
              )
            else if (capabilities != null && !capabilities.usable)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.wfcRootRequired,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else if (_error == 'no_subscription')
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  l10n.wfcNoSubscription,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: tokens.semanticPillDecoration(
                    tokens.danger,
                    radius: tokens.smallRadius,
                  ),
                  child: Text(
                    '${l10n.wfcWriteFailed}\n$_error',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.danger,
                      height: 1.4,
                    ),
                  ),
                ),
              )
            else if (status != null) ...[
              const SizedBox(height: 12),
              Divider(height: 1, color: tokens.borderSubtle),
              _buildToggleRow(
                tokens: tokens,
                title: l10n.wfcEnabled,
                value: status.enabled,
                onChanged: _busy
                    ? null
                    : (value) => _apply(
                        () => widget.controller.setVowifiEnabled(value),
                      ),
              ),
              Divider(height: 1, color: tokens.borderSubtle),
              _buildToggleRow(
                tokens: tokens,
                title: l10n.wfcRoamingEnabled,
                value: status.roamingEnabled,
                onChanged: _busy
                    ? null
                    : (value) => _apply(
                        () => widget.controller.setVowifiRoamingEnabled(value),
                      ),
              ),
              const SizedBox(height: 10),
              PilotLabeledField(
                label: _modeLabel(l10n, status.mode),
                child: IgnorePointer(
                  ignoring: _busy,
                  child: Opacity(
                    opacity: _busy ? 0.6 : 1.0,
                    child: PilotSegmentedBar(
                      compact: true,
                      selectedIndex: selectedModeIdx,
                      onChanged: (idx) => _apply(
                        () => widget.controller.setVowifiMode(modes[idx]),
                      ),
                      items: [
                        PilotSegmentItem(label: l10n.wfcModeWifiOnly),
                        PilotSegmentItem(label: l10n.wfcModeWifiPreferred),
                        PilotSegmentItem(label: l10n.wfcModeCellularPreferred),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l10n.wfcReloadHint,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: tokens.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 42,
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : _reload,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: tokens.textPrimary,
                    side: BorderSide(color: tokens.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                    ),
                  ),
                  icon: const Icon(Icons.restart_alt_rounded, size: 17),
                  label: Text(
                    l10n.wfcReload,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildToggleRow({
    required PilotThemeTokens tokens,
    required String title,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            PilotSwitch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }

  static String _modeLabel(AppLocalizations l10n, VowifiCallingMode mode) =>
      switch (mode) {
        VowifiCallingMode.wifiOnly => l10n.wfcModeWifiOnly,
        VowifiCallingMode.wifiPreferred => l10n.wfcModeWifiPreferred,
        VowifiCallingMode.cellularPreferred => l10n.wfcModeCellularPreferred,
        VowifiCallingMode.unknown => l10n.wfcModeUnknown,
      };
}
