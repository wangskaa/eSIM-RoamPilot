import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../adapter/euicc_adapter.dart';
import '../services/card_ledger_service.dart';
import '../services/plain_sim_inspector_service.dart';
import '../services/sms_relay_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/sim_pin_dialog.dart';
import '../widgets/styled_header_scaffold.dart';

/// Diagnostic & `EF_SMS` chip-SMS viewer for physical SIM / USIM cards inserted
/// in an external USB CCID or BLE reader (e.g., UK VOXI, Three UK, giffgaff).
class PlainSimInspectorPage extends StatefulWidget {
  const PlainSimInspectorPage({
    super.key,
    required this.adapter,
    required this.reader,
    this.onOpenVoWifi,
  });

  final Adapter adapter;
  final Reader reader;
  final VoidCallback? onOpenVoWifi;

  @override
  State<PlainSimInspectorPage> createState() => _PlainSimInspectorPageState();
}

class _PlainSimInspectorPageState extends State<PlainSimInspectorPage> {
  final PlainSimInspectorService _inspector = const PlainSimInspectorService();
  PlainSimDetails? _details;
  bool _loading = true;
  bool _revealImsi = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _inspector.inspect(widget.adapter, widget.reader);
      if (!mounted) return;
      setState(() => _details = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制 $label')));
  }

