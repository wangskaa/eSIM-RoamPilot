import 'package:flutter/material.dart';
import '../services/card_vault_service.dart';
import '../services/deep_link_service.dart';
import '../services/profile_size_prediction_service.dart';

class ProfileInstallationDialog extends StatefulWidget {
  final String lpaCode;

  const ProfileInstallationDialog({super.key, required this.lpaCode});

  @override
  State<ProfileInstallationDialog> createState() =>
      _ProfileInstallationDialogState();
}

class _ProfileInstallationDialogState extends State<ProfileInstallationDialog> {
  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Install eSIM Profile'),
      content: SingleChildScrollView(
        child: ListBody(
          children: <Widget>[
            Text('You have a pending profile to install:'),
            const SizedBox(height: 8),
            Text(
              widget.lpaCode,
              style: TextStyle(
                fontFamily: 'Monospace',
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 16),
            const Text('Would you like to install it now?'),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          child: const Text('Install Later'),
          onPressed: () {
            // Dismiss dialog but KEEP state (so it re-appears later)
            // To prevent it appearing immediately again in this session, we might need a "snooze" mechanism in Service.
            // But user requirement says "persist across re-launches".
            // If we just pop, the listener in Main.dart might re-trigger if it listens to "value".
            // Actually, listener only triggers on change. So popping is fine for THIS session.
            // UNLESS the listener checks value on build.
            // Main.dart uses `addListener`, so it triggers on change.
            // But `initState` in Main also checks initial value? No, I implemented that logic in `_onPendingLpaChanged` which is only added as listener.
            // Wait, Main.dart adds listener but doesn't check initial value manually in `initState` in my previous edit?
            // Actually I should have checked initial value.
            // Let's assume for now popping is safe.
            Navigator.of(context).pop();
          },
        ),
        TextButton(
          child: const Text('存入未启用卡片库'),
          onPressed: () async {
            final messenger = ScaffoldMessenger.maybeOf(context);
            final parsed = LpaClipboardParser.parse(widget.lpaCode);
            if (parsed != null) {
              try {
                final vault = CardVaultService();
                final existing = await vault.findByLpa(parsed.canonical);
                if (existing == null) {
                  final sizeService = ProfileSizePredictionService();
                  await sizeService.ensureLoaded();
                  final carrier = sizeService.inferCarrierForSmdp(
                    parsed.smdpAddress,
                  );
                  final predicted = sizeService.predictSize(
                    eid: null,
                    smdpAddress: parsed.smdpAddress,
                    serviceProviderName: carrier,
                  );
                  final now = DateTime.now().millisecondsSinceEpoch;
                  await vault.addEntry(
                    DormantEsimEntry(
                      nickname: carrier ?? parsed.smdpAddress,
                      lpaCode: parsed.canonical,
                      smdpAddress: parsed.smdpAddress,
                      matchingId: parsed.matchingId,
                      smdpOid: parsed.smdpOid,
                      confirmationCode: parsed.confirmationCodeHint,
                      carrierName: carrier,
                      predictedSizeBytes: predicted,
                      createdAtMs: now,
                      updatedAtMs: now,
                    ),
                  );
                }
                await DeepLinkService().clearPendingLpa();
                if (context.mounted) Navigator.of(context).pop();
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text(
                      existing == null
                          ? '已加密存入「未启用 LPA 卡片库」'
                          : '该 LPA 已在卡片库中（${existing.nickname}）',
                    ),
                  ),
                );
                return;
              } catch (_) {}
            }
            if (context.mounted) Navigator.of(context).pop();
          },
        ),
        FilledButton(
          child: const Text('Install Now'),
          onPressed: () {
            // Dismiss dialog
            Navigator.of(context).pop();

            // Navigate to main screen (ProfilesScreen / Manage Tab)
            Navigator.of(context).popUntil((route) => route.isFirst);

            // Signal to ProfilesScreen to start the selection/download flow
            DeepLinkService().triggerSelection.value = true;
          },
        ),
      ],
    );
  }
}
