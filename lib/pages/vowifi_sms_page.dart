import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nlpa2/vowifi_sms/vowifi_sms_plugin.dart';

import '../services/vowifi_sms_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/styled_header_scaffold.dart';

class VowifiSmsPage extends StatefulWidget {
  const VowifiSmsPage({super.key});

  @override
  State<VowifiSmsPage> createState() => _VowifiSmsPageState();
}

class _VowifiSmsPageState extends State<VowifiSmsPage> {
  final VowifiSmsService _service = VowifiSmsService();
  final TextEditingController _toController = TextEditingController();
  final TextEditingController _messageController = TextEditingController();
  String? _selectedSessionId;
  bool _formattingRecipient = false;

  @override
  void initState() {
    super.initState();
    _toController.addListener(_formatRecipientController);
  }

  @override
  void dispose() {
    _toController.removeListener(_formatRecipientController);
    _toController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  bool get _isZh =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  @override
  Widget build(BuildContext context) {
    final isZh = _isZh;
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final sessions = _service.sessions;
        if (sessions.isNotEmpty &&
            !sessions.any((session) => session.id == _selectedSessionId)) {
          _selectedSessionId = sessions.first.id;
        }
        final selected = sessions
            .where((s) => s.id == _selectedSessionId)
            .firstOrNull;
        return StyledHeaderScaffold(
          showBackButton: false,
          compact: true,
          title: isZh ? 'VoWiFi 短信会话' : 'VoWiFi',
          subtitle: isZh
              ? '当前 ${sessions.length} 个活动会话'
              : '${sessions.length} active session(s)',
          actions: [
            IconButton(
              tooltip: isZh ? '全部断开' : 'Disconnect all',
              onPressed: _service.busy || sessions.isEmpty
                  ? null
                  : _service.disconnectAll,
              icon: const Icon(Icons.link_off),
            ),
          ],
          body: LayoutBuilder(
            builder: (context, constraints) {
              if (sessions.isEmpty) {
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [_buildEmptyState(context)],
                );
              }
              final wide = constraints.maxWidth >= 980;
              final leftPane = _buildSessionListPane(context, sessions);
              final rightPane = _buildDetailPane(
                context,
                selected,
                wide: wide,
                conversationHeight: wide ? 420 : 320,
              );
              if (!wide) {
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [leftPane, const SizedBox(height: 16), rightPane],
                );
              }
              return Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 340, child: leftPane),
                    const SizedBox(width: 16),
                    Expanded(child: rightPane),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        children: [
          PilotIconBox(
            icon: Icons.wifi_calling_3_outlined,
            tone: tokens.textTertiary,
            size: 52,
            iconSize: 24,
          ),
          const SizedBox(height: 14),
          Text(
            _isZh ? '暂无活动的 VoWiFi 会话' : 'No active VoWiFi sessions.',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _isZh
                ? '请在读卡器或卡片菜单中将 SIM 卡载入 VoWiFi 会话。'
                : 'Load a SIM into VoWiFi from the device page.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: tokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSessionListPane(
    BuildContext context,
    List<VowifiSessionInfo> sessions,
  ) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Text(
              _isZh ? '活动会话列表' : 'SESSIONS',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
                color: tokens.textSecondary,
              ),
            ),
          ),
          for (final session in sessions) _buildSessionCard(context, session),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _buildSessionCard(BuildContext context, VowifiSessionInfo session) {
    final tokens = PilotThemeTokens.of(context);
    final selected = session.id == _selectedSessionId;
    final (Color stateTone, bool isSemantic) = switch (session.state) {
      VowifiSmsConnectionState.registered => (tokens.success, true),
      VowifiSmsConnectionState.connecting ||
      VowifiSmsConnectionState.connected => (tokens.gold, true),
      VowifiSmsConnectionState.error => (tokens.danger, true),
      VowifiSmsConnectionState.disconnected => (tokens.textSecondary, false),
    };
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => setState(() => _selectedSessionId = session.id),
        child: Container(
          margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? tokens.surfaceActive : tokens.cockpitSurface,
            borderRadius: BorderRadius.circular(tokens.mediumRadius),
            border: Border.all(
              color: selected ? tokens.borderActive : tokens.borderSubtle,
              width: selected ? 1.45 : 1.0,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildProfileAvatarWithBadge(
                context,
                session,
                badgeCount: _messageCount(session),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.profileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: selected ? tokens.primary : tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _associatedLabel(session),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 11.5,
                        color: tokens.primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      session.readerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _SessionCountdownText(
                    remainingProvider: () => session.remaining,
                    formatter: _formatRemaining,
                    style: tokens.tabularStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7.5,
                      vertical: 2.5,
                    ),
                    decoration: isSemantic
                        ? tokens.semanticPillDecoration(stateTone, radius: 6)
                        : tokens.neutralPillDecoration(radius: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (session.state ==
                            VowifiSmsConnectionState.registered) ...[
                          Container(
                            width: 5.5,
                            height: 5.5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: stateTone,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Text(
                          _stateLabel(session.state),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: stateTone,
                          ),
                        ),
                      ],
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

  Widget _buildProfileAvatarWithBadge(
    BuildContext context,
    VowifiSessionInfo session, {
    required int badgeCount,
  }) {
    final resolvedIcon = session.profileResolvedIcon.trim();
    final customIcon = session.profileCustomIcon.trim();
    final imageBytes = session.profileIcon;
    ImageProvider? imageProvider;
    if (resolvedIcon.isNotEmpty) {
      try {
        imageProvider = MemoryImage(base64Decode(resolvedIcon));
      } catch (_) {}
    }
    if (customIcon.isNotEmpty) {
      try {
        imageProvider ??= MemoryImage(base64Decode(customIcon));
      } catch (_) {}
    }
    if (imageProvider == null && imageBytes != null && imageBytes.isNotEmpty) {
      imageProvider = MemoryImage(imageBytes);
    }
    final avatar = imageProvider != null
        ? CircleAvatar(radius: 24, backgroundImage: imageProvider)
        : CircleAvatar(
            radius: 24,
            backgroundColor: Theme.of(
              context,
            ).colorScheme.primary.withValues(alpha: 0.12),
            child: Text(
              session.profileName.trim().isEmpty
                  ? '?'
                  : session.profileName.trim().characters.first.toUpperCase(),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          );
    if (badgeCount <= 0) {
      return avatar;
    }
    final theme = Theme.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        Positioned(
          right: -4,
          top: -4,
          child: Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              shape: BoxShape.circle,
              border: Border.all(color: theme.colorScheme.surface, width: 2),
            ),
            child: Text(
              badgeCount > 99 ? '99+' : '$badgeCount',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onPrimary,
                fontWeight: FontWeight.w700,
                fontSize: badgeCount > 99 ? 8 : 10,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDetailPane(
    BuildContext context,
    VowifiSessionInfo? session, {
    required bool wide,
    required double conversationHeight,
  }) {
    return _buildConversationPane(
      context,
      session,
      wide: wide,
      conversationHeight: conversationHeight,
    );
  }

  Widget _buildConversationPane(
    BuildContext context,
    VowifiSessionInfo? session, {
    required bool wide,
    required double conversationHeight,
  }) {
    final tokens = PilotThemeTokens.of(context);
    if (session == null) {
      return _buildEmptyState(context);
    }
    final messages = _messagesForSession(session);
    final deliveryStatuses = _deliveryStatusByMessage(session);
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.border),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDetailHero(context, session, wide: wide),
            if ((session.lastError ?? '').isNotEmpty) ...[
              const SizedBox(height: 16),
              _buildErrorBanner(context, session.lastError!),
            ],
            const SizedBox(height: 18),
            Text(
              _isZh ? '短信时间线' : 'Messages',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _isZh
                  ? '实时会话收发记录与网络送达回执'
                  : 'Conversation timeline with network delivery updates.',
              style: TextStyle(
                fontSize: 12.5,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            if (messages.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: tokens.cockpitSurface,
                  borderRadius: BorderRadius.circular(tokens.mediumRadius),
                  border: Border.all(color: tokens.border),
                ),
                child: Text(
                  _isZh
                      ? '${_associatedLabel(session)} 暂无短信记录。'
                      : 'No messages for ${_associatedLabel(session)}.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else
              ...messages.map(
                (message) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Align(
                    alignment: message.direction == VowifiSmsDirection.outbound
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: _buildMessageCard(
                      context,
                      session,
                      message,
                      deliveryStatus: deliveryStatuses[message],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 18),
            _buildComposerCard(context, session),
          ],
        ),
      ),
    );
  }

  Widget _buildDetailHero(
    BuildContext context,
    VowifiSessionInfo session, {
    required bool wide,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = _isZh;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildProfileAvatarWithBadge(
            context,
            session,
            badgeCount: _messageCount(session),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.profileName,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 5),
                _associatedIdentityRow(context, session),
                const SizedBox(height: 6),
                Text(
                  _heroMetadataLine(session),
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (wide) ...[
                    OutlinedButton.icon(
                      onPressed: _service.busy
                          ? null
                          : () => _service.refreshSession(session.id),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(isZh ? '刷新' : 'Refresh'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _service.busy
                          ? null
                          : () => _service.disconnectSession(session.id),
                      icon: const Icon(Icons.link_off_rounded, size: 16),
                      label: Text(isZh ? '断开' : 'Disconnect'),
                    ),
                  ] else ...[
                    IconButton.outlined(
                      onPressed: _service.busy
                          ? null
                          : () => _service.refreshSession(session.id),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      tooltip: isZh ? '刷新' : 'Refresh',
                    ),
                    IconButton.outlined(
                      onPressed: _service.busy
                          ? null
                          : () => _service.disconnectSession(session.id),
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      tooltip: isZh ? '断开' : 'Disconnect',
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              _SessionCountdownText(
                remainingProvider: () => session.remaining,
                formatter: _formatRemaining,
                style: tokens.tabularStyle(
                  fontSize: 16,
                  weight: FontWeight.w800,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _associatedIdentityRow(
    BuildContext context,
    VowifiSessionInfo session,
  ) {
    final tokens = PilotThemeTokens.of(context);
    final identities = _sortedIdentities(session);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: identities.isEmpty
          ? null
          : () => _showIdentityPicker(context, session),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _associatedLabel(session),
                style: tokens.monoStyle(
                  fontSize: 13,
                  weight: FontWeight.w700,
                  color: tokens.primary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (identities.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                _isZh
                    ? '${identities.length} 个身份标识'
                    : '${identities.length} identities',
                style: TextStyle(
                  fontSize: 11.5,
                  color: tokens.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                Icons.swap_horiz_rounded,
                size: 16,
                color: tokens.primary,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String text) {
    final tokens = PilotThemeTokens.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: tokens.semanticPillDecoration(
        tokens.danger,
        radius: tokens.mediumRadius,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: tokens.danger, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageCard(
    BuildContext context,
    VowifiSessionInfo session,
    VowifiSmsMessage message, {
    String? deliveryStatus,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final outgoing = message.direction == VowifiSmsDirection.outbound;
    final status = _isStatusMessage(message);
    final fill = status
        ? tokens.info.withValues(alpha: tokens.isDark ? 0.14 : 0.08)
        : outgoing
        ? tokens.surfaceActive
        : tokens.cockpitSurface;
    return Container(
      constraints: BoxConstraints(
        maxWidth: status ? 760 : 680,
      ),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(tokens.mediumRadius),
          topRight: Radius.circular(tokens.mediumRadius),
          bottomLeft: Radius.circular(outgoing ? tokens.mediumRadius : 5),
          bottomRight: Radius.circular(outgoing ? 5 : tokens.mediumRadius),
        ),
        border: Border.all(
          color: outgoing ? tokens.borderActive : tokens.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 4,
                ),
                decoration: tokens.semanticPillDecoration(
                  _messageDirectionColor(context, message),
                  radius: 999,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _messageDirectionIcon(message),
                      size: 13,
                      color: _messageDirectionColor(context, message),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _messageDirectionLabel(message),
                      style: TextStyle(
                        fontSize: 11,
                        color: _messageDirectionColor(context, message),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _isStatusMessage(message)
                      ? null
                      : () => _populateRecipientFromMessage(message, session),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      _messageTitle(message, session),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.tabularStyle(
                        fontSize: 12.5,
                        weight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _formatTimestamp(message.timestamp),
                style: tokens.tabularStyle(
                  fontSize: 11,
                  color: tokens.textTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_isBinaryMessage(message)) ...[
            Text(
              _isZh ? '运营商服务二进制短信' : 'Carrier service SMS',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _isZh ? '二进制负载已隐藏' : 'Binary payload hidden',
              style: TextStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ] else
            SelectableText(
              _displayMessageText(message),
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: tokens.textPrimary,
              ),
            ),
          if (((deliveryStatus ?? '').isNotEmpty ||
                  (message.status).isNotEmpty) &&
              !_isStatusMessage(message)) ...[
            const SizedBox(height: 6),
            Text(
              (deliveryStatus ?? '').isNotEmpty
                  ? deliveryStatus!
                  : message.status,
              style: TextStyle(
                fontSize: 11,
                color: tokens.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildComposerCard(BuildContext context, VowifiSessionInfo? session) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = _isZh;
    final associated = session == null ? '' : _associatedLabel(session);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.cockpitSurface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  isZh ? '发送短信' : 'Compose SMS',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  isZh ? '点击上方号码可快速填入' : 'Tap a sender to reuse it',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          PilotLabeledField(
            label: isZh ? '短信内容' : 'Message',
            child: TextField(
              controller: _messageController,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: isZh ? '输入短信正文…' : 'Enter message text…',
              ),
            ),
          ),
          const SizedBox(height: 10),
          PilotLabeledField(
            label: isZh ? '收件号码 (E.164)' : 'Recipient (E.164)',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    controller: _toController,
                    keyboardType: TextInputType.phone,
                    style: tokens.tabularStyle(fontSize: 13.5),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s()-]')),
                    ],
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.alternate_email_rounded,
                        size: 18,
                      ),
                      hintText: _formatE164Display(associated).isEmpty
                          ? '+12025550123'
                          : _formatE164Display(associated),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: session == null || _service.busy
                        ? null
                        : _sendMessage,
                    icon: const Icon(Icons.send_rounded, size: 17),
                    label: Text(isZh ? '发送' : 'Send'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isZh
                ? '通过当前选中的 VoWiFi 会话以国际 E.164 号码格式（如 +447700900000）发送。'
                : 'Sent over the selected session with E.164 (+12025550123).',
            style: TextStyle(
              fontSize: 11.5,
              color: tokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showIdentityPicker(
    BuildContext context,
    VowifiSessionInfo session,
  ) async {
    final tokens = PilotThemeTokens.of(context);
    final isZh = _isZh;
    final identities = _sortedIdentities(session);
    if (identities.isEmpty) {
      return;
    }
    final selected = identities.contains(session.selectedIdentity.trim())
        ? session.selectedIdentity.trim()
        : (identities.contains(session.associatedIdentity.trim())
              ? session.associatedIdentity.trim()
              : identities.first);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final sTokens = PilotThemeTokens.of(sheetCtx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isZh ? '选择发送身份标识' : 'Select sending identity',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: sTokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  isZh
                      ? '以 + 开头的 P-Associated-URI 国际号码优先置顶。'
                      : 'P-Associated-URI values starting with + are listed first.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: sTokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: identities.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final identity = identities[index];
                      final active = identity == selected;
                      return Material(
                        color: active
                            ? sTokens.surfaceActive
                            : sTokens.cockpitSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            sTokens.mediumRadius,
                          ),
                          side: BorderSide(
                            color: active
                                ? sTokens.borderActive
                                : sTokens.borderSubtle,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                            sTokens.mediumRadius,
                          ),
                          onTap: () {
                            _service.selectSessionIdentity(
                              session.id,
                              identity,
                            );
                            Navigator.of(sheetCtx).pop();
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Icon(
                                  active
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_off_rounded,
                                  size: 19,
                                  color: active
                                      ? sTokens.primary
                                      : sTokens.textTertiary,
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _formatIdentityChoice(identity),
                                        style: sTokens.tabularStyle(
                                          fontSize: 13.5,
                                          weight: FontWeight.w800,
                                          color: sTokens.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        identity,
                                        style: sTokens.monoStyle(
                                          fontSize: 11.5,
                                          color: sTokens.textSecondary,
                                        ),
                                      ),
                                    ],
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

  Future<void> _sendMessage() async {
    final sessionId = _selectedSessionId;
    if (sessionId == null) {
      return;
    }
    final recipient = _normalizeE164(_toController.text);
    if (recipient == null) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: PilotThemeTokens.of(context).danger,
          content: Text(
            _isZh
                ? '收件号码需为国际 E.164 格式（例如 +447700900000）'
                : 'Recipient must be an E.164 number like +12025550123',
          ),
        ),
      );
      return;
    }
    await _service.sendTextSms(
      sessionId,
      to: recipient,
      text: _messageController.text.trim(),
    );
    _messageController.clear();
  }

  String _stateLabel(VowifiSmsConnectionState state) {
    final isZh = _isZh;
    return switch (state) {
      VowifiSmsConnectionState.disconnected => isZh ? '未连接' : 'Disconnected',
      VowifiSmsConnectionState.connecting => isZh ? '连接中' : 'Connecting',
      VowifiSmsConnectionState.connected => isZh ? '已连接' : 'Connected',
      VowifiSmsConnectionState.registered => isZh ? '已注册' : 'Registered',
      VowifiSmsConnectionState.error => isZh ? '异常' : 'Error',
    };
  }

  String _formatRemaining(Duration remaining) {
    final total = remaining.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String _associatedLabel(VowifiSessionInfo session) {
    final associated =
        (session.selectedIdentity.trim().isNotEmpty
                ? session.selectedIdentity
                : session.associatedIdentity)
            .trim();
    if (associated.isEmpty) {
      return session.iccid;
    }
    final lower = associated.toLowerCase();
    if (lower.startsWith('sip:')) {
      final body = associated.substring(4);
      final at = body.indexOf('@');
      return _formatE164Display(at > 0 ? body.substring(0, at) : body);
    }
    if (lower.startsWith('tel:')) {
      return _formatE164Display(associated.substring(4));
    }
    return _formatE164Display(associated);
  }

  String _heroMetadataLine(VowifiSessionInfo session) {
    return _isZh
        ? '已通过 ${session.readerName} 注册 · ICCID ${session.iccid} · 短信通道就绪'
        : 'Registered over ${session.readerName}, ICCID ${session.iccid}, ready for SMS traffic.';
  }

  List<String> _sortedIdentities(VowifiSessionInfo session) {
    final seen = <String>{};
    final identities = session.associatedIdentities
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty && seen.add(value))
        .toList(growable: false);
    identities.sort((a, b) {
      final aRank = _identityPriority(a);
      final bRank = _identityPriority(b);
      if (aRank != bRank) {
        return aRank.compareTo(bRank);
      }
      return a.compareTo(b);
    });
    return identities;
  }

  int _identityPriority(String identity) {
    final normalized = identity.trim().toLowerCase();
    if (normalized.startsWith('sip:+') || normalized.startsWith('tel:+')) {
      return 0;
    }
    if (normalized.contains('@')) {
      final local = normalized
          .replaceFirst(RegExp(r'^(sip:|tel:)'), '')
          .split('@')
          .first;
      if (local.startsWith('+')) {
        return 0;
      }
    }
    if (normalized.startsWith('sip:') || normalized.startsWith('tel:')) {
      return 1;
    }
    return 2;
  }

  String _formatIdentityChoice(String identity) {
    final lower = identity.toLowerCase();
    if (lower.startsWith('sip:')) {
      final body = identity.substring(4);
      final at = body.indexOf('@');
      return _formatE164Display(at > 0 ? body.substring(0, at) : body);
    }
    if (lower.startsWith('tel:')) {
      return _formatE164Display(identity.substring(4));
    }
    return _formatE164Display(identity);
  }

  int _messageCount(VowifiSessionInfo session) =>
      _messagesForSession(session).length;

  List<VowifiSmsMessage> _messagesForSession(VowifiSessionInfo session) {
    return List<VowifiSmsMessage>.from(
      session.messages.where((message) {
        return message.direction != VowifiSmsDirection.system;
      }).toList(),
    );
  }

  Map<VowifiSmsMessage, String> _deliveryStatusByMessage(
    VowifiSessionInfo session,
  ) {
    final result = <VowifiSmsMessage, String>{};
    final outbound = <VowifiSmsMessage>[];
    for (final message in session.messages) {
      if (message.direction == VowifiSmsDirection.outbound) {
        outbound.add(message);
        continue;
      }
      if (!_isStatusMessage(message)) {
        continue;
      }
      if (outbound.isEmpty) {
        continue;
      }
      final target = _findOutboundForStatus(outbound, message) ?? outbound.last;
      result[target] = _displayMessageText(message);
    }
    return result;
  }

  VowifiSmsMessage? _findOutboundForStatus(
    List<VowifiSmsMessage> outbound,
    VowifiSmsMessage status,
  ) {
    final text = status.text;
    final match = RegExp(
      r'\bto=([+0-9]+)\b',
      caseSensitive: false,
    ).firstMatch(text);
    final to = match?.group(1);
    if (to == null || to.isEmpty) {
      return null;
    }
    for (final message in outbound.reversed) {
      if (_normalizeE164(message.peer) == _normalizeE164(to)) {
        return message;
      }
    }
    return null;
  }

  String _displayMessageText(VowifiSmsMessage message) {
    final text = message.text.trim();
    final upper = text.toUpperCase();
    final isZh = _isZh;
    if (upper.startsWith('SMS-SUBMIT-REPORT ACCEPTED')) {
      return isZh ? '运营商网络已接收该短信。' : 'Message accepted by the network.';
    }
    if (upper.startsWith('SMS-SUBMIT-REPORT FAILURE')) {
      return isZh
          ? '短信提交失败。\n$text'
          : 'Message submission failed.\n$text';
    }
    if (upper.startsWith('SMS-STATUS-REPORT')) {
      return text.replaceFirst('SMS-STATUS-REPORT ', '');
    }
    if (upper.startsWith('SMS-RPDU HEX:')) {
      return isZh ? '已收到运营商提交回执。' : 'Carrier submit report received.';
    }
    if (text.startsWith('hex:')) {
      return isZh ? '运营商服务二进制短信' : 'Carrier service SMS';
    }
    return text;
  }

  bool _isStatusMessage(VowifiSmsMessage message) {
    final upper = message.text.toUpperCase();
    return message.direction == VowifiSmsDirection.system &&
        (upper.contains('SMS-SUBMIT-REPORT') ||
            upper.contains('SMS-STATUS-REPORT') ||
            upper.contains('SMS-RPDU'));
  }

  String _messageDirectionLabel(VowifiSmsMessage message) {
    if (_isStatusMessage(message)) {
      return _isZh ? '回执' : 'Update';
    }
    return message.direction == VowifiSmsDirection.outbound
        ? (_isZh ? '发出' : 'Sent')
        : (_isZh ? '收到' : 'Received');
  }

  IconData _messageDirectionIcon(VowifiSmsMessage message) {
    if (_isStatusMessage(message)) {
      return Icons.mark_email_read_outlined;
    }
    return message.direction == VowifiSmsDirection.outbound
        ? Icons.north_east_rounded
        : Icons.south_west_rounded;
  }

  Color _messageDirectionColor(BuildContext context, VowifiSmsMessage message) {
    final tokens = PilotThemeTokens.of(context);
    if (_isStatusMessage(message)) {
      return tokens.info;
    }
    return message.direction == VowifiSmsDirection.outbound
        ? tokens.primary
        : tokens.secondary;
  }

  String _messageTitle(VowifiSmsMessage message, VowifiSessionInfo session) {
    if (_isStatusMessage(message)) {
      return _isZh ? '送达状态回执' : 'Delivery Update';
    }
    if (message.direction == VowifiSmsDirection.outbound) {
      return _isZh
          ? '发往 ${_messagePeerLabel(message, session)}'
          : 'To ${_messagePeerLabel(message, session)}';
    }
    return _messagePeerLabel(message, session);
  }

  bool _isBinaryMessage(VowifiSmsMessage message) {
    return message.text.trim().startsWith('hex:');
  }

  String _messagePeerLabel(
    VowifiSmsMessage message,
    VowifiSessionInfo session,
  ) {
    final peer = message.peer.trim();
    if (peer.isEmpty) {
      return _associatedLabel(session);
    }
    final lower = peer.toLowerCase();
    if (lower.startsWith('sip:')) {
      final body = peer.substring(4);
      final at = body.indexOf('@');
      return _formatE164Display(at > 0 ? body.substring(0, at) : body);
    }
    if (lower.startsWith('tel:')) {
      return _formatE164Display(peer.substring(4));
    }
    return _formatE164Display(peer);
  }

  String _formatTimestamp(DateTime time) {
    final local = time.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')} $hh:$mm';
  }

  String _formatE164Display(String value) {
    final normalized = _normalizeE164(value);
    return normalized ?? value.trim();
  }

  void _populateRecipientFromMessage(
    VowifiSmsMessage message,
    VowifiSessionInfo session,
  ) {
    final peer = _messagePeerLabel(message, session);
    final normalized = _normalizeE164(peer);
    if (normalized == null) {
      return;
    }
    _toController.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
  }

  void _formatRecipientController() {
    if (_formattingRecipient) {
      return;
    }
    final current = _toController.text;
    final formatted = _formatRecipientInput(current);
    if (formatted == current) {
      return;
    }
    _formattingRecipient = true;
    _toController.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    _formattingRecipient = false;
  }

  String _formatRecipientInput(String value) {
    var working = value.trim();
    if (working.isEmpty) {
      return '';
    }
    final hasPlus = working.startsWith('+');
    working = working.replaceAll(RegExp(r'[^0-9+]'), '');
    if (hasPlus) {
      working = '+${working.replaceAll('+', '')}';
    } else {
      working = working.replaceAll('+', '');
    }
    return working;
  }

  String? _normalizeE164(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    var working = trimmed;
    if (working.toLowerCase().startsWith('sip:')) {
      working = working.substring(4);
      final at = working.indexOf('@');
      if (at > 0) {
        working = working.substring(0, at);
      }
    } else if (working.toLowerCase().startsWith('tel:')) {
      working = working.substring(4);
    }
    working = working.replaceAll(RegExp(r'[\s()-]'), '');
    if (!working.startsWith('+')) {
      return null;
    }
    final digits = working.substring(1);
    if (!RegExp(r'^[0-9]{8,15}$').hasMatch(digits)) {
      return null;
    }
    return '+$digits';
  }
}

class _SessionCountdownText extends StatefulWidget {
  const _SessionCountdownText({
    required this.remainingProvider,
    required this.formatter,
    this.style,
  });

  final Duration Function() remainingProvider;
  final String Function(Duration) formatter;
  final TextStyle? style;

  @override
  State<_SessionCountdownText> createState() => _SessionCountdownTextState();
}

class _SessionCountdownTextState extends State<_SessionCountdownText> {
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = TickerMode.valuesOf(context).enabled;
    if (active && _timer == null) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else if (!active && _timer != null) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      widget.formatter(widget.remainingProvider()),
      style: widget.style,
    );
  }
}
