import 'l10n.dart';
import 'dart:async';
import 'record_actions.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'call_store.dart';
import 'privacy_redaction.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class VoWifiCallHistoryPage extends StatefulWidget {
  const VoWifiCallHistoryPage({
    super.key,
    this.lineKey,
    this.calls,
    this.onSelectNumber,
    this.onDial,
    this.privacyMaskedOverride,
  });

  final String? lineKey;
  final VoWifiCallStore? calls;
  final void Function(String lineKey, String peer)? onSelectNumber;
  final VoidCallback? onDial;
  final bool? privacyMaskedOverride;

  @override
  State<VoWifiCallHistoryPage> createState() => _VoWifiCallHistoryPageState();
}

class _VoWifiCallHistoryPageState extends State<VoWifiCallHistoryPage> {
  late VoWifiCallStore _store;
  StreamSubscription<void>? _updates;
  List<Map<String, Object?>> _calls = [];
  bool _loading = true;
  final _selection = RecordSelection();
  void _selectionChanged() {
    if (mounted) setState(() {});
  }

  bool _failed = false;
  int _loadGeneration = 0;
  String _filter = 'all';
  bool? _localPrivacyOverride;
  final AppSettings _appSettings = AppSettings();

  bool get _isMasked => _localPrivacyOverride ?? VoWifiPrivacy.isEnabled;

  String _phone(String value) =>
      _isMasked ? value.replaceAll(RegExp(r'\d'), '•') : value;

