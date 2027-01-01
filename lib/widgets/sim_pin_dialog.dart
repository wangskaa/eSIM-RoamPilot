import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adapter/euicc_adapter.dart';
import '../services/sim_pin_service.dart';
import '../theme/pilot_theme_tokens.dart';
import 'common/pilot_visuals.dart';
import 'common/simple_dialog_container.dart';

/// Interactive Titanium dialog for checking, unlocking, enabling/disabling,
/// changing, and PUK-unblocking SIM PIN1 on an external USB CCID / BLE reader.
///
/// Uses Tier P centered `236dp` security PIN/PUK fields (`IBMPlexMono` 4.5px
/// letter spacing) rather than awkwardly stretched full-width inputs.
class SimPinDialog extends StatefulWidget {
  const SimPinDialog({
    super.key,
    required this.adapter,
    required this.reader,
    this.iccid,
  });

  final Adapter adapter;
  final Reader reader;
  final String? iccid;

  static Future<void> show(
    BuildContext context, {
    required Adapter adapter,
    required Reader reader,
    String? iccid,
  }) => showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: PilotThemeTokens.of(context).scrim,
    transitionDuration: PilotThemeTokens.motionDuration(context),
    pageBuilder: (_, anim1, anim2) => SimPinDialog(
      adapter: adapter,
      reader: reader,
      iccid: iccid,
    ),
  );

  @override
  State<SimPinDialog> createState() => _SimPinDialogState();
}

class _SimPinDialogState extends State<SimPinDialog> {
  final SimPinService _service = const SimPinService();
  final _pinController = TextEditingController();
  final _newPinController = TextEditingController();
  final _pukController = TextEditingController();

