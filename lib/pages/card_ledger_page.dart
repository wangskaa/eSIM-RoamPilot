import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/card_ledger_service.dart';
import '../services/database_service.dart';
import '../services/remote_gateway_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../widgets/common/pilot_visuals.dart';

/// Lightweight descriptor passed from ProfilesScreen so the ledger can offer
/// 1-tap selection of currently connected SIM/eSIM profiles.
class ConnectedCardRef {
  const ConnectedCardRef({required this.iccid, required this.label});

  final String iccid;
  final String label;
}

/// Unified page for:
/// 1. Keep-alive & balance ledger (账本与资产)
/// 2. Chronological keep-alive calendar (保号日历)
/// 3. Service-to-number binding directory with migration history (服务绑定)
class CardLedgerPage extends StatefulWidget {
  const CardLedgerPage({
    super.key,
    this.connectedCards = const [],
    this.initialTab = 0,
    this.onLaunchKeepAliveVoWifi,
    this.service,
  });

  final List<ConnectedCardRef> connectedCards;
  final int initialTab;
  final Future<void> Function(ProfileLedgerEntry entry)? onLaunchKeepAliveVoWifi;
  final CardLedgerService? service;

  @override
  State<CardLedgerPage> createState() => _CardLedgerPageState();
}

class _CardLedgerPageState extends State<CardLedgerPage>
    with SingleTickerProviderStateMixin {
  late final CardLedgerService _ledger = widget.service ?? CardLedgerService();
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 2),
  );
  final _bindingSearch = TextEditingController();

  List<ProfileLedgerEntry> _ledgers = const [];
  List<BoundServiceEntry> _bindings = const [];
  List<BindingHistoryEntry> _history = const [];
  Map<String, KeepAliveCronRule> _cronRules = const {};
  bool _loading = true;
  bool _runningKeepAliveNow = false;

  static const _servicePresets = [
    ('Telegram', 'social'),
    ('WhatsApp', 'social'),
    ('PayPal', 'finance'),
    ('Wise', 'finance'),
    ('Revolut', 'finance'),
    ('OpenAI / ChatGPT', 'ai'),
    ('Claude', 'ai'),
    ('Apple ID', 'cloud'),
    ('Google', 'cloud'),
    ('银行 / 证券', 'finance'),
  ];

  static const _categoryLabels = {
    'social': '社交',
    'finance': '金融',
    'ai': 'AI 服务',
    'cloud': '云/账号',
    'shopping': '电商',
    'other': '其他',
  };

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
    _reload();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _bindingSearch.dispose();
    super.dispose();
  }

  KeepAliveCronRule? _cronRuleFor(String iccid) =>
      _cronRules[CardLedgerService.canonicalIccidKey(iccid)];

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final cronList = await RemoteGatewayService.instance
          .loadCronKeepAliveRules();
      if (cronList.isNotEmpty) {
        await _ledger.syncFromCronRules(cronList);
      }
      final results = await Future.wait([
        _ledger.listLedgers(),
        _ledger.listAllBindings(),
        _ledger.listBindingHistory(),
      ]);
      if (!mounted) return;
      final cronMap = <String, KeepAliveCronRule>{};
      for (final r in cronList) {
        cronMap[CardLedgerService.canonicalIccidKey(r.iccid)] = r;
      }
      setState(() {
        _cronRules = cronMap;
        _ledgers = results[0] as List<ProfileLedgerEntry>;
        _bindings = results[1] as List<BoundServiceEntry>;
        _history = results[2] as List<BindingHistoryEntry>;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleAutoCronForEntry(ProfileLedgerEntry entry) async {
    final existingRule = _cronRuleFor(entry.iccid);
    if (existingRule != null) {
      await RemoteGatewayService.instance.removeCronKeepAliveRuleByIccid(
        entry.iccid,
      );
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已关闭「${entry.displayLabel ?? entry.iccid}」的定时自动切卡保号（已同步 TG /keepalive）',
          ),
        ),
      );
      return;
    }
    final days = (entry.cycleDays ?? 90).clamp(1, 365);
    await RemoteGatewayService.instance.upsertCronKeepAliveRuleFromLedger(
      iccid: entry.iccid,
      alias: entry.displayLabel ?? entry.iccid,
      intervalDays: days,
      lastRunEpochMillis:
          entry.lastKeepaliveMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '已开启「${entry.displayLabel ?? entry.iccid}」每 $days 天自动切卡保号（已同步 TG /keepalive）',
        ),
      ),
    );
  }

  Future<void> _runCronKeepAliveNow(ProfileLedgerEntry entry) async {
    if (_runningKeepAliveNow) return;
    if (!RemoteGatewayService.instance.isRunning) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('请先开启远程网关 / Telegram 保活服务，即可一键自动切卡驻网 3 分钟并自动切回主卡。'),
        ),
      );
      return;
    }
    setState(() => _runningKeepAliveNow = true);
    try {
      final res = await RemoteGatewayService.instance.runKeepAliveNow(
        entry.iccid,
      );
      await _reload();
      if (!mounted) return;
      final already = res['state'] == 'already_active';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            already
                ? '「${entry.displayLabel ?? entry.iccid}」当前已处于启用状态，已同步记录保号状态'
                : '已启动「${entry.displayLabel ?? entry.iccid}」自动切卡驻网保号（3 分钟后自动切回主卡）',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('启动自动切卡保号失败：$e')));
    } finally {
      if (mounted) setState(() => _runningKeepAliveNow = false);
    }
  }

  String _labelForIccid(String iccid) {
    final norm = CardLedgerService.normalizeIccid(iccid);
    for (final l in _ledgers) {
      if (l.iccid == norm && (l.displayLabel?.isNotEmpty ?? false)) {
        return l.displayLabel!;
      }
    }
    for (final c in widget.connectedCards) {
      if (CardLedgerService.normalizeIccid(c.iccid) == norm) {
        return c.label;
      }
    }
    if (norm.length > 10) {
      return '${norm.substring(0, 6)}…${norm.substring(norm.length - 4)}';
    }
    return norm;
  }

  Future<void> _openLedgerDialog({ProfileLedgerEntry? existing}) async {
    final iccidCtrl = TextEditingController(text: existing?.iccid ?? '');
    final labelCtrl = TextEditingController(text: existing?.displayLabel ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phoneNumber ?? '');
    final phone2Ctrl = TextEditingController(
      text: existing?.secondaryPhoneNumber ?? '',
    );
    final balanceCtrl = TextEditingController(
      text: existing?.balance?.toStringAsFixed(2) ?? '',
    );
    final currencyCtrl = TextEditingController(
      text: existing?.currency ?? 'GBP',
    );
    final costCtrl = TextEditingController(
      text: existing?.cycleCost?.toStringAsFixed(2) ?? '',
    );
    final daysCtrl = TextEditingController(
      text: existing?.cycleDays?.toString() ?? '180',
    );
    final methodCtrl = TextEditingController(
      text: existing?.keepaliveMethod ?? 'VoWiFi 发一条短信',
    );
    final smsPeerCtrl = TextEditingController(
      text: existing?.keepaliveSmsPeer ?? '',
    );
    final smsBodyCtrl = TextEditingController(
      text: existing?.keepaliveSmsBody ?? '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    DateTime? lastKeepaliveDate = existing?.lastKeepaliveMs != null
        ? DateTime.fromMillisecondsSinceEpoch(existing!.lastKeepaliveMs!)
        : null;
    DateTime? nextExpiry = existing?.nextExpiry;
    var enableAutoCron =
        existing != null ? _cronRuleFor(existing.iccid) != null : true;
    String? error;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setModal) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 20,
          ),
          contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          title: Text(existing == null ? '新增号码/卡账本' : '编辑卡账本'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (existing == null && widget.connectedCards.isNotEmpty) ...[
                    Text(
                      '快速填入当前读卡器中的卡片：',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final c in widget.connectedCards)
                          ActionChip(
                            label: Text(c.label),
                            onPressed: () async {
                              iccidCtrl.text = c.iccid;
                              if (labelCtrl.text.isEmpty) {
                                labelCtrl.text = c.label;
                              }
                              if (phoneCtrl.text.isEmpty) {
                                try {
                                  final msisdn = await DatabaseService()
                                      .getMsisdn(c.iccid);
                                  if (msisdn != null && msisdn.isNotEmpty) {
                                    phoneCtrl.text = msisdn;
                                  }
                                } catch (_) {}
                              }
                              setModal(() {});
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: iccidCtrl,
                    enabled: existing == null,
                    decoration: const InputDecoration(
                      labelText: 'ICCID *',
                      hintText: '8944...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: labelCtrl,
                    decoration: const InputDecoration(
                      labelText: '卡片名称',
                      hintText: '如：英国 VOXI / 3HK / Ultra Paygo',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: phoneCtrl,
                          decoration: const InputDecoration(
                            labelText: '主手机号',
                            hintText: '+44 7...',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: phone2Ctrl,
                          decoration: const InputDecoration(
                            labelText: '副号',
                            hintText: '一卡双号可选',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: balanceCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: '当前余额',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: currencyCtrl,
                          decoration: const InputDecoration(
                            labelText: '币种',
                            hintText: 'GBP/USD',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: costCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: '单次成本',
                            hintText: '如 0.15',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: daysCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '周期(天)',
                            hintText: '180 / 90',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) {
                            final d = int.tryParse(v.trim());
                            if (d != null && d > 0 && lastKeepaliveDate != null) {
                              setModal(() {
                                nextExpiry = CardLedgerService.computeNextExpiry(
                                  cycleDays: d,
                                  fromToday: true,
                                  now: lastKeepaliveDate,
                                );
                              });
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: methodCtrl,
                    decoration: const InputDecoration(
                      labelText: '保号方式',
                      hintText: '如：每 180 天发短信 / 充值 10 镑',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: smsPeerCtrl,
                    decoration: const InputDecoration(
                      labelText: '保号短信接收号',
                      hintText: '可选，如 +44... 或 150',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: smsBodyCtrl,
                    decoration: const InputDecoration(
                      labelText: '保号短信模板',
                      hintText: '可选，如 Hi / BAL',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: lastKeepaliveDate ?? DateTime.now(),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                            );
                            if (picked != null) {
                              final cycle =
                                  int.tryParse(daysCtrl.text.trim()) ?? 180;
                              setModal(() {
                                lastKeepaliveDate = picked;
                                nextExpiry = CardLedgerService.computeNextExpiry(
                                  cycleDays: cycle,
                                  fromToday: true,
                                  now: picked,
                                );
                              });
                            }
                          },
                          icon: const Icon(Icons.history_rounded, size: 16),
                          label: Text(
                            lastKeepaliveDate == null
                                ? '设置上次保号日期（自动算截止日）'
                                : '上次保号: ${DateFormat('yyyy-MM-dd').format(lastKeepaliveDate!)}',
                          ),
                        ),
                      ),
                      if (lastKeepaliveDate != null)
                        IconButton(
                          onPressed: () =>
                              setModal(() => lastKeepaliveDate = null),
                          icon: const Icon(Icons.clear),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final cycle =
                                int.tryParse(daysCtrl.text.trim()) ?? 180;
                            final picked = await showDatePicker(
                              context: context,
                              initialDate:
                                  nextExpiry ??
                                  CardLedgerService.computeNextExpiry(
                                    cycleDays: cycle,
                                    fromToday: true,
                                    now: lastKeepaliveDate,
                                  ),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                            );
                            if (picked != null) {
                              setModal(() => nextExpiry = picked);
                            }
                          },
                          icon: const Icon(Icons.calendar_today, size: 16),
                          label: Text(
                            nextExpiry == null
                                ? '设置下次保号截止日期'
                                : '下次到期: ${DateFormat('yyyy-MM-dd').format(nextExpiry!)}',
                          ),
                        ),
                      ),
                      if (nextExpiry != null)
                        IconButton(
                          onPressed: () => setModal(() => nextExpiry = null),
                          icon: const Icon(Icons.clear),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '备注',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      '同步开启定时自动切卡保号',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      '与 Telegram /keepalive 实时双向同步：到期后自动切卡驻网 3 分钟并自动切回主卡',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: enableAutoCron,
                    onChanged: (v) => setModal(() => enableAutoCron = v),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final iccid = CardLedgerService.normalizeIccid(iccidCtrl.text);
                if (iccid.isEmpty) {
                  setModal(() => error = '请填写 ICCID');
                  return;
                }
                final now = DateTime.now().millisecondsSinceEpoch;
                final cycleDays = int.tryParse(daysCtrl.text.trim());
                final effectiveExpiry =
                    nextExpiry ??
                    (cycleDays != null && cycleDays > 0
                        ? CardLedgerService.computeNextExpiry(
                            cycleDays: cycleDays,
                            fromToday: true,
                            now: lastKeepaliveDate,
                          )
                        : null);
                await _ledger.upsertLedger(
                  ProfileLedgerEntry(
                    iccid: iccid,
                    displayLabel: labelCtrl.text.trim().isEmpty
                        ? null
                        : labelCtrl.text.trim(),
                    phoneNumber: phoneCtrl.text.trim().isEmpty
                        ? null
                        : phoneCtrl.text.trim(),
                    secondaryPhoneNumber: phone2Ctrl.text.trim().isEmpty
                        ? null
                        : phone2Ctrl.text.trim(),
                    balance: double.tryParse(balanceCtrl.text.trim()),
                    currency: currencyCtrl.text.trim().isEmpty
                        ? 'GBP'
                        : currencyCtrl.text.trim().toUpperCase(),
                    cycleCost: double.tryParse(costCtrl.text.trim()),
                    cycleDays: cycleDays,
                    lastKeepaliveMs:
                        lastKeepaliveDate?.millisecondsSinceEpoch ??
                        existing?.lastKeepaliveMs,
                    nextExpiryMs: effectiveExpiry?.millisecondsSinceEpoch,
                    keepaliveMethod: methodCtrl.text.trim().isEmpty
                        ? null
                        : methodCtrl.text.trim(),
                    keepaliveSmsPeer: smsPeerCtrl.text.trim().isEmpty
                        ? null
                        : smsPeerCtrl.text.trim(),
                    keepaliveSmsBody: smsBodyCtrl.text.trim().isEmpty
                        ? null
                        : smsBodyCtrl.text.trim(),
                    notes: notesCtrl.text.trim().isEmpty
                        ? null
                        : notesCtrl.text.trim(),
                    updatedAtMs: now,
                  ),
                );
                if (enableAutoCron) {
                  final clampedDays = (cycleDays ?? 90).clamp(1, 365);
                  final cronAnchorMs = effectiveExpiry != null
                      ? CardLedgerService.cronAnchorMsForExpiry(
                          effectiveExpiry,
                          clampedDays,
                        )
                      : (existing?.lastKeepaliveMs ?? now);
                  await RemoteGatewayService.instance
                      .upsertCronKeepAliveRuleFromLedger(
                        iccid: iccid,
                        alias: labelCtrl.text.trim().isEmpty
                            ? iccid
                            : labelCtrl.text.trim(),
                        intervalDays: clampedDays,
                        lastRunEpochMillis: cronAnchorMs,
                      );
                } else {
                  await RemoteGatewayService.instance
                      .removeCronKeepAliveRuleByIccid(iccid);
                }
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    for (final c in [
      iccidCtrl,
      labelCtrl,
      phoneCtrl,
      phone2Ctrl,
      balanceCtrl,
      currencyCtrl,
      costCtrl,
      daysCtrl,
      methodCtrl,
      smsPeerCtrl,
      smsBodyCtrl,
      notesCtrl,
    ]) {
      c.dispose();
    }
    if (saved == true) await _reload();
  }

  Future<void> _launchKeepAliveVoWifi(ProfileLedgerEntry entry) async {
    final launcher = widget.onLaunchKeepAliveVoWifi;
    if (launcher == null) return;
    await launcher(entry);
    if (!mounted) return;
    final markNow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保号短信已发送？'),
        content: Text(
          '是否立即将「${entry.displayLabel ?? entry.iccid}」标记为已完成本次保号并顺延到期日？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('稍后再说'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('立即标记已保号'),
          ),
        ],
      ),
    );
    if (markNow == true && mounted) {
      await _confirmKeepAlive(entry);
    }
  }

  Future<void> _confirmKeepAlive(ProfileLedgerEntry entry) async {
    var fromToday = true;
    var completedAt = DateTime.now();
    var deductCost =
        entry.cycleCost != null &&
        entry.cycleCost! > 0 &&
        entry.balance != null;
    final cycle = entry.cycleDays ?? 180;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setModal) {
          final previewDate = CardLedgerService.computeNextExpiry(
            currentExpiry: entry.nextExpiry,
            cycleDays: cycle,
            fromToday: fromToday,
            now: completedAt,
          );
          final oldExp = entry.nextExpiry;
          final deltaDays = oldExp == null
              ? null
              : DateTime(
                  previewDate.year,
                  previewDate.month,
                  previewDate.day,
                )
                    .difference(
                      DateTime(oldExp.year, oldExp.month, oldExp.day),
                    )
                    .inDays;
          final deltaText = deltaDays == null
              ? ''
              : (deltaDays > 0
                    ? '（较原截止日顺延 +$deltaDays 天）'
                    : (deltaDays < 0 ? '（较原截止日提前 ${-deltaDays} 天）' : '（与原截止日相同）'));
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 20,
            ),
            title: const Text('确认已完成本次保号'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '卡片：${entry.displayLabel ?? entry.iccid}（周期 $cycle 天）',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: completedAt,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2040),
                      );
                      if (picked != null) {
                        setModal(() => completedAt = picked);
                      }
                    },
                    icon: const Icon(Icons.event_available_outlined, size: 18),
                    label: Text(
                      '实际完成日期：${DateFormat('yyyy-MM-dd').format(completedAt)}',
                    ),
                  ),
                  const SizedBox(height: 6),
                  RadioGroup<bool>(
                    groupValue: fromToday,
                    onChanged: (v) => setModal(() => fromToday = v ?? true),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RadioListTile<bool>(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('按实际完成日重新起算（推荐）'),
                          subtitle: Text(
                            '完成日 + $cycle 天，提前完成会自动向后顺延（如 12/20 完成 + 180 天 → 次年 6/18）',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          value: true,
                        ),
                        if (entry.nextExpiry != null)
                          RadioListTile<bool>(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: const Text('按原到期日叠加顺延'),
                            subtitle: Text(
                              '在原截止日基础上直接 + $cycle 天（适合按月/年叠加续期套餐）',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            value: false,
                          ),
                      ],
                    ),
                  ),
                  if (entry.cycleCost != null &&
                      entry.cycleCost! > 0 &&
                      entry.balance != null)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '从余额中扣除本次费用 (${entry.currency} ${entry.cycleCost!.toStringAsFixed(2)})',
                      ),
                      value: deductCost,
                      onChanged: (v) => setModal(() => deductCost = v ?? false),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    '更新后下次到期日：${DateFormat('yyyy-MM-dd').format(previewDate)}$deltaText',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogCtx).pop(true),
                child: const Text('确认已保号'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      final updated = await _ledger.markKeepAliveDone(
        entry.iccid,
        fromToday: fromToday,
        deductedCost: deductCost ? entry.cycleCost : null,
        now: completedAt,
      );
      final syncedAnchorMs = updated?.nextExpiry != null
          ? CardLedgerService.cronAnchorMsForExpiry(
              updated!.nextExpiry!,
              cycle,
            )
          : completedAt.millisecondsSinceEpoch;
      await RemoteGatewayService.instance.stampCronKeepAliveRunByIccid(
        entry.iccid,
        runAtMs: syncedAnchorMs,
        intervalDays: entry.cycleDays,
      );
      await _reload();
      if (!mounted) return;
      final nextLabel = updated?.nextExpiry != null
          ? DateFormat('yyyy-MM-dd').format(updated!.nextExpiry!)
          : '已更新';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已更新「${entry.displayLabel ?? entry.iccid}」下次保号日为 $nextLabel（已同步 TG /keepalive）',
          ),
        ),
      );
    }
  }

  Future<void> _openBindingDialog({BoundServiceEntry? existing}) async {
    final serviceCtrl = TextEditingController(
      text: existing?.serviceName ?? '',
    );
    final accountCtrl = TextEditingController(
      text: existing?.accountHint ?? '',
    );
    final iccidCtrl = TextEditingController(
      text:
          existing?.iccid ??
          (_ledgers.isNotEmpty
              ? _ledgers.first.iccid
              : (widget.connectedCards.isNotEmpty
                    ? widget.connectedCards.first.iccid
                    : '')),
    );
    final phoneCtrl = TextEditingController(
      text:
          existing?.phoneNumber ??
          (_ledgers.isNotEmpty ? (_ledgers.first.phoneNumber ?? '') : ''),
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var category = existing?.category ?? 'other';
    String? error;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setModal) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 20,
          ),
          contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
          title: Text(existing == null ? '登记服务绑定' : '编辑服务绑定'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (existing == null) ...[
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final preset in _servicePresets)
                          ActionChip(
                            label: Text(preset.$1),
                            onPressed: () => setModal(() {
                              serviceCtrl.text = preset.$1;
                              category = preset.$2;
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: serviceCtrl,
                    decoration: const InputDecoration(
                      labelText: '服务 / App 名称 *',
                      hintText: '如 Telegram / Wise / OpenAI',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: accountCtrl,
                    decoration: const InputDecoration(
                      labelText: '账号标识',
                      hintText: '邮箱 / 用户名（可选）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_ledgers.isNotEmpty || widget.connectedCards.isNotEmpty) ...[
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final l in _ledgers)
                          ActionChip(
                            label: Text(l.displayLabel ?? l.iccid),
                            onPressed: () => setModal(() {
                              iccidCtrl.text = l.iccid;
                              if (l.phoneNumber != null) {
                                phoneCtrl.text = l.phoneNumber!;
                              }
                            }),
                          ),
                        for (final c in widget.connectedCards)
                          if (!_ledgers.any(
                            (l) =>
                                l.iccid ==
                                CardLedgerService.normalizeIccid(c.iccid),
                          ))
                            ActionChip(
                              label: Text(c.label),
                              onPressed: () => setModal(() {
                                iccidCtrl.text = c.iccid;
                              }),
                            ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  TextField(
                    controller: iccidCtrl,
                    decoration: const InputDecoration(
                      labelText: '绑定卡 ICCID *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: phoneCtrl,
                    decoration: const InputDecoration(
                      labelText: '绑定号码',
                      hintText: '可选',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(
                      labelText: '服务分类',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final e in _categoryLabels.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setModal(() => category = v ?? 'other'),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '备注',
                      hintText: '如 2FA 恢复码存放位置',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                final svc = serviceCtrl.text.trim();
                final iccid = CardLedgerService.normalizeIccid(iccidCtrl.text);
                if (svc.isEmpty || iccid.isEmpty) {
                  setModal(() => error = '请填写服务名称和绑定卡 ICCID');
                  return;
                }
                final now = DateTime.now().millisecondsSinceEpoch;
                if (existing == null) {
                  await _ledger.addBinding(
                    BoundServiceEntry(
                      iccid: iccid,
                      phoneNumber: phoneCtrl.text.trim().isEmpty
                          ? null
                          : phoneCtrl.text.trim(),
                      serviceName: svc,
                      accountHint: accountCtrl.text.trim().isEmpty
                          ? null
                          : accountCtrl.text.trim(),
                      category: category,
                      notes: notesCtrl.text.trim().isEmpty
                          ? null
                          : notesCtrl.text.trim(),
                      createdAtMs: now,
                      updatedAtMs: now,
                    ),
                  );
                } else {
                  await _ledger.updateBinding(
                    existing.copyWith(
                      iccid: iccid,
                      phoneNumber: phoneCtrl.text.trim().isEmpty
                          ? null
                          : phoneCtrl.text.trim(),
                      serviceName: svc,
                      accountHint: accountCtrl.text.trim().isEmpty
                          ? null
                          : accountCtrl.text.trim(),
                      category: category,
                      notes: notesCtrl.text.trim().isEmpty
                          ? null
                          : notesCtrl.text.trim(),
                    ),
                  );
                }
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(true);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    for (final c in [serviceCtrl, accountCtrl, iccidCtrl, phoneCtrl, notesCtrl]) {
      c.dispose();
    }
    if (saved == true) await _reload();
  }

  Future<void> _openMigrateDialog(BoundServiceEntry entry) async {
    if (entry.id == null) return;
    final toIccidCtrl = TextEditingController();
    final toPhoneCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 20,
        ),
        contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
        title: Text('换绑「${entry.serviceName}」'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('原卡：${_labelForIccid(entry.iccid)}'),
              const SizedBox(height: 10),
              if (_ledgers.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final l in _ledgers)
                      if (l.iccid != entry.iccid)
                        ActionChip(
                          label: Text(l.displayLabel ?? l.iccid),
                          onPressed: () {
                            toIccidCtrl.text = l.iccid;
                            if (l.phoneNumber != null) {
                              toPhoneCtrl.text = l.phoneNumber!;
                            }
                          },
                        ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: toIccidCtrl,
                decoration: const InputDecoration(
                  labelText: '目标卡 ICCID *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: toPhoneCtrl,
                decoration: const InputDecoration(
                  labelText: '目标号码（可选）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: '换绑原因备注',
                  hintText: '如：旧卡停机前迁移 2FA',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final target = CardLedgerService.normalizeIccid(toIccidCtrl.text);
              if (target.isEmpty) return;
              await _ledger.migrateBinding(
                bindingId: entry.id!,
                toIccid: target,
                toPhoneNumber: toPhoneCtrl.text.trim().isEmpty
                    ? null
                    : toPhoneCtrl.text.trim(),
                note: noteCtrl.text.trim().isEmpty
                    ? null
                    : noteCtrl.text.trim(),
              );
              if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(true);
            },
            child: const Text('确认换绑'),
          ),
        ],
      ),
    );

    toIccidCtrl.dispose();
    toPhoneCtrl.dispose();
    noteCtrl.dispose();
    if (ok == true) await _reload();
  }

  void _showHistorySheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '服务换绑审计记录',
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            if (_history.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('暂无换绑历史', textAlign: TextAlign.center),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _history.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final h = _history[idx];
                    final dt = DateTime.fromMillisecondsSinceEpoch(
                      h.changedAtMs,
                    );
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(h.serviceName),
                      subtitle: Text(
                        '${_labelForIccid(h.fromIccid)} → ${_labelForIccid(h.toIccid)}'
                        '${h.note != null ? '\n${h.note}' : ''}',
                      ),
                      trailing: Text(
                        DateFormat('MM-dd HH:mm').format(dt),
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openBatchImportDialog() async {
    final existingKeys = _ledgers
        .map((e) => CardLedgerService.canonicalIccidKey(e.iccid))
        .toSet();
    final candidates = widget.connectedCards
        .where(
          (c) =>
              !existingKeys.contains(CardLedgerService.canonicalIccidKey(c.iccid)),
        )
        .toList();
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前芯片上的卡片已全部收录到保号账本中。')),
      );
      return;
    }

    final selected = <String>{
      for (final c in candidates)
        if (!c.label.toLowerCase().contains('bootstrap') &&
            !c.label.toLowerCase().contains('estk'))
          c.iccid,
    };
    if (selected.isEmpty) {
      selected.addAll(candidates.map((c) => c.iccid));
    }
    var cycleDays = 180;
    var startDate = DateTime.now();
    var enableCron = true;

    final importedCount = await showDialog<int>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setModal) {
          final previewNext = CardLedgerService.computeNextExpiry(
            cycleDays: cycleDays,
            fromToday: true,
            now: startDate,
          );
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 20,
            ),
            contentPadding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
            title: const Text('一键导入当前芯片卡片'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '勾选要加入保号账本的卡片（共 ${candidates.length} 张未录入）：',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    for (final c in candidates)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(c.iccid),
                        onChanged: (v) => setModal(() {
                          if (v == true) {
                            selected.add(c.iccid);
                          } else {
                            selected.remove(c.iccid);
                          }
                        }),
                        title: Text(c.label),
                        subtitle: Text(
                          c.iccid,
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    const Divider(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final d in const [30, 90, 180])
                          ChoiceChip(
                            label: Text('每 $d 天'),
                            selected: cycleDays == d,
                            onSelected: (_) => setModal(() => cycleDays = d),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: startDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2040),
                        );
                        if (picked != null) setModal(() => startDate = picked);
                      },
                      icon: const Icon(Icons.history_rounded, size: 16),
                      label: Text(
                        '起始/上次保号日：${DateFormat('yyyy-MM-dd').format(startDate)} → 下次 ${DateFormat('yyyy-MM-dd').format(previewNext)}',
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        '同时开启 TG 定时自动切卡保号',
                        style: TextStyle(fontSize: 13),
                      ),
                      value: enableCron,
                      onChanged: (v) => setModal(() => enableCron = v),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(0),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: selected.isEmpty
                    ? null
                    : () async {
                        var count = 0;
                        final now = DateTime.now().millisecondsSinceEpoch;
                        final nextExp = CardLedgerService.computeNextExpiry(
                          cycleDays: cycleDays,
                          fromToday: true,
                          now: startDate,
                        );
                        final cronAnchor =
                            CardLedgerService.cronAnchorMsForExpiry(
                              nextExp,
                              cycleDays,
                            );
                        for (final c in candidates) {
                          if (!selected.contains(c.iccid)) continue;
                          String? msisdn;
                          try {
                            msisdn = await DatabaseService().getMsisdn(c.iccid);
                          } catch (_) {}
                          await _ledger.upsertLedger(
                            ProfileLedgerEntry(
                              iccid: c.iccid,
                              displayLabel: c.label,
                              phoneNumber: (msisdn?.isNotEmpty ?? false)
                                  ? msisdn
                                  : null,
                              currency: 'GBP',
                              cycleDays: cycleDays,
                              lastKeepaliveMs: startDate.millisecondsSinceEpoch,
                              nextExpiryMs: nextExp.millisecondsSinceEpoch,
                              keepaliveMethod: enableCron
                                  ? '自动切卡驻网 3 分钟 (TG 定时保号)'
                                  : 'VoWiFi 发一条短信',
                              updatedAtMs: now,
                            ),
                          );
                          if (enableCron) {
                            await RemoteGatewayService.instance
                                .upsertCronKeepAliveRuleFromLedger(
                                  iccid: c.iccid,
                                  alias: c.label,
                                  intervalDays: cycleDays,
                                  lastRunEpochMillis: cronAnchor,
                                );
                          }
                          count++;
                        }
                        if (dialogCtx.mounted) {
                          Navigator.of(dialogCtx).pop(count);
                        }
                      },
                child: Text('导入 (${selected.length} 张)'),
              ),
            ],
          );
        },
      ),
    );

    if (importedCount != null && importedCount > 0) {
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已批量导入 $importedCount 张卡片到保号账本${enableCron ? '并同步开启 TG 定时保号' : ''}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = CardLedgerService.summarize(_ledgers, _bindings);

    return Scaffold(
      appBar: AppBar(
        title: const Text('保号账本与服务绑定'),
        actions: [
          if (_tabs.index != 2 && widget.connectedCards.isNotEmpty)
            IconButton(
              tooltip: '一键导入当前芯片卡片',
              icon: const Icon(Icons.playlist_add_check_rounded),
              onPressed: _openBatchImportDialog,
            ),
          if (_tabs.index == 2)
            IconButton(
              tooltip: '换绑记录',
              icon: const Icon(Icons.history_rounded),
              onPressed: _showHistorySheet,
            ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(icon: Icon(Icons.account_balance_wallet_outlined), text: '账本资产'),
            Tab(icon: Icon(Icons.calendar_month_outlined), text: '保号日历'),
            Tab(icon: Icon(Icons.link_rounded), text: '服务绑定'),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _tabs.index == 2 ? _openBindingDialog : _openLedgerDialog,
        icon: const Icon(Icons.add),
        label: Text(_tabs.index == 2 ? '登记绑定' : '新增卡账本'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [
                _buildAssetsTab(summary),
                _buildCalendarTab(),
                _buildBindingsTab(),
              ],
            ),
    );
  }

  Widget _buildAssetsTab(LedgerSummary summary) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '资产与保号总览',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    _metricChip('在管卡数', '${summary.totalCards} 张', null),
                    _metricChip(
                      'TG 定时切卡',
                      '${_cronRules.length} 张',
                      _cronRules.isNotEmpty ? Colors.teal : null,
                    ),
                    _metricChip('已绑定服务', '${summary.totalBindings} 项', null),
                    if (summary.expiredCount > 0)
                      _metricChip(
                        '已过期',
                        '${summary.expiredCount} 张',
                        theme.colorScheme.error,
                      ),
                    _metricChip(
                      '7 天内到期',
                      '${summary.expiring7DaysCount} 张',
                      summary.expiring7DaysCount > 0 ? Colors.orange : null,
                    ),
                    _metricChip('30 天内到期', '${summary.expiring30DaysCount} 张', null),
                  ],
                ),
                if (summary.balanceByCurrency.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '总余额：${summary.balanceByCurrency.entries.map((e) => '${e.key} ${e.value.toStringAsFixed(2)}').join('  ·  ')}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                if (summary.estimatedMonthlyCostByCurrency.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '月均保号成本估算：${summary.estimatedMonthlyCostByCurrency.entries.map((e) => '${e.key} ${e.value.toStringAsFixed(2)}/月').join('  ·  ')}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_ledgers.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Text(
                  '还没有记录任何保号账本。\n点击右下角「新增卡账本」单独录入，或一键导入当前芯片上的全部卡片。',
                  textAlign: TextAlign.center,
                ),
                if (widget.connectedCards.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: _openBatchImportDialog,
                    icon: const Icon(Icons.playlist_add_check_rounded),
                    label: Text('一键导入当前芯片卡片 (${widget.connectedCards.length})'),
                  ),
                ],
              ],
            ),
          )
        else
          for (final entry in _ledgers) _buildLedgerCard(entry),
      ],
    );
  }

  Widget _buildLedgerCard(ProfileLedgerEntry entry) {
    final theme = Theme.of(context);
    final tokens = PilotThemeTokens.of(context);
    final days = entry.daysUntilExpiry();
    final cycle = (entry.cycleDays ?? 180).clamp(1, 3650);
    final ringProgress = days == null
        ? 1.0
        : (days <= 0 ? 0.0 : (days / cycle).clamp(0.03, 1.0));
    final cronRule = _cronRuleFor(entry.iccid);
    final boundCount = _bindings.where((b) => b.iccid == entry.iccid).length;
    final urgencyColor = days == null
        ? null
        : (days < 0
              ? tokens.danger
              : (days <= 7 ? tokens.warning : tokens.secondary));

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (days != null) ...[
                  KeepAliveRingDial(
                    progress: ringProgress,
                    centerText: days < 0 ? '-${-days}d' : '${days}d',
                    subText: days < 0 ? '过期' : '余量',
                    size: 48,
                    accentColor: urgencyColor,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          IsoCountryBadge(
                            iccid: entry.iccid,
                            carrierHint: entry.displayLabel,
                            compact: true,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              entry.displayLabel ?? entry.iccid,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'ICCID: ${entry.iccid}'
                        '${entry.phoneNumber != null ? '  ·  ${entry.phoneNumber}' : ''}'
                        '${entry.secondaryPhoneNumber != null ? ' / ${entry.secondaryPhoneNumber}' : ''}',
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (days != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: urgencyColor!.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      days < 0
                          ? '已过期 ${-days} 天'
                          : (days == 0 ? '今日到期' : '剩余 $days 天'),
                      style: tokens.tabularStyle(
                        fontSize: 11,
                        color: urgencyColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (entry.balance != null)
                  _metricChip(
                    '余额',
                    '${entry.currency} ${entry.balance!.toStringAsFixed(2)}',
                    null,
                  ),
                if (entry.cycleDays != null)
                  _metricChip(
                    '周期',
                    '${entry.cycleDays} 天${entry.cycleCost != null ? ' / ${entry.currency} ${entry.cycleCost!.toStringAsFixed(2)}' : ''}',
                    null,
                  ),
                if (entry.nextExpiry != null)
                  _metricChip(
                    '下次截止',
                    DateFormat('yyyy-MM-dd').format(entry.nextExpiry!),
                    urgencyColor,
                  ),
                if (boundCount > 0)
                  _metricChip('已绑服务', '$boundCount 项', theme.colorScheme.primary),
                _metricChip(
                  'TG 自动切卡',
                  cronRule != null ? '已开 · 每 ${cronRule.intervalDays} 天' : '未开启',
                  cronRule != null ? Colors.teal : null,
                ),
              ],
            ),
            if (entry.keepaliveMethod != null &&
                entry.keepaliveMethod!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '保号方式：${entry.keepaliveMethod}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (widget.onLaunchKeepAliveVoWifi != null)
                  FilledButton.icon(
                    onPressed: () => _launchKeepAliveVoWifi(entry),
                    icon: const Icon(Icons.wifi_calling_3, size: 16),
                    label: const Text('VoWiFi 保号'),
                  ),
                FilledButton.tonalIcon(
                  onPressed: () => _confirmKeepAlive(entry),
                  icon: const Icon(Icons.check_circle_outline, size: 18),
                  label: const Text('标记已保号'),
                ),
                OutlinedButton.icon(
                  onPressed: _runningKeepAliveNow
                      ? null
                      : () => _runCronKeepAliveNow(entry),
                  icon: const Icon(Icons.bolt_rounded, size: 16),
                  label: const Text('立即切卡保号'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _toggleAutoCronForEntry(entry),
                  icon: Icon(
                    cronRule != null
                        ? Icons.schedule_rounded
                        : Icons.add_alarm_rounded,
                    size: 16,
                  ),
                  label: Text(cronRule != null ? '关闭自动切卡' : '开启自动切卡'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openLedgerDialog(existing: entry),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  onPressed: () async {
                    await _ledger.deleteLedger(entry.iccid);
                    await RemoteGatewayService.instance
                        .removeCronKeepAliveRuleByIccid(entry.iccid);
                    await _reload();
                  },
                  child: const Text('删除'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendarTab() {
    final buckets = <String, List<ProfileLedgerEntry>>{
      '已过期（请立即处理）': [],
      '7 天内到期': [],
      '30 天内到期': [],
      '30 天以上': [],
      '未设置保号到期日': [],
    };
    for (final e in _ledgers) {
      final d = e.daysUntilExpiry();
      if (d == null) {
        buckets['未设置保号到期日']!.add(e);
      } else if (d < 0) {
        buckets['已过期（请立即处理）']!.add(e);
      } else if (d <= 7) {
        buckets['7 天内到期']!.add(e);
      } else if (d <= 30) {
        buckets['30 天内到期']!.add(e);
      } else {
        buckets['30 天以上']!.add(e);
      }
    }

    final nonEmpty = buckets.entries.where((e) => e.value.isNotEmpty).toList();
    if (nonEmpty.isEmpty) {
      return const Center(child: Text('暂无保号排期，请先在「账本资产」中添加卡片。'));
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
      children: [
        for (final section in nonEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '${section.key} (${section.value.length})',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          for (final entry in section.value)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(entry.displayLabel ?? entry.iccid),
                subtitle: Text(
                  '${entry.nextExpiry != null ? DateFormat('yyyy-MM-dd').format(entry.nextExpiry!) : '无截止日'}'
                  '${entry.keepaliveMethod != null ? '  ·  ${entry.keepaliveMethod}' : ''}',
                ),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    if (widget.onLaunchKeepAliveVoWifi != null)
                      IconButton(
                        tooltip: '去 VoWiFi 发保号短信',
                        icon: const Icon(Icons.wifi_calling_3),
                        onPressed: () => _launchKeepAliveVoWifi(entry),
                      ),
                    FilledButton.tonal(
                      onPressed: () => _confirmKeepAlive(entry),
                      child: const Text('已保号'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildBindingsTab() {
    final query = _bindingSearch.text.trim().toLowerCase();
    final visible = _bindings.where((b) {
      if (query.isEmpty) return true;
      return b.serviceName.toLowerCase().contains(query) ||
          (b.accountHint?.toLowerCase().contains(query) ?? false) ||
          (b.phoneNumber?.toLowerCase().contains(query) ?? false) ||
          b.iccid.toLowerCase().contains(query) ||
          _labelForIccid(b.iccid).toLowerCase().contains(query);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _bindingSearch,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: '搜索服务、号码或 ICCID',
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '暂无服务绑定记录。\n登记 Telegram / PayPal / Wise / OpenAI 等账号对应的 ICCID 后，删除 eSIM 时会自动弹出防误删提醒。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                  itemCount: visible.length,
                  itemBuilder: (_, idx) {
                    final b = visible[idx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                b.serviceName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                _categoryLabels[b.category] ?? '其他',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          '卡：${_labelForIccid(b.iccid)}'
                          '${b.phoneNumber != null ? ' (${b.phoneNumber})' : ''}'
                          '${b.accountHint != null ? '\n账号：${b.accountHint}' : ''}'
                          '${b.notes != null ? '\n备注：${b.notes}' : ''}',
                        ),
                        isThreeLine: true,
                        trailing: PopupMenuButton<String>(
                          onSelected: (action) async {
                            if (action == 'edit') {
                              await _openBindingDialog(existing: b);
                            } else if (action == 'migrate') {
                              await _openMigrateDialog(b);
                            } else if (action == 'delete' && b.id != null) {
                              await _ledger.deleteBinding(b.id!);
                              await _reload();
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'migrate',
                              child: Text('换绑到另一张卡'),
                            ),
                            PopupMenuItem(value: 'edit', child: Text('编辑')),
                            PopupMenuItem(value: 'delete', child: Text('删除')),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _metricChip(String label, String value, Color? color) {
    final theme = Theme.of(context);
    final fg = color ?? theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$label: $value',
        style: theme.textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
