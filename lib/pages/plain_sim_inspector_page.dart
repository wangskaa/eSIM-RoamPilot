import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../adapter/euicc_adapter.dart';
import '../services/card_ledger_service.dart';
import '../services/plain_sim_inspector_service.dart';
import '../services/sms_relay_service.dart';
import '../utils/platform_adapter.dart';
import '../widgets/sim_pin_dialog.dart';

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
        currency: existing?.currency ?? (carrier?.countryCode == 'GB' ? 'GBP' : 'USD'),
        cycleCost: existing?.cycleCost,
        cycleDays: existing?.cycleDays ?? 180,
        lastKeepaliveMs: existing?.lastKeepaliveMs,
        nextExpiryMs: existing?.nextExpiryMs,
        keepaliveMethod:
            existing?.keepaliveMethod ?? carrier?.keepaliveHint ?? 'VoWiFi 发短信保号',
        keepaliveSmsPeer: existing?.keepaliveSmsPeer,
        keepaliveSmsBody: existing?.keepaliveSmsBody,
        notes: existing?.notes,
        updatedAtMs: now,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将「$label」同步至保号账本')),
    );
  }

  Future<void> _deleteSms(SimStoredSms sms) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清理 SIM 卡槽 #${sms.recordIndex} 短信？'),
        content: Text('将擦除芯片 EF_SMS 记录 #${sms.recordIndex}（发件人：${sms.peer}），释放卡槽空间。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('擦除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final removed = await _inspector.deleteStoredSms(
      widget.adapter,
      widget.reader,
      sms.recordIndex,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(removed ? '已清理 SIM 卡短信槽 #${sms.recordIndex}' : '清理失败，卡可能拒绝写入')),
    );
    if (removed) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = _details;

    return Scaffold(
      appBar: AppBar(
        title: const Text('实体 SIM 诊断'),
        actions: [
          IconButton(
            tooltip: '重新读取',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 48,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(height: 12),
                    Text('读取失败：$_error', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              ),
            )
          : details == null
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (details.pinRequired)
                  Card(
                    color: theme.colorScheme.errorContainer.withValues(alpha: 0.45),
                    margin: const EdgeInsets.only(bottom: 12),
                    child: ListTile(
                      leading: Icon(
                        Icons.lock_outline,
                        color: theme.colorScheme.error,
                      ),
                      title: const Text('该实体 SIM 卡已开启 PIN 锁'),
                      subtitle: const Text('解锁 PIN1 后可读取 IMSI、本机号、芯片短信并拉起 VoWiFi。'),
                      trailing: FilledButton(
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
                    ),
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                details.matchedCarrier?.carrierName ??
                                    details.spn ??
                                    '实体 SIM / USIM 卡',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (details.matchedCarrier != null)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(details.matchedCarrier!.countryCode),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _capChip(
                              context,
                              details.hasUsim ? 'USIM ✓' : 'GSM 2G SIM',
                              details.hasUsim ? Colors.green : Colors.orange,
                            ),
                            _capChip(
                              context,
                              details.hasIsim ? 'ISIM (原生 IMS/VoWiFi) ✓' : '无独立 ISIM（将走 USIM AKA）',
                              details.hasIsim ? Colors.teal : Colors.blueGrey,
                            ),
                          ],
                        ),
                        const Divider(height: 20),
                        _kvRow('ICCID', details.iccid ?? '未读取', copyable: details.iccid != null),
                        _kvRow(
                          'IMSI',
                          details.imsi == null
                              ? '未读取'
                              : (_revealImsi
                                    ? details.imsi!
                                    : '${details.imsi!.substring(0, 5)}••••••${details.imsi!.substring(details.imsi!.length - 3)}'),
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
                                  ),
                                  onPressed: () =>
                                      setState(() => _revealImsi = !_revealImsi),
                                ),
                        ),
                        _kvRow(
                          'PLMN (MCC/MNC)',
                          details.mcc != null && details.mnc != null
                              ? '${details.mcc}/${details.mnc}'
                              : '未读取',
                        ),
                        _kvRow('运营商名 (SPN)', details.spn ?? '未写入'),
                        _kvRow(
                          '本机号码 (EF_MSISDN)',
                          details.msisdn ?? '卡内未预写（连接 VoWiFi 后可自动获取）',
                          copyable: details.msisdn != null,
                        ),
                        if (details.matchedCarrier != null) ...[
                          _kvRow(
                            '标准 ePDG',
                            details.matchedCarrier!.epdgFqdn,
                            copyable: true,
                          ),
                          _kvRow(
                            '参考 APN',
                            details.matchedCarrier!.apn,
                            copyable: true,
                          ),
                        ],
                        if (details.atr != null && details.atr!.isNotEmpty)
                          _kvRow('ATR', details.atr!, copyable: true),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (widget.onOpenVoWifi != null)
                              FilledButton.icon(
                                onPressed: widget.onOpenVoWifi,
                                icon: const Icon(Icons.wifi_calling_3, size: 18),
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
                ),
                const SizedBox(height: 16),
                Text(
                  'SIM 芯片内置短信 EF_SMS（已占 ${details.storedSms.length} / ${details.smsSlotsTotal} 槽）',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                if (details.storedSms.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        '当前 SIM 卡芯片内没有残留短信（或需要解锁 PIN 后读取）。',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                else
                  for (final sms in details.storedSms)
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '#${sms.recordIndex} · ${sms.peer}',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (sms.timestamp != null)
                                  Text(
                                    DateFormat('yyyy-MM-dd HH:mm').format(sms.timestamp!),
                                    style: theme.textTheme.labelSmall,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SelectableText(sms.body),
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
                                      final messenger =
                                          ScaffoldMessenger.of(context);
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
                                    icon: const Icon(Icons.send_rounded, size: 16),
                                    label: const Text('转推 Telegram/转发通道'),
                                  ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: theme.colorScheme.error,
                                  ),
                                  onPressed: () => _deleteSms(sms),
                                  icon: const Icon(Icons.delete_outline, size: 16),
                                  label: const Text('擦除卡槽'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
    );
  }

  Widget _capChip(BuildContext context, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
    ),
  );

  Widget _kvRow(
    String label,
    String value, {
    bool copyable = false,
    String? rawCopy,
    Widget? trailing,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: SelectableText(
                value,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
            ?trailing,
            if (copyable)
              IconButton(
                tooltip: '复制 $label',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 16),
                onPressed: () => _copy(rawCopy ?? value, label),
              ),
          ],
        ),
      ],
    ),
  );
}
