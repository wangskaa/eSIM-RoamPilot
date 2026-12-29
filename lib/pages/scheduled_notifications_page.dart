import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../services/tag_notification_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/iccid_formatter.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/premium_dialogs.dart';
import '../widgets/styled_header_scaffold.dart';

class ScheduledNotificationsPage extends StatefulWidget {
  const ScheduledNotificationsPage({super.key});

  @override
  State<ScheduledNotificationsPage> createState() =>
      _ScheduledNotificationsPageState();
}

class _ScheduledNotificationsPageState
    extends State<ScheduledNotificationsPage> {
  bool _isLoading = true;
  List<ScheduledNotification> _notifications = [];

  @override
  void initState() {
    super.initState();
    _loadNotifications();
  }

  Future<void> _loadNotifications() async {
    setState(() => _isLoading = true);
    final list = await TagNotificationService().getAllNotifications();
    if (!mounted) return;
    setState(() {
      _notifications = list;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return StyledHeaderScaffold(
      title: l10n.tagReminders,
      subtitle: l10n.activeReminders(_notifications.length),
      body: _isLoading
          ? Center(child: LoadingSpinner(color: tokens.primary))
          : _notifications.isEmpty
          ? _buildEmptyState(tokens, l10n)
          : ListView.builder(
              padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad),
              itemCount: _notifications.length,
              itemBuilder: (context, index) {
                final notif = _notifications[index];
                return _buildNotificationTile(tokens, l10n, notif);
              },
            ),
    );
  }

  Widget _buildEmptyState(PilotThemeTokens tokens, AppLocalizations l10n) {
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
                icon: Icons.notifications_paused_outlined,
                tone: tokens.textTertiary,
                size: 52,
                iconSize: 24,
              ),
              const SizedBox(height: 14),
              Text(
                l10n.noScheduledReminders,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.remindersAppearWhen,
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

  Widget _buildNotificationTile(
    PilotThemeTokens tokens,
    AppLocalizations l10n,
    ScheduledNotification notif,
  ) {
    final now = DateTime.now();
    final isExpired = notif.scheduledDate.isBefore(now);
    final daysLeft = notif.scheduledDate.difference(now).inDays;
    final tone = isExpired
        ? tokens.danger
        : (daysLeft <= 7 ? tokens.gold : tokens.secondary);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: isExpired
              ? tokens.danger.withValues(alpha: 0.4)
              : tokens.border,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            PilotIconBox(
              icon: isExpired
                  ? Icons.event_busy_rounded
                  : Icons.event_available_rounded,
              tone: tone,
              size: 38,
              iconSize: 19,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      IsoCountryBadge(iccid: notif.iccid, compact: true),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          notif.text,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: tokens.semanticPillDecoration(
                          tone,
                          radius: 5,
                        ),
                        child: Text(
                          DateFormat('yyyy-MM-dd').format(notif.scheduledDate),
                          style: tokens.tabularStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: tone,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${l10n.iccid}: ${IccidFormatter.forDisplay(notif.iccid)}',
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.delete,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                Icons.delete_outline_rounded,
                color: tokens.danger,
                size: 20,
              ),
              onPressed: () async {
                final confirmed = await PremiumDialogs.showConfirmDialog(
                  context: context,
                  title: l10n.delete,
                  message: Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                      ? '确定删除提醒「${notif.text}」吗？'
                      : 'Delete reminder "${notif.text}"?',
                  isDestructive: true,
                );
                if (confirmed != true) return;
                await TagNotificationService().deleteNotification(
                  notif.text,
                  notif.scheduledDate,
                );
                await _loadNotifications();
              },
            ),
          ],
        ),
      ),
    );
  }
}
