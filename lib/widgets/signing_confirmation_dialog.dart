import 'package:flutter/material.dart';

import '../adapter/euicc_adapter.dart';
import '../l10n/app_localizations.dart';
import '../theme/pilot_theme_tokens.dart';
import 'common/loading_spinner.dart';
import 'common/pilot_visuals.dart';
import 'common/simple_dialog_container.dart';
import 'profiles_screen/reader_dropdown.dart';

class SigningConfirmationDialog extends StatefulWidget {
  final String smdpAddress;
  final String matchingId;
  final String? callbackHost;
  final List<Reader> readers;
  final Future<String?> Function(
    Reader reader,
    void Function(String status) updateStatus,
  )
  onSign;
  final int? tac;
  final int? imeiHigh;
  final int? imeiLow;

  const SigningConfirmationDialog({
    super.key,
    required this.smdpAddress,
    required this.matchingId,
    this.callbackHost,
    required this.readers,
    required this.onSign,
    this.tac,
    this.imeiHigh,
    this.imeiLow,
  });

  @override
  State<SigningConfirmationDialog> createState() =>
      _SigningConfirmationDialogState();
}

class _SigningConfirmationDialogState extends State<SigningConfirmationDialog> {
  late Reader? _selectedReader;
  bool _isSigning = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _selectedReader = widget.readers.isNotEmpty ? widget.readers.first : null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final l10n = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    const showFullEid = true;

    return SimpleDialogContainer(
      title: l10n.authorizeSigning,
      headerAction: PilotIconBox(
        icon: Icons.vpn_key_outlined,
        tone: tokens.primary,
        size: 32,
        iconSize: 16,
      ),
      secondaryActionLabel: l10n.cancel,
      onSecondaryAction: () => Navigator.pop(context),
      primaryActionLabel: l10n.sign,
      isLoading: _isSigning,
      onPrimaryAction: _selectedReader == null ? null : _handleSign,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.signingDescription,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                _buildInfoRow(tokens, l10n.smdpAddress, widget.smdpAddress),
                const SizedBox(height: 10),
                _buildInfoRow(tokens, l10n.message, widget.matchingId),
                if (widget.callbackHost != null &&
                    widget.callbackHost!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _buildInfoRow(
                    tokens,
                    isZh ? '回调域名' : 'Callback',
                    widget.callbackHost!,
                  ),
                ],
                if (widget.tac != null ||
                    widget.imeiHigh != null ||
                    widget.imeiLow != null) ...[
                  const SizedBox(height: 10),
                  _buildInfoRow(
                    tokens,
                    isZh ? '设备校验参数' : 'Params',
                    '${widget.tac ?? 0}, ${widget.imeiHigh ?? 0}, ${widget.imeiLow ?? 0}',
                  ),
                ],
                const SizedBox(height: 16),
                PilotLabeledField(
                  label: l10n.selectReaderTitle,
                  child: buildReaderDropdown(
                    context: context,
                    selectedReader: _selectedReader,
                    readers: widget.readers,
                    showFullEid: showFullEid,
                    onChanged: _isSigning
                        ? null
                        : (Reader? r) => setState(() => _selectedReader = r),
                  ),
                ),
              ],
            ),
          ),
          if (_isSigning)
            Positioned.fill(
              child: Container(
                color: tokens.surface.withValues(alpha: 0.86),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LoadingSpinner(color: tokens.primary),
                      if (_status != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          _status!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _handleSign() async {
    if (_selectedReader == null) return;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');

    setState(() {
      _isSigning = true;
      _status = isZh ? '正在连接读卡器…' : 'Connecting...';
    });

    try {
      final result = await widget.onSign(_selectedReader!, (status) {
        if (mounted) {
          final localized = isZh
              ? switch (status) {
                  'Connecting...' => '正在连接读卡器…',
                  'Getting eUICC info...' => '正在读取 eUICC 芯片信息…',
                  'Authenticating with SM-DP+...' => '正在与 SM-DP+ 服务器双向鉴权…',
                  'Signing...' => '正在使用芯片私钥签名…',
                  _ => status,
                }
              : status;
          setState(() => _status = localized);
        }
      });
      if (mounted) Navigator.pop(context, result);
    } catch (e) {
      if (mounted) {
        final tokens = PilotThemeTokens.of(context);
        setState(() {
          _isSigning = false;
          _status = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isZh ? '签名失败：$e' : 'Signing failed: $e',
              style: TextStyle(color: tokens.onPrimary),
            ),
            backgroundColor: tokens.dangerSolid,
          ),
        );
      }
    }
  }

  Widget _buildInfoRow(PilotThemeTokens tokens, String label, String value) {
    return PilotLabeledField(
      label: label,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: tokens.cockpitSurface,
          borderRadius: BorderRadius.circular(tokens.smallRadius),
          border: Border.all(color: tokens.border),
        ),
        child: Text(
          value,
          style: tokens.monoStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
      ),
    );
  }
}