  SimPinStatus? _status;
  bool _busy = false;
  bool _rememberPin = false;
  bool _allowLastAttempt = false;
  String? _feedback;
  bool _obscurePin = true;
  bool _isError = false;
  int _mode = 0; // 0 = Verify / Toggle, 1 = Change PIN, 2 = PUK Unblock

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _pinController.dispose();
    _newPinController.dispose();
    _pukController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final iccid = widget.iccid;
    if (iccid != null && iccid.isNotEmpty) {
      final saved = await SimPinService.loadRememberedPin(iccid);
      if (saved != null && mounted) {
        setState(() {
          _pinController.text = saved;
          _rememberPin = true;
        });
      }
    }
    await _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final status = await _service.checkStatus(widget.adapter, widget.reader);
      if (!mounted) return;
      setState(() {
        _status = status;
        if (status.state == SimPinState.pukRequired) {
          _mode = 2;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = '读取 PIN 状态失败: $e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    final pin = _pinController.text.trim();
    if (!SimPinService.isValidPin(pin)) {
      setState(() {
        _feedback = 'PIN 必须为 4–8 位数字。';
        _isError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final res = await _service.verifyPin(
        widget.adapter,
        widget.reader,
        pin,
        allowLastAttempt: _allowLastAttempt,
      );
      if (res.state == SimPinState.verified && widget.iccid != null) {
        if (_rememberPin) {
          await SimPinService.saveRememberedPin(widget.iccid!, pin);
        } else {
          await SimPinService.clearRememberedPin(widget.iccid!);
        }
      }
      if (!mounted) return;
      setState(() {
        _status = res;
        _isError = res.state != SimPinState.verified;
        _feedback = res.state == SimPinState.verified
            ? 'PIN 解锁成功，可以继续使用 VoWiFi 或读取卡片。'
            : res.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = '验证失败: $e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setPinEnabled(bool enabled) async {
    final pin = _pinController.text.trim();
    if (!SimPinService.isValidPin(pin)) {
      setState(() {
        _feedback = '请先输入当前 4–8 位 PIN 码。';
        _isError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final res = await _service.setPinEnabled(
        widget.adapter,
        widget.reader,
        pin: pin,
        enabled: enabled,
      );
      if (!mounted) return;
      setState(() {
        _status = res;
        _isError = res.state != SimPinState.verified;
        _feedback = res.state == SimPinState.verified
            ? (enabled ? '已开启 SIM PIN 保护。' : '已关闭 SIM PIN 保护。')
            : res.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = '操作失败: $e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePin() async {
    final oldPin = _pinController.text.trim();
    final newPin = _newPinController.text.trim();
    if (!SimPinService.isValidPin(oldPin) ||
        !SimPinService.isValidPin(newPin)) {
      setState(() {
        _feedback = '旧 PIN 与新 PIN 均须为 4–8 位数字。';
        _isError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final res = await _service.changePin(
        widget.adapter,
        widget.reader,
        oldPin: oldPin,
        newPin: newPin,
      );
      if (res.state == SimPinState.verified &&
          _rememberPin &&
          widget.iccid != null) {
        await SimPinService.saveRememberedPin(widget.iccid!, newPin);
      }
      if (!mounted) return;
      setState(() {
        _status = res;
        _isError = res.state != SimPinState.verified;
        _feedback = res.state == SimPinState.verified
            ? 'PIN 修改成功。'
            : res.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = '修改失败: $e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unblockWithPuk() async {
    final puk = _pukController.text.trim();
    final newPin = _newPinController.text.trim();
    if (!SimPinService.isValidPuk(puk) || !SimPinService.isValidPin(newPin)) {
      setState(() {
        _feedback = 'PUK 须为 8 位数字，新 PIN 须为 4–8 位数字。';
        _isError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      final res = await _service.unblockPin(
        widget.adapter,
        widget.reader,
        puk: puk,
        newPin: newPin,
      );
      if (res.state == SimPinState.verified &&
          _rememberPin &&
          widget.iccid != null) {
        await SimPinService.saveRememberedPin(widget.iccid!, newPin);
      }
      if (!mounted) return;
      setState(() {
        _status = res;
        _isError = res.state != SimPinState.verified;
        _feedback = res.state == SimPinState.verified
            ? 'PUK 解锁并重设 PIN 成功。'
            : res.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = 'PUK 解锁失败: $e';
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _statusHeadline() {
    final s = _status;
    if (s == null) return '正在读取 PIN 状态…';
    return switch (s.state) {
      SimPinState.verified => '已解锁 / 无需 PIN',
      SimPinState.pinRequired =>
        '需要 PIN（剩余 ${s.remainingAttempts ?? "?"} 次机会）',
      SimPinState.pukRequired => 'PIN 已锁死，需要 8 位 PUK 解锁',
      SimPinState.disabled => '此卡未开启 PIN 验证',
      SimPinState.unsupported => '此读卡器通道不支持 SIM PIN 管理',
      SimPinState.error => s.message ?? '查询异常',
    };
  }

  Widget _buildSecurityPinField({
    required PilotThemeTokens tokens,
    required TextEditingController controller,
    required String label,
    required String hint,
    required bool obscure,
    int previewSlots = 4,
    bool showVisibilityToggle = true,
  }) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 268),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            ExcludeSemantics(
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, val, _) {
                  final text = val.text.trim();
                  final slotCount = text.length > previewSlots
                      ? text.length.clamp(previewSlots, 8)
                      : previewSlots;
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < slotCount; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          Container(
                            width: slotCount > 6 ? 26 : 34,
                            height: slotCount > 6 ? 32 : 38,
                            alignment: Alignment.center,
                            decoration: tokens.keycapDecoration(
                              radius: 8,
                              active:
                                  i == text.length ||
                                  (text.length == slotCount &&
                                      i == slotCount - 1),
                            ),
                            child: Text(
                              i < text.length ? (obscure ? '•' : text[i]) : '',
                              style: tokens.tabularStyle(
                                fontSize: slotCount > 6 ? 13.5 : 15.5,
                                fontWeight: FontWeight.w800,
                                color: tokens.primary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 46,
              child: Semantics(
                textField: true,
                label: label,
                child: TextField(
                  controller: controller,
                  enabled: !_busy,
                  obscureText: obscure,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  style: tokens.tabularStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 4.0,
                    color: tokens.textPrimary,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(8),
                  ],
                  decoration: InputDecoration(
                    hintText: hint,
                    hintStyle: tokens.tabularStyle(
                      fontSize: 13.5,
                      letterSpacing: 2.5,
                      color: tokens.textTertiary,
                    ),
                    prefixIcon: showVisibilityToggle
                        ? const SizedBox(width: 40)
                        : null,
                    suffixIcon: showVisibilityToggle
                        ? IconButton(
                            tooltip: _obscurePin ? '显示 PIN' : '隐藏 PIN',
                            onPressed: () =>
                                setState(() => _obscurePin = !_obscurePin),
                            icon: Icon(
                              _obscurePin
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                              color: tokens.textSecondary,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = PilotThemeTokens.of(context);
    final isLastAttempt = _status?.isLastAttempt == true;
    final stateTone = switch (_status?.state) {
      SimPinState.verified || SimPinState.disabled => tokens.success,
      SimPinState.pinRequired => tokens.warning,
      SimPinState.pukRequired || SimPinState.error => tokens.danger,
      _ => tokens.textSecondary,
    };

    final primaryLabel = switch (_mode) {
      0 => '验证解锁',
      1 => '修改 PIN',
      _ => 'PUK 解锁',
    };
    final VoidCallback? primaryAction = _busy
        ? null
        : switch (_mode) {
            0 => _verify,
            1 => _changePin,
            _ => _unblockWithPuk,
          };

    return SimpleDialogContainer(
      title: 'SIM PIN / PUK 管理',
      maxWidth: 400,
      headerAction: IconButton(
        tooltip: '刷新状态',
        onPressed: _busy ? null : _refreshStatus,
        icon: Icon(
          Icons.refresh_rounded,
          size: 19,
          color: tokens.textSecondary,
        ),
      ),
      secondaryActionLabel: '关闭',
      onSecondaryAction: _busy ? () {} : () => Navigator.of(context).pop(),
      primaryActionLabel: primaryLabel,
      onPrimaryAction: primaryAction,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tokens.cockpitSurface,
                borderRadius: BorderRadius.circular(tokens.mediumRadius),
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Row(
                children: [
                  PilotIconBox(
                    icon: Icons.pin_outlined,
                    tone: stateTone,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.reader.name.split('|').first.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                            if (_status?.remainingAttempts != null) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: tokens.semanticPillDecoration(
                                  stateTone,
                                  radius: 6,
                                ),
                                child: Text(
                                  '余 ${_status!.remainingAttempts} 次',
                                  style: tokens.tabularStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: stateTone,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _statusHeadline(),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: stateTone,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            PilotSegmentedBar(
              compact: true,
              selectedIndex: _mode,
              onChanged: (idx) {
                if (_busy) return;
                setState(() {
                  _mode = idx;
                  _feedback = null;
                });
              },
              items: const [
                PilotSegmentItem(label: '解锁'),
                PilotSegmentItem(label: '改 PIN'),
                PilotSegmentItem(label: 'PUK'),
              ],
            ),
            const SizedBox(height: 14),
            if (_mode == 0 || _mode == 1)
              _buildSecurityPinField(
                tokens: tokens,
                controller: _pinController,
                label: _mode == 1 ? '当前 PIN (4–8 位数字)' : 'SIM PIN (4–8 位数字)',
                hint: '••••',
                obscure: _obscurePin,
              ),
            if (_mode == 2) ...[
              _buildSecurityPinField(
                tokens: tokens,
                controller: _pukController,
                label: '8 位 PUK 解锁码',
                hint: '••••••••',
                obscure: false,
                previewSlots: 8,
                showVisibilityToggle: false,
              ),
              const SizedBox(height: 12),
            ],
            if (_mode == 1 || _mode == 2) ...[
              if (_mode == 1) const SizedBox(height: 12),
              _buildSecurityPinField(
                tokens: tokens,
                controller: _newPinController,
                label: '新设 PIN (4–8 位数字)',
                hint: '••••',
                obscure: _obscurePin,
              ),
            ],
            if (widget.iccid != null && widget.iccid!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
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
                            '在本机记住此卡 PIN',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '仅保存在本机安全存储，不会上传服务器',
                            style: TextStyle(
                              fontSize: 11,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    PilotSwitch(
                      value: _rememberPin,
                      semanticLabel: '在本机记住此卡 PIN',
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _rememberPin = v),
                    ),
                  ],
                ),
              ),
            ],
            if (isLastAttempt && _mode == 0) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: tokens.semanticPillDecoration(
                  tokens.danger,
                  radius: tokens.smallRadius + 1,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '仅剩最后 1 次机会：确认提交（输错将锁死并需要 PUK）',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: tokens.danger,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    PilotSwitch(
                      value: _allowLastAttempt,
                      semanticLabel: '确认最后一次提交机会',
                      onChanged: _busy
                          ? null
                          : (v) => setState(() => _allowLastAttempt = v),
                    ),
                  ],
                ),
              ),
            ],
            if (_mode == 0) ...[
              const SizedBox(height: 8),
              PilotAdaptiveRow(
                minWidth: 285,
                maxInlineScale: 1.18,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => _setPinEnabled(false),
                    child: const Text(
                      '关闭 PIN 保护',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _setPinEnabled(true),
                    child: const Text(
                      '开启 PIN 保护',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            if (_feedback != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: tokens.semanticPillDecoration(
                  _isError ? tokens.danger : tokens.success,
                  radius: 8,
                ),
                child: Text(
                  _feedback!,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _isError ? tokens.danger : tokens.success,
                  ),
                ),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(minHeight: 2.5, color: tokens.primary),
            ],
          ],
        ),
      ),
    );
  }
}
