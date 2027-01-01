import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';

import '../l10n/app_localizations.dart';
import '../services/card_ledger_service.dart';
import '../services/database_service.dart';
import '../services/physical_sim_slot_service.dart';
import '../services/remote_gateway_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/swallowed_error.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';

/// Lightweight descriptor passed from ProfilesScreen so the ledger can offer
/// 1-tap selection of currently connected SIM/eSIM profiles.
class ConnectedCardRef {
  const ConnectedCardRef({
    required this.iccid,
    required this.label,
    this.phoneNumber,
  });

  final String iccid;
  final String label;
  final String? phoneNumber;
}

class _SelectableCardOption {
  const _SelectableCardOption({
    required this.iccid,
    required this.canonicalKey,
    required this.label,
    this.phoneNumber,
  });

  final String iccid;
  final String canonicalKey;
  final String label;
  final String? phoneNumber;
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
  static final Logger _log = Logger('CardLedgerPage');

  static DateTime _clampPickerDate(
    DateTime candidate,
    DateTime minDate,
    DateTime maxDate,
  ) {
    if (candidate.isBefore(minDate)) return minDate;
    if (candidate.isAfter(maxDate)) return maxDate;
    return candidate;
  }

  late final CardLedgerService _ledger = widget.service ?? CardLedgerService();
  late final TabController _tabs = TabController(
    length: 3,
    vsync: this,
    initialIndex: widget.initialTab.clamp(0, 2),
  );
  final _bindingSearch = TextEditingController();
  final Set<String> _completingIccids = <String>{};

