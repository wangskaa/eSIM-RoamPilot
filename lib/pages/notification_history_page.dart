import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';

import '../l10n/app_localizations.dart';
import '../logic/profile_manager.dart';
import '../models/asn1/rsp_definitions.g.dart';
import '../services/database_service.dart';
import '../services/notification_service.dart';
import '../services/profile_metadata_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/iccid_formatter.dart';
import '../utils/swallowed_error.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';

class NotificationHistoryPage extends StatefulWidget {
  const NotificationHistoryPage({super.key});

  @override
  State<NotificationHistoryPage> createState() =>
      _NotificationHistoryPageState();
}

class _NotificationHistoryPageState extends State<NotificationHistoryPage> {
  static final Logger _log = Logger('NotificationHistoryPage');
  final TextEditingController _searchController = TextEditingController();
  List<NotificationRecord> _records = [];
  bool _loading = true;
  bool _loadFailed = false;
  String _searchQuery = '';
  final Map<String, Future<ProfileMetadata?>> _profileMetadataCache = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final data = await DatabaseService().getAllNotifications();
      if (!mounted) return;
      setState(() {
        _records = data;
        _loadFailed = false;
      });
    } catch (e, st) {
      logSwallowed(_log, 'loadNotifications', e, st);
      if (!mounted) return;
      setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<NotificationRecord> get _filteredRecords {
    if (_searchQuery.isEmpty) return _records;
    final query = _searchQuery.toLowerCase();
    return _records.where((r) {
      final cleanedIccid = IccidFormatter.forDisplay(r.iccid);
      return r.iccid.toLowerCase().contains(query) ||
          cleanedIccid.toLowerCase().contains(query) ||
          r.eid.toLowerCase().contains(query) ||
          (r.responseContent?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  Future<ProfileMetadata?> _fetchProfileMetadata(String iccid) {
    return _profileMetadataCache.putIfAbsent(iccid, () async {
      try {
        final service = await ProfileMetadataService.getInstance();
        final exact = await service.getProfile(iccid);
        if (exact != null) return exact;
        final stripped = IccidFormatter.forDisplay(iccid);
        if (stripped != iccid) {
          return await service.getProfile(stripped);
        }
        return null;
      } catch (e, st) {
        logSwallowed(_log, 'fetchProfileMetadata', e, st);
        return null;
      }
    });
  }

  Future<void> _delete(NotificationRecord record) async {
    try {
      await DatabaseService().deleteNotification(
        record.eid,
        record.seqNumber,
        record.iccid,
      );
      await _loadData();
    } catch (e, st) {
      logSwallowed(_log, 'deleteNotificationRecord', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(AppLocalizations.of(context)!.errorWithDetails('$e')),
          ),
        );
      }
    }
  }

  Future<void> _resend(NotificationRecord record) async {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    try {
      final bytes = base64Decode(record.content);
      final notif = PendingNotification.decode(bytes);
      final metadata = ProfileManager.extractMetadata(notif);
      final address =
          record.notificationServer ?? metadata?.notificationAddress;

      if (address == null || address.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.noAddressInNotification)),
          );
        }
        return;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.resending)),
        );
      }

      final result = await NotificationService().sendNotificationRaw(
        notif,
        address,
      );

      if (result.success) {
        final successContent = result.body.isNotEmpty
            ? result.body
            : l10n.resentSuccessfully;
        await DatabaseService().updateNotificationStatus(
          record.eid,
          record.seqNumber,
          record.iccid,
          1,
          responseCode: result.statusCode == 0 ? null : result.statusCode,
          responseContent: successContent,
        );
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l10n.sentSuccessfully),
              backgroundColor: tokens.successSolid,
            ),
          );
        }
      } else {
        final failedContent = result.body.isNotEmpty
            ? result.body
            : l10n.resendFailed;
        await DatabaseService().updateNotificationStatus(
          record.eid,
          record.seqNumber,
          record.iccid,
          2,
          responseCode: result.statusCode == 0 ? null : result.statusCode,
          responseContent: failedContent,
        );
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l10n.sendFailed),
              backgroundColor: tokens.dangerSolid,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.errorWithDetails(e.toString()))),
        );
      }
    }
  }

  void _showDetails(NotificationRecord record) {
    final l10n = AppLocalizations.of(context)!;
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: l10n.dismiss,
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: l10n.notificationDetails,
          primaryActionLabel: l10n.close,
          onPrimaryAction: () => Navigator.pop(dialogCtx),
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow(
                    tokens,
                    l10n.type,
                    (record.notificationType ?? l10n.unknown).toUpperCase(),
                  ),
                  _detailRow(tokens, l10n.eid, record.eid),
                  _detailRow(
                    tokens,
                    l10n.iccid,
                    IccidFormatter.forDisplay(record.iccid),
                  ),
                  _detailRow(tokens, l10n.seq, '#${record.seqNumber}'),
                  _detailRow(
                    tokens,
                    l10n.date,
                    DateFormat('yyyy-MM-dd HH:mm:ss').format(
                      DateTime.fromMillisecondsSinceEpoch(record.timestamp),
                    ),
                  ),
                  _detailRow(
                    tokens,
                    l10n.status,
                    _statusStr(dialogCtx, record.status),
                  ),
                  if (record.responseCode != null)
                    _detailRow(
                      tokens,
                      l10n.responseCode,
                      record.responseCode.toString(),
                    ),
                  if (record.responseContent != null &&
                      record.responseContent!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.responseBody,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            record.responseContent!,
                            style: tokens.monoStyle(
                              fontSize: 11.5,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _exportAsCurl(NotificationRecord record) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    try {
      final bytes = base64Decode(record.content);
      final notif = PendingNotification.decode(bytes);
      final metadata = ProfileManager.extractMetadata(notif);
      final address =
          record.notificationServer ?? metadata?.notificationAddress;

      if (address == null || address.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.noAddressToExport)),
        );
        return;
      }

      final url = 'https://$address/gsma/rsp2/es9plus/handleNotification';
      final base64Payload = base64Encode(notif.encode());

      final curl =
          'curl -X POST $url \\\n'
          '  -H "User-Agent: gsma-rsp-lpad" \\\n'
          '  -H "X-Admin-Protocol: gsma/rsp/v2.2.0" \\\n'
          '  -H "Content-Type: application/json" \\\n'
          '  -d \'{"pendingNotification": "$base64Payload"}\'';

      Clipboard.setData(ClipboardData(text: curl));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.copiedCurl),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.exportFailed(e.toString())),
          backgroundColor: tokens.dangerSolid,
        ),
      );
    }
  }

  String _statusStr(BuildContext context, int s) {
    final l10n = AppLocalizations.of(context)!;
    if (s == 1) return l10n.sent;
    if (s == 2) return l10n.failed;
    return l10n.pending;
  }

  Widget _buildStatusPill(
    BuildContext context,
    PilotThemeTokens tokens,
    int status,
  ) {
    final (tone, icon) = switch (status) {
      1 => (tokens.success, Icons.check_circle_rounded),
      2 => (tokens.danger, Icons.error_outline_rounded),
      _ => (tokens.warning, Icons.schedule_rounded),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: tokens.semanticPillDecoration(tone, radius: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: tone),
          const SizedBox(width: 4),
          Text(
            _statusStr(context, status),
            style: TextStyle(
              color: tone,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(PilotThemeTokens tokens, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          SelectableText(
            value,
            style: tokens.monoStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  (Color, IconData) _resolveTypeStyle(PilotThemeTokens tokens, String? type) {
    return switch (type) {
      'install' => (tokens.primary, Icons.download_rounded),
      'delete' => (tokens.danger, Icons.delete_outline_rounded),
      'enable' => (tokens.success, Icons.check_circle_outline_rounded),
      'disable' => (tokens.warning, Icons.pause_circle_outline_rounded),
      'rpm enable' => (tokens.secondary, Icons.cloud_upload_outlined),
      'rpm disable' => (tokens.warning, Icons.cloud_off_outlined),
      'rpm delete' => (tokens.danger, Icons.cloud_done_outlined),
      'load rpm' => (tokens.secondary, Icons.inventory_2_outlined),
      _ => (tokens.textSecondary, Icons.notifications_none_rounded),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 28;

    return StyledHeaderScaffold(
      title: l10n.notificationHistory,
      subtitle: _records.isNotEmpty ? l10n.records(_records.length) : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: SizedBox(
              height: 42,
              child: TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v),
                style: TextStyle(
                  fontSize: 13.5,
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
                decoration: InputDecoration(
                  hintText: l10n.searchByIccid,
                  hintStyle: TextStyle(
                    fontSize: 13,
                    color: tokens.textTertiary,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: l10n.clear,
                          icon: Icon(
                            Icons.clear_rounded,
                            size: 17,
                            color: tokens.textSecondary,
                          ),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: tokens.surface,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(tokens.mediumRadius),
                    borderSide: BorderSide(color: tokens.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(tokens.mediumRadius),
                    borderSide: BorderSide(
                      color: tokens.borderActive,
                      width: 1.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? ListView(
                    padding: EdgeInsets.fromLTRB(16, 6, 16, bottomPad),
                    children: const [
                      PilotSkeletonCard(lines: 2),
                      PilotSkeletonCard(lines: 2),
                      PilotSkeletonCard(lines: 2),
                    ],
                  )
                : (_loadFailed && _records.isEmpty)
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: PilotEmptyState(
                      icon: Icons.error_outline_rounded,
                      tone: tokens.danger,
                      title: Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                          ? '无法读取通知历史'
                          : 'Could not load notification history',
                      action: PilotSecondaryButton(
                        compact: true,
                        icon: Icons.refresh_rounded,
                        label: l10n.tryAgain,
                        onPressed: _loadData,
                      ),
                    ),
                  )
                : _filteredRecords.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: PilotEmptyState(
                      icon: Icons.history_rounded,
                      tone: tokens.textTertiary,
                      title: l10n.noHistoryAvailable,
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(16, 6, 16, bottomPad),
                    itemCount: _filteredRecords.length,
                    itemBuilder: (context, index) {
                      final r = _filteredRecords[index];
                      final payloadLength = base64Decode(r.content).length;
                      final cleanedIccid = IccidFormatter.forDisplay(r.iccid);
                      final (typeColor, typeIcon) = _resolveTypeStyle(
                        tokens,
                        r.notificationType,
                      );

                      return FutureBuilder<ProfileMetadata?>(
                        future: _fetchProfileMetadata(r.iccid),
                        builder: (context, snapshot) {
                          final profileMeta = snapshot.data;
                          final profileName =
                              profileMeta?.displayName ?? cleanedIccid;

                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: tokens.surface,
                              borderRadius: BorderRadius.circular(
                                tokens.cardRadius,
                              ),
                              border: Border.all(color: tokens.border),
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () => _showDetails(r),
                                borderRadius: BorderRadius.circular(
                                  tokens.cardRadius,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Column(
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          PilotIconBox(
                                            icon: typeIcon,
                                            tone: typeColor,
                                            size: 38,
                                            iconSize: 19,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  profileName,
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 14.5,
                                                    color: tokens.textPrimary,
                                                    letterSpacing: -0.2,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  cleanedIccid,
                                                  style: tokens.monoStyle(
                                                    fontSize: 11.5,
                                                    color: tokens.textSecondary,
                                                  ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                if (r.notificationServer !=
                                                        null &&
                                                    r
                                                        .notificationServer!
                                                        .isNotEmpty) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    r.notificationServer!,
                                                    style: tokens.monoStyle(
                                                      color:
                                                          tokens.textTertiary,
                                                      fontSize: 11,
                                                    ),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              if (r.notificationType != null)
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2.5,
                                                      ),
                                                  decoration: tokens
                                                      .semanticPillDecoration(
                                                        typeColor,
                                                        radius: 6,
                                                      ),
                                                  child: Text(
                                                    r.notificationType!
                                                        .toUpperCase(),
                                                    style: tokens.tabularStyle(
                                                      color: typeColor,
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              const SizedBox(height: 6),
                                              Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  _buildStatusPill(
                                                    context,
                                                    tokens,
                                                    r.status,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  PopupMenuButton<String>(
                                                    padding: EdgeInsets.zero,
                                                    shape: RoundedRectangleBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            tokens.mediumRadius,
                                                          ),
                                                      side: BorderSide(
                                                        color: tokens.border,
                                                      ),
                                                    ),
                                                    elevation: 8,
                                                    color: tokens.surface,
                                                    icon: Container(
                                                      width: 34,
                                                      height: 34,
                                                      decoration: BoxDecoration(
                                                        color: tokens
                                                            .surfaceElevated,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              tokens
                                                                  .smallRadius,
                                                            ),
                                                        border: Border.all(
                                                          color: tokens
                                                              .borderSubtle,
                                                        ),
                                                      ),
                                                      child: Icon(
                                                        Icons
                                                            .more_horiz_rounded,
                                                        color: tokens
                                                            .textSecondary,
                                                        size: 18,
                                                      ),
                                                    ),
                                                    onSelected: (value) {
                                                      if (value == 'resend') {
                                                        _resend(r);
                                                      } else if (value ==
                                                          'export') {
                                                        _exportAsCurl(r);
                                                      } else if (value ==
                                                          'details') {
                                                        _showDetails(r);
                                                      } else if (value ==
                                                          'delete') {
                                                        _delete(r);
                                                      }
                                                    },
                                                    itemBuilder: (context) => [
                                                      _buildPopupItem(
                                                        tokens,
                                                        value: 'resend',
                                                        icon:
                                                            Icons.send_rounded,
                                                        tone: tokens.primary,
                                                        label: l10n
                                                            .resendNotification,
                                                      ),
                                                      _buildPopupItem(
                                                        tokens,
                                                        value: 'export',
                                                        icon:
                                                            Icons.code_rounded,
                                                        tone: tokens.secondary,
                                                        label:
                                                            l10n.exportAsCurl,
                                                      ),
                                                      _buildPopupItem(
                                                        tokens,
                                                        value: 'details',
                                                        icon: Icons
                                                            .info_outline_rounded,
                                                        tone:
                                                            tokens.textPrimary,
                                                        label: l10n.viewDetails,
                                                      ),
                                                      _buildPopupItem(
                                                        tokens,
                                                        value: 'delete',
                                                        icon: Icons
                                                            .delete_outline_rounded,
                                                        tone: tokens.danger,
                                                        label: l10n
                                                            .deleteNotificationHistoryEntry,
                                                        destructive: true,
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      Divider(
                                        height: 1,
                                        color: tokens.borderSubtle,
                                      ),
                                      const SizedBox(height: 8),
                                      SizedBox(
                                        width: double.infinity,
                                        child: Wrap(
                                          spacing: 10,
                                          runSpacing: 4,
                                          alignment: WrapAlignment.spaceBetween,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  '${l10n.seq} #${r.seqNumber}',
                                                  style: tokens.tabularStyle(
                                                    color: tokens.textSecondary,
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Text(
                                                  '•',
                                                  style: TextStyle(
                                                    color: tokens.textTertiary,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Flexible(
                                                  child: Text(
                                                    '$payloadLength ${l10n.bytes}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: tokens.tabularStyle(
                                                      color:
                                                          tokens.textSecondary,
                                                      fontSize: 11.5,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            Text(
                                              DateFormat(
                                                'yyyy-MM-dd HH:mm:ss',
                                              ).format(
                                                DateTime.fromMillisecondsSinceEpoch(
                                                  r.timestamp,
                                                ),
                                              ),
                                              style: tokens.tabularStyle(
                                                color: tokens.textTertiary,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _buildPopupItem(
    PilotThemeTokens tokens, {
    required String value,
    required IconData icon,
    required Color tone,
    required String label,
    bool destructive = false,
  }) {
    return PopupMenuItem<String>(
      value: value,
      height: 46,
      child: Row(
        children: [
          PilotIconBox(
            icon: icon,
            tone: tone,
            size: 28,
            iconSize: 15,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: destructive ? tokens.danger : tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
