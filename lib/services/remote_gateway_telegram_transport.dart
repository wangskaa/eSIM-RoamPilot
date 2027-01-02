part of 'remote_gateway_service.dart';

const int _maxTelegramUpdatesBytes = 524288;

const int _maxTelegramGetFileBytes = 65536;

/// The name a chat is shown with in the subscriber list.
String _telegramDisplayName(Map sender) {
  final first = '${sender['first_name'] ?? ''}'.trim();
  final last = '${sender['last_name'] ?? ''}'.trim();
  final username = '${sender['username'] ?? ''}'.trim();
  final full = '$first $last'.trim();
  if (full.isNotEmpty) return full;
  if (username.isNotEmpty) return '@$username';
  return 'Chat ${sender['id']}';
}

/// Sends a plain message to one specific chat.
///
/// Returns false when Telegram rejected the message, so a broadcast can
/// count what actually got through.
const int _maxWebhookResponseBytes = 256 * 1024;

const int _maxTelegramReplyResponseBytes = 65536;

const int _maxPendingWebhookCommandsPerBatch = 10;

Future<String> _readBoundedHttpResponseUtf8(
  HttpClientResponse response, {
  required int maxBytes,
  required Duration timeout,
}) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(timeout)) {
    if (builder.length + chunk.length > maxBytes) {
      try {
        final socket = await response.detachSocket();
        socket.destroy();
      } catch (_) {}
      throw const RemoteGatewayException('response_too_large');
    }
    builder.add(chunk);
  }
  return utf8.decode(builder.takeBytes(), allowMalformed: true);
}

/// The text of a release notice, used by the automatic update notification
/// and by the `/announce` command.
String _formatReleaseNotice(UpdateInfo update) {
  final changelog = update.changelog ?? '';
  final candidateUrl = update.downloadUrl ?? update.url;
  final safeUrl = UpdateService.isTrustedUpdateUrl(candidateUrl)
      ? candidateUrl
      : (UpdateService.isTrustedUpdateUrl(update.url) ? update.url : '');
  final shaLine = (update.sha256 != null && update.sha256!.isNotEmpty)
      ? '🔐 SHA-256：${update.sha256}\n'
      : '';
  final urlLine = safeUrl.isEmpty ? '' : '📥 下载地址：$safeUrl';
  return '🚀 SimPilot 有新版本：${update.version} (build ${update.build})\n'
      '${changelog.isEmpty ? '' : '$changelog\n'}'
      '$shaLine'
      '$urlLine'.trimRight();
}

/// Chat id used by the local console and the reverse-command channel.
const String _localConsoleChatId = 'local';

Map<String, Object?>? _stripTelegramButtonStylesImpl(
  Map<String, Object?> payload,
) {
  final markup = payload['reply_markup'];
  if (markup is! Map) return null;
  final rows = markup['inline_keyboard'];
  if (rows is! List) return null;
  var strippedAny = false;
  final cleanRows = <List<Map<String, Object?>>>[];
  for (final rawRow in rows) {
    if (rawRow is! List) continue;
    final cleanRow = <Map<String, Object?>>[];
    for (final rawBtn in rawRow) {
      if (rawBtn is! Map) continue;
      final copy = Map<String, Object?>.from(rawBtn);
      if (copy.remove('style') != null) {
        strippedAny = true;
      }
      cleanRow.add(copy);
    }
    if (cleanRow.isNotEmpty) {
      cleanRows.add(cleanRow);
    }
  }
  if (!strippedAny) return null;
  return <String, Object?>{
    ...payload,
    'reply_markup': <String, Object?>{'inline_keyboard': cleanRows},
  };
}

const Set<String> _coalescibleReadOnlyCallbackExact = <String>{
  'cmd:menu',
  'cmd:start',
  'cmd:help',
  'cmd:list',
  'cmd:status',
  'cmd:keepalive',
  'cmd:readers',
  'cmd:sms_recent',
  'cmd:download',
  'cmd:guard',
  'cmd:proxy',
  'cmd:location',
  'cmd:tunnel',
  'cmd:ledger',
  'cmd:vault',
  'cmd:bindings',
  'cmd:vowifi',
  'cmd:vowifi_logs',
};

bool _isCoalescibleReadOnlyCallbackData(String data) {
  if (_coalescibleReadOnlyCallbackExact.contains(data)) return true;
  return data.startsWith('ppage:') ||
      data.startsWith('card_panel:') ||
      data.startsWith('ka_panel:');
}

(int, String)? _coalescibleCallbackTarget(Map<String, Object?> update) {
  final cb = update['callback_query'];
  if (cb is! Map) return null;
  final data = cb['data'];
  if (data is! String || !_isCoalescibleReadOnlyCallbackData(data)) {
    return null;
  }
  final msg = cb['message'];
  final msgId = msg is Map ? msg['message_id'] : null;
  if (msgId is! int) return null;
  final chat = msg is Map ? msg['chat'] : null;
  final chatKey = chat is Map ? '${chat['id'] ?? ''}' : '';
  return (msgId, chatKey);
}

List<Map<String, Object?>> _coalesceTelegramUpdateBatchImpl(
  List<Map<String, Object?>> updates,
) {
  if (updates.length <= 1) return List<Map<String, Object?>>.from(updates);
  final out = <Map<String, Object?>>[];
  for (var i = 0; i < updates.length; i++) {
    final current = updates[i];
    final currentTarget = _coalescibleCallbackTarget(current);
    if (currentTarget != null && i + 1 < updates.length) {
      final nextTarget = _coalescibleCallbackTarget(updates[i + 1]);
      if (nextTarget == currentTarget) {
        // Superseded by an immediately following read-only panel navigation on
        // the exact same Telegram message bubble.
        continue;
      }
    }
    out.add(current);
  }
  return out;
}

extension RemoteGatewayTelegramTransport on RemoteGatewayService {
  String _telegramCallbackToastText(String data) {
    if (data == 'cmd:menu' || data == 'cmd:start' || data == 'cmd:help') {
      return '正在打开 SimPilot 远控工作台...';
    } else if (data == 'cmd:list') {
      return '正在读取卡片矩阵...';
    } else if (data == 'cmd:status') {
      return '正在刷新 3D 联动与基带态势...';
    } else if (data == 'cmd:keepalive') {
      return '正在读取自动保号计划...';
    } else if (data == 'cmd:readers') {
      return '正在读取物理卡槽与双芯片...';
    } else if (data.startsWith('pslot_on:') ||
        data.startsWith('pslot_off:') ||
        data.startsWith('pslot_tmp:')) {
      return '正在切换内置物理卡槽状态...';
    } else if (data == 'cmd:retry_sms') {
      return '正在补发未送达短信...';
    } else if (data == 'cmd:sms_recent') {
      return '正在读取最近收码记录...';
    } else if (data == 'cmd:download') {
      return '正在打开远程下卡说明...';
    } else if (data == 'cmd:download_test') {
      return '正在下载 Speedtest 测试 eSIM...';
    } else if (data == 'cmd:back') {
      return '正在切回默认主卡...';
    } else if (data == 'cmd:default') {
      return '正在绑定当前卡为默认主卡...';
    } else if (data == 'cmd:kick') {
      return '正在刷新基带重新搜网...';
    } else if (data == 'cmd:omapi_unlock_ask') {
      return '正在打开 OMAPI 安全锁恢复确认...';
    } else if (data == 'cmd:omapi_unlock_ok') {
      return '正在重置 OMAPI 安全保护锁并重连...';
    } else if (data == 'cmd:guard') {
      return '正在读取流量卫士...';
    } else if (data == 'cmd:guard_toggle') {
      return '正在切换流量卫士开关...';
    } else if (data == 'cmd:guard_restore_toggle') {
      return '正在切换回主卡数据还原策略...';
    } else if (data == 'cmd:guard_now') {
      return '正在立即锁定移动数据...';
    } else if (data == 'cmd:proxy') {
      return '正在读取代理控制器与节点...';
    } else if (data == 'cmd:proxy_toggle') {
      return '正在切换代理联动开关...';
    } else if (data == 'cmd:proxy_restore_toggle') {
      return '正在切换回主卡节点还原策略...';
    } else if (data.startsWith('pgrp:')) {
      return '正在切换代理策略组...';
    } else if (data.startsWith('ppage:')) {
      return '正在翻页查看代理节点...';
    } else if (data.startsWith('pnode:')) {
      return '正在切换代理出口节点...';
    } else if (data == 'cmd:location') {
      return '正在读取虚拟定位状态...';
    } else if (data == 'cmd:location_stop') {
      return '正在停止虚拟定位...';
    } else if (data == 'cmd:location_link_toggle') {
      return '正在切换切卡自动定位开关...';
    } else if (data == 'cmd:location_restore_toggle') {
      return '正在切换回主卡 GPS 恢复策略...';
    } else if (data == 'cmd:location_mode_toggle') {
      return '正在切换虚拟定位注入通道...';
    } else if (data.startsWith('loc_preset:')) {
      return '正在注入预设城市坐标...';
    } else if (data == 'cmd:tunnel') {
      return '正在读取接码通道状态...';
    } else if (data == 'cmd:ledger') {
      return '正在读取保号账本...';
    } else if (data == 'cmd:vault') {
      return '正在读取未启用 LPA 囤卡库...';
    } else if (data == 'cmd:bindings') {
      return '正在读取服务绑定台账...';
    } else if (data == 'cmd:vowifi') {
      return '正在读取 VoWiFi 状态...';
    } else if (data == 'cmd:vowifi_check') {
      return '正在校验 VoWiFi IMS 注册连通性...';
    } else if (data == 'cmd:vowifi_on') {
      return '正在发起 VoWiFi 连接...';
    } else if (data == 'cmd:vowifi_off') {
      return '正在断开 VoWiFi 连接...';
    } else if (data == 'cmd:vowifi_logs') {
      return '正在读取 VoWiFi 连接日志...';
    } else if (data == 'list_mode:temp') {
      return _telegramListTempMode
          ? '当前已是 5分临时接码 模式，直接点击下方卡片即可'
          : '已切换为 5分临时接码 模式（切卡 5 分钟后自动回主卡）';
    } else if (data == 'list_mode:perm') {
      return !_telegramListTempMode
          ? '当前已是 持久切卡 模式，直接点击下方卡片即可'
          : '已切换为 持久切卡 模式（切换后长驻不自动回滚）';
    } else if (data.startsWith('card_panel:')) {
      return '正在展开单卡精细管理面板...';
    } else if (data.startsWith('ka_panel:')) {
      return '正在展开单卡保号周期面板...';
    } else if (data.startsWith('use:')) {
      return '正在下发持久切卡指令...';
    } else if (data.startsWith('use_temp:')) {
      return '正在下发 5 分钟临时接码切卡指令...';
    } else if (data.startsWith('ka_set:')) {
      return '正在保存定时保号周期...';
    } else if (data.startsWith('ka_now:')) {
      return '正在启动 3 分钟驻网保号...';
    } else if (data.startsWith('ka_off:')) {
      return '正在关闭该卡自动保号...';
    } else if (data.startsWith('ka_done:')) {
      return '正在按今日完成顺延下次保号日...';
    } else if (data.startsWith('ka_chip:')) {
      return '正在切换芯片查看保号列表...';
    } else if (data.startsWith('reader:')) {
      return '正在切换目标卡槽或芯片...';
    } else if (data.startsWith('ren_hint:')) {
      return '请按提示发送 /rename 指令';
    } else if (data.startsWith('del:')) {
      return '正在生成二步删卡确认码...';
    } else if (data.startsWith('del_ok:')) {
      return '正在从芯片抹除卡片...';
    } else if (data == 'del_cancel') {
      return '已取消删除';
    } else if (data.startsWith('vwussd_r:')) {
      return '正在回复 USSD 菜单...';
    } else if (data.startsWith('vwussd_end:')) {
      return '正在结束 USSD 会话...';
    }
    return '正在执行...';
  }

