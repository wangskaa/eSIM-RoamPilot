// ignore_for_file: unnecessary_underscores
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/asn1/rsp_definitions.g.dart';
import '../../services/profile_metadata_service.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/iccid_formatter.dart';
import '../common/pilot_visuals.dart';
import '../common/simple_dialog_container.dart';

class NotificationDetailsDialog extends StatelessWidget {
  final PendingNotification notification;
  final int sequence;
  final String operation;
  final Color operationColor;
  final String profileName;
  final String? iccid;
  final String? address;
  final ProfileMetadata? metadata;

  const NotificationDetailsDialog({
    super.key,
    required this.notification,
    required this.sequence,
    required this.operation,
    required this.operationColor,
    required this.profileName,
    this.iccid,
    this.address,
    this.metadata,
  });

  static void show({
    required BuildContext context,
    required PendingNotification notification,
    required int sequence,
    required String operation,
    required Color operationColor,
    required String profileName,
    String? iccid,
    String? address,
    ProfileMetadata? metadata,
  }) {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppLocalizations.of(context)!.dismiss,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (context, anim1, anim2) {
        return NotificationDetailsDialog(
          notification: notification,
          sequence: sequence,
          operation: operation,
          operationColor: operationColor,
          profileName: profileName,
          iccid: iccid,
          address: address,
          metadata: metadata,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;

    return SimpleDialogContainer(
      title: l10n.notificationDetails,
      primaryActionLabel: l10n.close,
      onPrimaryAction: () => Navigator.pop(context),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (metadata != null)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.mediumRadius),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  children: [
                    IsoCountryBadge(
                      isoCode: metadata!.flag,
                      mcc: metadata!.mcc,
                      mnc: metadata!.mnc,
                      iccid: metadata!.iccid,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        profileName,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            _detailRow(tokens, l10n.sequence, '#$sequence'),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.operation,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: tokens.semanticPillDecoration(
                        tokens.clampReadableAccent(operationColor),
                        radius: 6,
                      ),
                      child: Text(
                        operation.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.tabularStyle(
                          fontSize: 11,
                          weight: FontWeight.w700,
                          color: tokens.clampReadableAccent(operationColor),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (iccid != null)
              _detailRow(tokens, l10n.iccid, IccidFormatter.forDisplay(iccid!)),
            if (address != null) _detailRow(tokens, l10n.server, address!),
            if (metadata == null)
              _detailRow(tokens, l10n.profileNameLabel, profileName),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(PilotThemeTokens tokens, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: tokens.monoStyle(
                color: tokens.textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
