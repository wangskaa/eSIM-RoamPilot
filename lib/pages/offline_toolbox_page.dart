import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/carrier_directory.dart';
import '../services/card_vault_service.dart';
import '../services/profile_size_prediction_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/size_formatter.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';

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

class _OfflineToolboxPageState extends State<OfflineToolboxPage> {
  late int _tabIndex = widget.initialTab.clamp(0, 2);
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

    Animation<double>? routeAnim;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        routeAnim = ModalRoute.of(ctx)?.animation;
        return StatefulBuilder(
          builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);
          final snippet = renderSnippet(platform, policyCtrl.text);
          return SafeArea(
            top: false,
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                MediaQuery.viewInsetsOf(context).bottom + 16,
              ),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: tokens.border),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: tokens.border,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Wi-Fi 通话分流规则生成器 · $carrierTitle',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '提示：也可直接在当前卡「配置」中绑定本地 SOCKS5 端口而无需改全局规则；若使用 TUN 全局代理，请务必把 3gppnetwork.org 排除出 Fake-IP。',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    PilotLabeledField(
                      label: '目标策略 / 节点组名（留空默认 DIRECT 直连）',
                      child: TextField(
                        controller: policyCtrl,
                        decoration: const InputDecoration(
                          hintText: '例如 DIRECT、Proxy、英国节点',
                        ),
                        onChanged: (_) => setModal(() {}),
                      ),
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
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                        border: Border.all(color: tokens.border),
                      ),
                      child: SelectableText(
                        snippet,
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          height: 1.42,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 46,
                      child: FilledButton.icon(
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('复制规则片段'),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: snippet));
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('已复制 $carrierTitle 分流规则片段'),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
        );
      },
    );
    disposeControllersAfterModal(routeAnim, [policyCtrl]);
  }

  @override
  Widget build(BuildContext context) {
    return StyledHeaderScaffold(
      title: '离线运营商与容量工具箱',
      subtitle: 'MCC/APN/ePDG 速算 · 容量样本 · LPA 解析',
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: PilotSegmentedBar(
              selectedIndex: _tabIndex,
              onChanged: (idx) => setState(() => _tabIndex = idx),
              items: const [
                PilotSegmentItem(
                  label: 'MCC/APN',
                  icon: Icons.cell_tower_rounded,
                ),
                PilotSegmentItem(
                  label: '容量样本',
                  icon: Icons.memory_rounded,
                ),
                PilotSegmentItem(
                  label: 'LPA 解析',
                  icon: Icons.qr_code_2_rounded,
                ),
              ],
            ),
          ),
          Expanded(
            child: switch (_tabIndex) {
              0 => _buildCarrierTab(),
              1 => _buildSizeCatalogTab(),
              _ => _buildLpaTab(),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCarrierTab() {
    final tokens = PilotThemeTokens.of(context);
    final results = CarrierDirectory.search(_carrierSearch.text);
    final customEpdg = CarrierDirectory.buildEpdgFqdn(
      _mccInput.text,
      _mncInput.text,
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        28 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '3GPP 标准 ePDG 域名速算',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              PilotAdaptiveRow(
                minWidth: 285,
                spacing: 10,
                children: [
                  PilotLabeledField(
                    label: 'MCC (3 位国家码)',
                    child: TextField(
                      controller: _mccInput,
                      keyboardType: TextInputType.number,
                      maxLength: 3,
                      style: tokens.tabularStyle(fontSize: 13.5),
                      decoration: const InputDecoration(
                        hintText: '如 234',
                        counterText: '',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  PilotLabeledField(
                    label: 'MNC (2-3 位网络码)',
                    child: TextField(
                      controller: _mncInput,
                      keyboardType: TextInputType.number,
                      maxLength: 3,
                      style: tokens.tabularStyle(fontSize: 13.5),
                      decoration: const InputDecoration(
                        hintText: '如 15',
                        counterText: '',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              if (customEpdg != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.smallRadius),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          customEpdg.replaceAll('.', '.\u200B'),
                          style: tokens.tabularStyle(
                            fontSize: 12,
                            color: tokens.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '复制 ePDG',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 17,
                          color: tokens.textSecondary,
                        ),
                        onPressed: () => _copy(customEpdg, 'ePDG'),
                      ),
                      IconButton(
                        tooltip: '生成代理分流规则',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.alt_route_rounded,
                          size: 17,
                          color: tokens.primary,
                        ),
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
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 44,
          child: TextField(
            controller: _carrierSearch,
            decoration: InputDecoration(
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 18,
                color: tokens.textSecondary,
              ),
              hintText: '搜索运营商、品牌、PLMN 或 APN…',
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 10),
        for (final c in results)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IsoCountryBadge(isoCode: c.countryCode, compact: true),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        c.carrierName,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: tokens.neutralPillDecoration(radius: 6),
                      child: Text(
                        'PLMN ${c.mcc}/${c.mnc}',
                        style: tokens.tabularStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (c.brands.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '常见品牌：${c.brands.join(' / ')}',
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
                ],
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, box) {
                    final apnBtn = PilotSecondaryButton(
                      compact: true,
                      expand: true,
                      icon: Icons.copy_rounded,
                      label: 'APN: ${c.apn}',
                      onPressed: () => _copy(c.apn, 'APN'),
                    );
                    final ruleBtn = PilotSecondaryButton(
                      compact: true,
                      expand: true,
                      icon: Icons.alt_route_rounded,
                      label: '生成分流规则',
                      onPressed: () => _showProxyRuleGeneratorSheet(
                        carrierTitle: '${c.carrierName} (${c.countryCode})',
                        mcc: c.mcc,
                        mnc: c.mnc,
                        epdgFqdn: c.epdgFqdn,
                      ),
                    );
                    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                    if (box.maxWidth < 290 || textScale > 1.2) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          apnBtn,
                          const SizedBox(height: 6),
                          ruleBtn,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(flex: 58, child: apnBtn),
                        const SizedBox(width: 8),
                        Expanded(flex: 42, child: ruleBtn),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.smallRadius),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.dns_outlined,
                        size: 15,
                        color: tokens.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          c.epdgFqdn.replaceAll('.', '.\u200B'),
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '复制 ePDG',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 16,
                          color: tokens.textSecondary,
                        ),
                        onPressed: () => _copy(c.epdgFqdn, 'ePDG'),
                      ),
                    ],
                  ),
                ),
                if (c.vowifiNotes != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'VoWiFi：${c.vowifiNotes}',
                    style: TextStyle(fontSize: 12, color: tokens.textPrimary),
                  ),
                ],
                if (c.keepaliveHint != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    '保号参考：${c.keepaliveHint}',
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildSizeCatalogTab() {
    final tokens = PilotThemeTokens.of(context);
    if (_loadingCatalog) {
      return Center(child: LoadingSpinner(color: tokens.primary));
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
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '本地离线收录 ${_sizeService.referenceEntryCount} 条运营商 Profile 占用样本'
                '${widget.currentEid != null ? '（已按当前芯片 EUM 前缀匹配）' : ''}',
                style: TextStyle(fontSize: 12, color: tokens.textSecondary),
              ),
              const SizedBox(height: 8),
              PilotAdaptiveRow(
                minWidth: 320,
                runSpacing: 8,
                flexes: const [62, 38],
                children: [
                  SizedBox(
                    height: 44,
                    child: TextField(
                      controller: _sizeSearch,
                      decoration: InputDecoration(
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: tokens.textSecondary,
                        ),
                        hintText: '搜索运营商 / SM-DP+',
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  SizedBox(
                    height: 44,
                    child: TextField(
                      controller: _freeKbInput,
                      keyboardType: TextInputType.number,
                      style: tokens.tabularStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        hintText: '剩余 KB',
                        prefixText: '余 ',
                        suffixText: ' KB',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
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
              ? Center(
                  child: Text(
                    '未找到匹配的容量样本',
                    style: TextStyle(color: tokens.textSecondary),
                  ),
                )
              : ListView.separated(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    28 + MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: tokens.borderSubtle),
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
                    final sizeColor = fits == false
                        ? tokens.danger
                        : (fits == true ? tokens.success : tokens.textPrimary);

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          PilotIconBox(
                            icon: exact
                                ? Icons.verified_rounded
                                : Icons.sd_storage_rounded,
                            tone: fits == false
                                ? tokens.danger
                                : (exact ? tokens.secondary : tokens.cyan),
                            size: 36,
                            iconSize: 17,
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  spn.isNotEmpty ? spn : rsp,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2.5),
                                Text(
                                  'SM-DP+: $rsp',
                                  style: tokens.tabularStyle(
                                    fontSize: 11.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                if (plmn.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    'PLMN: $plmn',
                                    style: tokens.tabularStyle(
                                      fontSize: 11,
                                      color: tokens.textTertiary,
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
                                style: tokens.tabularStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: sizeColor,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: fits == false
                                    ? tokens.semanticPillDecoration(
                                        tokens.danger,
                                        radius: 5,
                                      )
                                    : tokens.neutralPillDecoration(radius: 5),
                                child: Text(
                                  fits == false
                                      ? '空间不足'
                                      : (exact ? '精确匹配' : '参考估算'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: fits == false
                                        ? tokens.danger
                                        : tokens.textSecondary,
                                  ),
                                ),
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
    final tokens = PilotThemeTokens.of(context);
    final parsedList = LpaClipboardParser.parseAll(_lpaInput.text);

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        28 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        PilotLabeledField(
          label: 'LPA 激活码或整段订单邮件文本',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () async {
                  final clip = await Clipboard.getData(Clipboard.kTextPlain);
                  if (clip?.text != null && mounted) {
                    setState(() => _lpaInput.text = clip!.text!);
                  }
                },
                icon: const Icon(Icons.content_paste_rounded, size: 15),
                label: const Text('剪贴板粘贴', style: TextStyle(fontSize: 12)),
              ),
              if (_lpaInput.text.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => setState(() => _lpaInput.clear()),
                  child: const Text('清空', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          child: TextField(
            controller: _lpaInput,
            minLines: 3,
            maxLines: 5,
            style: tokens.tabularStyle(fontSize: 12.5, height: 1.4),
            decoration: const InputDecoration(
              hintText: '粘贴 LPA:1\$... 或整段运营商确认邮件/短信，支持批量识别多张激活码',
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 12),
        if (_lpaInput.text.trim().isNotEmpty && parsedList.isEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: tokens.semanticPillDecoration(
              tokens.danger,
              radius: tokens.mediumRadius,
            ),
            child: Text(
              '未识别到合法的 GSMA LPA:1\$ 激活码或 SM-DP+/Matching ID。',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: tokens.danger,
              ),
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
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(tokens.cardRadius),
                  border: Border.all(color: tokens.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      carrier ?? item.smdpAddress,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: SelectableText(
                        '标准 LPA: ${item.canonical}\n'
                        'SM-DP+: ${item.smdpAddress}\n'
                        'Matching ID: ${item.matchingId.isEmpty ? "(空)" : item.matchingId}'
                        '${item.smdpOid != null ? '\nSM-DP+ OID: ${item.smdpOid}' : ''}'
                        '\nConfirmation Code: ${item.confirmationCodeRequired ? "需要${item.confirmationCodeHint != null ? " (${item.confirmationCodeHint})" : ""}" : "不需要"}'
                        '${size != null ? '\n预估 NVRAM 占用: ${SizeFormatter.format(size)}' : ''}',
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          height: 1.45,
                          color: tokens.textPrimary,
                        ),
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
                            final existing = await CardVaultService().findByLpa(
                              item.canonical,
                            );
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
                          icon: const Icon(
                            Icons.inventory_2_outlined,
                            size: 18,
                          ),
                          label: const Text('存入待激活库'),
                        ),
                        if (widget.onInstallLpa != null)
                          parsedList.length == 1
                              ? FilledButton.icon(
                                  onPressed: () =>
                                      widget.onInstallLpa!(item.canonical),
                                  icon: const Icon(
                                    Icons.sim_card_download_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('写入当前读卡器'),
                                )
                              : OutlinedButton.icon(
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
              );
            },
          ),
        ],
      ],
    );
  }
}