  void _acknowledgeTelegramCallbackImmediately(
    Map<String, Object?> update,
    String allowedChat,
    String token,
  ) {
    final cb = update['callback_query'];
    if (cb is! Map) return;
    final from = cb['from'];
    final message = cb['message'];
    final chat = message is Map ? message['chat'] : null;
    if (from is! Map ||
        chat is! Map ||
        chat['type'] != 'private' ||
        '${chat['id']}' != allowedChat ||
        '${from['id']}' != allowedChat ||
        from['is_bot'] == true) {
      return;
    }
    final callbackId = cb['id'];
    final data = cb['data'];
    if (callbackId is! String ||
        callbackId.isEmpty ||
        data is! String ||
        data.isEmpty) {
      return;
    }
    update['_callbackAnswered'] = true;
    unawaited(
      _answerTelegramCallbackQuery(
        token,
        callbackId,
        text: _telegramCallbackToastText(data),
      ).catchError((Object _) {}),
    );
  }

  Future<void> _pollTelegram(int generation) async {
    final config = _configuration;
    final token = config?.telegramToken;
    final allowedChat = config?.telegramChatId;
    if (token == null || allowedChat == null) return;
    unawaited(_registerTelegramBotCommands(token).catchError((Object _) {}));
    final prefs = await SharedPreferences.getInstance();
    var pollOffset = prefs.getInt(RemoteGatewayService._telegramOffsetKey) ?? 0;
    var consecutiveFailures = 0;
    final pendingQueue = <Map<String, Object?>>[];
    var consumerRunning = false;

    Future<void> drainQueue() async {
      if (consumerRunning) return;
      consumerRunning = true;
      try {
        while (_running &&
            _telegramPollGeneration == generation &&
            pendingQueue.isNotEmpty) {
          final update = pendingQueue.removeAt(0);
          final updateId = update['update_id'];
          if (updateId is int) {
            await prefs.setInt(
              RemoteGatewayService._telegramOffsetKey,
              updateId + 1,
            );
          }
          _TelegramReply? reply;
          try {
            reply = await _dispatchTelegramUpdate(
              update,
              allowedChat,
              token: token,
            ).timeout(const Duration(seconds: 75));
          } catch (e) {
            final safeCode = RemoteGatewayService._errorCode(e);
            RemoteGatewayService._log.warning(
              'Error handling telegram update ($safeCode): ${RemoteGatewayService._redactSensitiveText(e.toString())}',
            );
            reply = _buildTelegramErrorReply(safeCode);
          }
          if (reply != null &&
              _running &&
              _telegramPollGeneration == generation) {
            await _sendTelegramReplyWithRetry(reply);
            if (_session != null &&
                _session!.state == 'waiting_for_service' &&
                _networkStatus != null) {
              _onNetworkStatus(_networkStatus!);
            }
          }
        }
      } finally {
        consumerRunning = false;
      }
      if (_running &&
          _telegramPollGeneration == generation &&
          pendingQueue.isNotEmpty) {
        unawaited(drainQueue());
      }
    }

    while (_running && _telegramPollGeneration == generation) {
      _checkOverdueSessionIfNeeded();
      try {
        final updates = await _telegramGetUpdates(token, pollOffset);
        if (!_running || _telegramPollGeneration != generation) {
          pendingQueue.clear();
          return;
        }
        consecutiveFailures = 0;
        _lastTelegramError = null;
        if (updates.isEmpty) continue;
        for (final update in updates) {
          final updateId = update['update_id'];
          if (updateId is! int) continue;
          if (updateId + 1 > pollOffset) {
            pollOffset = updateId + 1;
          }
          _acknowledgeTelegramCallbackImmediately(update, allowedChat, token);
          pendingQueue.add(update);
        }
        final compacted = RemoteGatewayService.coalesceTelegramUpdateBatch(
          pendingQueue,
        );
        pendingQueue
          ..clear()
          ..addAll(compacted);
        unawaited(drainQueue());
      } catch (error) {
        if (!_running || _telegramPollGeneration != generation) {
          pendingQueue.clear();
          return;
        }
        consecutiveFailures++;
        _lastTelegramError = RemoteGatewayService._errorCode(error);
        if (error is SocketException ||
            error is TimeoutException ||
            error is HandshakeException ||
            error is HttpException) {
          _telegramHttpClient.close(force: true);
          _telegramHttpClient = RemoteGatewayService._createTelegramHttpClient();
        }
        await Future<void>.delayed(
          RemoteGatewayService.telegramRetryDelayForAttempt(consecutiveFailures),
        );
      }
    }
  }

