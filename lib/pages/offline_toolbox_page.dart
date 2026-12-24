import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/carrier_directory.dart';
import '../services/card_vault_service.dart';
import '../services/profile_size_prediction_service.dart';
import '../utils/size_formatter.dart';

/// Offline toolbox uniting:
/// 1. MCC-MNC / APN / 3GPP ePDG FQDN reference & calculator
/// 2. Bundled eSIM Profile NVRAM size catalog (`data/reference_sizes_simple.json`)
/// 3. Standalone clipboard/text LPA activation code parser
class OfflineToolboxPage extends StatefulWidget {
  const OfflineToolboxPage({
    super.key,
    this.currentEid,
    this.freeNvramBytes,
    this.onInstallLpa,
    this.initialTab = 0,
  });

  final String? currentEid;
  final int? freeNvramBytes;
  final Future<bool> Function(String lpaCode)? onInstallLpa;
  final int initialTab;

  @override
  State<OfflineToolboxPage> createState() => _OfflineToolboxPageState();
}

class _OfflineToolboxPageState extends State<OfflineToolboxPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 2),
  );
  final ProfileSizePredictionService _sizeService =
      ProfileSizePredictionService();
  final _carrierSearch = TextEditingController();
  final _mccInput = TextEditingController();
  final _mncInput = TextEditingController();
  final _sizeSearch = TextEditingController();
  final _freeKbInput = TextEditingController();
  final _lpaInput = TextEditingController();

  bool _loadingCatalog = true;

  @override
  void initState() {
    super.initState();
    if (widget.freeNvramBytes != null) {
      _freeKbInput.text = (widget.freeNvramBytes! / 1024).floor().toString();
    }
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    await _sizeService.ensureLoaded();
    if (mounted) setState(() => _loadingCatalog = false);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _carrierSearch.dispose();
    _mccInput.dispose();
    _mncInput.dispose();
    _sizeSearch.dispose();
    _freeKbInput.dispose();
    _lpaInput.dispose();
    super.dispose();
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制 $label：$value')));
  }

  int? get _effectiveFreeBytes {
    final kb = int.tryParse(_freeKbInput.text.trim());
    if (kb != null && kb > 0) return kb * 1024;
    return widget.freeNvramBytes;
  }

  Future<void> _showProxyRuleGeneratorSheet({
    required String carrierTitle,
    required String mcc,
    required String mnc,
    required String epdgFqdn,
  }) async {
    final paddedMnc = mnc.trim().padLeft(3, '0');
    final cleanMcc = mcc.trim();
    final imsDomain = 'ims.mnc$paddedMnc.mcc$cleanMcc.3gppnetwork.org';
    final pubEpdgSuffix = 'epc.mnc$paddedMnc.mcc$cleanMcc.pub.3gppnetwork.org';
    final domains = <String>{
      epdgFqdn.trim(),
      pubEpdgSuffix,
      imsDomain,
    }.where((d) => d.isNotEmpty).toList();

    final policyCtrl = TextEditingController(text: 'DIRECT');
    var platform = 'clash';

    String renderSnippet(String targetPlatform, String rawPolicy) {
      final policy = rawPolicy.trim().isEmpty ? 'DIRECT' : rawPolicy.trim();
      switch (targetPlatform) {
        case 'surge':
          final rules = [
            for (final d in domains) 'DOMAIN-SUFFIX,$d,$policy',
          ].join('\n');
          return '#!name=VoWiFi - $carrierTitle\n'
              '#!desc=Wi-Fi Calling ePDG/IMS 分流与真实 IP 解析（防止 Fake-IP 劫持 IKEv2 UDP）\n\n'
              '[General]\n'
              'always-real-ip = %APPEND% *.3gppnetwork.org, $epdgFqdn\n\n'
              '[Rule]\n'
              '$rules';
        case 'singbox':
          final domainJson = domains.map((d) => '"$d"').join(', ');
          return '// 1. 加入 dns.fakeip.exclude 或走真实 DNS，防止 ePDG 返回 198.18.x.x\n'
              '{\n'
              '  "domain_suffix": [".3gppnetwork.org", $domainJson],\n'
              '  "outbound": "$policy"\n'
              '}';
        case 'rocket':
          final lines = [
            '# 建议在通用/DNS 的 always-real-ip 中加入 *.3gppnetwork.org',
            for (final d in domains) 'DOMAIN-SUFFIX,$d,$policy',
          ];
          return lines.join('\n');
        case 'clash':
        default:
          final lines = [
            '# 1. 排除 Fake-IP 劫持（粘贴到 dns.fake-ip-filter 下）：',
            'dns:',
            '  fake-ip-filter:',
            '    - "+.3gppnetwork.org"',
            '    - "$epdgFqdn"',
            '',
            '# 2. 分流规则（粘贴到 rules 顶部；免代理运营商留 DIRECT，锁本国 IP 运营商填对应国家策略组）：',
            'rules:',
            for (final d in domains) '  - DOMAIN-SUFFIX,$d,$policy',
          ];
          return lines.join('\n');
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModal) {
          final theme = Theme.of(context);
          final snippet = renderSnippet(platform, policyCtrl.text);
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Wi-Fi 通话分流规则生成器 · $carrierTitle',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '提示：也可直接在当前卡「配置」中绑定本地 SOCKS5 端口而无需改全局规则；若使用 TUN 全局代理，请务必把 3gppnetwork.org 排除出 Fake-IP。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: policyCtrl,
                      decoration: const InputDecoration(
                        labelText: '目标策略 / 节点组名（留空使用 DIRECT 直连）',
                        hintText: '例如 DIRECT、Proxy、英国节点',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setModal(() {}),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final item in const [
                          ('clash', 'Clash / Mihomo'),
                          ('surge', 'Surge (.sgmodule)'),
                          ('singbox', 'Sing-box'),
                          ('rocket', '小火箭 / Loon / QX'),
                        ])
                          ChoiceChip(
                            label: Text(item.$2),
                            selected: platform == item.$1,
                            onSelected: (_) =>
                                setModal(() => platform = item.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SelectableText(
                        snippet,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          height: 1.4,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('复制规则片段'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: snippet));
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        _copy(snippet, '分流规则片段');
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    policyCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('离线运营商与容量工具箱'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(icon: Icon(Icons.cell_tower_rounded), text: 'MCC / APN'),
            Tab(icon: Icon(Icons.memory_rounded), text: 'eSIM 容量库'),
            Tab(icon: Icon(Icons.qr_code_2_rounded), text: 'LPA 解析'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [_buildCarrierTab(), _buildSizeCatalogTab(), _buildLpaTab()],
      ),
    );
  }

  Widget _buildCarrierTab() {
    final theme = Theme.of(context);
    final results = CarrierDirectory.search(_carrierSearch.text);
    final customEpdg = CarrierDirectory.buildEpdgFqdn(
      _mccInput.text,
      _mncInput.text,
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '3GPP 标准 ePDG 域名速算',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _mccInput,
                        keyboardType: TextInputType.number,
                        maxLength: 3,
                        decoration: const InputDecoration(
                          labelText: 'MCC (3位)',
                          hintText: '如 234',
                          counterText: '',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _mncInput,
                        keyboardType: TextInputType.number,
                        maxLength: 3,
                        decoration: const InputDecoration(
                          labelText: 'MNC (2-3位)',
                          hintText: '如 15',
                          counterText: '',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
                if (customEpdg != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          customEpdg,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '复制 ePDG',
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        onPressed: () => _copy(customEpdg, 'ePDG'),
                      ),
                      IconButton(
                        tooltip: '生成代理分流规则',
                        icon: const Icon(Icons.alt_route_rounded, size: 18),
                        onPressed: () => _showProxyRuleGeneratorSheet(
                          carrierTitle:
                              'PLMN ${_mccInput.text.trim()}/${_mncInput.text.trim()}',
                          mcc: _mccInput.text.trim(),
                          mnc: _mncInput.text.trim(),
                          epdgFqdn: customEpdg,
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _carrierSearch,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: '搜索运营商、品牌、PLMN 或 APN',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 10),
        for (final c in results)
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${c.carrierName} (${c.countryCode})',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'PLMN ${c.mcc}/${c.mnc}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (c.brands.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '常见品牌：${c.brands.join(' / ')}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.copy_rounded, size: 14),
                        label: Text('APN: ${c.apn}'),
                        onPressed: () => _copy(c.apn, 'APN'),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.alt_route_rounded, size: 14),
                        label: const Text('生成分流规则'),
                        onPressed: () => _showProxyRuleGeneratorSheet(
                          carrierTitle: '${c.carrierName} (${c.countryCode})',
                          mcc: c.mcc,
                          mnc: c.mnc,
                          epdgFqdn: c.epdgFqdn,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.dns_outlined, size: 15),
                        const SizedBox(width: 6),
                        Expanded(
                          child: SelectableText(
                            c.epdgFqdn,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '复制 ePDG',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          onPressed: () => _copy(c.epdgFqdn, 'ePDG'),
                        ),
                      ],
                    ),
                  ),
                  if (c.vowifiNotes != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'VoWiFi：${c.vowifiNotes}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (c.keepaliveHint != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '保号参考：${c.keepaliveHint}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSizeCatalogTab() {
    final theme = Theme.of(context);
    if (_loadingCatalog) {
      return const Center(child: CircularProgressIndicator());
    }
    final freeBytes = _effectiveFreeBytes;
    final rows = _sizeService.searchReferenceSizes(
      _sizeSearch.text,
      eid: widget.currentEid,
      limit: 100,
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '本地离线收录 ${_sizeService.referenceEntryCount} 条运营商 Profile 占用样本'
                '${widget.currentEid != null ? '（已按当前芯片 EUM 前缀匹配）' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: TextField(
                      controller: _sizeSearch,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: '搜索运营商 / SM-DP+',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _freeKbInput,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '剩余(KB)',
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('未找到匹配的容量样本'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final r = rows[idx];
                    final spn = (r['serviceProviderName'] as String?) ?? '';
                    final rsp = (r['rsp'] as String?) ?? '';
                    final plmn = (r['plmn'] as String?) ?? '';
                    final size = r['matchedSize'] as int?;
                    final exact = r['exactEumMatch'] == true;
                    final fits =
                        freeBytes != null && size != null
                            ? size <= freeBytes
                            : null;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  spn.isNotEmpty ? spn : rsp,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'SM-DP+: $rsp',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontFamily: 'monospace',
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                if (plmn.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    'PLMN: $plmn',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontFamily: 'monospace',
                                      color: theme.colorScheme.outline,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                size != null
                                    ? SizeFormatter.format(size)
                                    : '未知',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: fits == false
                                      ? theme.colorScheme.error
                                      : (fits == true ? Colors.green : null),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                fits == false
                                    ? '空间不足'
                                    : (exact ? '精确匹配' : '参考估算'),
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildLpaTab() {
    final theme = Theme.of(context);
    final parsedList = LpaClipboardParser.parseAll(_lpaInput.text);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _lpaInput,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: 'LPA 激活码或订单文本',
            hintText: '粘贴 LPA:1\$... 或整段运营商邮件/短信',
            border: const OutlineInputBorder(),
            suffixIcon: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '从剪贴板粘贴',
                  icon: const Icon(Icons.content_paste_rounded),
                  onPressed: () async {
                    final clip = await Clipboard.getData(Clipboard.kTextPlain);
                    if (clip?.text != null && mounted) {
                      setState(() => _lpaInput.text = clip!.text!);
                    }
                  },
                ),
                if (_lpaInput.text.isNotEmpty)
                  IconButton(
                    tooltip: '清空',
                    icon: const Icon(Icons.clear),
                    onPressed: () => setState(() => _lpaInput.clear()),
                  ),
              ],
            ),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        if (_lpaInput.text.trim().isNotEmpty && parsedList.isEmpty)
          Card(
            color: theme.colorScheme.errorContainer.withValues(alpha: 0.4),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Text('未识别到合法的 GSMA LPA:1\$ 激活码或 SM-DP+/Matching ID。'),
            ),
          ),
        for (final item in parsedList) ...[
          Builder(
            builder: (context) {
              final carrier = _sizeService.inferCarrierForSmdp(
                item.smdpAddress,
              );
              final size = _sizeService.predictSize(
                eid: widget.currentEid,
                smdpAddress: item.smdpAddress,
                serviceProviderName: carrier,
              );
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        carrier ?? item.smdpAddress,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SelectableText(
                        '标准 LPA: ${item.canonical}\n'
                        'SM-DP+: ${item.smdpAddress}\n'
                        'Matching ID: ${item.matchingId.isEmpty ? "(空)" : item.matchingId}'
                        '${item.smdpOid != null ? '\nSM-DP+ OID: ${item.smdpOid}' : ''}'
                        '\nConfirmation Code: ${item.confirmationCodeRequired ? "需要${item.confirmationCodeHint != null ? " (${item.confirmationCodeHint})" : ""}" : "不需要"}'
                        '${size != null ? '\n预估 NVRAM 占用: ${SizeFormatter.format(size)}' : ''}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              final messenger = ScaffoldMessenger.of(context);
                              final now = DateTime.now().millisecondsSinceEpoch;
                              final existing = await CardVaultService()
                                  .findByLpa(item.canonical);
                              if (existing != null) {
                                if (!mounted) return;
                                messenger.showSnackBar(
                                  const SnackBar(
                                    content: Text('该 LPA 已在未启用卡片库中'),
                                  ),
                                );
                                return;
                              }
                              await CardVaultService().addEntry(
                                DormantEsimEntry(
                                  nickname: carrier ?? item.smdpAddress,
                                  lpaCode: item.canonical,
                                  smdpAddress: item.smdpAddress,
                                  matchingId: item.matchingId,
                                  smdpOid: item.smdpOid,
                                  confirmationCode: item.confirmationCodeHint,
                                  carrierName: carrier,
                                  predictedSizeBytes: size,
                                  createdAtMs: now,
                                  updatedAtMs: now,
                                ),
                              );
                              if (!mounted) return;
                              messenger.showSnackBar(
                                const SnackBar(
                                  content: Text('已存入「未启用 eSIM / LPA 卡片库」'),
                                ),
                              );
                            },
                            icon: const Icon(Icons.inventory_2_outlined, size: 18),
                            label: const Text('存入待激活库'),
                          ),
                          if (widget.onInstallLpa != null)
                            FilledButton.icon(
                              onPressed: () =>
                                  widget.onInstallLpa!(item.canonical),
                              icon: const Icon(
                                Icons.sim_card_download_outlined,
                                size: 18,
                              ),
                              label: const Text('写入当前读卡器'),
                            ),
                          OutlinedButton.icon(
                            onPressed: () => _copy(item.canonical, 'LPA'),
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text('复制标准 LPA'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}
