import 'package:flutter/material.dart';

import '../../adapter/ble/ble_accessory_setup.dart';
import '../../adapter/ble/ble_manager.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/loading_spinner.dart';
import '../common/pilot_visuals.dart';
import '../common/simple_dialog_container.dart';
import 'reader_helper.dart';

/// Uses the system picker where available. Cancelling it never starts a scan.
Future<String?> showBluetoothReaderPicker(BuildContext context) async {
  final setup = BleAccessorySetup.instance;
  try {
    final supported = await setup.isSupported;
    if (!context.mounted) return null;
    if (!supported) {
      return await showDialog<String>(
        context: context,
        builder: (_) => const BleScanDialog(),
      );
    }
    final authorized = await setup.authorizedReaders();
    if (!context.mounted) return null;
    BleReaderInfo? reader;
    if (authorized.isEmpty) {
      reader = await setup.pickReader();
    } else {
      final l10n = AppLocalizations.of(context)!;
      final reduceMotion =
          MediaQuery.maybeOf(context)?.disableAnimations ?? false;
      final choice = await showGeneralDialog<Object>(
        context: context,
        barrierDismissible: true,
        barrierLabel: l10n.cancel,
        barrierColor: Colors.black.withValues(alpha: 0.62),
        transitionDuration: Duration(milliseconds: reduceMotion ? 0 : 180),
        pageBuilder: (dialogContext, anim1, anim2) {
          final tokens = PilotThemeTokens.of(dialogContext);
          return SimpleDialogContainer(
            title: l10n.scanBluetooth,
            secondaryActionLabel: l10n.cancel,
            onSecondaryAction: () => Navigator.pop(dialogContext),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final accessory in authorized)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: tokens.cockpitSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          side: BorderSide(color: tokens.borderSubtle),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          onTap: () => Navigator.pop(dialogContext, accessory),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                PilotIconBox(
                                  icon: ReaderHelper.getBleAdapterIconData(
                                    accessory.type,
                                  ),
                                  tone: ReaderHelper.getBleAdapterTone(
                                    accessory.type,
                                    tokens,
                                  ),
                                  size: 36,
                                  iconSize: 18,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        accessory.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        accessory.type.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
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
                      ),
                    ),
                  Material(
                    color: tokens.surfaceElevated,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(tokens.mediumRadius),
                      side: BorderSide(color: tokens.border),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(tokens.mediumRadius),
                      onTap: () => Navigator.pop(dialogContext, 'add'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            PilotIconBox(
                              icon: Icons.add_rounded,
                              tone: tokens.primary,
                              size: 34,
                              iconSize: 18,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                l10n.addBluetoothReader,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
      if (choice is BleReaderInfo) reader = choice;
      if (choice == 'add' && context.mounted) reader = await setup.pickReader();
    }
    if (reader == null || !context.mounted) return null;
    return BleManager().addReaderInfo(reader);
  } catch (error, stack) {
    debugPrint('Bluetooth accessory setup failed: $error\n$stack');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.bluetoothSetupFailed),
        ),
      );
    }
    return null;
  }
}

class BleScanDialog extends StatefulWidget {
  const BleScanDialog({super.key});

  @override
  State<BleScanDialog> createState() => _BleScanDialogState();
}

class _BleScanDialogState extends State<BleScanDialog> {
  @override
  void initState() {
    super.initState();
    BleManager().startScan();
  }

  @override
  void dispose() {
    BleManager().stopScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    return ListenableBuilder(
      listenable: BleManager(),
      builder: (context, _) {
        final results = BleManager().scanResults;
        final isScanning = BleManager().isScanning;

        return SimpleDialogContainer(
          title: l10n?.scanBluetooth ?? '扫描蓝牙读卡器',
          headerAction: isScanning
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: LoadingSpinner(
                    strokeWidth: 2,
                    color: tokens.primary,
                    size: 18,
                  ),
                )
              : IconButton(
                  icon: Icon(
                    Icons.refresh_rounded,
                    color: tokens.textSecondary,
                  ),
                  onPressed: () => BleManager().startScan(),
                  tooltip: isZh ? '重新扫描' : 'Rescan',
                  iconSize: 20,
                ),
          secondaryActionLabel: l10n?.cancel ?? '取消',
          child: SizedBox(
            height: 320,
            child: Column(
              children: [
                if (isScanning)
                  LinearProgressIndicator(
                    minHeight: 2,
                    color: tokens.primary,
                    backgroundColor: Colors.transparent,
                  ),
                Expanded(
                  child: results.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isScanning) ...[
                                LoadingSpinner(
                                  color: tokens.primary,
                                  strokeWidth: 2.6,
                                ),
                                const SizedBox(height: 18),
                                Text(
                                  isZh
                                      ? '正在搜索附近 BLE 智能卡读卡器…'
                                      : 'Scanning for nearby BLE smart-card readers…',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: tokens.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ] else ...[
                                Icon(
                                  Icons.bluetooth_searching_rounded,
                                  size: 44,
                                  color: tokens.textTertiary,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  isZh ? '未发现蓝牙读卡器' : 'No Bluetooth readers found',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: tokens.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: results.length,
                          separatorBuilder: (context, index) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final result = results[index];
                            final info = BleReaderInfo.fromScanResult(result);
                            final rssi = result.rssi;
                            final rssiTone = rssi >= -68
                                ? tokens.success
                                : (rssi >= -82
                                      ? tokens.warning
                                      : tokens.danger);

                            return Material(
                              color: tokens.cockpitSurface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.mediumRadius,
                                ),
                                side: BorderSide(color: tokens.borderSubtle),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(
                                  tokens.mediumRadius,
                                ),
                                onTap: () {
                                  final readerName = BleManager().addReader(
                                    result,
                                  );
                                  Navigator.pop(context, readerName);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      Tooltip(
                                        message: info.type.label,
                                        child: PilotIconBox(
                                          icon:
                                              ReaderHelper.getBleAdapterIconData(
                                                info.type,
                                              ),
                                          tone: ReaderHelper.getBleAdapterTone(
                                            info.type,
                                            tokens,
                                          ),
                                          size: 38,
                                          iconSize: 19,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              info.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w700,
                                                color: tokens.textPrimary,
                                                fontSize: 14.5,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              result.device.remoteId.toString(),
                                              style: tokens.tabularStyle(
                                                fontSize: 11,
                                                color: tokens.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2.5,
                                        ),
                                        decoration: tokens
                                            .semanticPillDecoration(
                                              rssiTone,
                                              radius: 6,
                                            ),
                                        child: Text(
                                          '$rssi dBm',
                                          style: tokens.tabularStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: rssiTone,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
