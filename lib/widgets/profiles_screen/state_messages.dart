import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../adapter/ble/ble_manager.dart';
import '../../adapter/composite_adapter.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/platform_adapter.dart';
import '../../utils/swallowed_error.dart';
import '../common/loading_spinner.dart';
import 'ble_scan_dialog.dart';
import 'error_state.dart' show ColumnStateMessage;
import 'reader_diagnostics_view.dart';

export 'error_state.dart' show ColumnStateMessage;

class BluetoothConnectionErrorState extends StatelessWidget {
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback onRemove;

  const BluetoothConnectionErrorState({
    super.key,
    this.error,
    required this.onRetry,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final tone = error == null ? tokens.primary : tokens.danger;

    return ColumnStateMessage(
      icon: Icon(
        error == null
            ? Icons.bluetooth_rounded
            : Icons.bluetooth_disabled_rounded,
        size: 44,
        color: tone,
      ),
      iconContainerColor: tone.withValues(alpha: 0.12),
      title: error == null
          ? l10n.bluetoothNotConnected
          : l10n.bluetoothConnectionFailed,
      subtitle: error == null
          ? l10n.bluetoothNotConnectedSubtitle
          : l10n.bluetoothConnectionFailedSubtitle(error!),
      actions: [
        OutlinedButton.icon(
          onPressed: onRemove,
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
          label: Text(l10n.removeDevice),
          style: OutlinedButton.styleFrom(
            foregroundColor: tokens.danger,
            side: BorderSide(color: tokens.danger.withValues(alpha: 0.45)),
          ),
        ),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.retryConnection),
        ),
      ],
    );
  }
}

class RemoteConnectionErrorState extends StatelessWidget {
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback onChangeSettings;

  const RemoteConnectionErrorState({
    super.key,
    this.error,
    required this.onRetry,
    required this.onChangeSettings,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ColumnStateMessage(
      icon: Icon(Icons.cloud_off_rounded, size: 44, color: tokens.danger),
      iconContainerColor: tokens.danger.withValues(alpha: 0.12),
      title: l10n.remoteReaderConnectionFailed,
      subtitle: l10n.remoteReaderConnectionFailedSubtitle(
        error ?? 'Unknown error',
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: onChangeSettings,
          icon: const Icon(Icons.settings_remote_outlined, size: 18),
          label: Text(l10n.changeSettings),
        ),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.retryConnection),
        ),
      ],
    );
  }
}

class NoReadersState extends StatelessWidget {
  final bool isLoading;
  final String? operationLoadingMessage;
  final VoidCallback onConnectRemote;
  final Function(String) onReaderSelected;
  final Future<void> Function() onReadersLoaded;
  final VoidCallback onScanStarted;

