import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../services/profile_metadata_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/iccid_formatter.dart';
import '../utils/profile_tag_utils.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class ReminderDetailsPage extends StatefulWidget {
  final String iccid;
  final String eid;

  const ReminderDetailsPage({
    super.key,
    required this.iccid,
    required this.eid,
  });

  @override
  State<ReminderDetailsPage> createState() => _ReminderDetailsPageState();
}

class _ReminderDetailsPageState extends State<ReminderDetailsPage> {
  ProfileMetadata? _profile;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final s = await ProfileMetadataService.getInstance();
    final p = await s.getProfile(widget.iccid);

    if (mounted) {
      setState(() {
        _profile = p;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    if (_isLoading) {
      return StyledHeaderScaffold(
        title: l10n.reminderDetails,
        body: Center(child: LoadingSpinner(color: tokens.primary)),
      );
    }

    if (_profile == null) {
      return StyledHeaderScaffold(
        title: l10n.reminderDetails,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 360),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PilotIconBox(
                    icon: Icons.error_outline_rounded,
                    tone: tokens.warning,
                    size: 48,
                    iconSize: 22,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l10n.profileNotFound,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${l10n.iccid}: ${IccidFormatter.forDisplay(widget.iccid)}',
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final p = _profile!;

    return StyledHeaderScaffold(
      title: l10n.reminderDetails,
      subtitle: p.displayName,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      IsoCountryBadge(
                        isoCode: p.flag,
                        mcc: p.mcc,
                        mnc: p.mnc,
                        iccid: p.iccid,
                        carrierHint: p.providerName,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.displayName,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              p.providerName ?? l10n.unknownProvider,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Divider(height: 1, color: tokens.borderSubtle),
                  const SizedBox(height: 10),
                  _buildDetailRow(
                    tokens,
                    l10n.iccid,
                    IccidFormatter.forDisplay(p.iccid),
                  ),
                  _buildDetailRow(
                    tokens,
                    'EID',
                    IccidFormatter.forDisplay(
                      widget.eid.isEmpty
                          ? (p.eid ?? l10n.unavailable)
                          : widget.eid,
                    ),
                  ),
                  _buildDetailRow(
                    tokens,
                    l10n.lastSeen,
                    DateFormat('yyyy-MM-dd HH:mm').format(p.lastSeen.toLocal()),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 8),
              child: Text(
                l10n.tags.toUpperCase(),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.0,
                  color: tokens.textSecondary,
                ),
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.cardRadius),
                border: Border.all(color: tokens.border),
              ),
              child: p.tags.isEmpty
                  ? Text(
                      l10n.noTags,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: p.tags.map((t) {
                        final parsed = ProfileTag.parse(t);
                        final isDate = parsed is DateTag;
                        final tone = isDate
                            ? (parsed.countdown.isNegative
                                  ? tokens.danger
                                  : (parsed.countdown.inDays <= 7
                                        ? tokens.gold
                                        : tokens.secondary))
                            : tokens.accentForKey(
                                (parsed as TextTag).text,
                              );
                        final label = isDate
                            ? '${parsed.displayDate}${parsed.note != null ? ' · ${parsed.note}' : ''}'
                            : (parsed as TextTag).text;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: tokens.semanticPillDecoration(
                            tone,
                            radius: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isDate
                                    ? Icons.event_rounded
                                    : Icons.label_rounded,
                                size: 13.5,
                                color: tone,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                label,
                                style: isDate
                                    ? tokens.tabularStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: tone,
                                      )
                                    : TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: tone,
                                      ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailRow(PilotThemeTokens tokens, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: tokens.monoStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
