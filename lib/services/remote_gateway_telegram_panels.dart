part of 'remote_gateway_service.dart';

List<_TelegramButton> _primaryNavRow(String activeDomain) => [
  _TelegramButton(
    activeDomain == 'cards' ? '✅ 矩阵' : '💠 矩阵',
    'cmd:list',
    style: activeDomain == 'cards' ? 'primary' : null,
  ),
  _TelegramButton(
    activeDomain == 'linkage' ? '✅ 联动' : '🛰️ 联动',
    'cmd:status',
    style: activeDomain == 'linkage' ? 'primary' : null,
  ),
  _TelegramButton(
    activeDomain == 'comms' ? '✅ 接码' : '💬 接码',
    'cmd:tunnel',
    style: activeDomain == 'comms' ? 'primary' : null,
  ),
  _TelegramButton(
    activeDomain == 'vault' ? '✅ 保号' : '🛡️ 保号',
    'cmd:keepalive',
    style: activeDomain == 'vault' ? 'primary' : null,
  ),
];

List<_TelegramButton> _linkageSubTabRow(String activeSub) => [
  _TelegramButton(
    activeSub == 'status' ? '✅ 基带' : '📡 基带',
    'cmd:status',
    style: activeSub == 'status' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'guard' ? '✅ 卫士' : '🛡️ 卫士',
    'cmd:guard',
    style: activeSub == 'guard' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'proxy' ? '✅ 代理' : '🌐 代理',
    'cmd:proxy',
    style: activeSub == 'proxy' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'location' ? '✅ 定位' : '📍 定位',
    'cmd:location',
    style: activeSub == 'location' ? 'primary' : null,
  ),
];

List<_TelegramButton> _commsSubTabRow(String activeSub) => [
  _TelegramButton(
    activeSub == 'tunnel' ? '✅ 接码通道' : '🔐 接码通道',
    'cmd:tunnel',
    style: activeSub == 'tunnel' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'sms_recent' ? '✅ 最近收码' : '📩 最近收码',
    'cmd:sms_recent',
    style: activeSub == 'sms_recent' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'vowifi' ? '✅ VoWiFi' : '📶 VoWiFi',
    'cmd:vowifi',
    style: activeSub == 'vowifi' ? 'primary' : null,
  ),
];

List<_TelegramButton> _vaultSubTabRow(String activeSub) => [
  _TelegramButton(
    activeSub == 'keepalive' ? '✅ 保号' : '⏱️ 保号',
    'cmd:keepalive',
    style: activeSub == 'keepalive' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'ledger' ? '✅ 账本' : '📒 账本',
    'cmd:ledger',
    style: activeSub == 'ledger' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'vault' ? '✅ 囤卡' : '🗄️ 囤卡',
    'cmd:vault',
    style: activeSub == 'vault' ? 'primary' : null,
  ),
  _TelegramButton(
    activeSub == 'bindings' ? '✅ 绑定' : '🔗 绑定',
    'cmd:bindings',
    style: activeSub == 'bindings' ? 'primary' : null,
  ),
];

List<List<_TelegramButton>> _mainMenuKeyboard({String? cfWebAppUrl}) => [
  const [
    _TelegramButton('💠 卡片矩阵', 'cmd:list', style: 'success'),
    _TelegramButton('🛰️ 3D联动', 'cmd:status', style: 'primary'),
  ],
  const [
    _TelegramButton('💬 通信接码', 'cmd:tunnel', style: 'primary'),
    _TelegramButton('🛡️ 金库保号', 'cmd:keepalive', style: 'primary'),
  ],
  const [
    _TelegramButton('🛡️ 流量卫士', 'cmd:guard'),
    _TelegramButton('🌐 代理联动', 'cmd:proxy'),
    _TelegramButton('📍 虚拟定位', 'cmd:location'),
  ],
  const [
    _TelegramButton('📩 最近收码', 'cmd:sms_recent'),
    _TelegramButton('📶 VoWiFi', 'cmd:vowifi'),
    _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
  ],
  const [
    _TelegramButton('📒 保号账本', 'cmd:ledger'),
    _TelegramButton('🗄️ 囤卡金库', 'cmd:vault'),
    _TelegramButton('🔗 绑定台账', 'cmd:bindings'),
  ],
  [
    const _TelegramButton('🏠 切回主卡', 'cmd:back'),
    const _TelegramButton('⭐ 设为主卡', 'cmd:default'),
    if (cfWebAppUrl != null)
      _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl, style: 'success')
    else
      const _TelegramButton('📥 远程写卡', 'cmd:download'),
  ],
];

/// Authoritative ISO-3166 resolver: prioritizes ITU `89...` ICCID prefix
/// before carrier/alias keywords (so Estonia `89372...` "乌龟" resolves
/// accurately to `EE` -> `🇪🇪`).
String _isoForProfile(String alias, String iccid) {
  final id = iccid.trim();
  final physMatch = RegExp(
    r'^PHYS_SLOT_\d+_(\d{3})(\d{2,3})(?:_|$)',
    caseSensitive: false,
  ).firstMatch(id);
  if (physMatch != null) {
    final physMcc = physMatch.group(1);
    final physMnc = physMatch.group(2);
    if (physMcc != null && physMcc != '000') {
      final mapped = MccMapper.mccToCountryCode(physMcc, mnc: physMnc);
      if (mapped.length == 2 && mapped != 'UN' && mapped != 'GL') {
        return mapped;
      }
    }
  }
  if (id.startsWith('89852')) return 'HK';
  if (id.startsWith('89853')) return 'MO';
  if (id.startsWith('89886')) return 'TW';
  if (id.startsWith('89372')) return 'EE';
  if (id.startsWith('89995')) return 'GE';
  if (id.startsWith('89351')) return 'PT';
  if (id.startsWith('89353')) return 'IE';
  if (id.startsWith('89358')) return 'FI';
  if (id.startsWith('89971')) return 'AE';
  if (id.startsWith('8944')) return 'GB';
  if (id.startsWith('8965')) return 'SG';
  if (id.startsWith('8948')) return 'PL';
  if (id.startsWith('8949')) return 'DE';
  if (id.startsWith('8981')) return 'JP';
  if (id.startsWith('8982')) return 'KR';
  if (id.startsWith('8963')) return 'PH';
  if (id.startsWith('8986')) return 'CN';
  if (id.startsWith('8966')) return 'TH';
  if (id.startsWith('8960')) return 'MY';
  if (id.startsWith('8984')) return 'VN';
  if (id.startsWith('8962')) return 'ID';
  if (id.startsWith('8961')) return 'AU';
  if (id.startsWith('8964')) return 'NZ';
  if (id.startsWith('8933')) return 'FR';
  if (id.startsWith('8931')) return 'NL';
  if (id.startsWith('8934')) return 'ES';
  if (id.startsWith('8939')) return 'IT';
  if (id.startsWith('8941')) return 'CH';
  if (id.startsWith('8943')) return 'AT';
  if (id.startsWith('8901')) return 'US';
  if (id.startsWith('89882') || id.startsWith('89883')) return 'GLB';

  final a = alias.trim().toLowerCase();
  if (RegExp(r'elisa|estonia|爱沙尼亚|乌龟|\+372\b').hasMatch(a)) {
    return 'EE';
  }
  if (RegExp(r'voxi|giffgaff|vodafone|three|英国|英卡|\+44\b|(?<![a-z])(?:uk|gb|ee)(?![a-z])').hasMatch(a)) {
    return 'GB';
  }
  if (RegExp(r'club\s*sim|csl|哈哈|香港|港卡|\+852\b|(?<![a-z])hk(?![a-z])').hasMatch(a)) {
    return 'HK';
  }
  if (RegExp(r'dito|globe|smart|菲律宾|\+63\b|(?<![a-z])ph(?![a-z])').hasMatch(a)) {
    return 'PH';
  }
  if (RegExp(r'^geo|magti|silknet|格鲁吉亚|\+995\b').hasMatch(a)) {
    return 'GE';
  }
  if (RegExp(r'^de\d|telekom|congstar|德国|德卡|\+49\b|(?<![a-z])de(?![a-z])').hasMatch(a)) {
    return 'DE';
  }
  if (RegExp(r'singtel|eskimo|新加坡|\+65\b|(?<![a-z])sg(?![a-z])').hasMatch(a)) {
    return 'SG';
  }
  if (RegExp(r'docomo|softbank|povo|rakuten|日本|日卡|\+81\b|(?<![a-z])jp(?![a-z])').hasMatch(a)) {
    return 'JP';
  }
  if (RegExp(r't-mobile|verizon|at&t|saily|tello|ultra|google\s*voice|谷歌\s*voice|美国|美卡|\+1(?![0-9])|(?<![a-z])(us|usa)(?![a-z])').hasMatch(a)) {
    return 'US';
  }
  if (RegExp(r'skinny|spark|one\s*nz|2degrees|新西兰|\+64\b|(?<![a-z])nz(?![a-z])').hasMatch(a)) {
    return 'NZ';
  }
  if (RegExp(r'中华|中華|台湾|台卡|\+886\b|(?<![a-z])tw(?![a-z])').hasMatch(a)) {
    return 'TW';
  }
  if (RegExp(r'联通|移动|电信|中国|\+86\b|(?<![a-z])cn(?![a-z])').hasMatch(a)) {
    return 'CN';
  }
  if (a.contains('estk') || a.contains('orange') || a.contains('play')) {
    return 'PL';
  }
  return 'GLB';
}

/// Full-color Telegram vector flag resolver mapped from ISO-3166 code.
String _flagForIso(String iso) {
  switch (iso.toUpperCase()) {
    case 'HK':
      return '🇭🇰';
    case 'MO':
      return '🇲🇴';
    case 'TW':
      return '🇹🇼';
    case 'EE':
      return '🇪🇪';
    case 'GE':
      return '🇬🇪';
    case 'PT':
      return '🇵🇹';
    case 'IE':
      return '🇮🇪';
    case 'FI':
      return '🇫🇮';
    case 'AE':
      return '🇦🇪';
    case 'GB':
      return '🇬🇧';
    case 'SG':
      return '🇸🇬';
    case 'PL':
      return '🇵🇱';
    case 'DE':
      return '🇩🇪';
    case 'JP':
      return '🇯🇵';
    case 'KR':
      return '🇰🇷';
    case 'PH':
      return '🇵🇭';
    case 'CN':
      return '🇨🇳';
    case 'TH':
      return '🇹🇭';
    case 'MY':
      return '🇲🇾';
    case 'VN':
      return '🇻🇳';
    case 'ID':
      return '🇮🇩';
    case 'AU':
      return '🇦🇺';
    case 'NZ':
      return '🇳🇿';
    case 'FR':
      return '🇫🇷';
    case 'NL':
      return '🇳🇱';
    case 'ES':
      return '🇪🇸';
    case 'IT':
      return '🇮🇹';
    case 'CH':
      return '🇨🇭';
    case 'AT':
      return '🇦🇹';
    case 'US':
      return '🇺🇸';
    default:
      return '🌐';
  }
}

String _flagForProfile(String alias, String iccid) =>
    _flagForIso(_isoForProfile(alias, iccid));

String _flagForProxyNode(String nodeName) {
  final lower = nodeName.trim().toLowerCase();
  if (RegExp(r'direct|直连|本地').hasMatch(lower)) return '⚡';
  if (RegExp(r'reject|block|拦截|拒绝').hasMatch(lower)) return '🛑';
  if (RegExp(r'auto|url-?test|fallback|自动|智选|均衡|最优').hasMatch(lower)) {
    return '🤖';
  }
  if (RegExp(r'香港|港|hong\s*kong|(?<![a-z])hk(?![a-z])').hasMatch(lower)) {
    return '🇭🇰';
  }
  if (RegExp(r'台湾|台|台北|新北|taiwan|(?<![a-z])tw(?![a-z])').hasMatch(lower)) {
    return '🇹🇼';
  }
  if (RegExp(r'新加坡|狮城|singapore|(?<![a-z])sg(?![a-z])').hasMatch(lower)) {
    return '🇸🇬';
  }
  if (RegExp(r'日本|东京|大阪|japan|tokyo|osaka|(?<![a-z])jp(?![a-z])').hasMatch(lower)) {
    return '🇯🇵';
  }
  if (RegExp(r'韩国|首尔|korea|seoul|(?<![a-z])kr(?![a-z])').hasMatch(lower)) {
    return '🇰🇷';
  }
  if (RegExp(r'美国|纽约|洛杉矶|圣何塞|西雅图|硅谷|芝加哥|达拉斯|united\s*states|america|(?<![a-z])(us|usa|lax|sjc|nyc)(?![a-z])').hasMatch(lower)) {
    return '🇺🇸';
  }
  if (RegExp(r'英国|伦敦|united\s*kingdom|london|(?<![a-z])(uk|gb)(?![a-z])').hasMatch(lower)) {
    return '🇬🇧';
  }
  if (RegExp(r'德国|法兰克福|germany|frankfurt|(?<![a-z])(de|fra)(?![a-z])').hasMatch(lower)) {
    return '🇩🇪';
  }
  if (RegExp(r'法国|巴黎|france|paris|(?<![a-z])fr(?![a-z])').hasMatch(lower)) {
    return '🇫🇷';
  }
  if (RegExp(r'荷兰|阿姆斯特丹|netherlands|amsterdam|(?<![a-z])nl(?![a-z])').hasMatch(lower)) {
    return '🇳🇱';
  }
  if (RegExp(r'爱沙尼亚|塔林|estonia|(?<![a-z])ee(?![a-z])').hasMatch(lower)) {
    return '🇪🇪';
  }
  if (RegExp(r'波兰|华沙|poland|(?<![a-z])pl(?![a-z])').hasMatch(lower)) {
    return '🇵🇱';
  }
  if (RegExp(r'澳洲|澳大利亚|悉尼|墨尔本|australia|sydney|(?<![a-z])au(?![a-z])').hasMatch(lower)) {
    return '🇦🇺';
  }
  if (RegExp(r'新西兰|奥克兰|new\s*zealand|auckland|(?<![a-z])(nz|akl)(?![a-z])').hasMatch(lower)) {
    return '🇳🇿';
  }
  if (RegExp(r'菲律宾|马尼拉|philippines|manila|(?<![a-z])(ph|mnl)(?![a-z])').hasMatch(lower)) {
    return '🇵🇭';
  }
  return _flagForProfile(nodeName, '');
}

String _iconForBoundService(String serviceName) {
  final lower = serviceName.trim().toLowerCase();
  if (RegExp(r'bank|wise|revolut|hsbc|ocbc|za|paypal|stripe|pay|银行|汇丰|招商|中银|支付宝|微信支付|券商').hasMatch(lower)) {
    return '🏦';
  }
  if (RegExp(r'openai|chatgpt|claude|gemini|anthropic|cursor|grok|perplexity|ai').hasMatch(lower)) {
    return '🤖';
  }
  if (RegExp(r'telegram|tg|whatsapp|wechat|微信|line|signal|discord|twitter|(?<![a-z])x(?![a-z])|tiktok|instagram').hasMatch(lower)) {
    return '💬';
  }
  if (RegExp(r'google|gmail|apple|icloud|microsoft|github|cloudflare|aws|azure|oracle').hasMatch(lower)) {
    return '☁️';
  }
  return '🔐';
}

String _shortChipCode(RemoteReaderEntry chip) {
  final parts = chip.id.split(':');
  final tail = parts.isNotEmpty ? parts.last.trim().toUpperCase() : '';
  if (tail == 'SE0' || tail == 'SE1') return tail;
  return _clipDisplay(chip.name, maxUnits: 4);
}

String _formatSignalBadge(int? dbm) {
  if (dbm == null) return '⚪ <code>— dBm</code>';
  if (dbm >= -75) return '🟢 <code>▂▄▆▇ $dbm dBm</code> <i>(极佳)</i>';
  if (dbm >= -90) return '🟢 <code>▂▄▆_ $dbm dBm</code> <i>(良好)</i>';
  if (dbm >= -102) return '🟡 <code>▂▄__ $dbm dBm</code> <i>(一般)</i>';
  return '🔴 <code>▂___ $dbm dBm</code> <i>(偏弱)</i>';
}

