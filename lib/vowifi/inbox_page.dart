import 'l10n.dart';
import 'dart:async';
import 'record_actions.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'glass_surface.dart';

import 'message_store.dart';
import 'conversations.dart';
import 'privacy_redaction.dart';
import '../settings/app_settings.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';

/// Reads committed messages without acquiring a reader or starting another IMS
/// session. It remains usable after disconnecting a reader or restarting iOS.
class VoWifiInboxPage extends StatefulWidget {
  const VoWifiInboxPage({
    super.key,
    this.lineKey,
    this.messages,
    this.onReply,
    this.onCompose,
    this.privacyMaskedOverride,
  });

  final String? lineKey;
  final VoWifiMessageStore? messages;
  final void Function(String lineKey, String peer)? onReply;
  final VoidCallback? onCompose;
  final bool? privacyMaskedOverride;

  @override
  State<VoWifiInboxPage> createState() => _VoWifiInboxPageState();
}

class _VoWifiInboxPageState extends State<VoWifiInboxPage> {
  late VoWifiMessageStore _store;
  StreamSubscription<void>? _updates;
  List<Map<String, Object?>> _messages = [];
  String _direction = 'all';
  (String, String)? _conversation;
  String _query = '';
  bool _loading = true;
  final _selection = RecordSelection();
  void _selectionChanged() {
    if (mounted) setState(() {});
  }

  bool _failed = false;
  int _loadGeneration = 0;
  bool? _localPrivacyOverride;
  final AppSettings _appSettings = AppSettings();

  bool get _isMasked => _localPrivacyOverride ?? VoWifiPrivacy.isEnabled;

  String _phone(String value) =>
      _isMasked ? value.replaceAll(RegExp(r'\d'), '•') : value;

  String _privateText(String value, String hiddenLabel) =>
      _isMasked ? hiddenLabel : value;

  String _lineSuffix(String value) => _isMasked ? '••••' : value;

