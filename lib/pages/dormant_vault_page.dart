import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:mobile_scanner/mobile_scanner.dart' as ms;

import '../l10n/app_localizations.dart';
import '../services/card_vault_service.dart';
import '../services/profile_size_prediction_service.dart';
import '../theme/pilot_theme_tokens.dart';
import '../utils/platform_adapter.dart';
import '../utils/size_formatter.dart';
import '../utils/zxing_decoder.dart'
    if (dart.library.js_interop) '../utils/zxing_decoder_web.dart';
import '../widgets/common/loading_spinner.dart';
import '../widgets/common/pilot_visuals.dart';
import '../widgets/common/simple_dialog_container.dart';
import '../widgets/styled_header_scaffold.dart';
import 'qr_scanner_page.dart';

/// Vault page for storing unactivated ("dormant") eSIM LPA activation codes,
/// importing codes from the clipboard, predicting required NVRAM size, and
/// launching 1-tap installation into a connected eUICC reader.
class DormantVaultPage extends StatefulWidget {
  const DormantVaultPage({
    super.key,
    this.onInstallLpa,
    this.currentEid,
    this.freeNvramBytes,
    this.service,
  });

  final Future<bool> Function(String lpaCode)? onInstallLpa;
  final String? currentEid;
  final int? freeNvramBytes;
  final CardVaultService? service;

  @override
  State<DormantVaultPage> createState() => _DormantVaultPageState();
}

class _DormantVaultPageState extends State<DormantVaultPage> {
  late final CardVaultService _vault = widget.service ?? CardVaultService();
  final ProfileSizePredictionService _sizeService =
      ProfileSizePredictionService();
  final _searchController = TextEditingController();

  List<DormantEsimEntry> _entries = const [];
  bool _loading = true;
  String _filter = DormantEsimEntry.statusDormant;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await _sizeService.ensureLoaded();
    await _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    try {
      final rows = await _vault.listEntries();
      if (!mounted) return;
      setState(() => _entries = rows);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<DormantEsimEntry> get _filteredEntries {
    final query = _searchController.text.trim().toLowerCase();
    return _entries.where((e) {
      if (_filter != 'all' && e.status != _filter) return false;
      if (query.isEmpty) return true;
      return e.nickname.toLowerCase().contains(query) ||
          e.smdpAddress.toLowerCase().contains(query) ||
          (e.carrierName?.toLowerCase().contains(query) ?? false) ||
          (e.countryCode?.toLowerCase().contains(query) ?? false) ||
          (e.sourceNote?.toLowerCase().contains(query) ?? false) ||
          (e.notes?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    final parsedList = LpaClipboardParser.parseAll(text);
    if (!mounted) return;
    if (parsedList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('剪贴板中未检测到有效的 LPA:1\$ 激活码或 SM-DP+/激活码文本'),
        ),
      );
      return;
    }

    if (parsedList.length == 1) {
      await _openEditDialog(prefill: parsedList.first);
      return;
    }

    var imported = 0;
    var skipped = 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final parsed in parsedList) {
      final existing = await _vault.findByLpa(parsed.canonical);
      if (existing != null) {
        skipped++;
        continue;
      }
      final inferredCarrier = _sizeService.inferCarrierForSmdp(
        parsed.smdpAddress,
      );
      final predictedSize = _sizeService.predictSize(
        eid: widget.currentEid,
        smdpAddress: parsed.smdpAddress,
        serviceProviderName: inferredCarrier,
      );
      await _vault.addEntry(
        DormantEsimEntry(
          nickname: inferredCarrier ?? parsed.smdpAddress,
          lpaCode: parsed.canonical,
          smdpAddress: parsed.smdpAddress,
          matchingId: parsed.matchingId,
          smdpOid: parsed.smdpOid,
          confirmationCode: parsed.confirmationCodeHint,
          carrierName: inferredCarrier,
          predictedSizeBytes: predictedSize,
          createdAtMs: now,
          updatedAtMs: now,
        ),
      );
      imported++;
    }
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已批量导入 $imported 张待激活 eSIM（跳过重复 $skipped 张）')),
    );
  }