  @override
  void initState() {
    super.initState();
    _localPrivacyOverride = widget.privacyMaskedOverride;
    _selection.addListener(_selectionChanged);
    _appSettings.addListener(_onPrivacySettingsChanged);
    _store = widget.calls ?? VoWifiCallStore();
    _updates = VoWifiCallStore.changes.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  void _onPrivacySettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant VoWifiCallHistoryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lineKey != widget.lineKey ||
        oldWidget.calls != widget.calls) {
      if (oldWidget.calls != widget.calls) {
        _store = widget.calls ?? VoWifiCallStore();
      }
      _selection.clear();
      _calls = [];
      _loading = true;
      _failed = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final calls = await _store.list(widget.lineKey);
      if (!mounted || generation != _loadGeneration) return;
      _selection.retain(calls.map((row) => row['id']).whereType<int>().toSet());
      setState(() {
        _calls = calls;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  void dispose() {
    _selection.removeListener(_selectionChanged);
    _selection.dispose();
    _updates?.cancel();
    _appSettings.removeListener(_onPrivacySettingsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final rows = _calls
        .where((call) => _filter == 'all' || call['outcome'] == 'missed')
        .toList(growable: false);
    return StyledHeaderScaffold(
      showBackButton: Navigator.canPop(context),
      title: voWifiL10n(context).voWifiCallHistory,
      actions: [
        if (_localPrivacyOverride == null)
          const VoWifiPrivacyAction()
        else
          IconButton(
            key: const ValueKey('vowifi-privacy-toggle'),
            tooltip: _isMasked ? '显示号码' : '开启截图打码',
            color: _isMasked ? tokens.primary : tokens.textSecondary,
            onPressed: () =>
                setState(() => _localPrivacyOverride = !_isMasked),
            icon: Icon(
              _isMasked
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
          ),
        IconButton(
          onPressed: _loading ? null : _load,
          tooltip: voWifiL10n(context).voWifiRefreshCallHistory,
          icon: Icon(Icons.refresh_rounded, color: tokens.textSecondary),
        ),
      ],
      bottomNavigationBar: widget.onDial == null
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      key: const ValueKey('bottom-dial-button'),
                      onPressed: widget.onDial,
                      icon: const Icon(Icons.dialpad_rounded),
                      tooltip: voWifiL10n(context).voWifiKeypad,
                      iconSize: 28,
                      color: tokens.primary,
                      constraints: const BoxConstraints(
                        minWidth: 56,
                        minHeight: 56,
                      ),
                    ),
                  ],
                ),
              ),
            ),
      body: SafeArea(
        child: Column(
          children: [
            recordToolbar(
              context,
              _selection,
              rows.map((row) => row['id']).whereType<int>().toSet(),
              _store.deleteRecords,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<String>(
                  backgroundColor: tokens.cockpitSurface,
                  thumbColor: tokens.surfaceActive,
                  groupValue: _filter,
                  children: {
                    'all': Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(voWifiL10n(context).voWifiAllCalls),
                    ),
                    'missed': Text(voWifiL10n(context).voWifiMissed),
                  },
                  onValueChanged: (value) {
                    if (value != null && value != _filter) {
                      _selection.clear();
                      setState(() => _filter = value);
                    }
                  },
                ),
              ),
            ),
            if (_loading && rows.isNotEmpty) const LinearProgressIndicator(),
            if (_failed)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  voWifiL10n(
                    context,
                  ).voWifiCouldNotLoadCallHistoryPullDownToRetry,
                  style: TextStyle(color: tokens.danger),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  itemCount: rows.isEmpty ? 1 : rows.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: tokens.borderSubtle),
                  itemBuilder: (context, index) {
                    if (rows.isEmpty) {
                      if (_loading) {
                        return const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Column(
                            children: [
                              PilotSkeletonCard(lines: 2),
                              PilotSkeletonCard(lines: 2),
                              PilotSkeletonCard(lines: 2),
                            ],
                          ),
                        );
                      }
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: PilotEmptyState(
                          icon: Icons.phone_outlined,
                          tone: tokens.primary,
                          title: voWifiL10n(context).voWifiNoCallHistoryYet,
                        ),
                      );
                    }
                    final row = rows[index];
                    return recordSwipe(
                      context,
                      identity: 'call-${row['id']}',
                      ids: {if (row['id'] is int) row['id'] as int},
                      unread:
                          row['is_read'] == 0 && row['direction'] == 'incoming',
                      selection: _selection,
                      read: _store.markRead,
                      remove: _store.deleteRecords,
                      child: _callTile(row),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _callTile(Map<String, Object?> call) {
    final tokens = PilotThemeTokens.of(context);
    final incoming = call['direction'] == 'incoming';
    final outcome = call['outcome'] as String? ?? '';
    final attention = {'missed', 'failed', 'interrupted'}.contains(outcome);
    final result = switch (outcome) {
      'completed' => voWifiL10n(context).voWifiCompleted,
      'connected' => voWifiL10n(context).voWifiInCall,
      'missed' => voWifiL10n(context).voWifiMissed,
      'failed' => voWifiL10n(context).voWifiFailed,
      'declined' => voWifiL10n(context).voWifiDeclinedBusy,
      'unanswered' => voWifiL10n(context).voWifiNotAnswered,
      'interrupted' => voWifiL10n(context).voWifiInterruptedFinalStateUnknown,
      _ => voWifiL10n(context).voWifiConnecting,
    };
    final at = DateTime.tryParse(
      call['first_seen_at'] as String? ?? '',
    )?.toLocal();
    final time = at == null
        ? ''
        : '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} '
              '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final seconds = call['duration_seconds'] as int? ?? 0;
    final duration =
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
    final direction = incoming
        ? voWifiL10n(context).voWifiIncoming
        : voWifiL10n(context).voWifiOutgoing;
    final line = call['line_key'] as String? ?? '';
    final suffix = line.length > 4 ? line.substring(line.length - 4) : line;
    final error = call['last_error'] as String? ?? '';
    final peer = call['peer'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PilotIconBox(
            icon: incoming
                ? Icons.call_received_rounded
                : Icons.call_made_rounded,
            tone: attention
                ? tokens.danger
                : (incoming ? tokens.success : tokens.cyan),
            size: 36,
            iconSize: 17,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  peer.isEmpty
                      ? voWifiL10n(context).voWifiUnknownCaller
                      : _phone(peer),
                  style: tokens.tabularStyle(
                    fontSize: 15.5,
                    weight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$direction · $result',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: attention ? FontWeight.w700 : FontWeight.w500,
                    color: attention ? tokens.danger : tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$time · ${voWifiL10n(context).voWifiDuration} $duration',
                  style: tokens.tabularStyle(
                    fontSize: 11.5,
                    color: tokens.textTertiary,
                  ),
                ),
                if (widget.lineKey == null && suffix.isNotEmpty)
                  Text(
                    'SIM ····${_isMasked ? '••••' : suffix}',
                    style: tokens.tabularStyle(
                      fontSize: 11,
                      color: tokens.textTertiary,
                    ),
                  ),
                if (error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: SelectableText(
                      _isMasked ? VoWifiPrivacy.identifiers(error) : error,
                      style: TextStyle(fontSize: 12, color: tokens.danger),
                    ),
                  ),
              ],
            ),
          ),
          if (widget.onSelectNumber != null && peer.isNotEmpty)
            IconButton(
              tooltip: voWifiL10n(context).voWifiUseNumberInDialer,
              color: tokens.primary,
              icon: const Icon(Icons.call_outlined),
              onPressed: _selection.editing || _selection.busy
                  ? null
                  : () => widget.onSelectNumber!(line, peer),
            ),
        ],
      ),
    );
  }
}