  const NoReadersState({
    super.key,
    required this.isLoading,
    this.operationLoadingMessage,
    required this.onConnectRemote,
    required this.onReaderSelected,
    required this.onReadersLoaded,
    required this.onScanStarted,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    if (isLoading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            LoadingSpinner(color: tokens.primary),
            const SizedBox(height: 14),
            Text(
              operationLoadingMessage ?? l10n.initializing,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: tokens.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    final bottomPad = MediaQuery.paddingOf(context).bottom + 96;

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 20, 20, bottomPad),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - bottomPad - 20).clamp(
                0.0,
                double.infinity,
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: tokens.surfaceActive,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: tokens.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Icon(
                        Icons.sim_card_rounded,
                        size: 34,
                        color: tokens.primary,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      l10n.connectCompatibleReader,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: tokens.textPrimary,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      PlatformX.supportsBle && AppSettings().enableBleConnector
                          ? l10n.connectReaderSubtitleBle
                          : l10n.connectReaderSubtitleCcid,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textSecondary,
                        height: 1.5,
                      ),
                    ),
                    ReaderDiagnosticsView(onRescanRequested: onReadersLoaded),
                    const SizedBox(height: 18),
                    if (PlatformX.supportsBle &&
                        AppSettings().enableBleConnector)
                      _ConnectOptionCard(
                        icon: Icons.bluetooth_searching_rounded,
                        title: l10n.scanForBluetooth,
                        subtitle: kIsWeb
                            ? 'Web Bluetooth API'
                            : '蓝牙低功耗 (BLE) 智能卡读卡器',
                        accent: tokens.primary,
                        onTap: () async {
                          String? newReaderId;
                          if (kIsWeb) {
                            try {
                              newReaderId = await BleManager()
                                  .scanAndAddReaderForWeb();
                              if (newReaderId != null) {
                                await onReadersLoaded();
                                onReaderSelected(newReaderId);
                              }
                            } catch (_) {
                            } finally {
                              await onReadersLoaded();
                            }
                          } else {
                            newReaderId = await showBluetoothReaderPicker(
                              context,
                            );
                            if (newReaderId != null) {
                              await onReadersLoaded();
                              onReaderSelected(newReaderId);
                            }
                          }
                        },
                      ),
                    if (kIsWeb) ...[
                      const SizedBox(height: 12),
                      _ConnectOptionCard(
                        icon: Icons.usb_rounded,
                        title: '连接 USB 读卡器',
                        subtitle: 'WebUSB (SCRP 协议)',
                        accent: tokens.secondary,
                        onTap: () async {
                          try {
                            final reader = await CompositeAdapter().scanScrp();
                            if (reader != null) {
                              await onReadersLoaded();
                              onReaderSelected(reader.id);
                            }
                          } catch (_) {
                          } finally {
                            await onReadersLoaded();
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      _ConnectOptionCard(
                        icon: Icons.extension_rounded,
                        title: l10n.downloadExtension,
                        subtitle: 'WebCard 浏览器扩展',
                        accent: tokens.warning,
                        onTap: () async {
                          final uri = Uri.parse('https://webcard.cardid.org/');
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        },
                      ),
                    ],
                    if (AppSettings().remoCardUrls.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _ConnectOptionCard(
                        icon: Icons.cloud_sync_rounded,
                        title: l10n.connectRemote,
                        subtitle: '远程云读卡器通道',
                        accent: tokens.info,
                        onTap: onConnectRemote,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ConnectOptionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  const _ConnectOptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Material(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        side: BorderSide(color: tokens.border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: tokens.isDark ? 0.16 : 0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.28),
                  ),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: tokens.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class UnsupportedCardState extends StatelessWidget {
  final bool isTelephony;
  final bool isOmapi;
  final VoidCallback onRetry;
  final VoidCallback onAboutAram;
  final VoidCallback? onOpenVoWifi;
  final VoidCallback? onManageSimPin;
  final VoidCallback? onInspectPlainSim;
  final String? operatorIconBase64;
  final String? fallbackDetails;

  const UnsupportedCardState({
    super.key,
    required this.isTelephony,
    required this.isOmapi,
    required this.onRetry,
    required this.onAboutAram,
    this.onOpenVoWifi,
    this.onManageSimPin,
    this.onInspectPlainSim,
    this.operatorIconBase64,
    this.fallbackDetails,
  });

  static final Logger _log = Logger('UnsupportedCardState');
  static final Map<String, Uint8List> _decodedIconCache =
      <String, Uint8List>{};

  static Uint8List? _decodeOperatorIcon(String rawBase64) {
    final cached = _decodedIconCache[rawBase64];
    if (cached != null) return cached;
    try {
      final bytes = base64Decode(rawBase64);
      if (_decodedIconCache.length >= 32) {
        _decodedIconCache.remove(_decodedIconCache.keys.first);
      }
      _decodedIconCache[rawBase64] = bytes;
      return bytes;
    } catch (e, st) {
      logSwallowed(_log, 'decodeOperatorIcon', e, st);
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final decodedIcon = (operatorIconBase64 != null &&
            operatorIconBase64!.isNotEmpty)
        ? _decodeOperatorIcon(operatorIconBase64!)
        : null;
    final subtitle = <String>[
      l10n.cardUnsupportedSubtitle,
      if (onOpenVoWifi != null || onManageSimPin != null)
        '当前卡不是 eUICC（例如普通实体 SIM / VOXI / Three UK / giffgaff），仍可直接通过外接读卡器拉起 VoWiFi 激活、收发短信/语音，或管理 SIM PIN/PUK。',
      if (fallbackDetails != null && fallbackDetails!.trim().isNotEmpty)
        fallbackDetails!.trim(),
    ].join('\n\n');

    return ColumnStateMessage(
      icon: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sd_card_alert_rounded, size: 42, color: tokens.warning),
          if (operatorIconBase64 != null && operatorIconBase64!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.border),
              ),
              padding: const EdgeInsets.all(6),
              child: decodedIcon != null
                  ? Image.memory(
                      decodedIcon,
                      cacheWidth: 96,
                      gaplessPlayback: true,
                      fit: BoxFit.contain,
                      errorBuilder: (_, error, stackTrace) => Icon(
                        Icons.perm_media_outlined,
                        color: tokens.textSecondary,
                      ),
                    )
                  : Icon(
                      Icons.perm_media_outlined,
                      color: tokens.textSecondary,
                    ),
            ),
          ],
        ],
      ),
      iconContainerColor: tokens.warning.withValues(alpha: 0.12),
      title: l10n.cardUnsupported,
      subtitle: subtitle,
      actions: [
        if (onOpenVoWifi != null)
          FilledButton.icon(
            onPressed: onOpenVoWifi,
            icon: const Icon(Icons.wifi_calling_3_rounded, size: 18),
            label: Text(l10n.voWifiWiFiCalling),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.success,
              foregroundColor: tokens.switchThumbOn,
            ),
          ),
        if (onInspectPlainSim != null)
          OutlinedButton.icon(
            onPressed: onInspectPlainSim,
            icon: const Icon(Icons.sim_card_outlined, size: 18),
            label: const Text('实体卡详情 & 芯片短信'),
          ),
        if (onManageSimPin != null)
          OutlinedButton.icon(
            onPressed: onManageSimPin,
            icon: const Icon(Icons.pin_outlined, size: 18),
            label: const Text('SIM PIN / PUK'),
          ),
        if (!isTelephony)
          OutlinedButton.icon(
            onPressed: onAboutAram,
            icon: const Icon(Icons.info_outline_rounded, size: 18),
            label: Text(l10n.aboutAram),
          ),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.retry),
        ),
      ],
    );
  }
}