  Future<void> _importFromQrScan() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const QrScannerPage()),
    );
    if (code == null || !mounted) return;
    final parsed = LpaClipboardParser.parse(code);
    if (parsed == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('二维码中未检测到有效的 LPA:1\$ 激活码')));
      return;
    }
    await _openEditDialog(prefill: parsed);
  }

  Future<void> _importFromGalleryImage() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = result?.files.single.path;
    if (path == null || !mounted) return;
    String? decoded;
    const bool useZxing = bool.fromEnvironment(
      'ENABLE_ZXING',
      defaultValue: true,
    );
    if ((PlatformX.isWindows || PlatformX.isLinux) && useZxing) {
      decoded = await decodeQrWithZxing(path);
    } else {
      try {
        final controller = ms.MobileScannerController();
        try {
          final capture = await controller.analyzeImage(path);
          if (capture != null && capture.barcodes.isNotEmpty) {
            decoded = capture.barcodes.first.rawValue;
          }
        } finally {
          await controller.dispose();
        }
      } catch (_) {
        if (useZxing) {
          decoded = await decodeQrWithZxing(path);
        }
      }
    }
    if (!mounted) return;
    final parsed = decoded == null ? null : LpaClipboardParser.parse(decoded);
    if (parsed == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未能从所选图片中识别到有效的 LPA 二维码')));
      return;
    }
    await _openEditDialog(prefill: parsed);
  }

  Future<void> _openEditDialog({
    DormantEsimEntry? existing,
    ParsedLpaCode? prefill,
  }) async {
    final initialLpa = existing?.lpaCode ?? prefill?.canonical ?? '';
    final inferredCarrier =
        existing?.carrierName ??
        (prefill != null
            ? _sizeService.inferCarrierForSmdp(prefill.smdpAddress)
            : null);

    final lpaController = TextEditingController(text: initialLpa);
    final nameController = TextEditingController(
      text: existing?.nickname ?? inferredCarrier ?? prefill?.smdpAddress ?? '',
    );
    final carrierController = TextEditingController(
      text: inferredCarrier ?? '',
    );
    final countryController = TextEditingController(
      text: existing?.countryCode ?? '',
    );
    final sourceController = TextEditingController(
      text: existing?.sourceNote ?? '',
    );
    final priceController = TextEditingController(
      text: existing?.purchasePrice?.toStringAsFixed(2) ?? '',
    );
    final currencyController = TextEditingController(
      text: existing?.currency ?? 'USD',
    );
    final ccController = TextEditingController(
      text: existing?.confirmationCode ?? prefill?.confirmationCodeHint ?? '',
    );
    final notesController = TextEditingController(text: existing?.notes ?? '');
    DateTime? activateBy = existing?.activateBy;
    String? errorText;
    Animation<double>? routeAnim;

    final saved = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '取消',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (dialogContext, anim1, anim2) {
        routeAnim = anim1;
        return StatefulBuilder(
          builder: (context, setModalState) {
          final tokens = PilotThemeTokens.of(context);
          final parsed = LpaClipboardParser.parse(lpaController.text);
          final predictedSize = parsed == null
              ? existing?.predictedSizeBytes
              : _sizeService.predictSize(
                  eid: widget.currentEid,
                  smdpAddress: parsed.smdpAddress,
                  serviceProviderName: carrierController.text.trim().isEmpty
                      ? null
                      : carrierController.text.trim(),
                );

          return SimpleDialogContainer(
            title: existing == null ? '添加待激活 eSIM' : '编辑 eSIM 记录',
            maxWidth: 460,
            secondaryActionLabel: '取消',
            onSecondaryAction: () => Navigator.of(dialogContext).pop(false),
            primaryActionLabel: '保存',
            onPrimaryAction: () async {
              final valid = LpaClipboardParser.parse(lpaController.text);
              if (valid == null) {
                setModalState(
                  () => errorText = '未识别到有效的 LPA 激活码，请检查 SM-DP+ 域名格式。',
                );
                return;
              }
              final now = DateTime.now().millisecondsSinceEpoch;
              final price = double.tryParse(priceController.text.trim());
              final carrier = carrierController.text.trim();
              final nickname = nameController.text.trim().isEmpty
                  ? (carrier.isNotEmpty ? carrier : valid.smdpAddress)
                  : nameController.text.trim();
              final size = _sizeService.predictSize(
                eid: widget.currentEid,
                smdpAddress: valid.smdpAddress,
                serviceProviderName: carrier.isEmpty ? null : carrier,
              );

              if (existing == null) {
                await _vault.addEntry(
                  DormantEsimEntry(
                    nickname: nickname,
                    lpaCode: valid.canonical,
                    smdpAddress: valid.smdpAddress,
                    matchingId: valid.matchingId,
                    smdpOid: valid.smdpOid,
                    confirmationCode: ccController.text.trim().isEmpty
                        ? null
                        : ccController.text.trim(),
                    carrierName: carrier.isEmpty ? null : carrier,
                    countryCode: countryController.text.trim().isEmpty
                        ? null
                        : countryController.text.trim().toUpperCase(),
                    sourceNote: sourceController.text.trim().isEmpty
                        ? null
                        : sourceController.text.trim(),
                    purchasePrice: price,
                    currency: currencyController.text.trim().isEmpty
                        ? 'USD'
                        : currencyController.text.trim().toUpperCase(),
                    activateByMs: activateBy?.millisecondsSinceEpoch,
                    predictedSizeBytes: size,
                    notes: notesController.text.trim().isEmpty
                        ? null
                        : notesController.text.trim(),
                    createdAtMs: now,
                    updatedAtMs: now,
                  ),
                );
              } else {
                await _vault.updateEntry(
                  DormantEsimEntry(
                    id: existing.id,
                    nickname: nickname,
                    lpaCode: valid.canonical,
                    smdpAddress: valid.smdpAddress,
                    matchingId: valid.matchingId,
                    smdpOid: valid.smdpOid,
                    confirmationCode: ccController.text.trim().isEmpty
                        ? null
                        : ccController.text.trim(),
                    carrierName: carrier.isEmpty ? null : carrier,
                    countryCode: countryController.text.trim().isEmpty
                        ? null
                        : countryController.text.trim().toUpperCase(),
                    sourceNote: sourceController.text.trim().isEmpty
                        ? null
                        : sourceController.text.trim(),
                    purchasePrice: price,
                    currency: currencyController.text.trim().isEmpty
                        ? 'USD'
                        : currencyController.text.trim().toUpperCase(),
                    activateByMs: activateBy?.millisecondsSinceEpoch,
                    predictedSizeBytes: size,
                    status: existing.status,
                    installedIccid: existing.installedIccid,
                    installedAtMs: existing.installedAtMs,
                    notes: notesController.text.trim().isEmpty
                        ? null
                        : notesController.text.trim(),
                    createdAtMs: existing.createdAtMs,
                    updatedAtMs: now,
                  ),
                );
              }
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PilotLabeledField(
                    label: 'LPA 激活码 *',
                    trailing: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () async {
                        final clip = await Clipboard.getData(
                          Clipboard.kTextPlain,
                        );
                        if (clip?.text == null) return;
                        final extracted = LpaClipboardParser.parse(clip!.text!);
                        setModalState(() {
                          lpaController.text =
                              extracted?.canonical ?? clip.text!.trim();
                          if (extracted != null) {
                            final carrier = _sizeService.inferCarrierForSmdp(
                              extracted.smdpAddress,
                            );
                            if (carrierController.text.isEmpty &&
                                carrier != null) {
                              carrierController.text = carrier;
                            }
                            if (nameController.text.isEmpty) {
                              nameController.text =
                                  carrier ?? extracted.smdpAddress;
                            }
                          }
                        });
                      },
                      icon: const Icon(Icons.content_paste_rounded, size: 14),
                      label: const Text('粘贴', style: TextStyle(fontSize: 12)),
                    ),
                    child: TextField(
                      controller: lpaController,
                      minLines: 2,
                      maxLines: 3,
                      style: tokens.tabularStyle(fontSize: 12.5),
                      decoration: const InputDecoration(
                        hintText: '粘贴 LPA:1\$... 或整段订单邮件自动提取',
                      ),
                      onChanged: (_) => setModalState(() => errorText = null),
                    ),
                  ),
                  if (parsed != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: tokens.cockpitSurface,
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Text(
                        'SM-DP+: ${parsed.smdpAddress}\n'
                        'Matching ID: ${parsed.matchingId.isEmpty ? "(空)" : parsed.matchingId}'
                        '${predictedSize != null ? '\n预估占用空间: ${SizeFormatter.format(predictedSize)}' : ''}',
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  PilotLabeledField(
                    label: '备注名称',
                    child: TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                        hintText: '如：英国 VOXI 备用卡 / 3HK 365天流量',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  PilotAdaptiveRow(
                    minWidth: 280,
                    flexes: const [64, 36],
                    spacing: 8,
                    runSpacing: 10,
                    children: [
                      PilotLabeledField(
                        label: '运营商',
                        child: TextField(
                          controller: carrierController,
                          onChanged: (_) => setModalState(() {}),
                        ),
                      ),
                      PilotLabeledField(
                        label: '国家码',
                        child: TextField(
                          controller: countryController,
                          style: tokens.tabularStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'GB / HK / US',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PilotAdaptiveRow(
                    minWidth: 280,
                    flexes: const [64, 36],
                    spacing: 8,
                    runSpacing: 10,
                    children: [
                      PilotLabeledField(
                        label: '购入价格',
                        child: TextField(
                          controller: priceController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          style: tokens.tabularStyle(fontSize: 13),
                          decoration: const InputDecoration(hintText: '可选'),
                        ),
                      ),
                      PilotLabeledField(
                        label: '币种',
                        child: TextField(
                          controller: currencyController,
                          style: tokens.tabularStyle(fontSize: 13),
                          decoration: const InputDecoration(
                            hintText: 'GBP / USD',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PilotAdaptiveRow(
                    minWidth: 280,
                    flexes: const [64, 36],
                    spacing: 8,
                    runSpacing: 10,
                    children: [
                      PilotLabeledField(
                        label: '购买渠道 / 订单号',
                        child: TextField(
                          controller: sourceController,
                          decoration: const InputDecoration(hintText: '可选'),
                        ),
                      ),
                      PilotLabeledField(
                        label: '确认码 (CC)',
                        child: TextField(
                          controller: ccController,
                          style: tokens.tabularStyle(fontSize: 13),
                          decoration: const InputDecoration(hintText: '可选'),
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
                            final picked = await showDatePicker(
                              context: context,
                              initialDate:
                                  activateBy ??
                                  DateTime.now().add(const Duration(days: 90)),
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                            );
                            if (picked != null) {
                              setModalState(() => activateBy = picked);
                            }
                          },
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(
                            activateBy == null
                                ? '设置最晚激活日期'
                                : '最晚激活: ${DateFormat('yyyy-MM-dd').format(activateBy!)}',
                          ),
                        ),
                      ),
                      if (activateBy != null)
                        IconButton(
                          tooltip: '清除日期',
                          onPressed: () =>
                              setModalState(() => activateBy = null),
                          icon: const Icon(Icons.clear),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  PilotLabeledField(
                    label: '备注说明',
                    child: TextField(controller: notesController, maxLines: 2),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: tokens.semanticPillDecoration(
                        tokens.danger,
                        radius: tokens.smallRadius,
                      ),
                      child: Text(
                        errorText!,
                        style: TextStyle(
                          color: tokens.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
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

    disposeControllersAfterModal(routeAnim, [
      lpaController,
      nameController,
      carrierController,
      countryController,
      sourceController,
      priceController,
      currencyController,
      ccController,
      notesController,
    ]);

    if (saved == true) {
      await _reload();
    }
  }

  Future<void> _installEntry(DormantEsimEntry entry) async {
    if (entry.lpaCode.trim().isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('该条目的加密激活码无法由当前设备 Keystore 解密，请重新编辑录入。'),
        ),
      );
      return;
    }
    if (widget.onInstallLpa == null) {
      await Clipboard.setData(ClipboardData(text: entry.lpaCode));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('当前未连接可写入的 eUICC 读卡器，已将 LPA 激活码复制到剪贴板。'),
        ),
      );
      return;
    }

    final ok = await widget.onInstallLpa!(entry.lpaCode);
    if (ok && entry.id != null) {
      await _vault.markInstalled(entry.id!);
      await _reload();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已将「${entry.nickname}」标记为已写入读卡器')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final dormantCount = _entries.where((e) => e.isDormant).length;
    final installedCount = _entries.where((e) => e.isInstalled).length;
    final visible = _filteredEntries;
    final filterIdx = switch (_filter) {
      DormantEsimEntry.statusInstalled => 1,
      'all' => 2,
      _ => 0,
    };

    return StyledHeaderScaffold(
      title: 'LPA 囤卡保险箱',
      subtitle: '硬件加密托管 · 剪贴板识别',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: SizedBox(
            height: 36,
            child: FilledButton.icon(
              onPressed: () => _openEditDialog(),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                minimumSize: const Size(0, 36),
              ),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('录入 LPA', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PilotSegmentedBar(
                  compact: true,
                  selectedIndex: filterIdx,
                  onChanged: (idx) {
                    setState(() {
                      _filter = switch (idx) {
                        1 => DormantEsimEntry.statusInstalled,
                        2 => 'all',
                        _ => DormantEsimEntry.statusDormant,
                      };
                    });
                  },
                  items: [
                    PilotSegmentItem(
                      label: '待激活',
                      badgeText: '$dormantCount',
                    ),
                    PilotSegmentItem(
                      label: '已写入',
                      badgeText: '$installedCount',
                    ),
                    PilotSegmentItem(
                      label: '全部',
                      badgeText: '${_entries.length}',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 40,
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                      hintText: '搜索名称、运营商或 SM-DP+…',
                      contentPadding: EdgeInsets.zero,
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: AppLocalizations.of(context)?.clear ?? 'Clear',
                              icon: const Icon(Icons.close_rounded, size: 17),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {});
                              },
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.content_paste_rounded, size: 15),
                      label: const Text('剪贴板一键导入'),
                      onPressed: _importFromClipboard,
                    ),
                    if (!PlatformX.isWindows && !PlatformX.isLinux)
                      ActionChip(
                        avatar: const Icon(Icons.qr_code_scanner, size: 15),
                        label: const Text('扫码入库'),
                        onPressed: _importFromQrScan,
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.image_outlined, size: 15),
                      label: const Text('相册二维码'),
                      onPressed: _importFromGalleryImage,
                    ),
                  ],
                ),
                if (widget.freeNvramBytes != null) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      NvramSegmentedBar(
                        freeBytes: widget.freeNvramBytes!,
                        compact: true,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '当前读卡器可用 NVRAM：${SizeFormatter.format(widget.freeNvramBytes!)}',
                          style: tokens.tabularStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? Center(child: LoadingSpinner(color: tokens.primary))
                : visible.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 420),
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: BorderRadius.circular(
                            tokens.cardRadius,
                          ),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PilotIconBox(
                              icon: Icons.inventory_2_rounded,
                              tone: tokens.primary,
                              size: 48,
                              iconSize: 22,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _filter == DormantEsimEntry.statusDormant
                                  ? '暂无未激活的 eSIM 囤卡'
                                  : '暂无符合条件的记录',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '把已购未激活的 LPA:1\$ 激活码或整封订单邮件复制到剪贴板，点击上方「剪贴板一键导入」即可自动识别加密入库。',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      4,
                      16,
                      28 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (context, index) =>
                        _buildEntryCard(visible[index], tokens),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEntryCard(DormantEsimEntry entry, PilotThemeTokens tokens) {
    final daysLeft = entry.daysUntilDeadline();
    final freeBytes = widget.freeNvramBytes;
    final sizeBytes = entry.predictedSizeBytes;
    final fitsFreeSpace =
        freeBytes != null && sizeBytes != null ? sizeBytes <= freeBytes : null;
    final fitPct = (freeBytes != null && freeBytes > 0 && sizeBytes != null)
        ? ((sizeBytes / freeBytes) * 100).round().clamp(1, 999)
        : null;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: tokens.elevatedCardDecoration(
        radius: tokens.cardRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IsoCountryBadge(
                isoCode: entry.countryCode,
                carrierHint: '${entry.nickname} ${entry.smdpAddress}',
                compact: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  entry.nickname,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2),
                decoration: entry.isDormant
                    ? tokens.semanticPillDecoration(tokens.primary, radius: 6)
                    : tokens.neutralPillDecoration(radius: 6),
                child: Text(
                  entry.isDormant ? '待激活' : '✓ 已写入',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: entry.isDormant
                        ? tokens.primary
                        : tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'SM-DP+: ${entry.smdpAddress}',
            style: tokens.tabularStyle(
              fontSize: 11.5,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              if (entry.carrierName != null && entry.carrierName!.isNotEmpty)
                _badge(tokens, Icons.cell_tower_rounded, entry.carrierName!),
              if (sizeBytes != null)
                _badge(
                  tokens,
                  fitsFreeSpace == false
                      ? Icons.warning_amber_rounded
                      : Icons.memory_rounded,
                  '预估 ${SizeFormatter.format(sizeBytes)}'
                  '${fitsFreeSpace == true ? ' · 可写入' : (fitsFreeSpace == false ? ' · 空间不足' : '')}',
                  tone: fitsFreeSpace == false ? tokens.danger : null,
                ),
              if (daysLeft != null)
                _badge(
                  tokens,
                  Icons.event_outlined,
                  daysLeft < 0
                      ? '已超过激活期限 ${-daysLeft} 天'
                      : '剩 $daysLeft 天激活 (${DateFormat('yyyy-MM-dd').format(entry.activateBy!)})',
                  tone: daysLeft < 0
                      ? tokens.danger
                      : (daysLeft <= 14 ? tokens.warning : null),
                ),
              if (entry.purchasePrice != null)
                _badge(
                  tokens,
                  Icons.payments_outlined,
                  '${entry.currency} ${entry.purchasePrice!.toStringAsFixed(2)}',
                ),
            ],
          ),
          if (entry.isDormant &&
              freeBytes != null &&
              sizeBytes != null &&
              fitPct != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: tokens.recessedBayDecoration(radius: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '当前芯片装填预检',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                      Text(
                        fitsFreeSpace == true
                            ? '✓ 占可用闪存 $fitPct%'
                            : '空间不足 ($fitPct%)',
                        style: tokens.tabularStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: fitsFreeSpace == false
                              ? tokens.danger
                              : (fitPct > 65
                                    ? tokens.warning
                                    : tokens.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  DualColorNvramBar(
                    freeBytes: freeBytes,
                    projectedBytes: sizeBytes,
                    totalReferenceBytes: freeBytes,
                    height: 6,
                  ),
                ],
              ),
            ),
          ],
          if (entry.sourceNote != null && entry.sourceNote!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '渠道：${entry.sourceNote}',
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
          ],
          if (entry.notes != null && entry.notes!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              entry.notes!,
              style: TextStyle(fontSize: 12, color: tokens.textSecondary),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (entry.isDormant)
                FilledButton.icon(
                  onPressed: () => _installEntry(entry),
                  icon: const Icon(Icons.sim_card_download_outlined, size: 17),
                  label: Text(
                    widget.onInstallLpa != null ? '一键写入读卡器' : '复制并安装',
                  ),
                ),
              OutlinedButton.icon(
                onPressed: () async {
                  if (entry.lpaCode.trim().isEmpty) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          '该条目的加密激活码无法由当前设备 Keystore 解密，请重新编辑录入。',
                        ),
                      ),
                    );
                    return;
                  }
                  await Clipboard.setData(ClipboardData(text: entry.lpaCode));
                  if (!mounted) return;
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(const SnackBar(content: Text('已复制 LPA 激活码')));
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('复制 LPA'),
              ),
              OutlinedButton.icon(
                onPressed: () => _openEditDialog(existing: entry),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('编辑'),
              ),
              TextButton(
                onPressed: () async {
                  if (entry.id == null) return;
                  if (entry.isDormant) {
                    await _vault.markInstalled(entry.id!);
                  } else {
                    await _vault.markDormant(entry.id!);
                  }
                  await _reload();
                },
                child: Text(entry.isDormant ? '标记已写入' : '恢复待激活'),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: tokens.danger),
                onPressed: () async {
                  if (entry.id == null) return;
                  final ok = await showGeneralDialog<bool>(
                    context: context,
                    barrierDismissible: true,
                    barrierLabel: '取消',
                    barrierColor: PilotThemeTokens.of(context).scrim,
                    transitionDuration: PilotThemeTokens.motionDuration(
                      context,
                    ),
                    pageBuilder: (ctx, anim1, anim2) {
                      final dTokens = PilotThemeTokens.of(ctx);
                      return SimpleDialogContainer(
                        title: '删除未启用卡片？',
                        secondaryActionLabel: '取消',
                        onSecondaryAction: () => Navigator.of(ctx).pop(false),
                        primaryActionLabel: '删除',
                        isPrimaryDestructive: true,
                        onPrimaryAction: () => Navigator.of(ctx).pop(true),
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(
                            '确定删除「${entry.nickname}」及其 LPA 激活码？删除后不可恢复。',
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
                  if (ok == true) {
                    await _vault.deleteEntry(entry.id!);
                    await _reload();
                  }
                },
                child: const Text('删除'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _badge(
    PilotThemeTokens tokens,
    IconData icon,
    String text, {
    Color? tone,
  }) {
    final fg = tone ?? tokens.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: tone != null
          ? tokens.semanticPillDecoration(tone, radius: 6)
          : tokens.neutralPillDecoration(radius: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: fg),
          const SizedBox(width: 4),
          Text(
            text,
            style: tokens.tabularStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