int _buttonDisplayUnits(String label) {
  final runes = label.runes.toList(growable: false);
  var u = 0;
  for (var i = 0; i < runes.length; i++) {
    final cp = runes[i];
    if (cp == 0xFE0F || cp == 0x200D) continue;
    if (cp >= 0x1F1E6 && cp <= 0x1F1FF) {
      if (i + 1 < runes.length &&
          runes[i + 1] >= 0x1F1E6 &&
          runes[i + 1] <= 0x1F1FF) {
        i++;
      }
      u += 2;
      continue;
    }
    u += (cp > 0x2E7F || (cp >= 0x1100 && cp <= 0x11FF) || cp >= 0x2300)
        ? 2
        : 1;
  }
  return u;
}

String _shortAlias(String raw, {int maxLen = 24}) {
  final chars = raw.trim().characters;
  if (chars.length <= maxLen) return chars.toString();
  return '${chars.take(max(1, maxLen - 1))}…';
}

String _clipDisplay(String raw, {required int maxUnits}) {
  final trimmed = raw.trim();
  if (_buttonDisplayUnits(trimmed) <= maxUnits) return trimmed;
  final buf = StringBuffer();
  var used = 0;
  final budget = max(1, maxUnits - 1);
  for (final cluster in trimmed.characters) {
    final w = _buttonDisplayUnits(cluster);
    if (used + w > budget && buf.isNotEmpty) break;
    if (used + w > budget && buf.isEmpty) {
      return '…';
    }
    buf.write(cluster);
    used += w;
  }
  return '${buf.toString()}…';
}

String _buttonWithClippedLabel(
  String prefix,
  String raw, {
  required int totalMaxUnits,
}) {
  final remain = max(2, totalMaxUnits - _buttonDisplayUnits(prefix));
  return '$prefix${_clipDisplay(raw, maxUnits: remain)}';
}

String _formatNvramUnicodeBar(int freeBytes, {int segments = 8}) {
  const referenceTotalBytes = 512 * 1024;
  final denom = max(referenceTotalBytes, freeBytes);
  final filled = freeBytes <= 0
      ? 0
      : ((freeBytes / denom) * segments).round().clamp(1, segments);
  return '${'▰' * filled}${'▱' * (segments - filled)}';
}

String _formatPercentUnicodeBar(int percent, {int segments = 8}) {
  final clamped = percent.clamp(0, 100);
  final filled = clamped <= 0
      ? 0
      : ((clamped / 100.0) * segments).round().clamp(1, segments);
  return '${'▰' * filled}${'▱' * (segments - filled)}';
}

String _formatSplitOtpPreview(String rawOtp) =>
    formatSplitOtpPreview(rawOtp);

String? _extractOtpFromSmsBody(String body) => extractOtpCode(body);

String _formatTelegramLedgerReplyImpl(Map<String, Object?> snapshot) {
  final summary =
      (snapshot['summary'] as Map<String, Object?>?) ?? const {};
  final ledgers =
      (snapshot['ledgers'] as List<Object?>?) ?? const <Object?>[];
  final total = summary['totalCards'] ?? 0;
  final expired = summary['expiredCount'] ?? 0;
  final due7 = summary['expiring7DaysCount'] ?? 0;
  final dormant = summary['dormantVaultCount'] ?? 0;
  final bindings = summary['totalBindings'] ?? 0;
  final buf = StringBuffer()
    ..writeln('📒 <b>SimPilot · 保号账本</b>  <code>$total 张在管</code>')
    ..writeln('<blockquote>')
    ..writeln(
      '💳 <b>在管卡片：</b><code>$total 张</code>  '
      '<code>${(expired is num && expired > 0) ? '🔴' : '⚪'} 逾期 $expired</code>  '
      '<code>${(due7 is num && due7 > 0) ? '🟡' : '🟢'} 7天临期 $due7</code>',
    )
    ..writeln('🗄️ <b>备用囤卡：</b><code>$dormant 张</code> · 🔗 <b>服务绑定：</b><code>$bindings 项</code>');
  final balances = summary['balanceByCurrency'];
  if (balances is Map && balances.isNotEmpty) {
    final balStr = balances.entries
        .map(
          (e) =>
              '<code>${_escapeHtml('${e.key}')} ${(e.value as num).toStringAsFixed(2)}</code>',
        )
        .join('  ');
    buf.writeln('💰 <b>账面总余额：</b>$balStr');
  }
  buf.writeln('</blockquote>');
  if (ledgers.isNotEmpty) {
    buf.writeln('<blockquote>');
    buf.writeln('📅 <b>保号紧迫度排期</b>');
    final sortedLedgers = ledgers.whereType<Map>().toList()
      ..sort((a, b) {
        final da = a['daysUntilExpiry'] as int?;
        final db = b['daysUntilExpiry'] as int?;
        if (da == null && db == null) return 0;
        if (da == null) return 1;
        if (db == null) return -1;
        return da.compareTo(db);
      });
    final list = sortedLedgers.take(8).toList(growable: false);
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      final rawIccid = '${raw['iccid'] ?? ''}';
      final labelRaw = (raw['label'] as String?)?.isNotEmpty == true
          ? '${raw['label']}'
          : rawIccid;
      final flag = _flagForProfile(labelRaw, rawIccid);
      final safeLabel = _escapeHtml(_clipDisplay(labelRaw, maxUnits: 16));
      final bal = raw['balance'] is num
          ? ' · <code>${_escapeHtml('${raw['currency'] ?? ''}')} ${(raw['balance'] as num).toStringAsFixed(2)}</code>'
          : '';
      final days = raw['daysUntilExpiry'] as int?;
      final dTag = days == null
          ? '<code>⚪ 未设截止日</code>'
          : (days < 0
                ? '<code>🔴 已逾期 ${-days}d</code>'
                : (days <= 7 ? '<code>⚠️ 剩 ${days}d</code>' : '<code>🟢 ${days}d</code>'));
      final idxLabel = (i + 1).toString().padLeft(2, '0');
      buf.writeln('<code>$idxLabel</code> $flag <b>$safeLabel</b>$bal  $dTag');
    }
    buf.writeln('</blockquote>');
  }
  buf.write('💡 <i>在「自动保号」单卡面板点击「今日已保号顺延」，或发送</i> <code>/keepalive done 序号 [YYYY-MM-DD]</code> <i>可同步顺延周期。</i>');
  return buf.toString();
}

String _escapeHtml(String value) =>
    const HtmlEscape(HtmlEscapeMode.element).convert(value);

extension RemoteGatewayTelegramPanels on RemoteGatewayService {
  String _format3dLinkageTriad({required bool hasActiveCard}) {
    final sub = _selectMatchingSubscription(
      _networkStatus?.subscriptions ?? const [],
    );
    final basebandOk =
        (sub != null &&
            sub.voiceRegistrationState == VoiceRegistrationState.inService &&
            !_isPlaceholderCarrier(sub.carrierName)) ||
        (hasActiveCard && _session?.state != 'waiting_for_service');
    final proxyOk = AppSettings().proxyLinkageEnabled;
    final locOk =
        _lastMockLocation != null || AppSettings().mockLocationLinkageEnabled;
    return '<code>${basebandOk ? '🟢' : '⚪'} 基带</code>  '
        '<code>${proxyOk ? '🟢' : '⚪'} 代理</code>  '
        '<code>${locOk ? '🟢' : '⚪'} 定位</code>';
  }

