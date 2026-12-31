import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../settings/app_settings.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/common/premium_dialogs.dart';
import '../../widgets/styled_header_scaffold.dart';

class AidSettingsPage extends StatefulWidget {
  const AidSettingsPage({super.key});

  @override
  State<AidSettingsPage> createState() => _AidSettingsPageState();
}

class _AidSettingsPageState extends State<AidSettingsPage> {
  final _addController = TextEditingController();

  @override
  void dispose() {
    _addController.dispose();
    super.dispose();
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _addAid() async {
    final text = _addController.text.trim();
    if (text.isEmpty) return;

    final clean = text.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    if (clean.isEmpty || clean.length % 2 != 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.invalidHexString)),
      );
      return;
    }

    final settings = AppSettings();
    final newAids = List<String>.from(settings.aids);

    if (!newAids.contains(clean.toUpperCase())) {
      newAids.add(clean.toUpperCase());
      await settings.setAids(newAids);
    }

    if (!mounted) return;
    _addController.clear();
    setState(() {});
  }

  Future<void> _removeAid(int index) async {
    final settings = AppSettings();
    final newAids = List<String>.from(settings.aids);
    newAids.removeAt(index);
    await settings.setAids(newAids);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _resetDefaults() async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await PremiumDialogs.showConfirmDialog(
      context: context,
      title: l10n.resetToDefaults,
      message: _isZh(context)
          ? '确认将 ISD-R 应用标识符列表恢复为默认出厂配置吗？自定义添加的 AID 将被清除。'
          : 'Reset ISD-R AIDs to factory defaults? Custom AID entries will be cleared.',
      confirmLabel: l10n.resetToDefaults,
      isDestructive: true,
    );
    if (confirmed != true || !mounted) return;
    final settings = AppSettings();
    const defaults = [
      'A06573746B6D65FFFF4953442D522030',
      'A06573746B6D65FFFF4953442D522031',
      'A0000005591010FFFFFFFF8900000100',
      'A0000005591010FFFFFFFF8900050500',
      'A0000005591010000000008900000300',
      'A0000005591010FFFFFFFF8900000177',
    ];
    await settings.setAids(defaults);
    if (!mounted) return;
    setState(() {});

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.resetToDefaultsSuccess),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings();
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isZh = _isZh(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 16;

    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final aids = settings.aids;

        return StyledHeaderScaffold(
          title: l10n.isdrAids,
          subtitle: l10n.configureDefaultAids,
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: BorderRadius.circular(tokens.cardRadius),
                    border: Border.all(color: tokens.border),
                  ),
                  child: PilotLabeledField(
                    label: isZh
                        ? '新增 ISD-R 应用标识符 (HEX)'
                        : 'Add ISD-R Application Identifier (HEX)',
                    trailing: Text(
                      isZh ? '${aids.length} 项已启用' : '${aids.length} active',
                      style: tokens.tabularStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: tokens.primary,
                      ),
                    ),
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final stack =
                            box.maxWidth < 310 ||
                            MediaQuery.textScalerOf(context).scale(1.0) > 1.2;
                        final field = SizedBox(
                          height: 44,
                          child: TextField(
                            controller: _addController,
                            style: tokens.monoStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                            decoration: InputDecoration(
                              hintText: l10n.addAidHexHint,
                              hintStyle: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textTertiary,
                              ),
                              filled: true,
                              fillColor: tokens.cockpitSurface,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                                borderSide: BorderSide(color: tokens.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                                borderSide: BorderSide(
                                  color: tokens.borderActive,
                                  width: 1.4,
                                ),
                              ),
                            ),
                            onSubmitted: (_) => _addAid(),
                          ),
                        );
                        final addBtn = SizedBox(
                          width: stack ? double.infinity : null,
                          height: 44,
                          child: FilledButton.icon(
                            onPressed: _addAid,
                            style: FilledButton.styleFrom(
                              backgroundColor: tokens.primarySolid,
                              foregroundColor: tokens.switchThumbOn,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.smallRadius,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: Text(
                              isZh ? '添加' : 'Add',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        );
                        if (stack) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              field,
                              const SizedBox(height: 10),
                              addBtn,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: field),
                            const SizedBox(width: 10),
                            addBtn,
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: aids.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final aid = aids[index];
                    final byteCount = aid.length ~/ 2;
                    return Dismissible(
                      key: ValueKey(aid),
                      direction: DismissDirection.endToStart,
                      onDismissed: (_) => _removeAid(index),
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 18),
                        decoration: BoxDecoration(
                          color: tokens.dangerSolid,
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                        ),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          color: tokens.switchThumbOn,
                        ),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: BorderRadius.circular(
                            tokens.mediumRadius,
                          ),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              tokens.mediumRadius,
                            ),
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: aid));
                              HapticFeedback.lightImpact();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(l10n.aidCopied),
                                  duration: const Duration(milliseconds: 900),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                              child: Builder(
                                builder: (context) {
                                  final upper = aid.toUpperCase();
                                  final (Color aidTone, String vendorTag) =
                                      upper.startsWith('A06573746B6D65')
                                      ? (
                                          upper.endsWith('31')
                                              ? tokens.secondary
                                              : tokens.gold,
                                          upper.endsWith('31')
                                              ? 'ESTK · SE1'
                                              : 'ESTK · SE0',
                                        )
                                      : upper ==
                                            'A0000005591010FFFFFFFF8900000100'
                                      ? (tokens.primary, 'GSMA SGP.22')
                                      : upper.startsWith('A0000005591010')
                                      ? (tokens.cyan, 'VENDOR ISD-R')
                                      : (tokens.violet, 'CUSTOM AID');

                                  return Row(
                                    children: [
                                      PilotIconBox(
                                        icon: Icons.memory_rounded,
                                        tone: aidTone,
                                        size: 34,
                                        iconSize: 17,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Wrap(
                                              spacing: 6,
                                              runSpacing: 4,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 5,
                                                        vertical: 1,
                                                      ),
                                                  decoration: tokens
                                                      .neutralPillDecoration(
                                                        radius: 4,
                                                      ),
                                                  child: Text(
                                                    '#${(index + 1).toString().padLeft(2, '0')}',
                                                    style: tokens.tabularStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color:
                                                          tokens.textSecondary,
                                                    ),
                                                  ),
                                                ),
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 5.5,
                                                        vertical: 1,
                                                      ),
                                                  decoration: tokens
                                                      .semanticPillDecoration(
                                                        aidTone,
                                                        radius: 4,
                                                      ),
                                                  child: Text(
                                                    vendorTag,
                                                    style: tokens.tabularStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: aidTone,
                                                    ),
                                                  ),
                                                ),
                                                Text(
                                                  '$byteCount Bytes · ${isZh ? '点击复制' : 'Tap to copy'}',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: tokens.tabularStyle(
                                                    fontSize: 11,
                                                    color: tokens.textTertiary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              aid,
                                              style: tokens.monoStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: tokens.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: l10n.delete,
                                        constraints: const BoxConstraints(
                                          minWidth: 48,
                                          minHeight: 48,
                                        ),
                                        icon: Icon(
                                          Icons.delete_outline_rounded,
                                          size: 19,
                                          color: tokens.danger,
                                        ),
                                        onPressed: () => _removeAid(index),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              Container(
                padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPad),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border(top: BorderSide(color: tokens.borderSubtle)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: TextButton.icon(
                    onPressed: _resetDefaults,
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.danger,
                      backgroundColor: tokens.danger.withValues(
                        alpha: tokens.isDark ? 0.12 : 0.08,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(tokens.smallRadius),
                        side: BorderSide(
                          color: tokens.danger.withValues(alpha: 0.28),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: Text(
                      l10n.resetToDefaults,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