class AramFailedState extends StatelessWidget {
  final VoidCallback onRetry;
  final VoidCallback onAboutAram;

  const AramFailedState({
    super.key,
    required this.onRetry,
    required this.onAboutAram,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ColumnStateMessage(
      icon: Icon(
        Icons.lock_person_outlined,
        size: 44,
        color: tokens.warning,
      ),
      iconContainerColor: tokens.warning.withValues(alpha: 0.12),
      title: l10n.accessDenied,
      subtitle: l10n.accessDeniedSubtitle,
      actions: [
        OutlinedButton.icon(
          onPressed: () async {
            final uri = Uri.parse(
              'https://github.com/wangskaa/eSIM-RoamPilot#readme',
            );
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          },
          icon: const Icon(Icons.devices_other_outlined, size: 18),
          label: Text(l10n.supportedDevices),
        ),
        OutlinedButton.icon(
          onPressed: onAboutAram,
          icon: const Icon(Icons.info_outline_rounded, size: 18),
          label: Text(l10n.aboutAram),
        ),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.retry),
        ),
      ],
    );
  }
}

class NoCardDetectedState extends StatelessWidget {
  final VoidCallback onRefresh;

  const NoCardDetectedState({super.key, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final atrHint = isZh
        ? '部分系统更换卡片后需重新插拔外置读卡器才能刷新 ATR。'
        : 'On some systems, unplug and reconnect external readers after swapping cards to refresh ATR.';

    return ColumnStateMessage(
      icon: Icon(
        Icons.credit_card_off_rounded,
        size: 44,
        color: tokens.textSecondary,
      ),
      iconContainerColor: tokens.surfaceElevated,
      title: l10n.noCardDetected,
      subtitle: '${l10n.noCardDetectedSubtitle}\n\n$atrHint',
      actions: [
        FilledButton.icon(
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.refresh),
        ),
        OutlinedButton.icon(
          onPressed: () {
            showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              backgroundColor: Colors.transparent,
              barrierColor: PilotThemeTokens.of(context).scrim,
              builder: (ctx) {
                final sheetTokens = PilotThemeTokens.of(ctx);
                return DraggableScrollableSheet(
                  initialChildSize: 0.85,
                  maxChildSize: 0.95,
                  minChildSize: 0.5,
                  builder: (_, scroll) => Container(
                    decoration: BoxDecoration(
                      color: sheetTokens.surface,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(20),
                      ),
                      border: Border.all(color: sheetTokens.border),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    child: Column(
                      children: [
                        Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: sheetTokens.border,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        Expanded(
                          child: ListView(
                            controller: scroll,
                            children: [
                              ReaderDiagnosticsView(
                                onRescanRequested: () async => onRefresh(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
          icon: const Icon(Icons.troubleshoot_rounded, size: 18),
          label: Text(isZh ? '查看排查报告' : 'View diagnostics'),
        ),
      ],
    );
  }
}

class ConnectingToReaderState extends StatelessWidget {
  final String? message;

  const ConnectingToReaderState({super.key, this.message});

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ColumnStateMessage(
      icon: LoadingSpinner(size: 40, color: tokens.primary),
      title: message ?? l10n.connectingToReader,
    );
  }
}

class NotLoadedState extends StatelessWidget {
  final VoidCallback onLoad;

  const NotLoadedState({super.key, required this.onLoad});

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ColumnStateMessage(
      icon: Icon(Icons.link_off_rounded, size: 46, color: tokens.textSecondary),
      title: l10n.noDataLoaded,
      actions: [
        FilledButton.icon(
          onPressed: onLoad,
          icon: const Icon(Icons.link_rounded, size: 18),
          label: Text(l10n.loadProfiles),
        ),
      ],
    );
  }
}

class NoProfilesState extends StatelessWidget {
  final VoidCallback onRefresh;

  const NoProfilesState({super.key, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ColumnStateMessage(
      icon: Icon(
        Icons.sim_card_alert_outlined,
        size: 46,
        color: tokens.textSecondary,
      ),
      title: l10n.noProfilesInstalled,
      subtitle: l10n.noProfilesInstalledSubtitle,
      actions: [
        OutlinedButton.icon(
          onPressed: onRefresh,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.refresh),
        ),
      ],
    );
  }
}