  Widget _buildPrivacyButton(BuildContext context) {
    if (_localPrivacyOverride == null) return const VoWifiPrivacyAction();
    final tokens = PilotThemeTokens.of(context);
    final masked = _isMasked;
    return IconButton(
      key: const ValueKey('vowifi-privacy-toggle'),
      tooltip: masked ? '显示号码与短信内容' : '开启截图打码',
      color: masked ? tokens.primary : tokens.textSecondary,
      onPressed: () {
        _selection.clear();
        setState(() => _localPrivacyOverride = !masked);
      },
      icon: Icon(
        masked ? Icons.visibility_off_outlined : Icons.visibility_outlined,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _localPrivacyOverride = widget.privacyMaskedOverride;
    _selection.addListener(_selectionChanged);
    _appSettings.addListener(_onPrivacySettingsChanged);
    _store = widget.messages ?? VoWifiMessageStore();
    _updates = VoWifiMessageStore.changes.listen((_) => unawaited(_load()));
    unawaited(_load());
  }

  void _onPrivacySettingsChanged() {
    if (mounted) _selection.clear();
  }

  @override
  void didUpdateWidget(covariant VoWifiInboxPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lineKey != widget.lineKey ||
        oldWidget.messages != widget.messages) {
      if (oldWidget.messages != widget.messages) {
        _store = widget.messages ?? VoWifiMessageStore();
      }
      _selection.clear();
      _conversation = null;
      _messages = [];
      _loading = true;
      _failed = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    try {
      final messages = await _store.list(widget.lineKey);
      if (!mounted || generation != _loadGeneration) return;
      _selection.retain(
        messages.map((row) => row['id']).whereType<int>().toSet(),
      );
      setState(() {
        _messages = messages;
        _failed = false;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _failed = true;
        _loading = false;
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
    final theme = Theme.of(context);
    final messages = _messages
        .where(
          (message) =>
              _direction == 'all' || message['direction'] == _direction,
        )
        .toList(growable: false);
    final groups = groupVoWifiMessages(messages)
        .where(
          (group) =>
              _isMasked ||
              _query.isEmpty ||
              (!_isMasked &&
                  (group.peer.contains(_query) ||
                      group.messages.any(
                        (m) => (m['content'] as String? ?? '')
                            .toLowerCase()
                            .contains(_query.toLowerCase()),
                      ))),
        )
        .toList();
    final tokens = PilotThemeTokens.of(context);
    if (_conversation != null) return _conversationView();
    return Scaffold(
      backgroundColor: tokens.background,
      appBar: AppBar(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        actions: [
          PopupMenuButton<String>(
            tooltip: voWifiL10n(context).voWifiFilterMessages,
            icon: const Icon(Icons.tune_rounded, size: 22),
            initialValue: _direction,
            onSelected: (value) {
              if (value == _direction) return;
              _selection.clear();
              setState(() => _direction = value);
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'all',
                child: Text(voWifiL10n(context).voWifiAll),
              ),
              PopupMenuItem(
                value: 'incoming',
                child: Text(voWifiL10n(context).voWifiInbox),
              ),
              PopupMenuItem(
                value: 'outgoing',
                child: Text(voWifiL10n(context).voWifiSent),
              ),
            ],
          ),
          _buildPrivacyButton(context),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 12),
          child: CommunicationGlass(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoSearchTextField(
                      placeholder: _isMasked
                          ? voWifiL10n(context).voWifiUnhideToSearch
                          : voWifiL10n(context).voWifiSearch,
                      enabled: !_isMasked,
                      onChanged: (value) {
                        if (value == _query) return;
                        _selection.clear();
                        setState(() => _query = value);
                      },
                    ),
                  ),
                  if (widget.onCompose != null) ...[
                    const SizedBox(width: 12),
                    IconButton(
                      onPressed: widget.onCompose,
                      tooltip: voWifiL10n(context).voWifiNewMessage,
                      icon: const Icon(CupertinoIcons.square_pencil, size: 28),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            recordToolbar(
              context,
              _selection,
              groups
                  .expand((group) => group.messages)
                  .map((row) => row['id'])
                  .whereType<int>()
                  .toSet(),
              _store.deleteRecords,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  voWifiL10n(context).voWifiMessages,
                  style: theme.textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  voWifiL10n(context).voWifiCouldNotLoadMessagesPullDownToRetry,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView.separated(
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 64),
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(20),
                  itemCount: groups.isEmpty ? 1 : groups.length,
                  itemBuilder: (context, index) {
                    if (groups.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Column(
                          children: [
                            Icon(
                              _direction == 'incoming'
                                  ? CupertinoIcons.tray
                                  : CupertinoIcons.paperplane,
                              size: 36,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _direction == 'all'
                                  ? voWifiL10n(context).voWifiNoConversations
                                  : _direction == 'incoming'
                                  ? voWifiL10n(
                                      context,
                                    ).voWifiNoReceivedMessagesYet
                                  : voWifiL10n(context).voWifiNoSentMessagesYet,
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              voWifiL10n(
                                context,
                              ).voWifiConnectWiFiCallingAndKeepTheAppIn,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      );
                    }
                    final group = groups[index];
                    final latest = group.messages.first;
                    final suffix = group.lineKey.length > 4
                        ? group.lineKey.substring(group.lineKey.length - 4)
                        : group.lineKey;
                    return recordSwipe(
                      context,
                      identity: '${group.lineKey}|${group.peer}',
                      ids: group.messages
                          .map((m) => m['id'])
                          .whereType<int>()
                          .toSet(),
                      unread: group.messages.any(
                        (m) =>
                            m['is_read'] == 0 && m['direction'] == 'incoming',
                      ),
                      selection: _selection,
                      read: _store.markRead,
                      remove: _store.deleteRecords,
                      child: Builder(
                        builder: (context) {
                          final hasUnread = group.messages.any(
                            (m) =>
                                m['is_read'] == 0 &&
                                m['direction'] == 'incoming',
                          );
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                            ),
                            leading: PilotIconBox(
                              icon: hasUnread
                                  ? Icons.mark_chat_unread_rounded
                                  : Icons.chat_bubble_outline_rounded,
                              tone: hasUnread ? tokens.success : tokens.cyan,
                              size: 40,
                              iconSize: 19,
                            ),
                            title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _phone(group.peer),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.tabularStyle(
                                  fontSize: 15,
                                  weight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _conversationDate(latest['at'] as String? ?? ''),
                              style: tokens.tabularStyle(
                                fontSize: 11.5,
                                color: tokens.textTertiary,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _privateText(
                                latest['content'] as String? ?? '',
                                voWifiL10n(context).voWifiMessageHidden,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: tokens.textSecondary,
                              ),
                            ),
                            if (widget.lineKey == null)
                              Text(
                                'SIM ····${_lineSuffix(suffix)}',
                                style: tokens.tabularStyle(
                                  fontSize: 11.5,
                                  color: tokens.textTertiary,
                                ),
                              ),
                          ],
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: tokens.textTertiary,
                        ),
                        onTap: () {
                          _selection.clear();
                          setState(
                            () => _conversation = (group.lineKey, group.peer),
                          );
                        },
                      );
                        },
                      ),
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

  String _conversationDate(String value) {
    final date = DateTime.tryParse(value)?.toLocal();
    if (date == null) return '';
    final now = DateTime.now();
    if (DateUtils.isSameDay(date, now)) {
      return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    }
    if (DateUtils.isSameDay(date, DateTime(now.year, now.month, now.day - 1))) {
      return voWifiL10n(context).voWifiYesterday;
    }
    return '${date.month}/${date.day}';
  }

  Widget _conversationView() {
    final tokens = PilotThemeTokens.of(context);
    final key = _conversation!;
    final rows =
        _messages
            .where((m) => m['line_key'] == key.$1 && m['peer'] == key.$2)
            .toList()
          ..sort(
            (a, b) =>
                (a['at'] as String? ?? '').compareTo(b['at'] as String? ?? ''),
          );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _conversation = null);
      },
      child: Scaffold(
        backgroundColor: tokens.background,
        appBar: AppBar(
          backgroundColor: tokens.surface,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: voWifiL10n(context).voWifiConversations,
            onPressed: () => setState(() => _conversation = null),
          ),
          title: Text(
            _phone(key.$2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tokens.tabularStyle(
              fontSize: 16,
              weight: FontWeight.w800,
              color: tokens.textPrimary,
            ),
          ),
          actions: [_buildPrivacyButton(context)],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: rows
                      .map(
                        (row) => Align(
                          alignment: row['direction'] == 'outgoing'
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: .88,
                            child: _messageTile(row),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
              if (widget.onReply != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.reply_rounded),
                      label: Text(voWifiL10n(context).voWifiReply),
                      onPressed: () => widget.onReply!(key.$1, key.$2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _messageTile(Map<String, Object?> message) {
    final tokens = PilotThemeTokens.of(context);
    final outgoing = message['direction'] == 'outgoing';
    final date = DateTime.tryParse(message['at'] as String? ?? '')?.toLocal();
    final time = date == null
        ? ''
        : '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
              '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final state = switch (message['state']) {
      'received' => voWifiL10n(context).voWifiReceived,
      'submitted' => voWifiL10n(context).voWifiSubmittedDeliveryUnconfirmed,
      'submitting' => voWifiL10n(context).voWifiSubmitting,
      'failed' => voWifiL10n(context).voWifiFailed,
      _ => message['state'] as String? ?? '',
    };
    final line = message['line_key'] as String? ?? '';
    final suffix = line.length > 4 ? line.substring(line.length - 4) : line;
    final rawContent = message['content'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: outgoing ? tokens.surfaceActive : tokens.surface,
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          border: Border.all(
            color: outgoing ? tokens.borderActive : tokens.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              _phone(message['peer'] as String? ?? ''),
              style: tokens.tabularStyle(
                fontSize: 14,
                weight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            SelectableText(
              _privateText(
                rawContent,
                voWifiL10n(context).voWifiMessageHidden,
              ),
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '$state · $time',
              style: tokens.tabularStyle(
                fontSize: 11.5,
                color: tokens.textSecondary,
              ),
            ),
            if (widget.lineKey == null && suffix.isNotEmpty)
              Text(
                'SIM ····${_lineSuffix(suffix)}',
                style: tokens.tabularStyle(
                  fontSize: 11,
                  color: tokens.textTertiary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