  Future<void> _registerTelegramBotCommands(String token) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/setMyCommands');
    final request = await _telegramSendHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'commands': [
          {'command': 'list', 'description': '卡片矩阵 · eSIM 列表与一键切卡面板'},
          {'command': 'status', 'description': '3D 联动 · 基带态势、电量温度与芯片空间'},
          {'command': 'tunnel', 'description': '通信接码 · 接码通道与 Web 接码舱'},
          {'command': 'sms_recent', 'description': '通信接码 · 最近收码与验证码一键复制'},
          {'command': 'vowifi', 'description': '通信接码 · 全通道 VoWiFi 状态与日志'},
          {'command': 'keepalive', 'description': '金库保号 · 定时自动切卡驻网保号'},
          {'command': 'ledger', 'description': '金库保号 · 保号账本与到期排期'},
          {'command': 'vault', 'description': '金库保号 · 未启用 LPA 囤卡库'},
          {'command': 'bindings', 'description': '金库保号 · 号码绑定服务台账'},
          {'command': 'guard', 'description': '3D 联动 · 流量卫士移动数据锁定'},
          {'command': 'proxy', 'description': '3D 联动 · 代理控制器策略组与节点'},
          {'command': 'location', 'description': '3D 联动 · 虚拟定位状态与城市注入'},
          {'command': 'readers', 'description': '物理卡槽与双芯片切换 (SIM / SE0 / SE1)'},
          {'command': 'use_temp', 'description': '5 分钟临时接码切卡 (例: /use_temp 2)'},
          {'command': 'use', 'description': '持久切换卡位 (例: /use 2)'},
          {'command': 'back', 'description': '立即切回默认常驻主卡'},
          {'command': 'default', 'description': '将当前激活卡设为默认主卡'},
          {'command': 'kick', 'description': '快速刷新基带重搜漫游网络'},
          {'command': 'rename', 'description': '修改卡片备注名 (例: /rename 2 英国卡)'},
          {'command': 'download', 'description': '远程下卡说明或直接发送二维码图片'},
          {'command': 'delete', 'description': '命令级二步删卡校验 (例: /delete 2)'},
          {'command': 'help', 'description': '打开 SimPilot 远控工作台'},
        ],
      }),
    );
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    await response.drain<void>().timeout(const Duration(seconds: 10));
  }

  Future<void> _answerTelegramCallbackQuery(
    String token,
    String callbackQueryId, {
    String? text,
  }) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/answerCallbackQuery');
    final request = await _telegramSendHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'callback_query_id': callbackQueryId,
        if (text != null && text.isNotEmpty) 'text': text,
      }),
    );
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 8));
    await response.drain<void>().timeout(const Duration(seconds: 8));
  }

  Future<List<Map<String, Object?>>> _telegramGetUpdates(
    String token,
    int offset, {
    int limit = 20,
  }) async {
    // 20s long-poll cycles safely inside the 30-45s idle TCP drop threshold of
    // Clash/Mihomo TUN proxies and carrier NAT gateways, preventing 30s+ stalls.
    final uri = Uri.https('api.telegram.org', '/bot$token/getUpdates', {
      'offset': '$offset',
      'limit': '$limit',
      'timeout': '20',
      'allowed_updates': '["message","callback_query"]',
    });
    final request = await _telegramHttpClient.getUrl(uri).timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 28));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response
          .drain<void>()
          .timeout(const Duration(seconds: 5))
          .catchError((Object _) {});
      throw const RemoteGatewayException('telegram_api_error');
    }
    final builder = BytesBuilder(copy: false);
    var overflowed = false;
    await for (final chunk in response.timeout(const Duration(seconds: 28))) {
      final remaining = _maxTelegramUpdatesBytes - builder.length;
      if (chunk.length > remaining) {
        if (remaining > 0) {
          builder.add(chunk.sublist(0, remaining));
        }
        overflowed = true;
        break;
      }
      builder.add(chunk);
    }
    if (overflowed) {
      try {
        final socket = await response.detachSocket();
        socket.destroy();
      } catch (_) {}
      if (limit > 1) {
        return _telegramGetUpdates(token, offset, limit: 1);
      }
      final prefixText = utf8.decode(builder.takeBytes(), allowMalformed: true);
      final idMatch = RegExp(r'"update_id"\s*:\s*(\d+)').firstMatch(prefixText);
      final oversizedId =
          idMatch != null ? int.tryParse(idMatch.group(1)!) : null;
      if (oversizedId != null) {
        RemoteGatewayService._log.warning(
          'Skipping oversized Telegram update $oversizedId (> $_maxTelegramUpdatesBytes bytes)',
        );
        return <Map<String, Object?>>[
          <String, Object?>{'update_id': oversizedId, '_oversized': true},
        ];
      }
      throw const RemoteGatewayException('telegram_response_too_large');
    }
    final body = utf8.decode(builder.takeBytes());
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw const RemoteGatewayException('telegram_api_error');
    }
    if (decoded is! Map || decoded['ok'] != true || decoded['result'] is! List) {
      throw const RemoteGatewayException('telegram_api_error');
    }
    return (decoded['result'] as List)
        .whereType<Map>()
        .map((value) => Map<String, Object?>.from(value))
        .toList(growable: false);
  }

  @visibleForTesting
  Future<Map<String, Object?>?> handleTelegramUpdateForTesting(
    Map<String, Object?> update,
    String allowedChat,
  ) async {
    final reply = await _dispatchTelegramUpdate(update, allowedChat);
    return reply?.toPayload(allowedChat);
  }

  Future<_TelegramReply?> _dispatchTelegramUpdate(
    Map update,
    String allowedChat, {
    String? token,
  }) async {
    if (update['_oversized'] == true) return null;
    final callbackQuery = update['callback_query'];
    if (callbackQuery is Map) {
      return _handleTelegramCallbackQuery(
        callbackQuery,
        allowedChat,
        token: token,
        alreadyAnswered: update['_callbackAnswered'] == true,
      );
    }
    final message = update['message'];
    if (message is Map) {
      return _handleTelegramMessage(message, allowedChat, token: token);
    }
    return null;
  }

  Future<_TelegramReply?> _handleTelegramCallbackQuery(
    Map callbackQuery,
    String allowedChat, {
    String? token,
    bool alreadyAnswered = false,
  }) async {
    final from = callbackQuery['from'];
    final message = callbackQuery['message'];
    final chat = message is Map ? message['chat'] : null;
    if (from is! Map ||
        chat is! Map ||
        chat['type'] != 'private' ||
        '${chat['id']}' != allowedChat ||
        '${from['id']}' != allowedChat ||
        from['is_bot'] == true) {
      return null;
    }
    final callbackId = callbackQuery['id'];
    final data = callbackQuery['data'];
    if (data is! String || data.isEmpty) return null;

    if (!alreadyAnswered &&
        token != null &&
        callbackId is String &&
        callbackId.isNotEmpty) {
      unawaited(
        _answerTelegramCallbackQuery(
          token,
          callbackId,
          text: _telegramCallbackToastText(data),
        ).catchError((Object _) {}),
      );
    }

    final rawMessageId = message is Map ? message['message_id'] : null;
    final msgText = message is Map ? '${message['text'] ?? ''}' : '';
    final upperMsgText = msgText.toUpperCase();
    final isSmsOrCallBubble =
        msgText.contains('发件方：') ||
        msgText.contains('发件号码：') ||
        msgText.contains('主叫号码：') ||
        msgText.contains('来源通道：') ||
        msgText.contains('来自：') ||
        upperMsgText.contains('SIMPILOT · 收到') ||
        upperMsgText.contains('SIMPILOT · 来电') ||
        upperMsgText.contains('SIMPILOT · 呼入') ||
        upperMsgText.contains('SIMPILOT · 接码通道连通性测试') ||
        msgText.contains('收到呼入来电提醒');
    final emitsProgressFirst =
        data.startsWith('use:') ||
        data.startsWith('use_temp:') ||
        data.startsWith('ka_now:') ||
        data.startsWith('del_ok:') ||
        data == 'cmd:back' ||
        data == 'cmd:vowifi_on' ||
        data == 'cmd:download_test';
    final int? editableMessageId =
        (!isSmsOrCallBubble &&
            !emitsProgressFirst &&
            rawMessageId is int &&
            rawMessageId > 0)
        ? rawMessageId
        : null;

    _TelegramReply? reply;
    if (data == 'list_mode:temp' || data == 'list_mode:perm') {
      _telegramListTempMode = data == 'list_mode:temp';
      reply = await _buildListReply();
    } else if (data.startsWith('card_panel:')) {
      reply = await _buildSingleCardPanelReply(data.substring(11));
    } else if (data.startsWith('ka_panel:')) {
      reply = await _buildKeepAliveCardPanelReply(data.substring(9));
    } else if (data.startsWith('pgrp:')) {
      reply = await _selectProxyGroupByIndex(data.substring(5).trim());
    } else if (data.startsWith('ppage:')) {
      final page = int.tryParse(data.substring(6).trim()) ?? 0;
      reply = await _buildProxyReply(page: page);
    } else if (data.startsWith('pnode:')) {
      final idx = data.substring(6).trim();
      if (!AppSettings().proxyLinkageEnabled) {
        await AppSettings().setProxyLinkageEnabled(true);
      }
      final parsedIdx = int.tryParse(idx);
      final page = parsedIdx != null && parsedIdx > 0 ? (parsedIdx - 1) ~/ 8 : 0;
      reply = await _switchProxyNode(idx, returnFullPanel: true, page: page);
    } else if (data.startsWith('loc_preset:')) {
      reply = await _applyLocationPresetCode(data.substring(11).trim());
    } else if (data.startsWith('cmd:')) {
      reply = await _executeTelegramCommand(data.substring(4), '');
    } else if (data.startsWith('use:')) {
      reply = await _executeTelegramCommand('use', data.substring(4));
    } else if (data.startsWith('use_temp:')) {
      reply = await _executeTelegramCommand('use_temp', data.substring(9));
    } else if (data.startsWith('ka_set:')) {
      final parts = data.substring(7).split(':');
      if (parts.length == 2) {
        reply = await _executeTelegramCommand('keepalive', '${parts[0]} ${parts[1]}');
      }
    } else if (data.startsWith('ka_now:')) {
      reply = await _executeTelegramCommand('keepalive_now', data.substring(7));
    } else if (data.startsWith('ka_off:')) {
      reply = await _executeTelegramCommand('keepalive', '${data.substring(7)} off');
    } else if (data.startsWith('ka_done:')) {
      reply = await _executeTelegramCommand('keepalive', 'done ${data.substring(8)}');
    } else if (data.startsWith('ka_chip:')) {
      reply = await _executeTelegramCommand('keepalive_chip', data.substring(8));
    } else if (data.startsWith('reader:')) {
      reply = await _executeTelegramCommand('reader', data.substring(7));
    } else if (data.startsWith('pslot_on:') ||
        data.startsWith('pslot_off:') ||
        data.startsWith('pslot_tmp:')) {
      final sep = data.indexOf(':');
      final cmdKind = data.substring(0, sep);
      final slotIdx = int.tryParse(data.substring(sep + 1).trim());
      if (slotIdx != null && slotIdx >= 0 && slotIdx <= 3) {
        await PhysicalSimSlotService.instance.refresh(silent: true);
        final targetSlot = PhysicalSimSlotService.instance.slotAt(slotIdx);
        if ((targetSlot?.isEuicc ?? false) ||
            PhysicalSimSlotService.instance.isKnownEuiccSlot(slotIdx)) {
          reply = await _buildReadersReply(
            prefixHeader:
                '⚠️ <b>SIM ${slotIdx + 1} 为可插拔 eUICC 芯片卡槽，请通过卡片矩阵切卡管理。</b>',
          );
        } else {
          final res = cmdKind == 'pslot_tmp'
              ? await PhysicalSimSlotService.instance.startTemporaryEnable(
                  slotIdx,
                )
              : await PhysicalSimSlotService.instance.setSlotEnabled(
                  slotIdx,
                  enabled: cmdKind == 'pslot_on',
                );
          final header = res.ok
              ? (cmdKind == 'pslot_tmp'
                  ? '⚡ <b>已临时开启 SIM ${slotIdx + 1}（5 分钟到期自动关卡省电）</b>'
                  : (cmdKind == 'pslot_on'
                      ? '🟢 <b>已开启内置物理卡槽 SIM ${slotIdx + 1}</b>'
                      : '⚪ <b>已关闭内置物理卡槽 SIM ${slotIdx + 1}（省电断电）</b>'))
              : '⚠️ <b>切换 SIM ${slotIdx + 1} 失败：</b><code>${_escapeHtml(res.errorMessage ?? res.errorCode ?? 'unknown')}</code>';
          reply = await _buildReadersReply(prefixHeader: header);
        }
      }
    } else if (data.startsWith('ren_hint:')) {
      final rawSlot = data.substring(9).trim();
      final slot = _escapeHtml(rawSlot);
      reply = _TelegramReply(
        '✏️ <b>SimPilot · 修改 #$slot 号卡片备注名</b>\n'
        '<blockquote>💡 请直接在聊天框发送：\n'
        '<code>/rename $slot 新卡片名称</code>\n\n'
        '<i>示例：</i><code>/rename $slot 英国主力 +44</code></blockquote>',
        keyboard: [
          [
            _TelegramButton('⬅️ 返回单卡面板', 'card_panel:$rawSlot', style: 'primary'),
            const _TelegramButton('💠 卡片矩阵', 'cmd:list'),
          ],
        ],
      );
    } else if (data.startsWith('del:')) {
      reply = await _executeTelegramCommand('delete', data.substring(4));
    } else if (data.startsWith('del_ok:')) {
      reply = await _executeTelegramCommand('delete_confirm', data.substring(7));
    } else if (data == 'del_cancel') {
      reply = await _executeTelegramCommand('delete_cancel', '');
    } else if (data.startsWith('vwsms_ok:')) {
      reply = await _confirmTelegramVoWifiSms(data.substring(9).trim());
    } else if (data == 'vwsms_no') {
      _pendingVoWifiSms = null;
      reply = const _TelegramReply(
        '⚪ 已取消本次 VoWiFi 短信发送。',
        keyboard: [
          [_TelegramButton('⬅️ 查看状态', 'cmd:vowifi', style: 'primary')],
        ],
      );
    } else if (data.startsWith('vwussd_r:')) {
      final rest = data.substring(9);
      final sep = rest.indexOf(':');
      if (sep > 0 && sep + 1 < rest.length) {
        reply = await _handleTelegramVoWifiUssdCallbackReply(
          nonce: rest.substring(0, sep),
          menuChoice: rest.substring(sep + 1),
        );
      }
    } else if (data.startsWith('vwussd_end:')) {
      reply = await _handleTelegramVoWifiUssdCallbackCancel(
        data.substring(11).trim(),
      );
    }
    if (reply != null && editableMessageId != null) {
      return reply.withEditMessageId(editableMessageId);
    }
    return reply;
  }

  Future<_TelegramReply?> _handleTelegramMessage(
    Map message,
    String allowedChat, {
    String? token,
  }) async {
    final chat = message['chat'];
    final sender = message['from'];
    if (chat is! Map || sender is! Map) return null;
    // Every private chat that writes to the bot is remembered so that release
    // announcements can reach all of them. Registering grants no control
    // rights: the command filter below still only accepts the owner chat.
    // The local console uses a synthetic chat id; recording it would add a
    // subscriber that Telegram can never deliver to.
    if (chat['type'] == 'private' &&
        sender['is_bot'] != true &&
        '${chat['id']}' != _localConsoleChatId) {
      unawaited(
        TelegramRegistry.instance
            .record('${chat['id']}', _telegramDisplayName(sender))
            .catchError((Object _) {}),
      );
    }
    if (chat['type'] != 'private' ||
        '${chat['id']}' != allowedChat ||
        '${sender['id']}' != allowedChat ||
        sender['is_bot'] == true) {
      return null;
    }
    final fileId = _extractImageFileId(message);
    if (fileId != null) {
      return _handleTelegramQrImage(fileId, token: token ?? _configuration?.telegramToken);
    }
    final text = (message['text'] as String?) ?? (message['caption'] as String?);
    if (text is! String) return null;
    final trimmedText = text.trim();
    final lpaMatch = RegExp(
      r'(LPA:1\$[^\s]+)',
      caseSensitive: false,
    ).firstMatch(trimmedText);
    if (lpaMatch != null && !trimmedText.startsWith('/')) {
      return _executeTelegramCommand('download', lpaMatch.group(1)!);
    }
    final firstNewline = trimmedText.indexOf('\n');
    final commandLine = firstNewline == -1
        ? trimmedText
        : trimmedText.substring(0, firstNewline).trim();
    final restLines = firstNewline == -1
        ? ''
        : trimmedText.substring(firstNewline + 1).trim();
    final command = RegExp(
      r'^/(start|help|menu|list|status|use|use_temp|back|default|rename|keepalive|keepalive_now|ledger|vault|bindings|vowifi|vowifi_check|vowifi_on|vowifi_off|vowifi_logs|vowifisms|vowifiussd|ussd|readers|reader|retry_sms|sms|sms_recent|download|download_test|delete|delete_confirm|delete_cancel|announce|guard|guard_toggle|guard_restore_toggle|guard_now|proxy|proxy_toggle|proxy_restore_toggle|proxy_group|proxy_node|location|location_stop|location_link_toggle|location_restore_toggle|location_mode_toggle|tunnel|kick)(?:@[A-Za-z0-9_]+)?(?:\s+(.*))?$',
      caseSensitive: false,
    ).firstMatch(commandLine);
    if (command == null) return null;
    final name = command.group(1)!.toLowerCase();
    final firstArg = command.group(2)?.trim() ?? '';
    final argument = restLines.isEmpty
        ? firstArg
        : (firstArg.isEmpty ? restLines : '$firstArg $restLines');
    return _executeTelegramCommand(name, argument);
  }

  String? _extractImageFileId(Map message) {
    final photo = message['photo'];
    if (photo is List && photo.isNotEmpty) {
      final largest = photo.last;
      if (largest is Map && largest['file_id'] is String) {
        return largest['file_id'] as String;
      }
    }
    final doc = message['document'];
    if (doc is Map && doc['file_id'] is String) {
      final mime = '${doc['mime_type'] ?? ''}'.toLowerCase();
      final fileName = '${doc['file_name'] ?? ''}'.toLowerCase();
      if (mime.startsWith('image/') ||
          fileName.endsWith('.png') ||
          fileName.endsWith('.jpg') ||
          fileName.endsWith('.jpeg') ||
          fileName.endsWith('.webp')) {
        return doc['file_id'] as String;
      }
    }
    return null;
  }

  Future<_TelegramReply> _handleTelegramQrImage(
    String fileId, {
    String? token,
  }) async {
    if (token == null || token.isEmpty) {
      return const _TelegramReply(
        '🚨 <b>SimPilot · 二维码解析失败</b>\n'
        '<blockquote>⚠️ 未配置 Telegram Bot Token，无法拉取图片文件。</blockquote>',
      );
    }
    unawaited(
      _sendTelegramText('📥 SimPilot · 已收到图片，正在离线识别 eSIM 二维码...')
          .catchError((Object _) {}),
    );
    try {
      final bytes = await _downloadTelegramFileBytes(token, fileId);
      final decoded = await decodeQrBytesWithZxing(bytes);
      if (decoded == null || decoded.trim().isEmpty) {
        return const _TelegramReply(
          '🔍 <b>SimPilot · 未识别到二维码</b>\n'
          '<blockquote>💡 请裁剪放大二维码区域后重发，或直接粘贴发送 <code>LPA:1\$...</code> 文本激活码。</blockquote>',
          keyboard: [
            [_TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary')],
          ],
        );
      }
      final clean = decoded.trim();
      final lpaMatch = RegExp(
        r'(LPA:1\$[^\s]+)',
        caseSensitive: false,
      ).firstMatch(clean);
      final ac = lpaMatch?.group(1) ?? (clean.toUpperCase().startsWith('LPA:') ? clean : null);
      if (ac == null) {
        final preview = RemoteGatewayService._redactSensitiveText(clean);
        final clipped = _shortAlias(preview, maxLen: 48);
        return _TelegramReply(
          '⚠️ <b>SimPilot · 无效的激活码</b>\n'
          '<blockquote>💡 二维码内容不是标准 eSIM 激活码（<code>${_escapeHtml(clipped)}</code>）。</blockquote>',
          keyboard: const [
            [_TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary')],
          ],
        );
      }
      unawaited(
        _sendTelegramText(
          '📥 SimPilot · 二维码识别成功（${RemoteGatewayService._maskActivationCode(ac)}），正在连接 SM-DP+ 写入芯片...',
        ).catchError((Object _) {}),
      );
      return await _runTelegramDownload(ac, isSpeedtest: ac == RemoteGatewayService.speedtestActivationCode);
    } catch (e) {
      final safeCode = RemoteGatewayService._errorCode(e);
      RemoteGatewayService._log.warning(
        'Telegram QR image error ($safeCode): ${RemoteGatewayService._redactSensitiveText(e.toString())}',
      );
      return _TelegramReply(
        '🚨 <b>SimPilot · 解析二维码失败</b>\n'
        '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code></blockquote>',
        keyboard: const [
          [_TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary')],
        ],
      );
    }
  }

  Future<Uint8List> _downloadTelegramFileBytes(String token, String fileId) async {
    final getFileUri = Uri.https('api.telegram.org', '/bot$token/getFile', {
      'file_id': fileId,
    });
    final req = await _telegramHttpClient.getUrl(getFileUri).timeout(const Duration(seconds: 10));
    req.followRedirects = false;
    final resp = await _closeRequestWithTimeout(req, const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      await resp
          .drain<void>()
          .timeout(const Duration(seconds: 5))
          .catchError((Object _) {});
      throw const RemoteGatewayException('telegram_get_file_failed');
    }
    final metaBuilder = BytesBuilder(copy: false);
    await for (final chunk in resp.timeout(const Duration(seconds: 15))) {
      if (metaBuilder.length + chunk.length > _maxTelegramGetFileBytes) {
        try {
          final socket = await resp.detachSocket();
          socket.destroy();
        } catch (_) {}
        throw const RemoteGatewayException('telegram_get_file_failed');
      }
      metaBuilder.add(chunk);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(metaBuilder.takeBytes()));
    } on FormatException {
      throw const RemoteGatewayException('telegram_get_file_failed');
    }
    if (decoded is! Map ||
        decoded['ok'] != true ||
        decoded['result'] is! Map) {
      throw const RemoteGatewayException('telegram_get_file_failed');
    }
    final filePath = (decoded['result'] as Map)['file_path'];
    if (filePath is! String ||
        filePath.isEmpty ||
        filePath.startsWith('/') ||
        filePath.contains('..') ||
        filePath.contains('\\') ||
        filePath.contains('\r') ||
        filePath.contains('\n')) {
      throw const RemoteGatewayException('telegram_file_path_missing');
    }
    final fileUri = Uri.https('api.telegram.org', '/file/bot$token/$filePath');
    final fileReq = await _telegramHttpClient.getUrl(fileUri).timeout(const Duration(seconds: 10));
    fileReq.followRedirects = false;
    final fileResp = await _closeRequestWithTimeout(fileReq, const Duration(seconds: 25));
    if (fileResp.statusCode < 200 || fileResp.statusCode >= 300) {
      await fileResp.drain<void>().timeout(const Duration(seconds: 10)).catchError((Object _) {});
      throw const RemoteGatewayException('telegram_file_download_failed');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in fileResp.timeout(const Duration(seconds: 30))) {
      if (builder.length + chunk.length > 10 * 1024 * 1024) {
        try {
          final socket = await fileResp.detachSocket();
          socket.destroy();
        } catch (_) {}
        throw const RemoteGatewayException('image_too_large');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<_TelegramReply> _executeTelegramCommand(
    String name,
    String argument,
  ) async {
    try {
      switch (name) {
        case 'start':
        case 'help':
        case 'menu':
          final st = await status();
          final cfWebAppUrl = await _resolveCfMiniAppUrl();
          return _TelegramReply(
            '💠 <b>SimPilot · 远控总控台</b>  <code>🟢 ONLINE</code>\n'
            '${_formatStatus(st)}\n'
            '<blockquote expandable>💡 <i>展开查看扫码写卡与指令速查</i>\n'
            '📷 <b>扫码写卡：</b>直发二维码图片或粘贴 <code>LPA:1\$...</code>\n'
            '⚡ <b>快捷切卡：</b><code>/use_temp 序号</code> (5分接码) · <code>/back</code> (回主卡)\n'
            '🛡️ <b>安全删卡：</b><code>/delete 序号</code> (二步确认防误删)</blockquote>',
            keyboard: _mainMenuKeyboard(cfWebAppUrl: cfWebAppUrl),
          );
        case 'list':
          return await _buildListReply();
        case 'status':
          final st = await status();
          final cfWebAppUrl = await _resolveCfMiniAppUrl();
          final gwBadge = st['gateway'] == 'running' ? '🟢 ONLINE' : '⚪ STOPPED';
          return _TelegramReply(
            '🛰️ <b>SimPilot · 基带态势</b>  <code>$gwBadge</code>\n'
            '${_formatStatus(st)}',
            keyboard: [
              _linkageSubTabRow('status'),
              [
                const _TelegramButton('📡 重搜基站', 'cmd:kick', style: 'primary'),
                const _TelegramButton('🏠 切回主卡', 'cmd:back'),
                if (cfWebAppUrl != null)
                  _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl, style: 'success')
                else
                  const _TelegramButton('🔄 刷新态势', 'cmd:status'),
              ],
              _primaryNavRow('linkage'),
            ],
          );
        case 'default':
          try {
            final result = await setDefaultProfile();
            return await _buildListReply(
              prefixHeader:
                  '⭐ 默认回滚主卡已设定为：【<b>${_escapeHtml('${result['defaultProfile']}')}</b>】（尾号 <code>${_escapeHtml('${result['iccidSuffix']}')}</code>）。',
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'exactly_one_profile_must_be_enabled') {
              return const _TelegramReply(
                '⚠️ <b>SimPilot · 无法设定默认主卡</b>\n'
                '<blockquote>💡 当前芯片暂无已激活的 eSIM，无法设为默认主卡。\n<i>请先在卡片矩阵中启用一张卡片，再将其设为主卡。</i></blockquote>',
                keyboard: [
                  [
                    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'use':
        case 'use_temp':
          final isTemp = name == 'use_temp';
          if (argument.isEmpty) {
            return await _buildListReply(
              prefixHeader: '💡 请从下方卡片矩阵点击要切换的 eSIM 卡位：',
            );
          }
          final slotIndex = int.tryParse(argument);
          String targetSelector = argument;
          if (slotIndex != null) {
            final rawProfiles = await _profiles.listProfiles();
            if (slotIndex < 1 || slotIndex > rawProfiles.length) {
              return _TelegramReply(
                '⚠️ 卡位序号 <code>#$slotIndex</code> 无效（当前共 ${rawProfiles.length} 张卡），请从卡片矩阵选择：',
                keyboard: const [
                  [_TelegramButton('💠 打开卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            targetSelector = rawProfiles[slotIndex - 1].iccid;
          }
          try {
            unawaited(
              _sendTelegramText(
                isTemp
                    ? '⚡ SimPilot · 已下发 5 分钟临时接码切卡指令（到期自动切回默认主卡）...'
                    : '📌 SimPilot · 已向 eUICC 芯片下发持久切卡指令...',
              ).catchError((Object _) {}),
            );
            final result = await switchProfile(
              targetSelector,
              duration: isTemp ? RemoteGatewayService.sessionDuration : null,
            );
            final safeTarget = _escapeHtml('${result['target'] ?? ''}');
            if (result['state'] == 'already_active') {
              return _TelegramReply(
                '🟢 【<b>$safeTarget</b>】当前已处于激活状态，无需重复切换。',
                keyboard: const [
                  [
                    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                    _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                  ],
                ],
              );
            }
            return _TelegramReply(
              isTemp
                  ? '⚡ <b>SimPilot · 临时接码切卡执行中</b>  <code>5 MIN</code>\n'
                        '<blockquote>🟢 <b>目标卡片：</b>正在临时切换至：【<b>$safeTarget</b>】\n'
                        '⏱️ <b>自动回滚：</b>5 分钟后将自动切回默认主卡\n'
                        '📡 <b>基带状态：</b><i>正在等待漫游搜网驻留，挂上基站后将自动推送通知</i></blockquote>'
                  : '📌 <b>SimPilot · 持久切卡执行中</b>  <code>PERSISTENT</code>\n'
                        '<blockquote>🟢 <b>目标卡片：</b>正在切换至：【<b>$safeTarget</b>】\n'
                        '📡 <b>基带状态：</b><i>正在等待漫游搜网驻留，挂上基站后将自动推送通知</i></blockquote>',
              keyboard: const [
                [
                  _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                  _TelegramButton('📡 重搜基站', 'cmd:kick'),
                ],
                [
                  _TelegramButton('🏠 立即切回主卡', 'cmd:back'),
                  _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                ],
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'waiting_for_baseband') {
              return const _TelegramReply(
                '📡 <b>SimPilot · 基带搜网握手中</b>\n'
                '<blockquote>🟡 上一次切卡仍在等待漫游驻网（通常需 15~60 秒），请稍候或强制切回主卡。</blockquote>',
                keyboard: [
                  [
                    _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                    _TelegramButton('🏠 强制切回主卡', 'cmd:back'),
                  ],
                ],
              );
            }
            if (e.code == 'no_active_profile_to_revert') {
              return _TelegramReply(
                '⚠️ <b>SimPilot · 缺少回滚主卡</b>\n'
                '<blockquote>💡 当前芯片暂无已激活的卡，且尚未绑定默认回滚主卡，无法在 5 分钟后自动回滚。\n<i>可点击下方按钮直接以「持久切卡」启用该卡：</i></blockquote>',
                keyboard: [
                  if (slotIndex != null)
                    [
                      _TelegramButton(
                        '📌 直接持久启用此卡 (#$slotIndex)',
                        'use:$slotIndex',
                        style: 'primary',
                      ),
                    ],
                  const [
                    _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            if (e.code == 'switch_in_progress') {
              return const _TelegramReply('🟡 当前已有切卡指令正在执行中，请稍候...');
            }
            if (e.code == 'default_profile_reader_mismatch') {
              return const _TelegramReply(
                '⚠️ <b>SimPilot · 跨卡槽主卡校验拦截</b>\n'
                '<blockquote>🚨 默认回滚主卡位于其他物理卡槽。\n<i>请先在当前卡槽设一张默认主卡，或切换回原物理卡槽后再操作。</i></blockquote>',
                keyboard: [
                  [
                    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                  ],
                ],
              );
            }
            if (e.code == 'profile_switch_cooldown') {
              final waitSec = max(1, await _remainingCooldownSeconds());
              final retrySelector = slotIndex != null ? '$slotIndex' : argument;
              final retryCallback = '${isTemp ? "use_temp" : "use"}:$retrySelector';
              final canUseRetryCallback =
                  utf8.encode(retryCallback).length <=
                  _TelegramReply.maxCallbackDataBytes;
              return _TelegramReply(
                '⏳ <b>SimPilot · 芯片硬件复位冷却中</b>\n'
                '<blockquote>🟡 eUICC 刚完成一次切卡复位，请等待约 $waitSec 秒后再试。</blockquote>',
                keyboard: [
                  [
                    if (canUseRetryCallback)
                      _TelegramButton(
                        '🔄 重试切换 (${_shortAlias(retrySelector, maxLen: 16)})',
                        retryCallback,
                        style: 'primary',
                      )
                    else
                      const _TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'rename':
          final parts = argument.trim().split(RegExp(r'\s+'));
          if (parts.length < 2) {
            return const _TelegramReply(
              '✏️ <b>SimPilot · 修改卡片备注名用法</b>\n'
              '<blockquote>💡 发送 <code>/rename &lt;序号或原名称&gt; &lt;新名称&gt;</code>\n'
              '<i>示例：</i><code>/rename 2 英国主力 +44</code></blockquote>',
              keyboard: [
                [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
              ],
            );
          }
          final selector = parts.first;
          final newName = argument.trim().substring(selector.length).trim();
          final renamed = await renameProfile(selector, newName);
          return await _buildListReply(
            prefixHeader:
                '✅ 卡片【${_escapeHtml('${renamed['oldAlias']}')}】已成功重命名为：【${_escapeHtml('${renamed['newAlias']}')}】',
          );
        case 'keepalive':
          if (argument.trim().isEmpty) {
            return await _buildKeepAliveReply();
          }
          final kaParts = argument.trim().split(RegExp(r'\s+'));
          if (kaParts.first.toLowerCase() == 'sms' && kaParts.length >= 2) {
            return await _handleTelegramKeepAliveSms(kaParts[1]);
          }
          if (kaParts.first.toLowerCase() == 'done' && kaParts.length >= 2) {
            return await _handleTelegramKeepAliveDone(
              kaParts[1],
              dateArg: kaParts.length >= 3 ? kaParts[2] : null,
            );
          }
          final kaSelector = kaParts.first;
          final kaArg = kaParts.length > 1 ? kaParts[1].toLowerCase() : '90';
          final days = (kaArg == 'off' || kaArg == '0' || kaArg == 'stop')
              ? 0
              : (int.tryParse(kaArg) ?? 90);
          final res = await setKeepAliveRule(kaSelector, intervalDays: days);
          final safeTarget = _escapeHtml('${res['target'] ?? ''}');
          final msg = days <= 0
              ? '⚪ 已关闭【<b>$safeTarget</b>】的定时保号规则。'
              : '🟢 已为【<b>$safeTarget</b>】设置每 ${res['intervalDays']} 天自动切卡驻网保号。';
          return await _buildKeepAliveReply(prefixHeader: msg);
        case 'vowifi':
          return await _handleTelegramVoWifiCommand('vowifi', argument);
        case 'vowifi_check':
          return await _handleTelegramVoWifiCommand('vowifi_check', '');
        case 'vowifi_logs':
          return await _handleTelegramVoWifiCommand('vowifi', 'logs');
        case 'vowifi_on':
          return await _handleTelegramVoWifiCommand('vowifi_on', argument);
        case 'vowifi_off':
          return await _handleTelegramVoWifiCommand('vowifi_off', argument);
        case 'vowifisms':
          return await _handleTelegramVoWifiSms(argument);
        case 'ussd':
        case 'vowifiussd':
          return await _handleTelegramVoWifiUssd(argument);
        case 'ledger':
          return await _buildTelegramLedgerReply();
        case 'vault':
          return await _buildVaultReply();
        case 'bindings':
          return await _buildBindingsReply();
        case 'sms':
        case 'sms_recent':
          return await _buildRecentSmsReply();
        case 'keepalive_now':
          if (argument.trim().isEmpty) {
            return await _buildKeepAliveReply();
          }
          unawaited(
            _sendTelegramText('⏱️ SimPilot · 正在启动立即保号：切至目标卡驻网 3 分钟后自动切回主卡...')
                .catchError((Object _) {}),
          );
          final Map<String, Object?> kaNow;
          try {
            kaNow = await runKeepAliveNow(argument.trim());
          } on RemoteGatewayException catch (e) {
            if (e.code == 'keepalive_restore_failed') {
              return const _TelegramReply(
                '⚠️ 目标卡已处于启用状态，但恢复原读卡器/芯片失败，请手动检查当前卡槽与芯片状态。',
                keyboard: [
                  [
                    _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                  ],
                ],
              );
            }
            rethrow;
          }
          final safeKaTarget = _escapeHtml('${kaNow['target'] ?? ''}');
          if (kaNow['state'] == 'already_active') {
            return _TelegramReply(
              '🟢 目标卡【<b>$safeKaTarget</b>】已处于激活状态，无需切换，已恢复原读卡器/芯片状态。',
              keyboard: const [
                [
                  _TelegramButton('🛰️ 基带态势', 'cmd:status', style: 'primary'),
                  _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                ],
              ],
            );
          }
          return _TelegramReply(
            '🛡️ <b>SimPilot · 保号驻网已启动</b>  <code>3 MIN DWELL</code>\n'
            '<blockquote>🟢 <b>目标卡片：</b>【<b>$safeKaTarget</b>】\n'
            '⏱️ <i>系统正在等待漫游基站注册，并将在 3 分钟后自动切回默认主卡。</i></blockquote>',
            keyboard: const [
              [
                _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                _TelegramButton('🏠 立即切回主卡', 'cmd:back'),
              ],
            ],
          );
        case 'keepalive_chip':
          if (argument.trim().isEmpty) {
            return await _buildKeepAliveReply();
          }
          try {
            final sel = await selectReader(argument.trim());
            return await _buildKeepAliveReply(
              prefixHeader:
                  '🔀 已切换通道至：【<b>${_escapeHtml('${sel['name']}')}</b>】 <code>${_escapeHtml('${sel['id']}')}</code>',
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'estk_chip_unavailable') {
              return const _TelegramReply(
                '⚠️ 当前卡片不支持切换到目标芯片（可能为单芯片卡或副芯片未响应），已保留原有通道。',
                keyboard: [
                  [
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'readers':
          return await _buildReadersReply();
        case 'reader':
          if (argument.trim().isEmpty) {
            return await _buildReadersReply();
          }
          try {
            final sel = await selectReader(argument.trim());
            return await _buildListReply(
              prefixHeader:
                  '🔀 已切换当前活动读卡器为：【${_escapeHtml('${sel['name']}')}】(<code>${_escapeHtml('${sel['id']}')}</code>)',
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'estk_chip_unavailable') {
              return const _TelegramReply(
                '⚠️ 当前卡片不支持切换到目标芯片（可能为单芯片卡或副芯片未响应），已保留原有通道。',
                keyboard: [
                  [
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
                    _TelegramButton('💠 返回卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'retry_sms':
          final count = await _retryFailedSms(automatic: false);
          return await _buildTunnelReply(
            prefixHeader: count > 0
                ? '🟢 已成功补发 <code>$count</code> 条之前未送达的短信。'
                : '⚪ 当前没有待补发的失败短信记录。',
          );
        case 'guard':
          return await _buildGuardReply();
        case 'guard_toggle':
          final guardSettings = AppSettings();
          await guardSettings.setDataGuardEnabled(!guardSettings.dataGuardEnabled);
          return await _buildGuardReply(
            header: guardSettings.dataGuardEnabled ? '🟢 流量卫士已启用' : '⚪ 流量卫士已关闭',
          );
        case 'guard_restore_toggle':
          final guardRestoreSettings = AppSettings();
          await guardRestoreSettings.setDataGuardRestoreOnRevert(
            !guardRestoreSettings.dataGuardRestoreOnRevert,
          );
          return await _buildGuardReply(
            header: guardRestoreSettings.dataGuardRestoreOnRevert
                ? '🟢 已开启切回主卡后自动还原数据状态'
                : '⚪ 已关闭切回主卡后自动还原数据状态',
          );
        case 'guard_now':
          final applied = await _applyGuardNow();
          return await _buildGuardReply(header: applied);
        case 'proxy':
          return await _buildProxyReply();
        case 'proxy_toggle':
          final proxySettings = AppSettings();
          await proxySettings.setProxyLinkageEnabled(
            !proxySettings.proxyLinkageEnabled,
          );
          return await _buildProxyReply(
            header: proxySettings.proxyLinkageEnabled
                ? '🟢 代理联动已启用'
                : '⚪ 代理联动已关闭',
          );
        case 'proxy_restore_toggle':
          final proxyRestoreSettings = AppSettings();
          await proxyRestoreSettings.setProxyAutoRestore(
            !proxyRestoreSettings.proxyAutoRestore,
          );
          return await _buildProxyReply(
            header: proxyRestoreSettings.proxyAutoRestore
                ? '🟢 已开启切回主卡后自动还原代理节点'
                : '⚪ 已关闭切回主卡后自动还原代理节点',
          );
        case 'proxy_group':
          if (argument.trim().isEmpty) {
            return await _buildProxyReply(
              header: '💡 用法：<code>/proxy_group &lt;策略组名&gt;</code>，例如 <code>/proxy_group PROXY</code>',
            );
          }
          await AppSettings().setProxyTargetGroup(argument.trim());
          return await _buildProxyReply(
            header: '🟢 目标策略组已设为：<code>${_escapeHtml(argument.trim())}</code>',
          );
        case 'proxy_node':
          return await _switchProxyNode(argument.trim());
        case 'location':
          return await _buildLocationReply(argument.trim());
        case 'location_stop':
          await stopMockLocation();
          return await _buildLocationReply(
            '',
            header: '⚪ 已停止虚拟定位，系统 GPS 已恢复真实位置。',
          );
        case 'location_link_toggle':
          final locSettings = AppSettings();
          await locSettings.setMockLocationLinkageEnabled(
            !locSettings.mockLocationLinkageEnabled,
          );
          return await _buildLocationReply(
            '',
            header: locSettings.mockLocationLinkageEnabled
                ? '🟢 已开启切卡自动注入虚拟定位'
                : '⚪ 已关闭切卡自动注入虚拟定位',
          );
        case 'location_restore_toggle':
          final locRestoreSettings = AppSettings();
          await locRestoreSettings.setMockLocationAutoRestore(
            !locRestoreSettings.mockLocationAutoRestore,
          );
          return await _buildLocationReply(
            '',
            header: locRestoreSettings.mockLocationAutoRestore
                ? '🟢 已开启切回主卡后自动恢复真实 GPS'
                : '⚪ 已关闭切回主卡后自动恢复真实 GPS',
          );
        case 'location_mode_toggle':
          final locModeSettings = AppSettings();
          final nextMode =
              locModeSettings.mockLocationMode == 'shizuku' ? 'system' : 'shizuku';
          await locModeSettings.setMockLocationMode(nextMode);
          return await _buildLocationReply(
            '',
            header:
                '⚙️ 虚拟定位注入通道已切换为：<code>${nextMode == 'shizuku' ? 'Shizuku' : '系统模拟'}</code>',
          );
        case 'tunnel':
          return await _buildTunnelReply();
        case 'announce':
          return await _executeTelegramAnnouncement(argument);
        case 'back':
          try {
            unawaited(
              _sendTelegramText('🏠 SimPilot · 正在切回默认主卡...')
                  .catchError((Object _) {}),
            );
            final result = await revertProfile();
            return _TelegramReply(
              '🏠 <b>SimPilot · 已切回默认主卡</b>  <code>REVERTED</code>\n'
              '<blockquote>🟢 <b>当前驻网卡片：</b>【<b>${_escapeHtml('${result['profile']}')}</b>】</blockquote>',
              keyboard: [
                const [
                  _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'primary'),
                  _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                ],
                _primaryNavRow('cards'),
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'default_profile_reader_mismatch') {
              return const _TelegramReply(
                '⚠️ 未在当前卡槽找到默认主卡，请检查是否已更换物理卡或先切换至原卡槽。',
                keyboard: [
                  [
                    _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            rethrow;
          }
        case 'kick':
          unawaited(_profiles.accelerateNetworkSearch().catchError((Object _) => false));
          return const _TelegramReply(
            '📡 <b>SimPilot · 基带重搜已下发</b>  <code>RF KICK</code>\n'
            '<blockquote>⚡ 已向基带下发快速重搜与射频复位指令，正在加速漫游网络握手...</blockquote>',
            keyboard: [
              [
                _TelegramButton('🛰️ 查看基带态势', 'cmd:status', style: 'primary'),
                _TelegramButton('🏠 切回主卡', 'cmd:back'),
              ],
            ],
          );
        case 'download':
          if (argument.isEmpty) {
            return _TelegramReply(
              '📥 <b>SimPilot · 远程下卡说明</b>  <code>SAFE WRITE</code>\n'
              '<blockquote>'
              '📷 <b>二维码直写：</b>直接在聊天框发送 eSIM 二维码图片，自动离线解码并写入芯片\n'
              '🔑 <b>激活码直写：</b>直接粘贴发送 <code>LPA:1\$smdp地址\$匹配码</code> 文本激活码\n'
              '🛡️ <b>安全策略：</b><i>面板已隐藏一键写测试卡按钮，防止误触消耗芯片 NVRAM</i>'
              '</blockquote>',
              keyboard: [
                const [
                  _TelegramButton('🗄️ 囤卡保险箱', 'cmd:vault', style: 'primary'),
                  _TelegramButton('💳 卡槽与芯片', 'cmd:readers'),
                ],
                const [
                  _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list'),
                ],
                _primaryNavRow('cards'),
              ],
            );
          }
          return await _runTelegramDownload(argument, isSpeedtest: argument == RemoteGatewayService.speedtestActivationCode);
        case 'download_test':
          return await _runTelegramDownload(RemoteGatewayService.speedtestActivationCode, isSpeedtest: true);
        case 'delete':
          if (argument.isEmpty) {
            return await _buildListReply(
              prefixHeader: '🛡️ 安全保护：面板已隐藏删卡按钮。如确需抹除卡片，请核对序号后手动发送 <code>/delete &lt;序号&gt;</code> 发起二步确认：',
            );
          }
          final slotIndex = int.tryParse(argument);
          String targetSelector = argument;
          if (slotIndex != null) {
            final rawProfiles = await _profiles.listProfiles();
            if (slotIndex < 1 || slotIndex > rawProfiles.length) {
              return _TelegramReply(
                '⚠️ 卡位序号 <code>#$slotIndex</code> 无效（当前共 ${rawProfiles.length} 个卡位）。',
                keyboard: const [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            targetSelector = rawProfiles[slotIndex - 1].iccid;
          }
          try {
            final result = await requestDeleteProfile(targetSelector);
            final token = '${result['token']}';
            final targetName = '${result['target']}';
            final rawIccid = '${result['iccid'] ?? ''}';
            final safeTargetName = _escapeHtml(targetName);
            final safeToken = _escapeHtml(token);
            final safeMaskedIccid = _escapeHtml(RemoteGatewayService._maskIccid(rawIccid));
            List<BoundServiceEntry> boundServices = const [];
            try {
              boundServices = await CardLedgerService().listBindingsForIccid(rawIccid);
            } catch (_) {}
            final boundWarning = boundServices.isEmpty
                ? ''
                : '\n🚨 <b>已绑服务告警：</b><b>${boundServices.map((b) => _escapeHtml(b.serviceName)).join(' / ')}</b> <i>(请确认已完成换绑！)</i>';
            return _TelegramReply(
              '🚨 <b>SimPilot · 高危操作确认：永久抹除 eSIM</b>  <code>DANGER</code>\n'
              '<blockquote>'
              '💳 <b>目标卡片：</b>【<b>$safeTargetName</b>】\n'
              '🔢 <b>ICCID：</b><code>$safeMaskedIccid</code>\n'
              '🔑 <b>二步确认码：</b><code>$safeToken</code> <i>(2 分钟内有效)</i>'
              '$boundWarning'
              '</blockquote>\n'
              '⚠️ <i>抹除后该 Profile 将从物理 eUICC 芯片永久擦除且不可恢复，请谨慎确认：</i>',
              keyboard: [
                [
                  _TelegramButton(
                    '🚨 确认永久删除 · ${_clipDisplay(targetName, maxUnits: 14)}',
                    'del_ok:$token',
                    style: 'danger',
                  ),
                ],
                const [
                  _TelegramButton('⬅️ 取消删除（保留卡片）', 'del_cancel', style: 'primary'),
                ],
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'cannot_delete_active_profile') {
              return const _TelegramReply(
                '⚠️ 无法删除当前正在激活驻网的卡片。请先切换至其他卡片或切回主卡后再执行。',
                keyboard: [
                  [
                    _TelegramButton('🏠 切回默认主卡', 'cmd:back', style: 'primary'),
                    _TelegramButton('💠 卡片矩阵', 'cmd:list'),
                  ],
                ],
              );
            }
            if (e.code == 'cannot_delete_default_profile') {
              return const _TelegramReply(
                '⚠️ 该卡片当前被设为默认回滚主卡，禁止直接删除。请先启用其他卡并设为主卡。',
                keyboard: [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            rethrow;
          }
        case 'delete_confirm':
          if (argument.isEmpty) {
            return const _TelegramReply(
              '💡 用法：发送 <code>/delete_confirm &lt;确认码&gt;</code>，或在二步确认面板点击红色确认按钮。',
            );
          }
          try {
            unawaited(
              _sendTelegramText('🗑️ SimPilot · 正在从 eUICC 芯片抹除卡片并同步释放通知...')
                  .catchError((Object _) {}),
            );
            final result = await confirmDeleteProfile(argument);
            final safeDeletedTarget = _escapeHtml('${result['target'] ?? ''}');
            final safeDeletedIccid = _escapeHtml(RemoteGatewayService._maskIccid('${result['iccid'] ?? ''}'));
            return _TelegramReply(
              '✅ <b>SimPilot · 卡片抹除完成</b>  <code>DELETED</code>\n'
              '<blockquote>🗑️ 卡片【<b>$safeDeletedTarget</b>】(ICCID: <code>$safeDeletedIccid</code>) 已成功从物理 eUICC 芯片中彻底删除。</blockquote>',
              keyboard: const [
                [
                  _TelegramButton('💠 返回最新卡片矩阵', 'cmd:list', style: 'primary'),
                ],
              ],
            );
          } on RemoteGatewayException catch (e) {
            if (e.code == 'delete_token_expired') {
              return const _TelegramReply(
                '⏳ 确认码已过期（有效期 2 分钟），删卡操作已自动取消。',
                keyboard: [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            if (e.code == 'invalid_delete_token') {
              return const _TelegramReply(
                '⚠️ 确认码校验不通过，删卡操作未执行。',
                keyboard: [
                  [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
                ],
              );
            }
            rethrow;
          }
        case 'delete_cancel':
          _pendingDeletion = null;
          return const _TelegramReply(
            '🟢 已安全取消删卡操作，卡片完整保留。',
            keyboard: [
              [_TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary')],
            ],
          );
        case 'omapi_unlock_ask':
          return _TelegramReply(
            '🔓 <b>SimPilot · 重置 OMAPI 安全保护锁？</b>  <code>CONFIRM</code>\n'
            '<blockquote>⚠️ 若由覆盖安装更新或系统后台强杀触发，确认后将立即清除安全标记并重连内置卡槽，无需重启手机。\n\n'
            '💡 <i>若刚才在切卡/写卡途中确实发生底层硬件死锁，解锁后仍无法读取时请重启手机。</i></blockquote>',
            keyboard: [
              const [
                _TelegramButton('🚨 确认解锁', 'cmd:omapi_unlock_ok', style: 'danger'),
                _TelegramButton('⬅️ 取消返回', 'cmd:menu', style: 'primary'),
              ],
              _primaryNavRow('cards'),
            ],
          );
        case 'omapi_unlock_ok':
          final unlocked = await CompositeAdapter().resetOmapiSafetyGuard();
          if (!unlocked) {
            return _TelegramReply(
              '⚠️ <b>SimPilot · OMAPI 安全锁重置未成功</b>  <code>FAILED</code>\n'
              '<blockquote>💡 系统底层通道暂未释放，请重启手机以彻底恢复内置卡槽服务。</blockquote>',
              keyboard: [
                const [
                  _TelegramButton('💳 卡槽芯片', 'cmd:readers', style: 'primary'),
                  _TelegramButton('🛰️ 基带态势', 'cmd:status'),
                ],
                _primaryNavRow('cards'),
              ],
            );
          }
          if (_session != null &&
              _session!.deadlineEpochMillis > 0 &&
              !DateTime.fromMillisecondsSinceEpoch(
                _session!.deadlineEpochMillis,
              ).isAfter(_clock())) {
            _checkOverdueSessionIfNeeded();
          }
          return await _buildListReply(
            prefixHeader: '🟢 <b>已重置 OMAPI 安全保护锁并重连内置卡槽</b>',
          );
      }
    } catch (error) {
      final safeCode = RemoteGatewayService._errorCode(error);
      RemoteGatewayService._log.warning(
        'Telegram command error ($safeCode): ${RemoteGatewayService._redactSensitiveText(error.toString())}',
      );
      return _buildTelegramErrorReply(safeCode);
    }
    return _TelegramReply(
      '💡 未识别的指令，请通过下方工作台操作：',
      keyboard: _mainMenuKeyboard(),
    );
  }

  _TelegramReply _buildTelegramErrorReply(String safeCode) {
    if (safeCode == 'reader_busy') {
      return _TelegramReply(
        '📶 <b>SimPilot · 读卡通道占用中</b>  <code>BUSY</code>\n'
        '<blockquote>💡 当前读卡器正被 <b>VoWiFi 通话鉴权</b> 或 <b>手机前台卡务</b> 独占，本次指令已安全拦截以防通道冲突。\n'
        '<i>若已开启 Wi-Fi Calling，可先断开连接后再执行写卡/改名/删卡（卡片切换可在矩阵内自动衔接）：</i></blockquote>',
        keyboard: [
          const [
            _TelegramButton('🛑 断开连接', 'cmd:vowifi_off', style: 'danger'),
            _TelegramButton('📶 VoWiFi', 'cmd:vowifi', style: 'primary'),
            _TelegramButton('💠 卡片矩阵', 'cmd:list'),
          ],
          _primaryNavRow('cards'),
        ],
      );
    }
    if (safeCode == 'omapi_session_corrupted') {
      return _TelegramReply(
        '🔒 <b>SimPilot · OMAPI 安全保护锁激活</b>  <code>LOCKED</code>\n'
        '<blockquote>⚠️ 错误代码：<code>omapi_session_corrupted</code>\n'
        '💡 检测到上次硬件会话异常中断或应用更新强杀，安全锁已拦截底层访问以防系统卡死。\n'
        '<i>若非物理卡槽硬件故障，可点击下方按钮解锁重连（或重启手机恢复）：</i></blockquote>',
        keyboard: [
          const [
            _TelegramButton('🔓 解锁保护', 'cmd:omapi_unlock_ask', style: 'primary'),
            _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
            _TelegramButton('🛰️ 基带态势', 'cmd:status'),
          ],
          _primaryNavRow('cards'),
        ],
      );
    }
    if (safeCode == 'reader_unavailable' || safeCode == 'channel_open_failed') {
      return _TelegramReply(
        '⏳ <b>SimPilot · 读卡通道复位或暂未就绪</b>  <code>RESETTING</code>\n'
        '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code>\n'
        '💡 eUICC 芯片可能正在执行切卡电源复位（约 10~25 秒），或外置/Shizuku 读卡通道暂未连接。\n'
        '<i>请稍候数秒点击重试，或检查当前选中的物理卡槽：</i></blockquote>',
        keyboard: [
          const [
            _TelegramButton('🔄 重试矩阵', 'cmd:list', style: 'primary'),
            _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
            _TelegramButton('🛰️ 基带态势', 'cmd:status'),
          ],
          _primaryNavRow('cards'),
        ],
      );
    }
    if (safeCode == 'omapi_permission_denied' ||
        safeCode == 'euicc_not_supported') {
      return _TelegramReply(
        '💳 <b>SimPilot · 当前卡槽无 eUICC 权限</b>  <code>SLOT</code>\n'
        '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code>\n'
        '💡 当前选中的卡槽为普通实体 SIM 卡（无 ARA-M 证书或 ISD-R 应用）。\n'
        '<i>请切换至插有 eUICC 芯片的卡槽（如 SIM 2）或启用 Shizuku 通道：</i></blockquote>',
        keyboard: [
          const [
            _TelegramButton('💳 切换卡槽', 'cmd:readers', style: 'primary'),
            _TelegramButton('🛰️ 基带态势', 'cmd:status'),
          ],
          _primaryNavRow('cards'),
        ],
      );
    }
    return _TelegramReply(
      '🚨 <b>SimPilot · 指令异常</b>  <code>ERROR</code>\n'
      '<blockquote>⚠️ 错误代码：<code>${_escapeHtml(safeCode)}</code></blockquote>',
      keyboard: _mainMenuKeyboard(),
    );
  }

  Future<_TelegramReply> _runTelegramDownload(
    String activationCode, {
    required bool isSpeedtest,
  }) async {
    try {
      unawaited(
        _sendTelegramText(
          isSpeedtest
              ? '📥 SimPilot · 正在连接 Truphone SM-DP+ 下载并写入 Speedtest 公开测试 eSIM（约 15~45 秒）...'
              : '📥 SimPilot · 已收到远程下卡指令，正在连接 SM-DP+ 下载并写入 eUICC 芯片（约 15~45 秒）...',
        ).catchError((Object _) {}),
      );
      final result = await downloadProfile(activationCode);
      final installedIccid = '${result['iccid'] ?? ''}';
      int? newSlot;
      try {
        final all = await _profiles.listProfiles();
        for (var i = 0; i < all.length; i++) {
          if (all[i].iccid == installedIccid) {
            newSlot = i + 1;
            break;
          }
        }
      } catch (_) {}
      final title = isSpeedtest
          ? '✅ <b>SimPilot · Speedtest 公开测试 eSIM 下载并安装成功</b>'
          : '✅ <b>SimPilot · eSIM Profile 下载并安装成功</b>';
      final slotLine = newSlot != null ? '\n💳 <b>卡位序号：</b><code>#$newSlot</code>' : '';
      final safeMasked = _escapeHtml(RemoteGatewayService._maskIccid(installedIccid));
      return _TelegramReply(
        '$title\n<blockquote>🔢 <b>ICCID：</b><code>$safeMasked</code>$slotLine</blockquote>',
        keyboard: [
          if (newSlot != null)
            [
              _TelegramButton(
                '⚡ 临时启用 #$newSlot',
                'use_temp:$newSlot',
                style: 'primary',
              ),
              _TelegramButton('📌 持久启用 #$newSlot', 'use:$newSlot'),
            ],
          const [
            _TelegramButton('💠 查看最新卡片矩阵', 'cmd:list'),
          ],
        ],
      );
    } catch (e) {
      final safeCode = RemoteGatewayService._errorCode(e);
      RemoteGatewayService._log.warning(
        'Telegram download error ($safeCode): ${RemoteGatewayService._redactSensitiveText(e.toString())}',
      );
      if (safeCode == 'reader_busy') {
        return _buildTelegramErrorReply(safeCode);
      }
      return _TelegramReply(
        '🚨 <b>SimPilot · ${isSpeedtest ? "Speedtest 测试卡" : "eSIM"}下载失败：${_escapeHtml(safeCode)}</b>',
        keyboard: const [
          [
            _TelegramButton('💠 返回卡片矩阵', 'cmd:list', style: 'primary'),
          ],
        ],
      );
    }
  }

  String _formatStatus(Map<String, Object?> value) {
    final session = value['session'];
    final network = value['network'];
    final card = value['card'];
    final device = value['device'];
    final blocks = <String>[];

    // Bento Card 1: Core Gateway, Chip & Host Device Health
    final coreLines = <String>[];
    coreLines.add(
      '📡 <b>网关引擎：</b><code>${value['gateway'] == 'running' ? '🟢 运行中' : '⚪ 已停止'}</code>',
    );
    if (value['selectedReader'] != null) {
      final chip = value['selectedChip'];
      final chipSuffix = chip is String && chip.isNotEmpty ? ' · $chip' : '';
      coreLines.add(
        '💳 <b>当前通道：</b><code>${_escapeHtml('${value['selectedReader']}$chipSuffix')}</code>',
      );
    }
    if (value['defaultProfile'] != null) {
      final defName = '${value['defaultProfile']}';
      final defFlag = _flagForProfile(defName, '');
      coreLines.add(
        '🏠 <b>默认主卡：</b>$defFlag <b>${_escapeHtml(_clipDisplay(defName, maxUnits: 20))}</b>',
      );
    }
    if (session is Map) {
      final targetName = '${session['target'] ?? ''}';
      final targetFlag = _flagForProfile(targetName, '');
      final rem = session['remainingSeconds'];
      final modeStr = rem is int && rem > 0 ? '余 ${rem}s 自动回主卡' : '长驻生效中';
      final stateBadge = session['state'] == 'waiting_for_service'
          ? '<code>🟡 搜网握手中 · $modeStr</code>'
          : '<code>🟢 已就绪 · $modeStr</code>';
      coreLines.add(
        '⚡ <b>当前会话：</b>$targetFlag <b>${_escapeHtml(_clipDisplay(targetName, maxUnits: 16))}</b>\n'
        '  ↳ $stateBadge',
      );
    }
    if (card is Map) {
      final freeBytes = card['freeNonVolatileMemoryBytes'];
      if (freeBytes is int) {
        final kb = (freeBytes / 1024.0).toStringAsFixed(1);
        final bar = _formatNvramUnicodeBar(freeBytes);
        final pct = ((freeBytes / max(512 * 1024, freeBytes)) * 100)
            .round()
            .clamp(1, 100);
        final memIcon = freeBytes < 90 * 1024 ? '⚠️' : '💾';
        coreLines.add(
          '$memIcon <b>芯片闪存：</b><code>$bar $pct%</code> <b>$kb KB</b>',
        );
      }
    }
    if (device is Map && device['batteryPercent'] != null) {
      final pctRaw = device['batteryPercent'];
      final pctInt = pctRaw is num ? pctRaw.toInt() : (int.tryParse('$pctRaw') ?? 0);
      final batBar = _formatPercentUnicodeBar(pctInt);
      final charging = device['charging'] == true;
      final source = _escapeHtml('${device['powerSource'] ?? (charging ? '充电中' : '电池')}');
      final temp = device['temperatureCelsius'];
      final net = device['networkType'];
      final tempStr = temp is num ? ' · <code>${temp.toStringAsFixed(1)}°C</code>' : '';
      final netStr = net is String && net.isNotEmpty ? ' · <code>${_escapeHtml(net)}</code>' : '';
      final batIcon = charging ? '🔌' : (pctInt <= 20 ? '🪫' : '🔋');
      coreLines.add('$batIcon <b>宿主电量：</b><code>$batBar</code> <b>$pctInt%</b>$tempStr');
      coreLines.add(
        '🌐 <b>供电网络：</b><code>${charging ? "充电 · $source" : "电池供电"}</code>$netStr',
      );
    }
    blocks.add('<blockquote>${coreLines.join('\n')}</blockquote>');

    // Bento Card 2: SIM Baseband & Radio Signal Meter
    if (network is Map) {
      final reg = '${network['registration'] ?? ''}';
      final lowerReg = reg.toLowerCase();
      final regHuman = lowerReg.contains('inservice')
          ? '已注册在网'
          : (lowerReg.contains('emergency')
              ? '仅限紧急呼叫'
              : (lowerReg.contains('poweroff') ? '射频已关闭' : reg));
      final roamBadge = network['roaming'] == true ? ' · 漫游中' : '';
      final regOrb = lowerReg.contains('inservice') ? '🟢' : '🟡';
      final netLines = <String>[
        '📡 <b>SIM ${_escapeHtml('${network['slot']}')} 基带驻网</b>  <code>$regOrb ${_escapeHtml(regHuman)}$roamBadge</code>',
        if (network['carrier'] != null)
          '📶 <b>驻留网络：</b><b>${_escapeHtml('${network['carrier']}')}</b>',
        if (network['signalDbm'] is int)
          '📊 <b>信号强度：</b>${_formatSignalBadge(network['signalDbm'] as int)}'
        else if (network['signalDbm'] != null)
          '📊 <b>信号强度：</b><code>${network['signalDbm']} dBm</code>',
      ];
      blocks.add('<blockquote>${netLines.join('\n')}</blockquote>');
    } else {
      blocks.add('<blockquote>📡 <b>基带网络：</b><code>🟡 暂无活动订阅或正在搜网</code></blockquote>');
    }

    // Bento Card 3: 3D Environment Linkage Matrix
    final linkageLines = <String>['🛰️ <b>三维环境协同链路</b>'];
    if (value['proxy'] is Map) {
      final proxy = value['proxy'] as Map;
      if (proxy['enabled'] == true) {
        final node = proxy['currentNode'] ?? proxy['lastLinkedNode'];
        final nodeStr = node != null && node.toString().isNotEmpty
            ? '${_flagForProxyNode('$node')} <b>${_escapeHtml(_clipDisplay('$node', maxUnits: 18))}</b>'
            : '<code>已就绪</code>';
        final grpRaw = '${proxy['targetGroup'] ?? ''}'.trim();
        final grpBadge = grpRaw.isNotEmpty
            ? '  <code>${_escapeHtml(_clipDisplay(grpRaw, maxUnits: 10))}</code>'
            : '';
        linkageLines.add('🌐 <b>代理联动：</b>🟢 $nodeStr$grpBadge');
      } else {
        linkageLines.add('🌐 <b>代理联动：</b><code>⚪ 未启用</code>');
      }
    }
    if (value['location'] is Map) {
      final location = value['location'] as Map;
      if (location['injecting'] == true) {
        final lat = location['latitude'];
        final lng = location['longitude'];
        final label = location['label'];
        final where = label is String && label.isNotEmpty
            ? '<b>${_escapeHtml(_clipDisplay(label, maxUnits: 18))}</b>'
            : '';
        final coords = lat is num && lng is num
            ? '<code>${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}</code>'
            : '';
        if (where.isNotEmpty && coords.isNotEmpty) {
          linkageLines.add('📍 <b>虚拟定位：</b>🟢 正在注入 $where');
          linkageLines.add('  🧭 <b>定位坐标：</b>$coords');
        } else {
          final tail = where.isNotEmpty ? ' $where' : (coords.isNotEmpty ? ' $coords' : '');
          linkageLines.add('📍 <b>虚拟定位：</b>🟢 正在注入$tail');
        }
      } else {
        linkageLines.add('📍 <b>虚拟定位：</b><code>⚪ 未注入</code>');
      }
    }
    if (value['dataGuard'] is Map) {
      final guard = value['dataGuard'] as Map;
      if (guard['enabled'] == true) {
        final enforced = guard['enforced'] == true;
        linkageLines.add(
          '🛡️ <b>流量卫士：</b>${enforced ? '<code>🟢 移动数据已锁定关闭</code>' : '<code>🟡 待切卡自动触发</code>'}',
        );
      } else {
        linkageLines.add('🛡️ <b>流量卫士：</b><code>⚪ 未启用</code>');
      }
    }
    if (linkageLines.length > 1) {
      blocks.add('<blockquote>${linkageLines.join('\n')}</blockquote>');
    }

    // Collapsible Bento Card 4: Hardware EID & Broadcast Subscribers
    final eid = card is Map ? card['eid'] : null;
    final registeredChats = value['registeredChats'];
    if ((eid is String && eid.isNotEmpty) ||
        (registeredChats is int && registeredChats > 0)) {
      final metaLines = <String>[
        '🆔 <b>芯片 EID 与公告订阅</b>',
        if (eid is String && eid.isNotEmpty)
          '<code>${_escapeHtml(eid)}</code>',
        if (registeredChats is int && registeredChats > 0)
          '📢 <b>公告订阅：</b><code>$registeredChats 个已登记会话</code>',
      ];
      blocks.add('<blockquote expandable>${metaLines.join('\n')}</blockquote>');
    }

    return blocks.join('\n');
  }

  Future<void> _sendTelegramText(String text) =>
      _sendTelegramReply(_TelegramReply(_escapeHtml(text)));

  Future<bool> _sendTelegramTextTo(
    String token,
    String chatId,
    String text,
  ) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/sendMessage');
    final request = await _telegramSendHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode({'chat_id': chatId, 'text': text}));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxTelegramReplyResponseBytes,
      timeout: const Duration(seconds: 10),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) return false;
    final decoded = jsonDecode(body);
    return decoded is Map && decoded['ok'] == true;
  }

  /// Announces a message to every chat the bot knows about.
  ///
  /// The owner chat is left out of the broadcast because the caller delivers
  /// the announcement there itself.
  Future<int> _broadcastTelegramText(
    String text, {
    String? excludeChatId,
  }) async {
    final token = _configuration?.telegramToken;
    if (token == null || token.isEmpty) return 0;
    final targets = await TelegramRegistry.instance.announcementTargets(
      excludeChatId: excludeChatId,
    );
    var delivered = 0;
    for (final chatId in targets) {
      try {
        if (await _sendTelegramTextTo(token, chatId, text)) delivered++;
      } catch (e) {
        RemoteGatewayService._log.warning(
          'Broadcast to chat $chatId failed: ${RemoteGatewayService._redactSensitiveText('$e')}',
        );
      }
    }
    return delivered;
  }

  /// Sends a notice to the owner chat and to every other registered chat.
  Future<void> _announceToEveryone(String notice) async {
    final owner = _configuration?.telegramChatId;
    final delivered = await _broadcastTelegramText(notice, excludeChatId: owner);
    await _sendTelegramReply(_TelegramReply(_escapeHtml(notice)));
    RemoteGatewayService._log.info('Announcement delivered to $delivered registered chats');
  }

  /// Runs the `/announce` command.
  ///
  /// Without an argument the newest release from the update feed is
  /// announced, so one command tells every registered chat about a new
  /// version.
  Future<_TelegramReply> _executeTelegramAnnouncement(String argument) async {
    final text = argument.trim();
    String notice;
    if (text.isEmpty) {
      final update = await UpdateNotifier.check(manual: true);
      if (update == null) {
        return const _TelegramReply(
          '💡 更新源里暂无更高版本，暂时无法自动生成升级公告。\n'
          '也可直接发送：<code>/announce &lt;公告内容&gt;</code>',
        );
      }
      notice = _formatReleaseNotice(update);
    } else {
      notice = text;
    }
    final owner = _configuration?.telegramChatId;
    final delivered = await _broadcastTelegramText(notice, excludeChatId: owner);
    return _TelegramReply(
      '📢 <b>SimPilot · 广播公告已投递</b>\n'
      '<blockquote>${_escapeHtml(notice)}</blockquote>\n'
      '✅ 已同步推送给另外 <code>$delivered</code> 个已登记会话。',
    );
  }

  Future<Map<String, Object?>> _executeLocalBotCommand({
    String? text,
    String? callbackData,
  }) async {
    const localChatId = _localConsoleChatId;
    final Map<String, Object?> syntheticUpdate;
    if (callbackData != null && callbackData.trim().isNotEmpty) {
      syntheticUpdate = {
        'update_id': DateTime.now().millisecondsSinceEpoch,
        'callback_query': {
          'id': 'local_cb',
          'from': {'id': localChatId, 'is_bot': false, 'first_name': 'Windows Hub'},
          'message': {
            'message_id': 1,
            'chat': {'id': localChatId, 'type': 'private'},
          },
          'data': callbackData.trim(),
        },
      };
    } else {
      final cmdText = (text == null || text.trim().isEmpty) ? '/help' : text.trim();
      syntheticUpdate = {
        'update_id': DateTime.now().millisecondsSinceEpoch,
        'message': {
          'message_id': 1,
          'from': {'id': localChatId, 'is_bot': false, 'first_name': 'Windows Hub'},
          'chat': {'id': localChatId, 'type': 'private'},
          'text': cmdText,
        },
      };
    }
    final reply = await _dispatchTelegramUpdate(syntheticUpdate, localChatId);
    if (_session != null &&
        _session!.state == 'waiting_for_service' &&
        _networkStatus != null) {
      _onNetworkStatus(_networkStatus!);
    }
    if (reply == null) {
      return {'text': '已执行', 'keyboard': const <Object?>[]};
    }
    return reply.toPayload(localChatId);
  }

  Future<void> _postWebhookEventPayload(
    Map<String, Object?> eventPayload, {
    bool allowPendingCommands = true,
  }) async {
    final config = _configuration;
    final endpoint = config?.webhookEndpoint?.trim();
    final whToken = config?.webhookToken?.trim();
    if (endpoint == null ||
        endpoint.isEmpty ||
        whToken == null ||
        whToken.isEmpty ||
        !SmsRelayService.isSecureEndpoint(endpoint) ||
        !RemoteGatewayService._webhookTokenPattern.hasMatch(whToken)) {
      return;
    }
    final uri = Uri.tryParse(endpoint);
    if (uri == null) return;
    final addresses = await _listReachableGatewayAddresses();
    final fullPayload = <String, Object?>{
      ...eventPayload,
      'gatewayPort': RemoteGatewayService.port,
      if (_serverAddress != null) 'gatewayAddress': _serverAddress,
      'gatewayAddresses': addresses,
      'receivedAtEpochMillis': DateTime.now().millisecondsSinceEpoch,
    };
    final request = await _telegramHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 6));
    request.followRedirects = false;
    request.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.authorizationHeader, 'Bearer $whToken');
    request.write(jsonEncode(fullPayload));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 6));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxWebhookResponseBytes,
      timeout: const Duration(seconds: 6),
    );
    if (allowPendingCommands &&
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        body.isNotEmpty) {
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['pendingCommands'] is List) {
          final cmds = (decoded['pendingCommands'] as List)
              .whereType<Map>()
              .toList(growable: false);
          if (cmds.isNotEmpty) {
            _activateWebhookCommandBoost();
          }
          for (final item in cmds.take(_maxPendingWebhookCommandsPerBatch)) {
            final cmdId = item['id']?.toString();
            final rawText = item['text'];
            final rawCbData = item['callbackData'];
            final cmdText = rawText is String ? rawText : null;
            final cbData = rawCbData is String ? rawCbData : null;
            final replyPayload = await _executeLocalBotCommand(
              text: cmdText,
              callbackData: cbData,
            );
            unawaited(
              _postWebhookEventPayload(
                {
                  'event': 'gateway.command_result',
                  'commandId': ?cmdId,
                  'text': replyPayload['text'],
                  if (replyPayload['reply_markup'] != null)
                    'reply_markup': replyPayload['reply_markup'],
                },
                allowPendingCommands: false,
              ).catchError((Object _) {}),
            );
          }
        }
      } catch (_) {}
    }
  }

  void _activateWebhookCommandBoost() {
    if (!_running) return;
    _webhookBoostUntil = DateTime.now().add(const Duration(minutes: 2));
    _webhookBoostTimer ??= Timer.periodic(const Duration(seconds: 10), (timer) {
      final until = _webhookBoostUntil;
      if (!_running || until == null || !DateTime.now().isBefore(until)) {
        timer.cancel();
        _webhookBoostTimer = null;
        _webhookBoostUntil = null;
        return;
      }
      unawaited(_sendWebhookHeartbeat().catchError((Object _) {}));
    });
  }

  Future<void> _sendWebhookHeartbeat() async {
    final config = _configuration;
    if (config?.webhookEndpoint == null || config?.webhookToken == null) return;
    _lastWebhookHeartbeatAt = DateTime.now();
    await _postWebhookEventPayload({
      'event': 'gateway.heartbeat',
      'gateway': _running ? 'running' : 'stopped',
      'selectedReader': _profiles.selectedReaderId,
      'session': _session?.toJson(),
    });
  }

  void _dispatchNotificationWebhook(_TelegramReply reply) {
    final config = _configuration;
    if (config?.webhookEndpoint == null || config?.webhookToken == null) return;
    final rawPayload = reply.toPayload('webhook');
    final safeText = RemoteGatewayService._redactSensitiveText('${rawPayload['text'] ?? ''}');
    unawaited(
      _postWebhookEventPayload({
        'event': 'gateway.notification',
        'text': safeText,
        if (rawPayload['reply_markup'] != null)
          'reply_markup': rawPayload['reply_markup'],
      }).catchError((Object _) {}),
    );
  }

  Future<void> _sendTelegramReplyWithRetry(
    _TelegramReply reply, {
    List<Duration>? retryDelays,
    Future<void> Function(_TelegramReply reply)? sendTelegramOverride,
    void Function(_TelegramReply reply)? dispatchWebhookOverride,
  }) async {
    // Dispatch Webhook notification once before entering the Telegram retry
    // loop so Telegram timeouts/retries never deliver duplicate Webhook events.
    (dispatchWebhookOverride ?? _dispatchNotificationWebhook)(reply);
    final delays =
        retryDelays ??
        const <Duration>[
          Duration(seconds: 2),
          Duration(seconds: 5),
        ];
    final sendTelegram = sendTelegramOverride ?? _sendTelegramOnly;
    for (var attempt = 0; attempt <= delays.length; attempt++) {
      try {
        await sendTelegram(reply);
        return;
      } catch (sendError) {
        final isPermanentRejection =
            sendError is RemoteGatewayException &&
            sendError.code == 'telegram_send_rejected';
        if (!isPermanentRejection && attempt < delays.length && _running) {
          RemoteGatewayService._log.warning(
            'Failed to send telegram reply (attempt ${attempt + 1}), '
            'retrying in ${delays[attempt].inSeconds}s: ${RemoteGatewayService._errorCode(sendError)}',
          );
          await Future<void>.delayed(delays[attempt]);
        } else {
          RemoteGatewayService._log.warning(
            'Telegram reply failed${isPermanentRejection ? " (permanent rejection)" : " after retries"}: ${RemoteGatewayService._errorCode(sendError)}',
          );
          return;
        }
      }
    }
  }

  @visibleForTesting
  Future<void> sendTelegramReplyWithRetryForTesting(
    String text, {
    List<Duration>? retryDelays,
    Future<void> Function()? sendTelegram,
    void Function()? dispatchWebhook,
  }) => _sendTelegramReplyWithRetry(
    _TelegramReply(text),
    retryDelays: retryDelays,
    sendTelegramOverride: sendTelegram == null ? null : (_) => sendTelegram(),
    dispatchWebhookOverride:
        dispatchWebhook == null ? null : (_) => dispatchWebhook(),
  );

  Future<void> _sendTelegramReply(_TelegramReply reply) async {
    _dispatchNotificationWebhook(reply);
    await _sendTelegramOnly(reply);
  }

  Future<void> _sendTelegramOnly(_TelegramReply reply) async {
    final config = _configuration;
    final token = config?.telegramToken;
    final chatId = config?.telegramChatId;
    if (token == null || chatId == null) return;
    try {
      if (reply.editMessageId != null) {
        final editOutcome = await _tryEditTelegramMessage(token, chatId, reply);
        if (editOutcome) return;
      }
      await _postTelegramMethod(token, 'sendMessage', reply.toPayload(chatId));
    } catch (error) {
      if (error is SocketException ||
          error is TimeoutException ||
          error is HandshakeException ||
          error is HttpException) {
        _telegramSendHttpClient.close(force: true);
        _telegramSendHttpClient =
            RemoteGatewayService._createTelegramHttpClient();
      }
      rethrow;
    }
  }

  Future<bool> _tryEditTelegramMessage(
    String token,
    String chatId,
    _TelegramReply reply, {
    Map<String, Object?>? overridePayload,
    bool allowStyleFallback = true,
  }) async {
    final payload = overridePayload ?? reply.toPayload(chatId, forEdit: true);
    final uri = Uri.https('api.telegram.org', '/bot$token/editMessageText');
    final request = await _telegramSendHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(payload));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxTelegramReplyResponseBytes,
      timeout: const Duration(seconds: 10),
    );
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {}
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        decoded is Map &&
        decoded['ok'] == true) {
      return true;
    }
    final description = (decoded is Map ? '${decoded['description'] ?? ''}' : '').toLowerCase();
    if (description.contains('message is not modified')) {
      return true;
    }
    if (allowStyleFallback &&
        response.statusCode == 400 &&
        (description.contains('style') ||
            description.contains('button') ||
            description.contains('reply_markup'))) {
      final stripped = RemoteGatewayService.stripTelegramButtonStyles(payload);
      if (stripped != null) {
        return _tryEditTelegramMessage(
          token,
          chatId,
          reply,
          overridePayload: stripped,
          allowStyleFallback: false,
        );
      }
    }
    // Fall back to sendMessage if the original message cannot be edited.
    return false;
  }

  Future<void> _postTelegramMethod(
    String token,
    String method,
    Map<String, Object?> payload, {
    bool allowStyleFallback = true,
  }) async {
    final uri = Uri.https('api.telegram.org', '/bot$token/$method');
    final request = await _telegramSendHttpClient
        .postUrl(uri)
        .timeout(const Duration(seconds: 10));
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(payload));
    final response = await _closeRequestWithTimeout(request, const Duration(seconds: 10));
    final body = await _readBoundedHttpResponseUtf8(
      response,
      maxBytes: _maxTelegramReplyResponseBytes,
      timeout: const Duration(seconds: 10),
    );
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {}
    final description = decoded is Map ? decoded['description']?.toString() : null;
    if (allowStyleFallback && response.statusCode == 400) {
      final stripped = RemoteGatewayService.stripTelegramButtonStyles(payload);
      if (stripped != null) {
        await _postTelegramMethod(
          token,
          method,
          stripped,
          allowStyleFallback: false,
        );
        return;
      }
    }
    final rawDiag = RemoteGatewayService._redactSensitiveText(description ?? body);
    final safeDiag = rawDiag.length <= 200 ? rawDiag : '${rawDiag.substring(0, 200)}…';
    if (response.statusCode < 200 || response.statusCode >= 300) {
      RemoteGatewayService._log.warning(
        'Telegram $method HTTP ${response.statusCode}: $safeDiag',
      );
      if (response.statusCode >= 400 &&
          response.statusCode < 500 &&
          response.statusCode != 429) {
        throw const RemoteGatewayException('telegram_send_rejected');
      }
      throw const RemoteGatewayException('telegram_send_failed');
    }
    if (decoded is! Map || decoded['ok'] != true) {
      RemoteGatewayService._log.warning('Telegram $method rejected: $safeDiag');
      throw const RemoteGatewayException('telegram_send_rejected');
    }
  }
}
