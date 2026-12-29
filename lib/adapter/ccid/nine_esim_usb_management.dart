import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/pilot_theme_tokens.dart';
import '../../utils/hex_utils.dart';
import '../../widgets/common/pilot_visuals.dart';
import '../../widgets/common/simple_dialog_container.dart';
import '../euicc_adapter.dart';
import 'nine_esim_usb_protocol.dart';

class NineEsimUsbManagement {
  static Future<void> show(BuildContext context, BaseAdapter adapter) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: isZh ? '关闭' : 'Close',
      barrierColor: PilotThemeTokens.of(context).scrim,
      transitionDuration: PilotThemeTokens.motionDuration(context),
      pageBuilder: (_, anim1, anim2) => _NineEsimUsbDialog(adapter: adapter),
    );
  }
}

class _NineEsimUsbDialog extends StatefulWidget {
  const _NineEsimUsbDialog({required this.adapter});

  final BaseAdapter adapter;

  @override
  State<_NineEsimUsbDialog> createState() => _NineEsimUsbDialogState();
}

class _NineEsimUsbDialogState extends State<_NineEsimUsbDialog> {
  late final TextEditingController _deviceName;
  late final TextEditingController _password;
  late final TextEditingController _atr;
  bool _euiccMode = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final readerName = widget.adapter.connectedReader?.name ?? '';
    final id = RegExp(r'([0-9A-Fa-f]{6})$').firstMatch(readerName)?.group(1);
    _deviceName = TextEditingController(text: id?.toUpperCase() ?? '');
    _password = TextEditingController();
    _atr = TextEditingController(text: NineEsimUsbProtocol.defaultAtr);
  }

  @override
  void dispose() {
    _deviceName.dispose();
    _password.dispose();
    _atr.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _busy = true);
    try {
      await widget.adapter.runExclusive(operation);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(isZh ? '写卡器配置已更新' : 'Writer updated')),
      );
    } catch (error) {
      if (!mounted) return;
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: AppLocalizations.of(context)!.ok,
        barrierColor: PilotThemeTokens.of(context).scrim,
        transitionDuration: PilotThemeTokens.motionDuration(context),
        pageBuilder: (dialogCtx, anim1, anim2) {
          final tokens = PilotThemeTokens.of(dialogCtx);
          return SimpleDialogContainer(
            title: isZh ? '写卡器更新失败' : 'Update failed',
            primaryActionLabel: AppLocalizations.of(dialogCtx)!.ok,
            onPrimaryAction: () => Navigator.pop(dialogCtx),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                error.toString(),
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
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _requireSuccess(Uint8List response) {
    final hex = HexUtils.bytesToHex(response).toUpperCase();
    if (!(hex.endsWith('9000') || hex.endsWith('6100'))) {
      throw Exception('Writer returned $hex');
    }
  }

  Future<void> _setPassword() => _run(() async {
    final response = await widget.adapter.sendRawApdu(
      NineEsimUsbProtocol.setPasswordCommand(
        deviceName: _deviceName.text,
        password: _password.text,
      ),
    );
    _requireSuccess(response);
  });

  Future<void> _setAtr() => _run(() async {
    final atr = NineEsimUsbProtocol.setEuiccCapability(_atr.text, _euiccMode);
    _atr.text = atr;
    _requireSuccess(
      await widget.adapter.sendRawApdu(
        NineEsimUsbProtocol.enableAtrProgrammingCommand(),
      ),
    );
    _requireSuccess(
      await widget.adapter.sendRawApdu(NineEsimUsbProtocol.setAtrCommand(atr)),
    );
  });

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return SimpleDialogContainer(
      title: isZh ? '9eSIM USB 写卡器设置' : '9eSIM USB settings',
      maxWidth: 440,
      isLoading: _busy,
      primaryActionLabel: AppLocalizations.of(context)!.close,
      onPrimaryAction: _busy ? null : () => Navigator.pop(context),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PilotLabeledField(
              label: isZh ? '设备编号 (Device ID)' : 'Device ID',
              child: TextField(
                controller: _deviceName,
                style: tokens.monoStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: isZh ? '6 位十六进制字符' : '6 hex characters',
                ),
              ),
            ),
            const SizedBox(height: 10),
            PilotLabeledField(
              label: isZh ? '新连接密码' : 'New password',
              child: TextField(
                controller: _password,
                obscureText: true,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: _busy ? null : _setPassword,
                child: Text(isZh ? '写入密码' : 'Set password'),
              ),
            ),
            Divider(height: 24, color: tokens.borderSubtle),
            PilotLabeledField(
              label: 'ATR',
              child: TextField(
                controller: _atr,
                maxLines: 2,
                style: tokens.monoStyle(fontSize: 12.5),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.smallRadius + 1),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isZh ? 'eUICC 模式' : 'eUICC mode',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isZh
                              ? '在 T=15 接口字节中广播 eUICC 能力标识'
                              : 'Advertise eUICC-related functions in the T=15 interface bytes',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  PilotSwitch(
                    value: _euiccMode,
                    semanticLabel: isZh ? 'eUICC 模式' : 'eUICC mode',
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _euiccMode = value),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: _busy ? null : _setAtr,
                child: Text(isZh ? '写入 ATR' : 'Set ATR'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