  Future<void> _syncToLedger(PlainSimDetails details) async {
    final iccid = details.iccid;
    if (iccid == null || iccid.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未读取到 ICCID，无法同步账本')));
      return;
    }
    final existing = await CardLedgerService().getLedger(iccid);
    final carrier = details.matchedCarrier;
    final label =
        existing?.displayLabel ??
        carrier?.carrierName ??
        details.spn ??
        '实体 SIM ($iccid)';
    final now = DateTime.now().millisecondsSinceEpoch;
    await CardLedgerService().upsertLedger(
      ProfileLedgerEntry(
        iccid: iccid,
        displayLabel: label,
        phoneNumber: existing?.phoneNumber ?? details.msisdn,
        secondaryPhoneNumber: existing?.secondaryPhoneNumber,
        balance: existing?.balance,
        currency:
            existing?.currency ??
            (carrier?.countryCode == 'GB' ? 'GBP' : 'USD'),
        cycleCost: existing?.cycleCost,
        cycleDays: existing?.cycleDays ?? 180,
        lastKeepaliveMs: existing?.lastKeepaliveMs,
        nextExpiryMs: existing?.nextExpiryMs,
        keepaliveMethod:
            existing?.keepaliveMethod ??
            carrier?.keepaliveHint ??
            'VoWiFi 发短信保号',
        keepaliveSmsPeer: existing?.keepaliveSmsPeer,
        keepaliveSmsBody: existing?.keepaliveSmsBody,
        notes: existing?.notes,
        updatedAtMs: now,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已将「$label」同步至保号账本')));
  }

  Future<void> _deleteSms(SimStoredSms sms) async {
    final ok = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (ctx, anim1, anim2) {
        final tokens = PilotThemeTokens.of(ctx);
        return SimpleDialogContainer(
          title: '清理 SIM 卡槽 #${sms.recordIndex} 短信？',
          secondaryActionLabel: '取消',
          onSecondaryAction: () => Navigator.of(ctx).pop(false),
          primaryActionLabel: '擦除',
          isPrimaryDestructive: true,
          onPrimaryAction: () => Navigator.of(ctx).pop(true),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Text(
              '将擦除芯片 EF_SMS 记录 #${sms.recordIndex}（发件人：${sms.peer}），释放卡槽空间。',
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
    if (ok != true || !mounted) return;
    final removed = await _inspector.deleteStoredSms(
      widget.adapter,
      widget.reader,
      sms.recordIndex,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          removed ? '已清理 SIM 卡短信槽 #${sms.recordIndex}' : '清理失败，卡可能拒绝写入',
        ),
      ),
    );
    if (removed) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final details = _details;

    return StyledHeaderScaffold(
      title: '实体 SIM 诊断',
      subtitle: widget.reader.name.split('|').first.trim(),
      actions: [
        IconButton(
          tooltip: '重新读取',
          icon: Icon(Icons.refresh_rounded, color: tokens.textSecondary),
          onPressed: _loading ? null : _load,
        ),
      ],
      body: _loading
          ? Center(child: LoadingSpinner(color: tokens.primary))
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(tokens.cardRadius),
                    border: Border.all(color: tokens.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 44,
                        color: tokens.danger,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '读取失败：$_error',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: tokens.textPrimary),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : details == null
          ? const SizedBox.shrink()
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                14,
                16,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (details.pinRequired)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: tokens.warning.withValues(
                        alpha: tokens.isDark ? 0.14 : 0.08,
                      ),
                      borderRadius: BorderRadius.circular(tokens.cardRadius),
                      border: Border.all(
                        color: tokens.warning.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline_rounded, color: tokens.warning),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '该实体 SIM 卡已开启 PIN 锁',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '解锁 PIN1 后可读取 IMSI、本机号、芯片短信并拉起 VoWiFi。',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton(
                          onPressed: () async {
                            await SimPinDialog.show(
                              context,
                              adapter: widget.adapter,
                              reader: widget.reader,
                              iccid: details.iccid,
                            );
                            await _load();
                          },
                          child: const Text('解锁 PIN'),
                        ),
                      ],
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.all(16),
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
                          EuiccGoldChipIcon(size: 28, active: details.hasUsim),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              details.matchedCarrier?.carrierName ??
                                  details.spn ??
                                  '实体 SIM / USIM 卡',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          if (details.matchedCarrier != null)
                            IsoCountryBadge(
                              isoCode: details.matchedCarrier!.countryCode,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _capChip(
                            tokens,
                            details.hasUsim ? 'USIM 已就绪' : 'GSM 2G SIM',
                            details.hasUsim ? tokens.success : tokens.warning,
                            highlight: true,
                          ),
                          _capChip(
                            tokens,
                            details.hasIsim
                                ? 'ISIM (原生 IMS/VoWiFi)'
                                : '无独立 ISIM（将走 USIM AKA）',
                            details.hasIsim
                                ? tokens.secondary
                                : tokens.textSecondary,
                            highlight: details.hasIsim,
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Divider(height: 1, color: tokens.borderSubtle),
                      ),
                      _kvRow(
                        tokens,
                        'EF_ICCID',
                        details.iccid ?? '未读取',
                        efHex: '6FE2',
                        copyable: details.iccid != null,
                      ),
                      _kvRow(
                        tokens,
                        'EF_IMSI',
                        details.imsi == null
                            ? '未读取'
                            : (_revealImsi
                                  ? details.imsi!
                                  : '${details.imsi!.substring(0, 5)}••••••${details.imsi!.substring(details.imsi!.length - 3)}'),
                        efHex: '6F07',
                        copyable: details.imsi != null,
                        rawCopy: details.imsi,
                        trailing: details.imsi == null
                            ? null
                            : IconButton(
                                tooltip: _revealImsi ? '隐藏 IMSI' : '显示 IMSI',
                                icon: Icon(
                                  _revealImsi
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 18,
                                  color: tokens.textSecondary,
                                ),
                                onPressed: () => setState(
                                  () => _revealImsi = !_revealImsi,
                                ),
                              ),
                      ),
                      _kvRow(
                        tokens,
                        'EF_AD / PLMN',
                        details.mcc != null && details.mnc != null
                            ? '${details.mcc}/${details.mnc}'
                            : '未读取',
                        efHex: '6FAD',
                      ),
                      _kvRow(
                        tokens,
                        'EF_SPN (运营商)',
                        details.spn ?? '未写入',
                        efHex: '6F46',
                      ),
                      _kvRow(
                        tokens,
                        'EF_MSISDN (本机号)',
                        details.msisdn ?? '卡内未预写（连接 VoWiFi 后可自动获取）',
                        efHex: '6F40',
                        copyable: details.msisdn != null,
                      ),
                      if (details.matchedCarrier != null) ...[
                        _kvRow(
                          tokens,
                          '标准 ePDG',
                          details.matchedCarrier!.epdgFqdn,
                          copyable: true,
                        ),
                        _kvRow(
                          tokens,
                          '参考 APN',
                          details.matchedCarrier!.apn,
                          copyable: true,
                        ),
                      ],
                      if (details.atr != null && details.atr!.isNotEmpty)
                        _kvRow(tokens, 'ATR', details.atr!, copyable: true),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (widget.onOpenVoWifi != null)
                            FilledButton.icon(
                              onPressed: widget.onOpenVoWifi,
                              style: FilledButton.styleFrom(
                                backgroundColor: tokens.primarySolid,
                                foregroundColor: tokens.switchThumbOn,
                              ),
                              icon: const Icon(
                                Icons.wifi_calling_3_rounded,
                                size: 18,
                              ),
                              label: const Text('拉起 VoWiFi'),
                            ),
                          FilledButton.tonalIcon(
                            onPressed: () => _syncToLedger(details),
                            icon: const Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 18,
                            ),
                            label: const Text('同步到保号账本'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await SimPinDialog.show(
                                context,
                                adapter: widget.adapter,
                                reader: widget.reader,
                                iccid: details.iccid,
                              );
                              await _load();
                            },
                            icon: const Icon(Icons.pin_outlined, size: 18),
                            label: const Text('SIM PIN / PUK'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: tokens.keycapDecoration(radius: 6),
                        child: Text(
                          '6F3C',
                          style: tokens.monoStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: tokens.cyan,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          'SIM 芯片内置短信 EF_SMS（已占 ${details.storedSms.length} / ${details.smsSlotsTotal} 槽）',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (details.storedSms.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(tokens.cardRadius),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Text(
                      '当前 SIM 卡芯片内没有残留短信（或需要解锁 PIN 后读取）。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                  )
                else
                  for (final sms in details.storedSms)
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
                              Expanded(
                                child: Text(
                                  '#${sms.recordIndex} · ${sms.peer}',
                                  style: tokens.tabularStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              if (sms.timestamp != null)
                                Text(
                                  DateFormat(
                                    'yyyy-MM-dd HH:mm',
                                  ).format(sms.timestamp!),
                                  style: tokens.tabularStyle(
                                    fontSize: 11,
                                    color: tokens.textTertiary,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            sms.body,
                            style: TextStyle(
                              fontSize: 13.5,
                              height: 1.45,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton.icon(
                                onPressed: () => _copy(sms.body, '短信内容'),
                                icon: const Icon(Icons.copy_rounded, size: 16),
                                label: const Text('复制'),
                              ),
                              if (PlatformX.isAndroid)
                                TextButton.icon(
                                  onPressed: () async {
                                    final messenger = ScaffoldMessenger.of(
                                      context,
                                    );
                                    final ok = await const SmsRelayService()
                                        .forwardExternalSms(
                                          sender: sms.peer,
                                          body: sms.body,
                                          carrierName:
                                              'EF_SMS · ${details.matchedCarrier?.carrierName ?? details.spn ?? 'SIM'}',
                                          receivedAtEpochMillis: sms
                                              .timestamp
                                              ?.millisecondsSinceEpoch,
                                        );
                                    if (!mounted) return;
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          ok ? '已推送至短信转发通道' : '短信转发未开启或推送失败',
                                        ),
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.send_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('转推转发通道'),
                                ),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  foregroundColor: tokens.danger,
                                ),
                                onPressed: () => _deleteSms(sms),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 16,
                                ),
                                label: const Text('擦除卡槽'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
              ],
            ),
    );
  }

  Widget _capChip(
    PilotThemeTokens tokens,
    String label,
    Color tone, {
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: highlight
          ? tokens.semanticPillDecoration(tone, radius: 6)
          : tokens.neutralPillDecoration(radius: 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: tone,
        ),
      ),
    );
  }

  Widget _kvRow(
    PilotThemeTokens tokens,
    String label,
    String value, {
    String? efHex,
    bool copyable = false,
    String? rawCopy,
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (efHex != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5.5,
                    vertical: 1.5,
                  ),
                  decoration: tokens.keycapDecoration(radius: 5.5),
                  child: Text(
                    efHex,
                    style: tokens.monoStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: tokens.cyan,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  value,
                  style: tokens.tabularStyle(
                    fontSize: 12.5,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              ?trailing,
              if (copyable)
                IconButton(
                  tooltip: '复制 $label',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                  onPressed: () => _copy(rawCopy ?? value, label),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
