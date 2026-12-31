import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/asn1/rsp_definitions.g.dart';
import '../../services/profile_metadata_service.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../common/loading_spinner.dart';
import '../common/pilot_visuals.dart';

class NotificationCard extends StatefulWidget {
  final PendingNotification notification;
  final int sequenceNumber;
  final String operationName;
  final IconData operationIcon;
  final Color operationColor;
  final String profileName;
  final String? iccid;
  final String? address;
  final ProfileMetadata? profileMetadata;
  final String status; // 'on-card', 'sent', 'failed'
  final bool isProcessing;
  final bool isDeleting;
  final VoidCallback onTap;
  final Function(String) onMenuSelected;

  const NotificationCard({
    super.key,
    required this.notification,
    required this.sequenceNumber,
    required this.operationName,
    required this.operationIcon,
    required this.operationColor,
    required this.profileName,
    this.iccid,
    this.address,
    this.profileMetadata,
    this.status = 'on-card',
    this.isProcessing = false,
    this.isDeleting = false,
    required this.onTap,
    required this.onMenuSelected,
  });

  @override
  State<NotificationCard> createState() => _NotificationCardState();
}

class _NotificationCardState extends State<NotificationCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _borderController;

  @override
  void initState() {
    super.initState();
    _borderController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  void _syncBorderPulse() {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (widget.isDeleting && !reduceMotion) {
      if (!_borderController.isAnimating) {
        _borderController.repeat(reverse: true);
      }
    } else if (_borderController.isAnimating) {
      _borderController.stop();
      _borderController.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBorderPulse();
  }

  @override
  void didUpdateWidget(covariant NotificationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncBorderPulse();
  }

  @override
  void dispose() {
    _borderController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final opTone = tokens.clampReadableAccent(widget.operationColor);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedBuilder(
        animation: _borderController,
        builder: (context, child) {
          final pulse = widget.isDeleting ? _borderController.value : 0.0;
          return Container(
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(
                color: widget.isDeleting
                    ? tokens.danger.withValues(alpha: 0.45 + pulse * 0.45)
                    : tokens.border,
                width: widget.isDeleting ? 1.5 + pulse * 1.0 : 1.0,
              ),
            ),
            child: child,
          );
        },
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PilotIconBox(
                        icon: widget.operationIcon,
                        tone: opTone,
                        size: 40,
                        iconSize: 19,
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: tokens.semanticPillDecoration(
                          opTone,
                          radius: 5,
                        ),
                        child: Text(
                          widget.operationName.toUpperCase(),
                          style: tokens.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: opTone,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (widget.profileMetadata != null) ...[
                              IsoCountryBadge(
                                isoCode: widget.profileMetadata!.flag,
                                mcc: widget.profileMetadata!.mcc,
                                mnc: widget.profileMetadata!.mnc,
                                iccid: widget.profileMetadata!.iccid,
                                compact: true,
                              ),
                              const SizedBox(width: 6),
                            ],
                            Expanded(
                              child: Text(
                                widget.profileName,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  color: tokens.textPrimary,
                                  letterSpacing: -0.2,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (widget.iccid != null)
                          Row(
                            children: [
                              Icon(
                                Icons.credit_card_rounded,
                                size: 12,
                                color: tokens.textTertiary,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  widget.iccid!,
                                  style: tokens.tabularStyle(
                                    fontSize: 11.5,
                                    color: tokens.textSecondary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        if (widget.address != null &&
                            widget.address!.isNotEmpty) ...[
                          const SizedBox(height: 3.5),
                          Row(
                            children: [
                              Icon(
                                Icons.cloud_outlined,
                                size: 12,
                                color: tokens.textTertiary,
                              ),
                              const SizedBox(width: 5),
                              Expanded(
                                child: Text(
                                  _trimAddress(widget.address!),
                                  style: tokens.tabularStyle(
                                    fontSize: 11,
                                    color: tokens.textSecondary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      widget.isProcessing
                          ? Padding(
                              padding: const EdgeInsets.all(8),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: LoadingSpinner(
                                  strokeWidth: 2,
                                  color: tokens.primary,
                                ),
                              ),
                            )
                          : PopupMenuButton<String>(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.mediumRadius,
                                ),
                                side: BorderSide(color: tokens.border),
                              ),
                              color: tokens.surface,
                              elevation: 8,
                              onSelected: widget.onMenuSelected,
                              icon: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: tokens.cockpitSurface,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: tokens.borderSubtle,
                                  ),
                                ),
                                child: Icon(
                                  Icons.more_horiz_rounded,
                                  color: tokens.textSecondary,
                                  size: 18,
                                ),
                              ),
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  value: 'send',
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.send_rounded,
                                        size: 17,
                                        color: tokens.primary,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        AppLocalizations.of(
                                          context,
                                        )!.sendNotification,
                                      ),
                                    ],
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'curl',
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.code_rounded,
                                        size: 17,
                                        color: tokens.warning,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        AppLocalizations.of(
                                          context,
                                        )!.exportAsCurl,
                                      ),
                                    ],
                                  ),
                                ),
                                const PopupMenuDivider(),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.delete_outline_rounded,
                                        size: 17,
                                        color: tokens.danger,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        AppLocalizations.of(
                                          context,
                                        )!.deleteNotification,
                                        style: TextStyle(color: tokens.danger),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.status != 'on-card') ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: tokens.semanticPillDecoration(
                                widget.status == 'sent'
                                    ? tokens.success
                                    : tokens.danger,
                                radius: 5,
                              ),
                              child: Text(
                                widget.status == 'sent'
                                    ? AppLocalizations.of(context)!.sent
                                    : AppLocalizations.of(
                                        context,
                                      )!.failedToSend,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: widget.status == 'sent'
                                      ? tokens.success
                                      : tokens.danger,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            '#${widget.sequenceNumber}',
                            style: tokens.tabularStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: tokens.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _trimAddress(String addr) {
    if (addr.isEmpty) return addr;
    try {
      final uri = Uri.parse(addr.startsWith('http') ? addr : 'https://$addr');
      return uri.host;
    } catch (_) {
      var result = addr;
      if (result.startsWith('https://')) result = result.substring(8);
      if (result.startsWith('http://')) result = result.substring(7);
      if (result.contains('/')) result = result.split('/').first;
      return result;
    }
  }
}
