import 'package:flutter/material.dart';

import '../../adapter/ble/nble_sim_adapter.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../widgets/common/loading_spinner.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/styled_header_scaffold.dart';

class BleDevicesSettingsPage extends StatefulWidget {
  const BleDevicesSettingsPage({super.key});

  @override
  State<BleDevicesSettingsPage> createState() => _BleDevicesSettingsPageState();
}

class _BleDevicesSettingsPageState extends State<BleDevicesSettingsPage> {
  late Future<List<NBLESimStoredPassword>> _recordsFuture;
  final Set<String> _revealedDevices = <String>{};

  @override
  void initState() {
    super.initState();
    _recordsFuture = NBLESimAdapter.loadStoredPasswords();
  }

  void _reload() {
    setState(() {
      _recordsFuture = NBLESimAdapter.loadStoredPasswords();
    });
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return StyledHeaderScaffold(
      title: l10n.savedBleDevices,
      subtitle: l10n.savedBleDevicesSubtitle,
      actions: [
        IconButton(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          tooltip: MaterialLocalizations.of(
            context,
          ).refreshIndicatorSemanticLabel,
          onPressed: _reload,
          icon: Icon(
            Icons.refresh_rounded,
            color: tokens.textPrimary,
            size: 20,
          ),
        ),
      ],
      body: FutureBuilder<List<NBLESimStoredPassword>>(
        future: _recordsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Center(child: LoadingSpinner(color: tokens.primary));
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: tokens.semanticPillDecoration(
                    tokens.danger,
                    radius: tokens.cardRadius,
                  ),
                  child: Text(
                    snapshot.error.toString(),
                    style: TextStyle(color: tokens.danger, fontSize: 13),
                  ),
                ),
              ),
            );
          }

          final records = snapshot.data ?? const <NBLESimStoredPassword>[];
          if (records.isEmpty) {
            return _buildEmptyState(context, tokens, l10n);
          }

          return ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
            children: [
              _buildDescriptionCard(context, tokens, l10n),
              const SizedBox(height: 14),
              for (final record in records) ...[
                _buildRecordCard(context, tokens, record, l10n),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildDescriptionCard(
    BuildContext context,
    PilotThemeTokens tokens,
    AppLocalizations l10n,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PilotIconBox(
            icon: Icons.info_outline_rounded,
            tone: tokens.primary,
            size: 34,
            iconSize: 17,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              l10n.savedBleDevicesDescription,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordCard(
    BuildContext context,
    PilotThemeTokens tokens,
    NBLESimStoredPassword record,
    AppLocalizations l10n,
  ) {
    final revealed = _revealedDevices.contains(record.deviceName);
    final isZh = _isZh(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            PilotIconBox(
              icon: Icons.bluetooth_rounded,
              tone: tokens.info,
              size: 38,
              iconSize: 19,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    record.deviceName,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${l10n.password}:',
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: revealed
                              ? tokens.keycapBg
                              : tokens.cockpitSurface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: revealed
                                ? tokens.borderActive.withValues(alpha: 0.72)
                                : tokens.borderSubtle,
                            width: revealed ? 1.3 : 1.0,
                          ),
                        ),
                        child: SelectableText(
                          revealed ? record.password : '••••••••',
                          style: tokens.monoStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: revealed
                                ? tokens.primary
                                : tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              style: revealed
                  ? IconButton.styleFrom(
                      backgroundColor: tokens.surfaceActive,
                      side: BorderSide(
                        color: tokens.borderActive.withValues(alpha: 0.65),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    )
                  : null,
              tooltip: isZh
                  ? (revealed ? '隐藏密码' : '显示密码')
                  : (revealed ? 'Hide password' : 'Show password'),
              onPressed: () {
                setState(() {
                  if (revealed) {
                    _revealedDevices.remove(record.deviceName);
                  } else {
                    _revealedDevices.add(record.deviceName);
                  }
                });
              },
              icon: Icon(
                revealed
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
                size: 19,
                color: revealed ? tokens.primary : tokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    PilotThemeTokens tokens,
    AppLocalizations l10n,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PilotIconBox(
                icon: Icons.bluetooth_disabled_rounded,
                tone: tokens.textTertiary,
                size: 52,
                iconSize: 24,
              ),
              const SizedBox(height: 14),
              Text(
                l10n.noSavedBleDevices,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.savedBleDevicesDescription,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
