import 'dart:async';

import 'package:flutter/material.dart';
import 'package:logging/logging.dart';

import '../services/card_vault_service.dart';
import '../services/deep_link_service.dart';
import '../services/profile_size_prediction_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/swallowed_error.dart';
import 'common/pilot_visuals.dart';

/// Titanium modal dialog for incoming `LPA:1$` deep-links, using a 2-tier
/// action stack (Full-width Primary CTA + 2-column Secondary row) so long CJK
/// or localized labels never overflow on narrow screens.
class ProfileInstallationDialog extends StatefulWidget {
  final String lpaCode;

  const ProfileInstallationDialog({super.key, required this.lpaCode});

  @override
  State<ProfileInstallationDialog> createState() =>
      _ProfileInstallationDialogState();
}

class _ProfileInstallationDialogState extends State<ProfileInstallationDialog> {
  static final Logger _log = Logger('ProfileInstallationDialog');
  bool _stashing = false;

  Future<void> _stashToVault() async {
    if (_stashing) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final parsed = LpaClipboardParser.parse(widget.lpaCode);
    if (parsed == null) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('激活码格式无效，无法存入未启用卡片保险箱')),
      );
      return;
    }
    setState(() => _stashing = true);
    try {
      final vault = CardVaultService();
      final existing = await vault.findByLpa(parsed.canonical);
      if (existing == null) {
        final sizeService = ProfileSizePredictionService();
        await sizeService.ensureLoaded();
        final carrier = sizeService.inferCarrierForSmdp(parsed.smdpAddress);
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
      if (mounted) Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            existing == null
                ? '已加密存入「未启用 LPA 卡片保险箱」'
                : '该 LPA 已在保险箱中（${existing.nickname}）',
          ),
        ),
      );
    } catch (e, st) {
      logSwallowed(_log, 'stashToVault', e, st);
      messenger?.showSnackBar(
        const SnackBar(content: Text('存入未启用卡片保险箱失败，请稍后重试')),
      );
    } finally {
      if (mounted) setState(() => _stashing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final parsed = LpaClipboardParser.parse(widget.lpaCode);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: tokens.border),
            boxShadow: [
              BoxShadow(
                color: tokens.cardShadow,
                blurRadius: 32,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PilotIconBox(
                    icon: Icons.sim_card_download_rounded,
                    tone: tokens.primary,
                    size: 40,
                    iconSize: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '检测到待写入 eSIM 激活码',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: tokens.textPrimary,
                            letterSpacing: -0.3,
                          ),
                        ),
                        if (parsed != null)
                          Text(
                            parsed.smdpAddress,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.tabularStyle(
                              fontSize: 11.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.mediumRadius),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Text(
                  widget.lpaCode,
                  style: tokens.tabularStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: tokens.textPrimary,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 16),
              // Primary Full-Width 46dp Action
              SizedBox(
                height: 46,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).popUntil((route) => route.isFirst);
                    DeepLinkService().triggerSelection.value = true;
                  },
                  icon: const Icon(Icons.bolt_rounded, size: 18),
                  label: const Text('立即写入当前读卡器'),
                ),
              ),
              const SizedBox(height: 8),
              // Secondary 44% : 56% Row
              Row(
                children: [
                  Expanded(
                    flex: 44,
                    child: PilotSecondaryButton(
                      expand: true,
                      capsule: false,
                      onPressed: _stashing
                          ? null
                          : () {
                              unawaited(DeepLinkService().clearPendingLpa());
                              Navigator.of(context).pop();
                            },
                      label: '稍后处理',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 56,
                    child: PilotSecondaryButton(
                      expand: true,
                      capsule: false,
                      isLoading: _stashing,
                      onPressed: _stashing ? null : _stashToVault,
                      icon: Icons.inventory_2_outlined,
                      label: '存入保险箱',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