  Future<String?> _resolveCfMiniAppUrl([SmsRelayConfiguration? preloaded]) async {
    try {
      final cfg = preloaded ?? await _smsRelay.loadConfiguration();
      final candidate = (cfg.cfEndpoint?.trim().isNotEmpty == true)
          ? cfg.cfEndpoint!.trim()
          : (cfg.mode == SmsRelayMode.cfWorker ? cfg.endpoint?.trim() : null);
      if (candidate == null || candidate.isEmpty) return null;
      final cleanCandidate = candidate.split('#').first.split('?').first.trim();
      final uri = Uri.tryParse(cleanCandidate);
      if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
        return null;
      }
      var basePath = uri.path.replaceAll(RegExp(r'/+$'), '');
      basePath = basePath.replaceFirst(
        RegExp(r'/api(?:/(?:push|heartbeat|poll|stream|health))?$', caseSensitive: false),
        '',
      );
      final cleanPath = basePath.isEmpty ? '/roampilot' : basePath;
      final channel = cfg.cfChannelId?.trim();
      final query = (channel != null && channel.isNotEmpty)
          ? '?channel=${Uri.encodeQueryComponent(channel)}'
          : '';
      return '${uri.scheme}://${uri.authority}$cleanPath$query';
    } catch (_) {
      return null;
    }
  }

  Future<_TelegramReply> _buildSingleCardPanelReply(String rawSlot) async {
    final slot = int.tryParse(rawSlot.trim());
    final rawProfiles = await _profiles.listProfiles();
    if (slot == null || slot < 1 || slot > rawProfiles.length) {
      return await _buildListReply(prefixHeader: '⚠️ 未找到对应卡位，已刷新卡片矩阵：');
    }
    final target = rawProfiles[slot - 1];
    final savedDefault = await _loadDefault();
    final rules = await _loadKeepAliveRules();
    final isDefault = savedDefault != null && savedDefault.iccid == target.iccid;
    final kaRule = rules
        .where((r) => RemoteGatewayService._normalizeKeepAliveIccid(r.iccid) == RemoteGatewayService._normalizeKeepAliveIccid(target.iccid))
        .firstOrNull;
    ProfileLedgerEntry? ledger;
    List<BoundServiceEntry> boundServices = const [];
    try {
      ledger = await CardLedgerService().getLedger(target.iccid);
      boundServices = await CardLedgerService().listBindingsForIccid(target.iccid);
    } catch (_) {}
    final settings = AppSettings();
    final boundProxy = settings.proxyNodeForIccid(target.iccid);
    final boundLoc = settings.mockLocationCustomRules[target.iccid]?.trim();

    final iso = _isoForProfile(target.alias, target.iccid);
    final flag = _flagForIso(iso);
    final safeName = _escapeHtml(_clipDisplay(target.alias, maxUnits: 20));
    final safeMaskedIccid = _escapeHtml(RemoteGatewayService._maskIccid(target.iccid));
    final kaSummary = kaRule != null
        ? '<code>🟢 每 ${kaRule.intervalDays} 天</code> · 下次 <code>${DateTime.fromMillisecondsSinceEpoch(kaRule.nextRunEpochMillis).toIso8601String().substring(0, 10)}</code>'
        : '⚪ <i>未开启自动切卡保号</i>';
    final text = StringBuffer()
      ..writeln('💠 <b>SimPilot · 单卡精细管理面板</b>  <code>#$slot $flag</code>')
      ..writeln('<blockquote>')
      ..writeln('💳 <b>卡片名称：</b>$flag <b>【$safeName】</b>')
      ..writeln('🔢 <b>ICCID：</b><code>$safeMaskedIccid</code>')
      ..writeln('📡 <b>驻网状态：</b>${target.enabled ? '<code>🟢 当前驻网激活中</code>' : '<code>⚪ 待机未激活</code>'}')
      ..writeln('🏠 <b>主卡属性：</b>${isDefault ? '<code>★ 已设为默认回滚主卡</code>' : '⚪ <i>普通从卡</i>'}')
      ..writeln('</blockquote>')
      ..writeln('<blockquote>')
      ..writeln('⏱️ <b>自动保号：</b>$kaSummary');
    if (ledger != null) {
      final hasPhone = ledger.phoneNumber?.trim().isNotEmpty ?? false;
      if (hasPhone) {
        text.writeln(
          '📱 <b>卡片号码：</b><code>${_escapeHtml(_clipDisplay(ledger.phoneNumber!.trim(), maxUnits: 22))}</code>',
        );
      }
      final balLine = ledger.balance != null
          ? '余额 <code>${_escapeHtml(ledger.currency)} ${ledger.balance!.toStringAsFixed(2)}</code> · '
          : '';
      final days = ledger.daysUntilExpiry();
      final expLine = days == null
          ? '<i>未设到期日</i>'
          : (days < 0 ? '<code>🔴 逾期 ${-days}d</code>' : (days <= 7 ? '<code>🟡 余 ${days}d</code>' : '<code>🟢 余 ${days}d</code>'));
      text.writeln('📒 <b>保号账本：</b>$balLine$expLine');
    }
    if (boundServices.isNotEmpty) {
      final names = boundServices
          .take(3)
          .map(
            (b) =>
                '<code>${_iconForBoundService(b.serviceName)} ${_escapeHtml(_clipDisplay(b.serviceName, maxUnits: 10))}</code>',
          )
          .join(' ');
      final more = boundServices.length > 3 ? ' <i>等 ${boundServices.length} 项</i>' : '';
      text.writeln('🔗 <b>绑定服务：</b>$names$more');
    }
    final hasProxy = boundProxy != null && boundProxy.trim().isNotEmpty;
    final hasLoc = boundLoc != null && boundLoc.isNotEmpty;
    if (hasProxy && hasLoc) {
      text.writeln(
        '🌐 <b>专属代理：</b><code>${_flagForProxyNode(boundProxy)} ${_escapeHtml(_clipDisplay(boundProxy, maxUnits: 20))}</code>',
      );
      text.writeln(
        '📍 <b>专属定位：</b><code>${_escapeHtml(_clipDisplay(boundLoc, maxUnits: 22))}</code>',
      );
    } else if (hasProxy || hasLoc) {
      final single = hasProxy
          ? '🌐 <code>${_flagForProxyNode(boundProxy)} ${_escapeHtml(_clipDisplay(boundProxy, maxUnits: 20))}</code>'
          : '📍 <code>${_escapeHtml(_clipDisplay(boundLoc!, maxUnits: 22))}</code>';
      text.writeln('🛰️ <b>专属联动：</b>$single');
    }
    text.write('</blockquote>');

    final rows = <List<_TelegramButton>>[
      if (target.iccid.isNotEmpty)
        [
          _TelegramButton.copy(
            '📋 复制ICCID (··${RemoteGatewayService._suffix(target.iccid)})',
            target.iccid,
            style: 'primary',
          ),
        ],
      if (target.enabled) ...[
        [
          _TelegramButton(
            isDefault ? '✅ 默认主卡' : '⭐ 设为主卡',
            'cmd:default',
            style: isDefault ? 'success' : 'primary',
          ),
          const _TelegramButton('📡 重搜基站', 'cmd:kick'),
        ],
        [
          _TelegramButton(
            kaRule != null ? '✅ 保号·${kaRule.intervalDays}d' : '⏱️ 保号周期',
            'ka_panel:$slot',
            style: kaRule != null ? 'success' : null,
          ),
          _TelegramButton('✏️ 修改备注', 'ren_hint:$slot'),
        ],
      ] else ...[
        [
          _TelegramButton('⚡ 5分临时接码', 'use_temp:$slot', style: 'success'),
          _TelegramButton('📌 持久切卡', 'use:$slot', style: 'primary'),
        ],
        [
          _TelegramButton(
            kaRule != null ? '✅ 保号·${kaRule.intervalDays}d' : '⏱️ 保号周期',
            'ka_panel:$slot',
            style: kaRule != null ? 'success' : null,
          ),
          _TelegramButton('✏️ 修改备注', 'ren_hint:$slot'),
        ],
      ],
      const [
        _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list'),
        _TelegramButton('🛰️ 基带态势', 'cmd:status'),
      ],
      _primaryNavRow('cards'),
    ];
    return _TelegramReply(text.toString(), keyboard: rows);
  }

  Future<_TelegramReply> _buildListReply({String? prefixHeader}) async {
    final rawProfiles = await _profiles.listProfiles();
    final profiles = rawProfiles.map(_profileJson).toList(growable: false);
    final savedDefault = await _loadDefault();
    final rules = await _loadKeepAliveRules();
    RemoteCardResourceInfo cardInfo = const RemoteCardResourceInfo();
    try {
      cardInfo = await _profiles.getCardResourceInfo();
    } catch (_) {}
    RemoteReaderEntry? activeEstkChip;
    RemoteReaderEntry? otherEstkChip;
    try {
      final readers = await _profiles.listReaders();
      final estkEntries = readers
          .where((r) => r.id.toLowerCase().startsWith('estk:'))
          .toList();
      if (estkEntries.length >= 2) {
        activeEstkChip = estkEntries.where((r) => r.selected).firstOrNull;
        otherEstkChip = estkEntries.where((r) => !r.selected).firstOrNull;
      }
    } catch (_) {}
    if (profiles.isEmpty) {
      final emptyKeyboard = <List<_TelegramButton>>[
        if (otherEstkChip != null)
          [
            _TelegramButton(
              '🔀 切至 ${_shortChipCode(otherEstkChip)}',
              'reader:${otherEstkChip.id}',
              style: 'primary',
            ),
          ],
        const [
          _TelegramButton('💳 卡槽与芯片', 'cmd:readers', style: 'primary'),
          _TelegramButton('📥 远程写卡', 'cmd:download'),
        ],
        _primaryNavRow('cards'),
      ];
      return _TelegramReply(
        '${prefixHeader != null ? "$prefixHeader\n\n" : ""}'
        '💠 <b>SimPilot · 卡片矩阵</b>  <code>0 张</code>\n'
        '<blockquote>⚪ 当前通道未检测到已安装的 eSIM Profile。\n<i>可切换物理卡槽 / 副芯片，或直接发送二维码图片与</i> <code>LPA:1\$...</code> <i>激活码写入卡片。</i></blockquote>',
        keyboard: emptyKeyboard,
      );
    }

    final activeEntry = rawProfiles.where((p) => p.enabled).firstOrNull;
    final triad = _format3dLinkageTriad(hasActiveCard: activeEntry != null);
    final cfWebAppUrl = await _resolveCfMiniAppUrl();
    final headerPills = activeEstkChip != null
        ? '<code>${profiles.length} 张</code> <code>${_escapeHtml(activeEstkChip.id.split(':').last.toUpperCase())}</code>'
        : '<code>${profiles.length} 张</code>';

    String defaultDisplayAlias = savedDefault?.alias ?? '';
    String defaultFlag = '🏠';
    String defaultChipHint = '';
    final bool activeIsDefault =
        activeEntry != null &&
        savedDefault != null &&
        activeEntry.iccid == savedDefault.iccid;
    if (savedDefault != null) {
      final matchedDefault =
          rawProfiles.where((p) => p.iccid == savedDefault.iccid).firstOrNull;
      defaultDisplayAlias = matchedDefault?.alias ?? savedDefault.alias;
      defaultFlag = _flagForProfile(
        defaultDisplayAlias,
        matchedDefault?.iccid ?? savedDefault.iccid,
      );
      final resolvedChipSelector =
          savedDefault.chipSelector ?? (matchedDefault != null ? activeEstkChip?.id : null);
      if (matchedDefault != null &&
          (matchedDefault.alias != savedDefault.alias ||
              resolvedChipSelector != savedDefault.chipSelector)) {
        await _saveDefault(
          _RemoteDefault(
            iccid: savedDefault.iccid,
            alias: matchedDefault.alias,
            readerId: savedDefault.readerId,
            chipSelector: resolvedChipSelector,
          ),
        );
      }
      defaultChipHint = matchedDefault != null
          ? ''
          : ' <i>(${_escapeHtml(RemoteGatewayService._chipDisplayLabel(savedDefault.chipSelector))})</i>';
    }

    final ledgerByIccid = <String, ProfileLedgerEntry>{};
    final boundCountByIccid = <String, int>{};
    try {
      final ledgers = await CardLedgerService().listLedgers();
      for (final l in ledgers) {
        ledgerByIccid[RemoteGatewayService._normalizeKeepAliveIccid(l.iccid)] = l;
      }
      final allBindings = await CardLedgerService().listAllBindings();
      for (final b in allBindings) {
        final k = RemoteGatewayService._normalizeKeepAliveIccid(b.iccid);
        boundCountByIccid[k] = (boundCountByIccid[k] ?? 0) + 1;
      }
    } catch (_) {}

    final buffer = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      buffer.writeln(prefixHeader);
      buffer.writeln();
    }
    buffer.writeln('💠 <b>SimPilot · 卡片矩阵</b>  $headerPills');
    buffer.writeln('<blockquote>');
    if (activeEntry != null) {
      final activeIdx = rawProfiles.indexOf(activeEntry) + 1;
      final activeSlotStr = activeIdx.toString().padLeft(2, '0');
      final activeFlag = _flagForProfile(activeEntry.alias, activeEntry.iccid);
      final defaultInlinePill = activeIsDefault ? ' <code>★主卡</code>' : '';
      final activeNorm = RemoteGatewayService._normalizeKeepAliveIccid(activeEntry.iccid);
      final activeRule = rules
          .where((r) => RemoteGatewayService._normalizeKeepAliveIccid(r.iccid) == activeNorm)
          .firstOrNull;
      final activeLedgerDays = ledgerByIccid[activeNorm]?.daysUntilExpiry();
      final activeKaPill = activeLedgerDays != null && activeLedgerDays <= 7
          ? (activeLedgerDays < 0
                ? ' <code>🔴逾期${-activeLedgerDays}d</code>'
                : ' <code>⚠️剩${activeLedgerDays}d</code>')
          : (activeRule != null ? ' <code>🛡️${activeRule.intervalDays}d</code>' : '');
      final clippedActiveAlias = _clipDisplay(activeEntry.alias, maxUnits: 20);
      buffer
        ..writeln(
          '🟢 <b>驻网主卡：</b>$activeFlag <b>【${_escapeHtml(clippedActiveAlias)}】</b>',
        )
        ..writeln(
          '    ↳ <code>#$activeSlotStr</code> <code>··${_escapeHtml(RemoteGatewayService._suffix(activeEntry.iccid))}</code>$defaultInlinePill$activeKaPill',
        );
    } else {
      buffer.writeln('⚪ <b>驻网主卡：</b><i>当前芯片暂无启用卡片</i>');
    }
    if (savedDefault != null && !activeIsDefault) {
      buffer.writeln(
        '🏠 <b>回滚主卡：</b>$defaultFlag <b>${_escapeHtml(_clipDisplay(defaultDisplayAlias, maxUnits: 18))}</b>$defaultChipHint',
      );
      if (_session != null && _session!.deadlineEpochMillis > 0) {
        final remSec = max(
          0,
          (_session!.deadlineEpochMillis - DateTime.now().millisecondsSinceEpoch) ~/ 1000,
        );
        if (remSec > 0) {
          final remMin = remSec ~/ 60;
          final remLeft = remSec % 60;
          final remText = remMin > 0
              ? '${remMin}m${remLeft.toString().padLeft(2, '0')}s'
              : '${remLeft}s';
          buffer.writeln(
            '⏱️ <b>接码倒计时：</b><code>余 $remText 自动回主卡</code>',
          );
        }
      }
    }
    buffer.writeln('🛰️ <b>三维链路：</b>$triad');
    if (_profiles.selectedReaderId != null) {
      final chipSuffix =
          activeEstkChip != null ? ' · ${activeEstkChip.name}' : '';
      final clippedChannel = _clipDisplay(
        '${_profiles.selectedReaderId}$chipSuffix',
        maxUnits: 36,
      );
      buffer.writeln(
        '💳 <b>当前通道：</b><code>${_escapeHtml(clippedChannel)}</code>',
      );
    }
    if (cardInfo.freeNonVolatileMemoryBytes != null) {
      final freeBytes = cardInfo.freeNonVolatileMemoryBytes!;
      final kb = (freeBytes / 1024.0).toStringAsFixed(1);
      final bar = _formatNvramUnicodeBar(freeBytes);
      final pct = ((freeBytes / max(512 * 1024, freeBytes)) * 100)
          .round()
          .clamp(1, 100);
      final estCards = (freeBytes / (145 * 1024)).floor();
      final estText = estCards >= 1 ? ' <code>≈$estCards张</code>' : '';
      final memIcon = freeBytes < 90 * 1024 ? '⚠️' : '💾';
      buffer.writeln(
        '$memIcon <b>芯片闪存：</b><code>$bar $pct%</code> <b>$kb KB</b>$estText',
      );
    }
    buffer.writeln(
      _telegramListTempMode
          ? '⚡ <b>点卡模式：</b><code>✅ 5分临时接码</code> <i>(到期回主卡)</i>'
          : '📌 <b>点卡模式：</b><code>✅ 持久切卡</code> <i>(长驻不回滚)</i>',
    );
    buffer.writeln('</blockquote>');

    const maxButtonProfiles = 40;
    final standbyCount = rawProfiles.where((p) => !p.enabled).length;
    final useTwoColCards = rawProfiles.length <= 12;
    if (standbyCount > 0) {
      buffer.writeln('━━ <b>待机卡池 ($standbyCount 张 · 点下方按钮秒切)</b> ━━');
    }
    _TelegramButton? activeHeroButton;
    final standbyButtons = <_TelegramButton>[];
    for (var i = 0; i < profiles.length; i++) {
      final p = profiles[i];
      final raw = rawProfiles[i];
      final active = p['enabled'] == true;
      final alias = '${p['alias'] ?? ''}';
      final suffix = '${p['iccidSuffix'] ?? ''}';
      final flag = _flagForProfile(alias, raw.iccid);
      final normIccid = RemoteGatewayService._normalizeKeepAliveIccid(raw.iccid);
      final isDefault =
          savedDefault != null && raw.iccid == savedDefault.iccid;
      final kaRule = rules
          .where((r) => RemoteGatewayService._normalizeKeepAliveIccid(r.iccid) == normIccid)
          .firstOrNull;
      final ledgerDays = ledgerByIccid[normIccid]?.daysUntilExpiry();
      final boundCnt = boundCountByIccid[normIccid] ?? 0;
      final defBadge = isDefault ? ' <code>★主卡</code>' : '';
      final boundBadge = boundCnt > 0 ? ' <code>🔗$boundCnt项</code>' : '';
      final kaBadge = ledgerDays != null && ledgerDays <= 7
          ? (ledgerDays < 0
                ? ' <code>🔴逾期${-ledgerDays}d</code>'
                : ' <code>⚠️剩${ledgerDays}d</code>')
          : (kaRule != null ? ' <code>${kaRule.intervalDays}d</code>' : '');
      final idxLabel = (i + 1).toString().padLeft(2, '0');
      if (!active) {
        final badgePlain = '$defBadge$boundBadge$kaBadge'.replaceAll(
          RegExp(r'<[^>]+>'),
          '',
        );
        final aliasBudget = (36 - _buttonDisplayUnits(badgePlain)).clamp(
          10,
          20,
        );
        final safeRowAlias = _escapeHtml(
          _clipDisplay(alias, maxUnits: aliasBudget),
        );
        buffer.writeln(
          '<code>$idxLabel</code> $flag <b>$safeRowAlias</b>  <code>··${_escapeHtml(suffix)}</code>$defBadge$boundBadge$kaBadge',
        );
      }

      if (i < maxButtonProfiles) {
        if (active) {
          activeHeroButton = _TelegramButton(
            '🟢 #${i + 1} $flag ${_clipDisplay(alias, maxUnits: 10)} · 驻网中 ▸ 管理',
            'card_panel:${i + 1}',
            style: 'success',
          );
        } else {
          final prefix = _telegramListTempMode
              ? (useTwoColCards ? '$flag #${i + 1} ' : '#${i + 1} ')
              : '📌 #${i + 1} ';
          final btnLabel = _buttonWithClippedLabel(
            prefix,
            alias,
            totalMaxUnits: useTwoColCards ? 14 : 11,
          );
          standbyButtons.add(
            _TelegramButton(
              btnLabel,
              _telegramListTempMode ? 'use_temp:${i + 1}' : 'use:${i + 1}',
            ),
          );
        }
      }
    }
    if (profiles.length > maxButtonProfiles) {
      buffer.writeln(
        '\n⚠️ 快捷按钮仅展示前 $maxButtonProfiles 个卡位，更多请发 <code>/use 序号</code>。',
      );
    }

    buffer.writeln('\n<blockquote expandable>🆔 <b>芯片 EID 与远程写卡指引</b>');
    if (cardInfo.eid != null && cardInfo.eid!.isNotEmpty) {
      buffer.writeln('<code>${_escapeHtml(cardInfo.eid!)}</code>');
    }
    buffer
      ..writeln('💡 <i>点绿键管理驻网卡 · 直发二维码或 LPA 码秒写卡</i>')
      ..writeln('📷 <b>扫码写卡：</b>直发 eSIM 二维码图片，离线解码写入')
      ..writeln('🔑 <b>激活码写卡：</b>直接粘贴发送 <code>LPA:1\$smdp\$匹配码</code>')
      ..write('🛡️ <b>防误删保护：</b>需手动发 <code>/delete 序号</code> 二步确认</blockquote>');

    final rows = <List<_TelegramButton>>[
      [
        _TelegramButton(
          _telegramListTempMode ? '✅ ⚡ 5分临时接码' : '⚡ 5分临时接码',
          'list_mode:temp',
          style: _telegramListTempMode ? 'primary' : null,
        ),
        _TelegramButton(
          !_telegramListTempMode ? '✅ 📌 持久切卡' : '📌 持久切卡',
          'list_mode:perm',
          style: !_telegramListTempMode ? 'primary' : null,
        ),
      ],
      if (activeHeroButton != null) [activeHeroButton],
    ];
    final cardCols = useTwoColCards ? 2 : 3;
    for (var k = 0; k < standbyButtons.length; k += cardCols) {
      rows.add(
        standbyButtons.sublist(k, min(k + cardCols, standbyButtons.length)),
      );
    }

    rows.add([
      if (otherEstkChip != null)
        _TelegramButton(
          '🔀 切至 ${_shortChipCode(otherEstkChip)}',
          'reader:${otherEstkChip.id}',
        ),
      const _TelegramButton('💳 卡槽芯片', 'cmd:readers'),
      if (cardInfo.eid != null && cardInfo.eid!.isNotEmpty)
        _TelegramButton.copy('📋 复制EID', cardInfo.eid!),
    ]);

    rows.add([
      const _TelegramButton('🏠 切回主卡', 'cmd:back'),
      const _TelegramButton('⭐ 设为主卡', 'cmd:default'),
      if (cfWebAppUrl != null)
        _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl, style: 'success')
      else
        const _TelegramButton('🔄 刷新矩阵', 'cmd:list'),
    ]);

    rows.add(_primaryNavRow('cards'));
    return _TelegramReply(buffer.toString().trimRight(), keyboard: rows);
  }

  Future<_TelegramReply> _buildTelegramLedgerReply() async {
    final snap = await RemoteGatewayService.buildCardLedgerSnapshot();
    return _TelegramReply(
      RemoteGatewayService.formatTelegramLedgerReply(snap),
      keyboard: [
        _vaultSubTabRow('ledger'),
        const [
          _TelegramButton('🔄 刷新账本', 'cmd:ledger', style: 'primary'),
          _TelegramButton('📥 远程下卡说明', 'cmd:download'),
        ],
        _primaryNavRow('vault'),
      ],
    );
  }

  Future<_TelegramReply> _buildVaultReply() async {
    List<DormantEsimEntry> entries = const [];
    try {
      entries = await CardVaultService().listEntries(
        status: DormantEsimEntry.statusDormant,
      );
    } catch (_) {}
    int? freeBytes;
    try {
      freeBytes = (await _profiles.getCardResourceInfo()).freeNonVolatileMemoryBytes;
    } catch (_) {}
    final freeHint = freeBytes != null && freeBytes > 0
        ? ' · 当前余 <code>${(freeBytes / 1024.0).toStringAsFixed(1)} KB</code>'
        : '';
    final buf = StringBuffer()
      ..writeln('🗄️ <b>SimPilot · 囤卡金库</b>  <code>${entries.length} 张待激活</code>')
      ..writeln('<blockquote>')
      ..writeln('📦 <b>待装激活码：</b><code>${entries.length} 张</code>  <code>🔐 AES 托管</code>$freeHint')
      ..writeln('🛡️ <b>凭证防泄露：</b><i>已自动脱敏匹配码</i>')
      ..writeln('</blockquote>');
    if (entries.isEmpty) {
      buf.write('💡 <i>当前囤卡库暂无未安装的 eSIM 激活码；可在 App「金库诊断 → LPA 囤卡保险箱」中加密托管备用激活码。</i>');
    } else {
      buf.writeln('<blockquote>');
      for (var i = 0; i < min(8, entries.length); i++) {
        final item = entries[i];
        final safeName = _escapeHtml(_clipDisplay(item.nickname, maxUnits: 16));
        final flag = _flagForProfile(
          '${item.countryCode ?? ''} ${item.nickname} ${item.carrierName ?? ''}',
          '',
        );
        final carrier = (item.carrierName?.trim().isNotEmpty ?? false)
            ? ' · <i>${_escapeHtml(_clipDisplay(item.carrierName!.trim(), maxUnits: 12))}</i>'
            : '';
        final smdp = _escapeHtml(_shortAlias(item.smdpAddress, maxLen: 22));
        final days = item.daysUntilDeadline();
        final deadlineText = days == null
            ? '<code>🟢 长期有效</code>'
            : (days < 0 ? '<code>🔴 超期 ${-days}d</code>' : (days <= 14 ? '<code>🟡 余 ${days}d</code>' : '<code>🟢 余 ${days}d</code>'));
        final predBytes = item.predictedSizeBytes;
        String sizeText = '';
        if (predBytes != null && predBytes > 0) {
          final kbStr = '~${(predBytes / 1024.0).toStringAsFixed(0)} KB';
          if (freeBytes != null && freeBytes > 0) {
            final pct = ((predBytes / freeBytes) * 100).round().clamp(1, 999);
            final fitTag = predBytes <= freeBytes
                ? '✓ 占$pct%可写'
                : '⚠️ 占$pct%空间紧';
            sizeText = ' <code>$kbStr · $fitTag</code>';
          } else {
            sizeText = ' <code>$kbStr</code>';
          }
        }
        buf.writeln(
          '<code>${(i + 1).toString().padLeft(2, '0')}</code> $flag <b>$safeName</b>$carrier  $deadlineText\n'
          '    🌐 <code>$smdp</code>$sizeText',
        );
      }
      if (entries.length > 8) {
        buf.writeln('<i>…共 ${entries.length} 张未启用囤卡，完整列表请在 App 内查看。</i>');
      }
      buf.write('</blockquote>');
    }
    return _TelegramReply(
      buf.toString(),
      keyboard: [
        _vaultSubTabRow('vault'),
        const [
          _TelegramButton('📥 远程下卡说明', 'cmd:download', style: 'primary'),
          _TelegramButton('🔄 刷新囤卡库', 'cmd:vault'),
        ],
        _primaryNavRow('vault'),
      ],
    );
  }

  Future<_TelegramReply> _buildBindingsReply() async {
    List<BoundServiceEntry> bindings = const [];
    final labelByIccid = <String, String>{};
    try {
      bindings = await CardLedgerService().listAllBindings();
      final ledgers = await CardLedgerService().listLedgers();
      for (final l in ledgers) {
        if (l.displayLabel != null && l.displayLabel!.trim().isNotEmpty) {
          labelByIccid[RemoteGatewayService._normalizeKeepAliveIccid(l.iccid)] = l.displayLabel!.trim();
        }
      }
    } catch (_) {}
    try {
      final profiles = await _profiles.listProfiles();
      for (final p in profiles) {
        labelByIccid.putIfAbsent(RemoteGatewayService._normalizeKeepAliveIccid(p.iccid), () => p.alias);
      }
    } catch (_) {}
    for (final s in PhysicalSimSlotService.instance.slots) {
      if (!s.cardPresent || s.isEuicc) continue;
      if (PhysicalSimSlotService.instance.isKnownEuiccSlot(s.slotIndex)) {
        continue;
      }
      labelByIccid.putIfAbsent(
        RemoteGatewayService._normalizeKeepAliveIccid(s.ledgerKey),
        () => '${s.slotLabel} · ${s.effectiveCarrierTitle}',
      );
    }

    final buf = StringBuffer()
      ..writeln('🔗 <b>SimPilot · 绑定台账</b>  <code>${bindings.length} 项绑定</code>')
      ..writeln('<blockquote>')
      ..writeln('🛡️ <b>已登记关系：</b><code>${bindings.length} 项</code>  <code>🚨 删卡联动核验</code>')
      ..writeln('🔒 <b>防误删拦截：</b><i>执行</i> <code>/delete</code> <i>前自动校验此台账并高亮告警</i>')
      ..writeln('</blockquote>');
    if (bindings.isEmpty) {
      buf.write('💡 <i>当前暂无已登记的服务绑定记录；可在 App「金库诊断 → 服务绑定台账」中登记银行、社交及 AI 账号。</i>');
    } else {
      buf.writeln('<blockquote>');
      for (var i = 0; i < min(12, bindings.length); i++) {
        final b = bindings[i];
        final cardLabel =
            labelByIccid[RemoteGatewayService._normalizeKeepAliveIccid(b.iccid)] ?? RemoteGatewayService._maskIccid(b.iccid);
        final flag = _flagForProfile(cardLabel, b.iccid);
        final svcIcon = _iconForBoundService(b.serviceName);
        final safeSvc = _escapeHtml(_clipDisplay(b.serviceName, maxUnits: 12));
        final safeCard = _escapeHtml(_clipDisplay(cardLabel, maxUnits: 14));
        final hasHint = b.accountHint?.trim().isNotEmpty ?? false;
        final hasPhone = b.phoneNumber?.trim().isNotEmpty ?? false;
        final hint = hasHint
            ? ' <code>${_escapeHtml(_clipDisplay(b.accountHint!.trim(), maxUnits: 12))}</code>'
            : '';
        final phoneInline = !hasHint && hasPhone
            ? ' <code>${_escapeHtml(_clipDisplay(b.phoneNumber!.trim(), maxUnits: 16))}</code>'
            : '';
        final phoneSubLine = hasHint && hasPhone
            ? '\n    📱 <code>${_escapeHtml(_clipDisplay(b.phoneNumber!.trim(), maxUnits: 20))}</code>'
            : '';
        final idxLabel = (i + 1).toString().padLeft(2, '0');
        buf.writeln(
          '<code>$idxLabel</code> $svcIcon <b>$safeSvc</b>$hint ➔ $flag <b>$safeCard</b>$phoneInline$phoneSubLine',
        );
      }
      if (bindings.length > 12) {
        buf.writeln('<i>…共 ${bindings.length} 项绑定记录，完整列表请在 App 内查看。</i>');
      }
      buf.write('</blockquote>');
    }
    return _TelegramReply(
      buf.toString(),
      keyboard: [
        _vaultSubTabRow('bindings'),
        const [
          _TelegramButton('🔄 刷新绑定台账', 'cmd:bindings', style: 'primary'),
          _TelegramButton('📒 保号账本', 'cmd:ledger'),
        ],
        _primaryNavRow('vault'),
      ],
    );
  }

  Future<_TelegramReply> _handleTelegramVoWifiCommand(
    String command,
    String argument, {
    String? prefixHeader,
  }) async {
    final arg = argument.trim();
    final lower = arg.toLowerCase();
    if (command == 'vowifi_check' || lower == 'check') {
      final svc = VoWifiSessionOwner.instance.activeService;
      if (svc != null && svc.active && !svc.busy) {
        await svc.command('check_connection').catchError(
          (Object _) => <String, dynamic>{},
        );
        return _handleTelegramVoWifiCommand(
          'vowifi',
          '',
          prefixHeader: '🟢 已触发 VoWiFi IMS REGISTER 连通性校验。',
        );
      }
      return _handleTelegramVoWifiCommand(
        'vowifi',
        '',
        prefixHeader: '⚪ 当前无活动 VoWiFi 会话，请先点击「拉起直连 VoWiFi」。',
      );
    }
    if (lower == 'logs' || lower == 'log') {
      final lines = VoWifiLogStore.instance.entries;
      final tail = lines.skip(lines.length > 20 ? lines.length - 20 : 0);
      final body = tail.isEmpty
          ? '暂无 VoWiFi 连接日志。'
          : tail.map((e) => _escapeHtml(e.formattedLine)).join('\n');
      return _TelegramReply(
        '📜 <b>SimPilot · VoWiFi 连接日志</b>\n<pre>$body</pre>',
        keyboard: [
          _commsSubTabRow('vowifi'),
          const [
            _TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary'),
            _TelegramButton('🔄 刷新日志', 'cmd:vowifi_logs'),
          ],
          _primaryNavRow('comms'),
        ],
      );
    }
    if (command == 'vowifi_off' || lower == 'off' || lower == 'stop') {
      final svc = VoWifiSessionOwner.instance.service;
      if (svc != null && svc.active) {
        await svc.stop();
      }
      return _handleTelegramVoWifiCommand(
        'vowifi',
        '',
        prefixHeader: '⚪ 已断开 VoWiFi 会话。',
      );
    }
    if (command == 'vowifi_on' || lower == 'on' || lower == 'connect' || lower.startsWith('socks5://')) {
      final proxy = lower.startsWith('socks5://') ? arg : '';
      try {
        final snap = await _connectExternalVoWifi({'proxy': proxy});
        final safeProxy = proxy.isEmpty ? '直连免代理' : _escapeHtml(proxy);
        final safeReader = _escapeHtml('${snap['readerName'] ?? snap['readerId'] ?? ''}');
        final safePhase = _escapeHtml('${snap['phase'] ?? ''}');
        return _TelegramReply(
          '📶 <b>SimPilot · VoWiFi 会话已拉起</b>  <code>$safeProxy</code>\n'
          '<blockquote>'
          '💳 <b>读卡通道：</b><code>$safeReader</code>\n'
          '📡 <b>当前阶段：</b><code>$safePhase</code> · 已注册：${snap['registered'] == true ? '🟢 是' : '🟡 握手中'}'
          '</blockquote>',
          keyboard: [
            _commsSubTabRow('vowifi'),
            const [
              _TelegramButton('🔄 刷新状态', 'cmd:vowifi', style: 'primary'),
              _TelegramButton('🔍 校验连接', 'cmd:vowifi_check'),
              _TelegramButton('🛑 断开连接', 'cmd:vowifi_off', style: 'danger'),
            ],
            _primaryNavRow('comms'),
          ],
        );
      } catch (e) {
        final safeErr = _escapeHtml(RemoteGatewayService._redactSensitiveText(e.toString()));
        return _TelegramReply(
          '🚨 <b>SimPilot · VoWiFi 拉起失败</b>\n'
          '<blockquote>⚠️ 错误详情：<code>$safeErr</code></blockquote>',
          keyboard: [
            _commsSubTabRow('vowifi'),
            const [
              _TelegramButton('🔄 重试拉起直连', 'cmd:vowifi_on', style: 'primary'),
              _TelegramButton('📜 查看连接日志', 'cmd:vowifi_logs'),
            ],
            _primaryNavRow('comms'),
          ],
        );
      }
    }
    final snap = RemoteGatewayService.buildExternalVoWifiSnapshot();
    final active = snap['active'] == true;
    final registered = snap['registered'] == true;
    final safePhase = _escapeHtml('${snap['phase'] ?? 'idle'}');
    final safeCarrier = _escapeHtml('${snap['carrier'] ?? '—'}');
    final safeEpdg = _escapeHtml('${snap['epdg'] ?? '—'}');
    final msisdnRaw = '${snap['msisdn'] ?? ''}'.trim();
    final safeMsisdn = msisdnRaw.isEmpty ? '—' : _escapeHtml(msisdnRaw);
    final badge = registered
        ? '🟢 IMS就绪'
        : (active ? '🟡 $safePhase' : '⚪ 待机');
    final msg = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      msg.writeln(prefixHeader);
      msg.writeln();
    }
    msg
      ..writeln('📶 <b>SimPilot · VoWiFi</b>  <code>$badge</code>')
      ..writeln('<blockquote>')
      ..writeln('📡 <b>会话状态：</b>${registered ? '<code>🟢 已注册就绪</code>' : (active ? '<code>🟡 握手中 ($safePhase)</code>' : '<code>⚪ 未连接</code>')}')
      ..writeln('🌐 <b>驻留载体：</b><b>$safeCarrier</b>')
      ..writeln('🔒 <b>ePDG 网关：</b><code>$safeEpdg</code>')
      ..writeln('📱 <b>本机号码：</b><code>$safeMsisdn</code>')
      ..writeln(
        '💬 <b>业务通道：</b><code>${snap['smsReady'] == true ? '🟢' : '⚪'} 短信收发</code>  '
        '<code>${snap['callReady'] == true ? '🟢' : '⚪'} 语音通话</code>',
      );
    if (snap['error'] != null && '${snap['error']}'.isNotEmpty) {
      msg.writeln('🚨 <b>最近错误：</b><code>${_escapeHtml('${snap['error']}')}</code>');
    }
    msg
      ..writeln('</blockquote>')
      ..writeln(
        '<blockquote expandable>💡 <i>远控发信与拨码指令速查</i>\n'
        '📤 <b>二步发信：</b><code>/vowifisms +号码 内容</code>\n'
        '（先回显号码与正文，点确认后才真正发送）\n'
        '🔢 <b>USSD 菜单：</b><code>/ussd *#100#</code> <i>(支持多轮交互)</i></blockquote>',
      )
      ..write('💡 <i>入站 VoWiFi 短信与呼入来电将自动实时推送至此会话。</i>');
    return _TelegramReply(
      msg.toString(),
      keyboard: [
        _commsSubTabRow('vowifi'),
        if (msisdnRaw.isNotEmpty)
          [
            _TelegramButton.copy(
              '📋 复制号码 · ${_clipDisplay(msisdnRaw, maxUnits: 14)}',
              msisdnRaw,
              style: 'success',
            ),
          ],
        if (!active)
          const [
            _TelegramButton('📶 拉起直连', 'cmd:vowifi_on', style: 'success'),
            _TelegramButton('📜 连接日志', 'cmd:vowifi_logs'),
            _TelegramButton('🔄 刷新状态', 'cmd:vowifi'),
          ]
        else ...const [
          [
            _TelegramButton('🔍 校验连接', 'cmd:vowifi_check', style: 'primary'),
            _TelegramButton('🛑 断开 VoWiFi', 'cmd:vowifi_off', style: 'danger'),
          ],
          [
            _TelegramButton('📜 连接日志', 'cmd:vowifi_logs'),
            _TelegramButton('🔄 刷新状态', 'cmd:vowifi'),
          ],
        ],
        _primaryNavRow('comms'),
      ],
    );
  }

  bool _isVoWifiUssdRegistered() {
    final override = _voWifiUssdBackendOverride;
    if (override != null) return override.isRegistered();
    final svc = VoWifiSessionOwner.instance.activeService;
    return svc != null && svc.registered;
  }

  Future<Map<String, dynamic>> _sendVoWifiUssd(String code) async {
    final override = _voWifiUssdBackendOverride;
    if (override != null) return override.sendUssd(code);
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.registered) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    return svc.sendUssd(code);
  }

  Future<Map<String, dynamic>> _continueVoWifiUssd(
    String sessionId,
    String replyText,
  ) async {
    final override = _voWifiUssdBackendOverride;
    if (override != null) return override.continueUssd(sessionId, replyText);
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.registered) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    return svc.continueUssd(sessionId, replyText);
  }

  Future<void> _cancelVoWifiUssd(String sessionId) async {
    final override = _voWifiUssdBackendOverride;
    if (override != null) {
      await override.cancelUssd(sessionId);
      return;
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc != null && svc.registered) {
      await svc.cancelUssd(sessionId);
    }
  }

  Future<void> _closeActiveVoWifiUssdSession({required bool sendCancel}) async {
    _voWifiUssdExpiryTimer?.cancel();
    _voWifiUssdExpiryTimer = null;
    final prev = _activeVoWifiUssd;
    _activeVoWifiUssd = null;
    if (sendCancel && prev != null && _isVoWifiUssdRegistered()) {
      try {
        await _cancelVoWifiUssd(prev.sessionId);
      } catch (error, stackTrace) {
        logSwallowed(RemoteGatewayService._log, 'vowifi_ussd_cancel', error, stackTrace);
      }
    }
  }

  void _armVoWifiUssdSession({
    required String nonce,
    required String sessionId,
    required String initialCode,
  }) {
    _voWifiUssdExpiryTimer?.cancel();
    _activeVoWifiUssd = _ActiveVoWifiUssdSession(
      nonce: nonce,
      sessionId: sessionId,
      initialCode: initialCode,
      expiresAt: DateTime.now().add(RemoteGatewayService.voWifiUssdSessionTtl),
    );
    _voWifiUssdExpiryTimer = Timer(RemoteGatewayService.voWifiUssdSessionTtl, () {
      unawaited(_closeActiveVoWifiUssdSession(sendCancel: true));
    });
  }

  static Map<String, String> _extractUssdMenuShortLabels(String rawText) {
    final map = <String, String>{};
    final linePattern = RegExp(r'^\s*([0-6])\s*[.):\-、]\s*(.+)$');
    for (final line in rawText.split(RegExp(r'\r?\n'))) {
      final m = linePattern.firstMatch(line);
      if (m == null) continue;
      final digit = m.group(1)!;
      var label = m.group(2)!.trim();
      if (label.isEmpty) continue;
      label = label
          .replaceFirst(RegExp(r'^(?:Check|View|My|Select|Choose)\s+', caseSensitive: false), '')
          .trim();
      if (label.isEmpty) label = m.group(2)!.trim();
      map.putIfAbsent(digit, () => label);
    }
    return map;
  }

  _TelegramReply _formatVoWifiUssdTelegramReply({
    required String labelCode,
    required Map<String, dynamic> res,
  }) {
    final txt = res['text']?.toString().trim() ?? '';
    final errCode = res['error_code']?.toString().trim() ?? '';
    final ended = res['ended'] != false;
    final returnedSid = res['session_id']?.toString().trim() ?? '';
    final replyBody = txt.isNotEmpty
        ? _escapeHtml(txt)
        : (errCode.isNotEmpty
              ? '运营商返回错误码：${_escapeHtml(errCode)}'
              : '已发送（SIP ${_escapeHtml('${res['sip_code'] ?? '-'}')}）');

    if (!ended && returnedSid.isNotEmpty) {
      final nonce = _generateShortHexNonce(4);
      _armVoWifiUssdSession(
        nonce: nonce,
        sessionId: returnedSid,
        initialCode: labelCode,
      );
      final parsedLabels = _extractUssdMenuShortLabels(txt);
      const digitEmojis = <String, String>{
        '0': '0️⃣',
        '1': '1️⃣',
        '2': '2️⃣',
        '3': '3️⃣',
        '4': '4️⃣',
        '5': '5️⃣',
        '6': '6️⃣',
      };
      _TelegramButton buildMenuBtn(String d) {
        final em = digitEmojis[d] ?? d;
        final extracted = parsedLabels[d];
        if (extracted != null && extracted.isNotEmpty) {
          return _TelegramButton(
            _buttonWithClippedLabel('$em ', extracted, totalMaxUnits: 12),
            'vwussd_r:$nonce:$d',
            style: 'primary',
          );
        }
        return _TelegramButton('$em 选 $d', 'vwussd_r:$nonce:$d');
      }

      return _TelegramReply(
        '📶 <b>SimPilot · USSD 交互菜单</b>  <code>${_escapeHtml(labelCode)}</code>\n'
        '<pre>$replyBody</pre>\n'
        '💡 <i>点选高亮菜单键或发 <code>/ussd 序号</code> 回复（60s 自动释放）</i>',
        keyboard: [
          [buildMenuBtn('1'), buildMenuBtn('2'), buildMenuBtn('3')],
          [buildMenuBtn('4'), buildMenuBtn('5'), buildMenuBtn('6')],
          [
            buildMenuBtn('0'),
            _TelegramButton('🛑 结束会话', 'vwussd_end:$nonce', style: 'danger'),
            const _TelegramButton('📶 返回面板', 'cmd:vowifi', style: 'primary'),
          ],
        ],
      );
    }

    _voWifiUssdExpiryTimer?.cancel();
    _voWifiUssdExpiryTimer = null;
    _activeVoWifiUssd = null;
    return _TelegramReply(
      '📶 <b>SimPilot · USSD 响应</b>  <code>${_escapeHtml(labelCode)}</code>\n<pre>$replyBody</pre>',
      keyboard: const [
        [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
      ],
    );
  }

  Future<_TelegramReply> _handleTelegramVoWifiUssd(String argument) async {
    final trimmed = argument.trim();
    final lower = trimmed.toLowerCase();
    if (const {'cancel', 'stop', 'end', 'off'}.contains(lower)) {
      await _closeActiveVoWifiUssdSession(sendCancel: true);
      return const _TelegramReply(
        '⚪ 已结束当前 VoWiFi USSD 交互会话。',
        keyboard: [
          [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
        ],
      );
    }
    if (!_isVoWifiUssdRegistered()) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return const _TelegramReply(
        '⚠️ <b>SimPilot · VoWiFi 尚未注册</b>\n'
        '<blockquote>💡 请先发送 <code>/vowifi on</code> 拉起 IMS 连接后再下发 USSD 指令。</blockquote>',
        keyboard: [
          [_TelegramButton('📶 拉起直连 VoWiFi', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }

    final active = _activeVoWifiUssd;
    final isMenuReply =
        active != null &&
        !active.isExpired &&
        trimmed.isNotEmpty &&
        !trimmed.startsWith('*') &&
        !trimmed.startsWith('#');
    try {
      if (isMenuReply) {
        final res = await _continueVoWifiUssd(active.sessionId, trimmed);
        return _formatVoWifiUssdTelegramReply(
          labelCode: '${active.initialCode} ➔ $trimmed',
          res: res,
        );
      }
      if (active != null) {
        await _closeActiveVoWifiUssdSession(sendCancel: true);
      }
      final code = trimmed.isEmpty ? '*#100#' : trimmed;
      final res = await _sendVoWifiUssd(code);
      return _formatVoWifiUssdTelegramReply(labelCode: code, res: res);
    } catch (e) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return _TelegramReply(
        '🚨 USSD 执行失败：<code>${_escapeHtml(RemoteGatewayService._redactSensitiveText(e.toString()))}</code>',
      );
    }
  }

  Future<_TelegramReply> _handleTelegramVoWifiUssdCallbackReply({
    required String nonce,
    required String menuChoice,
  }) async {
    final active = _activeVoWifiUssd;
    if (active == null || active.isExpired) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return const _TelegramReply(
        '⏳ 该 USSD 交互菜单已超时结束，请重新发送 <code>/ussd</code> 查询。',
        keyboard: [
          [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
        ],
      );
    }
    if (!_constantTimeEquals(active.nonce, nonce)) {
      return const _TelegramReply('⚠️ USSD 会话凭证已更新，请在最新菜单面板操作。');
    }
    if (!_isVoWifiUssdRegistered()) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return const _TelegramReply(
        '⚠️ VoWiFi 通道已断开，无法继续回复 USSD 菜单。',
        keyboard: [
          [_TelegramButton('📶 拉起直连 VoWiFi', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    try {
      final res = await _continueVoWifiUssd(active.sessionId, menuChoice);
      return _formatVoWifiUssdTelegramReply(
        labelCode: '${active.initialCode} ➔ $menuChoice',
        res: res,
      );
    } catch (e) {
      await _closeActiveVoWifiUssdSession(sendCancel: false);
      return _TelegramReply(
        '🚨 USSD 菜单回复失败：<code>${_escapeHtml(RemoteGatewayService._redactSensitiveText(e.toString()))}</code>',
      );
    }
  }

  Future<_TelegramReply> _handleTelegramVoWifiUssdCallbackCancel(
    String nonce,
  ) async {
    final active = _activeVoWifiUssd;
    if (active != null && _constantTimeEquals(active.nonce, nonce)) {
      await _closeActiveVoWifiUssdSession(sendCancel: true);
    }
    return const _TelegramReply(
      '⚪ 已结束当前 VoWiFi USSD 交互会话。',
      keyboard: [
        [_TelegramButton('⬅️ 返回 VoWiFi 面板', 'cmd:vowifi', style: 'primary')],
      ],
    );
  }

  bool _isVoWifiMessagingReady() {
    final override = _voWifiSmsBackendOverride;
    if (override != null) return override.isReady();
    final svc = VoWifiSessionOwner.instance.activeService;
    return svc != null && svc.messagingReady;
  }

  Future<void> _dispatchVoWifiSms(String peer, String text) async {
    final override = _voWifiSmsBackendOverride;
    if (override != null) {
      await override.sendSms(peer, text);
      return;
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.messagingReady) {
      throw const RemoteGatewayException('vowifi_not_ready');
    }
    await svc.sendSms(peer, text);
  }

  String _generateShortHexNonce([int byteLength = 6]) {
    final rng = Random.secure();
    return List<String>.generate(
      byteLength,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<_TelegramReply> _handleTelegramVoWifiSms(String argument) async {
    final trimmed = argument.trim();
    final firstSpace = trimmed.indexOf(RegExp(r'\s+'));
    if (firstSpace <= 0) {
      return const _TelegramReply(
        '💬 <b>SimPilot · VoWiFi 命令行发信用法</b>\n'
        '<blockquote>💡 示例：<code>/vowifisms +447700900000 Hello</code></blockquote>',
      );
    }
    final peer = trimmed.substring(0, firstSpace).trim();
    final text = trimmed.substring(firstSpace).trim();
    if (peer.isEmpty || text.isEmpty) {
      return const _TelegramReply('💡 请提供目标号码与短信内容。');
    }
    if (text.length > 1000) {
      return const _TelegramReply('⚠️ 短信内容超出 1000 字符上限。');
    }
    if (!_isVoWifiMessagingReady()) {
      return const _TelegramReply(
        '⚠️ VoWiFi 尚未注册或短信通道未就绪，请先发送 <code>/vowifi on</code> 拉起连接。',
        keyboard: [
          [_TelegramButton('📶 拉起直连', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    final nonce = _generateShortHexNonce(6);
    _pendingVoWifiSms = _PendingVoWifiSms(
      nonce: nonce,
      peer: peer,
      text: text,
      expiresAt: DateTime.now().add(RemoteGatewayService.voWifiSmsConfirmTtl),
    );
    final preview = _shortAlias(text, maxLen: 158);
    return _TelegramReply(
      '💬 <b>SimPilot · VoWiFi 短信发送确认</b>\n'
      '<blockquote>📱 <b>目标号码：</b><code>${_escapeHtml(peer)}</code>\n'
      '📝 <b>短信内容：</b>${_escapeHtml(preview)}\n'
      '⏱️ <b>有效时间：</b><code>120 秒（防误触漫游扣费）</code></blockquote>',
      keyboard: [
        [
          _TelegramButton('✅ 确认发送', 'vwsms_ok:$nonce', style: 'danger'),
          const _TelegramButton('✖️ 取消', 'vwsms_no', style: 'primary'),
        ],
      ],
    );
  }

  Future<_TelegramReply> _confirmTelegramVoWifiSms(String suppliedNonce) async {
    final pending = _pendingVoWifiSms;
    if (pending == null || pending.isExpired) {
      _pendingVoWifiSms = null;
      return const _TelegramReply(
        '⚠️ 该短信确认请求已过期或已处理，请重新执行 <code>/vowifisms</code>。',
        keyboard: [
          [_TelegramButton('⬅️ 查看状态', 'cmd:vowifi', style: 'primary')],
        ],
      );
    }
    if (!_constantTimeEquals(pending.nonce, suppliedNonce)) {
      return const _TelegramReply('⚠️ 短信确认凭证不匹配，请使用最新确认面板。');
    }
    // Consume single-use token before awaiting I/O so double-taps cannot double-send.
    _pendingVoWifiSms = null;
    if (!_isVoWifiMessagingReady()) {
      return const _TelegramReply(
        '⚠️ VoWiFi 通道已断开，本次短信未发送。',
        keyboard: [
          [_TelegramButton('📶 拉起直连', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    await _dispatchVoWifiSms(pending.peer, pending.text);
    return _TelegramReply(
      '🟢 已通过 VoWiFi 提交短信至 <code>${_escapeHtml(pending.peer)}</code>。',
      keyboard: const [
        [_TelegramButton('⬅️ 查看状态', 'cmd:vowifi', style: 'primary')],
      ],
    );
  }

  Future<_TelegramReply> _handleTelegramKeepAliveDone(
    String selector, {
    String? dateArg,
  }) async {
    DateTime completedDate = DateTime.now();
    if (dateArg != null && dateArg.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(dateArg.trim());
      if (parsed == null) {
        return const _TelegramReply(
          '⚠️ 日期格式无效，请使用 YYYY-MM-DD，例如：<code>/keepalive done 2 2026-12-20</code>',
        );
      }
      completedDate = DateTime(parsed.year, parsed.month, parsed.day);
    }
    final profiles = await _profiles.listProfiles();
    final target = _resolveProfileSelector(profiles, selector);
    final rules = await _loadKeepAliveRules();
    final targetKey = RemoteGatewayService._normalizeKeepAliveIccid(target.iccid);
    final ruleIdx = rules.indexWhere(
      (r) => RemoteGatewayService._normalizeKeepAliveIccid(r.iccid) == targetKey,
    );
    final existingLedger = await CardLedgerService()
        .getLedger(target.iccid)
        .catchError((Object _) => null);
    final cycleDays =
        (ruleIdx >= 0 ? rules[ruleIdx].intervalDays : null) ??
        existingLedger?.cycleDays ??
        90;
    final oldExpiry = existingLedger?.nextExpiry ??
        (ruleIdx >= 0
            ? DateTime.fromMillisecondsSinceEpoch(
                rules[ruleIdx].nextRunEpochMillis,
              )
            : null);
    final nextExpiry = CardLedgerService.computeNextExpiry(
      currentExpiry: oldExpiry,
      cycleDays: cycleDays,
      fromToday: true,
      now: completedDate,
    );
    final anchorMs = CardLedgerService.cronAnchorMsForExpiry(
      nextExpiry,
      cycleDays,
    );
    if (ruleIdx >= 0) {
      rules[ruleIdx] = rules[ruleIdx].copyWith(
        alias: target.alias,
        lastRunEpochMillis: anchorMs,
      );
      await _saveKeepAliveRules(rules);
    }
    try {
      if (existingLedger != null) {
        await CardLedgerService().markKeepAliveDone(
          target.iccid,
          fromToday: true,
          now: completedDate,
        );
      } else {
        await CardLedgerService().upsertLedger(
          ProfileLedgerEntry(
            iccid: target.iccid,
            displayLabel: target.alias,
            cycleDays: cycleDays,
            lastKeepaliveMs: completedDate.millisecondsSinceEpoch,
            nextExpiryMs: nextExpiry.millisecondsSinceEpoch,
            keepaliveMethod: '手动/提前完成顺延',
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    } catch (_) {}

    final doneStr =
        '${completedDate.year}-${completedDate.month.toString().padLeft(2, '0')}-${completedDate.day.toString().padLeft(2, '0')}';
    final nextStr =
        '${nextExpiry.year}-${nextExpiry.month.toString().padLeft(2, '0')}-${nextExpiry.day.toString().padLeft(2, '0')}';
    final deltaDays = oldExpiry == null
        ? null
        : DateTime(nextExpiry.year, nextExpiry.month, nextExpiry.day)
              .difference(
                DateTime(oldExpiry.year, oldExpiry.month, oldExpiry.day),
              )
              .inDays;
    final shiftText = (deltaDays != null && deltaDays > 0)
        ? ' <i>(较原截止日顺延 +$deltaDays 天)</i>'
        : '';
    return await _buildKeepAliveReply(
      prefixHeader:
          '✅ 已记录【<b>${_escapeHtml(target.alias)}</b>】于 <code>$doneStr</code> 完成保号，按 <code>$cycleDays</code> 天周期顺延至 <code>$nextStr</code>$shiftText。',
    );
  }

  Future<_TelegramReply> _handleTelegramKeepAliveSms(String iccidQuery) async {
    final norm = CardLedgerService.normalizeIccid(iccidQuery);
    final ledgers = await CardLedgerService().listLedgers();
    ProfileLedgerEntry? target;
    for (final e in ledgers) {
      if (e.iccid == norm ||
          e.iccid.endsWith(norm) ||
          (e.displayLabel?.toLowerCase().contains(iccidQuery.toLowerCase()) ??
              false)) {
        target = e;
        break;
      }
    }
    if (target == null) {
      return _TelegramReply('⚠️ 在保号账本中未找到匹配「${_escapeHtml(iccidQuery)}」的卡片。');
    }
    final peer = target.keepaliveSmsPeer?.trim() ?? '';
    final body = (target.keepaliveSmsBody?.trim().isNotEmpty ?? false)
        ? target.keepaliveSmsBody!.trim()
        : 'Keep alive';
    if (peer.isEmpty) {
      return _TelegramReply(
        '⚠️ 卡片「${_escapeHtml(target.displayLabel ?? target.iccid)}」尚未在保号账本中配置保号短信接收号码。',
      );
    }
    final svc = VoWifiSessionOwner.instance.activeService;
    if (svc == null || !svc.messagingReady) {
      return const _TelegramReply(
        '⚠️ VoWiFi 未就绪，请先发送 <code>/vowifi on</code> 连接后再执行该命令。',
        keyboard: [
          [_TelegramButton('📶 拉起直连 VoWiFi', 'cmd:vowifi_on', style: 'success')],
        ],
      );
    }
    await svc.sendSms(peer, body);
    final updated = await CardLedgerService().markKeepAliveDone(
      target.iccid,
      fromToday: true,
    );
    if (updated?.nextExpiry != null) {
      final cycle = updated!.cycleDays ?? target.cycleDays ?? 180;
      await stampCronKeepAliveRunByIccid(
        target.iccid,
        runAtMs: CardLedgerService.cronAnchorMsForExpiry(
          updated.nextExpiry!,
          cycle,
        ),
        intervalDays: cycle,
      );
    }
    final nextStr = updated?.nextExpiry == null
        ? '已更新'
        : '${updated!.nextExpiry!.year}-${updated.nextExpiry!.month.toString().padLeft(2, '0')}-${updated.nextExpiry!.day.toString().padLeft(2, '0')}';
    return _TelegramReply(
      '✅ 已通过 VoWiFi 向 <code>${_escapeHtml(peer)}</code> 提交保号短信，并将「<b>${_escapeHtml(target.displayLabel ?? target.iccid)}</b>」下次到期日顺延至 <code>$nextStr</code>。',
      keyboard: const [
        [_TelegramButton('📒 查看保号账本', 'cmd:ledger', style: 'primary')],
      ],
    );
  }

  Future<_TelegramReply> _buildKeepAliveCardPanelReply(String rawSlot) async {
    final slot = int.tryParse(rawSlot.trim());
    final rawProfiles = await _profiles.listProfiles();
    if (slot == null || slot < 1 || slot > rawProfiles.length) {
      return await _buildKeepAliveReply(prefixHeader: '⚠️ 未找到对应卡位，已刷新保号列表：');
    }
    final target = rawProfiles[slot - 1];
    final normKey = RemoteGatewayService._normalizeKeepAliveIccid(target.iccid);
    final rules = await _loadKeepAliveRules();
    final rule = rules
        .where((r) => RemoteGatewayService._normalizeKeepAliveIccid(r.iccid) == normKey)
        .firstOrNull;
    ProfileLedgerEntry? ledger;
    try {
      ledger = await CardLedgerService().getLedger(target.iccid);
    } catch (_) {}

    final iso = _isoForProfile(target.alias, target.iccid);
    final flag = _flagForIso(iso);
    final safeName = _escapeHtml(target.alias);
    final safeSuffix = _escapeHtml(RemoteGatewayService._suffix(target.iccid));
    final buf = StringBuffer()
      ..writeln('⏱️ <b>SimPilot · 单卡保号周期</b>  <code>#$slot $flag</code>')
      ..writeln('<blockquote>')
      ..writeln('💳 <b>目标卡片：</b>$flag <b>【$safeName】</b> <code>··$safeSuffix</code>');
    if (rule != null) {
      final nextDate = DateTime.fromMillisecondsSinceEpoch(rule.nextRunEpochMillis)
          .toIso8601String()
          .substring(0, 10);
      buf.writeln('🟢 <b>自动切卡：</b><code>✅ 每 ${rule.intervalDays} 天</code> 驻网 <code>${rule.dwellSeconds ~/ 60}m</code> · 下次 <code>$nextDate</code>');
    } else {
      buf.writeln('⚪ <b>自动切卡：</b><code>⚪ 未开启</code>');
    }
    if (ledger != null) {
      final exp = ledger.nextExpiry?.toIso8601String().substring(0, 10) ?? '未设';
      final bal = ledger.balance != null
          ? ' · 余额 <code>${_escapeHtml(ledger.currency)} ${ledger.balance!.toStringAsFixed(2)}</code>'
          : '';
      buf.writeln('📒 <b>保号账本：</b>周期 <code>${ledger.cycleDays ?? '—'}d</code> · 到期 <code>$exp</code>$bal');
    }
    buf
      ..writeln('</blockquote>')
      ..write('💡 <i>翡翠绿高亮按钮为当前已生效周期，点击一键切换或立即驻网顺延：</i>');

    final customLedgerDays = ledger?.cycleDays;
    final hasCustomDays =
        customLedgerDays != null &&
        customLedgerDays > 0 &&
        customLedgerDays != 90 &&
        customLedgerDays != 180 &&
        customLedgerDays != 360;

    final rows = <List<_TelegramButton>>[
      [
        _TelegramButton(
          rule?.intervalDays == 90 ? '✅ 90天' : '⏱️ 90天',
          'ka_set:$slot:90',
          style: rule?.intervalDays == 90 ? 'success' : null,
        ),
        _TelegramButton(
          rule?.intervalDays == 180 ? '✅ 180天' : '⏱️ 180天',
          'ka_set:$slot:180',
          style: rule?.intervalDays == 180 ? 'success' : null,
        ),
        _TelegramButton(
          rule?.intervalDays == 360 ? '✅ 360天' : '⏱️ 360天',
          'ka_set:$slot:360',
          style: rule?.intervalDays == 360 ? 'success' : null,
        ),
      ],
      if (hasCustomDays)
        [
          _TelegramButton(
            rule?.intervalDays == customLedgerDays
                ? '✅ 账本 $customLedgerDays天'
                : '📒 按账本 $customLedgerDays天',
            'ka_set:$slot:$customLedgerDays',
            style: rule?.intervalDays == customLedgerDays ? 'success' : null,
          ),
        ],
      [
        _TelegramButton('⚡ 立即驻网 3m', 'ka_now:$slot', style: 'primary'),
        _TelegramButton('📅 今日已保号', 'ka_done:$slot', style: 'success'),
      ],
      [
        if (rule != null)
          _TelegramButton('🛑 关闭保号', 'ka_off:$slot', style: 'danger')
        else
          _TelegramButton('⚪ 保号未开', 'ka_off:$slot'),
        const _TelegramButton('⬅️ 返回列表', 'cmd:keepalive'),
      ],
      _primaryNavRow('vault'),
    ];
    return _TelegramReply(buf.toString(), keyboard: rows);
  }

  Future<_TelegramReply> _buildKeepAliveReply({String? prefixHeader}) async {
    final rawProfiles = await _profiles.listProfiles();
    final rules = await _loadKeepAliveRules();
    final ledgerByIccid = <String, ProfileLedgerEntry>{};
    try {
      final ledgers = await CardLedgerService().listLedgers();
      for (final l in ledgers) {
        ledgerByIccid[RemoteGatewayService._normalizeKeepAliveIccid(l.iccid)] = l;
      }
    } catch (_) {
      // Headless unit tests without SQLite safely skip ledger enrichment.
    }
    RemoteReaderEntry? activeEstkChip;
    RemoteReaderEntry? otherEstkChip;
    try {
      final readers = await _profiles.listReaders();
      final estkEntries = readers
          .where((r) => r.id.toLowerCase().startsWith('estk:'))
          .toList();
      if (estkEntries.length >= 2) {
        activeEstkChip = estkEntries.where((r) => r.selected).firstOrNull;
        otherEstkChip = estkEntries.where((r) => !r.selected).firstOrNull;
      }
    } catch (_) {}
    final buffer = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      buffer.writeln(prefixHeader);
      buffer.writeln();
    }
    final activePill = rules.isNotEmpty
        ? '<code>🟢 ${rules.length} 条生效</code>'
        : '<code>⚪ 0 条生效</code>';
    buffer.writeln('⏱️ <b>SimPilot · 自动保号</b>  $activePill');
    buffer.writeln('<blockquote>');
    if (_profiles.selectedReaderId != null) {
      final chipSuffix =
          activeEstkChip != null ? ' · ${activeEstkChip.name}' : '';
      final clippedChannel = _clipDisplay(
        '${_profiles.selectedReaderId}$chipSuffix',
        maxUnits: 36,
      );
      buffer.writeln(
        '💳 <b>当前通道：</b><code>${_escapeHtml(clippedChannel)}</code>',
      );
    }
    buffer.writeln('🛡️ <b>巡航策略：</b><i>到期自动跨芯片驻网 3m 后切回主卡</i>');
    buffer.writeln('</blockquote>');

    const maxButtonProfiles = 40;
    final useTwoColKa = rawProfiles.length <= 12;
    final kaCardBudget = useTwoColKa ? 14 : 11;
    _TelegramButton? activeKaHeroButton;
    final gridButtons = <_TelegramButton>[];
    final currentIccids = <String>{};
    for (var i = 0; i < rawProfiles.length; i++) {
      final p = rawProfiles[i];
      final normKey = RemoteGatewayService._normalizeKeepAliveIccid(p.iccid);
      currentIccids.add(normKey);
      final rule = rules
          .where((r) => RemoteGatewayService._normalizeKeepAliveIccid(r.iccid) == normKey)
          .firstOrNull;
      final ledger = ledgerByIccid[normKey];
      final balanceSuffix = ledger?.balance != null
          ? ' · <code>${_escapeHtml(ledger!.currency)} ${ledger.balance!.toStringAsFixed(2)}</code>'
          : '';
      final flag = _flagForProfile(p.alias, p.iccid);
      final safeAlias = _escapeHtml(_clipDisplay(p.alias, maxUnits: 16));
      final safeSuffix = _escapeHtml(RemoteGatewayService._suffix(p.iccid));
      final idxLabel = (i + 1).toString().padLeft(2, '0');
      final dueDays = ledger?.daysUntilExpiry();
      final dueAlert = dueDays != null && dueDays <= 7
          ? (dueDays < 0 ? ' <code>🔴逾期${-dueDays}d</code>' : ' <code>⚠️剩${dueDays}d</code>')
          : '';
      if (rule != null) {
        final nextDate = DateTime.fromMillisecondsSinceEpoch(rule.nextRunEpochMillis)
            .toIso8601String()
            .substring(0, 10);
        buffer
          ..writeln(
            '<code>$idxLabel</code> 🟢 $flag <b>【$safeAlias】</b>  <code>··$safeSuffix</code>',
          )
          ..writeln(
            '    ↳ <code>✅${rule.intervalDays}d</code> · <code>$nextDate</code>$dueAlert$balanceSuffix',
          );
      } else if (ledger != null && ledger.cycleDays != null) {
        final ledgerDays = ledger.cycleDays!.clamp(1, 365);
        final nextStr = ledger.nextExpiry != null
            ? ' · <code>${ledger.nextExpiry!.toIso8601String().substring(0, 10)}</code>'
            : '';
        buffer
          ..writeln(
            '<code>$idxLabel</code> 📒 $flag <b>$safeAlias</b>  <code>··$safeSuffix</code>',
          )
          ..writeln(
            '    ↳ <code>${ledgerDays}d</code>$nextStr$dueAlert$balanceSuffix',
          );
      } else {
        buffer.writeln(
          '<code>$idxLabel</code> $flag <b>$safeAlias</b>  <code>··$safeSuffix</code> <i>(未开启)</i>',
        );
        final extraTail = '$dueAlert$balanceSuffix'.trim().replaceFirst(
          RegExp(r'^·\s*'),
          '',
        );
        if (extraTail.isNotEmpty) {
          buffer.writeln('    ↳ $extraTail');
        }
      }

      if (i < maxButtonProfiles) {
        if (p.enabled) {
          final statusSuffix = rule != null ? '${rule.intervalDays}d' : '驻网';
          activeKaHeroButton = _TelegramButton(
            '🟢 #${i + 1} $flag ${_clipDisplay(p.alias, maxUnits: 10)} · $statusSuffix ▸ 保号',
            'ka_panel:${i + 1}',
            style: 'success',
          );
        } else if (rule != null) {
          gridButtons.add(
            _TelegramButton(
              _buttonWithClippedLabel('✅#${i + 1} ', p.alias, totalMaxUnits: kaCardBudget),
              'ka_panel:${i + 1}',
              style: 'success',
            ),
          );
        } else if (ledger != null && ledger.cycleDays != null) {
          gridButtons.add(
            _TelegramButton(
              _buttonWithClippedLabel('📒#${i + 1} ', p.alias, totalMaxUnits: kaCardBudget),
              'ka_panel:${i + 1}',
            ),
          );
        } else {
          final pfx = useTwoColKa ? '$flag#${i + 1} ' : '#${i + 1} ';
          gridButtons.add(
            _TelegramButton(
              _buttonWithClippedLabel(pfx, p.alias, totalMaxUnits: kaCardBudget),
              'ka_panel:${i + 1}',
            ),
          );
        }
      }
    }
    if (rawProfiles.length > maxButtonProfiles) {
      buffer.writeln(
        '\n⚠️ 快捷按钮仅展示前 $maxButtonProfiles 个卡位，更多卡位请发 <code>/keepalive &lt;序号&gt; &lt;天数&gt;</code> 设置。',
      );
    }
    final otherRules = rules
        .where((r) => !currentIccids.contains(RemoteGatewayService._normalizeKeepAliveIccid(r.iccid)))
        .toList();
    if (otherRules.isNotEmpty) {
      buffer.writeln('\n<blockquote><b>🔀 其他芯片 / 卡槽已生效保号规则</b>');
      for (final r in otherRules) {
        final nextDate = DateTime.fromMillisecondsSinceEpoch(r.nextRunEpochMillis)
            .toIso8601String()
            .substring(0, 10);
        final where = r.chipSelector != null
            ? RemoteGatewayService._chipDisplayLabel(r.chipSelector)
            : (r.readerId ?? '其他芯片/卡槽');
        final flag = _flagForProfile(r.alias, r.iccid);
        final clippedOther = _clipDisplay(r.alias, maxUnits: 18);
        final clippedWhere = _clipDisplay(where, maxUnits: 14);
        buffer
          ..writeln(
            '🟢 $flag <b>${_escapeHtml(clippedOther)}</b> <i>(${_escapeHtml(clippedWhere)})</i>',
          )
          ..writeln(
            '    ↳ <code>✅${r.intervalDays}d</code> · <code>$nextDate</code>',
          );
      }
      buffer.writeln('</blockquote>');
    }
    buffer
      ..writeln('\n<blockquote expandable>💡 <i>绿键已开保号 · 点卡片设周期</i>')
      ..writeln('⏱️ <b>预设周期：</b>支持一键切换 <code>90天</code> / <code>180天</code> / <code>360天</code> 驻网')
      ..write('📅 <b>手动同步：</b>支持「立即驻网 3m」与「今日已保号顺延」</blockquote>');

    final rows = <List<_TelegramButton>>[
      _vaultSubTabRow('keepalive'),
      if (activeKaHeroButton != null) [activeKaHeroButton],
    ];
    final kaCols = useTwoColKa ? 2 : 3;
    for (var k = 0; k < gridButtons.length; k += kaCols) {
      rows.add(gridButtons.sublist(k, min(k + kaCols, gridButtons.length)));
    }
    if (otherEstkChip != null) {
      rows.add([
        _TelegramButton(
          '🔀 切至 ${_shortChipCode(otherEstkChip)} 保号列表',
          'ka_chip:${otherEstkChip.id}',
        ),
      ]);
    }
    rows.add(_primaryNavRow('vault'));
    return _TelegramReply(buffer.toString().trimRight(), keyboard: rows);
  }

  Future<_TelegramReply> _buildReadersReply({String? prefixHeader}) async {
    final readers = await _profiles.listReaders();
    final buffer = StringBuffer();
    if (prefixHeader != null && prefixHeader.isNotEmpty) {
      buffer.writeln(prefixHeader);
      buffer.writeln();
    }
    buffer.writeln('💳 <b>SimPilot · 卡槽与双芯片</b>  <code>${readers.length} 通道</code>');
    final rows = <List<_TelegramButton>>[];
    if (readers.isEmpty) {
      buffer.writeln('<blockquote>⚠️ 当前未检测到可用物理卡槽或外接读卡器。</blockquote>');
    } else {
      buffer.writeln('<blockquote>');
      for (var i = 0; i < readers.length; i++) {
        final r = readers[i];
        final idxLabel = (i + 1).toString().padLeft(2, '0');
        if (r.selected) {
          buffer.writeln(
            '<code>$idxLabel</code> 🟢 <b>【当前选中】${_escapeHtml(r.name)}</b>  <code>${_escapeHtml(r.id)}</code>',
          );
          rows.add([
            _TelegramButton(
              '✅ 当前 · ${_clipDisplay(r.name, maxUnits: 14)}',
              'cmd:list',
              style: 'success',
            ),
          ]);
        } else {
          buffer.writeln(
            '<code>$idxLabel</code> ⚪ <b>${_escapeHtml(r.name)}</b>  <code>${_escapeHtml(r.id)}</code>',
          );
          final selector = r.id.toLowerCase().startsWith('estk:')
              ? r.id
              : '${i + 1}';
          rows.add([
            _TelegramButton(
              '🔀 切至 #${i + 1} ${_clipDisplay(r.name, maxUnits: 14)}',
              'reader:$selector',
            ),
          ]);
        }
      }
      buffer.write('</blockquote>');
    }
    await PhysicalSimSlotService.instance.refresh(silent: true);
    final physSlots = PhysicalSimSlotService.instance.slots.where((s) {
      if (!s.cardPresent || s.isEuicc) return false;
      if (PhysicalSimSlotService.instance.isKnownEuiccSlot(s.slotIndex)) {
        return false;
      }
      final omapiReaderId = 'omapi:SIM${s.slotIndex + 1}';
      final persistedEid = AppSettings().getPersistedEid(omapiReaderId);
      return persistedEid == null || persistedEid.isEmpty;
    }).toList();
    final physCaps = PhysicalSimSlotService.instance.capabilities;
    final tempPhys = PhysicalSimSlotService.instance.tempSession;
    if (physSlots.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('<blockquote>📱 <b>内置普通实体 SIM 卡槽</b>');
      for (final s in physSlots) {
        final stateTag = (tempPhys != null && tempPhys.slotIndex == s.slotIndex)
            ? '⏳5分接码'
            : (!s.enabled
                ? '⚪已停用'
                : (s.isInService ? '🟢驻网中' : '🟡搜网中'));
        final plmnPart = s.plmnLabel != null
            ? '${s.resolvedCountryIso}·${s.plmnLabel}'
            : s.resolvedCountryIso;
        buffer.writeln(
          '• <code>${_escapeHtml(s.slotLabel)}</code> <b>${_escapeHtml(_clipDisplay(s.effectiveCarrierTitle, maxUnits: 14))}</b> <code>${_escapeHtml(plmnPart)}</code> $stateTag',
        );
        if (physCaps.canDirectToggle) {
          final n = s.slotIndex + 1;
          if (!s.enabled) {
            rows.add([
              _TelegramButton('⚡ SIM$n 接码', 'pslot_tmp:${s.slotIndex}'),
              _TelegramButton('🔌 开启 SIM$n', 'pslot_on:${s.slotIndex}'),
            ]);
          } else {
            rows.add([
              _TelegramButton('⏹️ 关闭 SIM$n', 'pslot_off:${s.slotIndex}'),
            ]);
          }
        }
      }
      buffer.write('</blockquote>');
    }
    rows.add(const [
      _TelegramButton('⬅️ 返回卡片矩阵', 'cmd:list', style: 'primary'),
      _TelegramButton('🔄 刷新通道', 'cmd:readers'),
    ]);
    rows.add(_primaryNavRow('cards'));
    return _TelegramReply(buffer.toString().trimRight(), keyboard: rows);
  }

  Future<_TelegramReply> _buildGuardReply({String? header}) async {
    final settings = AppSettings();
    final session = _session ?? await _loadSession();
    final caps = await _dataGuard.capabilities();
    final capabilityText = caps.canEnforce
        ? '<code>🟢 可用</code>${[
            if (caps.telephonyApis) '特权 API',
            if (caps.root) 'Root',
          ].map((e) => ' <code>$e</code>').join()}'
        : '<code>🟡 不可用</code> <i>(需特权 API 或 Root，否则请手动关闭系统数据漫游)</i>';
    final lastError = _lastGuardResult?.error == null
        ? ''
        : ' (${_escapeHtml(_lastGuardResult!.error!)})';
    final badge = settings.dataGuardEnabled ? '🟢 已布防' : '⚪ 已关闭';
    final lines = <String>[
      if (header != null && header.isNotEmpty) ...[header, ''],
      '🛡️ <b>SimPilot · 流量卫士</b>  <code>$badge</code>',
      '<blockquote>'
          '🔒 <b>自动断流：</b>${settings.dataGuardEnabled ? '<code>🟢 已启用</code>' : '<code>⚪ 已关闭</code>'}\n'
          '🔄 <b>回主卡还原：</b>${settings.dataGuardRestoreOnRevert ? '<code>🟢 开启</code> <i>(按切卡前状态还原)</i>' : '<code>⚪ 关闭</code>'}\n'
          '⚡ <b>当前会话：</b>${session == null ? '<i>无临时会话</i>' : (session.guardEnforced ? '<code>🟢 已锁定订阅 ${session.guardSubscriptionId}</code>' : '<code>⚪ 未锁定</code>')}'
          '</blockquote>',
      '<blockquote>'
          '⚙️ <b>强制能力：</b>$capabilityText'
          '${_lastGuardResult != null ? '\n📊 <b>最近执行：</b>${_lastGuardResult!.enforced ? '🟢 已锁定移动数据 (${_lastGuardResult!.viaApi ? '特权 API' : 'Root'})' : '🟡 未强制$lastError'}' : ''}'
          '</blockquote>',
    ];
    return _TelegramReply(
      lines.join('\n'),
      keyboard: [
        _linkageSubTabRow('guard'),
        [
          _TelegramButton(
            settings.dataGuardEnabled ? '✅ 卫士已开' : '⚪ 卫士已关',
            'cmd:guard_toggle',
            style: settings.dataGuardEnabled ? 'success' : null,
          ),
          const _TelegramButton('🔒 锁定数据', 'cmd:guard_now', style: 'primary'),
        ],
        [
          _TelegramButton(
            settings.dataGuardRestoreOnRevert
                ? '✅ 回主卡自动还原数据：开'
                : '⚪ 回主卡自动还原数据：关',
            'cmd:guard_restore_toggle',
            style: settings.dataGuardRestoreOnRevert ? 'success' : null,
          ),
        ],
        _primaryNavRow('linkage'),
      ],
    );
  }

  /// Turns mobile data off right now, for the session's subscription when one is
  /// known, otherwise for the only active subscription.
  Future<String> _applyGuardNow() async {
    final session = _session ?? await _loadSession();
    var subId = session?.guardSubscriptionId ?? -1;
    if (subId < 0) {
      await _refreshCachedNetworkSnapshot();
      subId = (_networkStatus?.subscriptions ?? const <NetworkStatusSubscription>[])
          .map((s) => s.subscriptionId)
          .firstWhere((id) => id >= 0, orElse: () => -1);
    }
    if (subId < 0) {
      return '⚠️ 未找到可用订阅（无 SIM 或基带未上报），无法锁定移动数据。';
    }
    final result = await _dataGuard.lockdown(subId);
    _lastGuardResult = result;
    if (result.enforced) {
      return '🟢 已锁定关闭订阅 <code>$subId</code> 的移动数据'
          '（${result.viaApi ? '特权 API' : 'Root'}）。'
          '${result.before?.roamingEnabled == true ? '数据漫游已同步关闭。' : ''}';
    }
    return '⚠️ 未能自动关闭移动数据：'
        '${_escapeHtml(result.error ?? '当前构建无强制权限，请在系统设置中关闭数据漫游')}。';
  }

  /// `/location` shows the state; `/location <lat> <lng> [名称]` or
  /// `/location <lat>,<lng>[,<名称>]` injects.
  Future<_TelegramReply> _buildLocationReply(
    String argument, {
    String? header,
  }) async {
    final settings = AppSettings();
    if (argument.isEmpty) {
      final st = await locationStatus();
      final injecting = st['injecting'] == true;
      final lat = st['latitude'];
      final lng = st['longitude'];
      final label = st['label'];
      final providers = (st['providers'] as List<Object?>?) ?? const [];
      final safeProviders = providers.isEmpty
          ? '<i>无 (未激活测试 Provider)</i>'
          : '<code>${_escapeHtml(providers.join(' / '))}</code>';
      final safeLabel = label is String && label.isNotEmpty
          ? ' · <b>${_escapeHtml(label)}</b>'
          : '';
      final modeCode = '${st['mode'] ?? settings.mockLocationMode}';
      final modeDisplay = modeCode == 'shizuku' ? 'Shizuku' : '系统模拟';
      final badge = injecting ? '🟢 注入中' : '⚪ 真实GPS';
      final lines = <String>[
        if (header != null && header.isNotEmpty) ...[header, ''],
        '📍 <b>SimPilot · 虚拟定位</b>  <code>$badge</code>',
        '<blockquote>'
            '🛰️ <b>注入状态：</b>${injecting ? '<code>🟢 正在注入</code>$safeLabel' : '<code>⚪ 未注入</code>'}\n'
            '${injecting && lat is num && lng is num ? '🧭 <b>当前坐标：</b><code>${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}</code>\n' : ''}'
            '⚙️ <b>生效通道：</b>$safeProviders · <code>$modeDisplay</code>\n'
            '🛡️ <b>权限检测：</b><code>${st['isMockApp'] == true ? '🟢' : '⚪'} 模拟应用</code>  <code>${st['isShizukuAvailable'] == true ? '🟢' : '⚪'} Shizuku</code>\n'
            '🔀 <b>切卡策略：</b><code>${settings.mockLocationLinkageEnabled ? '🟢 自动注入' : '⚪ 关闭'}</code>  <code>${settings.mockLocationAutoRestore ? '🟢 回主卡恢复' : '⚪ 不恢复'}</code>'
            '</blockquote>',
        '💡 <i>发送</i> <code>/location 22.3193 114.1694 香港尖沙咀</code> <i>或点城市一键注入：</i>',
      ];
      bool isCity(String keyword) => injecting && '$label'.contains(keyword);
      return _TelegramReply(
        lines.join('\n'),
        keyboard: [
          _linkageSubTabRow('location'),
          [
            _TelegramButton(
              settings.mockLocationLinkageEnabled ? '✅ 切卡定位：开' : '⚪ 切卡定位：关',
              'cmd:location_link_toggle',
              style: settings.mockLocationLinkageEnabled ? 'success' : null,
            ),
            _TelegramButton(
              settings.mockLocationAutoRestore ? '✅ 回卡恢复：开' : '⚪ 回卡恢复：关',
              'cmd:location_restore_toggle',
              style: settings.mockLocationAutoRestore ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              isCity('香港') ? '✅ 🇭🇰 香港' : '🇭🇰 香港尖沙咀',
              'loc_preset:hk',
              style: isCity('香港') ? 'success' : null,
            ),
            _TelegramButton(
              isCity('伦敦') ? '✅ 🇬🇧 伦敦' : '🇬🇧 英国伦敦',
              'loc_preset:uk',
              style: isCity('伦敦') ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              isCity('新加坡') ? '✅ 🇸🇬 新加坡' : '🇸🇬 新加坡',
              'loc_preset:sg',
              style: isCity('新加坡') ? 'success' : null,
            ),
            _TelegramButton(
              isCity('纽约') ? '✅ 🇺🇸 纽约' : '🇺🇸 美国纽约',
              'loc_preset:us',
              style: isCity('纽约') ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              isCity('东京') ? '✅ 🇯🇵 东京' : '🇯🇵 日本东京',
              'loc_preset:jp',
              style: isCity('东京') ? 'success' : null,
            ),
            _TelegramButton(
              isCity('法兰克福') ? '✅ 🇩🇪 法兰克福' : '🇩🇪 法兰克福',
              'loc_preset:de',
              style: isCity('法兰克福') ? 'success' : null,
            ),
          ],
          [
            _TelegramButton(
              '⚙️ 通道 · $modeDisplay',
              'cmd:location_mode_toggle',
              style: 'primary',
            ),
            if (injecting)
              const _TelegramButton('🛑 停止虚拟定位', 'cmd:location_stop', style: 'danger')
            else
              const _TelegramButton('🔄 刷新定位状态', 'cmd:location'),
          ],
          _primaryNavRow('linkage'),
        ],
      );
    }

    // Accept both "lat lng name" and "lat,lng,name".
    final parts = argument
        .replaceAll(',', ' ')
        .split(RegExp(r'\s+'))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    if (parts.length < 2) {
      return const _TelegramReply(
        '💡 用法：<code>/location &lt;纬度&gt; &lt;经度&gt; [地点名称]</code>\n'
        '示例：<code>/location 22.3193 114.1694 香港尖沙咀</code>',
      );
    }
    final lat = double.tryParse(parts[0]);
    final lng = double.tryParse(parts[1]);
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return const _TelegramReply(
        '⚠️ 经纬度必须是数字，例如 <code>/location 22.3193 114.1694</code>',
      );
    }
    if (lat < -90 || lat > 90) {
      return const _TelegramReply('⚠️ 纬度必须在 -90 到 90 之间。');
    }
    if (lng < -180 || lng > 180) {
      return const _TelegramReply('⚠️ 经度必须在 -180 到 180 之间。');
    }
    final label = parts.length > 2 ? parts.sublist(2).join(' ') : '远程指定位置';
    final ok = await applyManualLocation(
      latitude: lat,
      longitude: lng,
      label: label,
    );
    if (!ok) {
      return _TelegramReply(
        '🚨 <b>SimPilot · 虚拟定位注入失败</b>\n'
        '<blockquote>⚠️ 系统尚未授予模拟位置权限，且未检测到可用 Shizuku。\n'
        '<i>请前往「开发者选项 → 选择模拟位置信息应用」选择 SimPilot，或启动授权 Shizuku。</i></blockquote>',
        keyboard: [
          _linkageSubTabRow('location'),
          const [
            _TelegramButton('⬅️ 返回虚拟定位面板', 'cmd:location', style: 'primary'),
          ],
          _primaryNavRow('linkage'),
        ],
      );
    }
    await settings.setLastMockLocationRule('$lat, $lng, $label');
    return await _buildLocationReply(
      '',
      header:
          '🟢 已注入虚拟定位：<b>${_escapeHtml(label)}</b>（<code>${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}</code>）',
    );
  }

  Future<_TelegramReply> _selectProxyGroupByIndex(String rawIdx) async {
    final idx = int.tryParse(rawIdx);
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final groups = await _proxyLinkage.getSelectorGroups().catchError(
      (Object _) => const <ProxyGroupInfo>[],
    );
    if (idx == null || idx < 1 || idx > groups.length) {
      return await _buildProxyReply(header: '⚠️ 策略组序号无效，已刷新列表。');
    }
    final chosen = groups[idx - 1].name;
    await settings.setProxyTargetGroup(chosen);
    return await _buildProxyReply(
      page: 0,
      header: '✅ 目标策略组已切换为：<code>${_escapeHtml(chosen)}</code>',
    );
  }

  Future<_TelegramReply> _buildProxyReply({
    String? header,
    int page = 0,
  }) async {
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final conn = await _proxyLinkage.testConnection();
    final groups = conn.alive
        ? await _proxyLinkage.getSelectorGroups()
        : const <ProxyGroupInfo>[];
    final group = groups
        .where((g) => g.name == settings.proxyTargetGroup)
        .firstOrNull;
    final current = group?.now ??
        (conn.alive
            ? await _proxyLinkage.getCurrentNode(settings.proxyTargetGroup)
            : null);
    final connectionText = conn.alive
        ? '<code>🟢 ${_escapeHtml(conn.version ?? '已连接')}</code>'
        : (conn.error?.contains('unauthorized') == true
            ? '<code>🔴 未连接 (Secret 校验失败)</code>'
            : '<code>⚪ 未连接</code> <i>(请确认 FlClash / Mihomo 外部控制已开启)</i>');
    final curFlag = current != null && current.isNotEmpty
        ? '${_flagForProxyNode(current)} '
        : '';
    final linkedFlag = _lastLinkedProxyNode != null
        ? '${_flagForProxyNode(_lastLinkedProxyNode!)} '
        : '';
    final lines = <String>[
      if (header != null && header.isNotEmpty) ...[header, ''],
      '🌐 <b>SimPilot · 代理联动</b>  <code>${conn.alive ? '🟢' : '⚪'} ${_escapeHtml(_clipDisplay(settings.proxyTargetGroup, maxUnits: 10))}</code>',
      '<blockquote>'
          '🔀 <b>切卡策略：</b><code>${settings.proxyLinkageEnabled ? '🟢 自动联动' : '⚪ 已关闭'}</code>  <code>${settings.proxyAutoRestore ? '🟢 回主卡还原' : '⚪ 不还原'}</code>\n'
          '🔌 <b>控制器：</b><code>${_escapeHtml(settings.proxyControllerUrl)}</code> $connectionText\n'
          '🗂️ <b>目标策略组：</b><code>${_escapeHtml(settings.proxyTargetGroup)}</code>'
          '${conn.alive && group == null ? ' <i>(未找到该组)</i>' : ''}'
          '${current != null && current.isNotEmpty ? '\n🚀 <b>当前出口节点：</b>$curFlag<b>【${_escapeHtml(current)}】</b>' : ''}'
          '${_lastLinkedProxyNode != null ? '\n⚡ <b>会话联动节点：</b>$linkedFlag<b>${_escapeHtml(_lastLinkedProxyNode!)}</b>' : ''}'
          '</blockquote>',
    ];

    final groupRows = <List<_TelegramButton>>[];
    if (groups.length > 1) {
      final grpBtns = <_TelegramButton>[];
      for (var i = 0; i < min(6, groups.length); i++) {
        final g = groups[i];
        final isTarget = g.name == settings.proxyTargetGroup;
        grpBtns.add(
          _TelegramButton(
            _buttonWithClippedLabel(
              isTarget ? '✅ ' : '🗂️ ',
              g.name,
              totalMaxUnits: 14,
            ),
            'pgrp:${i + 1}',
            style: isTarget ? 'primary' : null,
          ),
        );
      }
      for (var k = 0; k < grpBtns.length; k += 2) {
        groupRows.add(grpBtns.sublist(k, min(k + 2, grpBtns.length)));
      }
    }

    final nodeRows = <List<_TelegramButton>>[];
    if (group != null && group.all.isNotEmpty) {
      const pageSize = 8;
      final totalPages = (group.all.length + pageSize - 1) ~/ pageSize;
      final safePage = page.clamp(0, max(0, totalPages - 1)).toInt();
      final start = safePage * pageSize;
      final end = min(start + pageSize, group.all.length);
      lines.add('<blockquote><b>🚀 策略组节点</b>  <code>第 ${safePage + 1}/$totalPages 页 · 共 ${group.all.length} 个</code>');
      final nodeBtns = <_TelegramButton>[];
      for (var idx = start; idx < end; idx++) {
        final nodeName = group.all[idx];
        final isCur = current == nodeName;
        final nFlag = _flagForProxyNode(nodeName);
        final idxLabel = (idx + 1).toString().padLeft(2, '0');
        lines.add(
          isCur
              ? '<code>$idxLabel</code> 🟢 $nFlag <b>【${_escapeHtml(nodeName)}】</b> <code>🟢当前出口</code>'
              : '<code>$idxLabel</code> ⚪ $nFlag <code>${_escapeHtml(nodeName)}</code>',
        );
        nodeBtns.add(
          _TelegramButton(
            _buttonWithClippedLabel(
              isCur ? '✅#${idx + 1} ' : '$nFlag#${idx + 1} ',
              nodeName,
              totalMaxUnits: 14,
            ),
            'pnode:${idx + 1}',
            style: isCur ? 'success' : null,
          ),
        );
      }
      lines.add('</blockquote>');
      for (var k = 0; k < nodeBtns.length; k += 2) {
        nodeRows.add(nodeBtns.sublist(k, min(k + 2, nodeBtns.length)));
      }
      if (totalPages > 1) {
        nodeRows.add([
          if (safePage > 0)
            _TelegramButton('⬅️ 上一页', 'ppage:${safePage - 1}'),
          if (safePage < totalPages - 1)
            _TelegramButton('下一页 ➡️', 'ppage:${safePage + 1}'),
        ]);
      }
    }

    final bindings = settings.proxyCustomRules;
    if (bindings.isNotEmpty) {
      lines.add('<blockquote><b>🔗 单卡专属节点绑定</b>');
      bindings.forEach((key, node) {
        final shown = key.length > 12
            ? '${key.substring(0, 6)}…${key.substring(key.length - 4)}'
            : key;
        final nFlag = _flagForProxyNode(node);
        lines.add('🔗 <code>${_escapeHtml(shown)}</code> ➔ $nFlag <b>${_escapeHtml(node)}</b>');
      });
      lines.add('</blockquote>');
    }
    lines.add('💡 <i>配置入口：App「3D 联动 → 代理联动」页；FlClash / Mihomo 侧需开启「外部控制」。</i>');
    return _TelegramReply(
      lines.join('\n'),
      keyboard: [
        _linkageSubTabRow('proxy'),
        [
          _TelegramButton(
            settings.proxyLinkageEnabled ? '✅ 代理已开' : '⚪ 代理已关',
            'cmd:proxy_toggle',
            style: settings.proxyLinkageEnabled ? 'success' : null,
          ),
          _TelegramButton(
            settings.proxyAutoRestore ? '✅ 回卡还原：开' : '⚪ 回卡还原：关',
            'cmd:proxy_restore_toggle',
            style: settings.proxyAutoRestore ? 'success' : null,
          ),
        ],
        ...groupRows,
        ...nodeRows,
        const [
          _TelegramButton('🔄 刷新控制器与节点', 'cmd:proxy'),
        ],
        _primaryNavRow('linkage'),
      ],
    );
  }

  Future<_TelegramReply> _applyLocationPresetCode(String presetCode) async {
    const presets = <String, (double, double, String)>{
      'hk': (22.3193, 114.1694, '香港尖沙咀'),
      'uk': (51.5074, -0.1278, '英国伦敦'),
      'sg': (1.2839, 103.8515, '新加坡滨海湾'),
      'us': (40.7580, -73.9855, '美国纽约'),
      'jp': (35.6812, 139.7671, '日本东京'),
      'de': (50.1109, 8.6821, '德国法兰克福'),
    };
    final entry = presets[presetCode.toLowerCase()];
    if (entry == null) {
      return await _buildLocationReply('');
    }
    return await _buildLocationReply('${entry.$1} ${entry.$2} ${entry.$3}');
  }

  Future<_TelegramReply> _switchProxyNode(
    String rawArgument, {
    bool returnFullPanel = false,
    int page = 0,
  }) async {
    final settings = AppSettings();
    _proxyLinkage.updateConfig(
      controllerUrl: settings.proxyControllerUrl,
      secret: settings.proxySecret,
    );
    final group = settings.proxyTargetGroup;
    if (!settings.proxyLinkageEnabled) {
      return _TelegramReply(
        '🌐 <b>SimPilot · 代理联动未启用</b>\n<blockquote>💡 请先在代理联动面板开启自动联动后再切换出口节点。</blockquote>',
        keyboard: [
          _linkageSubTabRow('proxy'),
          const [_TelegramButton('🌐 打开代理联动面板', 'cmd:proxy', style: 'primary')],
          _primaryNavRow('linkage'),
        ],
      );
    }
    if (rawArgument.isEmpty) {
      return await _buildProxyReply(
        header: '💡 用法：<code>/proxy_node &lt;序号或名称&gt;</code>',
      );
    }
    final info = await _proxyLinkage.getGroup(group);
    if (info == null) {
      return _TelegramReply(
        '⚠️ 未找到策略组【<code>${_escapeHtml(group)}</code>】，请检查外部控制器状态或发送 <code>/proxy_group &lt;名称&gt;</code>。',
        keyboard: [
          _linkageSubTabRow('proxy'),
          const [_TelegramButton('🔄 刷新代理联动', 'cmd:proxy', style: 'primary')],
          _primaryNavRow('linkage'),
        ],
      );
    }
    String? node = info.all.where((n) => n == rawArgument).firstOrNull;
    final index = int.tryParse(rawArgument);
    if (node == null && index != null && index >= 1 && index <= info.all.length) {
      node = info.all[index - 1];
    }
    node ??= info.all
        .where((n) => n.toLowerCase().contains(rawArgument.toLowerCase()))
        .firstOrNull;
    if (node == null) {
      final listed = info.all.take(8).toList();
      return _TelegramReply(
        '⚠️ 在【<code>${_escapeHtml(group)}</code>】中未找到匹配「${_escapeHtml(rawArgument)}」的节点：\n'
        '${listed.map((n) => '• ${_flagForProxyNode(n)} <code>${_escapeHtml(n)}</code>').join('\n')}',
        keyboard: [
          _linkageSubTabRow('proxy'),
          const [_TelegramButton('⬅️ 返回代理联动面板', 'cmd:proxy', style: 'primary')],
          _primaryNavRow('linkage'),
        ],
      );
    }
    final result = await _proxyLinkage.selectNode(group, node);
    if (result.success) {
      _lastLinkedProxyNode = node;
    }
    final nFlag = _flagForProxyNode(node);
    if (returnFullPanel) {
      return await _buildProxyReply(
        page: page,
        header: result.success
            ? '✅ 已将【<code>${_escapeHtml(group)}</code>】出口切换至：$nFlag <b>【${_escapeHtml(node)}】</b>'
            : '🚨 切换失败：<code>${_escapeHtml(result.error ?? 'unknown')}</code>',
      );
    }
    return _TelegramReply(
      result.success
          ? '✅ 已将【<code>${_escapeHtml(group)}</code>】切换至节点：$nFlag <b>【${_escapeHtml(node)}】</b>'
          : '🚨 切换失败：<code>${_escapeHtml(result.error ?? 'unknown')}</code>',
      keyboard: [
        _linkageSubTabRow('proxy'),
        const [
          _TelegramButton('⬅️ 返回代理联动面板', 'cmd:proxy', style: 'primary'),
        ],
        _primaryNavRow('linkage'),
      ],
    );
  }

  /// Where the SMS path actually goes: this answers "my CF tunnel is configured
  /// where?" from the bot, instead of leaving it to the app UI only.
  Future<_TelegramReply> _buildTunnelReply({String? prefixHeader}) async {
    final config = await _smsRelay.loadConfiguration();
    final history = await _smsRelay.loadHistory().catchError(
      (_) => const <SmsHistoryEntry>[],
    );
    final delivered = history.where((h) => h.delivered).length;
    final failed = history.length - delivered;
    final modeLabel = switch (config.mode) {
      SmsRelayMode.cfWorker => 'Cloudflare 加密隧道（Web 接码）',
      SmsRelayMode.telegram => 'Telegram Bot 直推',
      _ => 'Webhook 签名回调',
    };
    String mask(String? value) {
      if (value == null || value.isEmpty) return '未配置';
      if (value.length <= 8) return value;
      return '${value.substring(0, 6)}…${value.substring(value.length - 4)}';
    }

    final cfWebAppUrl = await _resolveCfMiniAppUrl(config);
    final badge = config.enabled ? '🟢 ONLINE' : '⚪ OFF';
    final lines = <String>[
      if (prefixHeader != null && prefixHeader.isNotEmpty) ...[
        prefixHeader,
        '',
      ],
      '🔐 <b>SimPilot · 接码通道</b>  <code>$badge</code>',
      '<blockquote>',
      '📡 <b>转发模式：</b><b>$modeLabel</b>  <code>${config.enabled ? '🟢 已启用' : '⚪ 未启用'}</code>',
    ];
    if (config.mode == SmsRelayMode.cfWorker) {
      lines
        ..add('☁️ <b>Worker 节点：</b><code>${_escapeHtml(config.endpoint ?? '未配置')}</code>')
        ..add('🆔 <b>通道 ID：</b><code>${_escapeHtml(mask(config.cfChannelId))}</code>')
        ..add('🔑 <b>端到端密钥：</b>${config.cfTokenConfigured ? '<code>🟢 已配置</code> <i>(硬件加密存储)</i>' : '<code>⚪ 未配置</code>'}');
    } else if (config.mode == SmsRelayMode.telegram) {
      lines.add('💬 <b>目标会话：</b><code>${_escapeHtml(mask(config.telegramChatId))}</code>');
    } else {
      lines
        ..add('🌐 <b>回调地址：</b><code>${_escapeHtml(config.endpoint ?? '未配置')}</code>')
        ..add('🔑 <b>签名密钥：</b>${config.webhookTokenConfigured ? '<code>🟢 已配置</code>' : '<code>⚪ 未配置</code>'}');
    }
    lines.add('</blockquote>');

    final telemetryLines = <String>[
      '📊 <b>投递统计：</b><code>🟢 已送达 $delivered 条</code>  <code>${failed > 0 ? '🟡' : '⚪'} 待补发 $failed 条</code>',
    ];
    if (config.lastDeliveryAtMillis != null) {
      final at = DateTime.fromMillisecondsSinceEpoch(
        config.lastDeliveryAtMillis!,
      );
      telemetryLines.add(
        '🕒 <b>最近投递：</b><code>${at.month.toString().padLeft(2, '0')}-'
        '${at.day.toString().padLeft(2, '0')} '
        '${at.hour.toString().padLeft(2, '0')}:'
        '${at.minute.toString().padLeft(2, '0')}</code>',
      );
    }
    if (config.lastDeliveryError != null) {
      telemetryLines.add('🚨 <b>最近错误：</b><code>${_escapeHtml(config.lastDeliveryError!)}</code>');
    }
    lines
      ..add('<blockquote>${telemetryLines.join('\n')}</blockquote>')
      ..add('💡 <i>配置位置：App「通信接码 → 短信接码与远控」页。</i>');
    return _TelegramReply(
      lines.join('\n'),
      keyboard: [
        _commsSubTabRow('tunnel'),
        if (cfWebAppUrl != null)
          [
            _TelegramButton.webApp(
              '🔐 打开 Web 接码舱',
              cfWebAppUrl,
              style: 'success',
            ),
          ],
        [
          _TelegramButton(
            '📨 补发未送达短信',
            'cmd:retry_sms',
            style: failed > 0 ? 'primary' : null,
          ),
          const _TelegramButton('🔄 刷新通道', 'cmd:tunnel'),
        ],
        _primaryNavRow('comms'),
      ],
    );
  }

  Future<_TelegramReply> _buildRecentSmsReply() async {
    final history = await _smsRelay.loadHistory().catchError(
      (Object _) => const <SmsHistoryEntry>[],
    );
    final sorted = history.toList()
      ..sort((a, b) => b.receivedAtMillis.compareTo(a.receivedAtMillis));
    final cfWebAppUrl = await _resolveCfMiniAppUrl();

    final buf = StringBuffer()
      ..writeln('📩 <b>SimPilot · 最近收码</b>  <code>共 ${sorted.length} 条</code>');
    final otpButtons = <List<_TelegramButton>>[];
    if (sorted.isEmpty) {
      buf.write('<blockquote>⚪ <i>当前暂无本机接收到的历史短信记录。</i></blockquote>');
    } else {
      for (var i = 0; i < min(5, sorted.length); i++) {
        final item = sorted[i];
        final dt = item.receivedAtMillis > 0
            ? DateTime.fromMillisecondsSinceEpoch(item.receivedAtMillis)
            : null;
        final timeStr = dt == null
            ? '—'
            : '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
              '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
        final otp = (item.otp != null && item.otp!.trim().isNotEmpty)
            ? item.otp!.trim()
            : _extractOtpFromSmsBody(item.body);
        final carrierTag = (item.carrierName != null && item.carrierName!.trim().isNotEmpty)
            ? ' <code>${_escapeHtml(item.carrierName!.trim())}</code>'
            : (item.slotIndex != null ? ' <code>SIM ${item.slotIndex! + 1}</code>' : '');
        final statusOrb = item.delivered ? '🟢' : '🟡';
        final singleBody = item.body.replaceAll(RegExp(r'\s+'), ' ').trim();
        final preview = _shortAlias(singleBody, maxLen: 78);
        buf
          ..writeln('<blockquote>')
          ..writeln('$statusOrb <b>${_escapeHtml(item.sender)}</b>$carrierTag  <code>$timeStr</code>');
        if (otp != null) {
          final pureDigits = stripOtpPrefix(otp);
          buf.writeln(
            '🔑 <b>验证码舱：[ ${_escapeHtml(_formatSplitOtpPreview(otp))} ]</b>  <code>${_escapeHtml(pureDigits)}</code>',
          );
        }
        buf
          ..writeln('<i>${_escapeHtml(preview)}</i>')
          ..writeln('</blockquote>');
        if (otp != null && otp.length <= 64 && otpButtons.length < 4) {
          final copyDigits = stripOtpPrefix(otp);
          otpButtons.add([
            _TelegramButton.copy(
              '🔑 复制验证码 · $copyDigits (${_clipDisplay(item.sender, maxUnits: 8)})',
              copyDigits,
              style: 'success',
            ),
          ]);
        }
      }
    }
    return _TelegramReply(
      buf.toString().trimRight(),
      keyboard: [
        _commsSubTabRow('sms_recent'),
        ...otpButtons,
        [
          const _TelegramButton('📨 补发短信', 'cmd:retry_sms'),
          const _TelegramButton('🔄 刷新收码', 'cmd:sms_recent'),
          if (cfWebAppUrl != null)
            _TelegramButton.webApp('🔐 接码舱', cfWebAppUrl),
        ],
        _primaryNavRow('comms'),
      ],
    );
  }
}