  List<ProfileLedgerEntry> _ledgers = const [];
  List<BoundServiceEntry> _bindings = const [];
  List<BindingHistoryEntry> _history = const [];
  Map<String, KeepAliveCronRule> _cronRules = const {};
  String? _selectedLedgerIccid;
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
      final loadedLedgers = results[0] as List<ProfileLedgerEntry>;
      setState(() {
        _cronRules = cronMap;
        _ledgers = loadedLedgers;
        _bindings = results[1] as List<BoundServiceEntry>;
        _history = results[2] as List<BindingHistoryEntry>;
        if (loadedLedgers.isEmpty) {
          _selectedLedgerIccid = null;
        } else if (_selectedLedgerIccid == null ||
            !loadedLedgers.any((e) => e.iccid == _selectedLedgerIccid)) {
          _selectedLedgerIccid = loadedLedgers.first.iccid;
        }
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

  static final RegExp _physSlotKeyPattern = RegExp(
    r'^PHYS_SLOT_(\d+)_',
    caseSensitive: false,
  );

  int? _resolveBuiltInPhysicalSlotIndex(String iccid) {
    final norm = CardLedgerService.normalizeIccid(iccid);
    final m = _physSlotKeyPattern.firstMatch(norm);
    if (m != null) {
      return int.tryParse(m.group(1) ?? '');
    }
    final canon = CardLedgerService.canonicalIccidKey(norm);
    if (canon.isEmpty) return null;
    for (final s in PhysicalSimSlotService.instance.slots) {
      if (!s.cardPresent || s.isEuicc) continue;
      if (PhysicalSimSlotService.instance.isKnownEuiccSlot(s.slotIndex)) {
        continue;
      }
      final slotIccid = s.normalizedIccid;
      if (slotIccid != null &&
          CardLedgerService.canonicalIccidKey(slotIccid) == canon) {
        return s.slotIndex;
      }
    }
    return null;
  }

  Future<void> _runCronKeepAliveNow(ProfileLedgerEntry entry) async {
    if (_runningKeepAliveNow) return;
    final physSlotIdx = _resolveBuiltInPhysicalSlotIndex(entry.iccid);
    if (physSlotIdx != null) {
      setState(() => _runningKeepAliveNow = true);
      try {
        await PhysicalSimSlotService.instance.refresh(silent: true);
        final slot = PhysicalSimSlotService.instance.slotAt(physSlotIdx);
        final caps = PhysicalSimSlotService.instance.capabilities;
        if (slot != null && slot.enabled) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '「${entry.displayLabel ?? entry.iccid}」当前已开启在网，可直接点击「标记已保号」更新周期。',
              ),
            ),
          );
          return;
        }
        if (!caps.canDirectToggle) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                caps.shizukuRunning
                    ? '请先在首页切至 SIM ${physSlotIdx + 1} 授权 Shizuku，即可一键 5 分钟临时开卡驻网保号。'
                    : '内置普通实体卡免 Root 自动开关需开启 Shizuku 服务，或跳转系统双卡设置手动开启。',
              ),
              action: SnackBarAction(
                label: '系统双卡',
                onPressed: () => unawaited(
                  PhysicalSimSlotService.instance.openSystemSimSettings(),
                ),
              ),
            ),
          );
          return;
        }
        final res = await PhysicalSimSlotService.instance.startTemporaryEnable(
          physSlotIdx,
        );
        if (!mounted) return;
        if (res.ok) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '已临时开启「${entry.displayLabel ?? entry.iccid}」驻网 5 分钟（已关漫游流量，到期自动关回省电）',
              ),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '开启实体卡槽失败：${res.errorMessage ?? res.errorCode ?? '未知错误'}',
              ),
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _runningKeepAliveNow = false);
      }
      return;
    }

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
    final canon = CardLedgerService.canonicalIccidKey(iccid);
    final norm = CardLedgerService.normalizeIccid(iccid);
    for (final l in _ledgers) {
      if (CardLedgerService.canonicalIccidKey(l.iccid) == canon &&
          (l.displayLabel?.trim().isNotEmpty ?? false)) {
        return l.displayLabel!.trim();
      }
    }
    for (final c in widget.connectedCards) {
      if (CardLedgerService.canonicalIccidKey(c.iccid) == canon &&
          c.label.trim().isNotEmpty) {
        return c.label.trim();
      }
    }
    final physMatch = RegExp(
      r'^PHYS_SLOT_(\d+)_',
      caseSensitive: false,
    ).firstMatch(norm);
    if (physMatch != null) {
      final slotNum = (int.tryParse(physMatch.group(1) ?? '') ?? 0) + 1;
      return '内置 SIM $slotNum';
    }
    if (norm.length > 10) {
      return '${norm.substring(0, 6)}…${norm.substring(norm.length - 4)}';
    }
    return norm;
  }

  List<_SelectableCardOption> _collectCardOptions({String? prioritizeIccid}) {
    final byCanon = <String, _SelectableCardOption>{};
    for (final l in _ledgers) {
      final canon = CardLedgerService.canonicalIccidKey(l.iccid);
      if (canon.isEmpty) continue;
      final label = (l.displayLabel?.trim().isNotEmpty ?? false)
          ? l.displayLabel!.trim()
          : l.iccid;
      final phone = (l.phoneNumber?.trim().isNotEmpty ?? false)
          ? l.phoneNumber!.trim()
          : null;
      byCanon[canon] = _SelectableCardOption(
        iccid: l.iccid,
        canonicalKey: canon,
        label: label,
        phoneNumber: phone,
      );
    }
    for (final c in widget.connectedCards) {
      final norm = CardLedgerService.normalizeIccid(c.iccid);
      final canon = CardLedgerService.canonicalIccidKey(norm);
      if (canon.isEmpty) continue;
      final existing = byCanon[canon];
      final cleanPhone = (c.phoneNumber?.trim().isNotEmpty ?? false)
          ? c.phoneNumber!.trim()
          : null;
      if (existing == null) {
        byCanon[canon] = _SelectableCardOption(
          iccid: norm,
          canonicalKey: canon,
          label: c.label.trim().isNotEmpty ? c.label.trim() : norm,
          phoneNumber: cleanPhone,
        );
      } else if (existing.phoneNumber == null && cleanPhone != null) {
        byCanon[canon] = _SelectableCardOption(
          iccid: existing.iccid,
          canonicalKey: canon,
          label: existing.label,
          phoneNumber: cleanPhone,
        );
      }
    }
    final list = byCanon.values.toList();
    if (prioritizeIccid != null && prioritizeIccid.trim().isNotEmpty) {
      final targetCanon = CardLedgerService.canonicalIccidKey(prioritizeIccid);
      final idx = list.indexWhere((o) => o.canonicalKey == targetCanon);
      if (idx > 0) {
        final item = list.removeAt(idx);
        list.insert(0, item);
      }
    }
    return list;
  }

  (Color, IconData) _categoryStyle(String category, PilotThemeTokens tokens) =>
      switch (category) {
        'social' => (tokens.cyan, Icons.forum_rounded),
        'finance' => (tokens.gold, Icons.account_balance_rounded),
        'ai' => (tokens.violet, Icons.auto_awesome_rounded),
        'cloud' => (tokens.primary, Icons.cloud_done_rounded),
        'shopping' => (tokens.rose, Icons.shopping_bag_rounded),
        _ => (tokens.secondary, Icons.verified_user_rounded),
      };

  Widget _buildSelectablePill({
    required PilotThemeTokens tokens,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Widget? leading,
    Color? activeTone,
    Key? pillKey,
  }) {
    final tone = activeTone ?? tokens.primary;
    final bg = selected
        ? (activeTone == null
              ? tokens.surfaceActive
              : tone.withValues(alpha: tokens.isDark ? 0.18 : 0.11))
        : tokens.surfaceElevated;
    final borderColor = selected
        ? (activeTone == null
              ? tokens.borderActive
              : tone.withValues(alpha: 0.65))
        : tokens.border;
    return Material(
      key: pillKey,
      color: bg,
      borderRadius: BorderRadius.circular(tokens.smallRadius),
      child: InkWell(
        borderRadius: BorderRadius.circular(tokens.smallRadius),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 10.5, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.smallRadius),
            border: Border.all(
              color: borderColor,
              width: selected ? 1.45 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading != null) ...[
                leading,
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? tone : tokens.textPrimary,
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 5),
                Icon(Icons.check_rounded, size: 15, color: tone),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTwoRowHorizontalPills(List<Widget> pills) {
    if (pills.length <= 4) {
      return Wrap(spacing: 8, runSpacing: 8, children: pills);
    }
    final split = (pills.length + 1) ~/ 2;
    final row1 = pills.sublist(0, split);
    final row2 = pills.sublist(split);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < row1.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                row1[i],
              ],
            ],
          ),
          if (row2.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < row2.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  row2[i],
                ],
              ],
            ),
          ],
        ],
      ),
    );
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

    Animation<double>? routeAnim;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        routeAnim = ModalRoute.of(dialogCtx)?.animation;
        return StatefulBuilder(
          builder: (context, setModal) {
            final tokens = PilotThemeTokens.of(context);
            return SimpleDialogContainer(
            title: existing == null ? '新增号码 / 卡账本' : '编辑卡账本',
            secondaryActionLabel: '取消',
            onSecondaryAction: () => Navigator.of(dialogCtx).pop(false),
            primaryActionLabel: '保存',
            onPrimaryAction: () async {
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
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (existing == null && widget.connectedCards.isNotEmpty) ...[
                    Text(
                      '快速填入当前读卡器中的卡片：',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _buildTwoRowHorizontalPills([
                      for (final c in widget.connectedCards)
                        _buildSelectablePill(
                          tokens: tokens,
                          label: c.label,
                          selected:
                              CardLedgerService.canonicalIccidKey(
                                iccidCtrl.text,
                              ) ==
                              CardLedgerService.canonicalIccidKey(c.iccid),
                          leading: IsoCountryBadge(
                            iccid: c.iccid,
                            carrierHint: c.label,
                            compact: true,
                          ),
                          onTap: () async {
                            FocusManager.instance.primaryFocus?.unfocus();
                            unawaited(HapticFeedback.selectionClick());
                            final prevMatched = widget.connectedCards.where(
                              (x) =>
                                  CardLedgerService.canonicalIccidKey(
                                    x.iccid,
                                  ) ==
                                  CardLedgerService.canonicalIccidKey(
                                    iccidCtrl.text,
                                  ),
                            );
                            final prevAutoLabel = prevMatched.isNotEmpty
                                ? prevMatched.first.label
                                : null;
                            iccidCtrl.text = c.iccid;
                            if (labelCtrl.text.trim().isEmpty ||
                                labelCtrl.text.trim() == prevAutoLabel) {
                              labelCtrl.text = c.label;
                            }
                            final directPhone =
                                (c.phoneNumber?.trim().isNotEmpty ?? false)
                                    ? c.phoneNumber!.trim()
                                    : '';
                            phoneCtrl.text = directPhone;
                            if (_resolveBuiltInPhysicalSlotIndex(c.iccid) !=
                                    null &&
                                methodCtrl.text.trim() == 'VoWiFi 发一条短信') {
                              methodCtrl.text = '基带漫游收码 / 充值续期保号';
                            }
                            setModal(() {});
                            if (directPhone.isEmpty) {
                              try {
                                final msisdn = await DatabaseService()
                                    .getMsisdn(c.iccid);
                                if (msisdn != null &&
                                    msisdn.trim().isNotEmpty &&
                                    CardLedgerService.canonicalIccidKey(
                                          iccidCtrl.text,
                                        ) ==
                                        CardLedgerService.canonicalIccidKey(
                                          c.iccid,
                                        )) {
                                  phoneCtrl.text = msisdn.trim();
                                  if (dialogCtx.mounted) setModal(() {});
                                }
                              } catch (e, st) {
                                logSwallowed(
                                  _log,
                                  'getMsisdn_ledgerQuickPick',
                                  e,
                                  st,
                                );
                              }
                            }
                          },
                        ),
                    ]),
                    const SizedBox(height: 10),
                  ],
                  PilotLabeledField(
                    label: 'ICCID *',
                    child: TextField(
                      controller: iccidCtrl,
                      enabled: existing == null,
                      style: tokens.tabularStyle(
                        fontSize: 13,
                        color: tokens.textPrimary,
                      ),
                      decoration: const InputDecoration(hintText: '8944...'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  PilotLabeledField(
                    label: '卡片名称',
                    child: TextField(
                      controller: labelCtrl,
                      decoration: const InputDecoration(
                        hintText: '如：英国 VOXI / 3HK / Ultra Paygo',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  PilotAdaptiveRow(
                    minWidth: 280,
                    children: [
                      PilotLabeledField(
                        label: '主手机号',
                        child: TextField(
                          controller: phoneCtrl,
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: '+44 7...',
                          ),
                        ),
                      ),
                      PilotLabeledField(
                        label: '副号（可选）',
                        child: TextField(
                          controller: phone2Ctrl,
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: '一卡双号可选',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PilotAdaptiveRow(
                    minWidth: 320,
                    flexes: const [26, 37, 37],
                    children: [
                      PilotLabeledField(
                        label: '币种',
                        child: TextField(
                          controller: currencyCtrl,
                          textCapitalization: TextCapitalization.characters,
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: 'GBP',
                          ),
                        ),
                      ),
                      PilotLabeledField(
                        label: '当前余额',
                        child: TextField(
                          controller: balanceCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(hintText: '0.00'),
                        ),
                      ),
                      PilotLabeledField(
                        label: '周期(天)',
                        child: TextField(
                          controller: daysCtrl,
                          keyboardType: TextInputType.number,
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: '180 / 90',
                          ),
                          onChanged: (v) {
                            final d = int.tryParse(v.trim());
                            if (d != null &&
                                d > 0 &&
                                lastKeepaliveDate != null) {
                              setModal(() {
                                nextExpiry =
                                    CardLedgerService.computeNextExpiry(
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
                  PilotAdaptiveRow(
                    minWidth: 285,
                    flexes: const [38, 62],
                    children: [
                      PilotLabeledField(
                        label: '单次成本',
                        child: TextField(
                          controller: costCtrl,
                          keyboardType:
                              const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: '如 0.15',
                          ),
                        ),
                      ),
                      PilotLabeledField(
                        label: '保号方式',
                        child: TextField(
                          controller: methodCtrl,
                          decoration: const InputDecoration(
                            hintText: '每 180 天发短信 / 充值',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PilotAdaptiveRow(
                    minWidth: 285,
                    flexes: const [44, 56],
                    children: [
                      PilotLabeledField(
                        label: '保号短信接收号',
                        child: TextField(
                          controller: smsPeerCtrl,
                          style: tokens.tabularStyle(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                          decoration: const InputDecoration(
                            hintText: '+44... 或 150',
                          ),
                        ),
                      ),
                      PilotLabeledField(
                        label: '保号短信模板',
                        child: TextField(
                          controller: smsBodyCtrl,
                          decoration: const InputDecoration(
                            hintText: '可选，如 Hi / BAL',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final minDate = DateTime(2020);
                            final today = DateTime.now();
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _clampPickerDate(
                                lastKeepaliveDate ?? today,
                                minDate,
                                today,
                              ),
                              firstDate: minDate,
                              lastDate: today,
                            );
                            if (picked != null) {
                              final cycle =
                                  int.tryParse(daysCtrl.text.trim()) ?? 180;
                              setModal(() {
                                lastKeepaliveDate = picked;
                                nextExpiry =
                                    CardLedgerService.computeNextExpiry(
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
                          tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                          onPressed: () =>
                              setModal(() => lastKeepaliveDate = null),
                          icon: const Icon(Icons.clear, size: 18),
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
                            final minDate = DateTime(2020);
                            final maxDate = DateTime(2040);
                            final candidate =
                                nextExpiry ??
                                CardLedgerService.computeNextExpiry(
                                  cycleDays: cycle,
                                  fromToday: true,
                                  now: lastKeepaliveDate,
                                );
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _clampPickerDate(
                                candidate,
                                minDate,
                                maxDate,
                              ),
                              firstDate: minDate,
                              lastDate: maxDate,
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
                          tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                          onPressed: () => setModal(() => nextExpiry = null),
                          icon: const Icon(Icons.clear, size: 18),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PilotLabeledField(
                    label: '备注',
                    child: TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(hintText: '套餐与实名备注…'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(tokens.smallRadius),
                    onTap: () => setModal(() => enableAutoCron = !enableAutoCron),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '同步开启定时自动切卡保号',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '与 Telegram /keepalive 实时双向同步：到期后自动切卡驻网 3 分钟并切回主卡',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          PilotSwitch(
                            value: enableAutoCron,
                            onChanged: (v) =>
                                setModal(() => enableAutoCron = v),
                            semanticLabel: '同步开启定时自动切卡保号',
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style: TextStyle(color: tokens.danger, fontSize: 12.5),
                    ),
                  ],
                ],
              ),
            ),
            );
          },
        );
      },
    );

    disposeControllersAfterModal(routeAnim, [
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
    ]);
    if (saved == true) await _reload();
  }

  Future<void> _launchKeepAliveVoWifi(ProfileLedgerEntry entry) async {
    final launcher = widget.onLaunchKeepAliveVoWifi;
    if (launcher == null) return;
    await launcher(entry);
    if (!mounted) return;
    final markNow = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '稍后再说',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: '保号短信已发送？',
          secondaryActionLabel: '稍后再说',
          onSecondaryAction: () => Navigator.of(ctx).pop(false),
          primaryActionLabel: '立即标记已保号',
          onPrimaryAction: () => Navigator.of(ctx).pop(true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              '是否立即将「${entry.displayLabel ?? entry.iccid}」标记为已完成本次保号并顺延到期日？',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: tokens.textSecondary,
              ),
            ),
          ),
        );
      },
    );
    if (markNow == true && mounted) {
      await _confirmKeepAlive(entry);
    }
  }

  Future<void> _confirmKeepAlive(ProfileLedgerEntry entry) async {
    final canonicalKey = CardLedgerService.canonicalIccidKey(entry.iccid);
    if (_completingIccids.contains(canonicalKey)) return;
    _completingIccids.add(canonicalKey);
    try {
      await _confirmKeepAliveInner(entry);
    } finally {
      _completingIccids.remove(canonicalKey);
    }
  }

  Future<void> _confirmKeepAliveInner(ProfileLedgerEntry entry) async {
    var fromToday = true;
    var completedAt = DateTime.now();
    var deductCost =
        entry.cycleCost != null &&
        entry.cycleCost! > 0 &&
        entry.balance != null;
    final cycle = entry.cycleDays ?? 180;

    final ok = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) => StatefulBuilder(
        builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);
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
                    : (deltaDays < 0
                          ? '（较原截止日提前 ${-deltaDays} 天）'
                          : '（与原截止日相同）'));
          return SimpleDialogContainer(
            title: '确认已完成本次保号',
            maxWidth: 440,
            secondaryActionLabel: '取消',
            onSecondaryAction: () => Navigator.of(dialogCtx).pop(false),
            primaryActionLabel: '确认已保号',
            onPrimaryAction: () => Navigator.of(dialogCtx).pop(true),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '卡片：${entry.displayLabel ?? entry.iccid}（周期 $cycle 天）',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final minDate = DateTime(2020);
                      final today = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _clampPickerDate(
                          completedAt,
                          minDate,
                          today,
                        ),
                        firstDate: minDate,
                        lastDate: today,
                      );
                      if (picked != null) {
                        setModal(() => completedAt = picked);
                      }
                    },
                    icon: const Icon(Icons.event_available_outlined, size: 18),
                    label: Text(
                      '实际完成日期：${DateFormat('yyyy-MM-dd').format(completedAt)}',
                      style: tokens.tabularStyle(fontSize: 13),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (entry.nextExpiry != null)
                    PilotSegmentedBar(
                      compact: true,
                      selectedIndex: fromToday ? 0 : 1,
                      onChanged: (idx) =>
                          setModal(() => fromToday = idx == 0),
                      items: const [
                        PilotSegmentItem(label: '按完成日重新起算'),
                        PilotSegmentItem(label: '按原到期日叠加'),
                      ],
                    ),
                  const SizedBox(height: 6),
                  Text(
                    fromToday
                        ? '完成日 + $cycle 天，提前完成会自动向后顺延'
                        : '在原截止日基础上直接 + $cycle 天（适合按月/年叠加续期套餐）',
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                  if (entry.cycleCost != null &&
                      entry.cycleCost! > 0 &&
                      entry.balance != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '从余额中扣除本次费用 (${entry.currency} ${entry.cycleCost!.toStringAsFixed(2)})',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          PilotSwitch(
                            value: deductCost,
                            semanticLabel: '扣除本次保号费用',
                            onChanged: (v) => setModal(() => deductCost = v),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: tokens.semanticPillDecoration(
                      tokens.primary,
                      radius: tokens.smallRadius + 1,
                    ),
                    child: Text(
                      '更新后下次到期日：${DateFormat('yyyy-MM-dd').format(previewDate)}$deltaText',
                      style: tokens.tabularStyle(
                        fontSize: 12.5,
                        weight: FontWeight.w700,
                        color: tokens.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (ok == true) {
      try {
        final updated = await _ledger.markKeepAliveDone(
          entry.iccid,
          fromToday: fromToday,
          deductedCost: deductCost ? entry.cycleCost : null,
          now: completedAt,
        );
        final hasCron = _cronRuleFor(entry.iccid) != null;
        if (hasCron) {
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
        }
        await _reload();
        if (!mounted) return;
        final nextLabel = updated?.nextExpiry != null
            ? DateFormat('yyyy-MM-dd').format(updated!.nextExpiry!)
            : '已更新';
        final syncSuffix = hasCron ? '（已同步 TG /keepalive）' : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '已更新「${entry.displayLabel ?? entry.iccid}」下次保号日为 $nextLabel$syncSuffix',
            ),
          ),
        );
      } catch (e, st) {
        logSwallowed(_log, 'markKeepAliveDone', e, st);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('更新保号记录失败，请稍后重试')),
        );
      }
    }
  }

  Future<void> _openBindingDialog({
    BoundServiceEntry? existing,
    String? presetIccid,
  }) async {
    final cardOptions = _collectCardOptions(
      prioritizeIccid: existing?.iccid ?? presetIccid,
    );
    final initialIccid =
        existing?.iccid ??
        (presetIccid != null && presetIccid.trim().isNotEmpty
            ? CardLedgerService.normalizeIccid(presetIccid)
            : (cardOptions.isNotEmpty ? cardOptions.first.iccid : ''));
    final initialCanon = CardLedgerService.canonicalIccidKey(initialIccid);
    _SelectableCardOption? findOptionByCanon(String canon) {
      if (canon.isEmpty) return null;
      for (final opt in cardOptions) {
        if (opt.canonicalKey == canon) return opt;
      }
      return null;
    }

    final initialMatchedOption = findOptionByCanon(initialCanon);
    final initialPhone = existing != null
        ? (existing.phoneNumber ?? '')
        : (initialMatchedOption?.phoneNumber ?? '');

    final serviceCtrl = TextEditingController(
      text: existing?.serviceName ?? '',
    );
    final accountCtrl = TextEditingController(
      text: existing?.accountHint ?? '',
    );
    final iccidCtrl = TextEditingController(text: initialIccid);
    final phoneCtrl = TextEditingController(text: initialPhone);
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var category = existing?.category ?? 'other';
    String? autoFilledPhone = existing == null ? initialPhone : null;
    var phoneLookupSeq = 0;
    String? error;
    String? serviceFieldError;
    String? iccidFieldError;
    final serviceSectionKey = GlobalKey();
    final iccidSectionKey = GlobalKey();

    void scrollSectionIntoView(
      GlobalKey key,
      BuildContext fallbackCtx, {
      bool scrollToTop = false,
    }) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = key.currentContext;
        if (ctx == null || !ctx.mounted) return;
        if (scrollToTop) {
          final scrollable = Scrollable.maybeOf(ctx);
          if (scrollable != null) {
            unawaited(
              scrollable.position.animateTo(
                0.0,
                duration: PilotThemeTokens.motionDuration(fallbackCtx),
                curve: Curves.easeOutCubic,
              ),
            );
            return;
          }
        }
        unawaited(
          Scrollable.ensureVisible(
            ctx,
            duration: PilotThemeTokens.motionDuration(fallbackCtx),
            curve: Curves.easeOutCubic,
            alignment: 0.05,
          ),
        );
      });
    }

    const dialogFieldScrollPadding = EdgeInsets.fromLTRB(20, 24, 20, 108);

    Animation<double>? bindRouteAnim;
    StateSetter? activeModalSetter;

    Future<void> tryLookupMsisdnFor(String targetIccid, int seq) async {
      final targetCanon = CardLedgerService.canonicalIccidKey(targetIccid);
      if (targetCanon.isEmpty) return;
      try {
        final msisdn = await DatabaseService().getMsisdn(targetIccid);
        final clean = msisdn?.trim() ?? '';
        if (clean.isEmpty || seq != phoneLookupSeq) return;
        if (CardLedgerService.canonicalIccidKey(iccidCtrl.text) !=
            targetCanon) {
          return;
        }
        if (phoneCtrl.text.trim().isNotEmpty) return;
        phoneCtrl.text = clean;
        autoFilledPhone = clean;
        activeModalSetter?.call(() {});
      } catch (e, st) {
        logSwallowed(_log, 'getMsisdn_bindingPick', e, st);
      }
    }

    if (existing == null && initialPhone.isEmpty && initialIccid.isNotEmpty) {
      unawaited(tryLookupMsisdnFor(initialIccid, ++phoneLookupSeq));
    }

    final saved = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        bindRouteAnim = anim1;
        return StatefulBuilder(
          builder: (context, setModal) {
            activeModalSetter = setModal;
            final tokens = PilotThemeTokens.of(context);
            final currentCanon = CardLedgerService.canonicalIccidKey(
              iccidCtrl.text,
            );
            final selectedOption = findOptionByCanon(currentCanon);
            final normalizedSvc = serviceCtrl.text.trim().toLowerCase();

            return SimpleDialogContainer(
              title: existing == null ? '登记服务绑定' : '编辑服务绑定',
              maxWidth: 460,
              secondaryActionLabel: '取消',
              onSecondaryAction: () => Navigator.of(dialogCtx).pop(false),
              primaryActionLabel: '保存',
              onPrimaryAction: () async {
                FocusManager.instance.primaryFocus?.unfocus();
                final svc = serviceCtrl.text.trim();
                final iccid = CardLedgerService.normalizeIccid(iccidCtrl.text);
                if (svc.isEmpty || iccid.isEmpty) {
                  setModal(() {
                    if (svc.isEmpty && iccid.isEmpty) {
                      serviceFieldError = '请选择或输入要绑定的服务名称';
                      iccidFieldError = '请选择要绑定的卡片或输入 ICCID';
                      error = '请先填写服务名称并选择一张绑定卡片';
                    } else if (svc.isEmpty) {
                      serviceFieldError = '请点选上方常用服务（如 Telegram）或输入应用名称';
                      iccidFieldError = null;
                      error = '还差一步：请在顶部选择或输入要绑定的服务名称';
                    } else {
                      serviceFieldError = null;
                      iccidFieldError = '请点选上方一张卡片，或手动输入卡片 ICCID';
                      error = '还差一步：请选择要绑定的卡片';
                    }
                  });
                  scrollSectionIntoView(
                    svc.isEmpty ? serviceSectionKey : iccidSectionKey,
                    dialogCtx,
                    scrollToTop: svc.isEmpty,
                  );
                  return;
                }
                final cleanPhone = phoneCtrl.text.trim().isEmpty
                    ? null
                    : phoneCtrl.text.trim();
                final cleanAccount = accountCtrl.text.trim().isEmpty
                    ? null
                    : accountCtrl.text.trim();
                final cleanNotes = notesCtrl.text.trim().isEmpty
                    ? null
                    : notesCtrl.text.trim();
                final now = DateTime.now().millisecondsSinceEpoch;
                if (existing == null) {
                  await _ledger.addBinding(
                    BoundServiceEntry(
                      iccid: iccid,
                      phoneNumber: cleanPhone,
                      serviceName: svc,
                      accountHint: cleanAccount,
                      category: category,
                      notes: cleanNotes,
                      createdAtMs: now,
                      updatedAtMs: now,
                    ),
                  );
                } else {
                  await _ledger.updateBinding(
                    BoundServiceEntry(
                      id: existing.id,
                      iccid: iccid,
                      phoneNumber: cleanPhone,
                      serviceName: svc,
                      accountHint: cleanAccount,
                      category: category,
                      notes: cleanNotes,
                      createdAtMs: existing.createdAtMs,
                      updatedAtMs: now,
                    ),
                  );
                }
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop(true);
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (existing == null) ...[
                      Text(
                        key: serviceSectionKey,
                        '常用服务快选',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      _buildTwoRowHorizontalPills([
                        for (final preset in _servicePresets)
                          _buildSelectablePill(
                            pillKey: ValueKey('binding-preset-${preset.$1}'),
                            tokens: tokens,
                            label: preset.$1,
                            selected: normalizedSvc == preset.$1.toLowerCase(),
                            onTap: () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              unawaited(HapticFeedback.selectionClick());
                              setModal(() {
                                serviceCtrl.text = preset.$1;
                                category = preset.$2;
                                serviceFieldError = null;
                                error = null;
                              });
                            },
                          ),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    PilotLabeledField(
                      key: existing != null ? serviceSectionKey : null,
                      label: '服务 / App 名称 *',
                      child: TextField(
                        controller: serviceCtrl,
                        scrollPadding: dialogFieldScrollPadding,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => setModal(() {
                          serviceFieldError = null;
                          error = null;
                        }),
                        decoration: InputDecoration(
                          hintText: '如 Telegram / Wise / OpenAI',
                          errorText: serviceFieldError,
                          errorMaxLines: 2,
                          suffixIcon: serviceCtrl.text.isNotEmpty
                              ? IconButton(
                                  tooltip: '清空服务名称',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 17,
                                  ),
                                  onPressed: () => setModal(() {
                                    serviceCtrl.clear();
                                  }),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    PilotLabeledField(
                      label: '账号标识',
                      child: TextField(
                        controller: accountCtrl,
                        scrollPadding: dialogFieldScrollPadding,
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => setModal(() {}),
                        decoration: InputDecoration(
                          hintText: '邮箱 / 用户名（可选）',
                          suffixIcon: accountCtrl.text.isNotEmpty
                              ? IconButton(
                                  tooltip: '清空账号标识',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 17,
                                  ),
                                  onPressed: () => setModal(() {
                                    accountCtrl.clear();
                                  }),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (cardOptions.isNotEmpty) ...[
                      Row(
                        key: iccidSectionKey,
                        children: [
                          Expanded(
                            child: Text(
                              '选择绑定卡片 *',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: selectedOption != null
                                ? tokens.semanticPillDecoration(
                                    tokens.primary,
                                    radius: 7,
                                  )
                                : tokens.neutralPillDecoration(radius: 7),
                            child: Text(
                              selectedOption != null
                                  ? '当前：${selectedOption.label}'
                                  : (currentCanon.isEmpty
                                        ? '请选择卡片'
                                        : '自定义 ICCID'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: selectedOption != null
                                    ? tokens.primary
                                    : tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      _buildTwoRowHorizontalPills([
                        for (final opt in cardOptions)
                          _buildSelectablePill(
                            pillKey: ValueKey(
                              'binding-card-${opt.canonicalKey}',
                            ),
                            tokens: tokens,
                            label: opt.label,
                            selected: currentCanon == opt.canonicalKey,
                            leading: IsoCountryBadge(
                              iccid: opt.iccid,
                              carrierHint: opt.label,
                              compact: true,
                            ),
                            onTap: () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              unawaited(HapticFeedback.selectionClick());
                              final seq = ++phoneLookupSeq;
                              final nextPhone = opt.phoneNumber ?? '';
                              setModal(() {
                                iccidCtrl.text = opt.iccid;
                                // Always replace (or clear) the previous card's
                                // phone number so another card's MSISDN can never
                                // leak onto this binding.
                                phoneCtrl.text = nextPhone;
                                autoFilledPhone = nextPhone;
                                iccidFieldError = null;
                                error = null;
                              });
                              if (nextPhone.isEmpty) {
                                unawaited(tryLookupMsisdnFor(opt.iccid, seq));
                              }
                            },
                          ),
                      ]),
                      const SizedBox(height: 10),
                    ],
                    PilotLabeledField(
                      key: cardOptions.isEmpty ? iccidSectionKey : null,
                      label: '绑定卡 ICCID *',
                      child: TextField(
                        controller: iccidCtrl,
                        scrollPadding: dialogFieldScrollPadding,
                        textInputAction: TextInputAction.next,
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: '点选上方卡片或手动输入 ICCID',
                          errorText: iccidFieldError,
                          errorMaxLines: 2,
                        ),
                        onChanged: (val) {
                          final nextCanon = CardLedgerService.canonicalIccidKey(
                            val,
                          );
                          final matched = findOptionByCanon(nextCanon);
                          final seq = ++phoneLookupSeq;
                          setModal(() {
                            iccidFieldError = null;
                            error = null;
                            if (autoFilledPhone != null &&
                                phoneCtrl.text == autoFilledPhone) {
                              final nextPhone = matched?.phoneNumber ?? '';
                              phoneCtrl.text = nextPhone;
                              autoFilledPhone = nextPhone;
                            }
                          });
                          if (matched != null &&
                              (matched.phoneNumber == null ||
                                  matched.phoneNumber!.isEmpty) &&
                              phoneCtrl.text.trim().isEmpty) {
                            unawaited(tryLookupMsisdnFor(matched.iccid, seq));
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    PilotLabeledField(
                      label: '绑定号码',
                      child: TextField(
                        controller: phoneCtrl,
                        scrollPadding: dialogFieldScrollPadding,
                        keyboardType: TextInputType.phone,
                        textInputAction: TextInputAction.next,
                        style: tokens.tabularStyle(
                          fontSize: 13.5,
                          color: tokens.textPrimary,
                        ),
                        onChanged: (_) => setModal(() {
                          autoFilledPhone = null;
                        }),
                        decoration: InputDecoration(
                          hintText:
                              selectedOption != null &&
                                  (selectedOption.phoneNumber == null ||
                                      selectedOption.phoneNumber!.isEmpty)
                              ? '可选（该卡未保存手机号，留空即可）'
                              : '可选（如 +44 7...）',
                          suffixIcon: phoneCtrl.text.isNotEmpty
                              ? IconButton(
                                  tooltip: '清空绑定号码',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 17,
                                  ),
                                  onPressed: () => setModal(() {
                                    phoneCtrl.clear();
                                    autoFilledPhone = null;
                                  }),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '服务分类',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final e in _categoryLabels.entries)
                          Builder(
                            builder: (context) {
                              final (catTone, catIcon) = _categoryStyle(
                                e.key,
                                tokens,
                              );
                              final isCatSelected = category == e.key;
                              return _buildSelectablePill(
                                pillKey: ValueKey('binding-category-${e.key}'),
                                tokens: tokens,
                                label: e.value,
                                selected: isCatSelected,
                                activeTone: catTone,
                                leading: Icon(
                                  catIcon,
                                  size: 15,
                                  color: isCatSelected
                                      ? catTone
                                      : tokens.textSecondary,
                                ),
                                onTap: () {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  unawaited(HapticFeedback.selectionClick());
                                  setModal(() => category = e.key);
                                },
                              );
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    PilotLabeledField(
                      label: '备注',
                      child: TextField(
                        controller: notesCtrl,
                        scrollPadding: const EdgeInsets.fromLTRB(
                          20,
                          24,
                          20,
                          120,
                        ),
                        minLines: 1,
                        maxLines: 2,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          hintText: '如 2FA 恢复码存放位置（可选）',
                        ),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: tokens.semanticPillDecoration(
                          tokens.danger,
                          radius: tokens.smallRadius,
                        ),
                        child: Text(
                          error!,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: tokens.danger,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    activeModalSetter = null;
    disposeControllersAfterModal(bindRouteAnim, [
      serviceCtrl,
      accountCtrl,
      iccidCtrl,
      phoneCtrl,
      notesCtrl,
    ]);
    if (saved == true) await _reload();
  }

  Future<void> _openMigrateDialog(BoundServiceEntry entry) async {
    if (entry.id == null) return;
    final fromCanon = CardLedgerService.canonicalIccidKey(entry.iccid);
    final targetOptions = _collectCardOptions()
        .where((o) => o.canonicalKey != fromCanon)
        .toList(growable: false);
    final toIccidCtrl = TextEditingController();
    final toPhoneCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var phoneLookupSeq = 0;
    String? autoFilledPhone;
    String? error;
    String? targetFieldError;
    final targetSectionKey = GlobalKey();
    StateSetter? activeModalSetter;

    const dialogFieldScrollPadding = EdgeInsets.fromLTRB(20, 24, 20, 108);

    _SelectableCardOption? findTargetByCanon(String canon) {
      if (canon.isEmpty) return null;
      for (final opt in targetOptions) {
        if (opt.canonicalKey == canon) return opt;
      }
      return null;
    }

    Future<void> tryLookupTargetMsisdn(String targetIccid, int seq) async {
      final targetCanon = CardLedgerService.canonicalIccidKey(targetIccid);
      if (targetCanon.isEmpty) return;
      try {
        final msisdn = await DatabaseService().getMsisdn(targetIccid);
        final clean = msisdn?.trim() ?? '';
        if (clean.isEmpty || seq != phoneLookupSeq) return;
        if (CardLedgerService.canonicalIccidKey(toIccidCtrl.text) !=
            targetCanon) {
          return;
        }
        if (toPhoneCtrl.text.trim().isNotEmpty) return;
        toPhoneCtrl.text = clean;
        autoFilledPhone = clean;
        activeModalSetter?.call(() {});
      } catch (e, st) {
        logSwallowed(_log, 'getMsisdn_migratePick', e, st);
      }
    }

    Animation<double>? migrateRouteAnim;
    final ok = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        migrateRouteAnim = anim1;
        return StatefulBuilder(
          builder: (context, setModal) {
            activeModalSetter = setModal;
            final tokens = PilotThemeTokens.of(context);
            final targetCanon = CardLedgerService.canonicalIccidKey(
              toIccidCtrl.text,
            );
            final selectedTarget = findTargetByCanon(targetCanon);

            return SimpleDialogContainer(
              title: '换绑「${entry.serviceName}」',
              maxWidth: 440,
              secondaryActionLabel: '取消',
              onSecondaryAction: () => Navigator.of(dialogCtx).pop(false),
              primaryActionLabel: '确认换绑',
              onPrimaryAction: () async {
                FocusManager.instance.primaryFocus?.unfocus();
                final target = CardLedgerService.normalizeIccid(
                  toIccidCtrl.text,
                );
                if (target.isEmpty) {
                  setModal(() {
                    targetFieldError = '请点选上方一张新卡片，或手动输入新卡 ICCID';
                    error = '还差一步：请选择要换绑到的目标新卡';
                  });
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final ctx = targetSectionKey.currentContext;
                    if (ctx != null && ctx.mounted) {
                      unawaited(
                        Scrollable.ensureVisible(
                          ctx,
                          duration: PilotThemeTokens.motionDuration(dialogCtx),
                          curve: Curves.easeOutCubic,
                          alignment: 0.05,
                        ),
                      );
                    }
                  });
                  return;
                }
                if (CardLedgerService.canonicalIccidKey(target) == fromCanon) {
                  setModal(() {
                    targetFieldError = '不能选择原绑定卡，请改选另一张新卡';
                    error = '目标新卡不能与当前已绑定的原卡相同';
                  });
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    final ctx = targetSectionKey.currentContext;
                    if (ctx != null && ctx.mounted) {
                      unawaited(
                        Scrollable.ensureVisible(
                          ctx,
                          duration: PilotThemeTokens.motionDuration(dialogCtx),
                          curve: Curves.easeOutCubic,
                          alignment: 0.05,
                        ),
                      );
                    }
                  });
                  return;
                }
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
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          IsoCountryBadge(
                            iccid: entry.iccid,
                            carrierHint: _labelForIccid(entry.iccid),
                            compact: true,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '原绑定卡：${_labelForIccid(entry.iccid)}'
                              '${(entry.phoneNumber?.isNotEmpty ?? false) ? ' (${entry.phoneNumber})' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: tokens.tabularStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (targetOptions.isNotEmpty) ...[
                      Row(
                        key: targetSectionKey,
                        children: [
                          Expanded(
                            child: Text(
                              '选择目标新卡 *',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                          if (selectedTarget != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: tokens.semanticPillDecoration(
                                tokens.primary,
                                radius: 7,
                              ),
                              child: Text(
                                '迁往：${selectedTarget.label}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.primary,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      _buildTwoRowHorizontalPills([
                        for (final opt in targetOptions)
                          _buildSelectablePill(
                            pillKey: ValueKey(
                              'migrate-card-${opt.canonicalKey}',
                            ),
                            tokens: tokens,
                            label: opt.label,
                            selected: targetCanon == opt.canonicalKey,
                            leading: IsoCountryBadge(
                              iccid: opt.iccid,
                              carrierHint: opt.label,
                              compact: true,
                            ),
                            onTap: () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              unawaited(HapticFeedback.selectionClick());
                              final seq = ++phoneLookupSeq;
                              final nextPhone = opt.phoneNumber ?? '';
                              setModal(() {
                                toIccidCtrl.text = opt.iccid;
                                toPhoneCtrl.text = nextPhone;
                                autoFilledPhone = nextPhone;
                                targetFieldError = null;
                                error = null;
                              });
                              if (nextPhone.isEmpty) {
                                unawaited(
                                  tryLookupTargetMsisdn(opt.iccid, seq),
                                );
                              }
                            },
                          ),
                      ]),
                      const SizedBox(height: 10),
                    ],
                    PilotLabeledField(
                      key: targetOptions.isEmpty ? targetSectionKey : null,
                      label: '目标卡 ICCID *',
                      child: TextField(
                        controller: toIccidCtrl,
                        scrollPadding: dialogFieldScrollPadding,
                        textInputAction: TextInputAction.next,
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: '点选上方目标卡或输入 ICCID',
                          errorText: targetFieldError,
                          errorMaxLines: 2,
                        ),
                        onChanged: (val) {
                          final nextCanon = CardLedgerService.canonicalIccidKey(
                            val,
                          );
                          final matched = findTargetByCanon(nextCanon);
                          final seq = ++phoneLookupSeq;
                          setModal(() {
                            targetFieldError = null;
                            error = null;
                            if (autoFilledPhone != null &&
                                toPhoneCtrl.text == autoFilledPhone) {
                              final nextPhone = matched?.phoneNumber ?? '';
                              toPhoneCtrl.text = nextPhone;
                              autoFilledPhone = nextPhone;
                            }
                          });
                          if (matched != null &&
                              (matched.phoneNumber == null ||
                                  matched.phoneNumber!.isEmpty) &&
                              toPhoneCtrl.text.trim().isEmpty) {
                            unawaited(
                              tryLookupTargetMsisdn(matched.iccid, seq),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    PilotLabeledField(
                      label: '目标号码（可选）',
                      child: TextField(
                        controller: toPhoneCtrl,
                        scrollPadding: dialogFieldScrollPadding,
                        keyboardType: TextInputType.phone,
                        textInputAction: TextInputAction.next,
                        style: tokens.tabularStyle(
                          fontSize: 13.5,
                          color: tokens.textPrimary,
                        ),
                        onChanged: (_) => setModal(() {
                          autoFilledPhone = null;
                        }),
                        decoration: InputDecoration(
                          hintText: '目标卡无登记号码时留空即可',
                          suffixIcon: toPhoneCtrl.text.isNotEmpty
                              ? IconButton(
                                  tooltip: '清空目标号码',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 17,
                                  ),
                                  onPressed: () => setModal(() {
                                    toPhoneCtrl.clear();
                                    autoFilledPhone = null;
                                  }),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    PilotLabeledField(
                      label: '换绑原因备注',
                      child: TextField(
                        controller: noteCtrl,
                        scrollPadding: const EdgeInsets.fromLTRB(
                          20,
                          24,
                          20,
                          120,
                        ),
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          hintText: '如：旧卡停机前迁移 2FA',
                        ),
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: tokens.semanticPillDecoration(
                          tokens.danger,
                          radius: tokens.smallRadius,
                        ),
                        child: Text(
                          error!,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: tokens.danger,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    activeModalSetter = null;
    disposeControllersAfterModal(migrateRouteAnim, [
      toIccidCtrl,
      toPhoneCtrl,
      noteCtrl,
    ]);
    if (ok == true) await _reload();
  }

  void _showHistorySheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: PilotThemeTokens.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final tokens = PilotThemeTokens.of(ctx);
        return Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            0,
            18,
            20 + MediaQuery.paddingOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PilotIconBox(
                    icon: Icons.history_edu_rounded,
                    tone: tokens.primary,
                    size: 34,
                    iconSize: 17,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '服务换绑审计记录',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: tokens.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_history.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  decoration: BoxDecoration(
                    color: tokens.cockpitSurface,
                    borderRadius: BorderRadius.circular(tokens.mediumRadius),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Text(
                    '暂无换绑历史',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: tokens.textSecondary,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _history.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: tokens.borderSubtle),
                    itemBuilder: (_, idx) {
                      final h = _history[idx];
                      final dt = DateTime.fromMillisecondsSinceEpoch(
                        h.changedAtMs,
                      );
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          h.serviceName,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          '${_labelForIccid(h.fromIccid)} → ${_labelForIccid(h.toIccid)}'
                          '${h.note != null ? '\n${h.note}' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                        trailing: Text(
                          DateFormat('MM-dd HH:mm').format(dt),
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            color: tokens.textTertiary,
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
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

    final importedCount = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) => StatefulBuilder(
        builder: (context, setModal) {
          final tokens = PilotThemeTokens.of(context);
          final previewNext = CardLedgerService.computeNextExpiry(
            cycleDays: cycleDays,
            fromToday: true,
            now: startDate,
          );
          return SimpleDialogContainer(
            title: '一键导入当前芯片卡片',
            maxWidth: 460,
            secondaryActionLabel: '取消',
            onSecondaryAction: () => Navigator.of(dialogCtx).pop(0),
            primaryActionLabel: '导入 (${selected.length} 张)',
            onPrimaryAction: selected.isEmpty
                ? null
                : () async {
                    var count = 0;
                    final now = DateTime.now().millisecondsSinceEpoch;
                    final nextExp = CardLedgerService.computeNextExpiry(
                      cycleDays: cycleDays,
                      fromToday: true,
                      now: startDate,
                    );
                    final cronAnchor = CardLedgerService.cronAnchorMsForExpiry(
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
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '勾选要加入保号账本的卡片（共 ${candidates.length} 张未录入）：',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final c in candidates)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.cockpitSurface,
                          borderRadius: BorderRadius.circular(
                            tokens.smallRadius,
                          ),
                          border: Border.all(
                            color: selected.contains(c.iccid)
                                ? tokens.primary.withValues(alpha: 0.35)
                                : tokens.borderSubtle,
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    c.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    c.iccid,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: tokens.monoStyle(
                                      fontSize: 11,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            PilotSwitch(
                              value: selected.contains(c.iccid),
                              semanticLabel: c.label,
                              onChanged: (v) => setModal(() {
                                if (v) {
                                  selected.add(c.iccid);
                                } else {
                                  selected.remove(c.iccid);
                                }
                              }),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Divider(height: 20, color: tokens.borderSubtle),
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
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final minDate = DateTime(2020);
                      final today = DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _clampPickerDate(
                          startDate,
                          minDate,
                          today,
                        ),
                        firstDate: minDate,
                        lastDate: today,
                      );
                      if (picked != null) setModal(() => startDate = picked);
                    },
                    icon: const Icon(Icons.history_rounded, size: 16),
                    label: Flexible(
                      child: Text(
                        '起始日：${DateFormat('yyyy-MM-dd').format(startDate)} → 下次 ${DateFormat('yyyy-MM-dd').format(previewNext)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.tabularStyle(fontSize: 12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.cockpitSurface,
                      borderRadius: BorderRadius.circular(tokens.smallRadius),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '同时开启 TG 定时自动切卡保号',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        PilotSwitch(
                          value: enableCron,
                          semanticLabel: '同时开启 TG 定时自动切卡保号',
                          onChanged: (v) => setModal(() => enableCron = v),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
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
    final tokens = PilotThemeTokens.of(context);
    final summary = CardLedgerService.summarize(_ledgers, _bindings);

    return StyledHeaderScaffold(
      title: '保号账本',
      subtitle: '在管 ${summary.totalCards} 张 · 绑定 ${summary.totalBindings} 项',
      actions: [
        if (_tabs.index != 2 && widget.connectedCards.isNotEmpty)
          IconButton(
            tooltip: '一键导入当前芯片卡片',
            icon: Icon(
              Icons.playlist_add_check_rounded,
              color: tokens.textSecondary,
              size: 20,
            ),
            onPressed: _openBatchImportDialog,
          ),
        if (_tabs.index == 2)
          IconButton(
            tooltip: '换绑记录',
            icon: Icon(
              Icons.history_rounded,
              color: tokens.textSecondary,
              size: 20,
            ),
            onPressed: _showHistorySheet,
          ),
        const SizedBox(width: 4),
        SizedBox(
          height: 36,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            onPressed: _tabs.index == 2 ? _openBindingDialog : _openLedgerDialog,
            icon: const Icon(Icons.add_rounded, size: 17),
            label: Text(
              _tabs.index == 2 ? '新绑定' : '新账本',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            decoration: BoxDecoration(
              color: tokens.surface,
              border: Border(
                bottom: BorderSide(color: tokens.borderSubtle, width: 1),
              ),
            ),
            child: PilotSegmentedBar(
              selectedIndex: _tabs.index,
              onChanged: _tabs.animateTo,
              items: const [
                PilotSegmentItem(
                  label: '账本资产',
                  icon: Icons.account_balance_wallet_outlined,
                ),
                PilotSegmentItem(
                  label: '保号日历',
                  icon: Icons.calendar_month_outlined,
                ),
                PilotSegmentItem(
                  label: '服务绑定',
                  icon: Icons.link_rounded,
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: const [
                      PilotSkeletonCard(lines: 3),
                      PilotSkeletonCard(lines: 2),
                      PilotSkeletonCard(lines: 2),
                    ],
                  )
                : TabBarView(
                    controller: _tabs,
                    children: [
                      _buildAssetsTab(summary),
                      _buildCalendarTab(),
                      _buildBindingsTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssetsOverviewCard(
    LedgerSummary summary,
    PilotThemeTokens tokens,
  ) {
    return Container(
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
              PilotIconBox(
                icon: Icons.account_balance_wallet_rounded,
                tone: tokens.gold,
                size: 32,
                iconSize: 16,
              ),
              const SizedBox(width: 10),
              Text(
                '资产与保号总览',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _metricChip('在管卡数', '${summary.totalCards} 张', null),
              _metricChip(
                'TG 定时切卡',
                '${_cronRules.length} 张',
                null,
              ),
              _metricChip('已绑定服务', '${summary.totalBindings} 项', null),
              if (summary.expiredCount > 0)
                _metricChip(
                  '已过期',
                  '${summary.expiredCount} 张',
                  tokens.danger,
                ),
              _metricChip(
                '7 天内到期',
                '${summary.expiring7DaysCount} 张',
                summary.expiring7DaysCount > 0 ? tokens.warning : null,
              ),
              _metricChip(
                '30 天内到期',
                '${summary.expiring30DaysCount} 张',
                null,
              ),
            ],
          ),
          if (summary.balanceByCurrency.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '总余额：${summary.balanceByCurrency.entries.map((e) => '${e.key} ${e.value.toStringAsFixed(2)}').join('  ·  ')}',
              style: tokens.tabularStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ],
          if (summary.estimatedMonthlyCostByCurrency.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '月均保号成本估算：${summary.estimatedMonthlyCostByCurrency.entries.map((e) => '${e.key} ${e.value.toStringAsFixed(2)}/月').join('  ·  ')}',
              style: tokens.tabularStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAssetsTab(LedgerSummary summary) {
    final tokens = PilotThemeTokens.of(context);
    final bottomPad = 24 + MediaQuery.paddingOf(context).bottom;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDualPane =
            constraints.maxWidth >= 600 && _ledgers.isNotEmpty;
        if (!isDualPane) {
          return ListView(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
            children: [
              _buildAssetsOverviewCard(summary, tokens),
              const SizedBox(height: 10),
              if (_ledgers.isEmpty)
                PilotEmptyState(
                  icon: Icons.account_balance_wallet_outlined,
                  tone: tokens.gold,
                  title: '还没有记录任何保号账本',
                  subtitle: '点击右上角「新增卡账本」单独录入，或一键导入当前芯片上的全部卡片。',
                  actions: [
                    if (widget.connectedCards.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: _openBatchImportDialog,
                        icon: const Icon(Icons.playlist_add_check_rounded),
                        label: Text(
                          '一键导入当前芯片卡片 (${widget.connectedCards.length})',
                        ),
                      ),
                  ],
                )
              else
                for (final entry in _ledgers) _buildLedgerCard(entry),
            ],
          );
        }

        final selectedEntry = _ledgers.firstWhere(
          (e) => e.iccid == _selectedLedgerIccid,
          orElse: () => _ledgers.first,
        );
        return Row(
          key: const ValueKey('card-ledger-dual-pane'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              key: const ValueKey('card-ledger-master-pane'),
              flex: 46,
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 12, 12, bottomPad),
                children: [
                  _buildAssetsOverviewCard(summary, tokens),
                  const SizedBox(height: 10),
                  for (final entry in _ledgers)
                    _buildCompactMasterLedgerTile(
                      entry,
                      isSelected: entry.iccid == selectedEntry.iccid,
                    ),
                ],
              ),
            ),
            Container(width: 1, color: tokens.borderSubtle),
            Expanded(
              key: const ValueKey('card-ledger-detail-pane'),
              flex: 54,
              child: _buildLedgerDetailInspector(selectedEntry, bottomPad),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCompactMasterLedgerTile(
    ProfileLedgerEntry entry, {
    required bool isSelected,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final days = entry.daysUntilExpiry();
    final cycle = (entry.cycleDays ?? 180).clamp(1, 3650);
    final ringProgress = days == null
        ? 1.0
        : (days <= 0 ? 0.0 : (days / cycle).clamp(0.03, 1.0));
    final isUrgent = days != null && days <= 7;
    final urgencyColor = days == null
        ? null
        : (days < 0
              ? tokens.danger
              : (days <= 7 ? tokens.warning : tokens.textSecondary));
    final tail = entry.iccid.length >= 4
        ? '…${entry.iccid.substring(entry.iccid.length - 4)}'
        : entry.iccid;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isSelected ? tokens.surfaceActive : tokens.surface,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        child: InkWell(
          key: ValueKey('ledger-master-tile-${entry.iccid}'),
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          onTap: () => setState(() => _selectedLedgerIccid = entry.iccid),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tokens.cardRadius),
              border: Border.all(
                color: isSelected
                    ? tokens.borderActive
                    : (isUrgent
                          ? urgencyColor!.withValues(alpha: 0.48)
                          : tokens.border),
                width: isSelected ? 1.4 : 1.0,
              ),
            ),
            child: Row(
              children: [
                if (days != null) ...[
                  KeepAliveRingDial(
                    progress: ringProgress,
                    centerText: days < 0 ? '-${-days}d' : '${days}d',
                    subText: days < 0 ? '过期' : '余量',
                    size: 44,
                    accentColor: isUrgent ? urgencyColor : tokens.primary,
                  ),
                  const SizedBox(width: 10),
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
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$tail${entry.phoneNumber != null ? ' · ${entry.phoneNumber}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: isSelected ? tokens.primary : tokens.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLedgerDetailInspector(
    ProfileLedgerEntry entry,
    double bottomPad,
  ) {
    final tokens = PilotThemeTokens.of(context);
    final entryCanon = CardLedgerService.canonicalIccidKey(entry.iccid);
    final linkedBindings = _bindings
        .where(
          (b) => CardLedgerService.canonicalIccidKey(b.iccid) == entryCanon,
        )
        .toList(growable: false);

    return ListView(
      padding: EdgeInsets.fromLTRB(12, 12, 16, bottomPad),
      children: [
        _buildLedgerCard(entry, showInlineBindings: false),
        if (entry.notes != null && entry.notes!.trim().isNotEmpty) ...[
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
                Text(
                  '卡片备注',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  entry.notes!,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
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
              Row(
                children: [
                  PilotIconBox(
                    icon: Icons.link_rounded,
                    tone: tokens.cyan,
                    size: 30,
                    iconSize: 15,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '该卡绑定的重要服务 (${linkedBindings.length})',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  PilotSecondaryButton(
                    label: '新增绑定',
                    icon: Icons.add_rounded,
                    compact: true,
                    onPressed: () =>
                        _openBindingDialog(presetIccid: entry.iccid),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (linkedBindings.isEmpty)
                Text(
                  '暂未登记绑定服务；可记录 Telegram、Apple ID、银行等账号以免误删卡或丢号。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                )
              else
                for (final b in linkedBindings)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(
                          tokens.mediumRadius,
                        ),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  b.serviceName,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                if (b.accountHint != null &&
                                    b.accountHint!.isNotEmpty)
                                  Text(
                                    b.accountHint!,
                                    style: tokens.tabularStyle(
                                      fontSize: 12,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: tokens.neutralPillDecoration(radius: 6),
                            child: Text(
                              _categoryLabels[b.category] ?? '其他',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLedgerCard(
    ProfileLedgerEntry entry, {
    bool showInlineBindings = true,
  }) {
    final tokens = PilotThemeTokens.of(context);
    final days = entry.daysUntilExpiry();
    final cycle = (entry.cycleDays ?? 180).clamp(1, 3650);
    final ringProgress = days == null
        ? 1.0
        : (days <= 0 ? 0.0 : (days / cycle).clamp(0.03, 1.0));
    final cronRule = _cronRuleFor(entry.iccid);
    final entryCanon = CardLedgerService.canonicalIccidKey(entry.iccid);
    final entryBindings = _bindings
        .where(
          (b) => CardLedgerService.canonicalIccidKey(b.iccid) == entryCanon,
        )
        .toList(growable: false);
    final boundCount = entryBindings.length;
    // 90-8-2 Dark-Cockpit discipline: healthy (>7d) stays calm monochrome/cobalt;
    // reserve amber/red strictly for <=7d or expired anomalies.
    final isUrgent = days != null && days <= 7;
    final urgencyColor = days == null
        ? null
        : (days < 0
              ? tokens.danger
              : (days <= 7 ? tokens.warning : tokens.textSecondary));

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: tokens.elevatedCardDecoration(
        radius: tokens.cardRadius,
        borderColor: isUrgent
            ? urgencyColor!.withValues(alpha: 0.52)
            : tokens.border,
        borderWidth: isUrgent ? 1.35 : 1.0,
      ),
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
                  size: 52,
                  accentColor: isUrgent ? urgencyColor : tokens.primary,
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
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        if (days != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: isUrgent
                                ? tokens.semanticPillDecoration(urgencyColor!)
                                : tokens.neutralPillDecoration(),
                            child: Text(
                              days < 0
                                  ? '过期 ${-days}天'
                                  : (days == 0 ? '今日到期' : '剩 $days天'),
                              style: tokens.tabularStyle(
                                fontSize: 11,
                                color: urgencyColor,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${entry.iccid}'
                      '${entry.phoneNumber != null ? '  ·  ${entry.phoneNumber}' : ''}'
                      '${entry.secondaryPhoneNumber != null ? ' / ${entry.secondaryPhoneNumber}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.tabularStyle(
                        fontSize: 11,
                        letterSpacing: -0.15,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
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
                  isUrgent ? urgencyColor : null,
                ),
              if (boundCount > 0)
                _metricChip('已绑服务', '$boundCount 项', null),
              _metricChip(
                'TG 自动切卡',
                cronRule != null ? '已开 · 每 ${cronRule.intervalDays} 天' : '未开启',
                null,
              ),
            ],
          ),
          if (showInlineBindings && entryBindings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: tokens.recessedBayDecoration(radius: 10),
              child: Row(
                children: [
                  Icon(Icons.link_rounded, size: 14, color: tokens.cyan),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '已绑：',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.textSecondary,
                          ),
                        ),
                        for (final b in entryBindings.take(4))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6.5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surfaceActive,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: tokens.borderActive.withValues(
                                  alpha: 0.45,
                                ),
                              ),
                            ),
                            child: Text(
                              b.serviceName,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: tokens.primary,
                              ),
                            ),
                          ),
                        if (entryBindings.length > 4)
                          Text(
                            '+${entryBindings.length - 4}',
                            style: tokens.tabularStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (entry.keepaliveMethod != null &&
              entry.keepaliveMethod!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '保号方式：${entry.keepaliveMethod}',
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
          ],
          const SizedBox(height: 10),
          Builder(
            builder: (context) {
              final isPhysSlot =
                  _resolveBuiltInPhysicalSlotIndex(entry.iccid) != null;
              return Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (!isPhysSlot && widget.onLaunchKeepAliveVoWifi != null)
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
                    label: Text(isPhysSlot ? '5分临时开卡' : '立即切卡保号'),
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
                    style: TextButton.styleFrom(foregroundColor: tokens.danger),
                    onPressed: () async {
                      final confirmed = await showGeneralDialog<bool>(
                        context: context,
                        barrierDismissible: true,
                        barrierLabel: '取消',
                        barrierColor: PilotThemeTokens.of(context).scrim,
                        transitionDuration:
                            PilotThemeTokens.motionDuration(context),
                        pageBuilder: (dialogCtx, anim1, anim2) {
                          final dTokens = PilotThemeTokens.of(dialogCtx);
                          return SimpleDialogContainer(
                            title: '移除保号账本记录？',
                            secondaryActionLabel: '取消',
                            onSecondaryAction: () =>
                                Navigator.of(dialogCtx).pop(false),
                            primaryActionLabel: '确认移除',
                            isPrimaryDestructive: true,
                            onPrimaryAction: () =>
                                Navigator.of(dialogCtx).pop(true),
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: Text(
                                '确定从保号账本中移除「${entry.displayLabel ?? entry.iccid}」并同步关闭 TG 定时保号规则吗？（不会删除芯片上的卡片）',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.5,
                                  color: dTokens.textSecondary,
                                ),
                              ),
                            ),
                          );
                        },
                      );
                      if (confirmed != true) return;
                      await _ledger.deleteLedger(entry.iccid);
                      await RemoteGatewayService.instance
                          .removeCronKeepAliveRuleByIccid(entry.iccid);
                      await _reload();
                    },
                    child: const Text('删除'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCalendarTab() {
    final tokens = PilotThemeTokens.of(context);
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
      return Padding(
        padding: const EdgeInsets.all(24),
        child: PilotEmptyState(
          icon: Icons.event_note_outlined,
          tone: tokens.cyan,
          title: '暂无保号排期',
          subtitle: '请先在「账本资产」中添加卡片并设置保号周期。',
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        for (final section in nonEmpty) ...[
          Builder(
            builder: (context) {
              final (
                Color secTone,
                IconData secIcon,
                bool secUrgent,
              ) = switch (section.key) {
                '已过期（请立即处理）' => (tokens.danger, Icons.error_rounded, true),
                '7 天内到期' => (tokens.gold, Icons.warning_amber_rounded, true),
                '30 天内到期' => (tokens.cyan, Icons.schedule_rounded, true),
                '30 天以上' => (
                  tokens.textSecondary,
                  Icons.verified_rounded,
                  false,
                ),
                _ => (tokens.textSecondary, Icons.help_outline_rounded, false),
              };
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    Icon(secIcon, size: 16, color: secTone),
                    const SizedBox(width: 6),
                    Text(
                      section.key,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6.5,
                        vertical: 1.5,
                      ),
                      decoration: secUrgent
                          ? tokens.semanticPillDecoration(secTone, radius: 6)
                          : tokens.neutralPillDecoration(radius: 6),
                      child: Text(
                        '${section.value.length}',
                        style: tokens.tabularStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: secTone,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          for (final entry in section.value)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(color: tokens.border),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: ListTile(
                  leading: IsoCountryBadge(
                    iccid: entry.iccid,
                    carrierHint: entry.displayLabel,
                  ),
                  title: Text(
                    entry.displayLabel ?? entry.iccid,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                subtitle: Text(
                  '${entry.nextExpiry != null ? DateFormat('yyyy-MM-dd').format(entry.nextExpiry!) : '无截止日'}'
                  '${entry.keepaliveMethod != null ? '  ·  ${entry.keepaliveMethod}' : ''}',
                  style: tokens.tabularStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                  ),
                ),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    if (widget.onLaunchKeepAliveVoWifi != null &&
                        _resolveBuiltInPhysicalSlotIndex(entry.iccid) == null)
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
            ),
        ],
      ],
    );
  }

  Future<void> _confirmDeleteBinding(BoundServiceEntry b) async {
    if (b.id == null) return;
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogCtx, anim1, anim2) {
        final dTokens = PilotThemeTokens.of(dialogCtx);
        return SimpleDialogContainer(
          title: '删除服务绑定记录？',
          secondaryActionLabel: '取消',
          onSecondaryAction: () => Navigator.of(dialogCtx).pop(false),
          primaryActionLabel: '确认删除',
          isPrimaryDestructive: true,
          onPrimaryAction: () => Navigator.of(dialogCtx).pop(true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              '确定要移除「${b.serviceName}」与卡片 ${_labelForIccid(b.iccid)} 的绑定台账记录吗？',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: dTokens.textSecondary,
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true) return;
    await _ledger.deleteBinding(b.id!);
    await _reload();
  }

  Widget _buildBindingsTab() {
    final tokens = PilotThemeTokens.of(context);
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
          child: SizedBox(
            height: 40,
            child: TextField(
              controller: _bindingSearch,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 19),
                hintText: '搜索服务、号码或卡片名称',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        tooltip: '清空搜索',
                        icon: const Icon(Icons.close_rounded, size: 17),
                        onPressed: () => setState(_bindingSearch.clear),
                      )
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: _bindings.isEmpty
                      ? PilotEmptyState(
                          icon: Icons.link_off_rounded,
                          tone: tokens.violet,
                          title: '暂无服务绑定记录',
                          subtitle:
                              '登记 Telegram / PayPal / Wise / OpenAI 等账号对应的卡片后，删除 eSIM 时会自动弹出防误删提醒。',
                          actions: [
                            FilledButton.tonalIcon(
                              onPressed: _openBindingDialog,
                              icon: const Icon(Icons.add_link_rounded),
                              label: const Text('登记第一项服务绑定'),
                            ),
                          ],
                        )
                      : PilotEmptyState(
                          icon: Icons.search_off_rounded,
                          tone: tokens.slate,
                          title: '未找到匹配的服务绑定',
                          subtitle: '没有与「${_bindingSearch.text.trim()}」匹配的服务、号码或卡片。',
                          actions: [
                            OutlinedButton.icon(
                              onPressed: () => setState(_bindingSearch.clear),
                              icon: const Icon(Icons.close_rounded, size: 16),
                              label: const Text('清除搜索条件'),
                            ),
                          ],
                        ),
                )
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (_, idx) {
                    final b = visible[idx];
                    final (Color catTone, IconData catIcon) = _categoryStyle(
                      b.category,
                      tokens,
                    );
                    final cardLabel = _labelForIccid(b.iccid);
                    final hasPhone = b.phoneNumber?.trim().isNotEmpty ?? false;
                    final hasAccount =
                        b.accountHint?.trim().isNotEmpty ?? false;
                    final hasNotes = b.notes?.trim().isNotEmpty ?? false;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(tokens.cardRadius),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: ValueKey('binding-item-${b.id ?? idx}'),
                          borderRadius: BorderRadius.circular(
                            tokens.cardRadius,
                          ),
                          onTap: () => _openBindingDialog(existing: b),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: PilotIconBox(
                                    icon: catIcon,
                                    tone: catTone,
                                    size: 38,
                                    iconSize: 18,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              b.serviceName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: tokens.textPrimary,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration:
                                                tokens.semanticPillDecoration(
                                                  catTone,
                                                  radius: 7,
                                                ),
                                            child: Text(
                                              _categoryLabels[b.category] ??
                                                  '其他',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: catTone,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          IsoCountryBadge(
                                            iccid: b.iccid,
                                            carrierHint: cardLabel,
                                            compact: true,
                                          ),
                                          Text(
                                            cardLabel,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: tokens.textPrimary,
                                            ),
                                          ),
                                          if (hasPhone)
                                            Text(
                                              b.phoneNumber!.trim(),
                                              style: tokens.tabularStyle(
                                                fontSize: 12.5,
                                                color: tokens.textSecondary,
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (hasAccount) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          '账号：${b.accountHint!.trim()}',
                                          style: tokens.tabularStyle(
                                            fontSize: 12,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                      if (hasNotes) ...[
                                        const SizedBox(height: 3),
                                        Text(
                                          '备注：${b.notes!.trim()}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            height: 1.35,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                PopupMenuButton<String>(
                                  tooltip: '绑定操作',
                                  onSelected: (action) async {
                                    if (action == 'edit') {
                                      await _openBindingDialog(existing: b);
                                    } else if (action == 'migrate') {
                                      await _openMigrateDialog(b);
                                    } else if (action == 'delete') {
                                      await _confirmDeleteBinding(b);
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'edit',
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.edit_outlined,
                                            size: 17,
                                            color: tokens.textSecondary,
                                          ),
                                          const SizedBox(width: 10),
                                          const Expanded(
                                            child: Text(
                                              '编辑服务绑定',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'migrate',
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.swap_horiz_rounded,
                                            size: 17,
                                            color: tokens.primary,
                                          ),
                                          const SizedBox(width: 10),
                                          const Expanded(
                                            child: Text(
                                              '换绑到另一张卡',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.delete_outline_rounded,
                                            size: 17,
                                            color: tokens.danger,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              '删除',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: tokens.danger,
                                                fontWeight: FontWeight.w600,
                                              ),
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
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _metricChip(String label, String value, Color? color) {
    final tokens = PilotThemeTokens.of(context);
    final fg = color ?? tokens.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: color != null
          ? tokens.semanticPillDecoration(color, radius: 9)
          : tokens.neutralPillDecoration(radius: 9),
      child: Text(
        '$label: $value',
        style: tokens.tabularStyle(
          fontSize: 11.5,
          color: fg,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
